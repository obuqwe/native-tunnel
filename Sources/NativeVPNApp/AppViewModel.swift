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
        let routes: AgentRoutes
        let secret: String
        let outboundTagsByNodeKey: [String: String]
        let subscriptionAutoTags: [UUID: String]
        let subscriptionSelectTags: [UUID: String]
        let emittedOutboundTags: Set<String>
        let globalProxyMembers: Set<String>
        let subscriptionSelectMembers: [String: Set<String>]
    }

    struct PendingUndo {
        let id = UUID()
        let message: String
        let restore: @MainActor () -> Void
    }

    @Published var config: NativeVPNConfig = NativeVPNConfig() {
        didSet {
            guard didFinishInitialLoad, config != oldValue else {
                return
            }
            agentRevision = UUID()
            if outboundDisplayNamesCache != nil,
               oldValue.subscriptions != config.subscriptions
                || oldValue.settings.effectiveLanguage != config.settings.effectiveLanguage {
                outboundDisplayNamesCache = nil
            }
            guard !isBulkMutating else { return }
            scheduleSave()
            if !suppressAutomaticReload,
               requiresCoreReload(from: oldValue, to: config) {
                scheduleReloadAfterConfigChange()
            }
        }
    }

    @Published var connectionState: ConnectionState = .disconnected
    @Published var daemonReachable = false
    @Published var daemonStatus: DaemonStatus? {
        didSet { trackAgentRoute(from: oldValue, to: daemonStatus) }
    }
    @Published var allowAgents = false {
        didSet {
            if !allowAgents {
                clearAgentGrant()
                cancelAgentRoute()
            }
        }
    }
    @Published var agentGrant: String?
    @Published var agentLog: [String] = []
    @Published var agentProblem: String?
    let agentService = AgentService()
    var agentRevision = UUID()
    var agentRuntimeVersion: UUID?
    @Published var localStatus = LocalSystemProxyRunner.Status()
    @Published var corePhysFootprintBytes: UInt64 = 0
    @Published var uiPhysFootprintBytes: UInt64 = 0
    @Published var connections: [ClashConnection] = []
    @Published var downloadTotal: Int64 = 0
    @Published var uploadTotal: Int64 = 0
    @Published var trafficLedger: TrafficUsageLedger = TrafficUsageLedger()
    @Published var recentLogs: [String] = []
    @Published var isConnectionsPaused: Bool = false {
        didSet {
            guard oldValue != isConnectionsPaused else { return }
            reconcileConnectionsPolling()
        }
    }
    @Published var logsExpanded: Bool = true {
        didSet {
            guard oldValue != logsExpanded else { return }
            reconcileConnectionsPolling()
        }
    }
    @Published private(set) var isMainWindowVisible = false {
        didSet {
            guard oldValue != isMainWindowVisible else { return }
            reconcileConnectionsPolling()
        }
    }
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
    @Published var activeNodeUnreachable: Bool = false
    @Published var isCheckingActiveNode: Bool = false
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
    var activeReloadTask: Task<Void, Never>?
    var ruleSetPrefetchTask: Task<Void, Never>?
    private var activeNodeHealthTask: Task<Void, Never>?
    var pendingAppRuleDomains: [UUID: [String]] = [:]
    var pendingAppRuleDomainsTasks: [UUID: Task<Void, Never>] = [:]
    var undoExpiryTask: Task<Void, Never>?
    var pingInFlightKeys: Set<String> = []
    var pingGenerationCounter: UInt64 = 0
    var pingGenerationByKey: [String: UInt64] = [:]
    var relatedProcessScanTasks: [UUID: Task<Void, Never>] = [:]
    var queuedRelatedProcessPrompts: [RelatedProcessesPrompt] = []

    var didFinishInitialLoad = false
    var isBulkMutating = false
    var suppressAutomaticReload = false
    var hasStarted = false
    var isReloading = false
    var pendingReloadAfterCurrent = false
    var sessionGeneration: UInt64 = 0
    var statusPollGeneration: UInt64 = 0
    var connectionsPollGeneration: UInt64 = 0
    var logsPollGeneration: UInt64 = 0
    var isShuttingDown = false
    var didMigrateEnabledRuleSetsToHostRules = false
    var isAppCreationSheetPresented = false
    private var outboundDisplayNamesCache: [String: String]?
    private var lastTrafficSampleAt: Date = .distantPast
    private var lastTrafficSaveAt: Date = .distantPast
    private var hasUnsavedTrafficChanges = false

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
        self.trafficLedger = TrafficUsageStore.shared.loadOrDefault()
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
            "roscomvpn-direct",
            "roscomvpn-ru",
            "roscomvpn-geoblock-ru",
            "roscomvpn-whitelist-ip",
            "roscomvpn-whitelist",
            "roscomvpn-torrent",
            "roscomvpn-push",
            "roscomvpn-ads",
            "roscomvpn-youtube",
            "roscomvpn-twitch",
            "roscomvpn-github",
            "roscomvpn-steam",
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
        if let outboundDisplayNamesCache {
            return outboundDisplayNamesCache
        }

        var names: [String: String] = [
            "direct": L10n.t("route.direct", language),
            "block": L10n.t("route.block", language),
            "global-proxy": L10n.t("route.globalProxy", language),
        ]
        if let runtime = activeRuntime {
            var nodeNameByKey: [String: String] = [:]
            for sub in config.subscriptions {
                for node in sub.nodes {
                    nodeNameByKey[node.nodeKey] = node.name
                }
            }
            for (nodeKey, tag) in runtime.outboundTagsByNodeKey {
                if let name = nodeNameByKey[nodeKey] {
                    names[tag] = name
                }
            }
            for sub in config.subscriptions {
                if let autoTag = runtime.subscriptionAutoTags[sub.id] {
                    names[autoTag] = "\(sub.name) (\(L10n.t("subscriptions.auto_fastest", language)))"
                }
                if let selectTag = runtime.subscriptionSelectTags[sub.id] {
                    names[selectTag] = sub.name
                }
            }
        }
        outboundDisplayNamesCache = names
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
        startAgentChannel()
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

        sessionGeneration &+= 1
        let generation = sessionGeneration
        reloadDebounceTask?.cancel()
        reloadDebounceTask = nil
        activeReloadTask?.cancel()
        activeReloadTask = nil
        pendingReloadAfterCurrent = false

        let mode = config.settings.tunnelMode
        errorMessage = nil
        statusMessage = nil
        activeNodeHealthTask?.cancel()
        activeNodeHealthTask = nil
        activeNodeUnreachable = false
        isCheckingActiveNode = false
        connectionState = .connecting
        localCoreBinaryPath = LocalSystemProxyRunner.findSingBoxBinary()?.path
        let compileSnapshot = config

        do {
            let compilation = try compileRuntime(mode: mode)
            let runtime = compilation.runtime
            setActiveRuntime(runtime)
            activeTunnelMode = mode
            compileWarnings = compilation.compiled.warnings

            switch mode {
            case .tun:
                let killSwitchEnabled = config.settings.effectiveKillSwitchEnabled
                let payload = StartPayload(
                    configJSON: compilation.compiled.jsonData,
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
                guard sessionGeneration == generation else { return }
                try applyDaemonResponse(response, fallbackSecret: runtime.secret)

            case .systemProxy:
                let runner = LocalSystemProxyRunner()
                let status = try await runner.start(
                    configJSON: compilation.compiled.jsonData,
                    memoryLimitMB: config.settings.memoryLimitMB,
                    gogc: config.settings.gogc,
                    mixedProxyPort: config.settings.mixedProxyPort,
                    applySystemProxy: true,
                    language: config.settings.effectiveLanguage
                )
                guard sessionGeneration == generation else {
                    await runner.stop(
                        resetSystemProxy: runner.hasConfiguredSystemProxy,
                        language: config.settings.effectiveLanguage
                    )
                    return
                }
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
                    reconcileConnectionsPolling()
                }
                scheduleRuleSetCachePrefetch(mode: mode)
                scheduleActiveNodeHealthCheck()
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
        sessionGeneration &+= 1
        reloadDebounceTask?.cancel()
        reloadDebounceTask = nil
        activeReloadTask?.cancel()
        activeReloadTask = nil
        ruleSetPrefetchTask?.cancel()
        ruleSetPrefetchTask = nil
        activeNodeHealthTask?.cancel()
        activeNodeHealthTask = nil
        activeNodeUnreachable = false
        isCheckingActiveNode = false
        pendingReloadAfterCurrent = false

        let wasConnected = isConnected
        let mode = activeTunnelMode ?? config.settings.tunnelMode
        let language = config.settings.effectiveLanguage

        if wasConnected {
            await sampleTrafficTotalsNow(forceSave: true)
        } else {
            saveTrafficLedgerNow()
        }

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
        if isMainWindowVisible {
            refreshUIMemory()
        }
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
                    if status.isRunning && status.routeUnconfirmed != true && !isConnected && !isBusy {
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
            reconcileConnectionsPolling()
        } else {
            stopConnectionsPolling()
            stopLogsPolling()
            connections = []
            downloadTotal = 0
            uploadTotal = 0
            recentLogs = []
        }
    }

    func setMainWindowVisible(_ visible: Bool) {
        guard isMainWindowVisible != visible else { return }
        isMainWindowVisible = visible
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
        let entry = PendingUndo(message: message, restore: restore)
        pendingUndo = entry
        statusMessage = nil
        undoExpiryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.pendingUndo?.id == entry.id else {
                return
            }
            self.undoExpiryTask = nil
            self.pendingUndo = nil
        }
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
        flushPendingAppRuleDomainsUpdates(reload: false)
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
        activeReloadTask?.cancel()
        activeReloadTask = nil
        ruleSetPrefetchTask?.cancel()
        ruleSetPrefetchTask = nil
        activeNodeHealthTask?.cancel()
        activeNodeHealthTask = nil
        activeNodeUnreachable = false
        isCheckingActiveNode = false
        saveConfigNow()
        if monitoringSession || isBusy {
            await disconnect()
        }
        saveTrafficLedgerNow()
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

    func scheduleAppRuleDomainsUpdate(ruleID: UUID, domains: [String]) {
        pendingAppRuleDomains[ruleID] = domains
        pendingAppRuleDomainsTasks[ruleID]?.cancel()
        pendingAppRuleDomainsTasks[ruleID] = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(400))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.commitPendingAppRuleDomains(ruleID: ruleID, reload: true)
        }
    }

    func commitPendingAppRuleDomains(ruleID: UUID, reload: Bool = true) {
        pendingAppRuleDomainsTasks.removeValue(forKey: ruleID)?.cancel()
        guard let domains = pendingAppRuleDomains.removeValue(forKey: ruleID),
              let rule = appRule(withID: ruleID),
              domains != rule.domainSuffixes else {
            return
        }
        mutateAppRule(id: ruleID, reload: reload) { appRule in
            appRule.domainSuffixes = domains
        }
    }

    func flushPendingAppRuleDomainsUpdates(reload: Bool = false) {
        let ids = Array(pendingAppRuleDomains.keys)
        for id in ids {
            commitPendingAppRuleDomains(ruleID: id, reload: reload)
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
                || lhs.enabled != rhs.enabled {
                return true
            }
            guard lhs.enabled else {
                continue
            }
            if lhs.selectedNodeKey != rhs.selectedNodeKey {
                return true
            }
            if lhs.nodes.count != rhs.nodes.count {
                return true
            }
            for (lhsNode, rhsNode) in zip(lhs.nodes, rhs.nodes)
            where !lhsNode.hasSameCoreConfiguration(as: rhsNode) {
                return true
            }
        }
        return false
    }

    func scheduleReloadAfterConfigChange() {
        reloadDebounceTask?.cancel()
        reloadDebounceTask = nil
        guard isConnected, activeTunnelMode == config.settings.tunnelMode else {
            return
        }
        if isReloading {
            pendingReloadAfterCurrent = true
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
            self.reloadDebounceTask = nil
            self.startSerializedReload()
        }
    }

    private func startSerializedReload() {
        if isReloading {
            pendingReloadAfterCurrent = true
            return
        }
        activeReloadTask = Task { [weak self] in
            guard let self else { return }
            await self.reloadActiveConfiguration()
            self.activeReloadTask = nil
        }
    }

    func reloadActiveConfiguration() async {
        if isReloading {
            pendingReloadAfterCurrent = true
            return
        }
        guard isConnected,
              let mode = activeTunnelMode,
              mode == config.settings.tunnelMode else {
            return
        }

        let generation = sessionGeneration
        isReloading = true
        defer {
            if sessionGeneration == generation {
                pendingReloadAfterCurrent = false
            }
            isReloading = false
        }

        repeat {
            pendingReloadAfterCurrent = false
            await reloadActiveConfigurationOnce(expectedGeneration: generation)
        } while shouldRunPendingReload(expectedGeneration: generation)
    }

    private func shouldRunPendingReload(expectedGeneration: UInt64) -> Bool {
        guard pendingReloadAfterCurrent,
              sessionGeneration == expectedGeneration,
              isConnected,
              !isShuttingDown,
              !Task.isCancelled,
              let mode = activeTunnelMode,
              mode == config.settings.tunnelMode else {
            return false
        }
        return true
    }

    private func reloadActiveConfigurationOnce(expectedGeneration: UInt64) async {
        guard sessionGeneration == expectedGeneration,
              isConnected,
              let mode = activeTunnelMode,
              mode == config.settings.tunnelMode else {
            return
        }
        let language = config.settings.effectiveLanguage
        let expectedRunner = localRunner

        await sampleTrafficTotalsNow(forceSave: true)

        do {
            let compilation = try compileRuntime(mode: mode)
            let runtime = compilation.runtime
            switch mode {
            case .tun:
                let killSwitchEnabled = config.settings.effectiveKillSwitchEnabled
                let payload = StartPayload(
                    configJSON: compilation.compiled.jsonData,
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
                guard sessionGeneration == expectedGeneration, !Task.isCancelled else {
                    return
                }
                try applyDaemonResponse(response, fallbackSecret: runtime.secret)
                setActiveRuntime(runtime)
                compileWarnings = compilation.compiled.warnings

            case .systemProxy:
                guard let runner = expectedRunner else {
                    await disconnect()
                    return
                }
                let status = try await runner.reload(
                    configJSON: compilation.compiled.jsonData,
                    memoryLimitMB: config.settings.memoryLimitMB,
                    gogc: config.settings.gogc,
                    mixedProxyPort: config.settings.mixedProxyPort,
                    language: language
                )
                guard sessionGeneration == expectedGeneration,
                      !Task.isCancelled,
                      localRunner === runner else {
                    return
                }
                localStatus = status
                setActiveRuntime(runtime)
                compileWarnings = compilation.compiled.warnings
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
            scheduleRuleSetCachePrefetch(mode: mode)
            scheduleActiveNodeHealthCheck()
        } catch {
            guard sessionGeneration == expectedGeneration, !Task.isCancelled else {
                return
            }
            let friendly = friendlyConnectionError(error: error, mode: mode)
            errorMessage = L10n.format(
                "error.apply_settings",
                language,
                friendly
            )
            if mode == .systemProxy {
                if let runner = localRunner, runner === expectedRunner {
                    await runner.stop(
                        resetSystemProxy: runner.hasConfiguredSystemProxy,
                        language: language
                    )
                    if localRunner === runner {
                        localRunner = nil
                    }
                }
                guard sessionGeneration == expectedGeneration else { return }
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

        // Only VPN server endpoints belong in the Kill Switch allowlist.
        // KillSwitchManager resolves hostnames before enabling pf; public DNS
        // resolvers are intentionally excluded to prevent direct DNS leaks.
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

    func compileRuntime(
        mode: TunnelMode
    ) throws -> (compiled: CompiledSingBoxConfig, runtime: CompiledRuntime) {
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
            ruleSetsDirectory: ruleSetsPath,
            skipUncachedRemoteRuleSets: true
        )
        return (
            compiled: compiled,
            runtime: Self.makeRuntime(compiled: compiled, secret: secret)
        )
    }

    func scheduleActiveNodeHealthCheck() {
        activeNodeHealthTask?.cancel()
        activeNodeHealthTask = nil
        guard isConnected, let runtime = activeRuntime else {
            activeNodeUnreachable = false
            isCheckingActiveNode = false
            return
        }
        guard resolveActiveHealthCheckProxyTag(runtime: runtime) != nil else {
            activeNodeUnreachable = false
            isCheckingActiveNode = false
            return
        }

        let generation = sessionGeneration
        activeNodeHealthTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(2500))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.sessionGeneration == generation,
                  self.isConnected,
                  let runtime = self.activeRuntime,
                  let client = self.clashClient,
                  let proxyTag = self.resolveActiveHealthCheckProxyTag(runtime: runtime) else {
                return
            }

            self.isCheckingActiveNode = true
            let primaryURL = self.config.settings.effectivePingTestURL
            let secondaryURL = "https://www.google.com/generate_204"
            let normalizedPrimary = primaryURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let shouldRunSecondary = normalizedPrimary != secondaryURL.lowercased()

            let primaryResult: Int?
            let secondaryResult: Int?
            if shouldRunSecondary {
                async let first = try? client.testDelay(
                    proxy: proxyTag,
                    url: primaryURL,
                    timeoutMs: 4500
                )
                async let second = try? client.testDelay(
                    proxy: proxyTag,
                    url: secondaryURL,
                    timeoutMs: 4500
                )
                (primaryResult, secondaryResult) = await (first, second)
            } else {
                primaryResult = try? await client.testDelay(
                    proxy: proxyTag,
                    url: primaryURL,
                    timeoutMs: 4500
                )
                secondaryResult = primaryResult
            }

            guard !Task.isCancelled,
                  self.sessionGeneration == generation,
                  self.isConnected else {
                return
            }
            let primaryOK = (primaryResult ?? 0) > 0
            let secondaryOK = (secondaryResult ?? 0) > 0
            self.activeNodeUnreachable = !(primaryOK && secondaryOK)
            self.isCheckingActiveNode = false
        }
    }

    private func resolveActiveHealthCheckProxyTag(runtime: CompiledRuntime) -> String? {
        let hasRealGlobalMember = runtime.globalProxyMembers.contains {
            $0 != "direct" && $0 != "block"
        }
        switch config.activeGlobalTarget {
        case .direct, .block:
            return nil
        case .specificServer(_, let nodeKey, _):
            if let tag = runtime.outboundTagsByNodeKey[nodeKey],
               runtime.emittedOutboundTags.contains(tag) {
                return tag
            }
            return hasRealGlobalMember ? "global-proxy" : nil
        case .subscriptionAuto(let subID):
            if let tag = runtime.subscriptionAutoTags[subID],
               runtime.emittedOutboundTags.contains(tag) {
                return tag
            }
            return hasRealGlobalMember ? "global-proxy" : nil
        case .subscriptionSelect(let subID):
            if let tag = runtime.subscriptionSelectTags[subID],
               runtime.emittedOutboundTags.contains(tag) {
                return tag
            }
            return hasRealGlobalMember ? "global-proxy" : nil
        case .globalProxy:
            return hasRealGlobalMember ? "global-proxy" : nil
        }
    }

    private func scheduleRuleSetCachePrefetch(mode: TunnelMode) {
        ruleSetPrefetchTask?.cancel()
        let proxyPort = config.settings.mixedProxyPort
        let generation = sessionGeneration
        ruleSetPrefetchTask = Task { [weak self] in
            // Wait briefly for the tunnel/mixed proxy to accept connections before prefetching .srs
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
            var isFirstPass = true
            while !Task.isCancelled {
                guard let self,
                      self.sessionGeneration == generation,
                      self.isConnected,
                      self.activeTunnelMode == mode else {
                    return
                }
                let allowDirectFallback = isFirstPass
                    && !self.config.settings.effectiveKillSwitchEnabled
                isFirstPass = false
                let result = await self.prepareEnabledRuleSetsForRuntime(
                    mode: mode,
                    proxyPort: proxyPort,
                    allowDirectFallback: allowDirectFallback
                )
                guard !Task.isCancelled,
                      self.sessionGeneration == generation,
                      self.isConnected,
                      self.activeTunnelMode == mode else {
                    return
                }
                if result.newlyInstalledAny {
                    self.scheduleReloadAfterConfigChange()
                }
                do {
                    try await Task.sleep(for: .seconds(24 * 60 * 60))
                } catch {
                    return
                }
            }
        }
    }

    private func prepareEnabledRuleSetsForRuntime(
        mode: TunnelMode,
        proxyPort: Int? = nil,
        allowDirectFallback: Bool = false
    ) async -> (installedCount: Int, newlyInstalledAny: Bool, warnings: [String]) {
        var candidates: [RemoteRuleSetCandidate] = []
        var seenTags = Set<String>()
        let fm = FileManager.default
        let ruleSetsDir = mode == .tun
            ? IPCConstants.daemonRuleSetDir
            : LocalSystemProxyRunner.rulesetsDirectory
        let freshnessWindow: TimeInterval = 24 * 60 * 60

        for definition in config.ruleSets where definition.enabled {
            let tag = definition.tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, seenTags.insert(tag).inserted else { continue }

            let localFileName = definition.localFileName?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard localFileName?.isEmpty ?? true else { continue }

            let remoteURL = definition.remoteURL
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: remoteURL),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  url.host != nil,
                  url.pathExtension.lowercased() == "srs",
                  let fileName = SingBoxConfigCompiler.cachedRemoteRuleSetFileName(
                      tag: tag,
                      remoteURL: remoteURL
                  ) else {
                continue
            }

            // Skip re-downloading if a fresh local cache already exists
            let cachedPath = (ruleSetsDir as NSString).appendingPathComponent(fileName)
            let attrs = try? fm.attributesOfItem(atPath: cachedPath)
            let existingSize = (attrs?[FileAttributeKey.size] as? Int) ?? 0
            let existedBefore = existingSize >= 8
            if existedBefore,
               let modDate = attrs?[FileAttributeKey.modificationDate] as? Date,
               Date().timeIntervalSince(modDate) < freshnessWindow {
                continue
            }

            candidates.append(
                RemoteRuleSetCandidate(
                    index: candidates.count,
                    tag: tag,
                    fileName: fileName,
                    url: url,
                    existedBefore: existedBefore
                )
            )
        }

        guard !candidates.isEmpty, !Task.isCancelled else {
            return (installedCount: 0, newlyInstalledAny: false, warnings: [])
        }

        // Stream and install each rule-set sequentially so peak memory stays bounded
        // to a single validated file instead of retaining all concurrent buffers.
        var installedCount = 0
        var newlyInstalledAny = false
        var warnings: [String] = []
        for candidate in candidates {
            guard !Task.isCancelled else { break }
            do {
                let data: Data
                if let proxyPort {
                    do {
                        data = try await downloadRemoteRuleSetPayload(
                            from: candidate.url,
                            proxyPort: proxyPort
                        )
                    } catch {
                        guard allowDirectFallback, !Task.isCancelled else {
                            throw error
                        }
                        data = try await downloadRemoteRuleSetPayload(
                            from: candidate.url,
                            proxyPort: nil
                        )
                    }
                } else {
                    data = try await downloadRemoteRuleSetPayload(
                        from: candidate.url,
                        proxyPort: nil
                    )
                }
                guard !Task.isCancelled else { break }
                try await installRemoteRuleSet(
                    name: candidate.fileName,
                    data: data,
                    mode: mode
                )
                installedCount += 1
                if !candidate.existedBefore {
                    newlyInstalledAny = true
                }
            } catch {
                guard !Task.isCancelled else { break }
                warnings.append(
                    "Rule set '\(candidate.tag)' could not be cached: \(error.localizedDescription)"
                )
            }
        }
        return (
            installedCount: installedCount,
            newlyInstalledAny: newlyInstalledAny,
            warnings: warnings
        )
    }

    private func installRemoteRuleSet(
        name: String,
        data: Data,
        mode: TunnelMode
    ) async throws {
        switch mode {
        case .tun:
            let request = DaemonRequest.installRuleSet(name: name, data: data)
            _ = try IPCFraming.encode(request)
            let response = try await ipcClient.send(request)
            switch response {
            case .ok:
                return
            case .error(_, let message):
                throw RuleSetPreparationError.installFailed(message)
            default:
                throw IPCClientError.unexpectedResponse
            }

        case .systemProxy:
            let directory = URL(
                fileURLWithPath: LocalSystemProxyRunner.rulesetsDirectory,
                isDirectory: true
            )
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
            let destination = directory.appendingPathComponent(name)
            try data.write(to: destination, options: [.atomic])
            try? fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: destination.path
            )
        }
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

    var monitoringSession: Bool {
        if isConnected { return true }
        if case .failed = connectionState {
            return activeTunnelMode == .tun && daemonStatus?.routeUnconfirmed == true
        }
        return false
    }

    func startStatusPolling() {
        statusPollTask?.cancel()
        statusPollGeneration &+= 1
        let generation = statusPollGeneration
        statusPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.statusPollGeneration == generation,
                      self.monitoringSession else {
                    return
                }
                await self.refreshRuntimeStatus()
                guard !Task.isCancelled,
                      self.statusPollGeneration == generation,
                      self.monitoringSession else {
                    return
                }
                let intervalSeconds = self.daemonStatus?.routeUnconfirmed == true ? 1 : (self.isMainWindowVisible ? 2 : 10)
                do {
                    try await Task.sleep(for: .seconds(intervalSeconds))
                } catch {
                    return
                }
            }
        }
    }

    func stopStatusPolling() {
        statusPollTask?.cancel()
        statusPollTask = nil
        statusPollGeneration &+= 1
    }

    func refreshRuntimeStatus() async {
        let pollGeneration = statusPollGeneration
        if isMainWindowVisible {
            refreshUIMemory()
        }
        guard monitoringSession, !isReloading, let mode = activeTunnelMode else { return }
        let language = config.settings.effectiveLanguage

        switch mode {
        case .tun:
            do {
                let response = try await ipcClient.send(.status)
                guard isCurrentStatusResponse(
                    generation: pollGeneration,
                    mode: mode
                ) else {
                    return
                }
                switch response {
                case .ok(let status):
                    if !daemonReachable {
                        daemonReachable = true
                    }
                    if shouldPublishDaemonStatus(status) {
                        daemonStatus = status
                        corePhysFootprintBytes = status.corePhysFootprintBytes
                        if let port = status.clashAPIPort,
                           let secret = status.clashAPISecret {
                            configureClashClient(port: port, secret: secret)
                        }
                    }
                    if status.routeUnconfirmed == true { return }
                    if !status.isRunning {
                        let message = status.lastError
                            ?? L10n.t("error.singbox_stopped", language)
                        saveTrafficLedgerNow()
                        cleanupRuntimeState()
                        connectionState = .failed(message)
                        errorMessage = message
                        stopAllPolling()
                    } else {
                        await sampleTrafficIfDue()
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
                guard isCurrentStatusResponse(
                    generation: pollGeneration,
                    mode: mode
                ) else {
                    return
                }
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
                saveTrafficLedgerNow()
                await runner.stop(
                    resetSystemProxy: runner.hasConfiguredSystemProxy,
                    language: language
                )
                guard isCurrentStatusResponse(
                    generation: pollGeneration,
                    mode: mode
                ) else {
                    return
                }
                localRunner = nil
                cleanupRuntimeState()
                connectionState = .failed(message)
                errorMessage = message
                stopAllPolling()
            } else {
                await sampleTrafficIfDue()
            }
        }
    }

    private func isCurrentStatusResponse(
        generation: UInt64,
        mode: TunnelMode
    ) -> Bool {
        !Task.isCancelled
            && statusPollGeneration == generation
            && monitoringSession
            && activeTunnelMode == mode
            && !isReloading
    }

    private func shouldPublishDaemonStatus(_ status: DaemonStatus) -> Bool {
        guard !isMainWindowVisible, let current = daemonStatus else {
            return true
        }

        var currentComparable = current
        var newComparable = status
        currentComparable.uptimeSeconds = 0
        newComparable.uptimeSeconds = 0
        if currentComparable == newComparable {
            return false
        }

        currentComparable.corePhysFootprintBytes = 0
        newComparable.corePhysFootprintBytes = 0
        currentComparable.daemonPhysFootprintBytes = 0
        newComparable.daemonPhysFootprintBytes = 0
        guard currentComparable == newComparable else {
            return true
        }

        let threshold: UInt64 = 256 * 1024
        return absoluteDifference(
            current.corePhysFootprintBytes,
            status.corePhysFootprintBytes
        ) >= threshold
            || absoluteDifference(
                current.daemonPhysFootprintBytes,
                status.daemonPhysFootprintBytes
            ) >= threshold
    }

    private func absoluteDifference(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        lhs >= rhs ? lhs - rhs : rhs - lhs
    }

    private func reconcileConnectionsPolling() {
        let canPollConnections = isConnected
            && isConnectionsTabActive
            && isMainWindowVisible
            && !isConnectionsPaused

        if canPollConnections {
            if connectionsPollTask == nil {
                startConnectionsPolling()
            }
        } else {
            stopConnectionsPolling()
        }

        if canPollConnections, logsExpanded {
            if logsPollTask == nil {
                startLogsPolling()
            }
        } else {
            stopLogsPolling()
        }
    }

    func startConnectionsPolling() {
        connectionsPollTask?.cancel()
        guard isConnectionsTabActive,
              isConnected,
              isMainWindowVisible,
              !isConnectionsPaused else {
            connectionsPollTask = nil
            return
        }
        connectionsPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.isConnectionsTabActive,
                      self.isConnected,
                      self.isMainWindowVisible,
                      !self.isConnectionsPaused else {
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
        connectionsPollGeneration &+= 1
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
        guard isMainWindowVisible, !isConnectionsPaused else { return }
        let generation = connectionsPollGeneration
        let expectedSession = sessionGeneration
        do {
            let snapshot = try await client.fetchConnections()
            guard sessionGeneration == expectedSession,
                  connectionsPollGeneration == generation,
                  clashClient === client,
                  isConnected,
                  isConnectionsTabActive,
                  isMainWindowVisible,
                  !isConnectionsPaused else {
                return
            }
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
            lastTrafficSampleAt = Date()
            recordTrafficSample(
                upload: snapshot.uploadTotal,
                download: snapshot.downloadTotal,
                forceSave: false
            )
        } catch {
            // Transient loopback errors are ignored while polling.
        }
    }

    private var activeCorePID: Int32? {
        switch activeTunnelMode {
        case .tun:
            return daemonStatus?.corePID
        case .systemProxy:
            return localStatus.pid
        case nil:
            return daemonStatus?.corePID ?? localStatus.pid
        }
    }

    private func sampleTrafficIfDue() async {
        guard isConnected, !isReloading else { return }
        if isConnectionsTabActive && isMainWindowVisible && !isConnectionsPaused {
            return
        }
        guard Date().timeIntervalSince(lastTrafficSampleAt) >= 10 else { return }
        await sampleTrafficTotalsNow(forceSave: false)
    }

    func sampleTrafficTotalsNow(forceSave: Bool = false) async {
        guard let client = clashClient else {
            if forceSave {
                saveTrafficLedgerNow()
            }
            return
        }
        do {
            let totals = try await client.fetchTrafficTotals()
            lastTrafficSampleAt = Date()
            recordTrafficSample(
                upload: totals.uploadTotal,
                download: totals.downloadTotal,
                forceSave: forceSave
            )
        } catch {
            if forceSave {
                saveTrafficLedgerNow()
            }
        }
    }

    private func recordTrafficSample(
        upload: Int64,
        download: Int64,
        forceSave: Bool
    ) {
        let now = Date()
        let changed = trafficLedger.recordSample(
            upload: upload,
            download: download,
            corePID: activeCorePID,
            now: now
        )
        if changed {
            hasUnsavedTrafficChanges = true
        }
        if forceSave || (hasUnsavedTrafficChanges && now.timeIntervalSince(lastTrafficSaveAt) >= 30) {
            saveTrafficLedgerNow()
        }
    }

    func saveTrafficLedgerNow() {
        guard hasUnsavedTrafficChanges else { return }
        do {
            try TrafficUsageStore.shared.save(trafficLedger)
            hasUnsavedTrafficChanges = false
            lastTrafficSaveAt = Date()
        } catch {
            // Best-effort persistence for usage stats.
        }
    }

    func resetTrafficUsage() {
        trafficLedger.reset(keepCoreBaseline: isConnected)
        hasUnsavedTrafficChanges = true
        saveTrafficLedgerNow()
    }

    func startLogsPolling() {
        logsPollTask?.cancel()
        guard isConnectionsTabActive,
              isConnected,
              isMainWindowVisible,
              !isConnectionsPaused,
              logsExpanded else {
            logsPollTask = nil
            return
        }
        logsPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.isConnectionsTabActive,
                      self.isConnected,
                      self.isMainWindowVisible,
                      !self.isConnectionsPaused,
                      self.logsExpanded else {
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
        logsPollGeneration &+= 1
        logsPollTask?.cancel()
        logsPollTask = nil
    }

    func refreshRecentLogs() async {
        guard isConnected, isConnectionsTabActive else {
            recentLogs = []
            return
        }
        guard isMainWindowVisible, logsExpanded, !isConnectionsPaused else { return }
        let generation = logsPollGeneration
        let expectedSession = sessionGeneration
        switch activeTunnelMode {
        case .tun:
            do {
                let response = try await ipcClient.send(.recentLogs(limit: 500))
                guard sessionGeneration == expectedSession,
                      logsPollGeneration == generation,
                      isConnected,
                      isConnectionsTabActive,
                      isMainWindowVisible,
                      logsExpanded,
                      !isConnectionsPaused else {
                    return
                }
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
            agentRuntimeVersion = status.routeVersion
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
        sessionGeneration &+= 1
        statusPollGeneration &+= 1
        connectionsPollGeneration &+= 1
        logsPollGeneration &+= 1
        reloadDebounceTask?.cancel()
        reloadDebounceTask = nil
        activeReloadTask?.cancel()
        activeReloadTask = nil
        ruleSetPrefetchTask?.cancel()
        ruleSetPrefetchTask = nil
        activeNodeHealthTask?.cancel()
        activeNodeHealthTask = nil
        activeNodeUnreachable = false
        isCheckingActiveNode = false
        pendingReloadAfterCurrent = false
        setActiveRuntime(nil)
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

    func nextPingGeneration(for key: String) -> UInt64 {
        pingGenerationCounter &+= 1
        pingGenerationByKey[key] = pingGenerationCounter
        return pingGenerationCounter
    }

    func clearPingData(for subscriptionID: UUID) {
        let prefix = "\(subscriptionID.uuidString.lowercased())|"
        serverDelays = serverDelays.filter { !$0.key.hasPrefix(prefix) }
        failedPingKeys = failedPingKeys.filter { !$0.hasPrefix(prefix) }
        pingingKeys = pingingKeys.filter { !$0.hasPrefix(prefix) }
        pingInFlightKeys = pingInFlightKeys.filter { !$0.hasPrefix(prefix) }
        pingGenerationByKey = pingGenerationByKey.filter { !$0.key.hasPrefix(prefix) }
    }

    func validPingKeys() -> Set<String> {
        var validKeys = Set<String>()
        for subscription in config.subscriptions {
            for node in subscription.nodes {
                validKeys.insert(
                    Self.pingKey(
                        subscriptionID: subscription.id,
                        nodeKey: node.nodeKey
                    )
                )
            }
        }
        return validKeys
    }

    func pruneStalePingResults() {
        let validKeys = validPingKeys()

        if serverDelays.keys.contains(where: { !validKeys.contains($0) }) {
            serverDelays = serverDelays.filter { validKeys.contains($0.key) }
        }
        if !failedPingKeys.isSubset(of: validKeys) {
            failedPingKeys = failedPingKeys.intersection(validKeys)
        }
        if !pingingKeys.isSubset(of: validKeys) {
            pingingKeys = pingingKeys.intersection(validKeys)
        }
        if !pingInFlightKeys.isSubset(of: validKeys) {
            pingInFlightKeys = pingInFlightKeys.intersection(validKeys)
        }
        if pingGenerationByKey.keys.contains(where: { !validKeys.contains($0) }) {
            pingGenerationByKey = pingGenerationByKey.filter { validKeys.contains($0.key) }
        }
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
        CompiledRuntime(
            routes: AgentRoutes(compiled: compiled.jsonData),
            secret: secret,
            outboundTagsByNodeKey: compiled.outboundTagsByNodeKey,
            subscriptionAutoTags: compiled.subscriptionAutoTags,
            subscriptionSelectTags: compiled.subscriptionSelectTags,
            emittedOutboundTags: compiled.emittedOutboundTags,
            globalProxyMembers: compiled.globalProxyMembers,
            subscriptionSelectMembers: compiled.subscriptionSelectMembers
        )
    }

    private func setActiveRuntime(_ runtime: CompiledRuntime?) {
        activeRuntime = runtime
        outboundDisplayNamesCache = nil
    }
}

private struct RemoteRuleSetCandidate: Sendable {
    let index: Int
    let tag: String
    let fileName: String
    let url: URL
    let existedBefore: Bool
}

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private static let allowedRedirectHosts: Set<String> = [
        "cdn.jsdelivr.net",
        "raw.githubusercontent.com",
        "objects.githubusercontent.com",
        "github.com",
    ]

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let redirectURL = request.url,
              redirectURL.scheme?.lowercased() == "https",
              let redirectHost = redirectURL.host?.lowercased(),
              !redirectHost.isEmpty else {
            completionHandler(nil)
            return
        }

        let originalHost = task.originalRequest?.url?.host?.lowercased()
        if redirectHost == originalHost || Self.allowedRedirectHosts.contains(redirectHost) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}

private let maxRemoteRuleSetBytes = 2_800_000 // ~3.73 MB Base64 + JSON envelope < 4 MiB IPC frame limit

private func downloadRemoteRuleSetPayload(
    from url: URL,
    proxyPort: Int? = nil
) async throws -> Data {
    var request = URLRequest(
        url: url,
        cachePolicy: .reloadIgnoringLocalCacheData,
        timeoutInterval: 20
    )
    request.setValue("NativeVPN", forHTTPHeaderField: "User-Agent")

    let delegate = NoRedirectSessionDelegate()
    let cfg = URLSessionConfiguration.ephemeral
    if let proxyPort, (1...65535).contains(proxyPort) {
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: proxyPort,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: proxyPort,
        ]
    }
    let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    defer {
        session.invalidateAndCancel()
    }

    let (bytes, response) = try await session.bytes(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
        throw RuleSetPreparationError.invalidResponse
    }
    guard (200..<300).contains(httpResponse.statusCode) else {
        throw RuleSetPreparationError.httpStatus(httpResponse.statusCode)
    }
    if httpResponse.expectedContentLength > Int64(maxRemoteRuleSetBytes) {
        throw RuleSetPreparationError.payloadTooLarge(
            Int(max(httpResponse.expectedContentLength, 0))
        )
    }

    var data = Data()
    if httpResponse.expectedContentLength > 0 {
        data.reserveCapacity(min(Int(httpResponse.expectedContentLength), maxRemoteRuleSetBytes))
    }
    for try await byte in bytes {
        if data.count >= maxRemoteRuleSetBytes {
            throw RuleSetPreparationError.payloadTooLarge(data.count + 1)
        }
        data.append(byte)
    }

    guard data.count >= 8 else {
        throw RuleSetPreparationError.invalidSRSHeader
    }
    // sing-box binary SRS header: "SRS" magic (3 bytes) + version (1...3) + zlib stream header (0x78)
    guard data[0] == 0x53,
          data[1] == 0x52,
          data[2] == 0x53,
          (1...3).contains(data[3]),
          data[4] == 0x78 else {
        throw RuleSetPreparationError.invalidSRSHeader
    }
    return data
}

private enum RuleSetPreparationError: LocalizedError {
    case invalidResponse
    case httpStatus(Int)
    case emptyPayload
    case payloadTooLarge(Int)
    case invalidSRSHeader
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "server returned a non-HTTP response"
        case .httpStatus(let code):
            return "server returned HTTP \(code)"
        case .emptyPayload:
            return "downloaded file is empty"
        case .payloadTooLarge(let bytes):
            return "downloaded file is too large (\(bytes) bytes)"
        case .invalidSRSHeader:
            return "downloaded file does not have an SRS header"
        case .installFailed(let message):
            return message.isEmpty ? "rule-set installation failed" : message
        }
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
