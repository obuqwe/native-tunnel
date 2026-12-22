import AppKit
import Combine
import Darwin
import SwiftUI
import VPNCore

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    enum Tab: String, CaseIterable {
        case subscriptions
        case apps
        case rules
        case connections
        case settings

        var titleKey: String {
            switch self {
            case .subscriptions: return "tab.subscriptions"
            case .apps: return "tab.apps"
            case .rules: return "tab.rules"
            case .connections: return "tab.connections"
            case .settings: return "tab.settings"
            }
        }

        func title(_ language: AppLanguage) -> String {
            L10n.t(titleKey, language)
        }

        var systemImage: String {
            switch self {
            case .subscriptions: return "list.bullet.rectangle"
            case .apps: return "app.badge"
            case .rules: return "arrow.triangle.branch"
            case .connections: return "network"
            case .settings: return "gearshape"
            }
        }

        var shortcutNumber: Int {
            switch self {
            case .subscriptions: return 1
            case .apps: return 2
            case .rules: return 3
            case .connections: return 4
            case .settings: return 5
            }
        }

        var toolbarIdentifier: NSToolbarItem.Identifier {
            switch self {
            case .subscriptions: return .nativeVPNSubscriptions
            case .apps: return .nativeVPNApps
            case .rules: return .nativeVPNRules
            case .connections: return .nativeVPNConnections
            case .settings: return .nativeVPNSettings
            }
        }
    }

    private struct ToolbarImageKey: Hashable {
        let tab: Tab
        let showsShortcut: Bool
    }

    private let viewModel: AppViewModel
    private var window: NSWindow?
    private var contentController: NSHostingController<AnyView>?
    private var selectedTab: Tab = .subscriptions
    private var appliedLanguage: AppLanguage
    private var cancellables = Set<AnyCancellable>()
    private var flagsMonitor: Any?
    private var isCommandHeld = false
    private var toolbarImageCache: [ToolbarImageKey: NSImage] = [:]

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.appliedLanguage = viewModel.language
        super.init()

        viewModel.$config
            .map { $0.settings.effectiveLanguage }
            .removeDuplicates()
            .sink { [weak self] language in
                Task { @MainActor in
                    self?.applyLanguage(language)
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidHide(_:)),
            name: NSApplication.didHideNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidUnhide(_:)),
            name: NSApplication.didUnhideNotification,
            object: nil
        )
    }

    func show(tab: Tab? = nil) {
        _ = NSApp.setActivationPolicy(.regular)
        if window == nil {
            createWindow()
        }
        if let tab {
            selectTab(tab)
        }
        if let window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
        syncMainWindowVisibility()
        DispatchQueue.main.async { [weak self] in
            self?.syncMainWindowVisibility()
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        removeFlagsMonitor()
        setCommandHeld(false)
        viewModel.setMainWindowVisible(false)
        removeWindowVisibilityObservers()
        #if DEBUG
        DevMemoryTracker.shared.stopSampling()
        #endif
        viewModel.setConnectionsTabActive(false)
        window?.toolbar?.delegate = nil
        window?.toolbar = nil
        window?.contentViewController = nil
        window?.contentView = nil
        window?.delegate = nil
        contentController = nil
        window = nil
        toolbarImageCache.removeAll(keepingCapacity: false)
        viewModel.compiledConfigPreview = ""
        AppDiscovery.shared.clear()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            _ = malloc_zone_pressure_relief(nil, 0)
            self?.viewModel.refreshUIMemory()
        }
        _ = NSApp.setActivationPolicy(.accessory)
    }

    func windowDidResignKey(_ notification: Notification) {
        setCommandHeld(false)
    }

    private func createWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.t("window.app_name", viewModel.language)
        window.minSize = NSSize(width: 900, height: 600)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self

        let toolbar = NSToolbar(identifier: "com.nativevpn.mainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        self.window = window
        installWindowVisibilityObservers(for: window)
        window.setContentSize(NSSize(width: 980, height: 680))
        window.center()
        installFlagsMonitor()
        selectTab(selectedTab)
    }

    private func installWindowVisibilityObservers(for window: NSWindow) {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(windowWillMiniaturize(_:)),
            name: NSWindow.willMiniaturizeNotification,
            object: window
        )
        center.addObserver(
            self,
            selector: #selector(windowDidDeminiaturize(_:)),
            name: NSWindow.didDeminiaturizeNotification,
            object: window
        )
        center.addObserver(
            self,
            selector: #selector(windowDidChangeOcclusionState(_:)),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
    }

    private func removeWindowVisibilityObservers() {
        guard let window else { return }
        let center = NotificationCenter.default
        center.removeObserver(
            self,
            name: NSWindow.willMiniaturizeNotification,
            object: window
        )
        center.removeObserver(
            self,
            name: NSWindow.didDeminiaturizeNotification,
            object: window
        )
        center.removeObserver(
            self,
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
    }

    private func syncMainWindowVisibility() {
        guard let window,
              !NSApp.isHidden,
              !window.isMiniaturized,
              window.occlusionState.contains(.visible) else {
            viewModel.setMainWindowVisible(false)
            return
        }
        viewModel.setMainWindowVisible(true)
    }

    @objc private func applicationDidHide(_ notification: Notification) {
        viewModel.setMainWindowVisible(false)
    }

    @objc private func applicationDidUnhide(_ notification: Notification) {
        syncMainWindowVisibility()
    }

    @objc func windowWillMiniaturize(_ notification: Notification) {
        viewModel.setMainWindowVisible(false)
    }

    @objc func windowDidDeminiaturize(_ notification: Notification) {
        syncMainWindowVisibility()
    }

    @objc func windowDidChangeOcclusionState(_ notification: Notification) {
        syncMainWindowVisibility()
    }

    private func installFlagsMonitor() {
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let mods = event.modifierFlags.intersection([.command, .option, .control])
            let held = mods == .command
            Task { @MainActor [weak self] in
                self?.setCommandHeld(held)
            }
            return event
        }
    }

    private func removeFlagsMonitor() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
    }

    private func setCommandHeld(_ held: Bool) {
        guard held != isCommandHeld else { return }
        isCommandHeld = held
        viewModel.isCommandKeyHeld = held
        if let toolbar = window?.toolbar {
            updateToolbarItems(in: toolbar, language: viewModel.language)
        }
    }

    func selectTab(_ tab: Tab) {
        if tab == selectedTab,
           contentController != nil,
           window?.contentViewController != nil {
            window?.toolbar?.selectedItemIdentifier = tab.toolbarIdentifier
            return
        }
        selectedTab = tab
        window?.toolbar?.selectedItemIdentifier = tab.toolbarIdentifier

        #if DEBUG
        DevMemoryTracker.shared.willSwitchTab(
            to: tab.rawValue,
            label: tab.title(viewModel.language)
        )
        #endif

        viewModel.setConnectionsTabActive(tab == .connections)

        let rootView = makeWindowRootView(for: tab, language: viewModel.language)
        if let existingController = contentController,
           window?.contentViewController === existingController {
            existingController.rootView = rootView
        } else {
            let hostingController = NSHostingController(rootView: rootView)
            hostingController.sizingOptions = []
            let existingSize = window?.contentView?.bounds.size

            contentController = hostingController
            window?.contentViewController = hostingController
            if let existingSize, existingSize.width > 0, existingSize.height > 0 {
                window?.setContentSize(existingSize)
            }
        }
        updateWindowTitle(language: viewModel.language)
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(nil)
        }
    }

    private func makeWindowRootView(
        for tab: Tab,
        language: AppLanguage
    ) -> AnyView {
        AnyView(
            VStack(spacing: 0) {
                ConnectionHeaderBar()
                makeRootView(for: tab)
                    .id(tab)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if DEBUG
                DevMemoryHUDBar()
                #endif
            }
            .environmentObject(viewModel)
            .environment(
                \.layoutDirection,
                L10n.isRTL(language) ? .rightToLeft : .leftToRight
            )
            .environment(
                \.locale,
                Locale(identifier: L10n.resolvedCode(for: language))
            )
        )
    }

    private func applyLanguage(_ language: AppLanguage) {
        guard language != appliedLanguage else { return }
        appliedLanguage = language
        guard let window else { return }

        contentController?.rootView = makeWindowRootView(
            for: selectedTab,
            language: language
        )
        updateWindowTitle(language: language)
        if let toolbar = window.toolbar {
            updateToolbarItems(in: toolbar, language: language)
            toolbar.validateVisibleItems()
        }
    }

    private func updateWindowTitle(language: AppLanguage) {
        window?.title = L10n.format(
            "window.title_format",
            language,
            selectedTab.title(language)
        )
    }

    private func updateToolbarItems(
        in toolbar: NSToolbar,
        language: AppLanguage
    ) {
        for item in toolbar.items {
            guard let tab = Tab.allCases.first(where: {
                $0.toolbarIdentifier == item.itemIdentifier
            }) else {
                continue
            }
            configureToolbarItem(item, for: tab, language: language)
        }
    }

    private func configureToolbarItem(
        _ item: NSToolbarItem,
        for tab: Tab,
        language: AppLanguage
    ) {
        let title = tab.title(language)
        item.label = title
        item.paletteLabel = title
        item.toolTip = "\(title) (⌘\(tab.shortcutNumber))"
        item.image = makeToolbarImage(for: tab, title: title)
    }

    private func makeToolbarImage(
        for tab: Tab,
        title: String
    ) -> NSImage? {
        let showShortcut = isCommandHeld
        let cacheKey = ToolbarImageKey(
            tab: tab,
            showsShortcut: showShortcut
        )
        if let cachedImage = toolbarImageCache[cacheKey] {
            cachedImage.accessibilityDescription = title
            return cachedImage
        }

        let canvasSize = NSSize(width: 32, height: 22)
        let symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 15,
            weight: .regular
        )
        guard let baseSymbol = NSImage(
            systemSymbolName: tab.systemImage,
            accessibilityDescription: title
        )?.withSymbolConfiguration(symbolConfiguration) else {
            return nil
        }

        let shortcutNumber = tab.shortcutNumber
        let symbolRect = NSRect(
            x: (canvasSize.width - baseSymbol.size.width) / 2,
            y: (canvasSize.height - baseSymbol.size.height) / 2,
            width: baseSymbol.size.width,
            height: baseSymbol.size.height
        )

        let renderedSymbol: NSImage
        if showShortcut {
            let paletteConfiguration = NSImage.SymbolConfiguration(
                paletteColors: [NSColor.labelColor]
            )
            renderedSymbol = NSImage(
                systemSymbolName: tab.systemImage,
                accessibilityDescription: title
            )?.withSymbolConfiguration(
                symbolConfiguration.applying(paletteConfiguration)
            ) ?? baseSymbol
            renderedSymbol.isTemplate = false
        } else {
            renderedSymbol = baseSymbol
            renderedSymbol.isTemplate = true
        }

        let image = NSImage(
            size: canvasSize,
            flipped: false
        ) { _ in
            renderedSymbol.draw(
                in: symbolRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )

            if showShortcut {
                let shortcut = "⌘\(shortcutNumber)" as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(
                        ofSize: 8.5,
                        weight: .bold
                    ),
                    .foregroundColor: NSColor.white,
                ]
                let textSize = shortcut.size(withAttributes: attributes)
                let badgeSize = NSSize(
                    width: ceil(textSize.width) + 5,
                    height: 11
                )
                let badgeRect = NSRect(
                    x: canvasSize.width - badgeSize.width - 1,
                    y: canvasSize.height - badgeSize.height - 1,
                    width: badgeSize.width,
                    height: badgeSize.height
                )
                NSColor.controlAccentColor.setFill()
                NSBezierPath(
                    roundedRect: badgeRect,
                    xRadius: 3.5,
                    yRadius: 3.5
                ).fill()
                shortcut.draw(
                    at: NSPoint(
                        x: badgeRect.midX - textSize.width / 2,
                        y: badgeRect.midY - textSize.height / 2
                    ),
                    withAttributes: attributes
                )
            }
            return true
        }
        image.isTemplate = !showShortcut
        toolbarImageCache[cacheKey] = image
        return image
    }

    private func makeRootView(for tab: Tab) -> AnyView {
        switch tab {
        case .subscriptions:
            return AnyView(SubscriptionsView())
        case .apps:
            return AnyView(AppsRoutingView())
        case .rules:
            return AnyView(RulesView())
        case .connections:
            return AnyView(ConnectionsView())
        case .settings:
            return AnyView(SettingsView())
        }
    }

    @objc
    private func toolbarItemSelected(_ sender: NSToolbarItem) {
        guard let tab = Tab.allCases.first(where: {
            $0.toolbarIdentifier == sender.itemIdentifier
        }) else {
            return
        }
        selectTab(tab)
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(
        _ toolbar: NSToolbar
    ) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(
        _ toolbar: NSToolbar
    ) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace]
            + Tab.allCases.map(\.toolbarIdentifier)
            + [.flexibleSpace]
    }

    func toolbarSelectableItemIdentifiers(
        _ toolbar: NSToolbar
    ) -> [NSToolbarItem.Identifier] {
        Tab.allCases.map(\.toolbarIdentifier)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = Tab.allCases.first(where: {
            $0.toolbarIdentifier == itemIdentifier
        }) else {
            return nil
        }

        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        configureToolbarItem(item, for: tab, language: viewModel.language)
        item.target = self
        item.action = #selector(toolbarItemSelected(_:))
        return item
    }
}

private extension NSToolbarItem.Identifier {
    static let nativeVPNSubscriptions = NSToolbarItem.Identifier(
        "com.nativevpn.toolbar.subscriptions"
    )
    static let nativeVPNApps = NSToolbarItem.Identifier(
        "com.nativevpn.toolbar.apps"
    )
    static let nativeVPNRules = NSToolbarItem.Identifier(
        "com.nativevpn.toolbar.rules"
    )
    static let nativeVPNConnections = NSToolbarItem.Identifier(
        "com.nativevpn.toolbar.connections"
    )
    static let nativeVPNSettings = NSToolbarItem.Identifier(
        "com.nativevpn.toolbar.settings"
    )
}
