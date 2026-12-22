import AppKit
import Combine
import VPNCore

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let viewModel: AppViewModel
    private let onOpenMainWindow: @MainActor () -> Void
    private let onOpenUpdate: @MainActor () -> Void

    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private weak var activeStatusMenuItem: NSMenuItem?
    private var menuRefreshTask: Task<Void, Never>?
    private var actionTargets: [MenuActionTarget] = []
    private var cancellables = Set<AnyCancellable>()

    init(
        viewModel: AppViewModel,
        onOpenMainWindow: @escaping @MainActor () -> Void,
        onOpenUpdate: @escaping @MainActor () -> Void
    ) {
        self.viewModel = viewModel
        self.onOpenMainWindow = onOpenMainWindow
        self.onOpenUpdate = onOpenUpdate
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu

        statusItem = item
        self.menu = menu
        updateIcon()

        viewModel.$connectionState
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateIcon()
                }
            }
            .store(in: &cancellables)

        viewModel.$config
            .map { $0.settings.effectiveLanguage }
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateIcon()
                }
            }
            .store(in: &cancellables)

        viewModel.$availableUpdate
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateIcon()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            viewModel.$uiPhysFootprintBytes,
            viewModel.$corePhysFootprintBytes
        )
        .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
        .sink { [weak self] _ in
            self?.updateTooltip()
        }
        .store(in: &cancellables)
    }

    private func formattedStatusLine(language: AppLanguage) -> String {
        let ramLine = L10n.format(
            "statusbar.ram_line",
            language,
            UIFormat.megabytes(viewModel.uiPhysFootprintBytes),
            UIFormat.megabytes(viewModel.corePhysFootprintBytes)
        )
        return L10n.format(
            "statusbar.status_line",
            language,
            viewModel.connectionStatusTitle,
            ramLine
        )
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        viewModel.refreshUIMemory()
        menuRefreshTask?.cancel()
        menu.removeAllItems()
        actionTargets.removeAll(keepingCapacity: true)

        let language = viewModel.language
        let vm = viewModel
        let statusTitle = formattedStatusLine(language: language)
        let statusItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        activeStatusMenuItem = statusItem

        menuRefreshTask = Task { @MainActor [weak self] in
            await vm.refreshRuntimeStatusNow()
            vm.refreshUIMemory()
            guard !Task.isCancelled, let self else { return }
            self.activeStatusMenuItem?.title = self.formattedStatusLine(
                language: self.viewModel.language
            )
            self.updateTooltip()
        }

        if let mode = viewModel.activeTunnelMode {
            let modeItem = NSMenuItem(
                title: L10n.format(
                    "statusbar.mode",
                    language,
                    L10n.tunnelModeName(mode, language)
                ),
                action: nil,
                keyEquivalent: ""
            )
            modeItem.isEnabled = false
            menu.addItem(modeItem)
        }

        if let update = viewModel.availableUpdate {
            let openUpdate = onOpenUpdate
            let updateItem = actionItem(
                title: L10n.format(
                    "statusbar.update_available",
                    language,
                    update.version
                )
            ) {
                openUpdate()
            }
            menu.addItem(updateItem)
        }

        menu.addItem(.separator())

        let toggleTitle: String
        if viewModel.isBusy {
            toggleTitle = viewModel.connectionStatusTitle
        } else {
            toggleTitle = L10n.t(
                viewModel.isConnected
                    ? "statusbar.disconnect"
                    : "statusbar.connect",
                language
            )
        }
        let toggleItem = actionItem(title: toggleTitle) {
            Task { await vm.toggleConnection() }
        }
        toggleItem.isEnabled = !viewModel.isBusy
        menu.addItem(toggleItem)

        let routingItem = NSMenuItem(
            title: L10n.t("statusbar.routing_mode", language),
            action: nil,
            keyEquivalent: ""
        )
        let routingMenu = NSMenu()
        routingMenu.autoenablesItems = false
        for mode in [RoutingMode.rule, .appOnly, .global] {
            let item = actionItem(title: L10n.routingModeName(mode, language)) {
                vm.setRoutingMode(mode)
            }
            item.state = viewModel.config.settings.routingMode == mode ? .on : .off
            routingMenu.addItem(item)
        }
        routingItem.submenu = routingMenu
        menu.addItem(routingItem)

        let enabledSubscriptions = viewModel.config.subscriptions.filter(\.enabled)
        if enabledSubscriptions.isEmpty {
            let emptyItem = NSMenuItem(
                title: L10n.t("statusbar.no_subscriptions", language),
                action: nil,
                keyEquivalent: ""
            )
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for subscription in enabledSubscriptions {
                let subscriptionItem = NSMenuItem(
                    title: subscription.name,
                    action: nil,
                    keyEquivalent: ""
                )
                let submenu = NSMenu()
                submenu.autoenablesItems = false

                let subscriptionID = subscription.id
                let autoItem = actionItem(
                    title: L10n.t("statusbar.auto_fastest", language)
                ) {
                    Task {
                        await vm.selectSubscriptionAuto(
                            subscriptionID: subscriptionID
                        )
                    }
                }
                autoItem.state = subscription.selectedNodeKey == nil ? .on : .off
                submenu.addItem(autoItem)

                if !subscription.nodes.isEmpty {
                    submenu.addItem(.separator())
                }

                for node in vm.sortedNodes(for: subscription) {
                    let nodeKey = node.nodeKey
                    let nodeItem = actionItem(
                        title: "\(node.name) [\(node.proto.badge)]"
                    ) {
                        Task {
                            await vm.selectSubscriptionServer(
                                subscriptionID: subscriptionID,
                                nodeKey: nodeKey
                            )
                        }
                    }
                    nodeItem.state = subscription.selectedNodeKey == node.nodeKey
                        ? .on
                        : .off
                    submenu.addItem(nodeItem)
                }

                subscriptionItem.submenu = submenu
                menu.addItem(subscriptionItem)
            }
        }

        menu.addItem(.separator())

        let openWindow = onOpenMainWindow
        let openItem = actionItem(
            title: L10n.t("statusbar.open", language)
        ) {
            openWindow()
        }
        menu.addItem(openItem)

        let quitItem = actionItem(title: L10n.t("statusbar.quit", language)) {
            NSApp.terminate(nil)
        }
        menu.addItem(quitItem)
        updateIcon()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuRefreshTask?.cancel()
        menuRefreshTask = nil
        activeStatusMenuItem = nil
        // AppKit dispatches the selected item's action after `menuDidClose(_:)`,
        // so release the item targets on the next main-queue turn.
        DispatchQueue.main.async { [weak self, weak menu] in
            menu?.removeAllItems()
            self?.actionTargets.removeAll(keepingCapacity: false)
        }
    }

    func updateIcon() {
        let symbolName: String
        switch viewModel.connectionState {
        case .connected:
            symbolName = "shield.fill"
        case .failed:
            symbolName = "exclamationmark.shield"
        case .disconnected, .connecting, .disconnecting:
            symbolName = "shield"
        }

        let configuration = NSImage.SymbolConfiguration(
            pointSize: 16,
            weight: .medium
        )
        let image: NSImage?
        if viewModel.availableUpdate != nil {
            image = makeUpdateBadgeImage(
                symbolName: symbolName,
                configuration: configuration
            )
        } else {
            let templateImage = NSImage(
                systemSymbolName: symbolName,
                accessibilityDescription: "NativeVPN"
            )?.withSymbolConfiguration(configuration)
            templateImage?.isTemplate = true
            image = templateImage
        }

        statusItem?.button?.image = image
        statusItem?.button?.imagePosition = .imageOnly
        updateTooltip()
    }

    private func updateTooltip() {
        let language = viewModel.language
        var tooltip = L10n.format(
            "statusbar.tooltip",
            language,
            viewModel.connectionStatusTitle,
            UIFormat.megabytes(viewModel.uiPhysFootprintBytes),
            UIFormat.megabytes(viewModel.corePhysFootprintBytes)
        )
        if let update = viewModel.availableUpdate {
            tooltip += "\n" + L10n.format(
                "statusbar.update_available",
                language,
                update.version
            )
        }
        statusItem?.button?.toolTip = tooltip
    }

    private func makeUpdateBadgeImage(
        symbolName: String,
        configuration: NSImage.SymbolConfiguration
    ) -> NSImage? {
        let paletteConfiguration = NSImage.SymbolConfiguration(
            paletteColors: [NSColor.labelColor]
        )
        let symbol = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: L10n.t("window.app_name", viewModel.language)
        )?.withSymbolConfiguration(
            configuration.applying(paletteConfiguration)
        )
        guard let symbol else { return nil }

        let image = NSImage(
            size: NSSize(width: 18, height: 18),
            flipped: false
        ) { _ in
            symbol.draw(in: NSRect(x: 0.5, y: 0.5, width: 16.5, height: 16.5))

            let dotRect = NSRect(x: 12.5, y: 12.5, width: 5.5, height: 5.5)
            NSColor.labelColor.withAlphaComponent(0.35).setFill()
            NSBezierPath(
                ovalIn: dotRect.insetBy(dx: -0.75, dy: -0.75)
            ).fill()
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    private func actionItem(
        title: String,
        action: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let target = MenuActionTarget(action: action)
        actionTargets.append(target)
        let item = NSMenuItem(
            title: title,
            action: #selector(MenuActionTarget.performAction),
            keyEquivalent: ""
        )
        item.target = target
        item.isEnabled = true
        return item
    }
}

@MainActor
private final class MenuActionTarget: NSObject {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func performAction() {
        action()
    }
}
