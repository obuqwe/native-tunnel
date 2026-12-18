import AppKit
import SwiftUI
import VPNCore

@MainActor
struct ExternalImportSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var previews: [ExternalImportPreview] = []
    @State private var selectedPreviewID: UUID?
    @State private var selectionsByPreviewID: [UUID: ExternalImportSelection] = [:]
    @State private var isScanning = false
    @State private var scanTask: Task<Void, Never>?
    @State private var scanGeneration: UInt64 = 0

    private var language: AppLanguage {
        viewModel.language
    }

    private var activePreview: ExternalImportPreview? {
        if let id = selectedPreviewID,
           let match = previews.first(where: { $0.id == id })
        {
            return match
        }
        return previews.first
    }

    private var activeSelection: ExternalImportSelection {
        guard let preview = activePreview else { return ExternalImportSelection() }
        return selectionsByPreviewID[preview.id] ?? preview.defaultSelection()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 660, idealWidth: 700, minHeight: 500, idealHeight: 560)
        .onAppear {
            runAutoScan()
        }
        .onDisappear {
            scanTask?.cancel()
            scanTask = nil
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                Text(L10n.t("import.external.title", language))
                    .font(.headline)
                Spacer()
                Button {
                    runAutoScan()
                } label: {
                    Label(L10n.t("import.external.rescan", language), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(isScanning)

                Button {
                    chooseFileOrFolder()
                } label: {
                    Label(L10n.t("import.external.choose_file", language), systemImage: "folder.badge.plus")
                }
                .controlSize(.small)
            }

            Text(L10n.t("import.external.subtitle", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(UISpacing.lg)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isScanning {
            VStack(spacing: 10) {
                ProgressView()
                Text(L10n.t("import.external.scanning", language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if previews.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text(L10n.t("import.external.empty_title", language))
                    .font(.headline)
                Text(L10n.t("import.external.empty_description", language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                Button {
                    chooseFileOrFolder()
                } label: {
                    Label(L10n.t("import.external.choose_file", language), systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(UISpacing.xl)
        } else {
            VStack(spacing: 0) {
                if previews.count > 1 {
                    sourceTabs
                    Divider()
                }
                if let preview = activePreview {
                    previewChecklist(for: preview)
                }
            }
        }
    }

    private var sourceTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(previews) { preview in
                    let isSelected = preview.id == activePreview?.id
                    Button {
                        selectedPreviewID = preview.id
                    } label: {
                        HStack(spacing: 6) {
                            Text(preview.sourceName)
                                .font(.callout.weight(isSelected ? .semibold : .regular))
                            Text("\(preview.totalItemsCount)")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(
                                        isSelected
                                            ? Color.white.opacity(0.22)
                                            : Color.secondary.opacity(0.14)
                                    )
                                )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.1))
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, UISpacing.lg)
            .padding(.vertical, 10)
        }
    }

    private func previewChecklist(for preview: ExternalImportPreview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: UISpacing.md) {
                HStack(spacing: 6) {
                    Text(preview.sourceName)
                        .font(.subheadline.weight(.semibold))
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(preview.sourcePath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if !preview.subscriptions.isEmpty {
                    sectionCard(
                        title: L10n.t("import.external.section.subscriptions", language),
                        count: preview.subscriptions.count,
                        selectedCount: activeSelection.subscriptionIDs.count,
                        onToggleAll: { toggleSubscriptions(for: preview) }
                    ) {
                        ForEach(preview.subscriptions) { sub in
                            Toggle(isOn: subscriptionBinding(sub.id, previewID: preview.id)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sub.name)
                                        .font(.callout.weight(.medium))
                                    Text(sub.url)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }

                if !preview.nodes.isEmpty {
                    sectionCard(
                        title: L10n.t("import.external.section.nodes", language),
                        count: preview.nodes.count,
                        selectedCount: activeSelection.nodeIDs.count,
                        onToggleAll: { toggleNodes(for: preview) }
                    ) {
                        ForEach(preview.nodes) { item in
                            Toggle(isOn: nodeBinding(item.id, previewID: preview.id)) {
                                HStack(spacing: 6) {
                                    Text(item.node.name)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Text(item.node.proto.rawValue.uppercased())
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                    Spacer()
                                    Text("\(item.node.server):\(item.node.port)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }

                if !preview.hostRules.isEmpty {
                    sectionCard(
                        title: L10n.t("import.external.section.host_rules", language),
                        count: preview.hostRules.count,
                        selectedCount: activeSelection.hostRuleIDs.count,
                        onToggleAll: { toggleHostRules(for: preview) }
                    ) {
                        ForEach(preview.hostRules) { item in
                            Toggle(isOn: hostRuleBinding(item.id, previewID: preview.id)) {
                                HStack(spacing: 6) {
                                    Text(item.rule.values.joined(separator: ", "))
                                        .font(.callout.monospaced())
                                        .lineLimit(1)
                                    Text(item.rule.matchKind.rawValue)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    targetBadge(item.rule.target)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }

                if !preview.appRules.isEmpty {
                    sectionCard(
                        title: L10n.t("import.external.section.app_rules", language),
                        count: preview.appRules.count,
                        selectedCount: activeSelection.appRuleIDs.count,
                        onToggleAll: { toggleAppRules(for: preview) }
                    ) {
                        ForEach(preview.appRules) { item in
                            Toggle(isOn: appRuleBinding(item.id, previewID: preview.id)) {
                                HStack(spacing: 6) {
                                    Text(item.rule.displayName)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Spacer()
                                    targetBadge(item.rule.target)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
            }
            .padding(UISpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        count: Int,
        selectedCount: Int,
        onToggleAll: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text("\(selectedCount)/\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(
                    selectedCount == count
                        ? L10n.t("import.external.deselect_all", language)
                        : L10n.t("import.external.select_all", language),
                    action: onToggleAll
                )
                .buttonStyle(.link)
                .font(.caption)
            }

            LazyVStack(alignment: .leading, spacing: 6) {
                content()
            }
        }
        .padding(UISpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
    }

    private func targetBadge(_ target: RouteTarget) -> some View {
        let color: Color = {
            switch target {
            case .direct: return .green
            case .block: return .red
            default: return .accentColor
            }
        }()
        return Text(viewModel.targetSummary(target))
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if let preview = activePreview {
                Button(L10n.t("import.external.select_all", language)) {
                    selectionsByPreviewID[preview.id] = preview.defaultSelection()
                }
                .controlSize(.small)
                Button(L10n.t("import.external.deselect_all", language)) {
                    selectionsByPreviewID[preview.id] = ExternalImportSelection()
                }
                .controlSize(.small)
            }

            Spacer()

            Button(L10n.t("common.cancel", language)) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button(
                L10n.format(
                    "import.external.apply_button",
                    language,
                    String(activeSelection.selectedCount)
                )
            ) {
                guard let preview = activePreview else { return }
                _ = viewModel.applyExternalImport(
                    preview: preview,
                    selection: activeSelection
                )
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(activePreview == nil || activeSelection.selectedCount == 0)
        }
        .padding(UISpacing.lg)
    }

    // MARK: Actions

    private func runAutoScan() {
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        previews = []
        selectedPreviewID = nil
        selectionsByPreviewID = [:]
        isScanning = true
        let worker = Task.detached(priority: .userInitiated) {
            ExternalConfigImporter.scanInstalledApps()
        }
        scanTask = Task { @MainActor in
            let found = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, scanGeneration == generation else {
                return
            }

            var selections: [UUID: ExternalImportSelection] = [:]
            for item in found {
                selections[item.id] = item.defaultSelection()
            }
            previews = found
            selectionsByPreviewID = selections
            selectedPreviewID = found.first?.id
            isScanning = false
            scanTask = nil
        }
    }

    private func chooseFileOrFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("import.external.choose_file", language)

        guard panel.runModal() == .OK, let url = panel.url else { return }
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        isScanning = true
        let worker = Task.detached(priority: .userInitiated) {
            ExternalConfigImporter.importFromURL(url)
        }
        scanTask = Task { @MainActor in
            let imported = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, scanGeneration == generation else {
                return
            }

            isScanning = false
            if !imported.isEmpty {
                previews.insert(imported, at: 0)
                selectionsByPreviewID[imported.id] = imported.defaultSelection()
                selectedPreviewID = imported.id
            }
            scanTask = nil
        }
    }

    // MARK: Selection Bindings

    private func subscriptionBinding(_ id: UUID, previewID: UUID) -> Binding<Bool> {
        Binding(
            get: { selectionsByPreviewID[previewID]?.subscriptionIDs.contains(id) ?? false },
            set: { isOn in
                var sel = selectionsByPreviewID[previewID] ?? ExternalImportSelection()
                if isOn { sel.subscriptionIDs.insert(id) } else { sel.subscriptionIDs.remove(id) }
                selectionsByPreviewID[previewID] = sel
            }
        )
    }

    private func nodeBinding(_ id: UUID, previewID: UUID) -> Binding<Bool> {
        Binding(
            get: { selectionsByPreviewID[previewID]?.nodeIDs.contains(id) ?? false },
            set: { isOn in
                var sel = selectionsByPreviewID[previewID] ?? ExternalImportSelection()
                if isOn { sel.nodeIDs.insert(id) } else { sel.nodeIDs.remove(id) }
                selectionsByPreviewID[previewID] = sel
            }
        )
    }

    private func hostRuleBinding(_ id: UUID, previewID: UUID) -> Binding<Bool> {
        Binding(
            get: { selectionsByPreviewID[previewID]?.hostRuleIDs.contains(id) ?? false },
            set: { isOn in
                var sel = selectionsByPreviewID[previewID] ?? ExternalImportSelection()
                if isOn { sel.hostRuleIDs.insert(id) } else { sel.hostRuleIDs.remove(id) }
                selectionsByPreviewID[previewID] = sel
            }
        )
    }

    private func appRuleBinding(_ id: UUID, previewID: UUID) -> Binding<Bool> {
        Binding(
            get: { selectionsByPreviewID[previewID]?.appRuleIDs.contains(id) ?? false },
            set: { isOn in
                var sel = selectionsByPreviewID[previewID] ?? ExternalImportSelection()
                if isOn { sel.appRuleIDs.insert(id) } else { sel.appRuleIDs.remove(id) }
                selectionsByPreviewID[previewID] = sel
            }
        )
    }

    private func toggleSubscriptions(for preview: ExternalImportPreview) {
        var sel = selectionsByPreviewID[preview.id] ?? ExternalImportSelection()
        if sel.subscriptionIDs.count == preview.subscriptions.count {
            sel.subscriptionIDs.removeAll()
        } else {
            sel.subscriptionIDs = Set(preview.subscriptions.map(\.id))
        }
        selectionsByPreviewID[preview.id] = sel
    }

    private func toggleNodes(for preview: ExternalImportPreview) {
        var sel = selectionsByPreviewID[preview.id] ?? ExternalImportSelection()
        if sel.nodeIDs.count == preview.nodes.count {
            sel.nodeIDs.removeAll()
        } else {
            sel.nodeIDs = Set(preview.nodes.map(\.id))
        }
        selectionsByPreviewID[preview.id] = sel
    }

    private func toggleHostRules(for preview: ExternalImportPreview) {
        var sel = selectionsByPreviewID[preview.id] ?? ExternalImportSelection()
        if sel.hostRuleIDs.count == preview.hostRules.count {
            sel.hostRuleIDs.removeAll()
        } else {
            sel.hostRuleIDs = Set(preview.hostRules.map(\.id))
        }
        selectionsByPreviewID[preview.id] = sel
    }

    private func toggleAppRules(for preview: ExternalImportPreview) {
        var sel = selectionsByPreviewID[preview.id] ?? ExternalImportSelection()
        if sel.appRuleIDs.count == preview.appRules.count {
            sel.appRuleIDs.removeAll()
        } else {
            sel.appRuleIDs = Set(preview.appRules.map(\.id))
        }
        selectionsByPreviewID[preview.id] = sel
    }
}
