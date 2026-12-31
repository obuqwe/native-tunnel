import AppKit
import SwiftUI
import VPNCore

@MainActor
struct SettingsView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @State private var showingCompiledJSON = false
    @State private var showingUninstallDaemonConfirmation = false
    @State private var fakeIPBypassExpanded = false
    @State private var copiedHWIDRecently = false

    private static let labelWidth: CGFloat = 170
    private static let cloudflarePingTestURL = "https://cp.cloudflare.com/generate_204"
    private static let applePingTestURL = "https://captive.apple.com/hotspot-detect.html"

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("tab.settings", language))
                    .font(.title2.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, UISpacing.lg)
            .padding(.vertical, UISpacing.md)

            ViewStatusBanner()

            ScrollView {
                VStack(alignment: .leading, spacing: UISpacing.xl) {
                    languageSection
                    startupUpdatesSection
                    hwidSection
                    tunnelSection
                    AgentSettingsView()
                    dnsSection
                    pingTestSection
                    performanceSection
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, UISpacing.lg)
                .padding(.vertical, UISpacing.md)
                .frame(maxWidth: .infinity, alignment: .center)
            }

            Divider()
            SettingsFooter(
                version: UpdateChecker.currentAppVersion,
                repositoryURL: UpdateChecker.projectURL,
                linkLabel: L10n.t("settings.github.open", language)
            )
            .frame(maxWidth: 740)
            .padding(.horizontal, UISpacing.lg)
            .padding(.vertical, UISpacing.xs)
        }
        .task {
            viewModel.refreshUIMemory()
            await viewModel.checkDaemonAvailability()
        }
        .sheet(isPresented: $showingCompiledJSON) {
            CompiledConfigSheet(
                text: viewModel.compiledConfigPreview,
                warnings: viewModel.compileWarnings,
                language: language
            )
            .onDisappear {
                viewModel.compiledConfigPreview = ""
            }
        }
        .confirmationDialog(
            L10n.t("settings.tunnel.uninstall_confirm.title", language),
            isPresented: $showingUninstallDaemonConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                L10n.t("settings.tunnel.uninstall", language),
                role: .destructive
            ) {
                Task { await viewModel.uninstallDaemon() }
            }
            Button(L10n.t("common.cancel", language), role: .cancel) {}
        } message: {
            Text(L10n.t("settings.tunnel.uninstall_confirm.message", language))
        }
        .confirmationDialog(
            L10n.format(
                "settings.updates.confirm.title",
                language,
                viewModel.availableUpdate?.version ?? ""
            ),
            isPresented: $viewModel.showingUpdateInstallConfirmation,
            titleVisibility: .visible
        ) {
            Button(L10n.t("settings.updates.install_and_restart", language)) {
                viewModel.installAvailableUpdate()
            }
            Button(L10n.t("common.cancel", language), role: .cancel) {}
        } message: {
            Text(L10n.t("settings.updates.confirm.message", language))
        }
    }

    // MARK: - Language

    private var languageSection: some View {
        settingsSection(L10n.t("settings.language.section", language)) {
            HStack {
                Text(L10n.t("settings.language.label", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                Picker(
                    L10n.t("settings.language.label", language),
                    selection: languageBinding
                ) {
                    ForEach(AppLanguage.allCases, id: \.self) { item in
                        Text(
                            L10n.languageDisplayName(item, in: language)
                        )
                        .tag(item)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280)
            }

            HStack {
                Text(L10n.t("settings.appearance.label", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                Picker(
                    L10n.t("settings.appearance.label", language),
                    selection: appearanceBinding
                ) {
                    ForEach(AppAppearance.allCases, id: \.self) { item in
                        Text(L10n.appearanceDisplayName(item, language))
                            .tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)
            }
        }
    }

    // MARK: - Startup & Updates

    private var startupUpdatesSection: some View {
        settingsSection(L10n.t("settings.startup.section", language)) {
            Toggle(
                L10n.t("settings.startup.launch_at_login", language),
                isOn: launchAtLoginBinding
            )
            .toggleStyle(.checkbox)

            Toggle(
                L10n.t("settings.startup.auto_check_updates", language),
                isOn: autoCheckUpdatesBinding
            )
            .toggleStyle(.checkbox)

            HStack(spacing: UISpacing.sm) {
                Text(
                    L10n.format(
                        "settings.updates.current_version",
                        language,
                        "v\(UpdateChecker.currentAppVersion)"
                    )
                )
                .font(.callout.monospacedDigit())
                Spacer()
                if viewModel.isCheckingUpdates {
                    ProgressView()
                        .controlSize(.small)
                }
                Button(
                    L10n.t(
                        viewModel.isCheckingUpdates
                            ? "settings.updates.checking"
                            : "settings.updates.check_now",
                        language
                    )
                ) {
                    Task { await viewModel.checkForUpdates(manual: true) }
                }
                .disabled(
                    viewModel.isCheckingUpdates
                        || viewModel.updateInstallState.isInProgress
                )
            }
            .padding(.top, UISpacing.xs)

            if let update = viewModel.availableUpdate {
                availableUpdateCard(update)
            }

            if let message = viewModel.updateStatusMessage,
               !message.isEmpty,
               message != availableUpdateStatusText {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func availableUpdateCard(_ update: AppUpdateInfo) -> some View {
        VStack(alignment: .leading, spacing: UISpacing.sm) {
            HStack(alignment: .center, spacing: 10) {
                Text(
                    availableUpdateStatusText
                        ?? L10n.format(
                            "settings.updates.available_status",
                            language,
                            update.version
                        )
                )
                .font(.callout.weight(.medium))

                Spacer(minLength: 8)

                if !viewModel.updateInstallState.isInProgress {
                    Button(L10n.t("settings.updates.release_notes", language)) {
                        viewModel.openReleasePage()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if update.zipDownloadURL != nil {
                        Button(
                            L10n.format(
                                "settings.updates.update_to",
                                language,
                                update.version
                            )
                        ) {
                            viewModel.promptInstallUpdate()
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button(
                            L10n.format(
                                "settings.updates.download",
                                language,
                                update.version
                            )
                        ) {
                            viewModel.openAvailableUpdate()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            switch viewModel.updateInstallState {
            case .idle:
                EmptyView()

            case .downloading(let progress, let received, let total):
                VStack(alignment: .leading, spacing: UISpacing.xs) {
                    HStack(spacing: UISpacing.sm) {
                        if total > 0 {
                            ProgressView(value: progress, total: 1.0)
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                        Button(L10n.t("common.cancel", language)) {
                            viewModel.cancelAvailableUpdate()
                        }
                        .controlSize(.small)
                    }
                    HStack {
                        Text(L10n.t("settings.updates.state.downloading", language))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if total > 0 {
                            let percent = Int((progress * 100).rounded())
                            Text(
                                "\(UIFormat.megabytes(UInt64(max(received, 0)))) / \(UIFormat.megabytes(UInt64(total))) (\(percent)%)"
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }
                }

            case .verifying:
                HStack(spacing: UISpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("settings.updates.state.verifying", language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .installing:
                HStack(spacing: UISpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("settings.updates.state.installing", language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .relaunching:
                HStack(spacing: UISpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("settings.updates.state.relaunching", language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                .stroke(Color.accentColor.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - HWID

    private var hwidSection: some View {
        settingsSection(L10n.t("settings.hwid.section", language)) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("settings.hwid.current", language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(currentHWIDDescription)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(
                    L10n.t(
                        copiedHWIDRecently ? "common.copied" : "common.copy",
                        language
                    )
                ) {
                    copyCurrentHWID()
                }
                .disabled(copyableHWID == nil)
            }

            HStack {
                Text(L10n.t("settings.hwid.mode", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                Picker(
                    L10n.t("settings.hwid.picker", language),
                    selection: globalHWIDModeBinding
                ) {
                    ForEach(HWIDMode.allCases, id: \.rawValue) { mode in
                        Text(L10n.hwidModeName(mode, language)).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280)
            }

            if viewModel.config.settings.globalHWIDMode == .custom {
                TextField(
                    L10n.t("settings.hwid.custom_placeholder", language),
                    text: globalCustomHWIDBinding
                )
                .textFieldStyle(.roundedBorder)

                if !isCustomHWIDValid {
                    Label(
                        L10n.t("settings.hwid.custom_error", language),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.red)
                }
            }

            Text(L10n.t("settings.hwid.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 540, alignment: .leading)

            HStack {
                Text(L10n.t("settings.hwid.user_agent", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                Picker(
                    L10n.t("settings.hwid.user_agent", language),
                    selection: globalUserAgentPresetBinding
                ) {
                    ForEach(UserAgentPreset.allCases, id: \.rawValue) { preset in
                        Text(L10n.userAgentPresetName(preset, language))
                            .tag(preset.rawValue)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280)
            }
            .padding(.top, UISpacing.sm)

            if viewModel.config.settings.effectiveUserAgentPreset == .custom {
                TextField(
                    L10n.t("settings.hwid.custom_ua_placeholder", language),
                    text: globalCustomUserAgentBinding
                )
                .textFieldStyle(.roundedBorder)
            }

            Text(L10n.t("settings.hwid.ua_description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 540, alignment: .leading)
        }
    }

    // MARK: - Tunnel / Daemon

    private var tunnelSection: some View {
        settingsSection(L10n.t("settings.tunnel.section", language)) {
            HStack(alignment: .top) {
                Text(L10n.t("settings.tunnel.mode", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                Picker(
                    L10n.t("settings.tunnel.picker", language),
                    selection: tunnelModeBinding
                ) {
                    ForEach(TunnelMode.allCases, id: \.rawValue) { mode in
                        Text(L10n.tunnelModeName(mode, language))
                            .tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 360)
            }

            Text(L10n.t("settings.tunnel.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 540, alignment: .leading)

            if viewModel.config.settings.tunnelMode == .tun {
                VStack(alignment: .leading, spacing: UISpacing.xs) {
                    Toggle(
                        L10n.t("settings.tunnel.kill_switch", language),
                        isOn: killSwitchBinding
                    )
                    .toggleStyle(.checkbox)

                    Text(
                        L10n.t(
                            "settings.tunnel.kill_switch_description",
                            language
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 540, alignment: .leading)
                }

                if viewModel.daemonStatus?.killSwitchActive == true {
                    HStack(spacing: UISpacing.sm) {
                        Label(
                            L10n.t(
                                "settings.tunnel.kill_switch_active",
                                language
                            ),
                            systemImage: "exclamationmark.shield.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)

                        Spacer(minLength: 8)

                        Button(
                            L10n.t(
                                "settings.tunnel.kill_switch_reset",
                                language
                            )
                        ) {
                            Task { await viewModel.resetKillSwitch() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(UISpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(
                        RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                            .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                    )
                }
            }

            HStack {
                Label(
                    L10n.t("settings.tunnel.daemon", language),
                    systemImage: "gearshape.2"
                )
                Spacer()
                HStack(spacing: 6) {
                    if viewModel.daemonActionInProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(daemonStatusText)
                        .foregroundStyle(viewModel.daemonReachable ? Color.green : Color.secondary)
                }
            }
            .padding(.top, UISpacing.xs)

            if viewModel.daemonReachable,
               let status = viewModel.daemonStatus,
               status.daemonPID > 0 {
                Text(
                    L10n.format(
                        "settings.tunnel.daemon_pid",
                        language,
                        String(status.daemonPID)
                    )
                )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: UISpacing.sm) {
                Button(L10n.t("settings.tunnel.install", language)) {
                    Task { await viewModel.installDaemon() }
                }
                .disabled(viewModel.daemonActionInProgress)

                Spacer()

                Button(
                    L10n.t("settings.tunnel.uninstall", language),
                    role: .destructive
                ) {
                    showingUninstallDaemonConfirmation = true
                }
                .disabled(viewModel.daemonActionInProgress)
            }

            if let hint = viewModel.daemonInstallHint {
                HStack(alignment: .top, spacing: UISpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(hint)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(UISpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                        .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                )
            }

            if viewModel.config.settings.tunnelMode == .systemProxy {
                Divider()
                HStack {
                    Text(L10n.t("settings.tunnel.local_proxy", language))
                    Spacer()
                    Text("127.0.0.1:\(String(viewModel.config.settings.mixedProxyPort))")
                        .font(.callout.monospacedDigit())
                }
                if let binaryPath = viewModel.localCoreBinaryPath {
                    Text(
                        L10n.format(
                            "settings.tunnel.binary",
                            language,
                            binaryPath
                        )
                    )
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } else {
                    Label(
                        L10n.t("settings.tunnel.binary_missing", language),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                HStack(spacing: 8) {
                    Button(L10n.t("settings.tunnel.apply_proxy", language)) {
                        Task { await viewModel.enableLocalSystemProxy() }
                    }
                    .disabled(!viewModel.isConnected || viewModel.activeTunnelMode != .systemProxy)

                    Button(L10n.t("settings.tunnel.reset_proxy", language)) {
                        Task { await viewModel.disableLocalSystemProxy() }
                    }
                    .disabled(!viewModel.systemProxyConfigured)
                }
            }
        }
    }

    // MARK: - DNS

    private var dnsSection: some View {
        settingsSection("DNS") {
            Toggle(
                L10n.t("settings.dns.fakeip", language),
                isOn: dnsBinding(\.enableFakeIP)
            )
            .toggleStyle(.checkbox)

            Text(L10n.t("settings.dns.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)

            dnsTextField(
                L10n.t("settings.dns.direct", language),
                placeholder: L10n.t(
                    "settings.dns.direct_placeholder",
                    language
                ),
                binding: dnsBinding(\.directDNSServer)
            )
            dnsTextField(
                L10n.t("settings.dns.remote", language),
                placeholder: "https://1.1.1.1/dns-query",
                binding: dnsBinding(\.remoteDNSServer)
            )
            dnsTextField(
                L10n.t("settings.dns.bootstrap", language),
                placeholder: L10n.t(
                    "settings.dns.bootstrap_placeholder",
                    language
                ),
                binding: dnsBinding(\.bootstrapDNS)
            )

            let domains = viewModel.config.settings.dns.fakeIPBypassDomains
            DisclosureGroup(isExpanded: $fakeIPBypassExpanded) {
                VStack(alignment: .leading, spacing: UISpacing.sm) {
                    if domains.isEmpty {
                        Text(L10n.t("settings.dns.no_exclusions", language))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: UISpacing.xs) {
                            ForEach(Array(domains.enumerated()), id: \.offset) { index, _ in
                                HStack(spacing: UISpacing.sm) {
                                    TextField(
                                        "example.com",
                                        text: bypassDomainBinding(at: index)
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.small)

                                    Button(role: .destructive) {
                                        viewModel.removeFakeIPBypassDomain(at: index)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .frame(width: 24, height: 24)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(
                                        L10n.t(
                                            "settings.dns.delete_exclusion",
                                            language
                                        )
                                    )
                                    .help(
                                        L10n.t(
                                            "settings.dns.delete_exclusion",
                                            language
                                        )
                                    )
                                }
                            }
                        }
                    }

                    Button(L10n.t("common.add", language)) {
                        viewModel.addFakeIPBypassDomain()
                    }
                    .controlSize(.small)
                }
                .padding(.top, UISpacing.sm)
            } label: {
                HStack(spacing: UISpacing.sm) {
                    Text(L10n.t("settings.dns.bypass_title", language))
                        .font(.callout.weight(.medium))
                    Text("\(domains.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(Capsule())
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .padding(.top, UISpacing.xs)
        }
    }

    // MARK: - Ping / Latency Test

    private var pingTestSection: some View {
        settingsSection(L10n.t("settings.ping.section", language)) {
            HStack(spacing: UISpacing.sm) {
                Text(L10n.t("settings.ping.url", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                TextField(
                    AppSettings.defaultPingTestURL,
                    text: pingTestURLBinding
                )
                .textFieldStyle(.roundedBorder)

                Menu(L10n.t("settings.ping.presets", language)) {
                    Button(L10n.t("settings.ping.google", language)) {
                        viewModel.setPingTestURL(AppSettings.defaultPingTestURL)
                    }
                    Button(L10n.t("settings.ping.cloudflare", language)) {
                        viewModel.setPingTestURL(Self.cloudflarePingTestURL)
                    }
                    Button(L10n.t("settings.ping.apple", language)) {
                        viewModel.setPingTestURL(Self.applePingTestURL)
                    }
                }
                .fixedSize()
            }

            if hasInvalidPingTestURL {
                Label(
                    L10n.t("settings.ping.invalid_url", language),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.red)
            }

            Text(L10n.t("settings.ping.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 540, alignment: .leading)
        }
    }

    // MARK: - Performance / RAM / Config

    private var performanceSection: some View {
        settingsSection(L10n.t("settings.performance.section", language)) {
            HStack {
                Text(L10n.t("settings.performance.profile", language))
                    .frame(width: Self.labelWidth, alignment: .leading)
                Picker(
                    "GOMEMLIMIT",
                    selection: memoryLimitBinding
                ) {
                    ForEach(memoryLimitOptions, id: \.self) { value in
                        Text(
                            L10n.format(
                                "common.unit.mb",
                                language,
                                String(value)
                            )
                        )
                        .tag(value)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }

            Text(L10n.t("settings.performance.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 540, alignment: .leading)

            HStack {
                Text(L10n.t("settings.performance.ui", language))
                Spacer()
                Text(UIFormat.megabytes(viewModel.uiPhysFootprintBytes))
                    .font(.callout.monospacedDigit())
            }
            .padding(.top, UISpacing.xs)
            HStack {
                Text(L10n.t("settings.performance.core", language))
                Spacer()
                if let pid = viewModel.corePID {
                    Text(
                        L10n.format(
                            "settings.pid",
                            language,
                            String(pid)
                        )
                    )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.trailing, UISpacing.sm)
                }
                Text(UIFormat.megabytes(viewModel.corePhysFootprintBytes))
                    .font(.callout.monospacedDigit())
            }

            HStack(spacing: UISpacing.sm) {
                Button(L10n.t("settings.performance.refresh", language)) {
                    Task { await viewModel.refreshRuntimeStatusNow() }
                }

                Button(L10n.t("settings.performance.show_json", language)) {
                    viewModel.loadCompiledConfigPreview()
                    showingCompiledJSON = true
                }

                Spacer()

                Button(L10n.t("settings.performance.export", language)) {
                    viewModel.exportConfigInteractively()
                }

                Button(L10n.t("settings.performance.import", language)) {
                    Task { await viewModel.importConfigInteractively() }
                }
            }
            .padding(.top, UISpacing.xs)
        }
    }

    // MARK: - Reusable UI

    private func settingsSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: UISpacing.sm) {
            Text(title)
                .font(.headline)
            VStack(alignment: .leading, spacing: UISpacing.md) {
                content()
            }
            .padding(UISpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
        }
    }

    private func dnsTextField(
        _ label: String,
        placeholder: String,
        binding: Binding<String>
    ) -> some View {
        HStack {
            Text(label)
                .frame(width: Self.labelWidth, alignment: .leading)
            TextField(placeholder, text: binding)
                .textFieldStyle(.roundedBorder)
        }
    }

    // MARK: - Bindings & Helpers

    private var memoryLimitOptions: [Int] {
        var options = [64, 96, 128]
        let current = viewModel.config.settings.memoryLimitMB
        if !options.contains(current) {
            options.append(current)
            options.sort()
        }
        return options
    }

    private var memoryLimitBinding: Binding<Int> {
        Binding(
            get: { viewModel.config.settings.memoryLimitMB },
            set: { viewModel.setMemoryLimitMB($0) }
        )
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { viewModel.config.settings.effectiveLanguage },
            set: { viewModel.setLanguage($0) }
        )
    }

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { viewModel.config.settings.effectiveAppearance },
            set: { viewModel.setAppearance($0) }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { viewModel.config.settings.launchAtLogin },
            set: { viewModel.setLaunchAtLogin($0) }
        )
    }

    private var autoCheckUpdatesBinding: Binding<Bool> {
        Binding(
            get: { viewModel.config.settings.effectiveAutoCheckUpdates },
            set: { viewModel.setAutoCheckUpdates($0) }
        )
    }

    private var globalHWIDModeBinding: Binding<String> {
        Binding(
            get: { viewModel.config.settings.globalHWIDMode.rawValue },
            set: { rawValue in
                if let mode = HWIDMode(rawValue: rawValue) {
                    viewModel.setGlobalHWIDMode(mode)
                }
            }
        )
    }

    private var globalCustomHWIDBinding: Binding<String> {
        Binding(
            get: { viewModel.config.settings.globalCustomHWID },
            set: { viewModel.setGlobalCustomHWID($0) }
        )
    }

    private var globalUserAgentPresetBinding: Binding<String> {
        Binding(
            get: { viewModel.config.settings.effectiveUserAgentPreset.rawValue },
            set: { rawValue in
                guard let preset = UserAgentPreset(rawValue: rawValue) else { return }
                viewModel.setGlobalUserAgentPreset(preset)
            }
        )
    }

    private var globalCustomUserAgentBinding: Binding<String> {
        Binding(
            get: { viewModel.config.settings.effectiveCustomUserAgent },
            set: { viewModel.setGlobalCustomUserAgent($0) }
        )
    }

    private var pingTestURLBinding: Binding<String> {
        Binding(
            get: { viewModel.config.settings.pingTestURL ?? "" },
            set: { viewModel.setPingTestURL($0) }
        )
    }

    private var tunnelModeBinding: Binding<String> {
        Binding(
            get: { viewModel.config.settings.tunnelMode.rawValue },
            set: { rawValue in
                guard let mode = TunnelMode(rawValue: rawValue),
                      mode != viewModel.config.settings.tunnelMode else {
                    return
                }
                Task { await viewModel.changeTunnelMode(to: mode) }
            }
        )
    }

    private var killSwitchBinding: Binding<Bool> {
        Binding(
            get: { viewModel.config.settings.effectiveKillSwitchEnabled },
            set: { viewModel.setKillSwitchEnabled($0) }
        )
    }

    private func dnsBinding<Value>(
        _ keyPath: WritableKeyPath<DNSConfig, Value>
    ) -> Binding<Value> {
        Binding(
            get: { viewModel.config.settings.dns[keyPath: keyPath] },
            set: { newValue in
                viewModel.updateDNS { dns in
                    dns[keyPath: keyPath] = newValue
                }
            }
        )
    }

    private func bypassDomainBinding(at index: Int) -> Binding<String> {
        Binding(
            get: {
                let domains = viewModel.config.settings.dns.fakeIPBypassDomains
                return domains.indices.contains(index) ? domains[index] : ""
            },
            set: { newValue in
                viewModel.updateDNS { dns in
                    guard dns.fakeIPBypassDomains.indices.contains(index) else { return }
                    dns.fakeIPBypassDomains[index] = newValue
                }
            }
        )
    }

    private var copyableHWID: String? {
        let settings = viewModel.config.settings
        switch settings.globalHWIDMode {
        case .perDomainHMAC, .disabled:
            return nil
        default:
            return HWIDProvider.shared.generateHWID(
                mode: settings.globalHWIDMode,
                customHWID: settings.globalCustomHWID
            )
        }
    }

    private var currentHWIDDescription: String {
        let settings = viewModel.config.settings
        switch settings.globalHWIDMode {
        case .perDomainHMAC:
            return L10n.t("settings.hwid.current_per_domain", language)
        case .disabled:
            return L10n.t("settings.hwid.current_disabled", language)
        default:
            return copyableHWID
                ?? L10n.t("settings.hwid.current_unavailable", language)
        }
    }

    private var isCustomHWIDValid: Bool {
        HWIDProvider.isValidHWID(
            viewModel.config.settings.globalCustomHWID
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private var hasInvalidPingTestURL: Bool {
        let value = viewModel.config.settings.pingTestURL?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty else { return false }
        let lowercased = value.lowercased()
        return !lowercased.hasPrefix("http://")
            && !lowercased.hasPrefix("https://")
    }

    private var availableUpdateStatusText: String? {
        guard let update = viewModel.availableUpdate else { return nil }
        return L10n.format(
            "settings.updates.available_status",
            language,
            update.version
        )
    }

    private var daemonStatusText: String {
        if viewModel.daemonActionInProgress {
            return L10n.t("settings.tunnel.daemon_working", language)
        }
        return viewModel.daemonReachable
            ? L10n.t("settings.tunnel.daemon_available", language)
            : L10n.t("settings.tunnel.daemon_unavailable", language)
    }

    private func copyCurrentHWID() {
        guard let value = copyableHWID else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        copiedHWIDRecently = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copiedHWIDRecently = false
        }
    }
}

@MainActor
private struct CompiledConfigSheet: View {
    let text: String
    let warnings: [String]
    let language: AppLanguage
    @Environment(\.dismiss) private var dismiss
    @State private var copiedRecently = false

    var body: some View {
        VStack(alignment: .leading, spacing: UISpacing.md) {
            HStack {
                Text(L10n.t("settings.compiled.title", language))
                    .font(.headline)
                Spacer()
                Button(
                    L10n.t(copiedRecently ? "common.copied" : "common.copy", language)
                ) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    copiedRecently = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.6))
                        copiedRecently = false
                    }
                }
                Button(L10n.t("common.close", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: UISpacing.xs) {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(UISpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            CompiledJSONTextView(text: text)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            )
        }
        .padding(14)
        .frame(width: 800, height: 640)
    }
}

@MainActor
private struct CompiledJSONTextView: NSViewRepresentable {
    let text: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.font = NSFont.monospacedSystemFont(
            ofSize: 11,
            weight: .regular
        )
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.update(text: text)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.update(text: text)
    }

    @MainActor
    final class Coordinator {
        weak var textView: NSTextView?
        private var lastText: String?

        func update(text: String) {
            guard let textView, text != lastText else { return }
            lastText = text
            textView.string = text
        }
    }
}
