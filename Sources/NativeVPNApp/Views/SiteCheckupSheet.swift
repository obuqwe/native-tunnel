import CFNetwork
import Darwin
import Foundation
import SwiftUI
import VPNCore

@MainActor
struct SiteCheckupSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    private enum CheckupTab: String, CaseIterable, Identifiable {
        case servicesAndDNS
        case siteDiagnostic

        var id: String { rawValue }
    }

    private enum ServiceKind: String, CaseIterable, Identifiable, Sendable {
        case claude
        case chatgpt
        case gemini
        case spotify
        case youtube
        case netflix
        case discord
        case github

        var id: String { rawValue }

        var title: String {
            switch self {
            case .claude: return "Claude"
            case .chatgpt: return "ChatGPT"
            case .gemini: return "Gemini"
            case .spotify: return "Spotify"
            case .youtube: return "YouTube"
            case .netflix: return "Netflix"
            case .discord: return "Discord"
            case .github: return "GitHub"
            }
        }

        var host: String {
            switch self {
            case .claude: return "claude.ai"
            case .chatgpt: return "chatgpt.com"
            case .gemini: return "gemini.google.com"
            case .spotify: return "open.spotify.com"
            case .youtube: return "youtube.com"
            case .netflix: return "netflix.com"
            case .discord: return "discord.com"
            case .github: return "github.com"
            }
        }

        var symbolName: String {
            switch self {
            case .claude: return "sparkles"
            case .chatgpt: return "bubble.left.and.bubble.right"
            case .gemini: return "wand.and.stars"
            case .spotify: return "music.note"
            case .youtube: return "play.rectangle.fill"
            case .netflix: return "film"
            case .discord: return "headphones"
            case .github: return "chevron.left.forwardslash.chevron.right"
            }
        }
    }

    private enum ServiceStatus: Equatable, Sendable {
        case idle
        case checking
        case available(region: String?, latencyMs: Int)
        case originalsOnly(region: String?, latencyMs: Int)
        case restricted(region: String?, latencyMs: Int)
        case blocked(code: Int?, latencyMs: Int)
        case timeout
        case failed(String)
    }

    private struct DNSLeakReport: Equatable, Sendable {
        let exitIP: String?
        let exitCountry: String?
        let exitOrg: String?
        let resolvers: [DNSResolverInfo]
        let systemDNS: [String]
        let verdict: DNSVerdict
        let errorMessage: String?
    }

    private struct DNSResolverInfo: Equatable, Hashable, Sendable {
        let ip: String
        let country: String
        let org: String
    }

    private enum DNSVerdict: Equatable, Sendable {
        case safe
        case warning
        case leak
        case unknown
    }

    private struct BashWSRecord: Decodable {
        let ip: String?
        let country: String?
        let country_name: String?
        let asn: String?
        let org: String?
        let type: String?
    }

    @State private var activeTab: CheckupTab = .servicesAndDNS
    @State private var didAutoStartServicesCheck = false

    // Services & DNS state
    @State private var isCheckingOverview = false
    @State private var isCheckingDNSLeak = false
    @State private var dnsLeakReport: DNSLeakReport?
    @State private var serviceStatuses: [ServiceKind: ServiceStatus] = Dictionary(
        uniqueKeysWithValues: ServiceKind.allCases.map { ($0, .idle) }
    )
    @State private var overviewTask: Task<Void, Never>?

    // Site diagnostic state
    @State private var inputText: String = ""
    @State private var activeHost: String?
    @State private var inputError: String?
    @State private var isRunning = false
    @State private var isActionInProgress = false
    @State private var actionFeedback: String?

    @State private var dnsState: CheckState = .idle
    @State private var browserState: CheckState = .idle
    @State private var proxyState: CheckState = .idle
    @State private var checkTask: Task<Void, Never>?

    private let suggestions = [
        "claude.ai",
        "chatgpt.com",
        "open.spotify.com",
        "mail.google.com",
        "youtube.com",
        "ya.ru",
    ]

    private enum CheckState: Equatable {
        case idle
        case running
        case success(String)
        case warning(String)
        case failure(String)

        var isOK: Bool {
            if case .success = self { return true }
            return false
        }

        var isFailure: Bool {
            if case .failure = self { return true }
            return false
        }

        var isDone: Bool {
            switch self {
            case .success, .warning, .failure:
                return true
            case .idle, .running:
                return false
            }
        }
    }

    private enum Diagnosis {
        case reachable
        case tunConflict
        case proxyFailed
    }

    private var currentDiagnosis: Diagnosis? {
        guard !isRunning, browserState.isDone, proxyState.isDone else {
            return nil
        }
        if browserState.isOK && proxyState.isOK {
            return .reachable
        }
        if proxyState.isOK && browserState.isFailure {
            return .tunConflict
        }
        if proxyState.isFailure {
            return .proxyFailed
        }
        return nil
    }

    var body: some View {
        let language = viewModel.language
        VStack(alignment: .leading, spacing: UISpacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("checkup.title", language))
                        .font(.headline)
                    Text(L10n.t("checkup.subtitle", language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.t("common.close", language))
                .help(L10n.t("common.close", language))
            }

            Picker("", selection: $activeTab) {
                Text(L10n.t("checkup.tab.services_dns", language))
                    .tag(CheckupTab.servicesAndDNS)
                Text(L10n.t("checkup.tab.site", language))
                    .tag(CheckupTab.siteDiagnostic)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch activeTab {
                case .servicesAndDNS:
                    servicesAndDNSTab(language: language)
                case .siteDiagnostic:
                    siteDiagnosticTab(language: language)
                }
            }

            Spacer(minLength: 0)

            HStack {
                if activeTab == .servicesAndDNS {
                    Button {
                        startOverviewCheck()
                    } label: {
                        HStack(spacing: 6) {
                            if isCheckingOverview {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(
                                L10n.t(
                                    dnsLeakReport == nil
                                        ? "checkup.run_all"
                                        : "checkup.recheck",
                                    language
                                )
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isCheckingOverview)
                }
                Spacer()
                Button(L10n.t("common.close", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(UISpacing.lg)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 490)
        .onAppear {
            if !didAutoStartServicesCheck {
                didAutoStartServicesCheck = true
                startOverviewCheck()
            }
        }
        .onDisappear {
            overviewTask?.cancel()
            overviewTask = nil
            checkTask?.cancel()
            checkTask = nil
        }
    }

    // MARK: - Tab 1: Services & DNS Leak Check

    private func servicesAndDNSTab(language: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: UISpacing.md) {
            dnsLeakSection(language: language)
            servicesGridSection(language: language)
        }
    }

    private func dnsLeakSection(language: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L10n.t("checkup.dns_section", language))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isCheckingDNSLeak {
                    ProgressView()
                        .controlSize(.small)
                } else if let report = dnsLeakReport {
                    dnsVerdictBadge(report.verdict, language: language)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                if let report = dnsLeakReport {
                    dnsInfoRow(
                        label: L10n.t("checkup.dns.exit_ip", language),
                        value: formatExitIP(report)
                    )
                    dnsInfoRow(
                        label: L10n.t("checkup.dns.resolvers", language),
                        value: formatResolvers(report, language: language),
                        isWarning: report.verdict == .leak || report.verdict == .warning
                    )
                    dnsInfoRow(
                        label: L10n.t("checkup.dns.system_macos", language),
                        value: formatSystemDNS(report.systemDNS)
                    )
                } else if isCheckingDNSLeak {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(L10n.t("checkup.running", language))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else {
                    Text("—")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
        }
    }

    @ViewBuilder
    private func dnsVerdictBadge(_ verdict: DNSVerdict, language: AppLanguage) -> some View {
        switch verdict {
        case .safe:
            Label(
                L10n.t("checkup.dns.status_safe", language),
                systemImage: "checkmark.shield.fill"
            )
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.green.opacity(0.12))
            .clipShape(Capsule())
        case .warning:
            Label(
                L10n.t("checkup.dns.status_warn", language),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())
        case .leak:
            Label(
                L10n.t("checkup.dns.status_leak", language),
                systemImage: "exclamationmark.octagon.fill"
            )
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.red)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.red.opacity(0.14))
            .clipShape(Capsule())
        case .unknown:
            EmptyView()
        }
    }

    private func dnsInfoRow(
        label: String,
        value: String,
        isWarning: Bool = false
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .leading)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(isWarning ? .orange : .primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func servicesGridSection(language: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.t("checkup.services_section", language))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(L10n.t("checkup.services_hint", language))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                ],
                spacing: 8
            ) {
                ForEach(ServiceKind.allCases) { service in
                    serviceCard(
                        service: service,
                        status: serviceStatuses[service] ?? .idle,
                        language: language
                    )
                }
            }
        }
    }

    private func serviceCard(
        service: ServiceKind,
        status: ServiceStatus,
        language: AppLanguage
    ) -> some View {
        Button {
            activeTab = .siteDiagnostic
            inputText = service.host
            startCheck()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: service.symbolName)
                    .font(.callout)
                    .foregroundStyle(serviceAccentColor(status))
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(service.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(serviceStatusLabel(status, language: language))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(serviceStatusColor(status))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                serviceTrailingIndicator(status)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                    .stroke(Color.secondary.opacity(0.12), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
        }
        .buttonStyle(.plain)
        .help(L10n.t("checkup.services_hint", language))
    }

    @ViewBuilder
    private func serviceTrailingIndicator(_ status: ServiceStatus) -> some View {
        switch status {
        case .idle:
            Image(systemName: "circle")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .checking:
            ProgressView()
                .controlSize(.mini)
        case .available(_, let ms):
            Text("\(ms) ms")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        case .originalsOnly(_, let ms), .restricted(_, let ms), .blocked(_, let ms):
            Text("\(ms) ms")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        case .timeout, .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func serviceAccentColor(_ status: ServiceStatus) -> Color {
        switch status {
        case .available: return .green
        case .originalsOnly, .restricted: return .orange
        case .blocked, .timeout, .failed: return .red
        case .idle, .checking: return .secondary
        }
    }

    private func serviceStatusColor(_ status: ServiceStatus) -> Color {
        switch status {
        case .available: return .green
        case .originalsOnly, .restricted: return .orange
        case .blocked, .timeout, .failed: return .red
        case .idle, .checking: return .secondary
        }
    }

    private func serviceStatusLabel(_ status: ServiceStatus, language: AppLanguage) -> String {
        switch status {
        case .idle:
            return "—"
        case .checking:
            return L10n.t("checkup.running", language)
        case .available(let region, _):
            if let region, !region.isEmpty {
                return "\(L10n.t("checkup.service.ok", language)) · \(region)"
            }
            return L10n.t("checkup.service.ok", language)
        case .originalsOnly(let region, _):
            if let region, !region.isEmpty {
                return "\(L10n.t("checkup.service.originals", language)) · \(region)"
            }
            return L10n.t("checkup.service.originals", language)
        case .restricted(let region, _):
            if let region, !region.isEmpty {
                return "\(L10n.t("checkup.service.restricted", language)) (\(region))"
            }
            return L10n.t("checkup.service.restricted", language)
        case .blocked(let code, _):
            if let code {
                return "\(L10n.t("checkup.service.blocked", language)) (\(code))"
            }
            return L10n.t("checkup.service.blocked", language)
        case .timeout:
            return L10n.t("checkup.service.timeout", language)
        case .failed:
            return L10n.t("checkup.service.failed", language)
        }
    }

    private func formatExitIP(_ report: DNSLeakReport) -> String {
        guard let ip = report.exitIP, !ip.isEmpty else {
            return "—"
        }
        var parts = [ip]
        if let country = report.exitCountry, !country.isEmpty {
            parts.append(country)
        }
        if let org = report.exitOrg, !org.isEmpty {
            parts.append(org)
        }
        return parts.joined(separator: " · ")
    }

    private func formatResolvers(_ report: DNSLeakReport, language: AppLanguage) -> String {
        if !report.resolvers.isEmpty {
            return report.resolvers.map { resolver in
                var parts: [String] = []
                if !resolver.org.isEmpty {
                    parts.append(resolver.org)
                }
                if !resolver.country.isEmpty {
                    parts.append("(\(resolver.country))")
                }
                parts.append(resolver.ip)
                return parts.joined(separator: " ")
            }.joined(separator: "; ")
        }
        if let error = report.errorMessage, !error.isEmpty {
            return error
        }
        return L10n.t("checkup.dns.unavailable", language)
    }

    private func formatSystemDNS(_ servers: [String]) -> String {
        guard !servers.isEmpty else { return "—" }
        let fakeIP = viewModel.config.settings.dns.enableFakeIP
        return servers.map { ip in
            if ip == "172.19.0.2" {
                return fakeIP ? "\(ip) (TUN FakeIP)" : "\(ip) (TUN)"
            }
            return ip
        }.joined(separator: ", ")
    }

    // MARK: - Tab 2: Site Diagnostic

    private func siteDiagnosticTab(language: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: UISpacing.md) {
            HStack(spacing: UISpacing.sm) {
                TextField(
                    L10n.t("checkup.placeholder", language),
                    text: $inputText
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    startCheck()
                }

                Button {
                    startCheck()
                } label: {
                    if isRunning {
                        ProgressView()
                            .controlSize(.small)
                            .frame(minWidth: 56)
                    } else {
                        Text(L10n.t("checkup.check_button", language))
                            .frame(minWidth: 56)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRunning)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(suggestions, id: \.self) { host in
                        Button(host) {
                            inputText = host
                            startCheck()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isRunning)
                    }
                }
            }

            if let inputError {
                Text(inputError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            VStack(spacing: UISpacing.sm) {
                checkRow(
                    title: L10n.t("checkup.step.dns", language),
                    state: dnsState,
                    language: language
                )
                checkRow(
                    title: L10n.t("checkup.step.browser", language),
                    state: browserState,
                    language: language
                )
                checkRow(
                    title: L10n.format(
                        "checkup.step.proxy",
                        language,
                        String(viewModel.config.settings.mixedProxyPort)
                    ),
                    state: proxyState,
                    language: language
                )
            }

            if let diagnosis = currentDiagnosis, let host = activeHost {
                diagnosisCard(diagnosis, host: host, language: language)
            }

            if let actionFeedback {
                HStack(spacing: 6) {
                    if isActionInProgress {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(actionFeedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func checkRow(
        title: String,
        state: CheckState,
        language: AppLanguage
    ) -> some View {
        HStack(alignment: .top, spacing: UISpacing.sm) {
            stateIcon(for: state)
                .frame(width: 18, height: 18)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(stateDetail(for: state, language: language))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(stateDetailColor(for: state))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, UISpacing.md)
        .padding(.vertical, UISpacing.sm)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
    }

    @ViewBuilder
    private func stateIcon(for state: CheckState) -> some View {
        switch state {
        case .idle:
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
        case .running:
            ProgressView()
                .controlSize(.small)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .failure:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    private func stateDetail(for state: CheckState, language: AppLanguage) -> String {
        switch state {
        case .idle:
            return "—"
        case .running:
            return L10n.t("checkup.running", language)
        case .success(let text), .warning(let text), .failure(let text):
            return text
        }
    }

    private func stateDetailColor(for state: CheckState) -> Color {
        switch state {
        case .idle, .running:
            return .secondary
        case .success:
            return .secondary
        case .warning:
            return .orange
        case .failure:
            return .red
        }
    }

    private func diagnosisCard(
        _ diagnosis: Diagnosis,
        host: String,
        language: AppLanguage
    ) -> some View {
        let tint: Color
        let icon: String
        let message: String
        switch diagnosis {
        case .reachable:
            tint = .green
            icon = "checkmark.shield.fill"
            message = L10n.t("checkup.diag.ok", language)
        case .tunConflict:
            tint = .orange
            icon = "exclamationmark.triangle.fill"
            message = L10n.t("checkup.diag.tun_conflict", language)
        case .proxyFailed:
            tint = .red
            icon = "exclamationmark.octagon.fill"
            message = L10n.t("checkup.diag.proxy_failed", language)
        }

        return VStack(alignment: .leading, spacing: UISpacing.sm) {
            HStack(alignment: .top, spacing: UISpacing.sm) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch diagnosis {
            case .reachable:
                EmptyView()
            case .tunConflict:
                HStack(spacing: UISpacing.sm) {
                    Button(L10n.t("checkup.action.add_vpn", language)) {
                        _ = viewModel.addQuickHostRule(host, target: .globalProxy)
                        actionFeedback = L10n.format("checkup.action.done_added_vpn", language, host)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(isActionInProgress)

                    Button(L10n.t("checkup.action.reconnect", language)) {
                        runAction(feedback: L10n.t("checkup.action.reconnecting", language)) {
                            await viewModel.disconnect()
                            await viewModel.connect()
                        }
                    }
                    .controlSize(.small)
                    .disabled(isActionInProgress)
                }
            case .proxyFailed:
                HStack(spacing: UISpacing.sm) {
                    Button(L10n.t("checkup.action.switch_server", language)) {
                        runAction(feedback: L10n.format("checkup.action.switching", language, host)) {
                            await viewModel.switchToFastestAvailableServer(probeURL: "https://\(host)")
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(isActionInProgress || !viewModel.isConnected)

                    Button(L10n.t("checkup.action.add_direct", language)) {
                        _ = viewModel.addQuickHostRule(host, target: .direct)
                        actionFeedback = L10n.format("checkup.action.done_added_direct", language, host)
                    }
                    .controlSize(.small)
                    .disabled(isActionInProgress)
                }
            }
        }
        .padding(UISpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.11))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
    }

    private func runAction(feedback: String, _ work: @escaping () async -> Void) {
        isActionInProgress = true
        actionFeedback = feedback
        Task {
            await work()
            isActionInProgress = false
            actionFeedback = viewModel.statusMessage ?? viewModel.errorMessage
        }
    }

    // MARK: - Overview Checks (DNS Leak + Services)

    private func startOverviewCheck() {
        overviewTask?.cancel()
        isCheckingOverview = true
        isCheckingDNSLeak = true
        for service in ServiceKind.allCases {
            serviceStatuses[service] = .checking
        }

        let isTunMode = viewModel.config.settings.tunnelMode == .tun
        let fakeIPEnabled = viewModel.config.settings.dns.enableFakeIP
        let isConnected = viewModel.isConnected

        overviewTask = Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let report = await Self.runDNSLeakCheck(
                        isConnected: isConnected,
                        isTunMode: isTunMode,
                        fakeIPEnabled: fakeIPEnabled
                    )
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        dnsLeakReport = report
                        isCheckingDNSLeak = false
                    }
                }

                for service in ServiceKind.allCases {
                    group.addTask {
                        let result = await Self.probeService(service)
                        await MainActor.run {
                            guard !Task.isCancelled else { return }
                            serviceStatuses[service] = result
                        }
                    }
                }
            }

            if !Task.isCancelled {
                isCheckingOverview = false
            }
        }
    }

    nonisolated private static func runDNSLeakCheck(
        isConnected: Bool,
        isTunMode: Bool,
        fakeIPEnabled: Bool
    ) async -> DNSLeakReport {
        async let systemDNSTask = readMacOSSystemDNS()

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 6.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let testID = Int.random(in: 1_000_000...9_999_999)
        // Fire 3 unique subdomain probes concurrently to register active DNS resolver(s)
        await withTaskGroup(of: Void.self) { group in
            for idx in 1...3 {
                group.addTask {
                    guard let url = URL(string: "https://\(idx).\(testID).bash.ws") else { return }
                    var req = URLRequest(url: url, timeoutInterval: 2.0)
                    req.httpMethod = "HEAD"
                    _ = try? await session.data(for: req)
                }
            }
        }

        var exitIP: String?
        var exitCountry: String?
        var exitOrg: String?
        var resolvers: [DNSResolverInfo] = []
        var errorMessage: String?

        if let url = URL(string: "https://bash.ws/dnsleak/test/\(testID)?json") {
            var req = URLRequest(url: url, timeoutInterval: 5.0)
            req.httpMethod = "GET"
            do {
                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode == 200,
                   let records = try? JSONDecoder().decode([BashWSRecord].self, from: data) {
                    var seenKeys = Set<String>()
                    for rec in records {
                        let type = (rec.type ?? "").lowercased()
                        let ip = (rec.ip ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let country = (rec.country ?? "").uppercased()
                        let org = (rec.org ?? rec.asn ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if type == "ip", !ip.isEmpty {
                            exitIP = ip
                            exitCountry = country.isEmpty ? nil : country
                            exitOrg = org.isEmpty ? nil : org
                        } else if type == "dns", !ip.isEmpty {
                            let dedupeKey = "\(country)|\(org.lowercased())"
                            if seenKeys.insert(dedupeKey).inserted {
                                resolvers.append(
                                    DNSResolverInfo(ip: ip, country: country, org: org)
                                )
                            }
                        }
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }

        // Fallback to Cloudflare trace if bash.ws did not return exit IP
        if exitIP == nil, let trace = await fetchCloudflareTrace(urlString: "https://1.1.1.1/cdn-cgi/trace") {
            exitIP = trace.ip
            exitCountry = trace.loc
        }

        let systemDNS = await systemDNSTask
        let verdict = evaluateDNSVerdict(
            isConnected: isConnected,
            isTunMode: isTunMode,
            fakeIPEnabled: fakeIPEnabled,
            exitCountry: exitCountry,
            resolvers: resolvers,
            systemDNS: systemDNS
        )

        return DNSLeakReport(
            exitIP: exitIP,
            exitCountry: exitCountry,
            exitOrg: exitOrg,
            resolvers: resolvers,
            systemDNS: systemDNS,
            verdict: verdict,
            errorMessage: errorMessage
        )
    }

    nonisolated private static func evaluateDNSVerdict(
        isConnected: Bool,
        isTunMode: Bool,
        fakeIPEnabled: Bool,
        exitCountry: String?,
        resolvers: [DNSResolverInfo],
        systemDNS: [String]
    ) -> DNSVerdict {
        if isConnected && isTunMode && fakeIPEnabled && !systemDNS.isEmpty
            && !systemDNS.contains("172.19.0.2") {
            return .leak
        }
        guard !resolvers.isEmpty else {
            return .unknown
        }
        let exitCC = exitCountry?.uppercased() ?? ""
        let trustedKeywords = [
            "cloudflare", "google", "quad9", "adguard", "mullvad",
            "nextdns", "controld", "opendns", "cisco", "akamai",
            "woodynet", "pch", "dns.sb", "digitalocean", "hetzner",
        ]
        let censoredHomeCountries: Set<String> = ["RU", "BY", "CN", "IR"]

        var hasMismatch = false
        for resolver in resolvers {
            let cc = resolver.country.uppercased()
            let lowerOrg = resolver.org.lowercased()
            let isTrustedResolver = trustedKeywords.contains { lowerOrg.contains($0) }
            if !exitCC.isEmpty && !censoredHomeCountries.contains(exitCC)
                && censoredHomeCountries.contains(cc) {
                return .leak
            }
            if !exitCC.isEmpty && !cc.isEmpty && cc != exitCC && !isTrustedResolver {
                hasMismatch = true
            }
        }
        return hasMismatch ? .warning : .safe
    }

    nonisolated private static func readMacOSSystemDNS() async -> [String] {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
            process.arguments = ["--dns"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard let output = String(data: data, encoding: .utf8) else { return [] }
                var inResolver1 = false
                var servers: [String] = []
                for rawLine in output.split(whereSeparator: \.isNewline) {
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    if line.hasPrefix("resolver #1") {
                        inResolver1 = true
                        continue
                    }
                    if inResolver1 && line.hasPrefix("resolver #") {
                        break
                    }
                    if inResolver1 && line.hasPrefix("nameserver["),
                       let colon = line.firstIndex(of: ":") {
                        let ip = line[line.index(after: colon)...]
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !ip.isEmpty && !servers.contains(ip) {
                            servers.append(ip)
                        }
                    }
                }
                return servers
            } catch {
                return []
            }
        }.value
    }

    private struct CloudflareTrace: Sendable {
        let ip: String?
        let loc: String?
        let latencyMs: Int
    }

    nonisolated private static func fetchCloudflareTrace(urlString: String) async -> CloudflareTrace? {
        guard let url = URL(string: urlString) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 4.5
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: 4.5)
        request.httpMethod = "GET"
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (data, response) = try await session.data(for: request)
            let latencyMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8) else {
                return nil
            }
            var ip: String?
            var loc: String?
            for line in text.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("ip=") {
                    ip = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if line.hasPrefix("loc=") {
                    loc = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                }
            }
            return CloudflareTrace(ip: ip, loc: loc, latencyMs: latencyMs)
        } catch {
            return nil
        }
    }

    nonisolated private static func probeService(_ service: ServiceKind) async -> ServiceStatus {
        let restrictedAI: Set<String> = ["RU", "BY", "CN", "HK", "MO", "IR", "KP", "SY", "CU"]

        switch service {
        case .claude:
            if let trace = await fetchCloudflareTrace(urlString: "https://claude.ai/cdn-cgi/trace") {
                if let loc = trace.loc, restrictedAI.contains(loc) {
                    return .restricted(region: loc, latencyMs: trace.latencyMs)
                }
                return .available(region: trace.loc, latencyMs: trace.latencyMs)
            }
            return await simpleServiceProbe("https://claude.ai", method: "HEAD")

        case .chatgpt:
            if let trace = await fetchCloudflareTrace(urlString: "https://chatgpt.com/cdn-cgi/trace") {
                if let loc = trace.loc, restrictedAI.contains(loc) {
                    return .restricted(region: loc, latencyMs: trace.latencyMs)
                }
                return .available(region: trace.loc, latencyMs: trace.latencyMs)
            }
            return await simpleServiceProbe("https://chatgpt.com", method: "HEAD")

        case .youtube:
            return await probeYouTube()

        case .netflix:
            return await probeNetflix()

        case .gemini:
            return await simpleServiceProbe(
                "https://gemini.google.com",
                method: "GET",
                restrictedURLSubstrings: ["unsupported", "unavailable"]
            )

        case .spotify:
            return await simpleServiceProbe(
                "https://open.spotify.com",
                method: "HEAD",
                restrictedURLSubstrings: ["unavailable", "not-available"]
            )

        case .discord:
            return await simpleServiceProbe("https://discord.com/api/v10/gateway", method: "GET")

        case .github:
            return await simpleServiceProbe("https://github.com", method: "HEAD")
        }
    }

    nonisolated private static func probeYouTube() async -> ServiceStatus {
        guard let url = URL(string: "https://www.youtube.com/premium") else {
            return .failed("Invalid URL")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 5.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: 4.5)
        request.httpMethod = "GET"
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (data, response) = try await session.data(for: request)
            let latencyMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            guard let http = response as? HTTPURLResponse else {
                return .available(region: nil, latencyMs: latencyMs)
            }
            if http.statusCode == 403 || http.statusCode == 451 {
                return .blocked(code: http.statusCode, latencyMs: latencyMs)
            }
            var region: String?
            if let html = String(data: data.prefix(262_144), encoding: .utf8),
               let range = html.range(of: "\"INNERTUBE_CONTEXT_GL\":\"") {
                let after = html[range.upperBound...]
                if let endQuote = after.firstIndex(of: "\"") {
                    let candidate = String(after[..<endQuote]).uppercased()
                    if candidate.count == 2 {
                        region = candidate
                    }
                }
            }
            return .available(region: region, latencyMs: latencyMs)
        } catch let error as URLError where error.code == .timedOut {
            return .timeout
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    nonisolated private static func probeNetflix() async -> ServiceStatus {
        guard let url = URL(string: "https://www.netflix.com/title/81280792") else {
            return .failed("Invalid URL")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 5.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: 4.5)
        request.httpMethod = "HEAD"
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, response) = try await session.data(for: request)
            let latencyMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            guard let http = response as? HTTPURLResponse else {
                return .available(region: nil, latencyMs: latencyMs)
            }
            var region: String?
            if let originating = http.value(forHTTPHeaderField: "x-originating-url") {
                let parts = originating.split(separator: "/")
                if parts.count >= 3 {
                    let seg = String(parts[2])
                    if let dash = seg.firstIndex(of: "-") {
                        region = String(seg[..<dash]).uppercased()
                    } else if seg.count == 2 {
                        region = seg.uppercased()
                    }
                }
            }
            switch http.statusCode {
            case 200...399:
                return .available(region: region, latencyMs: latencyMs)
            case 404:
                return .originalsOnly(region: region, latencyMs: latencyMs)
            case 403, 451:
                return .blocked(code: http.statusCode, latencyMs: latencyMs)
            default:
                return .blocked(code: http.statusCode, latencyMs: latencyMs)
            }
        } catch let error as URLError where error.code == .timedOut {
            return .timeout
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    nonisolated private static func simpleServiceProbe(
        _ urlString: String,
        method: String,
        restrictedURLSubstrings: [String] = []
    ) async -> ServiceStatus {
        guard let url = URL(string: urlString) else {
            return .failed("Invalid URL")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 5.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: 4.5)
        request.httpMethod = method
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, response) = try await session.data(for: request)
            let latencyMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            guard let http = response as? HTTPURLResponse else {
                return .available(region: nil, latencyMs: latencyMs)
            }
            if let finalURL = http.url?.absoluteString.lowercased(),
               restrictedURLSubstrings.contains(where: { finalURL.contains($0) }) {
                return .restricted(region: nil, latencyMs: latencyMs)
            }
            if http.statusCode == 403 || http.statusCode == 451 {
                return .blocked(code: http.statusCode, latencyMs: latencyMs)
            }
            if (200...399).contains(http.statusCode) {
                return .available(region: nil, latencyMs: latencyMs)
            }
            return .blocked(code: http.statusCode, latencyMs: latencyMs)
        } catch let error as URLError where error.code == .timedOut {
            return .timeout
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Site Diagnostic Check

    private func startCheck() {
        let language = viewModel.language
        guard let host = Self.extractHost(from: inputText) else {
            inputError = L10n.t("checkup.invalid_host", language)
            return
        }

        checkTask?.cancel()
        inputError = nil
        actionFeedback = nil
        activeHost = host
        isRunning = true
        dnsState = .running
        browserState = .running
        proxyState = .running

        let proxyPort = viewModel.config.settings.mixedProxyPort
        let fakeIPEnabled = viewModel.config.settings.dns.enableFakeIP
        let isTunMode = viewModel.config.settings.tunnelMode == .tun
        let isDirectRule = isHostExplicitlyDirect(host)

        checkTask = Task {
            async let dnsOutcome = Self.resolveDNS(host: host)
            async let browserOutcome = Self.probeHTTPS(host: host, proxyPort: nil, timeoutSeconds: 4.5)
            async let proxyOutcome = Self.probeHTTPS(host: host, proxyPort: proxyPort, timeoutSeconds: 4.5)

            let dns = await dnsOutcome
            if !Task.isCancelled {
                dnsState = Self.formatDNSState(
                    dns,
                    fakeIPEnabled: fakeIPEnabled,
                    isTunMode: isTunMode,
                    isDirectRule: isDirectRule,
                    language: language
                )
            }

            let browser = await browserOutcome
            if !Task.isCancelled {
                browserState = Self.formatHTTPState(browser, language: language)
            }

            let proxy = await proxyOutcome
            if !Task.isCancelled {
                proxyState = Self.formatHTTPState(proxy, language: language)
            }

            if !Task.isCancelled {
                isRunning = false
            }
        }
    }

    private func isHostExplicitlyDirect(_ host: String) -> Bool {
        let lowerHost = host.lowercased()
        func matchesRuleSetDirectTLD(_ tag: String) -> Bool {
            let lowerTag = tag.lowercased()
            if lowerTag == "geosite-ru" || lowerTag == "roscomvpn-ru" {
                return lowerHost == "ru" || lowerHost.hasSuffix(".ru")
                    || lowerHost == "su" || lowerHost.hasSuffix(".su")
                    || lowerHost == "xn--p1ai" || lowerHost.hasSuffix(".xn--p1ai")
            }
            if lowerTag == "geosite-cn" {
                return lowerHost == "cn" || lowerHost.hasSuffix(".cn")
            }
            if lowerTag == "geosite-ir" {
                return lowerHost == "ir" || lowerHost.hasSuffix(".ir")
            }
            return false
        }

        for rule in viewModel.config.hostRules where rule.enabled && rule.target == .direct {
            for rawValue in rule.values {
                let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !value.isEmpty else { continue }
                switch rule.matchKind {
                case .domain:
                    if lowerHost == value { return true }
                case .domainSuffix:
                    let suffix = value.hasPrefix(".") ? String(value.dropFirst()) : value
                    if lowerHost == suffix || lowerHost.hasSuffix("." + suffix) {
                        return true
                    }
                case .ruleSet:
                    if matchesRuleSetDirectTLD(value) {
                        return true
                    }
                default:
                    continue
                }
            }
        }
        for ruleSet in viewModel.config.ruleSets where ruleSet.enabled && ruleSet.effectiveTarget == .direct {
            if matchesRuleSetDirectTLD(ruleSet.tag) {
                return true
            }
        }
        return false
    }

    nonisolated static func extractHost(from raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let range = text.range(of: "://") {
            text = String(text[range.upperBound...])
        }
        for sep in ["/", "?", "#"] {
            if let idx = text.firstIndex(of: Character(sep)) {
                text = String(text[..<idx])
            }
        }
        if let atIdx = text.lastIndex(of: "@") {
            text = String(text[text.index(after: atIdx)...])
        }
        if text.hasPrefix("[") {
            if let closeIdx = text.firstIndex(of: "]") {
                text = String(text[text.index(after: text.startIndex)..<closeIdx])
            } else {
                return nil
            }
        } else if let colonIdx = text.firstIndex(of: ":") {
            text = String(text[..<colonIdx])
        }
        while text.hasSuffix(".") {
            text.removeLast()
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty,
              !text.contains(where: { $0.isWhitespace }) else {
            return nil
        }
        return text
    }

    private enum DNSOutcome: Sendable {
        case resolved([String])
        case failed(String)
    }

    nonisolated private static func resolveDNS(host: String) async -> DNSOutcome {
        await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM

            var resultPtr: UnsafeMutablePointer<addrinfo>?
            let status = getaddrinfo(host, nil, &hints, &resultPtr)
            guard status == 0 else {
                let message = String(cString: gai_strerror(status))
                return .failed(message)
            }
            defer {
                if let resultPtr {
                    freeaddrinfo(resultPtr)
                }
            }

            var addresses: [String] = []
            var cursor = resultPtr
            while let info = cursor?.pointee {
                if let addr = info.ai_addr {
                    if info.ai_family == AF_INET {
                        var ipv4 = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                            $0.pointee.sin_addr
                        }
                        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                        if inet_ntop(AF_INET, &ipv4, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                            let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                            let ip = String(decoding: bytes, as: UTF8.self)
                            if !addresses.contains(ip) {
                                addresses.append(ip)
                            }
                        }
                    } else if info.ai_family == AF_INET6 {
                        var ipv6 = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                            $0.pointee.sin6_addr
                        }
                        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                        if inet_ntop(AF_INET6, &ipv6, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil {
                            let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                            let ip = String(decoding: bytes, as: UTF8.self)
                            if !addresses.contains(ip) {
                                addresses.append(ip)
                            }
                        }
                    }
                }
                cursor = info.ai_next
            }
            if addresses.isEmpty {
                return .failed("No records returned")
            }
            return .resolved(addresses)
        }.value
    }

    private static func formatDNSState(
        _ outcome: DNSOutcome,
        fakeIPEnabled: Bool,
        isTunMode: Bool,
        isDirectRule: Bool,
        language: AppLanguage
    ) -> CheckState {
        switch outcome {
        case .failed(let message):
            return .failure(L10n.format("checkup.dns.failed", language, message))
        case .resolved(let ips):
            let joined = ips.joined(separator: ", ")
            let hasFakeIP = ips.contains { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") }
            if hasFakeIP {
                return .success(L10n.format("checkup.dns.fakeip_active", language, joined))
            }
            if fakeIPEnabled && isTunMode && !isDirectRule {
                return .warning(L10n.format("checkup.dns.fakeip_warning", language, joined))
            }
            return .success(L10n.format("checkup.dns.real_ip", language, joined))
        }
    }

    private enum HTTPOutcome: Sendable {
        case ok(statusCode: Int, latencyMs: Int)
        case timeout(timeoutMs: Int)
        case dnsError(String)
        case tlsError(String)
        case connectionError(String)
    }

    nonisolated private static func probeHTTPS(
        host: String,
        proxyPort: Int?,
        timeoutSeconds: TimeInterval
    ) async -> HTTPOutcome {
        guard let url = URL(string: "https://\(host)") else {
            return .connectionError("Invalid URL")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil

        if let proxyPort {
            config.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: proxyPort,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: proxyPort,
            ]
        }

        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let headResult = await performHTTPRequest(
            session: session,
            url: url,
            method: "HEAD",
            timeoutSeconds: timeoutSeconds
        )
        switch headResult {
        case .ok(let statusCode, _) where statusCode == 405 || statusCode == 501:
            break
        case .ok:
            return headResult
        case .timeout:
            return headResult
        case .dnsError, .tlsError, .connectionError:
            guard !Task.isCancelled else { return headResult }
            return await performHTTPRequest(
                session: session,
                url: url,
                method: "GET",
                timeoutSeconds: timeoutSeconds
            )
        }

        guard !Task.isCancelled else { return headResult }
        return await performHTTPRequest(
            session: session,
            url: url,
            method: "GET",
            timeoutSeconds: timeoutSeconds
        )
    }

    nonisolated private static func performHTTPRequest(
        session: URLSession,
        url: URL,
        method: String,
        timeoutSeconds: TimeInterval
    ) async -> HTTPOutcome {
        var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        request.httpMethod = method

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, response) = try await session.data(for: request)
            let latencyMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            if let httpResponse = response as? HTTPURLResponse {
                return .ok(statusCode: httpResponse.statusCode, latencyMs: latencyMs)
            }
            return .ok(statusCode: 200, latencyMs: latencyMs)
        } catch let error as URLError {
            switch error.code {
            case .timedOut:
                return .timeout(timeoutMs: Int(timeoutSeconds * 1000))
            case .cannotFindHost, .dnsLookupFailed:
                return .dnsError(error.localizedDescription)
            case .secureConnectionFailed,
                 .serverCertificateHasBadDate,
                 .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid,
                 .clientCertificateRejected,
                 .clientCertificateRequired,
                 .networkConnectionLost:
                return .tlsError(error.localizedDescription)
            default:
                return .connectionError(error.localizedDescription)
            }
        } catch {
            return .connectionError(error.localizedDescription)
        }
    }

    private static func formatHTTPState(
        _ outcome: HTTPOutcome,
        language: AppLanguage
    ) -> CheckState {
        switch outcome {
        case .ok(let code, let ms):
            return .success(
                L10n.format("checkup.http.ok", language, String(code), String(ms))
            )
        case .timeout(let ms):
            return .failure(L10n.format("checkup.error.timeout", language, String(ms)))
        case .dnsError(let message):
            return .failure(L10n.format("checkup.error.dns", language, message))
        case .tlsError(let message):
            return .failure(L10n.format("checkup.error.tls", language, message))
        case .connectionError(let message):
            return .failure(L10n.format("checkup.error.connection", language, message))
        }
    }
}
