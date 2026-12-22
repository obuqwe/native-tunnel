import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import VPNCore

private enum RuleDragKind: String, Sendable {
    case hostRule
    case ruleSet
}

private struct RuleDragPayload: Sendable {
    private static let prefix = "nativevpn-drag:"

    let kind: RuleDragKind
    let id: UUID

    var encoded: String {
        "\(Self.prefix)\(kind.rawValue):\(id.uuidString)"
    }

    static func decode(from strings: [String]) -> RuleDragPayload? {
        for raw in strings {
            guard raw.hasPrefix(prefix) else { continue }
            let rest = raw.dropFirst(prefix.count)
            let parts = rest.split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                  let kind = RuleDragKind(rawValue: String(parts[0])),
                  let uuid = UUID(uuidString: String(parts[1])) else {
                continue
            }
            return RuleDragPayload(kind: kind, id: uuid)
        }
        return nil
    }
}

private enum RemainingTrafficChoice: Hashable {
    case globalProxy
    case direct
    case appOnly
}

private enum RuleSetFolder: String, CaseIterable, Identifiable {
    case russia
    case services
    case ads
    case china
    case iran
    case custom

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .russia: return "rules.folder.russia"
        case .services: return "rules.folder.services"
        case .ads: return "rules.folder.ads"
        case .china: return "rules.folder.china"
        case .iran: return "rules.folder.iran"
        case .custom: return "rules.folder.custom"
        }
    }

    var systemImage: String {
        switch self {
        case .russia: return "globe.europe.africa"
        case .services: return "sparkles"
        case .ads: return "hand.raised"
        case .china: return "globe.asia.australia"
        case .iran: return "globe.central.south.asia"
        case .custom: return "folder.badge.plus"
        }
    }

    static func ordered(for language: AppLanguage) -> [RuleSetFolder] {
        switch language {
        case .zhHans:
            return [.china, .services, .ads, .russia, .iran, .custom]
        case .fa:
            return [.iran, .services, .ads, .russia, .china, .custom]
        default:
            return [.russia, .services, .ads, .china, .iran, .custom]
        }
    }

    static func classify(_ ruleSet: RuleSetDefinition) -> RuleSetFolder {
        let tag = ruleSet.tag
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch tag {
        case "geosite-ru", "geoip-ru",
             "roscomvpn-direct", "roscomvpn-ru", "roscomvpn-geoblock-ru",
             "roscomvpn-whitelist", "roscomvpn-whitelist-ip",
             "roscomvpn-torrent", "roscomvpn-push":
            return .russia
        case "geosite-ai", "geosite-apple", "geosite-telegram",
             "roscomvpn-youtube", "roscomvpn-twitch",
             "roscomvpn-github", "roscomvpn-steam":
            return .services
        case "geosite-ads", "roscomvpn-ads", "category-ads-all":
            return .ads
        case "geosite-cn", "geoip-cn":
            return .china
        case "geosite-ir", "geoip-ir":
            return .iran
        default:
            return .custom
        }
    }
}

@MainActor
struct RulesView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    @State private var hostRuleEditor: HostRuleEditorRequest?
    @State private var ruleSetEditor: RuleSetEditorRequest?
    @State private var showingExternalImportSheet = false
    @State private var quickAddInput = ""
    @State private var quickAddTarget: RouteTarget = .globalProxy
    @State private var quickAddError: String?
    @State private var highlightedRuleID: UUID?
    @State private var highlightToken = UUID()
    @State private var dropTargetRuleID: UUID?
    @State private var isEndDropTargeted = false
    @State private var isListContainerDropTargeted = false
    @State private var isEmptyDropTargeted = false
    @State private var isOutsideRemoveTargeted = false
    @State private var expandedLibraryFolders: Set<RuleSetFolder> = []

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.t("tab.rules", language))
                    .font(.title2.weight(.semibold))
                Text("\(viewModel.config.hostRules.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
                Spacer()

                if viewModel.canCompactHostRules {
                    Button {
                        viewModel.compactHostRules()
                    } label: {
                        Label(
                            L10n.t("rules.compact", language),
                            systemImage: "folder.badge.minus"
                        )
                    }
                    .buttonStyle(HoverActionButtonStyle())
                    .help(L10n.t("rules.compact_help", language))
                }

                Menu {
                    Section(L10n.t("rules.preset.roscomvpn_section", language)) {
                        Button {
                            viewModel.applyRoscomVPNProfile(.defaultRU)
                        } label: {
                            Label(
                                L10n.t("rules.preset.roscomvpn_default", language),
                                systemImage: "sparkles"
                            )
                        }
                        Button {
                            viewModel.applyRoscomVPNProfile(.whitelistRU)
                        } label: {
                            Label(
                                L10n.t("rules.preset.roscomvpn_whitelist", language),
                                systemImage: "checkmark.shield"
                            )
                        }
                    }
                } label: {
                    Label(
                        L10n.t("rules.presets_menu", language),
                        systemImage: "wand.and.stars"
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.t("rules.presets_menu_help", language))

                Button {
                    showingExternalImportSheet = true
                } label: {
                    Label(
                        L10n.t("import.external.menu_title", language),
                        systemImage: "square.and.arrow.down.on.square"
                    )
                }
                .buttonStyle(HoverActionButtonStyle())
            }
            .padding(.horizontal, UISpacing.lg)
            .padding(.vertical, UISpacing.md)

            ViewStatusBanner()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: UISpacing.xl) {
                        priorityBar
                        if hasKillSwitchDirectConflict {
                            killSwitchDirectWarning
                        }
                        if viewModel.config.settings.routingMode == .appOnly {
                            appOnlyWarning
                        }
                        activeRulesSection
                        ruleSetLibrarySection
                            .padding(isOutsideRemoveActive ? UISpacing.sm : 0)
                            .background(
                                RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                                    .fill(isOutsideRemoveActive ? Color.red.opacity(0.06) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                                    .stroke(
                                        isOutsideRemoveActive ? Color.red.opacity(0.85) : Color.clear,
                                        style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                                    )
                                    .allowsHitTesting(false)
                            )
                    }
                    .padding(.horizontal, UISpacing.lg)
                    .padding(.vertical, UISpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { items, _ in
                        handleOutsideRemoveDrop(items)
                    } isTargeted: { targeted in
                        withAnimation(.easeInOut(duration: 0.14)) {
                            isOutsideRemoveTargeted = targeted
                        }
                    }
                }
                .onChange(of: highlightedRuleID) { _, newValue in
                    guard let ruleID = newValue else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(ruleID, anchor: .center)
                    }
                }
            }
        }
        .sheet(item: $hostRuleEditor) { request in
            HostRuleEditorSheet(
                existing: request.rule,
                language: language
            )
                .environmentObject(viewModel)
        }
        .sheet(item: $ruleSetEditor) { request in
            RuleSetEditorSheet(
                existing: request.ruleSet,
                language: language
            )
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showingExternalImportSheet) {
            ExternalImportSheet()
                .environmentObject(viewModel)
        }
        .onAppear {
            viewModel.migrateEnabledRuleSetsToHostRulesIfNeeded()
        }
    }

    private var priorityBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "arrow.down.right.circle.fill")
                .foregroundStyle(Color.accentColor)
                .flipsForRightToLeftLayoutDirection(true)
            Text(L10n.t("rules.priority_label", language))
                .font(.caption.weight(.semibold))
            Text(L10n.t("rules.priority_description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Picker(
                L10n.t("rules.remaining.picker", language),
                selection: remainingTrafficBinding
            ) {
                Text(L10n.t("rules.remaining.globalProxy", language))
                    .tag(RemainingTrafficChoice.globalProxy)
                Text(L10n.t("rules.remaining.direct", language))
                    .tag(RemainingTrafficChoice.direct)
                Divider()
                Text(L10n.t("rules.remaining.appOnly", language))
                    .tag(RemainingTrafficChoice.appOnly)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .help(L10n.t("rules.remaining.help", language))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
        )
    }

    private var hasKillSwitchDirectConflict: Bool {
        let settings = viewModel.config.settings
        guard settings.effectiveKillSwitchEnabled, settings.tunnelMode == .tun else {
            return false
        }
        return settings.defaultUnmatchedDirect
            || viewModel.config.hostRules.contains(where: { $0.enabled && $0.target == .direct })
            || viewModel.config.appRules.contains(where: { $0.enabled && $0.target == .direct })
            || viewModel.config.ruleSets.contains(where: { $0.enabled && $0.effectiveTarget == .direct })
    }

    private var killSwitchDirectWarning: some View {
        HStack(spacing: 8) {
            Label(
                L10n.t("rules.kill_switch_direct_warning", language),
                systemImage: "exclamationmark.shield.fill"
            )
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L10n.t("rules.disable_kill_switch", language)) {
                viewModel.setKillSwitchEnabled(false)
            }
            .controlSize(.small)
        }
        .padding(UISpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                .stroke(Color.orange.opacity(0.32), lineWidth: 1)
        )
    }

    private var appOnlyWarning: some View {
        HStack(spacing: 8) {
            Label(
                L10n.t("rules.app_only_warning", language),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L10n.t("rules.enable_rules", language)) {
                viewModel.setUnmatchedTrafficDirect(false)
            }
            .controlSize(.small)
        }
        .padding(UISpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: UISpacing.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: UISpacing.cardRadius)
                .stroke(Color.orange.opacity(0.32), lineWidth: 1)
        )
    }

    private var remainingTrafficBinding: Binding<RemainingTrafficChoice> {
        Binding(
            get: {
                switch viewModel.config.settings.routingMode {
                case .appOnly:
                    return .appOnly
                case .global:
                    return .globalProxy
                case .rule:
                    return viewModel.config.settings.defaultUnmatchedDirect
                        ? .direct
                        : .globalProxy
                }
            },
            set: { choice in
                switch choice {
                case .globalProxy:
                    viewModel.setUnmatchedTrafficDirect(false)
                case .direct:
                    viewModel.setUnmatchedTrafficDirect(true)
                case .appOnly:
                    viewModel.setRoutingMode(.appOnly)
                }
            }
        )
    }

    private var activeRulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("rules.active_title", language))
                .font(.headline)

            quickAddBar
            rulesList
        }
    }

    private var quickAddBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                TextField(
                    L10n.t("rules.quick_placeholder", language),
                    text: $quickAddInput
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit(addQuickRule)
                .onChange(of: quickAddInput) { _, _ in
                    if quickAddError != nil {
                        quickAddError = nil
                    }
                }

                RouteTargetPicker(target: $quickAddTarget, showFallbackToggle: false)
                    .frame(width: 230, alignment: .leading)

                let canQuickAdd = !quickAddInput
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty
                if canQuickAdd {
                    Button(L10n.t("common.add", language)) {
                        addQuickRule()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(L10n.t("common.add", language)) {
                        addQuickRule()
                    }
                    .disabled(true)
                }

                Button(L10n.t("rules.advanced", language)) {
                    hostRuleEditor = HostRuleEditorRequest(rule: nil)
                }
                .help(L10n.t("rules.advanced_help", language))
            }

            if let quickAddError {
                Text(quickAddError)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else {
                Text(L10n.t("rules.quick_hint", language))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var rulesList: some View {
        if viewModel.config.hostRules.isEmpty {
            emptyRulesDropZone
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(viewModel.config.hostRules.enumerated()), id: \.element.id) { index, rule in
                    HostRuleRow(
                        ruleID: rule.id,
                        index: index,
                        canMoveUp: index > 0,
                        canMoveDown: index + 1 < viewModel.config.hostRules.count,
                        isHighlighted: highlightedRuleID == rule.id,
                        isDropTargeted: dropTargetRuleID == rule.id,
                        onEdit: {
                            hostRuleEditor = HostRuleEditorRequest(rule: rule)
                        }
                    )
                    .overlay(alignment: .top) {
                        if dropTargetRuleID == rule.id {
                            HStack(spacing: 0) {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 7, height: 7)
                                Rectangle()
                                    .fill(Color.accentColor)
                                    .frame(height: 2.5)
                            }
                            .padding(.horizontal, 8)
                            .offset(y: -4)
                            .allowsHitTesting(false)
                        }
                    }
                    .dropDestination(for: String.self) { items, _ in
                        handleDrop(items, ontoRuleAt: index)
                    } isTargeted: { targeted in
                        withAnimation(.easeInOut(duration: 0.14)) {
                            updateRowDropTarget(ruleID: rule.id, targeted: targeted)
                        }
                    }
                    .id(rule.id)

                    if index + 1 < viewModel.config.hostRules.count {
                        let nextIsTargeted = dropTargetRuleID == viewModel.config.hostRules[index + 1].id
                        Divider()
                            .padding(.leading, 36)
                            .opacity(nextIsTargeted ? 0 : 1)
                    }
                }

                Divider()
                    .padding(.leading, 36)
                endDropZone
            }
            .padding(.vertical, 4)
            .background(
                isRulesListDropHighlighted
                    ? Color.accentColor.opacity(0.06)
                    : Color(nsColor: .controlBackgroundColor)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isRulesListDropHighlighted
                            ? Color.accentColor
                            : Color.secondary.opacity(0.16),
                        lineWidth: isRulesListDropHighlighted ? 2.5 : 1
                    )
                    .allowsHitTesting(false)
            )
            .shadow(
                color: isRulesListDropHighlighted ? Color.accentColor.opacity(0.22) : .clear,
                radius: 6
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .dropDestination(for: String.self) { items, _ in
                handleEndDrop(items)
            } isTargeted: { targeted in
                withAnimation(.easeInOut(duration: 0.14)) {
                    isListContainerDropTargeted = targeted
                }
            }
        }
    }

    private var isRulesListDropHighlighted: Bool {
        dropTargetRuleID != nil || isEndDropTargeted || isListContainerDropTargeted
    }

    private var isOutsideRemoveActive: Bool {
        isOutsideRemoveTargeted && !isRulesListDropHighlighted && !isEmptyDropTargeted
    }

    private var emptyRulesDropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.down.doc")
                .font(.title3)
                .foregroundStyle(isEmptyDropTargeted ? Color.accentColor : Color.secondary)
            Text(L10n.t("rules.empty_title", language))
                .font(.callout.weight(.medium))
            Text(L10n.t("rules.empty_description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(
            isEmptyDropTargeted
                ? Color.accentColor.opacity(0.08)
                : Color.secondary.opacity(0.06)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isEmptyDropTargeted
                        ? Color.accentColor
                        : Color.secondary.opacity(0.16),
                    lineWidth: isEmptyDropTargeted ? 2.5 : 1
                )
                .allowsHitTesting(false)
        )
        .shadow(
            color: isEmptyDropTargeted ? Color.accentColor.opacity(0.22) : .clear,
            radius: 6
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .dropDestination(for: String.self) { items, _ in
            handleEmptyDrop(items)
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.14)) {
                isEmptyDropTargeted = targeted
            }
        }
    }

    private var endDropZone: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.to.line")
            Text(L10n.t("rules.end_drop", language))
        }
        .font(.caption)
        .foregroundStyle(isEndDropTargeted ? Color.accentColor : Color.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(isEndDropTargeted ? Color.accentColor.opacity(0.14) : Color.clear)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            handleEndDrop(items)
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.14)) {
                isEndDropTargeted = targeted
            }
        }
    }

    private var ruleSetLibrarySection: some View {
        let activeRuleSetTags: Set<String> = Set(
            viewModel.config.hostRules
                .filter { $0.matchKind == .ruleSet }
                .flatMap(\.values)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let grouped = Dictionary(
            grouping: viewModel.config.ruleSets,
            by: RuleSetFolder.classify
        )
        let orderedFolders = RuleSetFolder.ordered(for: language)
            .filter { !(grouped[$0]?.isEmpty ?? true) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("rules.library_title", language))
                        .font(.headline)
                    Text(L10n.t("rules.library_description", language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(L10n.t("rules.custom_ruleset", language)) {
                    expandedLibraryFolders.insert(.custom)
                    ruleSetEditor = RuleSetEditorRequest(ruleSet: nil)
                }
            }

            if viewModel.config.ruleSets.isEmpty {
                emptyCard(
                    L10n.t("rules.library_empty", language)
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(orderedFolders) { folder in
                        let items = grouped[folder] ?? []
                        let activeCount = items.reduce(into: 0) { count, item in
                            let tag = item.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                            if activeRuleSetTags.contains(tag) {
                                count += 1
                            }
                        }
                        ruleSetFolderCard(
                            folder: folder,
                            items: items,
                            activeCount: activeCount
                        )
                    }
                }
            }
        }
    }

    private func ruleSetFolderCard(
        folder: RuleSetFolder,
        items: [RuleSetDefinition],
        activeCount: Int
    ) -> some View {
        let isExpanded = expandedLibraryFolders.contains(folder)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    if isExpanded {
                        expandedLibraryFolders.remove(folder)
                    } else {
                        expandedLibraryFolders.insert(folder)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)

                    Image(systemName: folder.systemImage)
                        .font(.callout)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)

                    Text(L10n.t(folder.titleKey, language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    if activeCount > 0 {
                        Text(
                            L10n.format(
                                "rules.folder.in_rules_count",
                                language,
                                String(activeCount)
                            )
                        )
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(Capsule())
                    }

                    Text("\(items.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.10))
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                LazyVGrid(
                    columns: [
                        GridItem(
                            .adaptive(minimum: 320, maximum: 460),
                            spacing: 8,
                            alignment: .top
                        ),
                    ],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(items) { ruleSet in
                        RuleSetLibraryCard(
                            ruleSet: ruleSet,
                            onAdd: {
                                if let ruleID = viewModel.addRuleSetToHostRules(id: ruleSet.id) {
                                    highlightRule(ruleID)
                                }
                            },
                            onEdit: {
                                ruleSetEditor = RuleSetEditorRequest(ruleSet: ruleSet)
                            }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .background(Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.secondary.opacity(0.14), lineWidth: 1)
        )
    }

    private func emptyCard(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private func addQuickRule() {
        switch viewModel.addQuickHostRule(quickAddInput, target: quickAddTarget) {
        case .added(let ruleID):
            quickAddError = nil
            quickAddInput = ""
            highlightRule(ruleID)
        case .duplicate(let ruleID):
            quickAddError = nil
            quickAddInput = ""
            highlightRule(ruleID)
        case .invalid(let message):
            quickAddError = message
        }
    }

    private func handleDrop(_ items: [String], ontoRuleAt index: Int) -> Bool {
        defer { clearDropTargets() }
        guard let payload = RuleDragPayload.decode(from: items) else { return false }
        switch payload.kind {
        case .ruleSet:
            guard let ruleID = viewModel.addRuleSetToHostRules(id: payload.id, at: index) else {
                return false
            }
            highlightRule(ruleID)
            return true
        case .hostRule:
            guard viewModel.config.hostRules.indices.contains(index) else {
                return false
            }
            let targetID = viewModel.config.hostRules[index].id
            guard payload.id != targetID else { return false }
            viewModel.moveHostRule(id: payload.id, onto: targetID)
            return true
        }
    }

    private func handleEndDrop(_ items: [String]) -> Bool {
        defer { clearDropTargets() }
        guard let payload = RuleDragPayload.decode(from: items) else { return false }
        switch payload.kind {
        case .ruleSet:
            guard let ruleID = viewModel.addRuleSetToHostRules(id: payload.id) else {
                return false
            }
            highlightRule(ruleID)
            return true
        case .hostRule:
            viewModel.moveHostRuleToEnd(id: payload.id)
            return true
        }
    }

    private func handleEmptyDrop(_ items: [String]) -> Bool {
        defer { clearDropTargets() }
        guard let payload = RuleDragPayload.decode(from: items) else { return false }
        switch payload.kind {
        case .ruleSet:
            guard let ruleID = viewModel.addRuleSetToHostRules(id: payload.id, at: 0) else {
                return false
            }
            highlightRule(ruleID)
            return true
        case .hostRule:
            return false
        }
    }

    private func handleOutsideRemoveDrop(_ items: [String]) -> Bool {
        defer { clearDropTargets() }
        guard let payload = RuleDragPayload.decode(from: items),
              payload.kind == .hostRule else {
            return false
        }
        viewModel.removeHostRule(id: payload.id)
        return true
    }

    private func clearDropTargets() {
        dropTargetRuleID = nil
        isEndDropTargeted = false
        isListContainerDropTargeted = false
        isEmptyDropTargeted = false
        isOutsideRemoveTargeted = false
    }

    private func updateRowDropTarget(ruleID: UUID, targeted: Bool) {
        if targeted {
            dropTargetRuleID = ruleID
        } else if dropTargetRuleID == ruleID {
            dropTargetRuleID = nil
        }
    }

    private func highlightRule(_ id: UUID) {
        highlightedRuleID = id
        let token = UUID()
        highlightToken = token
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard highlightToken == token else { return }
            highlightedRuleID = nil
        }
    }
}

private struct HostRuleEditorRequest: Identifiable {
    let id = UUID()
    let rule: HostRule?
}

private struct RuleSetEditorRequest: Identifiable {
    let id = UUID()
    let ruleSet: RuleSetDefinition?
}

@MainActor
private struct RuleDragPreview: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 260, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.accentColor.opacity(0.5), lineWidth: 1)
        )
    }
}

@MainActor
private struct HostRuleRow: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let ruleID: UUID
    let index: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let isHighlighted: Bool
    let isDropTargeted: Bool
    let onEdit: () -> Void

    private var language: AppLanguage {
        viewModel.language
    }

    var body: some View {
        if let rule = viewModel.hostRule(withID: ruleID) {
            let displayName = displayName(for: rule)
            rowContent(rule, displayName: displayName)
                .opacity(rule.enabled ? 1 : 0.62)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(rowBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(rowStrokeColor, lineWidth: isDropTargeted ? 2 : 1.25)
                        .padding(.horizontal, 2)
                        .allowsHitTesting(false)
                )
                .contentShape(Rectangle())
                .draggable(RuleDragPayload(kind: .hostRule, id: rule.id).encoded) {
                    RuleDragPreview(
                        title: displayName,
                        subtitle: rule.values.joined(separator: ", ")
                    )
                }
        }
    }

    private func rowContent(
        _ rule: HostRule,
        displayName: String
    ) -> some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 28, alignment: .trailing)

            Image(systemName: "line.3.horizontal")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .help(L10n.t("rules.drag_row_help", language))

            Toggle("", isOn: enabledBinding)
                .labelsHidden()
                .toggleStyle(.checkbox)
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

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(L10n.hostMatchKindName(rule.matchKind, language))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }

                if rule.values.count > 1 || rule.values.first != rule.name {
                    let preview: String = {
                        if rule.values.count <= 3 {
                            return rule.values.joined(separator: ", ")
                        }
                        return rule.values.prefix(3).joined(separator: ", ") + " +\(rule.values.count - 3)"
                    }()
                    Text(preview)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            RouteTargetPicker(target: targetBinding, showFallbackToggle: false)
                .frame(width: 250, alignment: .leading)

            HStack(spacing: UISpacing.xs) {
                Button {
                    viewModel.moveHostRule(id: ruleID, up: true)
                } label: {
                    Image(systemName: "arrow.up")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!canMoveUp)
                .accessibilityLabel(L10n.t("rules.move_up", language))
                .help(L10n.t("rules.move_up", language))

                Button {
                    viewModel.moveHostRule(id: ruleID, up: false)
                } label: {
                    Image(systemName: "arrow.down")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!canMoveDown)
                .accessibilityLabel(L10n.t("rules.move_down", language))
                .help(L10n.t("rules.move_down", language))

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.t("common.edit", language))
                .help(L10n.t("common.edit", language))

                HoverTrashButton(
                    size: 24,
                    help: L10n.t("common.delete", language)
                ) {
                    viewModel.removeHostRule(id: ruleID)
                }
                .padding(.leading, UISpacing.sm)
            }
            .frame(width: 118, alignment: .trailing)
        }
        .frame(height: 44)
    }

    private var rowBackground: Color {
        if isHighlighted {
            return Color.accentColor.opacity(0.10)
        }
        return Color.clear
    }

    private var rowStrokeColor: Color {
        if isHighlighted {
            return Color.accentColor.opacity(0.65)
        }
        return Color.clear
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.hostRule(withID: ruleID)?.enabled ?? false },
            set: { newValue in
                viewModel.setHostRuleEnabled(id: ruleID, enabled: newValue)
            }
        )
    }

    private var targetBinding: Binding<RouteTarget> {
        Binding(
            get: { viewModel.hostRule(withID: ruleID)?.target ?? .direct },
            set: { newValue in
                viewModel.mutateHostRule(id: ruleID) { $0.target = newValue }
            }
        )
    }

    private func displayName(for rule: HostRule) -> String {
        if rule.matchKind == .ruleSet,
           rule.values.count == 1,
           let builtIn = L10n.builtInRuleSetDisplayName(
               tag: rule.values[0],
               language: language
           ) {
            return builtIn
        }
        return rule.name
    }
}

@MainActor
private struct RuleSetLibraryCard: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let ruleSet: RuleSetDefinition
    let onAdd: () -> Void
    let onEdit: () -> Void

    private var language: AppLanguage {
        viewModel.language
    }

    private var displayName: String {
        L10n.ruleSetDisplayName(
            tag: ruleSet.tag,
            fallback: ruleSet.displayName,
            language: language
        )
    }

    private var isHighMemoryRuleSet: Bool {
        let normalizedTag = ruleSet.tag
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalizedTag == "geosite-ads" || normalizedTag == "category-ads-all"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .help(L10n.t("rules.drag_ruleset_help", language))

                Text(displayName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .help(displayName)

                Spacer(minLength: 4)

                if isInRules {
                    Text(L10n.t("rules.in_rules_badge", language))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(Capsule())
                }

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(L10n.t("rules.edit_ruleset_help", language))

                HoverTrashButton(
                    size: 24,
                    help: L10n.t(
                        isInRules
                            ? "rules.delete_ruleset_with_rule_help"
                            : "rules.delete_ruleset_help",
                        language
                    )
                ) {
                    viewModel.removeRuleSet(id: ruleSet.id)
                }
                .padding(.leading, UISpacing.xs)
            }

            HStack(spacing: 6) {
                Text(ruleSet.tag)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .help(ruleSet.localFileName ?? ruleSet.remoteURL)

                if isHighMemoryRuleSet {
                    Label(
                        L10n.t("rules.ruleset_ram_badge", language),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Capsule())
                    .help(L10n.t("rules.ruleset_ram_warning", language))
                    .accessibilityLabel(
                        L10n.t("rules.ruleset_ram_warning", language)
                    )
                }

                Spacer(minLength: 4)

                Button(L10n.t("rules.add_to_rules", language), action: onAdd)
                    .controlSize(.small)
                    .help(
                        L10n.t(
                            isInRules
                                ? "rules.add_to_rules_existing_help"
                                : "rules.add_to_rules_help",
                            language
                        )
                    )
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .draggable(RuleDragPayload(kind: .ruleSet, id: ruleSet.id).encoded) {
            RuleDragPreview(title: displayName, subtitle: ruleSet.tag)
        }
    }

    private var isInRules: Bool {
        let tag = ruleSet.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return false }
        return viewModel.config.hostRules.contains { rule in
            rule.matchKind == .ruleSet
                && rule.values.contains(where: {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines) == tag
                })
        }
    }
}

@MainActor
private struct HostRuleEditorSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    let existingRuleID: UUID?
    let language: AppLanguage

    @State private var name: String
    @State private var matchKind: HostMatchKind
    @State private var valuesText: String
    @State private var target: RouteTarget
    @State private var enabled: Bool
    @State private var validationError: String?
    @FocusState private var isNameFocused: Bool

    init(existing: HostRule?, language: AppLanguage) {
        self.existingRuleID = existing?.id
        self.language = language
        let initialName: String
        if let existing,
           existing.matchKind == .ruleSet,
           existing.values.count == 1,
           let builtIn = L10n.builtInRuleSetDisplayName(
               tag: existing.values[0],
               language: language
           ) {
            initialName = builtIn
        } else {
            initialName = existing?.name ?? ""
        }
        _name = State(initialValue: initialName)
        _matchKind = State(initialValue: existing?.matchKind ?? .domainSuffix)
        _valuesText = State(initialValue: (existing?.values ?? []).joined(separator: "\n"))
        _target = State(initialValue: existing?.target ?? .globalProxy)
        _enabled = State(initialValue: existing?.enabled ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                L10n.t(
                    existingRuleID == nil
                        ? "rules.editor.new"
                        : "rules.editor.edit",
                    language
                )
            )
                .font(.headline)

            HStack {
                Text(L10n.t("rules.editor.name", language))
                    .frame(width: 120, alignment: .leading)
                TextField(
                    L10n.t("rules.editor.name_placeholder", language),
                    text: $name
                )
                    .textFieldStyle(.roundedBorder)
                    .focused($isNameFocused)
            }

            HStack {
                Text(L10n.t("rules.editor.type", language))
                    .frame(width: 120, alignment: .leading)
                Picker(
                    L10n.t("rules.editor.type", language),
                    selection: matchKindBinding
                ) {
                    ForEach(HostMatchKind.allCases, id: \.rawValue) { kind in
                        Text(L10n.hostMatchKindName(kind, language))
                            .tag(kind.rawValue)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("rules.editor.values", language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $valuesText)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 130)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                Text(matchKindHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top) {
                Text(L10n.t("rules.editor.route", language))
                    .frame(width: 120, alignment: .leading)
                RouteTargetPicker(target: $target)
                    .frame(maxWidth: 360, alignment: .leading)
            }

            Toggle(
                L10n.t("rules.editor.enabled", language),
                isOn: $enabled
            )
                .toggleStyle(.checkbox)

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(L10n.t("common.cancel", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.t("common.save", language)) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(UISpacing.lg)
        .frame(width: 600)
        .onAppear {
            isNameFocused = true
        }
    }

    private var matchKindBinding: Binding<String> {
        Binding(
            get: { matchKind.rawValue },
            set: { rawValue in
                if let kind = HostMatchKind(rawValue: rawValue) {
                    matchKind = kind
                }
            }
        )
    }

    private var matchKindHint: String {
        switch matchKind {
        case .domain:
            return L10n.t("rules.editor.hint.domain", language)
        case .domainSuffix:
            return L10n.t("rules.editor.hint.domainSuffix", language)
        case .domainKeyword:
            return L10n.t("rules.editor.hint.domainKeyword", language)
        case .domainRegex:
            return L10n.t("rules.editor.hint.domainRegex", language)
        case .ipCIDR:
            return L10n.t("rules.editor.hint.ipCIDR", language)
        case .port:
            return L10n.t("rules.editor.hint.port", language)
        case .ruleSet:
            let tags = viewModel.config.ruleSets.map(\.tag).joined(separator: ", ")
            return tags.isEmpty
                ? L10n.t("rules.editor.hint.ruleSetEmpty", language)
                : L10n.format("rules.editor.hint.ruleSetTags", language, tags)
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let values = parseValues(valuesText)
        guard !trimmedName.isEmpty else {
            validationError = L10n.t(
                "rules.editor.validation_name",
                language
            )
            return
        }
        guard !values.isEmpty else {
            validationError = L10n.t(
                "rules.editor.validation_values",
                language
            )
            return
        }

        if matchKind == .ruleSet {
            let knownTags = Set(viewModel.config.ruleSets.map {
                $0.tag.trimmingCharacters(in: .whitespacesAndNewlines)
            })
            let missingTags = values.filter {
                !knownTags.contains($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard missingTags.isEmpty else {
                validationError = L10n.format(
                    "rules.editor.validation_missing_rulesets",
                    language,
                    missingTags.joined(separator: ", ")
                )
                return
            }
        }

        let rule = HostRule(
            id: existingRuleID ?? UUID(),
            enabled: enabled,
            name: trimmedName,
            matchKind: matchKind,
            values: values,
            target: target
        )
        viewModel.upsertHostRule(rule)
        dismiss()
    }

    private func parseValues(_ raw: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let separators = CharacterSet(charactersIn: ",;\n")
        for component in raw.components(separatedBy: separators) {
            let value = component.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, seen.insert(value).inserted else { continue }
            result.append(value)
        }
        return result
    }
}

@MainActor
private struct RuleSetEditorSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    let existingRuleSetID: UUID?
    let language: AppLanguage

    @State private var tag: String
    @State private var displayName: String
    @State private var remoteURL: String
    @State private var localFileName: String
    @State private var target: RouteTarget
    @State private var validationError: String?
    @FocusState private var isTagFocused: Bool

    init(existing: RuleSetDefinition?, language: AppLanguage) {
        self.existingRuleSetID = existing?.id
        self.language = language
        _tag = State(initialValue: existing?.tag ?? "")
        let initialDisplayName = existing.map {
            L10n.ruleSetDisplayName(
                tag: $0.tag,
                fallback: $0.displayName,
                language: language
            )
        } ?? ""
        _displayName = State(initialValue: initialDisplayName)
        _remoteURL = State(initialValue: existing?.remoteURL ?? "")
        _localFileName = State(initialValue: existing?.localFileName ?? "")
        _target = State(initialValue: existing?.effectiveTarget ?? .globalProxy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                L10n.t(
                    existingRuleSetID == nil
                        ? "rules.ruleset_editor.new"
                        : "rules.ruleset_editor.edit",
                    language
                )
            )
                .font(.headline)

            Text(L10n.t("rules.ruleset_editor.description", language))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(L10n.t("rules.ruleset_editor.tag", language))
                    .frame(width: 170, alignment: .leading)
                TextField("geosite-ru", text: $tag)
                    .textFieldStyle(.roundedBorder)
                    .focused($isTagFocused)
            }
            field(
                L10n.t("rules.ruleset_editor.name", language),
                text: $displayName,
                placeholder: L10n.t(
                    "rules.ruleset_editor.name_placeholder",
                    language
                )
            )
            field(
                L10n.t("rules.ruleset_editor.remote_url", language),
                text: $remoteURL,
                placeholder: "https://example.com/geosite.srs"
            )
            field(
                L10n.t("rules.ruleset_editor.local_file", language),
                text: $localFileName,
                placeholder: "custom.srs"
            )
            HStack(alignment: .top) {
                Text(L10n.t("rules.ruleset_editor.target", language))
                    .frame(width: 170, alignment: .leading)
                RouteTargetPicker(target: $target)
                    .frame(maxWidth: 340, alignment: .leading)
            }

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(L10n.t("common.cancel", language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.t("common.save", language)) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(UISpacing.lg)
        .frame(width: 560)
        .onAppear {
            isTagFocused = true
        }
    }

    private func field(
        _ label: String,
        text: Binding<String>,
        placeholder: String
    ) -> some View {
        HStack {
            Text(label)
                .frame(width: 170, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func save() {
        let cleanTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLocalFile = localFileName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanTag.isEmpty else {
            validationError = L10n.t(
                "rules.ruleset_editor.validation_tag",
                language
            )
            return
        }
        let hasDuplicateTag = viewModel.config.ruleSets.contains { existing in
            existing.id != existingRuleSetID
                && existing.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(cleanTag) == .orderedSame
        }
        guard !hasDuplicateTag else {
            validationError = L10n.t(
                "rules.ruleset_editor.validation_duplicate",
                language
            )
            return
        }
        guard !cleanURL.isEmpty || !cleanLocalFile.isEmpty else {
            validationError = L10n.t(
                "rules.ruleset_editor.validation_source",
                language
            )
            return
        }

        let existing = existingRuleSetID.flatMap { viewModel.ruleSet(withID: $0) }
        let definition = RuleSetDefinition(
            id: existingRuleSetID ?? UUID(),
            tag: cleanTag,
            displayName: cleanDisplayName.isEmpty ? cleanTag : cleanDisplayName,
            remoteURL: cleanURL,
            localFileName: cleanLocalFile.isEmpty ? nil : cleanLocalFile,
            enabled: existing?.enabled ?? false,
            target: target
        )
        viewModel.upsertRuleSet(definition)
        dismiss()
    }
}
