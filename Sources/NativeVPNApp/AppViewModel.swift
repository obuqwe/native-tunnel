import AppKit
import Combine
import Foundation
import SharedIPC
import VPNCore

@MainActor
final class AppViewModel: ObservableObject {
    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected
        case disconnecting
        case failed(String)
    }

    struct CompiledRuntime {
        let compiled: CompiledSingBoxConfig
        let secret: String
        let emittedOutboundTags: Set<String>
        let globalProxyMembers: Set<String>
    }

    struct PendingUndo {
        let id = UUID()
        let message: String
        let restore: @MainActor () -> Void
    }

    @Published var config: NativeVPNConfig = NativeVPNConfig() {
        didSet {
            guard didFinishInitialLoad, !isBulkMutating, config != oldValue else {
                return
            }
            scheduleSave()
            if !suppressAutomaticReload,
               requiresCoreReload(from: oldValue, to: config) {
                scheduleReloadAfterConfigChange()
            }
        }
    }

    @Published var connectionState: ConnectionState = .disconnected
    @Published var daemonReachable = false
    @Published var daemonStatus: DaemonStatus?
    @Published var localStatus = LocalSystemProxyRunner.Status()
    @Published var corePhysFootprintBytes: UInt64 = 0
    @Published var uiPhysFootprintBytes: UInt64 = 0
    @Published var connections: [ClashConnection] = []
    @Published var downloadTotal: Int64 = 0
    @Published var uploadTotal: Int64 = 0
    @Published var recentLogs: [String] = []
    @Published var isConnectionsPaused: Bool = false
    @Published var serverDelays: [String: Int] = [:]
    @Published var pingingKeys: Set<String> = []
    @Published var failedPingKeys: Set<String> = []
    @Published var isPingingAll = false
    @Published var refreshingSubscriptionIDs: Set<UUID> = []
    @Published var isRefreshingAll = false
    @Published var daemonActionInProgress = false
    @Published var isConnectionsTabActive = false
    @Published var compiledConfigPreview = ""
    @Published var compileWarnings: [String] = []
    @Published var localCoreBinaryPath: String?
    @Published var systemProxyConfigured = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var pendingUndo: PendingUndo?
    @Published var daemonInstallHint: String?
    @Published var availableUpdate: AppUpdateInfo?
    @Published var isCheckingUpdates: Bool = false
    @Published var lastUpdateCheck: Date?
    @Published var updateStatusMessage: String?
    @Published var updateInstallState: AppUpdateInstallState = .idle
    @Published var showingUpdateInstallConfirmation: Bool = false
    @Published var isCommandKeyHeld: Bool = false
    @Published var relatedProcessesPrompt: RelatedProcessesPrompt?
    @Published var relatedProcessScanRuleIDs: Set<UUID> = []

    let ipcClient = IPCClient()
    let fetcher = SubscriptionFetcher.shared
    let appUpdater = AppUpdater()

    var localRunner: LocalSystemProxyRunner?
    var clashClient: ClashAPIClient?
    var activeRuntime: CompiledRuntime?
    var activeTunnelMode: TunnelMode?
    var activeClashPort: Int?
    var activeClashSecret: String?

    var statusPollTask: Task<Void, Never>?
    var connectionsPollTask: Task<Void, Never>?
    var logsPollTask: Task<Void, Never>?
    var autoUpdateTask: Task<Void, Never>?
    var backgroundUpdateCheckTask: Task<Void, Never>?
    var updateInstallTask: Task<Void, Never>?
    var saveDebounceTask: Task<Void, Never>?
    var reloadDebounceTask: Task<Void, Never>?
    var undoExpiryTask: Task<Void, Never>?
    var relatedProcessScanTasks: [UUID: Task<Void, Never>] = [:]
    var queuedRelatedProcessPrompts: [RelatedProcessesPrompt] = []

    var didFinishInitialLoad = false
    var isBulkMutating = false
    var suppressAutomaticReload = false
    var hasStarted = false
    var isReloading = false
    var isShuttingDown = false
    var didMigrateEnabledRuleSetsToHostRules = false
    var isAppCreationSheetPresented = false

    init() {
        var loadedConfig: NativeVPNConfig
        let loadError: String?
        let didBackfillRuleSets: Bool
        do {
            var persistedConfig = try ConfigStore.shared.load()
            didBackfillRuleSets = Self.backfillAddedDefaultRuleSets(in: &persistedConfig)
            loadedConfig = persistedConfig
            loadError = nil
        } catch {
            loadedConfig = NativeVPNConfig()
            didBackfillRuleSets = false
            loadError = L10n.format(
                "error.load_config",
                .auto,
                error.localizedDescription
            )
        }

        self.config = loadedConfig
        self.errorMessage = loadError
        self.uiPhysFootprintBytes = MemoryMetrics.currentProcessPhysFootprint()
        self.localCoreBinaryPath = LocalSystemProxyRunner.findSingBoxBinary()?.path
        self.didFinishInitialLoad = true
        if didBackfillRuleSets {
            saveConfigNow()
        }
    }

    private static func backfillAddedDefaultRuleSets(
        in config: inout NativeVPNConfig
    ) -> Bool {
        let requiredTags: Set<String> = [
            "geosite-cn",
            "geoip-cn",
            "geosite-ir",
            "geoip-ir",
            "geosite-telegram",
            "geosite-ai",
            "geosite-apple",
        ]
        var existingTags = Set(config.ruleSets.map {
            $0.tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        var didAppend = false

        for definition in NativeVPNConfig.defaultRuleSets() {
            let normalizedTag = definition.tag
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard requiredTags.contains(normalizedTag),
                  !existingTags.contains(normalizedTag) else {
                continue
            }
            var newDefinition = definition
            newDefinition.enabled = false
            config.ruleSets.append(newDefinition)
            existingTags.insert(normalizedTag)
            didAppend = true
        }
        return didAppend
    }

    var language: AppLanguage {
        config.settings.effectiveLanguage
    }

    var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    /// Maps internal sing-box outbound/group tags to human-readable server/subscription names.
    func outboundDisplayNames() -> [String: String] {
        var names: [String: String] = [
            "direct": L10n.t("route.direct", language),
            "block": L10n.t("route.block", language),
            "global-proxy": L10n.t("route.globalProxy", language),
        ]
        if let compiled = activeRuntime?.compiled {
            var nodeNameByKey: [String: String] = [:]
            for sub in config.subscriptions {
                for node in sub.nodes {
                    nodeNameByKey[node.nodeKey] = node.name
                }
            }
            for (nodeKey, tag) in compiled.outboundTagsByNodeKey {
                if let name = nodeNameByKey[nodeKey] {
                    names[tag] = name
                }
            }
            for sub in config.subscriptions {
                if let autoTag = compiled.subscriptionAutoTags[sub.id] {
                    names[autoTag] = "\(sub.name) (\(L10n.t("subscriptions.auto_fastest", language)))"
                }
                if let selectTag = compiled.subscriptionSelectTags[sub.id] {
                    names[selectTag] = sub.name
                }
            }
        }
        return names
    }

    var isBusy: Bool {
        switch connectionState {
        case .connecting, .disconnecting:
            return true
        default:
            return false
        }
    }

    var connectionStatusTitle: String {
        switch connectionState {
        case .disconnected:
            return L10n.t("connection.state.disconnected", language)
        case .connecting:
            return L10n.t("connection.state.connecting", language)
        case .connected:
            return L10n.t("connection.state.connected", language)
        case .disconnecting:
            return L10n.t("connection.state.disconnecting", language)
        case .failed:
            return L10n.t("connection.state.failed", language)
        }
    }

    var corePID: Int32? {
        switch activeTunnelMode {
        case .tun:
            return daemonStatus?.corePID
        case .systemProxy:
            return localStatus.pid
        case .none:
            return nil
        }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        refreshUIMemory()
        localCoreBinaryPath = LocalSystemProxyRunner.findSingBoxBinary()?.path

        Task { [weak self] in
            await self?.checkDaemonAvailability()
        }
        startAutoUpdateLoopIfNeeded()
        startBackgroundUpdateChecker()
    }

    func toggleConnection() async {
        switch connectionState {
        case .connected:
            await disconnect()
        case .disconnected, .failed:
            await connect()
        case .connecting, .disconnecting:
            break
        }
    }

    func connect() async {
        guard !isBusy, !isConnected else { return }

        let mode = config.settings.tunnelMode
        errorMessage = nil
        statusMessage = nil
        connectionState = .connecting
        localCoreBinaryPath = LocalSystemProxyRunner.findSingBoxBinary()?.path
        let compileSnapshot = config

        do {
            let runtime = try compileRuntime(mode: mode)
            activeRuntime = runtime
            activeTunnelMode = mode
            compileWarnings = runtime.compiled.warnings

            switch mode {
            case .tun:
                let killSwitchEnabled = config.settings.effectiveKillSwitchEnabled
                let payload = StartPayload(
                    configJSON: runtime.compiled.jsonData,
                    memoryLimitMB: max(1, config.settings.memoryLimitMB),
                    gogc: max(1, config.settings.gogc),
                    enableSystemProxy: false,
                    systemProxyPort: nil,
                    killSwitchEnabled: killSwitchEnabled,
                    killSwitchAllowedIPs: killSwitchEnabled
                        ? killSwitchAllowedHosts()
                        : nil,
                    killSwitchTunInterface: config.settings.tunInterfaceName
                )
                let response = try await ipcClient.send(.start(payload))
                try applyDaemonResponse(response, fallbackSecret: runtime.secret)

            case .systemProxy:
                let runner = LocalSystemProxyRunner()
                let status = try await runner.start(
                    configJSON: runtime.compiled.jsonData,
                    memoryLimitMB: config.settings.memoryLimitMB,
                    gogc: config.settings.gogc,
                    mixedProxyPort: config.settings.mixedProxyPort,
                    applySystemProxy: true,
                    language: config.settings.effectiveLanguage
                )
                localRunner = runner
                localStatus = status
                systemProxyConfigured = status.systemProxyEnabled
                corePhysFootprintBytes = status.physFootprintBytes
                configureClashClient(
                    port: config.settings.clashAPIPort,
                    secret: runtime.secret
                )
                connectionState = .connected
                let language = config.settings.effectiveLanguage
                let port = String(config.settings.mixedProxyPort)
                statusMessage = status.systemProxyEnabled
                    ? L10n.format("status.connected_system_proxy", language, port)
                    : L10n.format("status.local_mixed_proxy", language, port)
            }

            if isConnected {
                startStatusPolling()
                if isConnectionsTabActive {
                    startConnectionsPolling()
                    startLogsPolling()
                }
                if requiresCoreReload(from: compileSnapshot, to: config),
                   activeTunnelMode == config.settings.tunnelMode {
                    scheduleReloadAfterConfigChange()
                }
            }
        } catch {
            cleanupRuntimeState()
            let message = friendlyConnectionError(error: error, mode: mode)
            connectionState = .failed(message)
            errorMessage = message
        }
    }

    func disconnect() async {
        guard connectionState != .disconnecting else { return }
        let wasConnected = isConnected
        let mode = activeTunnelMode ?? config.settings.tunnelMode
        let language = config.settings.effectiveLanguage

        connectionState = .disconnecting
        stopAllPolling()

        switch mode {
        case .tun:
            do {
                let response = try await ipcClient.send(.stop)
                if case .ok(let status) = response {
                    daemonReachable = true
                    daemonStatus = status
                }
            } catch {
                if wasConnected {
                    errorMessage = L10n.format(
                        "error.stop_daemon",
                        language,
                        error.localizedDescription
                    )
                }
            }

        case .systemProxy:
            if let runner = localRunner {
                await runner.stop(
                    resetSystemProxy: runner.hasConfiguredSystemProxy,
                    language: language
                )
            }
            localRunner = nil
            localStatus = LocalSystemProxyRunner.Status()
        }

        cleanupRuntimeState()
        connectionState = .disconnected
        if errorMessage == nil {
            statusMessage = L10n.t("connection.state.disconnected", language)
        }
    }

    func setRoutingMode(_ mode: RoutingMode) {
        guard config.settings.routingMode != mode else { return }
        mutateConfig(reload: true) { config in
            config.settings.routingMode = mode
        }
    }

    func setLanguage(_ language: AppLanguage) {
        guard config.settings.language != language else { return }
        statusMessage = nil
        errorMessage = nil
        daemonInstallHint = nil
        mutateConfig(reload: false) { config in
            config.settings.language = language
        }
    }

    func changeTunnelMode(to mode: TunnelMode) async {
        guard !isBusy, config.settings.tunnelMode != mode else { return }
        let wasConnected = isConnected
        mutateConfig(reload: false) { config in
            config.settings.tunnelMode = mode
        }
        let language = config.settings.effectiveLanguage
        statusMessage = mode == .tun
            ? L10n.t("status.tunnel_selected", language)
            : L10n.t("status.system_proxy_selected", language)
        if wasConnected {
            await disconnect()
            await connect()
        }
    }

    func refreshUIMemory() {
        uiPhysFootprintBytes = MemoryMetrics.currentProcessPhysFootprint()
    }

    func refreshRuntimeStatusNow() async {
        refreshUIMemory()
        if isConnected {
            await refreshRuntimeStatus()
        } else {
            await checkDaemonAvailability()
        }
    }

    func checkDaemonAvailability() async {
        do {
            let response = try await ipcClient.send(.ping)
            if case .pong = response {
                daemonReachable = true
                if let statusResp = try? await ipcClient.send(.status),
                   case .ok(let status) = statusResp {
                    daemonStatus = status
                    corePhysFootprintBytes = status.corePhysFootprintBytes
                    if status.isRunning && !isConnected && !isBusy {
                        activeTunnelMode = .tun
                        if let port = status.clashAPIPort,
                           let secret = status.clashAPISecret,
                           !secret.isEmpty {
                            configureClashClient(port: port, secret: secret)
                        }
                        connectionState = .connected
                        startStatusPolling()
                    }
                }
            } else {
                daemonReachable = false
            }
        } catch {
            daemonReachable = false
        }
    }

    func setConnectionsTabActive(_ active: Bool) {
        guard isConnectionsTabActive != active else { return }
        isConnectionsTabActive = active

        if active {
            if isConnected {
                startConnectionsPolling()
                startLogsPolling()
            }
        } else {
            stopConnectionsPolling()
            stopLogsPolling()
            connections = []
            downloadTotal = 0
            uploadTotal = 0
            recentLogs = []
        }
    }

    func closeAllConnections() async {
        let language = config.settings.effectiveLanguage
        guard let client = clashClient, isConnected else {
            errorMessage = L10n.t("error.connections_require_active", language)
            return
        }
        do {
            try await client.closeAllConnections()
            connections = []
            downloadTotal = 0
            uploadTotal = 0
            statusMessage = L10n.t("status.connections_closed", language)
        } catch {
            errorMessage = L10n.format(
                "error.close_connections",
                language,
                error.localizedDescription
            )
        }
    }

    func dismissMessages() {
        errorMessage = nil
        statusMessage = nil
        clearPendingUndo()
    }

    func registerUndo(
        message: String,
        restore: @escaping @MainActor () -> Void
    ) {
        undoExpiryTask?.cancel()
        undoExpiryTask = nil
        pendingUndo = PendingUndo(message: message, restore: restore)
        statusMessage = nil
    }

    func performUndo() {
        guard let entry = pendingUndo else { return }
        clearPendingUndo()
        entry.restore()
        statusMessage = L10n.t("status.undo_restored", language)
    }

    func clearPendingUndo() {
        undoExpiryTask?.cancel()
        undoExpiryTask = nil
        pendingUndo = nil
    }

    func selectedServerSummary(for subscription: VPNCore.Subscription) -> String {
        guard let selectedKey = subscription.selectedNodeKey,
              let node = subscription.nodes.first(where: { $0.nodeKey == selectedKey }) else {
            return L10n.t("subscriptions.auto_fastest", language)
        }
        let pingKey = Self.pingKey(subscriptionID: subscription.id, nodeKey: node.nodeKey)
        if let delay = serverDelays[pingKey] {
            let ms = L10n.format("common.unit.ms", language, String(delay))
            return "\(node.name) (\(ms))"
        }
        return node.name
    }

    func shutdown() async {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        stopAllPolling()
        autoUpdateTask?.cancel()
        autoUpdateTask = nil
        backgroundUpdateCheckTask?.cancel()
        backgroundUpdateCheckTask = nil
        for task in relatedProcessScanTasks.values {
            task.cancel()
        }
        relatedProcessScanTasks.removeAll()
        relatedProcessScanRuleIDs.removeAll()
        queuedRelatedProcessPrompts.removeAll()
        relatedProcessesPrompt = nil
        reloadDebounceTask?.cancel()
        reloadDebounceTask = nil
        saveConfigNow()
        if isConnected || isBusy {
            await disconnect()
        }
        if let runner = localRunner {
            await runner.stop(
                resetSystemProxy: runner.hasConfiguredSystemProxy,
                language: language
            )
            localRunner = nil
        }
        stopAllPolling()
    }

    // MARK: - Config Persistence

    func mutateConfig(
        reload: Bool,
        immediateSave: Bool = true,
        _ mutate: (inout NativeVPNConfig) -> Void
    ) {
        var updated = config
        mutate(&updated)
        guard updated != config else { return }
        let previous = config

        isBulkMutating = true
        config = updated
        isBulkMutating = false

        if immediateSave {
            saveConfigNow()
        } else {
            scheduleSave()
        }

        if reload, requiresCoreReload(from: previous, to: updated) {
            scheduleReloadAfterConfigChange()
        }
    }

    func saveConfigNow() {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        do {
            try ConfigStore.shared.save(config)
        } catch {
            errorMessage = L10n.format(
                "error.save_config",
                language,
                error.localizedDescription
            )
        }
    }

    func scheduleSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.saveConfigNow()
        }
    }

    func requiresCoreReload(
        from old: NativeVPNConfig,
        to new: NativeVPNConfig
    ) -> Bool {
        let oldSettings = old.settings
        let newSettings = new.settings
        if oldSettings.tunnelMode != newSettings.tunnelMode
            || oldSettings.routingMode != newSettings.routingMode
            || oldSettings.defaultUnmatchedDirect != newSettings.defaultUnmatchedDirect
            || oldSettings.memoryLimitMB != newSettings.memoryLimitMB
            || oldSettings.gogc != newSettings.gogc
            || oldSettings.mixedProxyPort != newSettings.mixedProxyPort
            || oldSettings.clashAPIPort != newSettings.clashAPIPort
            || oldSettings.tunInterfaceName != newSettings.tunInterfaceName
            || oldSettings.effectiveKillSwitchEnabled
                != newSettings.effectiveKillSwitchEnabled
            || oldSettings.dns != newSettings.dns
            || oldSettings.effectivePingTestURL != newSettings.effectivePingTestURL {
            return true
        }
        if old.activeGlobalTarget != new.activeGlobalTarget
            || old.appRules != new.appRules
            || old.hostRules != new.hostRules
            || old.ruleSets != new.ruleSets {
            return true
        }
        if old.subscriptions.count != new.subscriptions.count {
            return true
        }
        for (lhs, rhs) in zip(old.subscriptions, new.subscriptions) {
            if lhs.id != rhs.id
                || lhs.enabled != rhs.enabled
                || lhs.selectedNodeKey != rhs.selectedNodeKey
                || lhs.nodes != rhs.nodes {
                return true
            }
        }
        return false
    }

    func scheduleReloadAfterConfigChange() {
        reloadDebounceTask?.cancel()
        guard isConnected, activeTunnelMode == config.settings.tunnelMode else {
            return
        }
        reloadDebounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.isConnected else {
                return
            }
            await self.reloadActiveConfiguration()
        }
    }

    func reloadActiveConfiguration() async {
        guard isConnected, let mode = activeTunnelMode else { return }
        guard mode == config.settings.tunnelMode else { return }
        let language = config.settings.effectiveLanguage

        isReloading = true
        defer { isReloading = false }

        do {
            let runtime = try compileRuntime(mode: mode)
            switch mode {
            case .tun:
                let killSwitchEnabled = config.settings.effectiveKillSwitchEnabled
                let payload = StartPayload(
                    configJSON: runtime.compiled.jsonData,
                    memoryLimitMB: max(1, config.settings.memoryLimitMB),
                    gogc: max(1, config.settings.gogc),
                    enableSystemProxy: false,
                    systemProxyPort: nil,
                    killSwitchEnabled: killSwitchEnabled,
                    killSwitchAllowedIPs: killSwitchEnabled
                        ? killSwitchAllowedHosts()
                        : nil,
                    killSwitchTunInterface: config.settings.tunInterfaceName
                )
                let response = try await ipcClient.send(.reload(payload))
                try applyDaemonResponse(response, fallbackSecret: runtime.secret)
                activeRuntime = runtime
                compileWarnings = runtime.compiled.warnings

            case .systemProxy:
                guard let runner = localRunner else {
                    await disconnect()
                    return
                }
                let status = try await runner.reload(
                    configJSON: runtime.compiled.jsonData,
                    memoryLimitMB: config.settings.memoryLimitMB,
                    gogc: config.settings.gogc,
                    mixedProxyPort: config.settings.mixedProxyPort,
                    language: language
                )
                localStatus = status
                activeRuntime = runtime
                compileWarnings = runtime.compiled.warnings
                configureClashClient(
                    port: config.settings.clashAPIPort,
                    secret: runtime.secret
                )
            }

            errorMessage = nil
            connections = []
            downloadTotal = 0
            uploadTotal = 0
            statusMessage = L10n.t("status.settings_applied", language)
            startStatusPolling()
        } catch {
            let friendly = friendlyConnectionError(error: error, mode: mode)
            errorMessage = L10n.format(
                "error.apply_settings",
                language,
                friendly
            )
            if mode == .systemProxy {
                if let runner = localRunner {
                    await runner.stop(
                        resetSystemProxy: runner.hasConfiguredSystemProxy,
                        language: language
                    )
                    localRunner = nil
                }
                cleanupRuntimeState()
                connectionState = .failed(friendly)
                stopAllPolling()
            }
        }
    }

    /// Collects endpoints from enabled subscriptions, prioritizing each
    /// subscription's selected node before all remaining nodes.
    func killSwitchAllowedHosts() -> [String] {
        var hosts: [String] = []
        var seen = Set<String>()

        func appendHost(_ rawHost: String) {
            var normalized = rawHost.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if normalized.hasPrefix("["),
               normalized.hasSuffix("]"),
               normalized.count > 2 {
                normalized.removeFirst()
                normalized.removeLast()
            }
            guard !normalized.isEmpty else { return }
            let key = normalized.lowercased()
            guard seen.insert(key).inserted else { return }
            hosts.append(normalized)
        }

        let enabledSubscriptions = config.subscriptions.filter(\.enabled)
        for subscription in enabledSubscriptions {
            guard let selectedKey = subscription.selectedNodeKey,
                  let selectedNode = subscription.nodes.first(where: {
                      $0.nodeKey == selectedKey
                  }) else {
                continue
            }
            appendHost(selectedNode.server)
        }
        for subscription in enabledSubscriptions {
            for node in subscription.nodes {
                appendHost(node.server)
            }
        }
        return hosts
    }

    // MARK: - Runtime Compilation & Clash API

    func compileRuntime(mode: TunnelMode) throws -> CompiledRuntime {
        let secret = LocalSystemProxyRunner.generateClashAPISecret()
        let cachePath: String
        let ruleSetsPath: String

        switch mode {
        case .tun:
            cachePath = IPCConstants.daemonRunDir + "/cache.db"
            ruleSetsPath = IPCConstants.daemonRuleSetDir
        case .systemProxy:
            cachePath = LocalSystemProxyRunner.cacheFilePath
            ruleSetsPath = LocalSystemProxyRunner.rulesetsDirectory
        }

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: secret,
            cacheFilePath: cachePath,
            ruleSetsDirectory: ruleSetsPath
        )
        return Self.makeRuntime(compiled: compiled, secret: secret)
    }

    func configureClashClient(port: Int, secret: String) {
        guard (1...65535).contains(port), !secret.isEmpty else {
            clashClient = nil
            activeClashPort = nil
            activeClashSecret = nil
            return
        }
        if activeClashPort == port,
           activeClashSecret == secret,
           clashClient != nil {
            return
        }
        clashClient = ClashAPIClient(port: port, secret: secret)
        activeClashPort = port
        activeClashSecret = secret
    }

    // MARK: - Polling

    func startStatusPolling() {
        statusPollTask?.cancel()
        statusPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected else { return }
                await self.refreshRuntimeStatus()
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return
                }
            }
        }
    }

    func stopStatusPolling() {
        statusPollTask?.cancel()
        statusPollTask = nil
    }

    func refreshRuntimeStatus() async {
        refreshUIMemory()
        guard isConnected, !isReloading, let mode = activeTunnelMode else { return }
        let language = config.settings.effectiveLanguage

        switch mode {
        case .tun:
            do {
                let response = try await ipcClient.send(.status)
                guard !isReloading else { return }
                switch response {
                case .ok(let status):
                    daemonReachable = true
                    daemonStatus = status
                    corePhysFootprintBytes = status.corePhysFootprintBytes
                    if let port = status.clashAPIPort,
                       let secret = status.clashAPISecret {
                        configureClashClient(port: port, secret: secret)
                    }
                    if !status.isRunning {
                        let message = status.lastError
                            ?? L10n.t("error.singbox_stopped", language)
                        cleanupRuntimeState()
                        connectionState = .failed(message)
                        errorMessage = message
                        stopAllPolling()
                    }
                case .error(_, let message):
                    cleanupRuntimeState()
                    connectionState = .failed(message)
                    errorMessage = message
                    stopAllPolling()
                default:
                    break
                }
            } catch {
                daemonReachable = false
                cleanupRuntimeState()
                connectionState = .failed(
                    L10n.t("error.daemon_connection_lost", language)
                )
                errorMessage = L10n.format(
                    "error.daemon_connection_lost_detail",
                    language,
                    error.localizedDescription
                )
                stopAllPolling()
            }

        case .systemProxy:
            guard let runner = localRunner else { return }
            let status = runner.status()
            localStatus = status
            corePhysFootprintBytes = status.physFootprintBytes
            systemProxyConfigured = status.systemProxyEnabled
            if !status.isRunning {
                let message = status.lastError
                    ?? L10n.t("error.local_singbox_stopped", language)
                await runner.stop(
                    resetSystemProxy: runner.hasConfiguredSystemProxy,
                    language: language
                )
                localRunner = nil
                cleanupRuntimeState()
                connectionState = .failed(message)
                errorMessage = message
                stopAllPolling()
            }
        }
    }

    func startConnectionsPolling() {
        connectionsPollTask?.cancel()
        guard isConnectionsTabActive, isConnected else { return }
        connectionsPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.isConnectionsTabActive,
                      self.isConnected else {
                    return
                }
                await self.refreshConnections()
                do {
                    try await Task.sleep(for: .milliseconds(1000))
                } catch {
                    return
                }
            }
        }
    }

    func stopConnectionsPolling() {
        connectionsPollTask?.cancel()
        connectionsPollTask = nil
    }

    func refreshConnections() async {
        guard isConnected, isConnectionsTabActive, let client = clashClient else {
            connections = []
            downloadTotal = 0
            uploadTotal = 0
            return
        }
        guard !isConnectionsPaused else { return }
        do {
            let snapshot = try await client.fetchConnections()
            guard isConnected, isConnectionsTabActive, !isConnectionsPaused else { return }
            let sorted = snapshot.connections.sorted { lhs, rhs in
                let lStart = lhs.start ?? ""
                let rStart = rhs.start ?? ""
                if lStart != rStart {
                    return lStart > rStart
                }
                return lhs.id > rhs.id
            }
            if connections != sorted {
                connections = sorted
            }
            if downloadTotal != snapshot.downloadTotal {
                downloadTotal = snapshot.downloadTotal
            }
            if uploadTotal != snapshot.uploadTotal {
                uploadTotal = snapshot.uploadTotal
            }
        } catch {
            // Transient loopback errors are ignored while polling.
        }
    }

    func startLogsPolling() {
        logsPollTask?.cancel()
        guard isConnectionsTabActive, isConnected else { return }
        logsPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.isConnectionsTabActive,
                      self.isConnected else {
                    return
                }
                await self.refreshRecentLogs()
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return
                }
            }
        }
    }

    func stopLogsPolling() {
        logsPollTask?.cancel()
        logsPollTask = nil
    }

    func refreshRecentLogs() async {
        guard isConnected, isConnectionsTabActive else {
            recentLogs = []
            return
        }
        guard !isConnectionsPaused else { return }
        switch activeTunnelMode {
        case .tun:
            do {
                let response = try await ipcClient.send(.recentLogs(limit: 500))
                guard isConnected, isConnectionsTabActive, !isConnectionsPaused else { return }
                if case .logs(let lines) = response {
                    let trimmed = Array(lines.suffix(500))
                    if recentLogs != trimmed {
                        recentLogs = trimmed
                    }
                }
            } catch {
                // Polling is best-effort.
            }
        case .systemProxy:
            if isConnectionsTabActive {
                let trimmed = localRunner?.recentLogs(limit: 500) ?? []
                if recentLogs != trimmed {
                    recentLogs = trimmed
                }
            }
        case .none:
            recentLogs = []
        }
    }

    func stopAllPolling() {
        stopStatusPolling()
        stopConnectionsPolling()
        stopLogsPolling()
    }

    // MARK: - Helpers

    func applyDaemonResponse(
        _ response: DaemonResponse,
        fallbackSecret: String
    ) throws {
        let language = config.settings.effectiveLanguage
        switch response {
        case .ok(let status):
            daemonReachable = true
            daemonStatus = status
            corePhysFootprintBytes = status.corePhysFootprintBytes
            if let port = status.clashAPIPort,
               let secret = status.clashAPISecret,
               !secret.isEmpty {
                configureClashClient(port: port, secret: secret)
            } else {
                configureClashClient(
                    port: config.settings.clashAPIPort,
                    secret: fallbackSecret
                )
            }
            guard status.isRunning else {
                let message = status.lastError
                    ?? L10n.t("error.singbox_not_running", language)
                throw RuntimeError.daemonRejected(code: "CORE", message: message)
            }
            errorMessage = nil
            connectionState = .connected
            statusMessage = L10n.t("status.connected_tun", language)

        case .error(let code, let message):
            throw RuntimeError.daemonRejected(code: code, message: message)

        default:
            throw IPCClientError.unexpectedResponse
        }
    }

    func cleanupRuntimeState() {
        activeRuntime = nil
        activeTunnelMode = nil
        clashClient = nil
        activeClashPort = nil
        activeClashSecret = nil
        corePhysFootprintBytes = 0
        connections = []
        downloadTotal = 0
        uploadTotal = 0
        recentLogs = []
        systemProxyConfigured = false
        localStatus = LocalSystemProxyRunner.Status()
    }

    func clearPingData(for subscriptionID: UUID) {
        let prefix = "\(subscriptionID.uuidString.lowercased())|"
        serverDelays = serverDelays.filter { !$0.key.hasPrefix(prefix) }
        failedPingKeys = failedPingKeys.filter { !$0.hasPrefix(prefix) }
        pingingKeys = pingingKeys.filter { !$0.hasPrefix(prefix) }
    }

    private func friendlyConnectionError(error: Error, mode: TunnelMode) -> String {
        if let ipcError = error as? IPCClientError {
            switch ipcError {
            case .daemonUnavailable:
                return L10n.t("error.daemon_unavailable_hint", language)
            default:
                return ipcError.message(language: language)
            }
        }
        if let runtimeError = error as? RuntimeError {
            return runtimeError.message(language: language)
        }
        if mode == .systemProxy, let localError = error as? LocalRunnerError {
            return localError.message(language: language)
        }
        return error.localizedDescription
    }

    private static func makeRuntime(
        compiled: CompiledSingBoxConfig,
        secret: String
    ) -> CompiledRuntime {
        var emittedTags = Set<String>()
        var globalMembers = Set<String>()

        if let root = try? JSONSerialization.jsonObject(with: compiled.jsonData) as? [String: Any] {
            for key in ["outbounds", "endpoints"] {
                if let items = root[key] as? [[String: Any]] {
                    for item in items {
                        if let tag = item["tag"] as? String {
                            emittedTags.insert(tag)
                        }
                    }
                }
            }
            if let outbounds = root["outbounds"] as? [[String: Any]],
               let global = outbounds.first(where: { ($0["tag"] as? String) == "global-proxy" }),
               let members = global["outbounds"] as? [String] {
                globalMembers = Set(members)
            }
        }

        return CompiledRuntime(
            compiled: compiled,
            secret: secret,
            emittedOutboundTags: emittedTags,
            globalProxyMembers: globalMembers
        )
    }
}

enum RuntimeError: Error, LocalizedError, Sendable {
    case daemonRejected(code: String, message: String)

    var errorDescription: String? {
        message(language: .auto)
    }

    func message(language: AppLanguage) -> String {
        switch self {
        case .daemonRejected(let code, let message):
            if message.isEmpty {
                return L10n.format("error.daemon_rejected", language, code)
            }
            return L10n.format("error.with_code", language, message, code)
        }
    }
}

enum SingBoxTagHelper {
    nonisolated static func nodeTag(
        subscriptionID: UUID,
        node: ServerNode
    ) -> String {
        let subShort = shortSubscriptionID(subscriptionID)
        let sourceName = nonEmpty(node.strippedName)
            ?? nonEmpty(node.name)
            ?? "node"

        var slug = ""
        var lastWasDash = false
        for byte in sourceName.lowercased().utf8 {
            if (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) {
                if let scalar = UnicodeScalar(Int(byte)) {
                    slug.unicodeScalars.append(scalar)
                }
                lastWasDash = false
            } else if !slug.isEmpty, !lastWasDash {
                slug.append("-")
                lastWasDash = true
            }
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.count > 24 {
            slug = String(slug.prefix(24))
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        if slug.isEmpty {
            slug = "node"
        }

        let hashInput = "\(subscriptionID.uuidString.lowercased())|\(node.nodeKey)"
        let hash = String(fnv1a64Hex(hashInput).prefix(8))
        return "node_\(subShort)_\(slug)_\(hash)"
    }

    nonisolated static func subscriptionSelectTag(_ subscriptionID: UUID) -> String {
        "sub_\(shortSubscriptionID(subscriptionID))__select"
    }

    nonisolated static func subscriptionAutoTag(_ subscriptionID: UUID) -> String {
        "sub_\(shortSubscriptionID(subscriptionID))__auto"
    }

    private nonisolated static func shortSubscriptionID(_ id: UUID) -> String {
        let compact = id.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return String(compact.prefix(8))
    }

    private nonisolated static func fnv1a64Hex(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }

    private nonisolated static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
