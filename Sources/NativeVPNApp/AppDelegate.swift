import AppKit
import Combine
import VPNCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: AppViewModel?
    private var windowController: MainWindowController?
    private var statusBarController: StatusBarController?
    private var isTerminating = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let isRelaunch = CommandLine.arguments.contains("--relaunch")
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
            if !others.isEmpty {
                if isRelaunch {
                    for oldApp in others {
                        if !oldApp.terminate() {
                            oldApp.forceTerminate()
                        }
                    }
                } else if let existing = others.first {
                    existing.activate(options: [.activateAllWindows])
                    exit(0)
                }
            }
        }

        _ = NSApp.setActivationPolicy(.accessory)

        let viewModel = AppViewModel()
        self.viewModel = viewModel
        viewModel.applyCurrentAppearance()
        installMainMenu()

        let windowController = MainWindowController(viewModel: viewModel)
        let statusBarController = StatusBarController(
            viewModel: viewModel,
            onOpenMainWindow: { [weak windowController] in
                windowController?.show()
            },
            onOpenUpdate: { [weak windowController, weak viewModel] in
                windowController?.show()
                windowController?.selectTab(.settings)
                viewModel?.promptInstallUpdate()
            }
        )

        self.windowController = windowController
        self.statusBarController = statusBarController

        viewModel.$config
            .sink { [weak self] config in
                let language = config.settings.effectiveLanguage
                Task { @MainActor in
                    self?.reinstallMainMenuIfNeeded(language: language)
                }
            }
            .store(in: &cancellables)

        statusBarController.install()
        viewModel.start()

        let startInBackground = CommandLine.arguments.contains("--background")
            || CommandLine.arguments.contains("--hidden")
        if !startInBackground {
            windowController.show()
        }
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        windowController?.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard !isTerminating else {
            return .terminateLater
        }
        isTerminating = true
        let viewModel = viewModel

        Task { @MainActor in
            await viewModel?.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.flushPendingAppRuleDomainsUpdates(reload: false)
        viewModel?.saveConfigNow()
        viewModel?.saveTrafficLedgerNow()
    }

    func applicationSupportsSecureRestorableState(
        _ app: NSApplication
    ) -> Bool {
        true
    }

    private func installMainMenu() {
        let language = viewModel?.language ?? .auto
        installedMenuLanguage = language
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        appMenuItem.title = L10n.t("window.app_name", language)
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        _ = appMenu.addItem(
            withTitle: L10n.t("menu.about", language),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let settingsMenuItem = appMenu.addItem(
            withTitle: L10n.t("tab.settings", language),
            action: #selector(openSettingsTab(_:)),
            keyEquivalent: ","
        )
        settingsMenuItem.target = self
        let toggleConnectionItem = appMenu.addItem(
            withTitle: L10n.t("menu.toggle_connection", language),
            action: #selector(toggleConnectionShortcut(_:)),
            keyEquivalent: "k"
        )
        toggleConnectionItem.keyEquivalentModifierMask = [.command, .shift]
        toggleConnectionItem.target = self
        appMenu.addItem(.separator())
        _ = appMenu.addItem(
            withTitle: L10n.t("menu.hide", language),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(.separator())
        _ = appMenu.addItem(
            withTitle: L10n.t("menu.quit", language),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        editMenuItem.title = L10n.t("menu.edit", language)
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L10n.t("menu.edit", language))
        _ = editMenu.addItem(
            withTitle: L10n.t("menu.undo", language),
            action: NSSelectorFromString("undo:"),
            keyEquivalent: "z"
        )
        let redoItem = editMenu.addItem(
            withTitle: L10n.t("menu.redo", language),
            action: NSSelectorFromString("redo:"),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        _ = editMenu.addItem(
            withTitle: L10n.t("menu.cut", language),
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        _ = editMenu.addItem(
            withTitle: L10n.t("menu.copy", language),
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        _ = editMenu.addItem(
            withTitle: L10n.t("menu.paste", language),
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        _ = editMenu.addItem(
            withTitle: L10n.t("menu.select_all", language),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        viewMenuItem.title = L10n.t("menu.view", language)
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: L10n.t("menu.view", language))
        let tabs: [(MainWindowController.Tab, String)] = [
            (.subscriptions, "1"),
            (.apps, "2"),
            (.rules, "3"),
            (.connections, "4"),
            (.settings, "5"),
        ]
        for (tab, key) in tabs {
            let item = viewMenu.addItem(
                withTitle: tab.title(language),
                action: #selector(selectTabFromMenu(_:)),
                keyEquivalent: key
            )
            item.representedObject = tab.rawValue
            item.target = self
        }
        viewMenuItem.submenu = viewMenu

        let windowMenuItem = NSMenuItem()
        windowMenuItem.title = L10n.t("menu.window", language)
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: L10n.t("menu.window", language))
        _ = windowMenu.addItem(
            withTitle: L10n.t("menu.close_window", language),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        _ = windowMenu.addItem(
            withTitle: L10n.t("menu.minimize", language),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        _ = windowMenu.addItem(
            withTitle: L10n.t("menu.zoom", language),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private var installedMenuLanguage: AppLanguage?

    private func reinstallMainMenuIfNeeded(language: AppLanguage) {
        guard installedMenuLanguage != language else { return }
        installMainMenu()
    }

    @objc
    private func openSettingsTab(_ sender: Any?) {
        windowController?.show(tab: .settings)
    }

    @objc
    private func toggleConnectionShortcut(_ sender: Any?) {
        guard let viewModel else { return }
        Task { @MainActor in
            await viewModel.toggleConnection()
        }
    }

    @objc
    private func selectTabFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let tab = MainWindowController.Tab(rawValue: raw) else {
            return
        }
        windowController?.show(tab: tab)
    }
}
