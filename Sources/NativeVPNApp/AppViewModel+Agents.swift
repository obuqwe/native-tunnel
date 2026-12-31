import AgentIPC
import AppKit
import SharedIPC
import VPNCore

extension AppViewModel: AgentHost {
    func startAgentChannel() {
        do {
            try AgentChannel.listen { [weak self] call in
                guard let self, !self.isShuttingDown else { return .error("gui_unavailable") }
                guard self.allowAgents else { return .error("integration_disabled") }
                if self.activeTunnelMode == .tun && self.isConnected {
                    guard !self.isReloading, case .ok(let status) = try? await self.ipcClient.send(.status),
                        !self.isReloading, self.activeTunnelMode == .tun
                    else { return .error("state_unconfirmed") }
                    self.daemonStatus = status
                }
                return await self.agentService.handle(call, host: self)
            }
        } catch { agentProblem = "MCP · IPC unavailable" }
    }

    var agentState: AgentState {
        let status = daemonStatus
        let mode = activeTunnelMode ?? config.settings.tunnelMode
        let known = status?.routeVersion == agentRuntimeVersion && activeRuntime != nil
        return AgentState(
            enabled: allowAgents && !isShuttingDown, mode: mode, routingMode: config.settings.routingMode,
            running: isConnected && (mode == .systemProxy || status?.isRunning == true),
            version: status?.routeVersion, revision: agentRevision,
            lease: status?.temporaryRoute, routes: known ? activeRuntime?.routes : nil,
            limited: !known || config.settings.effectiveKillSwitchEnabled || status?.killSwitchActive == true
                || config.settings.tunnelMode != mode,
            uncertain: status?.routeUnconfirmed == true || isReloading || reloadDebounceTask != nil
                || !pendingAppRuleDomains.isEmpty || isBusy)
    }

    func agentConnections() async throws -> [ClashConnection] {
        guard let client = clashClient, activeTunnelMode == .tun, allowAgents else {
            throw AgentError("tun_unavailable")
        }
        return try await client.fetchConnections(timeout: 1).connections
    }

    func approve(path: String, pid: Int32?, domains: [String], seconds: Int) -> AgentApproval {
        let ru = language == .ru
        let scope = "\(path)\n\(domains.joined(separator: ", ")) · \(seconds) s"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = ru ? "Разрешить прямой выход в обход VPN?" : "Allow direct access outside VPN?"
        let warning =
            ru
            ? "Правило охватит все процессы по этому пути, включая другие AVD и приложения. Входят поддомены. Перезагрузка прервёт текущие соединения."
            : "Includes subdomains and all processes at this path, potentially multiple AVDs and apps. Reload interrupts connections."
        alert.informativeText = scope + (pid.map { "\nPID \($0)" } ?? "") + "\n\n" + warning
        alert.addButton(withTitle: ru ? "Отмена" : "Cancel")
        alert.addButton(withTitle: ru ? "Разрешить" : "Allow")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title =
            ru
            ? "Разрешать повторы для этого файла и доменов до \(seconds) с в этом сеансе"
            : "Allow repeats for this file and domains up to \(seconds) s this session"
        NSApp.activate(ignoringOtherApps: true)
        let timeout = Timer(timeInterval: 75, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.abortModal() }
        }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        defer { timeout.invalidate() }
        guard alert.runModal() == .alertSecondButtonReturn, allowAgents else { return .deny }
        if alert.suppressionButton?.state == .on {
            agentGrant = scope
            return .repeatScope
        }
        return .once
    }

    func clearAgentGrant() {
        agentGrant = nil
        agentService.resetPermissions()
        agentRevision = UUID()
    }

    func audit(_ message: String) {
        agentLog.insert("\(Date().ISO8601Format()) · \(message)", at: 0)
        if agentLog.count > 30 { agentLog.removeLast() }
    }

    func trackAgentRoute(from old: DaemonStatus?, to new: DaemonStatus?) {
        guard let new else { return }
        if old?.routeVersion != new.routeVersion || old?.temporaryRoute != new.temporaryRoute { agentRevision = UUID() }
        let warning = "MCP · state_unconfirmed"
        guard new.routeUnconfirmed != true else {
            if new.lastError != nil, activeTunnelMode == .tun, isConnected {
                connectionState = .failed(warning)
                errorMessage = warning
                agentProblem = warning
            }
            return
        }
        if old?.routeUnconfirmed == true, new.isRunning, activeTunnelMode == .tun,
            connectionState == .failed(warning)
        {
            connectionState = .connected
            if errorMessage == warning { errorMessage = nil }
            if agentProblem == warning { agentProblem = nil }
        }
        if let route = new.temporaryRoute, old?.temporaryRoute != route || old?.routeUnconfirmed == true {
            audit(
                "applied_unverified · \(route.executable) · \(route.domains.joined(separator: ", ")) · \(route.expiresAt.ISO8601Format())"
            )
        }
        if let route = old?.temporaryRoute, new.temporaryRoute == nil {
            audit(
                "ended · \(route.executable) · \(route.domains.joined(separator: ", ")) · \(route.expiresAt.ISO8601Format())"
            )
        }
    }

    func cancelAgentRoute() {
        guard let lease = daemonStatus?.temporaryRoute else { return }
        Task { try? await changeRoute(.removeTemporary(lease.id)) }
    }

    func changeRoute(_ request: DaemonRequest) async throws {
        guard !isReloading, activeTunnelMode == .tun, isConnected else { throw AgentError("busy") }
        let generation = sessionGeneration
        isReloading = true
        defer {
            isReloading = false
            if generation == sessionGeneration && pendingReloadAfterCurrent {
                pendingReloadAfterCurrent = false
                scheduleReloadAfterConfigChange()
            }
        }
        let applying: TemporaryRoute?
        if case .applyTemporary(let version, let lease) = request {
            guard allowAgents, agentRuntimeVersion == version else { throw AgentError("stale_plan") }
            applying = lease
            audit(
                "apply · \(lease.executable) · \(lease.domains.joined(separator: ", ")) · \(lease.expiresAt.ISO8601Format())"
            )
        } else if case .removeTemporary = request {
            applying = nil
        } else {
            throw AgentError("invalid_arguments")
        }
        guard generation == sessionGeneration, !isShuttingDown,
            applying == nil || (allowAgents && !pendingReloadAfterCurrent)
        else { throw AgentError("stale_plan") }
        let client = IPCClient(timeout: 40)
        do {
            let response = try await client.send(request)
            guard generation == sessionGeneration, case .ok(let status) = response, status.isRunning,
                status.routeUnconfirmed != true, status.temporaryRoute == applying
            else { throw AgentError("reload_failed") }
            daemonStatus = status
            if let applying, !allowAgents {
                guard case .ok(let restored) = try await client.send(.removeTemporary(applying.id)),
                    restored.isRunning, restored.temporaryRoute == nil
                else { throw AgentError("state_unconfirmed") }
                daemonStatus = restored
            }
            connections = []
            agentProblem = nil
        } catch {
            if generation == sessionGeneration, case .ok(let status) = try? await ipcClient.send(.status) {
                daemonStatus = status
                if status.isRunning, status.temporaryRoute == nil, status.routeUnconfirmed == false, applying != nil {
                    agentProblem = "MCP · reload_failed"
                    throw AgentError("reload_failed")
                }
            }
            agentProblem = "MCP · state_unconfirmed"
            throw AgentError("state_unconfirmed")
        }
    }
}
