import AppKit
import Darwin
import Foundation
import SharedIPC
import UniformTypeIdentifiers
import VPNCore

enum QuickHostRuleAddOutcome: Equatable, Sendable {
    case added(UUID)
    case duplicate(UUID)
    case invalid(String)
}

private enum QuickHostRuleParseResult: Sendable {
    case valid(matchKind: HostMatchKind, value: String)
    case invalid(String)
}

extension AppViewModel {
    // MARK: - Settings

    func setGlobalHWIDMode(_ mode: HWIDMode) {
        mutateConfig(reload: false) { config in
            config.settings.globalHWIDMode = mode
        }
    }

    func setGlobalCustomHWID(_ value: String) {
        mutateConfig(reload: false, immediateSave: false) { config in
            config.settings.globalCustomHWID = value
        }
    }

    func setGlobalUserAgentPreset(_ preset: UserAgentPreset) {
        mutateConfig(reload: false) { config in
            config.settings.globalUserAgentPreset = preset
        }
    }

    func setGlobalCustomUserAgent(_ value: String) {
        mutateConfig(reload: false, immediateSave: false) { config in
            config.settings.globalCustomUserAgent = value.isEmpty ? nil : value
        }
    }

    func setPingTestURL(_ value: String) {
        mutateConfig(reload: true, immediateSave: false) { config in
            config.settings.pingTestURL = value.isEmpty ? nil : value
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard config.settings.launchAtLogin != enabled else { return }
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            mutateConfig(reload: false) { config in
                config.settings.launchAtLogin = enabled
            }
        } catch {
            errorMessage = L10n.format(
                "error.launch_at_login",
                language,
                error.localizedDescription
            )
        }
    }

    func setAppearance(_ appearance: AppAppearance) {
        guard config.settings.effectiveAppearance != appearance else {
            applyCurrentAppearance()
            return
        }
        mutateConfig(reload: false) { config in
            config.settings.appearance = appearance
        }
        applyCurrentAppearance()
    }

    func applyCurrentAppearance() {
        switch config.settings.effectiveAppearance {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func setAutoCheckUpdates(_ enabled: Bool) {
        mutateConfig(reload: false) { config in
            config.settings.autoCheckUpdates = enabled
        }
        if enabled {
            startBackgroundUpdateChecker()
        }
    }

    func setKillSwitchEnabled(_ enabled: Bool) {
        guard config.settings.effectiveKillSwitchEnabled != enabled else {
            return
        }
        mutateConfig(reload: true) { config in
            config.settings.killSwitchEnabled = enabled
        }
    }

    func resetKillSwitch() async {
        let language = config.settings.effectiveLanguage
        do {
            let response = try await ipcClient.resetKillSwitch()
            switch response {
            case .ok(let status):
                daemonReachable = true
                daemonStatus = status
                statusMessage = L10n.t("status.kill_switch_reset", language)
            case .error(_, let message):
                errorMessage = L10n.format(
                    "error.kill_switch_reset",
                    language,
                    message
                )
            default:
                errorMessage = L10n.format(
                    "error.kill_switch_reset",
                    language,
                    L10n.t("ipc.unexpected", language)
                )
            }
        } catch {
            errorMessage = L10n.format(
                "error.kill_switch_reset",
                language,
                error.localizedDescription
            )
        }
    }

    func setUpdateRepository(_ value: String) {
        mutateConfig(reload: false, immediateSave: false) { config in
            config.settings.updateRepository = value.isEmpty ? nil : value
        }
    }

    func startBackgroundUpdateChecker() {
        guard backgroundUpdateCheckTask == nil else { return }
        backgroundUpdateCheckTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return
            }

            while !Task.isCancelled {
                guard let self, !self.isShuttingDown else { return }
                if self.config.settings.effectiveAutoCheckUpdates,
                   UpdateChecker.resolvedRepository(
                       fallback: self.config.settings.updateRepository
                   ) != nil {
                    await self.checkForUpdates(manual: false)
                }
                do {
                    try await Task.sleep(for: .seconds(43_200))
                } catch {
                    return
                }
            }
        }
    }

    func checkForUpdates(manual: Bool) async {
        guard !isCheckingUpdates else { return }
        let language = config.settings.effectiveLanguage
        guard let repository = UpdateChecker.resolvedRepository(
            fallback: config.settings.updateRepository
        ) else {
            if manual {
                updateStatusMessage = L10n.t(
                    "settings.updates.repository_required",
                    language
                )
            }
            return
        }

        isCheckingUpdates = true
        defer { isCheckingUpdates = false }

        do {
            let update = try await UpdateChecker.checkLatestRelease(
                repository: repository
            )
            guard !Task.isCancelled, !isShuttingDown else { return }
            lastUpdateCheck = Date()
            availableUpdate = update
            if let update {
                updateStatusMessage = L10n.format(
                    "settings.updates.available_status",
                    language,
                    update.version
                )
            } else if manual {
                updateStatusMessage = L10n.format(
                    "settings.updates.up_to_date",
                    language,
                    UpdateChecker.currentAppVersion
                )
            } else {
                updateStatusMessage = nil
            }
        } catch {
            guard !Task.isCancelled, !isShuttingDown else { return }
            lastUpdateCheck = Date()
            if manual {
                updateStatusMessage = L10n.format(
                    "settings.updates.check_failed",
                    language,
                    updateCheckErrorDescription(error, language: language)
                )
            }
        }
    }

    func openAvailableUpdate() {
        guard let update = availableUpdate else { return }
        NSWorkspace.shared.open(update.downloadURL ?? update.releaseURL)
    }

    func openReleasePage() {
        guard let update = availableUpdate else { return }
        NSWorkspace.shared.open(update.releaseURL)
    }

    func promptInstallUpdate() {
        guard let update = availableUpdate, !updateInstallState.isInProgress else { return }
        if update.zipDownloadURL != nil {
            showingUpdateInstallConfirmation = true
        } else {
            openAvailableUpdate()
        }
    }

    func installAvailableUpdate() {
        guard let update = availableUpdate, !updateInstallState.isInProgress else { return }
        guard update.zipDownloadURL != nil else {
            openAvailableUpdate()
            return
        }

        let language = config.settings.effectiveLanguage
        updateInstallState = .downloading(progress: 0, receivedBytes: 0, totalBytes: 0)
        updateInstallTask?.cancel()
        updateInstallTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.appUpdater.downloadAndInstall(update: update) { [weak self] state in
                    Task { @MainActor [weak self] in
                        self?.updateInstallState = state
                    }
                }
            } catch let error as AppUpdaterError {
                await MainActor.run {
                    switch error {
                    case .cancelled:
                        self.updateInstallState = .idle
                    default:
                        self.updateInstallState = .failed(
                            self.updateInstallErrorDescription(error, language: language)
                        )
                    }
                }
            } catch {
                await MainActor.run {
                    self.updateInstallState = .failed(
                        L10n.format(
                            "settings.updates.install_failed",
                            language,
                            error.localizedDescription
                        )
                    )
                }
            }
        }
    }

    func cancelAvailableUpdate() {
        appUpdater.cancel()
        updateInstallTask?.cancel()
        updateInstallTask = nil
        updateInstallState = .idle
    }

    private func updateInstallErrorDescription(
        _ error: AppUpdaterError,
        language: AppLanguage
    ) -> String {
        switch error {
        case .missingZipAsset:
            return L10n.t("settings.updates.error.no_package", language)
        case .notRunningFromAppBundle:
            return L10n.t("settings.updates.error.not_bundled", language)
        case .downloadFailed(let detail):
            return L10n.format("settings.updates.install_failed", language, detail)
        case .checksumMismatch:
            return L10n.t("settings.updates.error.checksum", language)
        case .extractionFailed(let detail):
            return L10n.format("settings.updates.install_failed", language, detail)
        case .invalidBundle(let detail):
            return L10n.format("settings.updates.install_failed", language, detail)
        case .signatureVerificationFailed:
            return L10n.t("settings.updates.error.signature", language)
        case .cancelled:
            return ""
        case .launchHelperFailed(let detail):
            return L10n.format("settings.updates.install_failed", language, detail)
        }
    }

    private func updateCheckErrorDescription(
        _ error: Error,
        language: AppLanguage
    ) -> String {
        if let checkerError = error as? UpdateCheckerError {
            switch checkerError {
            case .invalidRepository:
                return L10n.t("settings.updates.invalid_repository", language)
            case .invalidResponse:
                return L10n.t("settings.updates.invalid_response", language)
            case .httpStatus(let code):
                return L10n.format(
                    "settings.updates.http_error",
                    language,
                    String(code)
                )
            }
        }
        return error.localizedDescription
    }

    func setMemoryLimitMB(_ value: Int) {
        guard value > 0 else { return }
        mutateConfig(reload: true) { config in
            config.settings.memoryLimitMB = value
        }
    }

    func updateDNS(_ mutate: (inout DNSConfig) -> Void) {
        mutateConfig(reload: true, immediateSave: false) { config in
            mutate(&config.settings.dns)
        }
    }

    func addFakeIPBypassDomain() {
        updateDNS { dns in
            dns.fakeIPBypassDomains.append("")
        }
    }

    func removeFakeIPBypassDomain(at index: Int) {
        updateDNS { dns in
            guard dns.fakeIPBypassDomains.indices.contains(index) else { return }
            dns.fakeIPBypassDomains.remove(at: index)
        }
    }

    func setUnmatchedTrafficDirect(_ direct: Bool) {
        if !direct, config.settings.routingMode == .global {
            return
        }
        if config.settings.routingMode == .rule,
           config.settings.defaultUnmatchedDirect == direct {
            return
        }
        mutateConfig(reload: true) { config in
            config.settings.routingMode = .rule
            config.settings.defaultUnmatchedDirect = direct
        }
    }

    // MARK: - App Rules

    func appRule(withID id: UUID) -> AppRule? {
        config.appRules.first(where: { $0.id == id })
    }

    func addAppRule(for app: DiscoveredApp) {
        let matchType: AppMatchType
        let iconPath: String?
        if let bundlePath = app.bundlePath {
            matchType = .bundlePrefix(bundlePath)
            iconPath = bundlePath
        } else if let executablePath = app.executablePath {
            matchType = .exactPath(executablePath)
            iconPath = executablePath
        } else {
            matchType = .processName(app.name)
            iconPath = nil
        }

        let rule = AppRule(
            enabled: true,
            displayName: app.name,
            bundleID: app.bundleID,
            iconPath: iconPath,
            matchType: matchType,
            target: .globalProxy
        )
        if let ruleID = appendUniqueAppRule(rule), app.bundlePath != nil {
            scanRelatedProcesses(for: ruleID)
        }
    }

    func addSystemPresetRule(_ preset: SystemAppPreset) {
        let rule = AppRule(
            enabled: true,
            displayName: L10n.systemAppPresetName(preset, language),
            matchType: .systemPreset(preset),
            target: .globalProxy
        )
        appendUniqueAppRule(rule)
    }

    func addProcessNameRule(_ input: String, target: RouteTarget = .direct) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard !trimmed.isEmpty else {
            errorMessage = L10n.t("error.process_input_required", language)
            return
        }

        let matchType: AppMatchType
        let displayName: String
        let iconPath: String?

        if trimmed.contains("/") || trimmed.hasPrefix("~") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            if url.pathExtension.lowercased() == "app" {
                matchType = .bundlePrefix(url.path)
                displayName = url.deletingPathExtension().lastPathComponent
                iconPath = url.path
            } else {
                matchType = .exactPath(url.path)
                displayName = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
                iconPath = url.path
            }
        } else {
            matchType = .processName(trimmed)
            displayName = trimmed
            iconPath = nil
        }

        let rule = AppRule(
            enabled: true,
            displayName: displayName,
            iconPath: iconPath,
            matchType: matchType,
            target: target
        )
        if let ruleID = appendUniqueAppRule(rule),
           case .bundlePrefix = matchType {
            scanRelatedProcesses(for: ruleID)
        }
    }

    func chooseBinaryAppRule() {
        let language = config.settings.effectiveLanguage
        let panel = NSOpenPanel()
        panel.title = L10n.t("panel.choose_binary_title", language)
        panel.prompt = L10n.t("panel.add_rule_prompt", language)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let isAppBundle = resolved.pathExtension.lowercased() == "app"
        let name = isAppBundle
            ? resolved.deletingPathExtension().lastPathComponent
            : resolved.lastPathComponent
        let rule = AppRule(
            enabled: true,
            displayName: name,
            bundleID: isAppBundle ? Bundle(url: resolved)?.bundleIdentifier : nil,
            iconPath: resolved.path,
            matchType: isAppBundle ? .bundlePrefix(resolved.path) : .exactPath(resolved.path),
            target: .globalProxy
        )
        if let ruleID = appendUniqueAppRule(rule), isAppBundle {
            scanRelatedProcesses(for: ruleID)
        }
    }

    @discardableResult
    func addDroppedAppRule(from url: URL) -> UUID? {
        let language = config.settings.effectiveLanguage
        let expanded = (url.path as NSString).expandingTildeInPath
        let resolved = URL(fileURLWithPath: expanded)
            .resolvingSymlinksInPath()
            .standardizedFileURL

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: resolved.path,
            isDirectory: &isDirectory
        ) else {
            errorMessage = L10n.t("apps.drop.invalid", language)
            return nil
        }

        let isAppBundle = isDirectory.boolValue
            && resolved.pathExtension.lowercased() == "app"
        let isExecutable = !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: resolved.path)
        guard isAppBundle || isExecutable else {
            errorMessage = L10n.t("apps.drop.invalid", language)
            return nil
        }
        errorMessage = nil

        let bundle = isAppBundle ? Bundle(url: resolved) : nil
        let displayName: String
        if isAppBundle {
            displayName = nonEmpty(bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? nonEmpty(bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? resolved.deletingPathExtension().lastPathComponent
        } else {
            displayName = resolved.lastPathComponent
        }

        let rule = AppRule(
            enabled: true,
            displayName: displayName,
            bundleID: bundle?.bundleIdentifier,
            iconPath: resolved.path,
            matchType: isAppBundle
                ? .bundlePrefix(resolved.path)
                : .exactPath(resolved.path),
            target: .globalProxy
        )
        guard let ruleID = appendUniqueAppRule(rule) else { return nil }
        if isAppBundle {
            scanRelatedProcesses(for: ruleID)
        }
        return ruleID
    }

    func scanRelatedProcesses(
        for ruleID: UUID,
        announceIfEmpty: Bool = false
    ) {
        guard let rule = appRule(withID: ruleID),
              case .bundlePrefix(let bundlePath) = rule.matchType else {
            return
        }

        let appName = rule.displayName
        let bundleID = rule.bundleID
        relatedProcessScanTasks[ruleID]?.cancel()
        relatedProcessScanRuleIDs.insert(ruleID)

        relatedProcessScanTasks[ruleID] = Task { [weak self] in
            let discovered = await RelatedProcessScanner.scan(
                appName: appName,
                bundleID: bundleID,
                bundlePath: bundlePath
            )
            guard let self, !Task.isCancelled, !self.isShuttingDown else {
                return
            }

            self.relatedProcessScanRuleIDs.remove(ruleID)
            self.relatedProcessScanTasks[ruleID] = nil

            guard let currentRule = self.appRule(withID: ruleID) else {
                return
            }

            let attachedKeys = Set(
                currentRule.effectiveExtraProcessPaths.map(Self.extraPathKey)
            )
            let newCandidates = discovered.filter {
                !attachedKeys.contains(Self.extraPathKey($0.path))
            }

            guard !newCandidates.isEmpty else {
                if announceIfEmpty {
                    let language = self.config.settings.effectiveLanguage
                    if discovered.isEmpty {
                        self.statusMessage = L10n.format(
                            "apps.related.empty",
                            language,
                            currentRule.displayName
                        )
                    } else {
                        self.statusMessage = L10n.format(
                            "apps.related.all_added",
                            language,
                            currentRule.displayName
                        )
                    }
                }
                return
            }

            let prompt = RelatedProcessesPrompt(
                ruleID: ruleID,
                appName: currentRule.displayName,
                candidates: newCandidates
            )
            if self.relatedProcessesPrompt == nil,
               !self.isAppCreationSheetPresented {
                self.relatedProcessesPrompt = prompt
            } else {
                self.queuedRelatedProcessPrompts.append(prompt)
            }
        }
    }

    func setAppCreationSheetPresented(_ presented: Bool) {
        isAppCreationSheetPresented = presented
        if !presented {
            presentNextRelatedProcessesPrompt()
        }
    }

    func presentNextRelatedProcessesPrompt() {
        guard relatedProcessesPrompt == nil,
              !isAppCreationSheetPresented else {
            return
        }
        while !queuedRelatedProcessPrompts.isEmpty {
            let next = queuedRelatedProcessPrompts.removeFirst()
            guard appRule(withID: next.ruleID) != nil else {
                continue
            }
            relatedProcessesPrompt = next
            return
        }
    }

    func addRelatedProcesses(_ paths: [String], to ruleID: UUID) {
        guard !paths.isEmpty else { return }
        mutateAppRule(id: ruleID) { rule in
            var merged = rule.effectiveExtraProcessPaths
            var seen = Set(merged.map(Self.extraPathKey))
            for rawPath in paths {
                let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty, seen.insert(Self.extraPathKey(path)).inserted else {
                    continue
                }
                merged.append(path)
            }
            rule.extraProcessPaths = merged.isEmpty ? nil : merged
        }
    }

    func removeExtraProcessPath(_ path: String, from ruleID: UUID) {
        let key = Self.extraPathKey(path)
        mutateAppRule(id: ruleID) { rule in
            let remaining = rule.effectiveExtraProcessPaths.filter {
                Self.extraPathKey($0) != key
            }
            rule.extraProcessPaths = remaining.isEmpty ? nil : remaining
        }
    }

    func mutateAppRule(
        id: UUID,
        reload: Bool = true,
        _ mutate: (inout AppRule) -> Void
    ) {
        mutateConfig(reload: reload) { config in
            guard let index = config.appRules.firstIndex(where: { $0.id == id }) else {
                return
            }
            mutate(&config.appRules[index])
        }
    }

    func removeAppRule(id: UUID) {
        commitPendingAppRuleDomains(ruleID: id, reload: false)
        guard let index = config.appRules.firstIndex(where: { $0.id == id }) else {
            return
        }
        relatedProcessScanTasks.removeValue(forKey: id)?.cancel()
        relatedProcessScanRuleIDs.remove(id)
        queuedRelatedProcessPrompts.removeAll { $0.ruleID == id }
        if relatedProcessesPrompt?.ruleID == id {
            relatedProcessesPrompt = nil
        }
        let removed = config.appRules[index]
        mutateConfig(reload: true) { config in
            config.appRules.removeAll(where: { $0.id == id })
        }
        let displayName: String
        if case .systemPreset(let preset) = removed.matchType {
            displayName = L10n.systemAppPresetName(preset, language)
        } else {
            displayName = removed.displayName
        }
        registerUndo(
            message: L10n.format("status.undo_deleted", language, displayName)
        ) { [weak self] in
            guard let self else { return }
            self.mutateConfig(reload: true) { config in
                guard !config.appRules.contains(where: { $0.id == removed.id }) else {
                    return
                }
                let insertAt = min(index, config.appRules.count)
                config.appRules.insert(removed, at: insertAt)
            }
        }
    }

    func addAppRuleForConnection(
        _ connection: ClashConnection,
        target: RouteTarget = .globalProxy
    ) {
        let metadata = connection.metadata
        let processPath = nonEmpty(metadata.processPath)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let processName = nonEmpty(metadata.process)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let matchType: AppMatchType
        let iconPath: String?
        let displayName: String
        let bundleID: String?

        if let processPath {
            if let appBundlePath = containingAppBundlePath(for: processPath) {
                matchType = .bundlePrefix(appBundlePath)
                iconPath = appBundlePath
                displayName = processName
                    ?? URL(fileURLWithPath: appBundlePath).deletingPathExtension().lastPathComponent
                bundleID = Bundle(path: appBundlePath)?.bundleIdentifier
            } else {
                matchType = .exactPath(processPath)
                iconPath = processPath
                displayName = processName ?? URL(fileURLWithPath: processPath).lastPathComponent
                bundleID = nil
            }
        } else if let processName {
            matchType = .processName(processName)
            iconPath = nil
            displayName = processName
            bundleID = nil
        } else {
            errorMessage = L10n.t("error.connection_no_process", language)
            return
        }

        let targetLabel = targetSummary(target)
        if let existingIndex = config.appRules.firstIndex(where: {
            $0.matchType == matchType && $0.domainSuffixes.isEmpty
        }) {
            mutateConfig(reload: true) { config in
                config.appRules[existingIndex].enabled = true
                config.appRules[existingIndex].target = target
            }
            statusMessage = "\(L10n.t("tab.apps", language)): \(displayName) → \(targetLabel)"
            return
        }

        let rule = AppRule(
            enabled: true,
            displayName: displayName,
            bundleID: bundleID,
            iconPath: iconPath,
            matchType: matchType,
            target: target
        )
        if appendUniqueAppRule(rule) != nil {
            statusMessage = "\(L10n.t("tab.apps", language)): \(displayName) → \(targetLabel)"
        }
    }

    // MARK: - Host Rules

    func hostRule(withID id: UUID) -> HostRule? {
        config.hostRules.first(where: { $0.id == id })
    }

    func upsertHostRule(_ rule: HostRule) {
        mutateConfig(reload: true) { config in
            var affectedRuleSetTags = Set<String>()
            if let existing = config.hostRules.first(where: { $0.id == rule.id }),
               existing.matchKind == .ruleSet {
                affectedRuleSetTags.formUnion(existing.values.map(ruleSetTag))
            }
            if rule.matchKind == .ruleSet {
                affectedRuleSetTags.formUnion(rule.values.map(ruleSetTag))
            }

            if let index = config.hostRules.firstIndex(where: { $0.id == rule.id }) {
                config.hostRules[index] = rule
            } else {
                let insertAt = Self.insertIndexForHostRule(rule, in: config.hostRules)
                config.hostRules.insert(rule, at: insertAt)
            }
            syncRuleSetEnablement(in: &config, forTags: affectedRuleSetTags)
        }
        statusMessage = L10n.t("status.rule_saved", language)
    }

    func setHostRuleEnabled(id: UUID, enabled: Bool) {
        mutateConfig(reload: true) { config in
            guard let index = config.hostRules.firstIndex(where: { $0.id == id }) else {
                return
            }
            config.hostRules[index].enabled = enabled
            if config.hostRules[index].matchKind == .ruleSet {
                let tags = Set(config.hostRules[index].values.map(ruleSetTag))
                syncRuleSetEnablement(in: &config, forTags: tags)
            }
        }
    }

    func mutateHostRule(
        id: UUID,
        reload: Bool = true,
        _ mutate: (inout HostRule) -> Void
    ) {
        mutateConfig(reload: reload) { config in
            guard let index = config.hostRules.firstIndex(where: { $0.id == id }) else {
                return
            }
            mutate(&config.hostRules[index])
        }
    }

    func removeHostRule(id: UUID) {
        guard let index = config.hostRules.firstIndex(where: { $0.id == id }) else {
            return
        }
        let removed = config.hostRules[index]
        mutateConfig(reload: true) { config in
            guard let currentIndex = config.hostRules.firstIndex(where: { $0.id == id }) else {
                return
            }
            let item = config.hostRules.remove(at: currentIndex)
            guard item.matchKind == .ruleSet else { return }
            syncRuleSetEnablement(
                in: &config,
                forTags: Set(item.values.map(ruleSetTag))
            )
        }
        let displayName: String
        if removed.matchKind == .ruleSet,
           removed.values.count == 1,
           let builtIn = L10n.builtInRuleSetDisplayName(
               tag: removed.values[0],
               language: language
           ) {
            displayName = builtIn
        } else {
            displayName = removed.name
        }
        registerUndo(
            message: L10n.format("status.undo_deleted", language, displayName)
        ) { [weak self] in
            guard let self else { return }
            self.mutateConfig(reload: true) { config in
                guard !config.hostRules.contains(where: { $0.id == removed.id }) else {
                    return
                }
                let insertAt = min(index, config.hostRules.count)
                config.hostRules.insert(removed, at: insertAt)
                if removed.matchKind == .ruleSet {
                    self.syncRuleSetEnablement(
                        in: &config,
                        forTags: Set(removed.values.map(self.ruleSetTag))
                    )
                }
            }
        }
    }

    func moveHostRule(id: UUID, up: Bool) {
        guard let index = config.hostRules.firstIndex(where: { $0.id == id }) else {
            return
        }
        let destination = up ? index - 1 : index + 1
        guard config.hostRules.indices.contains(destination) else { return }
        mutateConfig(reload: true) { config in
            config.hostRules.swapAt(index, destination)
        }
    }

    func moveHostRule(id: UUID, onto targetID: UUID) {
        guard id != targetID,
              let sourceIndex = config.hostRules.firstIndex(where: { $0.id == id }),
              let targetIndex = config.hostRules.firstIndex(where: { $0.id == targetID }) else {
            return
        }
        mutateConfig(reload: true) { config in
            let moved = config.hostRules.remove(at: sourceIndex)
            let destination = min(max(targetIndex, 0), config.hostRules.count)
            config.hostRules.insert(moved, at: destination)
        }
    }

    func moveHostRuleToEnd(id: UUID) {
        guard let index = config.hostRules.firstIndex(where: { $0.id == id }),
              index != config.hostRules.count - 1 else {
            return
        }
        mutateConfig(reload: true) { config in
            let moved = config.hostRules.remove(at: index)
            config.hostRules.append(moved)
        }
    }

    @discardableResult
    func addQuickHostRule(
        _ rawInput: String,
        target: RouteTarget
    ) -> QuickHostRuleAddOutcome {
        let matchKind: HostMatchKind
        let value: String
        switch parseQuickHostRuleInput(
            rawInput,
            language: config.settings.effectiveLanguage
        ) {
        case .valid(let kind, let parsedValue):
            matchKind = kind
            value = parsedValue
        case .invalid(let message):
            return .invalid(message)
        }

        if let existing = config.hostRules.first(where: { rule in
            rule.matchKind == matchKind && rule.values.contains(where: {
                normalizedHostRuleValue($0, matchKind: matchKind)
                    == normalizedHostRuleValue(value, matchKind: matchKind)
            })
        }) {
            let language = config.settings.effectiveLanguage
            if existing.enabled {
                statusMessage = L10n.format("status.rule_duplicate", language, value)
            } else {
                setHostRuleEnabled(id: existing.id, enabled: true)
                statusMessage = L10n.format("status.rule_enabled", language, value)
            }
            return .duplicate(existing.id)
        }

        let rule = HostRule(
            enabled: true,
            name: value,
            matchKind: matchKind,
            values: [value],
            target: target
        )
        mutateConfig(reload: true) { config in
            let insertAt = Self.insertIndexForHostRule(rule, in: config.hostRules)
            config.hostRules.insert(rule, at: insertAt)
        }
        let language = config.settings.effectiveLanguage
        statusMessage = matchKind == .ipCIDR
            ? L10n.format("status.ip_rule_added", language, value)
            : L10n.format("status.domain_rule_added", language, value)
        return .added(rule.id)
    }

    func addHostRuleForConnection(
        _ connection: ClashConnection,
        target: RouteTarget = .globalProxy
    ) {
        let language = config.settings.effectiveLanguage
        guard let rawHost = nonEmpty(connection.metadata.host) else {
            errorMessage = L10n.t("error.connection_no_domain", language)
            return
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard !host.isEmpty else {
            errorMessage = L10n.t("error.connection_invalid_domain", language)
            return
        }

        if let existingIndex = config.hostRules.firstIndex(where: {
            $0.matchKind == .domain && $0.values.contains(host)
        }) {
            mutateConfig(reload: true) { config in
                config.hostRules[existingIndex].enabled = true
                config.hostRules[existingIndex].target = target
            }
            statusMessage = "\(L10n.t("tab.rules", language)): \(host) → \(targetSummary(target))"
            return
        }

        let rule = HostRule(
            enabled: true,
            name: host,
            matchKind: .domain,
            values: [host],
            target: target
        )
        mutateConfig(reload: true) { config in
            let insertAt = Self.insertIndexForHostRule(rule, in: config.hostRules)
            config.hostRules.insert(rule, at: insertAt)
        }
        statusMessage = "\(L10n.t("tab.rules", language)): \(host) → \(targetSummary(target))"
    }

    /// Inserts specific host rules before the first enabled broad catch-all rule-set
    /// while leaving disabled rule-sets untouched and appending rule-sets at the end.
    static func insertIndexForHostRule(_ rule: HostRule, in rules: [HostRule]) -> Int {
        if rule.matchKind == .ruleSet {
            return rules.count
        }
        return rules.firstIndex(where: { $0.enabled && $0.matchKind == .ruleSet }) ?? rules.count
    }

    /// Returns true when 2+ adjacent enabled non-ruleSet host rules share the same
    /// (matchKind, target) and can be merged without changing first-match order.
    var canCompactHostRules: Bool {
        var previousKey: (HostMatchKind, RouteTarget)?
        for rule in config.hostRules {
            guard rule.enabled, rule.matchKind != .ruleSet else {
                previousKey = nil
                continue
            }
            if let prev = previousKey, prev.0 == rule.matchKind, prev.1 == rule.target {
                return true
            }
            previousKey = (rule.matchKind, rule.target)
        }
        return false
    }

    /// Merges adjacent enabled non-ruleSet host rules with identical (matchKind, target)
    /// into compact rule folders while strictly preserving first-match semantics.
    func compactHostRules() {
        guard canCompactHostRules else { return }
        let language = config.settings.effectiveLanguage
        let previousRules = config.hostRules

        var finalRules: [HostRule] = []
        var i = 0
        while i < previousRules.count {
            let rule = previousRules[i]
            guard rule.enabled, rule.matchKind != .ruleSet else {
                finalRules.append(rule)
                i += 1
                continue
            }
            var j = i + 1
            while j < previousRules.count,
                  previousRules[j].enabled,
                  previousRules[j].matchKind == rule.matchKind,
                  previousRules[j].target == rule.target {
                j += 1
            }
            if j - i == 1 {
                finalRules.append(rule)
            } else {
                var seen = Set<String>()
                var values: [String] = []
                for idx in i..<j {
                    for v in previousRules[idx].values {
                        let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { continue }
                        let norm = rule.matchKind == .domainRegex ? clean : clean.lowercased()
                        if seen.insert(norm).inserted {
                            values.append(clean)
                        }
                    }
                }
                if !values.isEmpty {
                    let targetTitle = targetSummary(rule.target)
                    let kindTitle = L10n.hostMatchKindName(rule.matchKind, language)
                    let folder = HostRule(
                        enabled: true,
                        name: "\(targetTitle) — \(kindTitle) (\(values.count))",
                        matchKind: rule.matchKind,
                        values: values,
                        target: rule.target
                    )
                    finalRules.append(folder)
                }
            }
            i = j
        }

        guard finalRules.count < previousRules.count else { return }
        mutateConfig(reload: true) { config in
            config.hostRules = finalRules
        }
        let message = L10n.format(
            "status.rules_compacted",
            language,
            String(previousRules.count),
            String(finalRules.count)
        )
        registerUndo(message: message) { [weak self] in
            guard let self, self.config.hostRules == finalRules else { return }
            self.mutateConfig(reload: true) { config in
                config.hostRules = previousRules
            }
        }
    }

    enum RoscomVPNRoutingProfile {
        case defaultRU
        case whitelistRU
    }

    /// Applies a ready-made RoscomVPN routing profile (rules by github.com/hydraponique)
    /// using native `.srs` Rule-Sets, preserving user custom domain/IP rules and supporting Undo.
    func applyRoscomVPNProfile(_ profile: RoscomVPNRoutingProfile) {
        let language = config.settings.effectiveLanguage
        let previousHostRules = config.hostRules
        let previousRuleSets = config.ruleSets
        let previousRoutingMode = config.settings.routingMode
        let previousDefaultDirect = config.settings.defaultUnmatchedDirect

        let desiredSpecs: [(tag: String, target: RouteTarget)]
        let profileTitle: String
        switch profile {
        case .defaultRU:
            profileTitle = "DEFAULT"
            desiredSpecs = [
                ("roscomvpn-ads", .block),
                ("roscomvpn-geoblock-ru", .globalProxy),
                ("roscomvpn-youtube", .globalProxy),
                ("geosite-telegram", .globalProxy),
                ("roscomvpn-github", .globalProxy),
                ("roscomvpn-push", .direct),
                ("roscomvpn-torrent", .direct),
                ("geosite-ru", .direct),
                ("roscomvpn-ru", .direct),
                ("roscomvpn-direct", .direct),
            ]
        case .whitelistRU:
            profileTitle = "WHITELIST"
            desiredSpecs = [
                ("roscomvpn-whitelist", .direct),
                ("roscomvpn-whitelist-ip", .direct),
            ]
        }

        let managedTags: Set<String> = [
            "roscomvpn-ads",
            "roscomvpn-geoblock-ru",
            "roscomvpn-youtube",
            "geosite-telegram",
            "roscomvpn-github",
            "roscomvpn-push",
            "roscomvpn-torrent",
            "roscomvpn-ru",
            "roscomvpn-direct",
            "roscomvpn-whitelist",
            "roscomvpn-whitelist-ip",
            "geosite-ru",
            "geoip-ru",
        ]

        let defaultsByTag = Dictionary(
            uniqueKeysWithValues: NativeVPNConfig.defaultRuleSets().map { ($0.tag, $0) }
        )

        mutateConfig(reload: true) { config in
            config.settings.routingMode = .rule
            config.settings.defaultUnmatchedDirect = false

            // Ensure all required RuleSetDefinition entries exist
            for spec in desiredSpecs {
                if !config.ruleSets.contains(where: { $0.tag == spec.tag }),
                   let def = defaultsByTag[spec.tag] {
                    config.ruleSets.append(def)
                }
            }

            let desiredTagSet = Set(desiredSpecs.map(\.tag))
            for idx in config.ruleSets.indices {
                let tag = config.ruleSets[idx].tag
                if desiredTagSet.contains(tag) {
                    config.ruleSets[idx].enabled = true
                } else if managedTags.contains(tag) {
                    config.ruleSets[idx].enabled = false
                }
            }

            // Keep user's custom rules; replace only previously managed RoscomVPN/RU ruleSet rules
            config.hostRules.removeAll { rule in
                rule.matchKind == .ruleSet
                    && rule.values.count == 1
                    && managedTags.contains(rule.values[0].trimmingCharacters(in: .whitespacesAndNewlines))
            }

            for spec in desiredSpecs {
                let displayName = L10n.t("ruleset.\(spec.tag)", language)
                config.hostRules.append(
                    HostRule(
                        enabled: true,
                        name: displayName,
                        matchKind: .ruleSet,
                        values: [spec.tag],
                        target: spec.target
                    )
                )
            }
        }

        let message = L10n.format("status.roscomvpn_preset_applied", language, profileTitle)
        registerUndo(message: message) { [weak self] in
            self?.mutateConfig(reload: true) { config in
                config.hostRules = previousHostRules
                config.ruleSets = previousRuleSets
                config.settings.routingMode = previousRoutingMode
                config.settings.defaultUnmatchedDirect = previousDefaultDirect
            }
        }
    }

    func targetSummary(_ target: RouteTarget) -> String {
        let language = config.settings.effectiveLanguage
        switch target {
        case .direct:
            return L10n.t("route.direct", language)
        case .block:
            return L10n.t("route.block", language)
        case .globalProxy:
            return L10n.t("route.globalProxy", language)
        case .subscriptionAuto(let subID):
            let name = config.subscriptions.first(where: { $0.id == subID })?.name ?? "Auto"
            return "\(name) (Auto)"
        case .subscriptionSelect(let subID):
            return config.subscriptions.first(where: { $0.id == subID })?.name ?? "Subscription"
        case .specificServer(_, let nodeKey, _):
            return nodeKey.split(separator: "|").last.map(String.init) ?? nodeKey
        }
    }

    // MARK: - External App & Config Import

    func applyExternalImport(
        preview: ExternalImportPreview,
        selection: ExternalImportSelection
    ) -> ExternalImportApplySummary {
        let existingSubIDs = Set(config.subscriptions.map(\.id))
        var summary = ExternalImportApplySummary(
            addedSubscriptions: 0,
            addedNodes: 0,
            addedHostRules: 0,
            addedAppRules: 0,
            skippedDuplicates: 0
        )

        mutateConfig(reload: true) { config in
            summary = ExternalConfigImporter.apply(
                preview: preview,
                selection: selection,
                to: &config
            )
        }
        pruneStalePingResults()

        let language = config.settings.effectiveLanguage
        if summary.totalAdded == 0 {
            statusMessage = L10n.t("import.external.nothing_added", language)
        } else {
            statusMessage = L10n.format(
                "import.external.summary",
                language,
                String(summary.addedSubscriptions),
                String(summary.addedNodes),
                String(summary.addedHostRules),
                String(summary.addedAppRules)
            )
        }

        // Automatically fetch newly imported remote subscriptions in the background
        let newRemoteSubs = config.subscriptions.filter {
            !existingSubIDs.contains($0.id) && $0.url != nil
        }
        if !newRemoteSubs.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                for sub in newRemoteSubs {
                    await self.updateSubscription(id: sub.id)
                }
            }
        }

        return summary
    }

    // MARK: - Rule-Sets

    func ruleSet(withID id: UUID) -> RuleSetDefinition? {
        config.ruleSets.first(where: { $0.id == id })
    }

    func upsertRuleSet(_ definition: RuleSetDefinition) {
        var updatedDefinition = definition
        updatedDefinition.tag = ruleSetTag(definition.tag)

        mutateConfig(reload: true) { config in
            let existing = config.ruleSets.first(where: { $0.id == updatedDefinition.id })
            let oldTag = existing.map { ruleSetTag($0.tag) } ?? ""
            let newTag = ruleSetTag(updatedDefinition.tag)
            let oldDisplayName = existing?.displayName
            let affectedTags = Set([oldTag, newTag].filter { !$0.isEmpty })

            if !oldTag.isEmpty, oldTag != newTag {
                for index in config.hostRules.indices where config.hostRules[index].matchKind == .ruleSet {
                    var seen = Set<String>()
                    var updatedValues: [String] = []
                    var didReplace = false
                    for rawValue in config.hostRules[index].values {
                        let currentTag = ruleSetTag(rawValue)
                        let mappedValue = currentTag == oldTag ? newTag : rawValue
                        if currentTag == oldTag {
                            didReplace = true
                        }
                        let dedupeKey = ruleSetTag(mappedValue)
                        if seen.insert(dedupeKey).inserted {
                            updatedValues.append(mappedValue)
                        }
                    }
                    if didReplace {
                        config.hostRules[index].values = updatedValues
                        if config.hostRules[index].name == oldDisplayName {
                            config.hostRules[index].name = updatedDefinition.displayName
                        }
                    }
                }
            } else if let oldDisplayName, oldDisplayName != updatedDefinition.displayName {
                for index in config.hostRules.indices
                where config.hostRules[index].matchKind == .ruleSet
                    && config.hostRules[index].name == oldDisplayName
                    && config.hostRules[index].values.contains(where: {
                        ruleSetTag($0) == newTag
                    }) {
                    config.hostRules[index].name = updatedDefinition.displayName
                }
            }

            if let index = config.ruleSets.firstIndex(where: { $0.id == updatedDefinition.id }) {
                config.ruleSets[index] = updatedDefinition
            } else {
                config.ruleSets.append(updatedDefinition)
            }

            for index in config.ruleSets.indices
            where affectedTags.contains(ruleSetTag(config.ruleSets[index].tag)) {
                let tag = ruleSetTag(config.ruleSets[index].tag)
                let referencingRules = config.hostRules.filter { rule in
                    rule.matchKind == .ruleSet
                        && rule.values.contains(where: { ruleSetTag($0) == tag })
                }
                if !referencingRules.isEmpty {
                    config.ruleSets[index].enabled = referencingRules.contains(where: \.enabled)
                }
            }
        }
        statusMessage = L10n.t("status.ruleset_saved", language)
    }

    @discardableResult
    func addRuleSetToHostRules(id: UUID, at index: Int? = nil) -> UUID? {
        guard let ruleSet = config.ruleSets.first(where: { $0.id == id }) else {
            return nil
        }
        let language = config.settings.effectiveLanguage
        let tag = ruleSetTag(ruleSet.tag)
        guard !tag.isEmpty else {
            errorMessage = L10n.t("error.ruleset_empty_tag", language)
            return nil
        }
        let displayName = L10n.ruleSetDisplayName(
            tag: tag,
            fallback: ruleSet.displayName,
            language: language
        )

        if let existing = config.hostRules.first(where: { rule in
            rule.matchKind == .ruleSet
                && rule.values.contains(where: { ruleSetTag($0) == tag })
        }) {
            let needsEnable = !existing.enabled || !ruleSet.enabled
            if needsEnable {
                mutateConfig(reload: true) { config in
                    if let ruleIndex = config.hostRules.firstIndex(where: { $0.id == existing.id }) {
                        config.hostRules[ruleIndex].enabled = true
                    }
                    if let ruleSetIndex = config.ruleSets.firstIndex(where: { $0.id == id }) {
                        config.ruleSets[ruleSetIndex].enabled = true
                    }
                }
                statusMessage = L10n.t("status.ruleset_already_enabled", language)
            } else {
                statusMessage = L10n.t("status.ruleset_already_added", language)
            }
            return existing.id
        }

        let rule = HostRule(
            enabled: true,
            name: displayName,
            matchKind: .ruleSet,
            values: [tag],
            target: ruleSet.effectiveTarget
        )
        mutateConfig(reload: true) { config in
            if let ruleSetIndex = config.ruleSets.firstIndex(where: { $0.id == id }) {
                config.ruleSets[ruleSetIndex].enabled = true
            }
            let destination = min(max(index ?? config.hostRules.count, 0), config.hostRules.count)
            config.hostRules.insert(rule, at: destination)
        }
        statusMessage = L10n.format("status.ruleset_added", language, displayName)
        return rule.id
    }

    func migrateEnabledRuleSetsToHostRulesIfNeeded() {
        guard !didMigrateEnabledRuleSetsToHostRules else { return }
        didMigrateEnabledRuleSetsToHostRules = true

        let language = config.settings.effectiveLanguage
        var updated = config
        var addedCount = 0

        for ruleSetIndex in updated.ruleSets.indices {
            let definition = updated.ruleSets[ruleSetIndex]
            let tag = ruleSetTag(definition.tag)
            guard !tag.isEmpty else { continue }

            let matchingRuleIndices = updated.hostRules.indices.filter { index in
                updated.hostRules[index].matchKind == .ruleSet
                    && updated.hostRules[index].values.contains(where: {
                        ruleSetTag($0) == tag
                    })
            }

            if matchingRuleIndices.isEmpty {
                guard definition.enabled else { continue }
                let displayName = L10n.ruleSetDisplayName(
                    tag: tag,
                    fallback: definition.displayName,
                    language: language
                )
                updated.hostRules.append(
                    HostRule(
                        enabled: true,
                        name: displayName,
                        matchKind: .ruleSet,
                        values: [tag],
                        target: definition.effectiveTarget
                    )
                )
                addedCount += 1
            } else {
                let hasEnabledRule = matchingRuleIndices.contains {
                    updated.hostRules[$0].enabled
                }
                updated.ruleSets[ruleSetIndex].enabled = hasEnabledRule
            }
        }

        guard updated != config else { return }
        mutateConfig(reload: true) { config in
            config = updated
        }
        if addedCount == 1 {
            statusMessage = L10n.t("status.enabled_ruleset_migrated", language)
        } else if addedCount > 1 {
            statusMessage = L10n.format(
                "status.enabled_rulesets_migrated",
                language,
                String(addedCount)
            )
        }
    }

    func removeRuleSet(id: UUID) {
        guard let originalIndex = config.ruleSets.firstIndex(where: { $0.id == id }) else {
            return
        }
        let removed = config.ruleSets[originalIndex]
        let tag = ruleSetTag(removed.tag)
        let removedHostRules: [(Int, HostRule)] = config.hostRules.enumerated().compactMap { index, rule in
            guard !tag.isEmpty,
                  rule.matchKind == .ruleSet,
                  rule.values.contains(where: { ruleSetTag($0) == tag }) else {
                return nil
            }
            return (index, rule)
        }

        mutateConfig(reload: true) { config in
            config.ruleSets.removeAll(where: { $0.id == id })
            guard !tag.isEmpty else { return }
            config.hostRules.removeAll { rule in
                rule.matchKind == .ruleSet
                    && rule.values.contains(where: { ruleSetTag($0) == tag })
            }
        }

        let language = config.settings.effectiveLanguage
        let displayName = L10n.ruleSetDisplayName(
            tag: removed.tag,
            fallback: removed.displayName,
            language: language
        )
        registerUndo(
            message: L10n.format("status.ruleset_removed", language, displayName)
        ) { [weak self] in
            guard let self else { return }
            self.mutateConfig(reload: true) { config in
                if !config.ruleSets.contains(where: { $0.id == removed.id }) {
                    let insertAt = min(originalIndex, config.ruleSets.count)
                    config.ruleSets.insert(removed, at: insertAt)
                }
                for (hostIndex, hostRule) in removedHostRules {
                    if !config.hostRules.contains(where: { $0.id == hostRule.id }) {
                        let insertAt = min(hostIndex, config.hostRules.count)
                        config.hostRules.insert(hostRule, at: insertAt)
                    }
                }
                if !tag.isEmpty {
                    self.syncRuleSetEnablement(in: &config, forTags: [tag])
                }
            }
        }
    }

    private func ruleSetTag(_ rawTag: String) -> String {
        rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func syncRuleSetEnablement(
        in config: inout NativeVPNConfig,
        forTags tags: Set<String>
    ) {
        let cleanedTags = Set(tags.map(ruleSetTag).filter { !$0.isEmpty })
        guard !cleanedTags.isEmpty else { return }

        for index in config.ruleSets.indices {
            let tag = ruleSetTag(config.ruleSets[index].tag)
            guard cleanedTags.contains(tag) else { continue }
            config.ruleSets[index].enabled = config.hostRules.contains { rule in
                rule.enabled
                    && rule.matchKind == .ruleSet
                    && rule.values.contains(where: { ruleSetTag($0) == tag })
            }
        }
    }

    // MARK: - Compiled Config, Export/Import

    func loadCompiledConfigPreview() {
        do {
            let compilation = try compileRuntime(mode: config.settings.tunnelMode)
            let object = try JSONSerialization.jsonObject(with: compilation.compiled.jsonData)
            let prettyData = try JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            compiledConfigPreview = String(data: prettyData, encoding: .utf8) ?? ""
            compileWarnings = compilation.compiled.warnings
        } catch {
            compiledConfigPreview = L10n.format(
                "preview.compile_error",
                language,
                error.localizedDescription
            )
            compileWarnings = []
        }
    }

    func exportConfigInteractively() {
        let language = config.settings.effectiveLanguage
        let panel = NSSavePanel()
        panel.title = L10n.t("panel.export_title", language)
        panel.nameFieldStringValue = "NativeVPN-config.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: url, options: [.atomic])
            statusMessage = L10n.t("status.config_exported", language)
        } catch {
            errorMessage = L10n.format(
                "error.config_export",
                language,
                error.localizedDescription
            )
        }
    }

    func importConfigInteractively() async {
        errorMessage = nil
        let panel = NSOpenPanel()
        let panelLanguage = config.settings.effectiveLanguage
        panel.title = L10n.t("panel.import_config_title", panelLanguage)
        panel.prompt = L10n.t("panel.import_prompt", panelLanguage)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let didStartScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try await Task.detached(priority: .userInitiated) {
                try Data(contentsOf: url, options: [.mappedIfSafe])
            }.value
            let decoded = try JSONDecoder().decode(NativeVPNConfig.self, from: data)

            let wasConnected = isConnected
            if wasConnected {
                await disconnect()
            }

            isBulkMutating = true
            config = decoded
            isBulkMutating = false
            pruneStalePingResults()
            didMigrateEnabledRuleSetsToHostRules = false
            saveConfigNow()
            compileWarnings = []
            statusMessage = L10n.t(
                "status.config_imported",
                decoded.settings.effectiveLanguage
            )

            if wasConnected, !isShuttingDown {
                await connect()
            }
        } catch {
            errorMessage = L10n.format(
                "error.config_import",
                panelLanguage,
                error.localizedDescription
            )
        }
    }

    // MARK: - System Proxy (Local Mode)

    func enableLocalSystemProxy() async {
        let language = config.settings.effectiveLanguage
        guard isConnected,
              activeTunnelMode == .systemProxy,
              let runner = localRunner else {
            errorMessage = L10n.t("error.system_proxy_requires_connection", language)
            return
        }
        let port = config.settings.mixedProxyPort
        let message = await runner.applySystemProxy(
            enabled: true,
            port: port,
            language: language
        )
        localStatus = runner.status()
        systemProxyConfigured = runner.hasConfiguredSystemProxy
        if runner.hasConfiguredSystemProxy {
            statusMessage = message
                ?? L10n.format(
                    "status.system_proxy_applied",
                    language,
                    String(port)
                )
        } else {
            errorMessage = message
                ?? L10n.t("error.system_proxy_apply", language)
        }
    }

    func disableLocalSystemProxy() async {
        guard let runner = localRunner else { return }
        let language = config.settings.effectiveLanguage
        let message = await runner.applySystemProxy(
            enabled: false,
            port: config.settings.mixedProxyPort,
            language: language
        )
        localStatus = runner.status()
        systemProxyConfigured = runner.hasConfiguredSystemProxy
        if let message {
            errorMessage = message
        } else {
            statusMessage = L10n.t("status.system_proxy_reset", language)
        }
    }

    // MARK: - LaunchDaemon Install / Uninstall

    func installDaemon() async {
        guard !daemonActionInProgress else { return }
        daemonActionInProgress = true
        daemonInstallHint = nil
        errorMessage = nil
        let language = config.settings.effectiveLanguage
        statusMessage = L10n.t("status.daemon_installing", language)
        defer { daemonActionInProgress = false }

        guard let scriptURL = PrivilegedScriptRunner.findScript(named: "install-daemon.sh") else {
            errorMessage = L10n.t("error.install_script_missing", language)
            return
        }

        do {
            let output = try await PrivilegedScriptRunner.run(scriptURL: scriptURL)
            await checkDaemonAvailabilityWithRetry()
            if daemonReachable {
                statusMessage = L10n.t("status.daemon_installed", language)
            } else {
                statusMessage = nonEmpty(output)
                    ?? L10n.t("status.daemon_install_completed", language)
            }
        } catch {
            handleDaemonScriptFailure(error, actionKey: "daemon.action.install")
        }
    }

    func uninstallDaemon() async {
        guard !daemonActionInProgress else { return }
        daemonActionInProgress = true
        daemonInstallHint = nil
        errorMessage = nil
        let language = config.settings.effectiveLanguage
        statusMessage = L10n.t("status.daemon_uninstalling", language)
        defer { daemonActionInProgress = false }

        if isConnected, activeTunnelMode == .tun {
            await disconnect()
        }

        guard let scriptURL = PrivilegedScriptRunner.findScript(named: "uninstall-daemon.sh") else {
            errorMessage = L10n.t("error.uninstall_script_missing", language)
            return
        }

        do {
            _ = try await PrivilegedScriptRunner.run(scriptURL: scriptURL)
            daemonReachable = false
            daemonStatus = nil
            statusMessage = L10n.t("status.daemon_uninstalled", language)
        } catch {
            handleDaemonScriptFailure(error, actionKey: "daemon.action.uninstall")
        }
    }

    @discardableResult
    private func appendUniqueAppRule(_ rule: AppRule) -> UUID? {
        let language = config.settings.effectiveLanguage
        if config.appRules.contains(where: { $0.matchType == rule.matchType }) {
            statusMessage = L10n.format(
                "status.app_rule_exists",
                language,
                rule.displayName
            )
            return nil
        }
        mutateConfig(reload: true) { config in
            config.appRules.append(rule)
        }
        statusMessage = L10n.format(
            "status.app_rule_added",
            language,
            rule.displayName
        )
        return rule.id
    }

    private static func extraPathKey(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        var path = URL(fileURLWithPath: expanded)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path.lowercased()
    }

    private func containingAppBundlePath(for path: String) -> String? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        if normalized.lowercased().hasSuffix(".app") {
            return normalized
        }
        guard let range = normalized.range(of: ".app/", options: [.caseInsensitive]) else {
            return nil
        }
        return String(normalized[..<range.lowerBound]) + ".app"
    }

    private func handleDaemonScriptFailure(
        _ error: Error,
        actionKey: String
    ) {
        let language = config.settings.effectiveLanguage
        let action = L10n.t(actionKey, language)
        let output: String
        let exitCode: Int32?
        if let scriptError = error as? PrivilegedScriptError {
            output = scriptError.output
            exitCode = scriptError.exitCode
        } else {
            output = error.localizedDescription
            exitCode = nil
        }

        let lower = "\(output) \(error.localizedDescription)".lowercased()
        let looksLikeCode5 = exitCode == 5
            || lower.contains("code = 5")
            || lower.contains("code 5")
            || lower.contains("eio")
            || lower.contains("input/output error")
            || lower.contains("bootstrap")

        if looksLikeCode5 {
            let hint = L10n.t("daemon.install_hint_code5", language)
            daemonInstallHint = hint
            errorMessage = L10n.format(
                "error.daemon_code5",
                language,
                action,
                hint
            )
            return
        }

        let detail = nonEmpty(String(output.suffix(1200)))
            ?? error.localizedDescription
        errorMessage = L10n.format(
            "error.daemon_action",
            language,
            action,
            detail
        )
    }

    private func checkDaemonAvailabilityWithRetry() async {
        for attempt in 0..<4 {
            await checkDaemonAvailability()
            if daemonReachable { return }
            if attempt < 3 {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

private func parseQuickHostRuleInput(
    _ rawInput: String,
    language: AppLanguage
) -> QuickHostRuleParseResult {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        return .invalid(L10n.t("rules.validation.enter_domain_ip", language))
    }

    if let ip = normalizedIPOrCIDR(trimmed) {
        return .valid(matchKind: .ipCIDR, value: ip)
    }

    if !trimmed.contains("://"),
       let slashIndex = trimmed.firstIndex(of: "/"),
       normalizedIPAddress(String(trimmed[..<slashIndex])) != nil {
        return .invalid(L10n.t("rules.validation.invalid_ip_cidr", language))
    }

    var candidate = trimmed
    if let schemeRange = candidate.range(of: "://") {
        let scheme = candidate[..<schemeRange.lowerBound].lowercased()
        guard scheme == "http" || scheme == "https" else {
            return .invalid(
                L10n.t("rules.validation.unsupported_scheme", language)
            )
        }
        candidate = String(candidate[schemeRange.upperBound...])
    }

    if let pathStart = candidate.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
        candidate = String(candidate[..<pathStart])
    }

    if candidate.hasPrefix("*.") {
        candidate.removeFirst(2)
    } else if candidate.hasPrefix(".") {
        candidate.removeFirst()
    } else if candidate.contains("*") {
        return .invalid(
            L10n.t("rules.validation.mask_prefix", language)
        )
    }

    guard !candidate.isEmpty else {
        return .invalid(L10n.t("rules.validation.enter_domain", language))
    }

    if let ip = normalizedIPOrCIDR(candidate) {
        return .valid(matchKind: .ipCIDR, value: ip)
    }

    if candidate.contains("@") {
        return .invalid(L10n.t("rules.validation.no_login", language))
    }
    if candidate.contains(":") {
        return .invalid(
            L10n.t("rules.validation.port_in_advanced", language)
        )
    }
    if candidate.contains(where: \.isWhitespace) {
        return .invalid(L10n.t("rules.validation.spaces", language))
    }

    while candidate.hasSuffix(".") {
        candidate.removeLast()
    }
    candidate = candidate.lowercased()

    guard candidate.count <= 253 else {
        return .invalid(L10n.t("rules.validation.too_long", language))
    }
    let labels = candidate
        .split(separator: ".", omittingEmptySubsequences: false)
        .map(String.init)
    guard labels.count >= 2 else {
        return .invalid(L10n.t("rules.validation.need_zone", language))
    }

    var allLabelsNumeric = true
    for label in labels {
        guard (1...63).contains(label.count),
              !label.hasPrefix("-"),
              !label.hasSuffix("-"),
              label.allSatisfy({ character in
                  character.isLetter || character.isNumber || character == "-"
              }) else {
            return .invalid(
                L10n.t("rules.validation.check_domain", language)
            )
        }
        if !label.allSatisfy({ $0.isNumber }) {
            allLabelsNumeric = false
        }
    }
    if allLabelsNumeric {
        return .invalid(L10n.t("rules.validation.invalid_ip_cidr", language))
    }

    return .valid(matchKind: .domainSuffix, value: candidate)
}

private func normalizedIPOrCIDR(_ raw: String) -> String? {
    var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !candidate.isEmpty else { return nil }

    if candidate.hasPrefix("["), let closingBracket = candidate.firstIndex(of: "]") {
        let hostStart = candidate.index(after: candidate.startIndex)
        let host = String(candidate[hostStart..<closingBracket])
        let afterBracket = candidate.index(after: closingBracket)
        let suffix = String(candidate[afterBracket...])
        if suffix.isEmpty {
            candidate = host
        } else if suffix.hasPrefix("/") {
            candidate = host + suffix
        } else {
            return nil
        }
    }

    let parts = candidate.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 1 || parts.count == 2 else { return nil }
    let host = String(parts[0])
    guard let parsed = normalizedIPAddress(host) else { return nil }
    let normalizedHost = parsed.family == 6 ? host.lowercased() : host

    guard parts.count == 2 else {
        return normalizedHost
    }
    guard let prefix = Int(parts[1]), (0...parsed.maxPrefix).contains(prefix) else {
        return nil
    }
    return "\(normalizedHost)/\(prefix)"
}

private func normalizedIPAddress(_ raw: String) -> (family: Int, maxPrefix: Int)? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }

    var address4 = in_addr()
    if inet_pton(AF_INET, value, &address4) == 1 {
        return (family: 4, maxPrefix: 32)
    }

    var address6 = in6_addr()
    if inet_pton(AF_INET6, value, &address6) == 1 {
        return (family: 6, maxPrefix: 128)
    }

    return nil
}

private func normalizedHostRuleValue(
    _ raw: String,
    matchKind: HostMatchKind
) -> String {
    var value = raw
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    guard matchKind == .domainSuffix else { return value }

    if value.hasPrefix("*.") {
        value.removeFirst(2)
    } else if value.hasPrefix(".") {
        value.removeFirst()
    }
    while value.hasSuffix(".") {
        value.removeLast()
    }
    return value
}

private enum PrivilegedScriptError: Error, LocalizedError, Sendable {
    case executionFailed(exitCode: Int32, output: String)

    var errorDescription: String? {
        switch self {
        case .executionFailed(let exitCode, let output):
            if output.isEmpty {
                return L10n.format(
                    "error.osascript_exit",
                    .auto,
                    String(exitCode)
                )
            }
            return output
        }
    }

    var exitCode: Int32? {
        switch self {
        case .executionFailed(let exitCode, _):
            return exitCode
        }
    }

    var output: String {
        switch self {
        case .executionFailed(_, let output):
            return output
        }
    }
}

private enum PrivilegedScriptRunner {
    struct ProcessResult: Sendable {
        let exitCode: Int32
        let output: String
    }

    static func findScript(named name: String) -> URL? {
        guard name == "install-daemon.sh" || name == "uninstall-daemon.sh" else {
            return nil
        }
        let fileManager = FileManager.default
        var candidates: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent(name))
        }
        candidates.append(
            URL(fileURLWithPath: fileManager.currentDirectoryPath)
                .appendingPathComponent("scripts")
                .appendingPathComponent(name)
        )
        return candidates.first {
            fileManager.isReadableFile(atPath: $0.path)
        }
    }

    static func run(scriptURL: URL) async throws -> String {
        // Only fixed bundled script paths reach this helper; no user input is interpolated.
        let shellCommand = "/bin/sh " + shellQuote(scriptURL.path)
        let appleScript = "do shell script \"\(appleScriptEscape(shellCommand))\" with administrator privileges"
        let result = await runProcess(
            executable: "/usr/bin/osascript",
            arguments: ["-e", appleScript]
        )
        guard result.exitCode == 0 else {
            throw PrivilegedScriptError.executionFailed(
                exitCode: result.exitCode,
                output: result.output
            )
        }
        return result.output
    }

    private static func runProcess(
        executable: String,
        arguments: [String]
    ) async -> ProcessResult {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                try process.run()
                let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let output = String(decoding: outputData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let errorOutput = String(decoding: errorData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let combined = [output, errorOutput]
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                return ProcessResult(
                    exitCode: process.terminationStatus,
                    output: combined
                )
            } catch {
                return ProcessResult(
                    exitCode: -1,
                    output: error.localizedDescription
                )
            }
        }.value
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
