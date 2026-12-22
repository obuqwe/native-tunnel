import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers
import VPNCore

private struct PingOutcome: Sendable {
    let key: String
    let delay: Int?
    let generation: UInt64
}

@MainActor
private final class PingBatchBuffer {
    private unowned let owner: AppViewModel
    private var pendingStarts: [String: UInt64] = [:]
    private var pendingOutcomes: [PingOutcome] = []

    init(owner: AppViewModel) {
        self.owner = owner
    }

    func start(_ key: String, generation: UInt64) {
        pendingStarts[key] = generation
    }

    func finish(_ outcome: PingOutcome) {
        if pendingStarts[outcome.key] == outcome.generation {
            pendingStarts.removeValue(forKey: outcome.key)
        }
        pendingOutcomes.append(outcome)
    }

    func flush() {
        guard !pendingStarts.isEmpty || !pendingOutcomes.isEmpty else {
            return
        }

        let starts = pendingStarts
        pendingStarts.removeAll(keepingCapacity: true)
        let outcomes = pendingOutcomes
        pendingOutcomes.removeAll(keepingCapacity: true)

        let validKeys = owner.validPingKeys()
        var delays = owner.serverDelays
        var failed = owner.failedPingKeys
        var pinging = owner.pingingKeys

        // Apply starts BEFORE outcomes so a ping completing within the same batch
        // does not get stuck in `pingingKeys`. Only apply starts whose generation is still current.
        for (key, generation) in starts where validKeys.contains(key) && owner.pingGenerationByKey[key] == generation {
            pinging.insert(key)
            failed.remove(key)
        }
        for outcome in outcomes {
            // Drop stale outcomes from superseded or invalidated ping runs
            guard owner.pingGenerationByKey[outcome.key] == outcome.generation else {
                continue
            }
            owner.pingInFlightKeys.remove(outcome.key)
            pinging.remove(outcome.key)
            guard validKeys.contains(outcome.key) else {
                delays.removeValue(forKey: outcome.key)
                failed.remove(outcome.key)
                continue
            }
            if let delay = outcome.delay, delay > 0 {
                delays[outcome.key] = delay
                failed.remove(outcome.key)
            } else {
                delays.removeValue(forKey: outcome.key)
                failed.insert(outcome.key)
            }
        }

        if delays != owner.serverDelays {
            owner.serverDelays = delays
        }
        if failed != owner.failedPingKeys {
            owner.failedPingKeys = failed
        }
        if pinging != owner.pingingKeys {
            owner.pingingKeys = pinging
        }
    }
}

extension AppViewModel {
    nonisolated static func pingKey(
        subscriptionID: UUID,
        nodeKey: String
    ) -> String {
        "\(subscriptionID.uuidString.lowercased())|\(nodeKey)"
    }

    func subscription(withID id: UUID) -> Subscription? {
        config.subscriptions.first(where: { $0.id == id })
    }

    func setServerSortOrder(_ order: ServerSortOrder) {
        mutateConfig(reload: false) { config in
            config.settings.serverSortOrder = order
        }
    }

    func sortedNodes(for subscription: Subscription) -> [ServerNode] {
        var seen = Set<String>()
        let unique = subscription.nodes.filter { node in
            seen.insert(node.nodeKey).inserted
        }
        let order = config.settings.effectiveServerSortOrder
        guard order != .original else { return unique }

        return Array(unique.enumerated())
            .sorted { lhs, rhs in
                let comparison = compareServerNodes(
                    lhs.element,
                    rhs.element,
                    order: order,
                    subscriptionID: subscription.id
                )
                if comparison != .orderedSame {
                    return comparison == .orderedAscending
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    func addSubscription(urlString: String) async {
        errorMessage = nil
        let language = config.settings.effectiveLanguage
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            errorMessage = L10n.t("error.subscription_url", language)
            return
        }

        if let existing = config.subscriptions.first(where: {
            $0.url?.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
        }) {
            await updateSubscription(id: existing.id)
            return
        }

        let name = host.replacingOccurrences(of: "www.", with: "")
        let newSubscription = Subscription(
            name: name,
            url: trimmed,
            enabled: true,
            userAgentPreset: .happ,
            autoUpdateIntervalHours: 24
        )
        mutateConfig(reload: false) { config in
            config.subscriptions.append(newSubscription)
        }
        statusMessage = L10n.t("status.subscription_added", language)
        await updateSubscription(id: newSubscription.id)
    }

    @discardableResult
    func updateSubscription(
        id: UUID,
        notifyOnError: Bool = true,
        reload: Bool = true
    ) async -> Bool {
        guard let subscription = subscription(withID: id) else { return false }
        let language = config.settings.effectiveLanguage
        guard let urlString = nonEmpty(subscription.url),
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            if notifyOnError {
                errorMessage = L10n.format(
                    "error.subscription_no_url",
                    language,
                    subscription.name
                )
            }
            return false
        }
        guard refreshingSubscriptionIDs.insert(id).inserted else { return false }
        defer { refreshingSubscriptionIDs.remove(id) }

        let settingsSnapshot = config.settings
        let result = await fetcher.fetch(
            subscription: subscription,
            settings: settingsSnapshot
        )
        guard let currentSubscription = self.subscription(withID: id) else { return false }

        let mergeResult = SubscriptionMerger.merge(
            existing: currentSubscription,
            result: result
        )
        let beforeSubscription = config
        mutateConfig(reload: reload && mergeResult.nodesUpdated) { config in
            guard let index = config.subscriptions.firstIndex(where: { $0.id == id }) else {
                return
            }
            config.subscriptions[index] = mergeResult.subscription
            if !mergeResult.remappedNodeKeys.isEmpty {
                config.applySubscriptionNodeKeyRemap(
                    mergeResult.remappedNodeKeys,
                    subscriptionID: id
                )
            }
        }
        let didChangeCore = mergeResult.nodesUpdated
            && requiresCoreReload(from: beforeSubscription, to: config)
        pruneStalePingResults()

        if let error = mergeResult.error {
            if notifyOnError {
                errorMessage = L10n.format(
                    "error.subscription_refresh",
                    language,
                    subscription.name,
                    error
                )
            }
        } else {
            statusMessage = L10n.format(
                "status.subscription_refreshed",
                language,
                mergeResult.subscription.name,
                String(mergeResult.subscription.nodes.count)
            )
        }
        return didChangeCore
    }

    func refreshAllSubscriptions() async {
        guard !isRefreshingAll else { return }
        let language = config.settings.effectiveLanguage
        isRefreshingAll = true
        defer { isRefreshingAll = false }

        let ids = config.subscriptions
            .filter { nonEmpty($0.url) != nil }
            .map(\.id)
        guard !ids.isEmpty else {
            errorMessage = L10n.t("error.no_subscriptions_to_refresh", language)
            return
        }
        var needsReload = false
        for id in ids {
            if isShuttingDown { break }
            let changed = await updateSubscription(id: id, notifyOnError: true, reload: false)
            needsReload = needsReload || changed
        }
        if needsReload {
            scheduleReloadAfterConfigChange()
        }
    }

    func startAutoUpdateLoopIfNeeded() {
        guard autoUpdateTask == nil else { return }
        autoUpdateTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                return
            }
            while !Task.isCancelled {
                guard let self, !self.isShuttingDown else { return }
                await self.refreshDueSubscriptions()
                do {
                    try await Task.sleep(for: .seconds(900))
                } catch {
                    return
                }
            }
        }
    }

    func refreshDueSubscriptions() async {
        guard !isRefreshingAll else { return }
        let now = Date()
        let candidates = config.subscriptions.filter { subscription in
            guard subscription.enabled, nonEmpty(subscription.url) != nil else {
                return false
            }
            let intervalHours = subscription.autoUpdateIntervalHours ?? 24
            guard intervalHours > 0 else { return false }
            guard let lastUpdated = subscription.lastUpdated else { return true }
            return now.timeIntervalSince(lastUpdated) >= Double(intervalHours) * 3600
        }
        var needsReload = false
        for subscription in candidates {
            if isShuttingDown { break }
            let changed = await updateSubscription(
                id: subscription.id,
                notifyOnError: false,
                reload: false
            )
            needsReload = needsReload || changed
        }
        if needsReload {
            scheduleReloadAfterConfigChange()
        }
    }

    func importFromClipboard() async {
        errorMessage = nil
        let language = config.settings.effectiveLanguage
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = L10n.t("error.clipboard_empty", language)
            return
        }
        await importText(
            text,
            suggestedName: L10n.t("subscriptions.clipboard_name", language),
            sourceLabel: L10n.t("subscriptions.source.clipboard", language)
        )
    }

    func importFromFile() async {
        errorMessage = nil
        let language = config.settings.effectiveLanguage
        let panel = NSOpenPanel()
        panel.title = L10n.t("panel.import_subscription_title", language)
        panel.prompt = L10n.t("panel.import_prompt", language)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.item]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let baseName = url.deletingPathExtension().lastPathComponent
        let suggestedName = baseName.isEmpty
            ? L10n.t("subscriptions.import_default_name", language)
            : baseName
        let didStartScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let text = try await Task.detached(priority: .userInitiated) {
                let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                return String(data: data, encoding: .utf8)
                    ?? String(decoding: data, as: UTF8.self)
            }.value
            await importText(
                text,
                suggestedName: suggestedName,
                sourceLabel: L10n.t("subscriptions.source.file", language)
            )
        } catch {
            errorMessage = L10n.format(
                "error.read_file",
                language,
                error.localizedDescription
            )
        }
    }

    func removeSubscription(id: UUID) {
        guard config.subscriptions.contains(where: { $0.id == id }) else { return }
        let language = config.settings.effectiveLanguage
        mutateConfig(reload: true) { config in
            config.subscriptions.removeAll(where: { $0.id == id })
        }
        clearPingData(for: id)
        pruneStalePingResults()
        statusMessage = L10n.t("status.subscription_deleted", language)
    }

    func mutateSubscription(
        id: UUID,
        reload: Bool = false,
        immediateSave: Bool = true,
        _ mutate: (inout Subscription) -> Void
    ) {
        mutateConfig(reload: reload, immediateSave: immediateSave) { config in
            guard let index = config.subscriptions.firstIndex(where: { $0.id == id }) else {
                return
            }
            mutate(&config.subscriptions[index])
        }
    }

    func setSubscriptionEnabled(id: UUID, enabled: Bool) {
        mutateSubscription(id: id, reload: true) { subscription in
            subscription.enabled = enabled
        }
    }

    func setSubscriptionHWIDMode(id: UUID, mode: HWIDMode?) {
        mutateSubscription(id: id) { subscription in
            subscription.hwidModeOverride = mode
        }
    }

    func setSubscriptionCustomHWID(id: UUID, value: String?) {
        mutateSubscription(id: id, immediateSave: false) { subscription in
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            subscription.customHWIDOverride = (trimmed?.isEmpty ?? true) ? nil : trimmed
        }
    }

    func setSubscriptionUserAgentPreset(id: UUID, preset: UserAgentPreset) {
        mutateSubscription(id: id) { subscription in
            subscription.userAgentPreset = preset
        }
    }

    func setSubscriptionCustomUserAgent(id: UUID, value: String) {
        mutateSubscription(id: id, immediateSave: false) { subscription in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            subscription.customUserAgent = trimmed.isEmpty ? nil : trimmed
        }
    }

    // MARK: - Hot Server Switching

    func selectSubscriptionServer(
        subscriptionID: UUID,
        nodeKey: String
    ) async {
        guard let subscription = subscription(withID: subscriptionID),
              let node = subscription.nodes.first(where: { $0.nodeKey == nodeKey }) else {
            return
        }
        let language = config.settings.effectiveLanguage
        activeNodeUnreachable = false

        mutateConfig(reload: false) { config in
            guard let index = config.subscriptions.firstIndex(where: {
                $0.id == subscriptionID
            }) else {
                return
            }
            config.subscriptions[index].selectedNodeKey = nodeKey
            config.activeGlobalTarget = .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: nodeKey,
                fallbackToSubAuto: false
            )
        }

        guard isConnected else {
            statusMessage = L10n.format("status.active_server", language, node.name)
            return
        }
        guard let runtime = activeRuntime, let client = clashClient else {
            await reloadActiveConfiguration()
            return
        }

        let nodeTag = SingBoxTagHelper.nodeTag(
            subscriptionID: subscriptionID,
            node: node
        )
        let selectTag = runtime.subscriptionSelectTags[subscriptionID]
            ?? SingBoxTagHelper.subscriptionSelectTag(subscriptionID)
        let compiledNodeTag = runtime.outboundTagsByNodeKey[nodeKey]
        let nodeIsCompiled = compiledNodeTag == nodeTag
            && runtime.emittedOutboundTags.contains(nodeTag)
        let selectMembers = runtime.subscriptionSelectMembers[selectTag] ?? []
        let nodeIsInSelect = selectMembers.contains(nodeTag)
        let nodeIsInGlobal = runtime.globalProxyMembers.contains(nodeTag)
        let selectIsInGlobal = runtime.globalProxyMembers.contains(selectTag)
        let canSelectInSubscription = nodeIsCompiled && nodeIsInSelect
        let canSelectGlobalToSubscription = nodeIsCompiled
            && nodeIsInSelect
            && selectIsInGlobal
        let canSelectGlobalToNode = nodeIsCompiled && nodeIsInGlobal

        guard canSelectGlobalToSubscription || canSelectGlobalToNode else {
            await reloadActiveConfiguration()
            if isConnected {
                statusMessage = L10n.format("status.active_server", language, node.name)
            }
            return
        }

        do {
            if canSelectInSubscription {
                try await client.selectProxy(group: selectTag, proxy: nodeTag)
            }
            if canSelectGlobalToSubscription {
                try await client.selectProxy(group: "global-proxy", proxy: selectTag)
            } else if canSelectGlobalToNode {
                try await client.selectProxy(group: "global-proxy", proxy: nodeTag)
            }
            statusMessage = L10n.format("status.active_server", language, node.name)
            scheduleActiveNodeHealthCheck()
        } catch {
            errorMessage = L10n.format(
                "error.switch_server",
                language,
                error.localizedDescription
            )
        }
    }

    func selectSubscriptionAuto(subscriptionID: UUID) async {
        guard let subscription = subscription(withID: subscriptionID) else { return }
        let language = config.settings.effectiveLanguage
        activeNodeUnreachable = false

        mutateConfig(reload: false) { config in
            guard let index = config.subscriptions.firstIndex(where: {
                $0.id == subscriptionID
            }) else {
                return
            }
            config.subscriptions[index].selectedNodeKey = nil
            config.activeGlobalTarget = .subscriptionAuto(subscriptionID: subscriptionID)
        }

        guard isConnected else {
            statusMessage = L10n.format(
                "status.auto_selected",
                language,
                subscription.name
            )
            return
        }
        guard let runtime = activeRuntime, let client = clashClient else {
            await reloadActiveConfiguration()
            return
        }

        let autoTag = runtime.subscriptionAutoTags[subscriptionID]
        let selectTag = runtime.subscriptionSelectTags[subscriptionID]
        guard let autoTag,
              runtime.emittedOutboundTags.contains(autoTag) else {
            await reloadActiveConfiguration()
            if isConnected {
                statusMessage = L10n.format(
                    "status.auto_selected",
                    language,
                    subscription.name
                )
            }
            return
        }

        do {
            var switched = false
            if let selectTag, runtime.emittedOutboundTags.contains(selectTag) {
                try await client.selectProxy(group: selectTag, proxy: autoTag)
            }
            if runtime.globalProxyMembers.contains(autoTag) {
                try await client.selectProxy(group: "global-proxy", proxy: autoTag)
                switched = true
            } else if let selectTag, runtime.globalProxyMembers.contains(selectTag) {
                try await client.selectProxy(group: "global-proxy", proxy: selectTag)
                switched = true
            }
            if switched {
                statusMessage = L10n.format(
                    "status.auto_selected",
                    language,
                    subscription.name
                )
                scheduleActiveNodeHealthCheck()
            } else {
                await reloadActiveConfiguration()
            }
        } catch {
            errorMessage = L10n.format(
                "error.enable_auto",
                language,
                error.localizedDescription
            )
        }
    }

    func switchToFastestAvailableServer(probeURL: String? = nil) async {
        guard isConnected, !isCheckingActiveNode else { return }
        let language = config.settings.effectiveLanguage
        let generation = sessionGeneration

        let targetSubscriptionID: UUID?
        switch config.activeGlobalTarget {
        case .specificServer(let subID, _, _),
             .subscriptionAuto(let subID),
             .subscriptionSelect(let subID):
            targetSubscriptionID = subID
        case .globalProxy, .direct, .block:
            targetSubscriptionID = nil
        }

        let enabledWithNodes = config.subscriptions.filter {
            $0.enabled && !$0.nodes.isEmpty
        }
        guard let primarySub = (targetSubscriptionID.flatMap { id in
            enabledWithNodes.first(where: { $0.id == id })
        }) ?? enabledWithNodes.first else {
            return
        }

        isCheckingActiveNode = true
        defer {
            if sessionGeneration == generation {
                isCheckingActiveNode = false
            }
        }

        let orderedSubs: [Subscription] = [primarySub] + enabledWithNodes.filter {
            $0.id != primarySub.id
        }

        var bestMatch: (subscriptionID: UUID, node: ServerNode, delay: Int)?
        if let client = clashClient, let runtime = activeRuntime {
            let defaultPingURL = config.settings.effectivePingTestURL
            let trimmedProbe = probeURL?.trimmingCharacters(in: .whitespacesAndNewlines)
            let pingTestURL = (trimmedProbe?.isEmpty == false) ? trimmedProbe! : defaultPingURL
            let isDefaultProbe = pingTestURL.lowercased() == defaultPingURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let probeTimeoutMs = isDefaultProbe ? 3000 : 4500

            for sub in orderedSubs {
                let candidates = sub.nodes.compactMap { node -> (node: ServerNode, tag: String)? in
                    let tag = runtime.outboundTagsByNodeKey[node.nodeKey]
                        ?? SingBoxTagHelper.nodeTag(subscriptionID: sub.id, node: node)
                    guard runtime.emittedOutboundTags.contains(tag) else { return nil }
                    return (node: node, tag: tag)
                }
                guard !candidates.isEmpty else { continue }

                let probeResults = await withTaskGroup(
                    of: (ServerNode, Int)?.self
                ) { group -> [(node: ServerNode, delay: Int)] in
                    let maxConcurrency = 12
                    var nextIndex = 0
                    let initialCount = min(maxConcurrency, candidates.count)
                    while nextIndex < initialCount {
                        let candidate = candidates[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            guard let delay = try? await client.testDelay(
                                proxy: candidate.tag,
                                url: pingTestURL,
                                timeoutMs: probeTimeoutMs
                            ), delay > 0 else {
                                return nil
                            }
                            return (candidate.node, delay)
                        }
                    }

                    var responding: [(node: ServerNode, delay: Int)] = []
                    while let result = await group.next() {
                        if let result {
                            responding.append(result)
                        }
                        guard !Task.isCancelled, !self.isShuttingDown else {
                            group.cancelAll()
                            break
                        }
                        if nextIndex < candidates.count {
                            let candidate = candidates[nextIndex]
                            nextIndex += 1
                            group.addTask {
                                guard let delay = try? await client.testDelay(
                                    proxy: candidate.tag,
                                    url: pingTestURL,
                                    timeoutMs: probeTimeoutMs
                                ), delay > 0 else {
                                    return nil
                                }
                                return (candidate.node, delay)
                            }
                        }
                    }
                    return responding
                }

                guard !Task.isCancelled, sessionGeneration == generation, isConnected else {
                    return
                }

                if !probeResults.isEmpty {
                    if isDefaultProbe {
                        var delays = serverDelays
                        var failed = failedPingKeys
                        for item in probeResults {
                            let key = Self.pingKey(subscriptionID: sub.id, nodeKey: item.node.nodeKey)
                            delays[key] = item.delay
                            failed.remove(key)
                        }
                        serverDelays = delays
                        failedPingKeys = failed
                    }

                    if let fastest = probeResults.min(by: { $0.delay < $1.delay }) {
                        bestMatch = (
                            subscriptionID: sub.id,
                            node: fastest.node,
                            delay: fastest.delay
                        )
                        break
                    }
                }
            }
        }

        guard !Task.isCancelled, sessionGeneration == generation, isConnected else {
            return
        }

        if let bestMatch {
            await selectSubscriptionServer(
                subscriptionID: bestMatch.subscriptionID,
                nodeKey: bestMatch.node.nodeKey
            )
            activeNodeUnreachable = false
            statusMessage = L10n.format(
                "status.switched_best_server",
                language,
                bestMatch.node.name,
                String(bestMatch.delay)
            )
        } else {
            await selectSubscriptionAuto(subscriptionID: primarySub.id)
            activeNodeUnreachable = false
        }
    }

    // MARK: - Delay Measurement

    func pingSubscription(id: UUID) async {
        guard let subscription = subscription(withID: id) else { return }
        let targets = subscription.nodes.map { node in
            (subscriptionID: id, node: node)
        }
        await pingNodes(targets)
    }

    func pingAllServers() async {
        guard !isPingingAll else { return }
        isPingingAll = true
        defer { isPingingAll = false }

        let targets = config.subscriptions
            .filter(\.enabled)
            .flatMap { subscription in
                subscription.nodes.map { node in
                    (subscriptionID: subscription.id, node: node)
                }
            }
        await pingNodes(targets)
    }

    private func pingNodes(
        _ targets: [(subscriptionID: UUID, node: ServerNode)],
        maxConcurrency: Int = 12
    ) async {
        var seenKeys = Set<String>()
        let uniqueTargets = targets.filter { target in
            let key = Self.pingKey(
                subscriptionID: target.subscriptionID,
                nodeKey: target.node.nodeKey
            )
            return seenKeys.insert(key).inserted
        }
        let availableTargets = uniqueTargets.filter { target in
            let key = Self.pingKey(
                subscriptionID: target.subscriptionID,
                nodeKey: target.node.nodeKey
            )
            return !pingInFlightKeys.contains(key)
        }
        guard maxConcurrency > 0,
              !availableTargets.isEmpty,
              !isShuttingDown,
              !Task.isCancelled else {
            return
        }

        let initialCount = min(maxConcurrency, availableTargets.count)
        let initialTargets = Array(availableTargets.prefix(initialCount))
        var nextIndex = initialCount

        let buffer = PingBatchBuffer(owner: self)
        var initialGenerations: [String: UInt64] = [:]
        for target in initialTargets {
            let key = Self.pingKey(
                subscriptionID: target.subscriptionID,
                nodeKey: target.node.nodeKey
            )
            pingInFlightKeys.insert(key)
            let gen = nextPingGeneration(for: key)
            initialGenerations[key] = gen
            buffer.start(key, generation: gen)
        }
        buffer.flush()

        let flushTask = Task { @MainActor in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(175))
                } catch {
                    return
                }
                guard !Task.isCancelled else {
                    return
                }
                buffer.flush()
            }
        }

        await withTaskGroup(of: PingOutcome.self) { group in
            for target in initialTargets {
                let key = Self.pingKey(
                    subscriptionID: target.subscriptionID,
                    nodeKey: target.node.nodeKey
                )
                let generation = initialGenerations[key] ?? nextPingGeneration(for: key)
                group.addTask {
                    let delay = await self.measurePingDelay(
                        subscriptionID: target.subscriptionID,
                        node: target.node
                    )
                    return PingOutcome(key: key, delay: delay, generation: generation)
                }
            }

            while let outcome = await group.next() {
                buffer.finish(outcome)

                guard !isShuttingDown, !Task.isCancelled else {
                    group.cancelAll()
                    continue
                }

                let currentValidKeys = validPingKeys()
                while nextIndex < availableTargets.count {
                    let target = availableTargets[nextIndex]
                    nextIndex += 1
                    let key = Self.pingKey(
                        subscriptionID: target.subscriptionID,
                        nodeKey: target.node.nodeKey
                    )
                    guard currentValidKeys.contains(key),
                          pingInFlightKeys.insert(key).inserted else {
                        continue
                    }
                    let generation = nextPingGeneration(for: key)
                    buffer.start(key, generation: generation)
                    group.addTask {
                        let delay = await self.measurePingDelay(
                            subscriptionID: target.subscriptionID,
                            node: target.node
                        )
                        return PingOutcome(key: key, delay: delay, generation: generation)
                    }
                    break
                }
            }
        }

        flushTask.cancel()
        buffer.flush()
    }

    func pingServer(subscriptionID: UUID, node: ServerNode) async {
        await pingNodes([(subscriptionID: subscriptionID, node: node)])
    }

    private func measurePingDelay(
        subscriptionID: UUID,
        node: ServerNode
    ) async -> Int? {
        let pingTestURL = config.settings.effectivePingTestURL
        let measuredDelay: Int?
        if isConnected,
           let client = clashClient,
           let runtime = activeRuntime {
            let nodeTag = SingBoxTagHelper.nodeTag(
                subscriptionID: subscriptionID,
                node: node
            )
            if runtime.emittedOutboundTags.contains(nodeTag) {
                measuredDelay = try? await client.testDelay(
                    proxy: nodeTag,
                    url: pingTestURL,
                    timeoutMs: 3000
                )
            } else {
                measuredDelay = await TCPPinger.measure(
                    host: node.server,
                    port: node.port,
                    timeoutMs: 2000
                )
            }
        } else {
            measuredDelay = await TCPPinger.measure(
                host: node.server,
                port: node.port,
                timeoutMs: 2000
            )
        }
        return measuredDelay
    }

    // MARK: - Import Helpers

    private func importText(
        _ rawText: String,
        suggestedName: String,
        sourceLabel: String
    ) async {
        let language = config.settings.effectiveLanguage
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = L10n.format(
                "error.import_no_data",
                language,
                sourceLabel
            )
            return
        }

        if isSingleHTTPURL(trimmed) {
            await addSubscription(urlString: trimmed)
            return
        }

        let parsed = await Task.detached(priority: .userInitiated) {
            SubscriptionParser.parse(
                rawText: trimmed,
                defaultNamePrefix: suggestedName
            )
        }.value

        guard !parsed.nodes.isEmpty else {
            errorMessage = L10n.format(
                "error.import_unrecognized",
                language,
                sourceLabel
            )
            return
        }

        let imported = Subscription(
            name: suggestedName,
            url: nil,
            enabled: true,
            userAgentPreset: .nativeVPN,
            lastUpdated: Date(),
            infoNotices: parsed.infoNotices,
            nodes: parsed.nodes
        )
        mutateConfig(reload: true) { config in
            config.subscriptions.append(imported)
        }
        pruneStalePingResults()
        statusMessage = L10n.format(
            "status.imported_servers",
            language,
            String(parsed.nodes.count)
        )
    }

    private func isSingleHTTPURL(_ text: String) -> Bool {
        guard !text.contains(where: { $0.isWhitespace }),
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func compareServerNodes(
        _ lhs: ServerNode,
        _ rhs: ServerNode,
        order: ServerSortOrder,
        subscriptionID: UUID
    ) -> ComparisonResult {
        switch order {
        case .original:
            return .orderedSame
        case .nameAsc:
            return lhs.name.localizedStandardCompare(rhs.name)
        case .nameDesc:
            let result = lhs.name.localizedStandardCompare(rhs.name)
            switch result {
            case .orderedAscending:
                return .orderedDescending
            case .orderedDescending:
                return .orderedAscending
            case .orderedSame:
                return .orderedSame
            }
        case .pingAsc:
            let lhsBucket = latencyBucket(
                for: lhs,
                subscriptionID: subscriptionID
            )
            let rhsBucket = latencyBucket(
                for: rhs,
                subscriptionID: subscriptionID
            )
            if lhsBucket != rhsBucket {
                return lhsBucket < rhsBucket ? .orderedAscending : .orderedDescending
            }
            if lhsBucket == 0 {
                let lhsDelay = serverDelays[
                    Self.pingKey(subscriptionID: subscriptionID, nodeKey: lhs.nodeKey)
                ] ?? Int.max
                let rhsDelay = serverDelays[
                    Self.pingKey(subscriptionID: subscriptionID, nodeKey: rhs.nodeKey)
                ] ?? Int.max
                if lhsDelay != rhsDelay {
                    return lhsDelay < rhsDelay ? .orderedAscending : .orderedDescending
                }
            }
            return lhs.name.localizedStandardCompare(rhs.name)
        case .proto:
            let result = lhs.proto.rawValue.localizedStandardCompare(rhs.proto.rawValue)
            if result != .orderedSame {
                return result
            }
            return lhs.name.localizedStandardCompare(rhs.name)
        }
    }

    private func latencyBucket(
        for node: ServerNode,
        subscriptionID: UUID
    ) -> Int {
        let key = Self.pingKey(
            subscriptionID: subscriptionID,
            nodeKey: node.nodeKey
        )
        if let delay = serverDelays[key], delay > 0 {
            return 0
        }
        if failedPingKeys.contains(key) {
            return 2
        }
        return 1
    }
}

private enum TCPPinger {
    static func measure(
        host: String,
        port: Int,
        timeoutMs: Int
    ) async -> Int? {
        let cleanHost = host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !cleanHost.isEmpty, (1...65535).contains(port) else { return nil }

        return await Task.detached(priority: .utility) {
            measureBlocking(host: cleanHost, port: port, timeoutMs: timeoutMs)
        }.value
    }

    private static func measureBlocking(
        host: String,
        port: Int,
        timeoutMs: Int
    ) -> Int? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var addresses: UnsafeMutablePointer<addrinfo>?
        let lookupStatus = host.withCString { hostPointer in
            String(port).withCString { portPointer in
                getaddrinfo(hostPointer, portPointer, &hints, &addresses)
            }
        }
        guard lookupStatus == 0, let first = addresses else { return nil }
        defer { freeaddrinfo(first) }

        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            let addressInfo = info.pointee
            let fd = socket(
                addressInfo.ai_family,
                addressInfo.ai_socktype,
                addressInfo.ai_protocol
            )
            if fd >= 0 {
                let flags = fcntl(fd, F_GETFL, 0)
                if flags >= 0 {
                    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                }

                let startedAt = DispatchTime.now().uptimeNanoseconds
                let connectResult = Darwin.connect(
                    fd,
                    addressInfo.ai_addr,
                    addressInfo.ai_addrlen
                )

                if connectResult == 0 {
                    _ = Darwin.close(fd)
                    return elapsedMilliseconds(since: startedAt)
                }

                if errno == EINPROGRESS {
                    var descriptor = pollfd(
                        fd: fd,
                        events: Int16(POLLOUT),
                        revents: 0
                    )
                    let pollResult = poll(
                        &descriptor,
                        1,
                        Int32(max(1, timeoutMs))
                    )
                    if pollResult > 0,
                       (descriptor.revents & Int16(POLLOUT)) != 0 {
                        var socketError: Int32 = 0
                        var errorLength = socklen_t(MemoryLayout<Int32>.size)
                        let optionResult = getsockopt(
                            fd,
                            SOL_SOCKET,
                            SO_ERROR,
                            &socketError,
                            &errorLength
                        )
                        if optionResult == 0, socketError == 0 {
                            _ = Darwin.close(fd)
                            return elapsedMilliseconds(since: startedAt)
                        }
                    }
                }
                _ = Darwin.close(fd)
            }
            cursor = addressInfo.ai_next
        }
        return nil
    }

    private static func elapsedMilliseconds(
        since startNanoseconds: UInt64
    ) -> Int {
        let elapsed = DispatchTime.now().uptimeNanoseconds - startNanoseconds
        return max(1, Int(elapsed / 1_000_000))
    }
}
