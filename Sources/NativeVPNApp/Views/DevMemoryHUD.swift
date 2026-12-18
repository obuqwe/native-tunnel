#if DEBUG
import Darwin
import Foundation
import SwiftUI

struct DevTabMemoryMetric: Equatable {
    let tabID: String
    let label: String
    var latestBytes: UInt64
    var deltaBytes: Int64
    var peakBytes: UInt64
}

@MainActor
final class DevMemoryTracker: ObservableObject {
    static let shared = DevMemoryTracker()

    static let isDevBuild: Bool = true

    @Published private(set) var currentUIBytes: UInt64 = 0
    @Published private(set) var activeTabID: String = ""
    @Published private(set) var metricsByTabID: [String: DevTabMemoryMetric] = [:]
    @Published private(set) var orderedTabIDs: [String] = []

    private var baselineBeforeTabSwitch: UInt64 = 0
    private var sampleTask: Task<Void, Never>?
    private var periodicTask: Task<Void, Never>?

    private init() {}

    func willSwitchTab(to tabID: String, label: String) {
        guard Self.isDevBuild else { return }
        baselineBeforeTabSwitch = MemoryMetrics.currentProcessPhysFootprint()
        currentUIBytes = baselineBeforeTabSwitch
        activeTabID = tabID
        if !orderedTabIDs.contains(tabID) {
            orderedTabIDs.append(tabID)
        }
        if metricsByTabID[tabID] == nil {
            metricsByTabID[tabID] = DevTabMemoryMetric(
                tabID: tabID,
                label: label,
                latestBytes: baselineBeforeTabSwitch,
                deltaBytes: 0,
                peakBytes: baselineBeforeTabSwitch
            )
        }

        sampleTask?.cancel()
        sampleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled, self.activeTabID == tabID else { return }
            self.recordSample(for: tabID, label: label, useBaselineDelta: true)
        }

        ensurePeriodicSampling()
    }

    func stopSampling() {
        sampleTask?.cancel()
        sampleTask = nil
        periodicTask?.cancel()
        periodicTask = nil
    }

    func releaseMallocPressure() {
        malloc_zone_pressure_relief(nil, 0)
        let nowBytes = MemoryMetrics.currentProcessPhysFootprint()
        currentUIBytes = nowBytes
        if !activeTabID.isEmpty, var existing = metricsByTabID[activeTabID] {
            existing.latestBytes = nowBytes
            metricsByTabID[activeTabID] = existing
        }
    }

    private func ensurePeriodicSampling() {
        guard periodicTask == nil else { return }
        periodicTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard let self, !Task.isCancelled else { return }
                let nowBytes = MemoryMetrics.currentProcessPhysFootprint()
                self.currentUIBytes = nowBytes
                if !self.activeTabID.isEmpty,
                   var metric = self.metricsByTabID[self.activeTabID] {
                    metric.latestBytes = nowBytes
                    if nowBytes > metric.peakBytes {
                        metric.peakBytes = nowBytes
                    }
                    self.metricsByTabID[self.activeTabID] = metric
                }
            }
        }
    }

    private func recordSample(
        for tabID: String,
        label: String,
        useBaselineDelta: Bool
    ) {
        let nowBytes = MemoryMetrics.currentProcessPhysFootprint()
        currentUIBytes = nowBytes
        let delta = useBaselineDelta
            ? Int64(nowBytes) - Int64(baselineBeforeTabSwitch)
            : (metricsByTabID[tabID]?.deltaBytes ?? 0)
        let prevPeak = metricsByTabID[tabID]?.peakBytes ?? 0
        metricsByTabID[tabID] = DevTabMemoryMetric(
            tabID: tabID,
            label: label,
            latestBytes: nowBytes,
            deltaBytes: delta,
            peakBytes: max(prevPeak, nowBytes)
        )
    }
}

@MainActor
struct DevMemoryHUDBar: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @ObservedObject private var tracker = DevMemoryTracker.shared

    var body: some View {
        HStack(spacing: 8) {
            Text("DEV RAM")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.orange)
                .clipShape(RoundedRectangle(cornerRadius: 4))

            Text("UI \(formatMB(tracker.currentUIBytes))")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))

            if viewModel.corePhysFootprintBytes > 0 {
                Text("· Core \(formatMB(viewModel.corePhysFootprintBytes))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let daemonBytes = viewModel.daemonStatus?.daemonPhysFootprintBytes, daemonBytes > 0 {
                Text("· Daemon \(formatMB(daemonBytes))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Divider()
                .frame(height: 12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tracker.orderedTabIDs, id: \.self) { tabID in
                        if let metric = tracker.metricsByTabID[tabID] {
                            tabPill(metric, isActive: tabID == tracker.activeTabID)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            Button("Free") {
                tracker.releaseMallocPressure()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("malloc_zone_pressure_relief")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func tabPill(_ metric: DevTabMemoryMetric, isActive: Bool) -> some View {
        let deltaText = formatDeltaMB(metric.deltaBytes)
        return HStack(spacing: 3) {
            Text(metric.label)
                .font(.system(size: 10, weight: isActive ? .semibold : .regular))
            Text(formatMB(metric.latestBytes))
                .font(.system(size: 10, design: .monospaced))
            if let deltaText {
                Text(deltaText)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(metric.deltaBytes > 0 ? Color.orange : Color.green)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isActive ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08))
        )
        .help("Peak: \(formatMB(metric.peakBytes))")
    }

    private func formatMB(_ bytes: UInt64) -> String {
        String(format: "%.1fM", Double(bytes) / 1_048_576.0)
    }

    private func formatDeltaMB(_ delta: Int64) -> String? {
        let mb = Double(delta) / 1_048_576.0
        guard abs(mb) >= 0.1 else { return nil }
        return String(format: "(%+.1fM)", mb)
    }
}
#endif
