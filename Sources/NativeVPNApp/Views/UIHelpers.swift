import AppKit
import SwiftUI
import VPNCore

/// Consistent 4/8px spacing tokens enforcing Gestalt "inner <= outer" rhythm
/// and concentric radii (outer 10pt wraps inner 6pt elements).
enum UISpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let cardRadius: CGFloat = 10
    static let innerRadius: CGFloat = 6
}

enum UIMotion {
    static let fast: Animation = .easeOut(duration: 0.15)
}

enum UIFormat {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func bytes(_ value: Int64) -> String {
        let byteCount = max(0, value)
        guard byteCount >= 1024 else {
            return "\(byteCount) B"
        }

        let units = ["KB", "MB", "GB", "TB"]
        let divisors: [Int64] = [
            1_024,
            1_048_576,
            1_073_741_824,
            1_099_511_627_776,
        ]
        var unitIndex: Int
        switch byteCount {
        case ..<1_048_576:
            unitIndex = 0
        case ..<1_073_741_824:
            unitIndex = 1
        case ..<1_099_511_627_776:
            unitIndex = 2
        default:
            unitIndex = 3
        }

        let divisor = divisors[unitIndex]
        let whole = byteCount / divisor
        let remainder = byteCount % divisor
        if whole < 10 {
            let tenths = (remainder * 10 + divisor / 2) / divisor
            let scaledWhole = whole + tenths / 10
            let fraction = tenths % 10
            if fraction == 0 {
                return "\(scaledWhole) \(units[unitIndex])"
            }
            return "\(scaledWhole).\(fraction) \(units[unitIndex])"
        }
        let rounded = whole + (remainder * 2 >= divisor ? 1 : 0)
        if rounded >= 1024, unitIndex + 1 < units.count {
            return "1 \(units[unitIndex + 1])"
        }
        return "\(rounded) \(units[unitIndex])"
    }

    static func bytes(_ value: UInt64) -> String {
        bytes(Int64(min(value, UInt64(Int64.max))))
    }

    static func megabytes(_ value: UInt64) -> String {
        let megabytes = Double(value) / 1_048_576.0
        return String(
            format: "%.1f MB",
            locale: posixLocale,
            megabytes
        )
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func date(_ date: Date, language: AppLanguage) -> String {
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
            .locale(Locale(identifier: L10n.resolvedCode(for: language)))
        return date.formatted(format)
    }
}

extension ProxyProtocol {
    var badge: String {
        switch self {
        case .vless: return "VLESS"
        case .vmess: return "VMess"
        case .trojan: return "Trojan"
        case .shadowsocks: return "SS"
        case .shadowtls: return "ShadowTLS"
        case .hysteria2: return "HY2"
        case .hysteria: return "HY"
        case .tuic: return "TUIC"
        case .anytls: return "AnyTLS"
        case .masque: return "MASQUE"
        case .wireguard: return "WG"
        case .amneziawg: return "AWG"
        case .ssh: return "SSH"
        case .socks: return "SOCKS"
        case .http: return "HTTP"
        case .rawSingBox: return "JSON"
        }
    }
}

@MainActor
struct ProtocolBadgeView: View {
    let proto: ProxyProtocol

    var body: some View {
        Text(proto.badge)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .foregroundStyle(Color.accentColor)
            .background(Color.accentColor.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

@MainActor
struct HoverTrashButton: View {
    let size: CGFloat
    let help: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init(
        size: CGFloat = 28,
        help: String,
        action: @escaping () -> Void
    ) {
        self.size = size
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            Image(systemName: "trash")
                .frame(width: size, height: size)
                .foregroundStyle(isHovered ? Color.red : Color.secondary)
                .background(
                    RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                        .fill(
                            isHovered
                                ? Color.red.opacity(0.14)
                                : Color.clear
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
                .animation(reduceMotion ? nil : UIMotion.fast, value: isHovered)
        }
        .buttonStyle(TactileIconButtonStyle())
        .accessibilityLabel(help)
        .help(help)
        .onHover { isHovered = $0 }
    }
}

@MainActor
private struct TactileIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(isEnabled && configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : UIMotion.fast, value: configuration.isPressed)
    }
}

@MainActor
struct HoverActionButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color = .accentColor
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        HoverActionButtonBody(
            configuration: configuration,
            prominent: prominent,
            tint: tint,
            compact: compact
        )
    }
}

@MainActor
private struct HoverActionButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    let tint: Color
    let compact: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(compact ? .caption.weight(.medium) : .callout.weight(prominent ? .medium : .regular))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 4 : 5)
            .background(
                RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                    .stroke(borderColor, lineWidth: 1)
            )
            .scaleEffect(isEnabled && configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.9 : 1) : 0.45)
            .animation(reduceMotion ? nil : UIMotion.fast, value: isHovered)
            .animation(reduceMotion ? nil : UIMotion.fast, value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
            .onHover { isHovered = $0 }
    }

    private var foregroundColor: Color {
        prominent ? .white : .primary
    }

    private var backgroundColor: Color {
        if prominent {
            if isEnabled && isHovered {
                return tint.opacity(0.88)
            }
            return tint
        }
        if isEnabled && isHovered {
            return Color.primary.opacity(0.10)
        }
        return Color.primary.opacity(0.04)
    }

    private var borderColor: Color {
        if prominent {
            return isEnabled && isHovered ? Color.white.opacity(0.28) : Color.clear
        }
        return isEnabled && isHovered
            ? Color.primary.opacity(0.22)
            : Color.primary.opacity(0.12)
    }
}

@MainActor
struct ViewStatusBanner: View {
    @EnvironmentObject private var viewModel: AppViewModel

    private var hasBanner: Bool {
        viewModel.errorMessage != nil
            || viewModel.pendingUndo != nil
            || viewModel.statusMessage != nil
    }

    var body: some View {
        VStack(spacing: UISpacing.sm) {
            if let error = viewModel.errorMessage {
                banner(
                    text: error,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange,
                    actionTitle: nil,
                    action: nil
                )
            } else if let undo = viewModel.pendingUndo {
                banner(
                    text: undo.message,
                    systemImage: "arrow.uturn.backward.circle.fill",
                    tint: .accentColor,
                    actionTitle: L10n.t("common.undo", viewModel.language),
                    action: {
                        viewModel.performUndo()
                    }
                )
            } else if let status = viewModel.statusMessage {
                banner(
                    text: status,
                    systemImage: "info.circle.fill",
                    tint: .accentColor,
                    actionTitle: nil,
                    action: nil
                )
            }
        }
        .padding(.horizontal, UISpacing.lg)
        .padding(.top, hasBanner ? UISpacing.sm : 0)
    }

    private func banner(
        text: String,
        systemImage: String,
        tint: Color,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        HStack(alignment: .center, spacing: UISpacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: UISpacing.sm)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
            Button {
                viewModel.dismissMessages()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.t("common.hide", viewModel.language))
            .help(L10n.t("common.hide", viewModel.language))
        }
        .padding(.horizontal, UISpacing.md)
        .padding(.vertical, UISpacing.sm)
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
    }
}

@MainActor
struct AppIconView: View {
    let path: String?
    let bundleID: String?

    var body: some View {
        if let image = AppDiscovery.shared.cachedIcon(forPath: path, bundleID: bundleID) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.secondary.opacity(0.14))
                Image(systemName: "app.fill")
                    .foregroundStyle(.secondary)
            }
            .frame(width: 32, height: 32)
        }
    }
}

@MainActor
struct ConnectionHeaderBar: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @State private var showingSiteCheckup = false

    private var statusColor: Color {
        switch viewModel.connectionState {
        case .connected: return .green
        case .connecting, .disconnecting: return .orange
        case .failed: return .red
        case .disconnected: return .secondary
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)

                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.connectionStatusTitle)
                        .font(.callout.weight(.semibold))
                    let language = viewModel.language
                    let modeTitle = viewModel.config.settings.tunnelMode == .tun
                        ? L10n.t("header.mode.tun", language)
                        : L10n.t("header.mode.system_proxy", language)
                    let routingTitle = L10n.routingModeName(
                        viewModel.config.settings.routingMode,
                        language
                    )
                    Text(
                        L10n.format(
                            "header.summary",
                            language,
                            modeTitle,
                            routingTitle,
                            UIFormat.megabytes(viewModel.uiPhysFootprintBytes),
                            UIFormat.megabytes(viewModel.corePhysFootprintBytes)
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if viewModel.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }

                if viewModel.isConnected {
                    let helpText = L10n.t("checkup.button_help", viewModel.language)
                    Button {
                        showingSiteCheckup = true
                    } label: {
                        Image(systemName: "stethoscope")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(helpText)
                    .help(helpText)
                }

                Button {
                    Task { await viewModel.toggleConnection() }
                } label: {
                    Text(
                        L10n.t(
                            viewModel.isConnected
                                ? "statusbar.disconnect"
                                : "statusbar.connect",
                            viewModel.language
                        )
                    )
                    .frame(minWidth: 82)
                }
                .buttonStyle(
                    HoverActionButtonStyle(
                        prominent: true,
                        tint: viewModel.isConnected ? .red : .accentColor
                    )
                )
                .overlay(alignment: .topTrailing) {
                    if viewModel.isCommandKeyHeld {
                        Text("⌘⇧K")
                            .font(
                                .system(
                                    size: 8.5,
                                    weight: .bold,
                                    design: .monospaced
                                )
                            )
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.92))
                            )
                            .fixedSize()
                            .offset(x: 6, y: -7)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .animation(
                    .easeInOut(duration: 0.12),
                    value: viewModel.isCommandKeyHeld
                )
                .disabled(viewModel.isBusy)
                .help("⌘⇧K")
            }
            .padding(.horizontal, UISpacing.lg)
            .padding(.vertical, 7)
            .background(Color(nsColor: .windowBackgroundColor))

            if viewModel.isConnected && viewModel.activeNodeUnreachable {
                let language = viewModel.language
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(L10n.t("connection.server_unreachable", language))
                        .font(.caption)
                    Spacer()
                    Button {
                        Task { await viewModel.switchToFastestAvailableServer() }
                    } label: {
                        if viewModel.isCheckingActiveNode {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Text(L10n.t("connection.switch_best_server", language))
                        }
                    }
                    .controlSize(.small)
                    .disabled(viewModel.isCheckingActiveNode)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
            }

            if viewModel.config.settings.tunnelMode == .tun && !viewModel.daemonReachable && !viewModel.isConnected {
                let language = viewModel.language
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.orange)
                    Text(L10n.t("header.daemon_banner", language))
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button(L10n.t("header.install_daemon", language)) {
                        Task {
                            await viewModel.installDaemon()
                            if viewModel.daemonReachable {
                                await viewModel.connect()
                            }
                        }
                    }
                    .controlSize(.small)
                    Button(L10n.t("header.use_system_proxy", language)) {
                        Task {
                            await viewModel.changeTunnelMode(to: .systemProxy)
                            await viewModel.connect()
                        }
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.12))
            }

            Divider()
        }
        .sheet(isPresented: $showingSiteCheckup) {
            SiteCheckupSheet()
        }
    }
}
