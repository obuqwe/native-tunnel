import AppKit
import SwiftUI
import VPNCore

@MainActor
struct AppsRoutingView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @StateObject private var discovery: AppDiscovery

    @State private var showingAppPicker = false
    @State private var showingPresetPicker = false
    @State private var showingProcessName = false
    @State private var isDropTargeted = false

    init() {
        _discovery = StateObject(wrappedValue: AppDiscovery.shared)
    }

    private var language: AppLanguage {
        viewModel.language
    }

    private var isAppCreationSheetPresented: Bool {
        showingAppPicker || showingPresetPicker || showingProcessName
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.t("tab.apps", language))
                    .font(.title2.weight(.semibold))
                Text("\(viewModel.config.appRules.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())

                Spacer()

                Button(L10n.t("apps.pick", language)) {
                    showingAppPicker = true
                }
                .buttonStyle(HoverActionButtonStyle(prominent: true))

                Menu(L10n.t("apps.more_options", language)) {
                    Button(L10n.t("apps.preset", language)) {
                        showingPresetPicker = true
                    }
                    Button(L10n.t("apps.binary", language)) {
                        viewModel.chooseBinaryAppRule()
                    }
                    Button(L10n.t("apps.path", language)) {
                        showingProcessName = true
                    }
                }
                .fixedSize()
            }
            .padding(UISpacing.lg)

            ViewStatusBanner()

            if viewModel.config.appRules.isEmpty {
                VStack(spacing: UISpacing.md) {
                    Image(systemName: "app.badge")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text(L10n.t("apps.empty_title", language))
                        .font(.headline)
                    Text(L10n.t("apps.empty_description", language))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    HStack(spacing: UISpacing.sm) {
                        Button(L10n.t("apps.pick", language)) {
                            showingAppPicker = true
                        }
                        .buttonStyle(.borderedProminent)
                        Button(L10n.t("apps.path", language)) {
                            showingProcessName = true
                        }
                    }
                    .padding(.top, UISpacing.xs)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(UISpacing.xl)
            } else {
                ScrollView {
                    LazyVStack(spacing: UISpacing.sm) {
                        ForEach(viewModel.config.appRules) { rule in
                            AppRuleRow(ruleID: rule.id)
                        }
                    }
                    .padding(.horizontal, UISpacing.lg)
                    .padding(.vertical, UISpacing.md)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleDrop(urls)
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.14)) {
                isDropTargeted = targeted
            }
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(
                                    Color.accentColor,
                                    style: StrokeStyle(
                                        lineWidth: 2.5,
                                        dash: [8, 5]
                                    )
                                )
                        )
                        .padding(6)

                    VStack(spacing: UISpacing.sm) {
                        Image(systemName: "arrow.down.app.fill")
                            .font(.system(size: 28, weight: .semibold))
                        Text(L10n.t("apps.drop.overlay", language))
                            .font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, UISpacing.xl)
                    .padding(.vertical, UISpacing.md)
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.14), value: isDropTargeted)
        .onChange(of: isAppCreationSheetPresented) { _, presented in
            viewModel.setAppCreationSheetPresented(presented)
        }
        .sheet(isPresented: $showingAppPicker) {
            InstalledAppPickerSheet(discovery: discovery)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showingPresetPicker) {
            SystemPresetPickerSheet()
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showingProcessName) {
            ProcessNameSheet()
                .environmentObject(viewModel)
        }
        .sheet(
            item: $viewModel.relatedProcessesPrompt,
            onDismiss: {
                viewModel.presentNextRelatedProcessesPrompt()
            }
        ) { prompt in
            RelatedProcessesSheet(prompt: prompt)
                .environmentObject(viewModel)
        }
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return false }

        var handled = false
        for url in fileURLs {
            if viewModel.addDroppedAppRule(from: url) != nil {
                handled = true
            }
        }
        return handled
    }
}

@MainActor
private struct AppRuleRow: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let ruleID: UUID

    @State private var domainsText = ""
    @State private var extraPathsExpanded = true
    @FocusState private var isDomainsFocused: Bool

    private var language: AppLanguage {
        viewModel.language
    }

    private var isScanningHelpers: Bool {
        viewModel.relatedProcessScanRuleIDs.contains(ruleID)
    }

    var body: some View {
        if let rule = viewModel.appRule(withID: ruleID) {
            HStack(alignment: .top, spacing: UISpacing.md) {
                Toggle("", isOn: enabledBinding)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .padding(.top, 6)
                    .accessibilityLabel(
                        L10n.t(
                            rule.enabled
                                ? "rules.enabled_on"
                                : "rules.enabled_off",
                            language
                        )
                    )
                    .help(
                        L10n.t(
                            rule.enabled
                                ? "rules.enabled_on"
                                : "rules.enabled_off",
                            language
                        )
                    )

                AppIconView(path: rule.iconPath, bundleID: rule.bundleID)

                VStack(alignment: .leading, spacing: UISpacing.xs) {
                    HStack(spacing: 6) {
                        Text(displayName(for: rule))
                            .font(.callout.weight(.semibold))
                        if let bundleID = rule.bundleID, !bundleID.isEmpty {
                            Text(bundleID)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    let matchTypeTitle = L10n.appMatchTypeName(
                        rule.matchType,
                        language
                    )
                    Text(matchTypeTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(matchTypeTitle)

                    if case .systemPreset(let preset) = rule.matchType {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(
                                L10n.systemAppPresetWarning(preset, language)
                            )
                        }
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, UISpacing.sm)
                        .padding(.vertical, UISpacing.xs)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }

                    HStack(spacing: UISpacing.sm) {
                        TextField(
                            L10n.t(
                                "apps.domain_filter_placeholder",
                                language
                            ),
                            text: $domainsText
                        )
                        .focused($isDomainsFocused)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(maxWidth: 340)

                        if case .bundlePrefix = rule.matchType {
                            helperScanButton
                        }
                    }
                    .padding(.top, 2)

                    if !rule.effectiveExtraProcessPaths.isEmpty {
                        extraProcessPathsSection(
                            paths: rule.effectiveExtraProcessPaths
                        )
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: UISpacing.sm)

                RouteTargetPicker(target: targetBinding)
                    .frame(width: 280, alignment: .leading)

                HoverTrashButton(
                    size: 28,
                    help: L10n.t("common.delete", language)
                ) {
                    viewModel.removeAppRule(id: ruleID)
                }
                .padding(.leading, UISpacing.xs)
            }
            .padding(UISpacing.md)
            .opacity(rule.enabled ? 1 : 0.62)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
            .onAppear {
                domainsText = rule.domainSuffixes.joined(separator: ", ")
            }
            .onChange(of: rule.domainSuffixes) { _, newValue in
                if parseDomains(domainsText) != newValue {
                    viewModel.pendingAppRuleDomainsTasks.removeValue(forKey: ruleID)?.cancel()
                    viewModel.pendingAppRuleDomains.removeValue(forKey: ruleID)
                    domainsText = newValue.joined(separator: ", ")
                }
            }
            .onChange(of: domainsText) { _, newValue in
                guard parseDomains(newValue) != rule.domainSuffixes else {
                    viewModel.pendingAppRuleDomainsTasks.removeValue(forKey: ruleID)?.cancel()
                    viewModel.pendingAppRuleDomains.removeValue(forKey: ruleID)
                    return
                }
                scheduleDomainsSave(newValue)
            }
            .onChange(of: isDomainsFocused) { _, focused in
                if !focused {
                    commitDomainsNow(domainsText)
                }
            }
            .onDisappear {
                commitDomainsNow(domainsText)
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.appRule(withID: ruleID)?.enabled ?? false },
            set: { newValue in
                viewModel.mutateAppRule(id: ruleID) { $0.enabled = newValue }
            }
        )
    }

    private var targetBinding: Binding<RouteTarget> {
        Binding(
            get: { viewModel.appRule(withID: ruleID)?.target ?? .direct },
            set: { newValue in
                viewModel.mutateAppRule(id: ruleID) { $0.target = newValue }
            }
        )
    }

    private var helperScanButton: some View {
        Button {
            viewModel.scanRelatedProcesses(
                for: ruleID,
                announceIfEmpty: true
            )
        } label: {
            HStack(spacing: 4) {
                if isScanningHelpers {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "magnifyingglass")
                }
                Text(
                    L10n.t(
                        isScanningHelpers
                            ? "apps.scanning_helpers"
                            : "apps.scan_helpers",
                        language
                    )
                )
                .lineLimit(1)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(isScanningHelpers)
        .help(L10n.t("apps.scan_helpers_help", language))
    }

    @ViewBuilder
    private func extraProcessPathsSection(paths: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    extraPathsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(
                        systemName: extraPathsExpanded
                            ? "chevron.down"
                            : "chevron.right"
                    )
                    .font(.system(size: 8, weight: .bold))
                    Image(systemName: "gearshape.2")
                        .font(.system(size: 10))
                    Text(
                        L10n.format(
                            "apps.extra_paths_count",
                            language,
                            String(paths.count)
                        )
                    )
                    .font(.caption.weight(.medium))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if extraPathsExpanded {
                HelperChipFlowLayout(spacing: 5) {
                    ForEach(Array(paths.enumerated()), id: \.offset) { item in
                        helperChip(for: item.element)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func helperChip(for path: String) -> some View {
        HStack(spacing: 4) {
            Image(
                systemName: path.lowercased().hasSuffix(".app")
                    ? "shippingbox.fill"
                    : "gearshape.fill"
            )
            .font(.system(size: 9))
            .foregroundStyle(Color.accentColor)

            Text(helperDisplayName(for: path))
                .font(.caption2.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160, alignment: .leading)

            Button {
                viewModel.removeExtraProcessPath(path, from: ruleID)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.format("apps.remove_extra_path", language, path))
        }
        .padding(.leading, 7)
        .padding(.trailing, 3)
        .padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.10), in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.accentColor.opacity(0.22), lineWidth: 1)
        )
        .help(path)
    }

    private func helperDisplayName(for path: String) -> String {
        let lastComponent = URL(fileURLWithPath: path).lastPathComponent
        if lastComponent.lowercased().hasSuffix(".app") {
            return String(lastComponent.dropLast(4))
        }
        return lastComponent.isEmpty ? path : lastComponent
    }

    private func displayName(for rule: AppRule) -> String {
        if case .systemPreset(let preset) = rule.matchType {
            return L10n.systemAppPresetName(preset, language)
        }
        return rule.displayName
    }

    private func scheduleDomainsSave(_ raw: String) {
        viewModel.scheduleAppRuleDomainsUpdate(ruleID: ruleID, domains: parseDomains(raw))
    }

    private func commitDomainsNow(_ raw: String) {
        viewModel.scheduleAppRuleDomainsUpdate(ruleID: ruleID, domains: parseDomains(raw))
        viewModel.commitPendingAppRuleDomains(ruleID: ruleID, reload: true)
    }

    private func parseDomains(_ raw: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let separators = CharacterSet(charactersIn: ",;\n")
        for component in raw.components(separatedBy: separators) {
            let domain = component.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !domain.isEmpty, seen.insert(domain.lowercased()).inserted else {
                continue
            }
            result.append(domain)
        }
        return result
    }
}

private struct HelperChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widestRow = max(widestRow, x - spacing)
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        widestRow = max(widestRow, max(0, x - spacing))
        let height = subviews.isEmpty ? 0 : y + rowHeight
        return CGSize(width: proposal.width ?? widestRow, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

@MainActor
private struct RelatedProcessesSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    let prompt: RelatedProcessesPrompt

    @State private var selectedIDs: Set<String>

    init(prompt: RelatedProcessesPrompt) {
        self.prompt = prompt
        _selectedIDs = State(initialValue: Set(prompt.candidates.map(\.id)))
    }

    private var language: AppLanguage {
        viewModel.language
    }

    private var allSelected: Bool {
        !prompt.candidates.isEmpty
            && selectedIDs.count == prompt.candidates.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: UISpacing.md) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        L10n.format(
                            "apps.related.title",
                            language,
                            prompt.appName
                        )
                    )
                    .font(.headline)

                    Text(
                        L10n.format(
                            "apps.related.description",
                            language,
                            prompt.appName
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: UISpacing.sm)

                Button(
                    L10n.t(
                        allSelected
                            ? "apps.related.clear_selection"
                            : "apps.related.select_all",
                        language
                    )
                ) {
                    if allSelected {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(prompt.candidates.map(\.id))
                    }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .fixedSize()
            }

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(prompt.candidates) { candidate in
                        candidateRow(candidate)
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 320)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )

            HStack(spacing: 10) {
                Text(
                    L10n.format(
                        "apps.related.selected_count",
                        language,
                        String(selectedIDs.count)
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer()

                Button(L10n.t("apps.related.skip", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(
                    L10n.format(
                        "apps.related.add_selected",
                        language,
                        String(selectedIDs.count)
                    )
                ) {
                    let selectedPaths = prompt.candidates
                        .filter { selectedIDs.contains($0.id) }
                        .map(\.path)
                    viewModel.addRelatedProcesses(
                        selectedPaths,
                        to: prompt.ruleID
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(UISpacing.lg)
        .frame(width: 660, height: 480)
    }

    private func candidateRow(
        _ candidate: RelatedProcessCandidate
    ) -> some View {
        let isSelected = selectedIDs.contains(candidate.id)
        return Button {
            if isSelected {
                selectedIDs.remove(candidate.id)
            } else {
                selectedIDs.insert(candidate.id)
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(
                    systemName: isSelected
                        ? "checkmark.square.fill"
                        : "square"
                )
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(
                    isSelected ? Color.accentColor : Color.secondary
                )
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(candidate.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        sourceBadge(candidate.source)

                        if !candidate.detail.isEmpty {
                            Text(candidate.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Text(candidate.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.07)
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(candidate.path)
    }

    private func sourceBadge(
        _ source: RelatedProcessCandidate.Source
    ) -> some View {
        let color = sourceColor(source)
        return Text(L10n.relatedProcessSourceName(source, language))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }

    private func sourceColor(
        _ source: RelatedProcessCandidate.Source
    ) -> Color {
        switch source {
        case .launchAgent:
            return .blue
        case .launchDaemon:
            return .indigo
        case .privilegedHelper:
            return .orange
        case .appData:
            return .teal
        case .runningChild:
            return .green
        }
    }
}

@MainActor
private struct InstalledAppPickerSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var discovery: AppDiscovery

    @State private var searchText = ""
    @State private var runningOnly = false
    @FocusState private var isSearchFocused: Bool

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("apps.picker.title", language))
                    .font(.headline)
                Spacer()
                if discovery.isScanning {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            HStack(spacing: 10) {
                TextField(
                    L10n.t("apps.picker.search", language),
                    text: $searchText
                )
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearchFocused)
                Toggle(
                    L10n.t("apps.picker.running_only", language),
                    isOn: $runningOnly
                )
                    .toggleStyle(.checkbox)
            }

            List(filteredApps) { app in
                Button {
                    viewModel.addAppRule(for: app)
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        AppIconView(
                            path: app.iconLookupPath,
                            bundleID: app.bundleID
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                                .font(.callout)
                            Text(appDetail(app))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if isAlreadyAdded(app) {
                            Text(L10n.t("apps.picker.added", language))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        if app.isRunning {
                            Text(L10n.t("apps.picker.running", language))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
            )

            HStack {
                Text(
                    L10n.format(
                        "apps.picker.found",
                        language,
                        String(filteredApps.count)
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("common.cancel", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 640, height: 520)
        .task(id: language) {
            isSearchFocused = true
            await discovery.refresh(language: language)
        }
        .onDisappear {
            discovery.clear()
        }
    }

    private func isAlreadyAdded(_ app: DiscoveredApp) -> Bool {
        viewModel.config.appRules.contains { rule in
            if let bundleID = app.bundleID, !bundleID.isEmpty, rule.bundleID == bundleID {
                return true
            }
            switch rule.matchType {
            case .bundlePrefix(let path):
                return app.bundlePath == path
            case .exactPath(let path):
                return app.executablePath == path
            case .processName(let name):
                return name.caseInsensitiveCompare(app.name) == .orderedSame
            case .systemPreset:
                return false
            }
        }
    }

    private var filteredApps: [DiscoveredApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return discovery.apps.filter { app in
            if runningOnly, !app.isRunning { return false }
            guard !query.isEmpty else { return true }
            if app.name.lowercased().contains(query) { return true }
            if let bundleID = app.bundleID?.lowercased(), bundleID.contains(query) {
                return true
            }
            if let path = app.bundlePath?.lowercased(), path.contains(query) {
                return true
            }
            if let executable = app.executablePath?.lowercased(), executable.contains(query) {
                return true
            }
            return false
        }
    }

    private func appDetail(_ app: DiscoveredApp) -> String {
        var parts: [String] = []
        if let bundleID = app.bundleID, !bundleID.isEmpty {
            parts.append(bundleID)
        }
        if let path = app.bundlePath ?? app.executablePath {
            parts.append(path)
        }
        return parts.joined(separator: " • ")
    }
}

@MainActor
private struct SystemPresetPickerSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var preset: SystemAppPreset = .safariWebKit

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("apps.preset_sheet.title", language))
                .font(.headline)

            Picker(
                L10n.t("apps.preset_sheet.picker", language),
                selection: presetBinding
            ) {
                ForEach(SystemAppPreset.allCases, id: \.rawValue) { item in
                    Text(L10n.systemAppPresetName(item, language))
                        .tag(item.rawValue)
                }
            }

            HStack(alignment: .top, spacing: UISpacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(L10n.systemAppPresetWarning(preset, language))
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

            HStack {
                Spacer()
                Button(L10n.t("common.cancel", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.t("apps.preset_sheet.add", language)) {
                    viewModel.addSystemPresetRule(preset)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 540)
    }

    private var presetBinding: Binding<String> {
        Binding(
            get: { preset.rawValue },
            set: { rawValue in
                if let newPreset = SystemAppPreset(rawValue: rawValue) {
                    preset = newPreset
                }
            }
        )
    }
}

@MainActor
private struct ProcessNameSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var processInput = ""
    @State private var target: RouteTarget = .direct
    @FocusState private var isInputFocused: Bool

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("apps.process_sheet.title", language))
                .font(.headline)
            Text(L10n.t("apps.process_sheet.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField(
                    L10n.t("apps.process_sheet.placeholder", language),
                    text: $processInput
                )
                    .textFieldStyle(.roundedBorder)
                    .focused($isInputFocused)
                    .onSubmit(addRule)
                Button(L10n.t("apps.process_sheet.paste", language)) {
                    if let clip = NSPasteboard.general.string(forType: .string) {
                        processInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }

            HStack {
                Text(L10n.t("apps.process_sheet.route", language))
                    .font(.callout)
                RouteTargetPicker(target: $target)
            }

            HStack {
                Spacer()
                Button(L10n.t("common.cancel", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.t("common.add", language)) {
                    addRule()
                }
                .disabled(processInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(UISpacing.lg)
        .frame(width: 500)
        .onAppear {
            isInputFocused = true
        }
    }

    private func addRule() {
        let trimmed = processInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.addProcessNameRule(trimmed, target: target)
        dismiss()
    }
}
