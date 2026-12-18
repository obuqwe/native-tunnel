import AppKit
import SwiftUI
import VPNCore

@MainActor
struct SubscriptionsView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @State private var showingAddURLSheet = false
    @State private var showingExternalImportSheet = false
    @State private var isAddHovered = false

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(L10n.t("tab.subscriptions", language))
                    .font(.title2.weight(.semibold))

                Spacer(minLength: UISpacing.sm)

                if viewModel.isRefreshingAll || viewModel.isPingingAll {
                    ProgressView()
                        .controlSize(.small)
                }

                if !viewModel.config.subscriptions.isEmpty {
                    Picker(
                        L10n.t("subscriptions.sort.label", language),
                        selection: serverSortBinding
                    ) {
                        ForEach(ServerSortOrder.allCases, id: \.self) { order in
                            Text(L10n.serverSortOrderName(order, language))
                                .tag(order)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .help(L10n.t("subscriptions.sort.label", language))
                }

                Button(L10n.t("subscriptions.refresh_all", language)) {
                    Task { await viewModel.refreshAllSubscriptions() }
                }
                .buttonStyle(HoverActionButtonStyle())
                .disabled(viewModel.isRefreshingAll)

                Button(L10n.t("subscriptions.ping_all", language)) {
                    Task { await viewModel.pingAllServers() }
                }
                .buttonStyle(HoverActionButtonStyle())
                .disabled(
                    viewModel.isPingingAll || viewModel.config.subscriptions.isEmpty
                )

                addMenu
            }
            .padding(.horizontal, UISpacing.lg)
            .padding(.vertical, 10)

            ViewStatusBanner()

            if viewModel.config.subscriptions.isEmpty {
                VStack(spacing: UISpacing.md) {
                    Image(systemName: "tray")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text(L10n.t("subscriptions.empty_title", language))
                        .font(.headline)
                    Text(L10n.t("subscriptions.empty_description", language))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                    HStack(spacing: UISpacing.sm) {
                        Button(L10n.t("subscriptions.add_by_url", language)) {
                            showingAddURLSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        Button(L10n.t("subscriptions.from_clipboard", language)) {
                            Task { await viewModel.importFromClipboard() }
                        }
                        Button(L10n.t("subscriptions.import_file", language)) {
                            Task { await viewModel.importFromFile() }
                        }
                        Button(L10n.t("import.external.menu_title", language)) {
                            showingExternalImportSheet = true
                        }
                    }
                    .padding(.top, UISpacing.xs)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(UISpacing.xl)
            } else {
                ScrollView {
                    LazyVStack(spacing: UISpacing.md) {
                        ForEach(viewModel.config.subscriptions) { subscription in
                            SubscriptionCard(subscriptionID: subscription.id)
                        }
                    }
                    .padding(.horizontal, UISpacing.lg)
                    .padding(.vertical, UISpacing.md)
                }
            }
        }
        .sheet(isPresented: $showingAddURLSheet) {
            AddSubscriptionURLSheet()
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showingExternalImportSheet) {
            ExternalImportSheet()
                .environmentObject(viewModel)
        }
    }

    private var addMenu: some View {
        Menu {
            Button {
                showingAddURLSheet = true
            } label: {
                Label(
                    L10n.t("subscriptions.add_by_url", language),
                    systemImage: "link"
                )
            }

            Divider()

            Button {
                Task { await viewModel.importFromClipboard() }
            } label: {
                Label(
                    L10n.t("subscriptions.from_clipboard", language),
                    systemImage: "doc.on.clipboard"
                )
            }

            Button {
                Task { await viewModel.importFromFile() }
            } label: {
                Label(
                    L10n.t("subscriptions.import_file", language),
                    systemImage: "doc.badge.plus"
                )
            }

            Divider()

            Button {
                showingExternalImportSheet = true
            } label: {
                Label(
                    L10n.t("import.external.menu_title", language),
                    systemImage: "square.and.arrow.down.on.square"
                )
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                Text(L10n.t("common.add", language))
                    .font(.callout.weight(.medium))
            }
            .foregroundStyle(.white)
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                    .fill(isAddHovered ? Color.accentColor.opacity(0.86) : Color.accentColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.innerRadius)
                    .stroke(isAddHovered ? Color.white.opacity(0.28) : Color.clear, lineWidth: 1)
            )
            .animation(UIMotion.fast, value: isAddHovered)
            .contentShape(RoundedRectangle(cornerRadius: UISpacing.innerRadius))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isAddHovered = $0 }
        .accessibilityLabel(
            Text(L10n.t("subscriptions.add_menu_help", language))
        )
        .help(L10n.t("subscriptions.add_menu_help", language))
    }

    private var serverSortBinding: Binding<ServerSortOrder> {
        Binding(
            get: { viewModel.config.settings.effectiveServerSortOrder },
            set: { viewModel.setServerSortOrder($0) }
        )
    }
}

@MainActor
private struct AddSubscriptionURLSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var validationError: String?
    @FocusState private var isURLFocused: Bool

    private var language: AppLanguage {
        viewModel.language
    }

    private var trimmedURL: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: UISpacing.md) {
            Text(L10n.t("subscriptions.add_url_sheet.title", language))
                .font(.headline)

            HStack(spacing: UISpacing.sm) {
                TextField(
                    L10n.t("subscriptions.url_placeholder", language),
                    text: $urlText
                )
                .textFieldStyle(.roundedBorder)
                .focused($isURLFocused)
                .onSubmit(submit)
                .onChange(of: urlText) { _, _ in
                    validationError = nil
                }

                Button(L10n.t("menu.paste", language)) {
                    pasteFromClipboard()
                }
            }

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: UISpacing.sm) {
                Spacer()
                Button(L10n.t("common.cancel", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(L10n.t("common.add", language)) {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .disabled(trimmedURL.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(UISpacing.lg)
        .frame(width: 500)
        .onAppear {
            isURLFocused = true
        }
    }

    private func pasteFromClipboard() {
        if let clip = NSPasteboard.general.string(forType: .string) {
            urlText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            validationError = nil
            isURLFocused = true
        }
    }

    private func submit() {
        let value = trimmedURL
        guard !value.isEmpty else { return }
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            validationError = L10n.t("error.subscription_url", language)
            return
        }

        validationError = nil
        Task {
            await viewModel.addSubscription(urlString: value)
        }
        dismiss()
    }
}

@MainActor
private struct SubscriptionCard: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let subscriptionID: UUID

    @State private var serversExpanded = false
    @State private var isServersHeaderHovered = false
    @State private var didInitializeExpansion = false
    @State private var showingDeleteConfirmation = false

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        if let subscription = viewModel.subscription(withID: subscriptionID) {
            VStack(alignment: .leading, spacing: 8) {
                header(subscription)

                if let url = subscription.url, !url.isEmpty {
                    Text(url)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                metadata(subscription)
                hwidStatusView(subscription)

                if let announce = subscription.announce,
                   !announce.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(announce)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !subscription.infoNotices.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(subscription.infoNotices, id: \.self) { notice in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "info.circle")
                                Text(notice)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.caption)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.yellow.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }

                if let error = subscription.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                serversSection(subscription)
            }
            .padding(UISpacing.md)
            .opacity(subscription.enabled ? 1 : 0.65)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
            .onAppear {
                if !didInitializeExpansion {
                    didInitializeExpansion = true
                    if viewModel.config.subscriptions.count == 1 {
                        serversExpanded = true
                    }
                }
            }
            .confirmationDialog(
                L10n.format(
                    "subscriptions.delete_confirm.title",
                    language,
                    subscription.name
                ),
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button(
                    L10n.t("subscriptions.delete_confirm.action", language),
                    role: .destructive
                ) {
                    viewModel.removeSubscription(id: subscriptionID)
                }
                Button(L10n.t("common.cancel", language), role: .cancel) {}
            } message: {
                Text(L10n.t("subscriptions.delete_confirm.message", language))
            }
        }
    }

    private func header(_ subscription: Subscription) -> some View {
        HStack(spacing: UISpacing.sm) {
            Toggle("", isOn: enabledBinding)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel(L10n.t("subscriptions.enable_help", language))
                .help(L10n.t("subscriptions.enable_help", language))

            TextField(
                L10n.t("subscriptions.name_placeholder", language),
                text: nameBinding
            )
                .textFieldStyle(.plain)
                .font(.headline)

            if subscription.url == nil {
                Text(L10n.t("subscriptions.local_badge", language))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            Spacer(minLength: UISpacing.sm)

            HStack(spacing: 6) {
                if subscription.url != nil {
                    refreshButton
                }

                Button(L10n.t("subscriptions.ping", language)) {
                    Task { await viewModel.pingSubscription(id: subscriptionID) }
                }
                .buttonStyle(HoverActionButtonStyle(compact: true))
                .disabled(subscription.nodes.isEmpty)

                HoverTrashButton(
                    size: 26,
                    help: L10n.t("subscriptions.delete_help", language)
                ) {
                    showingDeleteConfirmation = true
                }
            }
        }
    }

    private var refreshButton: some View {
        let isRefreshing = viewModel.refreshingSubscriptionIDs.contains(subscriptionID)
        return Button {
            Task { await viewModel.updateSubscription(id: subscriptionID) }
        } label: {
            HStack(spacing: 4) {
                if isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                }
                Text(L10n.t("subscriptions.refresh", language))
            }
        }
        .buttonStyle(HoverActionButtonStyle(compact: true))
        .disabled(isRefreshing)
    }

    @ViewBuilder
    private func metadata(_ subscription: Subscription) -> some View {
        HStack(spacing: 14) {
            if let info = subscription.userInfo {
                if let total = info.totalBytes, total > 0 {
                    HStack(spacing: 6) {
                        Text(
                            L10n.format(
                                "subscriptions.traffic",
                                language,
                                UIFormat.bytes(info.usedBytes),
                                UIFormat.bytes(total)
                            )
                        )
                        ProgressView(
                            value: min(1, Double(info.usedBytes) / Double(total))
                        )
                        .frame(width: 90)
                    }
                } else {
                    Text(
                        L10n.format(
                            "subscriptions.used",
                            language,
                            UIFormat.bytes(info.usedBytes)
                        )
                    )
                }

                if let expireTimestamp = info.expireTimestamp, expireTimestamp > 0 {
                    let expireDate = Date(timeIntervalSince1970: expireTimestamp)
                    Label(
                        L10n.format(
                            "subscriptions.until",
                            language,
                            UIFormat.date(expireDate, language: language)
                        ),
                        systemImage: "calendar"
                    )
                    .foregroundStyle(expireDate < Date() ? Color.red : Color.secondary)
                }
            }

            if let lastUpdated = subscription.lastUpdated {
                Text(
                    L10n.format(
                        "subscriptions.updated",
                        language,
                        UIFormat.date(lastUpdated, language: language)
                    )
                )
            }

            if subscription.userInfo == nil, subscription.lastUpdated == nil {
                Text(L10n.t("subscriptions.metadata_pending", language))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func hwidStatusView(_ subscription: Subscription) -> some View {
        if let hwidStatus = subscription.hwidStatus {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    if hwidStatus.notSupported {
                        statusBadge(
                            L10n.t("subscriptions.hwid_not_supported", language),
                            color: .secondary
                        )
                    } else if hwidStatus.active == true {
                        statusBadge(
                            L10n.t("subscriptions.hwid_active", language),
                            color: .green
                        )
                    } else if hwidStatus.active == false {
                        statusBadge(
                            L10n.t("subscriptions.hwid_inactive", language),
                            color: .orange
                        )
                    }

                    if let limit = hwidStatus.limit {
                        Text(
                            L10n.format(
                                "subscriptions.device_limit",
                                language,
                                String(limit)
                            )
                        )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if hwidStatus.maxDevicesReached {
                    Label(
                        L10n.t("subscriptions.device_limit_reached", language),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                }
            }
        }
    }

    private func serversSection(_ subscription: Subscription) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                serversExpanded.toggle()
            } label: {
                HStack(spacing: UISpacing.sm) {
                    Image(
                        systemName: serversExpanded
                            ? "chevron.down"
                            : "chevron.right"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                    .flipsForRightToLeftLayoutDirection(true)

                    Text(
                        L10n.format(
                            "subscriptions.servers_disclosure",
                            language,
                            String(subscription.nodes.count)
                        )
                    )
                    .font(.callout.weight(.medium))

                    if !serversExpanded, !subscription.nodes.isEmpty {
                        let activeSummary = viewModel.selectedServerSummary(for: subscription)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(activeSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(activeSummary)
                    }

                    Spacer()
                }
                .padding(.horizontal, UISpacing.sm)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            isServersHeaderHovered
                                ? Color.secondary.opacity(0.07)
                                : Color.clear
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isServersHeaderHovered = $0 }

            if serversExpanded {
                serverList(subscription)
                    .padding(.top, UISpacing.xs)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: serversExpanded)
        .animation(.easeInOut(duration: 0.12), value: isServersHeaderHovered)
    }

    @ViewBuilder
    private func serverList(_ subscription: Subscription) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("subscriptions.server_selection_note", language))
                .font(.caption)
                .foregroundStyle(.secondary)

            let autoSelected = subscription.selectedNodeKey == nil
            Button {
                Task { await viewModel.selectSubscriptionAuto(subscriptionID: subscription.id) }
            } label: {
                HStack(spacing: UISpacing.sm) {
                    Image(systemName: autoSelected
                        ? "checkmark.circle.fill"
                        : "circle")
                        .foregroundStyle(
                            autoSelected
                                ? Color.accentColor
                                : Color.secondary
                        )
                    Text(L10n.t("subscriptions.auto_fastest", language))
                        .font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, UISpacing.sm)
                .padding(.vertical, 5)
                .background(
                    autoSelected
                        ? Color.accentColor.opacity(0.09)
                        : Color.clear
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if subscription.nodes.isEmpty {
                Text(L10n.t("subscriptions.no_servers", language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, UISpacing.xs)
            } else {
                ForEach(viewModel.sortedNodes(for: subscription)) { node in
                    let isSelected = subscription.selectedNodeKey == node.nodeKey
                    Button {
                        Task {
                            await viewModel.selectSubscriptionServer(
                                subscriptionID: subscription.id,
                                nodeKey: node.nodeKey
                            )
                        }
                    } label: {
                        HStack(spacing: UISpacing.sm) {
                            Image(systemName: isSelected
                                ? "checkmark.circle.fill"
                                : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                            ProtocolBadgeView(proto: node.proto)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(node.name)
                                    .font(.callout.weight(isSelected ? .medium : .regular))
                                    .lineLimit(1)
                                Text("\(node.server):\(String(node.port))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .help("\(node.name) — \(node.server):\(node.port)")

                            Spacer(minLength: UISpacing.sm)

                            pingView(for: node)
                        }
                        .padding(.horizontal, UISpacing.sm)
                        .padding(.vertical, 5)
                        .background(
                            isSelected
                                ? Color.accentColor.opacity(0.09)
                                : Color.clear
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func pingView(for node: ServerNode) -> some View {
        let key = AppViewModel.pingKey(
            subscriptionID: subscriptionID,
            nodeKey: node.nodeKey
        )
        if viewModel.pingingKeys.contains(key) {
            ProgressView()
                .controlSize(.small)
                .frame(minWidth: 80, alignment: .trailing)
        } else if let delay = viewModel.serverDelays[key] {
            Text(
                L10n.format(
                    "common.unit.ms",
                    language,
                    String(delay)
                )
            )
                .font(.caption.monospacedDigit())
                .foregroundStyle(
                    delay < 150 ? Color.green : (delay < 350 ? Color.orange : Color.red)
                )
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 80, alignment: .trailing)
        } else if viewModel.failedPingKeys.contains(key) {
            Text(L10n.t("subscriptions.unavailable", language))
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 80, alignment: .trailing)
        } else {
            Text("—")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 80, alignment: .trailing)
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.subscription(withID: subscriptionID)?.enabled ?? false },
            set: { viewModel.setSubscriptionEnabled(id: subscriptionID, enabled: $0) }
        )
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { viewModel.subscription(withID: subscriptionID)?.name ?? "" },
            set: { newValue in
                viewModel.mutateSubscription(
                    id: subscriptionID,
                    immediateSave: false
                ) { $0.name = newValue }
            }
        )
    }

    private func statusBadge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
