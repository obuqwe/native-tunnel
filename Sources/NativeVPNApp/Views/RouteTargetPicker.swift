import AppKit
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
        let currentTarget = target
        let vm = viewModel
        let targetBinding = $target

        VStack(alignment: .leading, spacing: 4) {
            LazyRouteMenuButton(
                title: vm.targetSummary(currentTarget),
                accessibilityLabel: L10n.t("common.route", language),
                makeEntries: {
                    Self.makeMenuEntries(
                        target: currentTarget,
                        language: language,
                        viewModel: vm
                    )
                },
                onSelect: { choice in
                    switch choice {
                    case .direct:
                        targetBinding.wrappedValue = .direct
                    case .block:
                        targetBinding.wrappedValue = .block
                    case .globalProxy:
                        targetBinding.wrappedValue = .globalProxy
                    case .subscriptionAuto(let subscriptionID):
                        targetBinding.wrappedValue = .subscriptionAuto(
                            subscriptionID: subscriptionID
                        )
                    case .subscriptionSelect(let subscriptionID):
                        targetBinding.wrappedValue = .subscriptionSelect(
                            subscriptionID: subscriptionID
                        )
                    case .specificServer(let subscriptionID, let nodeKey):
                        let fallbackToSubAuto: Bool
                        if case .specificServer(
                            let currentSubscriptionID,
                            let currentNodeKey,
                            let currentFallback
                        ) = targetBinding.wrappedValue,
                        currentSubscriptionID == subscriptionID,
                        currentNodeKey == nodeKey {
                            fallbackToSubAuto = currentFallback
                        } else {
                            fallbackToSubAuto = false
                        }
                        targetBinding.wrappedValue = .specificServer(
                            subscriptionID: subscriptionID,
                            nodeKey: nodeKey,
                            fallbackToSubAuto: fallbackToSubAuto
                        )
                    }
                }
            )
            .frame(maxWidth: .infinity, alignment: .leading)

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

    private static func makeMenuEntries(
        target: RouteTarget,
        language: AppLanguage,
        viewModel: AppViewModel
    ) -> [RouteMenuEntry] {
        let currentChoice = RouteTargetChoice(target)
        var entries: [RouteMenuEntry] = [
            .item(
                title: L10n.t("route.direct", language),
                choice: .direct,
                isOn: currentChoice == .direct
            ),
            .item(
                title: L10n.t("route.block", language),
                choice: .block,
                isOn: currentChoice == .block
            ),
            .item(
                title: L10n.t("route.globalProxy", language),
                choice: .globalProxy,
                isOn: currentChoice == .globalProxy
            ),
        ]

        for subscription in viewModel.config.subscriptions {
            entries.append(.separator)
            entries.append(
                .header(
                    L10n.format(
                        "route.subscription",
                        language,
                        subscription.name
                    )
                )
            )

            let autoChoice = RouteTargetChoice.subscriptionAuto(subscription.id)
            entries.append(
                .item(
                    title: L10n.format(
                        "route.subscriptionAuto",
                        language,
                        subscription.name
                    ),
                    choice: autoChoice,
                    isOn: currentChoice == autoChoice
                )
            )

            let selectChoice = RouteTargetChoice.subscriptionSelect(subscription.id)
            entries.append(
                .item(
                    title: L10n.format(
                        "route.subscriptionManual",
                        language,
                        subscription.name
                    ),
                    choice: selectChoice,
                    isOn: currentChoice == selectChoice
                )
            )

            for node in viewModel.sortedNodes(for: subscription) {
                let choice = RouteTargetChoice.specificServer(
                    subscription.id,
                    node.nodeKey
                )
                entries.append(
                    .item(
                        title: nodeMenuLabel(
                            node,
                            in: subscription,
                            language: language,
                            viewModel: viewModel
                        ),
                        choice: choice,
                        isOn: currentChoice == choice
                    )
                )
            }
        }
        return entries
    }

    private static func nodeMenuLabel(
        _ node: ServerNode,
        in subscription: Subscription,
        language: AppLanguage,
        viewModel: AppViewModel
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

private enum RouteMenuEntry {
    case separator
    case header(String)
    case item(title: String, choice: RouteTargetChoice, isOn: Bool)
}

@MainActor
private struct LazyRouteMenuButton: View {
    let title: String
    let accessibilityLabel: String
    let makeEntries: () -> [RouteMenuEntry]
    let onSelect: (RouteTargetChoice) -> Void

    var body: some View {
        Button {
            RouteMenuPresenter.shared.popUp(
                entries: makeEntries(),
                onSelect: onSelect
            )
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(title)
    }
}

/// Single shared NSMenu presenter — zero AppKit NSView/NSMenu allocations per table row during scrolling.
@MainActor
private final class RouteMenuPresenter: NSObject, NSMenuDelegate {
    static let shared = RouteMenuPresenter()

    private let menu = NSMenu()
    private var currentOnSelect: ((RouteTargetChoice) -> Void)?
    private var popUpGeneration: UInt64 = 0

    private override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func popUp(
        entries: [RouteMenuEntry],
        onSelect: @escaping (RouteTargetChoice) -> Void
    ) {
        popUpGeneration &+= 1
        currentOnSelect = onSelect
        menu.removeAllItems()
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .header(let title):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            case .item(let title, let choice, let isOn):
                let item = NSMenuItem(
                    title: title,
                    action: #selector(selectMenuItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = choice
                item.state = isOn ? .on : .off
                item.isEnabled = true
                menu.addItem(item)
            }
        }

        let mouse = NSEvent.mouseLocation
        _ = menu.popUp(positioning: nil, at: mouse, in: nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        let closedGeneration = popUpGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.popUpGeneration == closedGeneration else { return }
            self.menu.removeAllItems()
            self.currentOnSelect = nil
        }
    }

    @objc private func selectMenuItem(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? RouteTargetChoice else {
            return
        }
        currentOnSelect?(choice)
    }
}
