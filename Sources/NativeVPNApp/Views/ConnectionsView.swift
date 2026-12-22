import AppKit
import SwiftUI
import VPNCore

@MainActor
struct ConnectionsView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedConnectionID: String?
    @State private var filterText = ""
    @State private var copiedLogsRecently = false
    @State private var showingResetTrafficConfirm = false
    @State private var sortColumnKey: String? = nil
    @State private var sortAscending = false

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        let visibleConnections = filteredConnections

        VStack(spacing: 0) {
            header
            trafficUsageBar
            ViewStatusBanner()

            if viewModel.isConnected {
                HStack(spacing: UISpacing.sm) {
                    TextField(
                        L10n.t("connections.filter_placeholder", language),
                        text: $filterText
                    )
                        .textFieldStyle(.roundedBorder)
                    if !filterText.isEmpty {
                        Text("\(visibleConnections.count) / \(viewModel.connections.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button(L10n.t("connections.reset", language)) {
                            filterText = ""
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, UISpacing.lg)
                .padding(.bottom, UISpacing.sm)

                if viewModel.isConnectionsPaused {
                    HStack(spacing: UISpacing.sm) {
                        Image(systemName: "pause.circle.fill")
                            .foregroundStyle(.orange)
                        Text(L10n.t("connections.paused_banner", language))
                            .font(.caption.weight(.medium))
                        Spacer()
                        Button(L10n.t("connections.resume", language)) {
                            viewModel.isConnectionsPaused = false
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, UISpacing.lg)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.12))
                }

                if visibleConnections.isEmpty && !filterText.isEmpty {
                    VStack(spacing: UISpacing.sm) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text(L10n.t("connections.filter_empty", language))
                            .font(.callout.weight(.medium))
                        Button(L10n.t("connections.reset", language)) {
                            filterText = ""
                        }
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let outboundNames = viewModel.outboundDisplayNames()
                    ConnectionsTableView(
                        connections: sortedConnections(
                            visibleConnections,
                            outboundNames: outboundNames
                        ),
                        selection: $selectedConnectionID,
                        language: language,
                        outboundNames: outboundNames,
                        sortColumnKey: sortColumnKey,
                        sortAscending: sortAscending,
                        onSortChange: { key, ascending in
                            sortColumnKey = key
                            sortAscending = ascending
                        },
                        onAddProcessRule: { connection in
                            viewModel.addAppRuleForConnection(connection)
                        },
                        onAddDomainRule: { connection in
                            viewModel.addHostRuleForConnection(connection)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: UISpacing.md) {
                    Image(systemName: "network.slash")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text(L10n.t("connections.empty_title", language))
                        .font(.headline)
                    Text(L10n.t("connections.empty_description", language))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button(L10n.t("statusbar.connect", language)) {
                        Task { await viewModel.connect() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isBusy)
                    .padding(.top, UISpacing.xs)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(UISpacing.xl)
            }

            Divider()
            logPanel
        }
        .onAppear {
            viewModel.setConnectionsTabActive(true)
        }
        .onDisappear {
            viewModel.isConnectionsPaused = false
            viewModel.setConnectionsTabActive(false)
        }
        .alert(
            L10n.t("connections.traffic.reset_title", language),
            isPresented: $showingResetTrafficConfirm
        ) {
            Button(L10n.t("common.cancel", language), role: .cancel) {}
            Button(
                L10n.t("connections.traffic.reset_confirm", language),
                role: .destructive
            ) {
                viewModel.resetTrafficUsage()
            }
        } message: {
            Text(L10n.t("connections.traffic.reset_message", language))
        }
    }

    private var trafficUsageBar: some View {
        let today = viewModel.trafficLedger.today()
        let month = viewModel.trafficLedger.thisMonth()
        let allTime = viewModel.trafficLedger.allTime

        return HStack(spacing: 12) {
            trafficPeriodItem(
                label: L10n.t("connections.traffic.today", language),
                bucket: today,
                showDirectionDetail: true
            )

            Divider()
                .frame(height: 12)

            trafficPeriodItem(
                label: L10n.t("connections.traffic.month", language),
                bucket: month,
                showDirectionDetail: false
            )

            Divider()
                .frame(height: 12)

            trafficPeriodItem(
                label: L10n.t("connections.traffic.all_time", language),
                bucket: allTime,
                showDirectionDetail: false
            )

            Spacer(minLength: 8)

            Button {
                showingResetTrafficConfirm = true
            } label: {
                Label(
                    L10n.t("connections.traffic.reset", language),
                    systemImage: "arrow.counterclockwise"
                )
                .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(allTime.total == 0)
            .help(L10n.t("connections.traffic.reset_help", language))
        }
        .padding(.horizontal, UISpacing.md)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, UISpacing.lg)
        .padding(.bottom, UISpacing.sm)
    }

    private func trafficPeriodItem(
        label: String,
        bucket: TrafficBucket,
        showDirectionDetail: Bool
    ) -> some View {
        let up = UIFormat.bytes(bucket.upload)
        let down = UIFormat.bytes(bucket.download)
        return HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(UIFormat.bytes(bucket.total))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            if showDirectionDetail && bucket.total > 0 {
                Text("(↑ \(up) / ↓ \(down))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .help("\(label): ↑ \(up) / ↓ \(down)")
    }

    private var filteredConnections: [ClashConnection] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.connections }
        return viewModel.connections.filter { conn in
            let fields: [String?] = [
                conn.metadata.process,
                conn.metadata.processPath,
                conn.metadata.host,
                conn.metadata.destinationIP,
                conn.rule,
                conn.rulePayload,
                conn.chains.joined(separator: " "),
            ]
            return fields.contains { value in
                value?.lowercased().contains(query) == true
            }
        }
    }

    private func sortedConnections(
        _ list: [ClashConnection],
        outboundNames: [String: String]
    ) -> [ClashConnection] {
        guard let key = sortColumnKey else { return list }
        return list.sorted { lhs, rhs in
            if lhs.id == rhs.id { return false }
            let cmp: ComparisonResult
            switch key {
            case "process":
                let l = ConnectionsTableView.Coordinator.processSortKey(for: lhs)
                let r = ConnectionsTableView.Coordinator.processSortKey(for: rhs)
                cmp = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case "host":
                let l = (lhs.metadata.host ?? lhs.metadata.destinationIP ?? "").lowercased()
                let r = (rhs.metadata.host ?? rhs.metadata.destinationIP ?? "").lowercased()
                cmp = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case "rule":
                let l = "\(lhs.rule ?? "") \(lhs.rulePayload ?? "")".lowercased()
                let r = "\(rhs.rule ?? "") \(rhs.rulePayload ?? "")".lowercased()
                cmp = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case "outbound":
                let l = (lhs.chains.first.flatMap { outboundNames[$0] ?? $0 } ?? "").lowercased()
                let r = (rhs.chains.first.flatMap { outboundNames[$0] ?? $0 } ?? "").lowercased()
                cmp = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case "traffic":
                let l = lhs.upload + lhs.download
                let r = rhs.upload + rhs.download
                cmp = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            default:
                return false
            }
            switch cmp {
            case .orderedAscending:
                return sortAscending
            case .orderedDescending:
                return !sortAscending
            case .orderedSame:
                return lhs.id < rhs.id
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("tab.connections", language))
                    .font(.title2.weight(.semibold))
                Text(
                    L10n.format(
                        "connections.active_stats",
                        language,
                        String(viewModel.connections.count),
                        UIFormat.bytes(viewModel.uploadTotal),
                        UIFormat.bytes(viewModel.downloadTotal)
                    )
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer()

            if viewModel.isConnectionsPaused {
                Button {
                    viewModel.isConnectionsPaused = false
                } label: {
                    Label(
                        L10n.t("connections.resume", language),
                        systemImage: "play.fill"
                    )
                }
                .buttonStyle(HoverActionButtonStyle(prominent: true, tint: .orange))
                .disabled(!viewModel.isConnected)
            } else {
                Button {
                    viewModel.isConnectionsPaused = true
                } label: {
                    Label(
                        L10n.t("connections.pause", language),
                        systemImage: "pause.fill"
                    )
                }
                .buttonStyle(HoverActionButtonStyle())
                .disabled(!viewModel.isConnected)
            }

            Menu(L10n.t("connections.process_rule", language)) {
                Button {
                    guard let selectedConnection else { return }
                    viewModel.addAppRuleForConnection(selectedConnection, target: .direct)
                } label: {
                    Label(L10n.t("route.direct", language), systemImage: "arrow.uturn.right")
                }
                Button {
                    guard let selectedConnection else { return }
                    viewModel.addAppRuleForConnection(selectedConnection, target: .globalProxy)
                } label: {
                    Label(L10n.t("route.globalProxy", language), systemImage: "globe")
                }
                Button {
                    guard let selectedConnection else { return }
                    viewModel.addAppRuleForConnection(selectedConnection, target: .block)
                } label: {
                    Label(L10n.t("route.block", language), systemImage: "hand.raised")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(!hasProcessMetadata)

            Menu(L10n.t("connections.domain_rule", language)) {
                Button {
                    guard let selectedConnection else { return }
                    viewModel.addHostRuleForConnection(selectedConnection, target: .direct)
                } label: {
                    Label(L10n.t("route.direct", language), systemImage: "arrow.uturn.right")
                }
                Button {
                    guard let selectedConnection else { return }
                    viewModel.addHostRuleForConnection(selectedConnection, target: .globalProxy)
                } label: {
                    Label(L10n.t("route.globalProxy", language), systemImage: "globe")
                }
                Button {
                    guard let selectedConnection else { return }
                    viewModel.addHostRuleForConnection(selectedConnection, target: .block)
                } label: {
                    Label(L10n.t("route.block", language), systemImage: "hand.raised")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(selectedConnection?.metadata.host?.isEmpty != false)

            Divider()
                .frame(height: 18)
                .padding(.horizontal, UISpacing.xs)

            Button(
                L10n.t("connections.close_all", language),
                role: .destructive
            ) {
                Task { await viewModel.closeAllConnections() }
            }
            .buttonStyle(HoverActionButtonStyle())
            .disabled(!viewModel.isConnected)
        }
        .padding(.horizontal, UISpacing.lg)
        .padding(.top, UISpacing.md)
        .padding(.bottom, UISpacing.sm)
    }

    private var logPanel: some View {
        VStack(alignment: .leading, spacing: UISpacing.xs) {
            HStack(spacing: UISpacing.sm) {
                Button {
                    if reduceMotion {
                        viewModel.logsExpanded.toggle()
                    } else {
                        withAnimation(UIMotion.fast) {
                            viewModel.logsExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: UISpacing.xs) {
                        Image(
                            systemName: viewModel.logsExpanded
                                ? "chevron.down"
                                : "chevron.right"
                        )
                            .font(.caption2.weight(.semibold))
                            .flipsForRightToLeftLayoutDirection(true)
                        Text(
                            L10n.format(
                                "connections.logs_title",
                                language,
                                String(viewModel.recentLogs.count)
                            )
                        )
                        .font(.caption.monospacedDigit().weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if viewModel.logsExpanded {
                    Button(
                        L10n.t(
                            copiedLogsRecently ? "common.copied" : "common.copy",
                            language
                        )
                    ) {
                        copyLogs()
                    }
                    .controlSize(.small)
                    .disabled(viewModel.recentLogs.isEmpty)
                }
            }

            if viewModel.logsExpanded {
                NativeLogTextView(
                    lines: viewModel.recentLogs,
                    emptyText: L10n.t("connections.logs_empty", language)
                )
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                    )
            }
        }
        .frame(height: viewModel.logsExpanded ? 165 : nil)
        .padding(.horizontal, UISpacing.lg)
        .padding(.vertical, UISpacing.sm)
    }

    private var selectedConnection: ClashConnection? {
        guard let selectedConnectionID else { return nil }
        return viewModel.connections.first(where: { $0.id == selectedConnectionID })
    }

    private var hasProcessMetadata: Bool {
        guard let metadata = selectedConnection?.metadata else { return false }
        let process = metadata.process?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let path = metadata.processPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !process.isEmpty || !path.isEmpty
    }

    private func copyLogs() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let cleaned = viewModel.recentLogs
            .map(Self.stripANSI)
            .joined(separator: "\n")
        pasteboard.setString(cleaned, forType: .string)
        copiedLogsRecently = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copiedLogsRecently = false
        }
    }

    nonisolated static func stripANSI(_ line: String) -> String {
        guard line.contains("\u{1B}") else { return line }
        var result = ""
        result.reserveCapacity(line.count)
        var i = line.startIndex
        while i < line.endIndex {
            if line[i] == "\u{1B}" {
                var j = line.index(after: i)
                if j < line.endIndex, line[j] == "[" {
                    j = line.index(after: j)
                    while j < line.endIndex {
                        let ch = line[j]
                        j = line.index(after: j)
                        if (ch >= "@" && ch <= "~") {
                            break
                        }
                    }
                    i = j
                    continue
                }
            }
            result.append(line[i])
            i = line.index(after: i)
        }
        return result
    }
}

/// Lightweight AppKit NSTextView for kernel logs — avoids SwiftUI re-layout jank on 500 lines.
@MainActor
private struct NativeLogTextView: NSViewRepresentable {
    let lines: [String]
    let emptyText: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.update(
            lines: lines,
            emptyText: emptyText,
            scrollView: scrollView
        )
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.update(
            lines: lines,
            emptyText: emptyText,
            scrollView: nsView
        )
    }

    @MainActor
    final class Coordinator {
        weak var textView: NSTextView?
        private var renderedRawLines: [String] = []
        private var renderedUTF16Counts: [Int] = []
        private var isShowingEmptyText = false
        private var lastEmptyText: String = ""

        private static let maxRenderedLines = 500
        private static let logFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        private static let normalAttributes: [NSAttributedString.Key: Any] = [
            .font: logFont,
            .foregroundColor: NSColor.labelColor,
        ]
        private static let emptyAttributes: [NSAttributedString.Key: Any] = [
            .font: logFont,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        func update(
            lines: [String],
            emptyText: String,
            scrollView: NSScrollView
        ) {
            guard let textView, let textStorage = textView.textStorage else { return }

            let cappedLines: [String] = lines.count > Self.maxRenderedLines
                ? Array(lines.suffix(Self.maxRenderedLines))
                : lines

            if cappedLines.isEmpty {
                if isShowingEmptyText && lastEmptyText == emptyText {
                    return
                }
                isShowingEmptyText = true
                lastEmptyText = emptyText
                renderedRawLines.removeAll(keepingCapacity: true)
                renderedUTF16Counts.removeAll(keepingCapacity: true)
                textStorage.setAttributedString(
                    NSAttributedString(string: emptyText, attributes: Self.emptyAttributes)
                )
                return
            }

            if !isShowingEmptyText && cappedLines == renderedRawLines {
                return
            }

            let clipBounds = scrollView.contentView.bounds
            let docHeight = textView.bounds.height
            let wasNearBottom = docHeight <= clipBounds.height + 24
                || (clipBounds.maxY >= docHeight - 30)

            // Check if we can incrementally update (pure append or ring-buffer slide)
            // instead of replacing the entire document and re-measuring all 500 lines.
            if !isShowingEmptyText,
               !renderedRawLines.isEmpty,
               let dropCount = findOverlapDropCount(old: renderedRawLines, new: cappedLines) {
                let keptCount = renderedRawLines.count - dropCount
                let appendedRaw = cappedLines[keptCount...]

                textStorage.beginEditing()
                if dropCount > 0 {
                    // Delete the first `dropCount` lines including their trailing newlines.
                    var deleteUTF16 = 0
                    for idx in 0..<dropCount {
                        deleteUTF16 += renderedUTF16Counts[idx]
                        if idx < renderedUTF16Counts.count - 1 || !appendedRaw.isEmpty {
                            deleteUTF16 += 1 // '\n'
                        }
                    }
                    let clampedDelete = min(deleteUTF16, textStorage.length)
                    if clampedDelete > 0 {
                        textStorage.deleteCharacters(in: NSRange(location: 0, length: clampedDelete))
                    }
                    renderedRawLines.removeFirst(dropCount)
                    renderedUTF16Counts.removeFirst(dropCount)
                }

                if !appendedRaw.isEmpty {
                    var chunk = ""
                    var newCounts: [Int] = []
                    newCounts.reserveCapacity(appendedRaw.count)
                    for rawLine in appendedRaw {
                        let clean = ConnectionsView.stripANSI(rawLine)
                        if !renderedRawLines.isEmpty || !newCounts.isEmpty {
                            chunk.append("\n")
                        }
                        chunk.append(clean)
                        newCounts.append(clean.utf16.count)
                    }
                    textStorage.append(
                        NSAttributedString(string: chunk, attributes: Self.normalAttributes)
                    )
                    renderedRawLines.append(contentsOf: appendedRaw)
                    renderedUTF16Counts.append(contentsOf: newCounts)
                }
                textStorage.endEditing()
            } else {
                isShowingEmptyText = false
                lastEmptyText = emptyText
                var fullText = ""
                var counts: [Int] = []
                counts.reserveCapacity(cappedLines.count)
                for (idx, rawLine) in cappedLines.enumerated() {
                    let clean = ConnectionsView.stripANSI(rawLine)
                    if idx > 0 {
                        fullText.append("\n")
                    }
                    fullText.append(clean)
                    counts.append(clean.utf16.count)
                }
                renderedRawLines = cappedLines
                renderedUTF16Counts = counts
                textStorage.setAttributedString(
                    NSAttributedString(string: fullText, attributes: Self.normalAttributes)
                )
            }

            if wasNearBottom {
                textView.scrollToEndOfDocument(nil)
            }
        }

        /// Finds the smallest `dropCount` (0..<old.count) such that `old[dropCount...]`
        /// equals the prefix of `new`. Returns `nil` if the logs were reset or unrelated.
        private func findOverlapDropCount(old: [String], new: [String]) -> Int? {
            guard !old.isEmpty, !new.isEmpty else { return nil }
            // Fast path: pure append (dropCount == 0)
            if new.count >= old.count, Array(new.prefix(old.count)) == old {
                return 0
            }
            // Sliding window path: match the first line of `new` inside `old`
            let targetFirst = new[0]
            for dropCount in 1..<old.count where old[dropCount] == targetFirst {
                let remaining = old.count - dropCount
                guard new.count >= remaining else { continue }
                var matched = true
                for offset in 1..<remaining {
                    if old[dropCount + offset] != new[offset] {
                        matched = false
                        break
                    }
                }
                if matched {
                    return dropCount
                }
            }
            return nil
        }
    }
}

@MainActor
private struct ConnectionsTableView: NSViewRepresentable {
    let connections: [ClashConnection]
    @Binding var selection: String?
    let language: AppLanguage
    let outboundNames: [String: String]
    let sortColumnKey: String?
    let sortAscending: Bool
    let onSortChange: (String?, Bool) -> Void
    let onAddProcessRule: (ClashConnection) -> Void
    let onAddDomainRule: (ClashConnection) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        let tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.rowHeight = 24
        tableView.intercellSpacing = NSSize(width: 6, height: 2)
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.headerView = NSTableHeaderView()
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator

        let contextMenu = NSMenu()
        contextMenu.delegate = context.coordinator
        tableView.menu = contextMenu

        for column in makeColumns(language: language) {
            tableView.addTableColumn(column)
        }

        scrollView.documentView = tableView
        context.coordinator.tableView = tableView
        syncSortDescriptors(on: tableView, coordinator: context.coordinator)
        tableView.reloadData()
        return scrollView
    }

    private func syncSortDescriptors(
        on tableView: NSTableView,
        coordinator: Coordinator
    ) {
        let desired: [NSSortDescriptor] = sortColumnKey.map {
            [NSSortDescriptor(key: $0, ascending: sortAscending)]
        } ?? []
        let current = tableView.sortDescriptors
        let matches = current.count == desired.count
            && zip(current, desired).allSatisfy {
                $0.key == $1.key && $0.ascending == $1.ascending
            }
        guard !matches else { return }
        coordinator.isSyncingSortDescriptors = true
        tableView.sortDescriptors = desired
        coordinator.isSyncingSortDescriptors = false
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tableView = nsView.documentView as? NSTableView else { return }
        context.coordinator.parent = self
        syncSortDescriptors(on: tableView, coordinator: context.coordinator)
        let languageChanged = context.coordinator.language != language
        if languageChanged {
            context.coordinator.language = language
            let titles = Dictionary(
                uniqueKeysWithValues: Self.columnDefinitions(language: language)
                    .map { ($0.identifier, $0.title) }
            )
            for column in tableView.tableColumns {
                if let title = titles[column.identifier] {
                    column.title = title
                }
            }
        }

        let namesChanged = context.coordinator.outboundNames != outboundNames
        if namesChanged {
            context.coordinator.outboundNames = outboundNames
        }
        let previous = context.coordinator.connections
        guard languageChanged
                || namesChanged
                || previous != connections
                || tableView.numberOfRows != connections.count else {
            return
        }

        let previousIDs = previous.map(\.id)
        let newIDs = connections.map(\.id)
        context.coordinator.connections = connections

        if previousIDs == newIDs && tableView.numberOfRows == connections.count {
            updateVisibleRows(
                in: tableView,
                previous: previous,
                current: connections,
                forceAllVisible: languageChanged || namesChanged
            )
            return
        }

        // Preserve scroll position and selection across structural row insertions/removals.
        let savedOrigin = nsView.contentView.bounds.origin
        context.coordinator.isSyncingSelection = true

        if tableView.numberOfRows == previous.count {
            let diff = newIDs.difference(from: previousIDs)
            if diff.count <= 200 {
                var removed = IndexSet()
                var inserted = IndexSet()
                for change in diff {
                    switch change {
                    case .remove(let offset, _, _):
                        removed.insert(offset)
                    case .insert(let offset, _, _):
                        inserted.insert(offset)
                    }
                }
                tableView.beginUpdates()
                if !removed.isEmpty {
                    tableView.removeRows(at: removed, withAnimation: [])
                }
                if !inserted.isEmpty {
                    tableView.insertRows(at: inserted, withAnimation: [])
                }
                tableView.endUpdates()

                let previousByID = Dictionary(
                    previous.map { ($0.id, $0) },
                    uniquingKeysWith: { _, latest in latest }
                )
                updateVisibleRowsByID(
                    in: tableView,
                    previousByID: previousByID,
                    current: connections,
                    forceAllVisible: languageChanged || namesChanged
                )
            } else {
                tableView.reloadData()
            }
        } else {
            tableView.reloadData()
        }

        if let selection,
           let row = connections.firstIndex(where: { $0.id == selection }) {
            if tableView.selectedRow != row {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else if tableView.selectedRow != -1 {
            tableView.deselectAll(nil)
        }
        if nsView.contentView.bounds.origin != savedOrigin {
            nsView.contentView.scroll(to: savedOrigin)
            nsView.reflectScrolledClipView(nsView.contentView)
        }
        context.coordinator.isSyncingSelection = false
    }

    private func updateVisibleRows(
        in tableView: NSTableView,
        previous: [ClashConnection],
        current: [ClashConnection],
        forceAllVisible: Bool
    ) {
        let visibleRange = tableView.rows(in: tableView.visibleRect)
        guard visibleRange.length > 0 else { return }
        let start = max(0, visibleRange.location)
        let end = min(current.count, visibleRange.location + visibleRange.length)
        for row in start..<end where forceAllVisible || previous[row] != current[row] {
            updateRowCells(in: tableView, row: row, connection: current[row])
        }
    }

    private func updateVisibleRowsByID(
        in tableView: NSTableView,
        previousByID: [String: ClashConnection],
        current: [ClashConnection],
        forceAllVisible: Bool
    ) {
        let visibleRange = tableView.rows(in: tableView.visibleRect)
        guard visibleRange.length > 0 else { return }
        let start = max(0, visibleRange.location)
        let end = min(current.count, visibleRange.location + visibleRange.length)
        for row in start..<end {
            let conn = current[row]
            if forceAllVisible || previousByID[conn.id] != conn {
                updateRowCells(in: tableView, row: row, connection: conn)
            }
        }
    }

    private func updateRowCells(
        in tableView: NSTableView,
        row: Int,
        connection: ClashConnection
    ) {
        guard let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) else {
            return
        }
        for colIdx in 0..<tableView.tableColumns.count {
            guard let cell = rowView.view(atColumn: colIdx) as? NSTableCellView,
                  let textField = cell.textField else {
                continue
            }
            let colID = tableView.tableColumns[colIdx].identifier
            let value = Coordinator.displayText(
                for: connection,
                column: colID,
                language: language,
                outboundNames: outboundNames
            )
            if textField.stringValue != value {
                textField.stringValue = value
            }
            let tip = Coordinator.tooltipText(
                for: connection,
                column: colID,
                outboundNames: outboundNames,
                fallback: value
            )
            if textField.toolTip != tip {
                textField.toolTip = tip
            }
        }
    }

    private static func columnDefinitions(
        language: AppLanguage
    ) -> [(identifier: NSUserInterfaceItemIdentifier, title: String, width: CGFloat, minWidth: CGFloat)] {
        [
            (
                ColumnID.process,
                L10n.t("connections.column.process", language),
                160,
                90
            ),
            (
                ColumnID.host,
                L10n.t("connections.column.host", language),
                230,
                120
            ),
            (
                ColumnID.rule,
                L10n.t("connections.column.rule", language),
                180,
                90
            ),
            (
                ColumnID.outbound,
                L10n.t("connections.column.outbound", language),
                150,
                80
            ),
            (
                ColumnID.traffic,
                L10n.t("connections.column.traffic", language),
                130,
                110
            ),
        ]
    }

    private func makeColumns(language: AppLanguage) -> [NSTableColumn] {
        Self.columnDefinitions(language: language).map {
            identifier, title, width, minWidth in
            let column = NSTableColumn(identifier: identifier)
            column.title = title
            column.width = width
            column.minWidth = minWidth
            column.resizingMask = [.autoresizingMask, .userResizingMask]
            column.sortDescriptorPrototype = NSSortDescriptor(
                key: identifier.rawValue,
                ascending: identifier != ColumnID.traffic
            )
            if identifier == ColumnID.traffic {
                column.headerCell.alignment = .right
            }
            return column
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: ConnectionsTableView
        var connections: [ClashConnection]
        var language: AppLanguage
        var outboundNames: [String: String]
        var isSyncingSelection = false
        var isSyncingSortDescriptors = false
        weak var tableView: NSTableView?
        private var contextConnection: ClashConnection?

        init(_ parent: ConnectionsTableView) {
            self.parent = parent
            self.connections = parent.connections
            self.language = parent.language
            self.outboundNames = parent.outboundNames
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView else { return }
            let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
            guard connections.indices.contains(row) else {
                contextConnection = nil
                return
            }
            let connection = connections[row]
            contextConnection = connection

            let hasProcess = !(connection.metadata.processPath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                || !(connection.metadata.process?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasHost = !(connection.metadata.host?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let copyableHost = Self.displayText(
                for: connection,
                column: ColumnID.host,
                language: language,
                outboundNames: outboundNames
            )

            let processItem = NSMenuItem(
                title: L10n.t("connections.process_rule", language),
                action: #selector(contextAddProcessRule(_:)),
                keyEquivalent: ""
            )
            processItem.target = self
            processItem.isEnabled = hasProcess
            menu.addItem(processItem)

            let domainItem = NSMenuItem(
                title: L10n.t("connections.domain_rule", language),
                action: #selector(contextAddDomainRule(_:)),
                keyEquivalent: ""
            )
            domainItem.target = self
            domainItem.isEnabled = hasHost
            menu.addItem(domainItem)

            menu.addItem(.separator())

            if copyableHost != "—" {
                let copyHostItem = NSMenuItem(
                    title: L10n.t("connections.context.copy_host", language),
                    action: #selector(contextCopyHost(_:)),
                    keyEquivalent: ""
                )
                copyHostItem.target = self
                menu.addItem(copyHostItem)
            }

            if let path = connection.metadata.processPath, !path.isEmpty {
                let copyPathItem = NSMenuItem(
                    title: L10n.t("connections.context.copy_process_path", language),
                    action: #selector(contextCopyProcessPath(_:)),
                    keyEquivalent: ""
                )
                copyPathItem.target = self
                menu.addItem(copyPathItem)
            }
        }

        @objc
        private func contextAddProcessRule(_ sender: Any?) {
            guard let connection = contextConnection else { return }
            parent.onAddProcessRule(connection)
        }

        @objc
        private func contextAddDomainRule(_ sender: Any?) {
            guard let connection = contextConnection else { return }
            parent.onAddDomainRule(connection)
        }

        @objc
        private func contextCopyHost(_ sender: Any?) {
            guard let connection = contextConnection else { return }
            let host = Self.displayText(
                for: connection,
                column: ColumnID.host,
                language: language,
                outboundNames: outboundNames
            )
            guard host != "—" else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(host, forType: .string)
        }

        @objc
        private func contextCopyProcessPath(_ sender: Any?) {
            guard let path = contextConnection?.metadata.processPath, !path.isEmpty else {
                return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(path, forType: .string)
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            connections.count
        }

        func tableView(
            _ tableView: NSTableView,
            sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
        ) {
            guard !isSyncingSortDescriptors else { return }
            if let primary = tableView.sortDescriptors.first,
               let key = primary.key {
                parent.onSortChange(key, primary.ascending)
            } else {
                parent.onSortChange(nil, false)
            }
        }

        func tableView(
            _ tableView: NSTableView,
            viewFor tableColumn: NSTableColumn?,
            row: Int
        ) -> NSView? {
            guard let tableColumn, connections.indices.contains(row) else {
                return nil
            }
            let identifier = tableColumn.identifier
            let cell: NSTableCellView
            if let reused = tableView.makeView(
                withIdentifier: identifier,
                owner: self
            ) as? NSTableCellView {
                cell = reused
            } else {
                cell = makeCell(identifier: identifier)
            }

            let connection = connections[row]
            let value = Self.displayText(
                for: connection,
                column: identifier,
                language: language,
                outboundNames: outboundNames
            )
            if let textField = cell.textField {
                if textField.stringValue != value {
                    textField.stringValue = value
                }
                let tip = Self.tooltipText(
                    for: connection,
                    column: identifier,
                    outboundNames: outboundNames,
                    fallback: value
                )
                if textField.toolTip != tip {
                    textField.toolTip = tip
                }
            }
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tableView else { return }
            let row = tableView.selectedRow
            let selectedID: String?
            if row >= 0, connections.indices.contains(row) {
                selectedID = connections[row].id
            } else {
                selectedID = nil
            }
            if parent.selection != selectedID {
                parent.selection = selectedID
            }
        }

        private func makeCell(
            identifier: NSUserInterfaceItemIdentifier
        ) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier

            let textField = NSTextField(labelWithString: "")
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.lineBreakMode = .byTruncatingTail
            textField.maximumNumberOfLines = 1
            textField.font = identifier == ColumnID.traffic
                ? NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
                : NSFont.systemFont(ofSize: 12)
            textField.alignment = identifier == ColumnID.traffic ? .right : .natural
            textField.textColor = .labelColor

            cell.addSubview(textField)
            cell.textField = textField
            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        static func tooltipText(
            for connection: ClashConnection,
            column: NSUserInterfaceItemIdentifier,
            outboundNames: [String: String],
            fallback: String
        ) -> String {
            if column == ColumnID.process,
               let path = connection.metadata.processPath, !path.isEmpty {
                return path
            }
            if column == ColumnID.rule {
                let raw = rawRuleString(for: connection)
                if !raw.isEmpty { return raw }
            }
            if column == ColumnID.outbound, !connection.chains.isEmpty {
                return connection.chains.reversed()
                    .map { outboundNames[$0] ?? $0 }
                    .joined(separator: " → ")
            }
            return fallback
        }

        static func processDisplayName(for connection: ClashConnection) -> String? {
            let metadata = connection.metadata
            let rawName: String?
            if let path = metadata.processPath, !path.isEmpty {
                rawName = URL(fileURLWithPath: path).lastPathComponent
            } else {
                rawName = metadata.process?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let rawName, !rawName.isEmpty {
                return stripTrailingUserTag(rawName)
            }
            return nil
        }

        static func processSortKey(for connection: ClashConnection) -> String {
            (processDisplayName(for: connection) ?? "").lowercased()
        }

        static func displayText(
            for connection: ClashConnection,
            column: NSUserInterfaceItemIdentifier,
            language: AppLanguage,
            outboundNames: [String: String]
        ) -> String {
            let metadata = connection.metadata

            if column == ColumnID.process {
                return processDisplayName(for: connection) ?? "—"
            }

            if column == ColumnID.host {
                let host = metadata.host?.trimmingCharacters(in: .whitespacesAndNewlines)
                let ip = metadata.destinationIP?.trimmingCharacters(in: .whitespacesAndNewlines)
                let port = metadata.destinationPort?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let host, !host.isEmpty {
                    if let port, !port.isEmpty {
                        return "\(host):\(port)"
                    }
                    return host
                }
                if let ip, !ip.isEmpty {
                    if let port, !port.isEmpty {
                        return "\(ip):\(port)"
                    }
                    return ip
                }
                return "—"
            }

            if column == ColumnID.rule {
                return humanRuleText(for: connection, language: language)
            }

            if column == ColumnID.outbound {
                if let leaf = connection.chains.first, !leaf.isEmpty {
                    return outboundNames[leaf] ?? leaf
                }
                if let specialProxy = metadata.specialProxy, !specialProxy.isEmpty {
                    return outboundNames[specialProxy] ?? specialProxy
                }
                return "—"
            }

            return "↑ \(UIFormat.bytes(connection.upload)) / ↓ \(UIFormat.bytes(connection.download))"
        }

        private static func stripTrailingUserTag(_ name: String) -> String {
            // sing-box appends " (username)" to processPath/process on macOS
            if let open = name.range(of: " (", options: .backwards), name.hasSuffix(")") {
                let prefix = String(name[..<open.lowerBound])
                if !prefix.isEmpty { return prefix }
            }
            return name
        }

        private static func rawRuleString(for connection: ClashConnection) -> String {
            let rule = connection.rule?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? connection.metadata.specialRules?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? ""
            let payload = connection.rulePayload?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rule.isEmpty, !payload.isEmpty {
                return "\(rule): \(payload)"
            }
            return rule
        }

        private static func humanRuleText(
            for connection: ClashConnection,
            language: AppLanguage
        ) -> String {
            var raw = rawRuleString(for: connection)
            if raw.isEmpty || raw.lowercased() == "final" {
                return L10n.t("connections.rule.default", language)
            }

            // Strip trailing sing-box action (" => route(...)" / " => reject")
            if let arrow = raw.range(of: " => ") {
                raw = String(raw[..<arrow.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if raw.isEmpty || raw.lowercased() == "final" {
                return L10n.t("connections.rule.default", language)
            }

            // Friendly formatting for sing-box matcher tokens
            if raw.contains("ip_is_private=true") {
                return L10n.t("connections.rule.lan", language)
            }

            if let range = raw.range(of: "rule_set=") {
                let value = extractRuleValue(from: String(raw[range.upperBound...]))
                let tags = value
                    .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    .split(whereSeparator: { $0 == " " || $0 == "," })
                    .map(String.init)
                if !tags.isEmpty {
                    let labels = tags.map { tag in
                        L10n.ruleSetDisplayName(tag: tag, fallback: tag, language: language)
                    }
                    return labels.joined(separator: ", ")
                }
            }

            if let range = raw.range(of: "process_path_regex=") {
                let value = extractRuleValue(from: String(raw[range.upperBound...]))
                let cleaned = value
                    .trimmingCharacters(in: CharacterSet(charactersIn: "[]^/"))
                    .replacingOccurrences(of: "\\.", with: ".")
                if let appRange = cleaned.range(of: ".app") {
                    let beforeApp = String(cleaned[..<appRange.lowerBound])
                    let appName = URL(fileURLWithPath: beforeApp).lastPathComponent
                    if !appName.isEmpty {
                        return L10n.format("connections.rule.app", language, appName)
                    }
                }
                let base = URL(fileURLWithPath: cleaned).lastPathComponent
                return L10n.format("connections.rule.app", language, base.isEmpty ? cleaned : base)
            }

            if let range = raw.range(of: "process_path=") {
                let value = extractRuleValue(from: String(raw[range.upperBound...]))
                let firstPath = value
                    .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    .split(separator: " ")
                    .first
                    .map(String.init) ?? value
                let base = URL(fileURLWithPath: firstPath).lastPathComponent
                return L10n.format("connections.rule.app", language, base.isEmpty ? firstPath : base)
            }

            if let range = raw.range(of: "process_name=") {
                let value = extractRuleValue(from: String(raw[range.upperBound...]))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                return L10n.format("connections.rule.process", language, value)
            }

            for prefix in ["domain_suffix=", "domain=", "domain_keyword=", "domain_regex="] {
                if let range = raw.range(of: prefix) {
                    let value = extractRuleValue(from: String(raw[range.upperBound...]))
                        .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    let formatted = value
                        .replacingOccurrences(of: "xn--p1ai", with: "рф")
                        .split(whereSeparator: { $0 == " " || $0 == "," })
                        .map { prefix == "domain_suffix=" && !$0.hasPrefix(".") ? ".\($0)" : String($0) }
                        .joined(separator: ", ")
                    return L10n.format("connections.rule.domain", language, formatted)
                }
            }

            if let range = raw.range(of: "ip_cidr=") {
                let value = extractRuleValue(from: String(raw[range.upperBound...]))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                return L10n.format("connections.rule.ip", language, value)
            }

            return raw
        }

        private static func extractRuleValue(from tail: String) -> String {
            let trimmed = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
                return String(trimmed[...close])
            }
            if let space = trimmed.firstIndex(where: { $0.isWhitespace }) {
                return String(trimmed[..<space])
            }
            return trimmed
        }
    }

    private enum ColumnID {
        static let process = NSUserInterfaceItemIdentifier("process")
        static let host = NSUserInterfaceItemIdentifier("host")
        static let rule = NSUserInterfaceItemIdentifier("rule")
        static let outbound = NSUserInterfaceItemIdentifier("outbound")
        static let traffic = NSUserInterfaceItemIdentifier("traffic")
    }
}
