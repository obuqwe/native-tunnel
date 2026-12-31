import SwiftUI

struct AgentSettingsView: View {
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        let ru = model.language == .ru
        GroupBox("Native VPN MCP") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(ru ? "Разрешить агентам" : "Allow agents", isOn: $model.allowAgents)
                Text(
                    ru
                        ? "На время работы Native. Изменения требуют подтверждения. Одно временное правило для TUN."
                        : "For this session. Changes require approval. One temporary TUN rule at a time."
                )
                .foregroundStyle(.secondary)
                if let grant = model.agentGrant {
                    Text(grant).textSelection(.enabled)
                    Button(ru ? "Отозвать разрешение на повторы" : "Revoke repeat permission") {
                        model.clearAgentGrant()
                    }
                }
                if let route = model.daemonStatus?.temporaryRoute {
                    Divider()
                    Text(ru ? "Все процессы по пути" : "All processes at path").bold()
                    Text(route.executable).textSelection(.enabled)
                    Text(route.domains.joined(separator: ", "))
                    Text(route.expiresAt, style: .timer).monospacedDigit()
                    if model.daemonStatus?.routeUnconfirmed == true {
                        Text(ru ? "Состояние не подтверждено" : "State unconfirmed").foregroundStyle(.orange)
                    }
                    Button(ru ? "Отменить исключение" : "Revert exception") { model.cancelAgentRoute() }
                }
                if let problem = model.agentProblem { Text(problem).foregroundStyle(.red) }
                if !model.agentLog.isEmpty {
                    DisclosureGroup(ru ? "Журнал изменений" : "Change history") {
                        ForEach(model.agentLog.indices, id: \.self) { i in
                            Text(model.agentLog[i]).font(.caption).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }
}
