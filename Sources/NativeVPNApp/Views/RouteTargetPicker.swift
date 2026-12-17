import SwiftUI
import VPNCore

enum RouteTargetChoice: Hashable {
    case direct
    case block
    case globalProxy
    case subscriptionAuto(UUID)
    case subscriptionSelect(UUID)
    case specificServer(UUID, String)

    init(_ target: RouteTarget) {
        switch target {
        case .direct:
            self = .direct
        case .block:
            self = .block
        case .globalProxy:
            self = .globalProxy
        case .subscriptionAuto(let subscriptionID):
            self = .subscriptionAuto(subscriptionID)
        case .subscriptionSelect(let subscriptionID):
            self = .subscriptionSelect(subscriptionID)
        case .specificServer(let subscriptionID, let nodeKey, _):
            self = .specificServer(subscriptionID, nodeKey)
        }
    }
}

@MainActor
struct RouteTargetPicker: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Binding var target: RouteTarget
    var showFallbackToggle = true

    var body: some View {
        let language = viewModel.language
        VStack(alignment: .leading, spacing: 4) {
            Picker(L10n.t("common.route", language), selection: choiceBinding) {
                Text(L10n.t("route.direct", language))
                    .tag(RouteTargetChoice.direct)
                Text(L10n.t("route.block", language))
                    .tag(RouteTargetChoice.block)
                Text(L10n.t("route.globalProxy", language))
                    .tag(RouteTargetChoice.globalProxy)

                ForEach(viewModel.config.subscriptions) { subscription in
                    Section(
                        L10n.format(
                            "route.subscription",
                            language,
                            subscription.name
                        )
                    ) {
                        Text(
                            L10n.format(
                                "route.subscriptionAuto",
                                language,
                                subscription.name
                            )
                        )
                            .tag(RouteTargetChoice.subscriptionAuto(subscription.id))
                        Text(
                            L10n.format(
                                "route.subscriptionManual",
                                language,
                                subscription.name
                            )
                        )
                            .tag(RouteTargetChoice.subscriptionSelect(subscription.id))

                        ForEach(viewModel.sortedNodes(for: subscription)) { node in
                            Text(nodeMenuLabel(node, in: subscription, language: language))
                                .tag(
                                    RouteTargetChoice.specificServer(
                                        subscription.id,
                                        node.nodeKey
                                    )
                                )
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

            if showFallbackToggle,
               case .specificServer = target {
                Toggle(
                    L10n.t("route.fallback", language),
                    isOn: fallbackBinding
                )
                .toggleStyle(.checkbox)
                .font(.caption)
                .controlSize(.small)
            }
        }
    }

    private var choiceBinding: Binding<RouteTargetChoice> {
        Binding(
            get: { RouteTargetChoice(target) },
            set: { choice in
                switch choice {
                case .direct:
                    target = .direct
                case .block:
                    target = .block
                case .globalProxy:
                    target = .globalProxy
                case .subscriptionAuto(let subscriptionID):
                    target = .subscriptionAuto(subscriptionID: subscriptionID)
                case .subscriptionSelect(let subscriptionID):
                    target = .subscriptionSelect(subscriptionID: subscriptionID)
                case .specificServer(let subscriptionID, let nodeKey):
                    let fallback: Bool
                    if case .specificServer(
                        let currentSubscriptionID,
                        let currentNodeKey,
                        let currentFallback
                    ) = target,
                       currentSubscriptionID == subscriptionID,
                       currentNodeKey == nodeKey {
                        fallback = currentFallback
                    } else {
                        fallback = true
                    }
                    target = .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: nodeKey,
                        fallbackToSubAuto: fallback
                    )
                }
            }
        )
    }

    private var fallbackBinding: Binding<Bool> {
        Binding(
            get: {
                if case .specificServer(_, _, let fallback) = target {
                    return fallback
                }
                return true
            },
            set: { newValue in
                if case .specificServer(let subscriptionID, let nodeKey, _) = target {
                    target = .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: nodeKey,
                        fallbackToSubAuto: newValue
                    )
                }
            }
        )
    }

    private func nodeMenuLabel(
        _ node: ServerNode,
        in subscription: Subscription,
        language: AppLanguage
    ) -> String {
        let pingKey = AppViewModel.pingKey(
            subscriptionID: subscription.id,
            nodeKey: node.nodeKey
        )
        if let delay = viewModel.serverDelays[pingKey] {
            let ms = L10n.format("common.unit.ms", language, String(delay))
            return "   • \(node.name) [\(node.proto.badge)] · \(ms)"
        }
        return "   • \(node.name) [\(node.proto.badge)]"
    }
}
