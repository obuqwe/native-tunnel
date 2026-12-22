import Foundation

public struct TrafficBucket: Codable, Equatable, Hashable, Sendable {
    public var upload: UInt64
    public var download: UInt64

    public static let zero = TrafficBucket(upload: 0, download: 0)

    public var total: UInt64 {
        upload &+ download
    }

    public init(upload: UInt64 = 0, download: UInt64 = 0) {
        self.upload = upload
        self.download = download
    }

    public mutating func add(upload: UInt64, download: UInt64) {
        self.upload &+= upload
        self.download &+= download
    }
}

/// Persistent cumulative traffic ledger (today / this month / all time) with
/// core-PID baseline tracking so app restarts and config reloads never double-count.
public struct TrafficUsageLedger: Codable, Equatable, Sendable {
    public static let maxRetainedDays = 90

    public var allTime: TrafficBucket
    public var daily: [String: TrafficBucket]
    public var lastCorePID: Int32?
    public var lastCoreUpload: UInt64
    public var lastCoreDownload: UInt64

    public init(
        allTime: TrafficBucket = .zero,
        daily: [String: TrafficBucket] = [:],
        lastCorePID: Int32? = nil,
        lastCoreUpload: UInt64 = 0,
        lastCoreDownload: UInt64 = 0
    ) {
        self.allTime = allTime
        self.daily = daily
        self.lastCorePID = lastCorePID
        self.lastCoreUpload = lastCoreUpload
        self.lastCoreDownload = lastCoreDownload
    }

    /// Records cumulative `(upload, download)` counters reported by `sing-box` Clash API.
    /// Returns `true` if any stored field changed.
    @discardableResult
    public mutating func recordSample(
        upload: Int64,
        download: Int64,
        corePID: Int32?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        let currentUpload = UInt64(max(0, upload))
        let currentDownload = UInt64(max(0, download))

        let pidChanged = corePID != nil
            && lastCorePID != nil
            && corePID != lastCorePID
        let counterReset = pidChanged
            || currentUpload < lastCoreUpload
            || currentDownload < lastCoreDownload

        let deltaUpload = counterReset ? currentUpload : (currentUpload - lastCoreUpload)
        let deltaDownload = counterReset ? currentDownload : (currentDownload - lastCoreDownload)

        let previousPID = lastCorePID
        let previousUpload = lastCoreUpload
        let previousDownload = lastCoreDownload

        if let corePID {
            lastCorePID = corePID
        }
        lastCoreUpload = currentUpload
        lastCoreDownload = currentDownload

        if deltaUpload > 0 || deltaDownload > 0 {
            allTime.add(upload: deltaUpload, download: deltaDownload)
            let key = Self.dayKey(for: now, calendar: calendar)
            var bucket = daily[key] ?? .zero
            bucket.add(upload: deltaUpload, download: deltaDownload)
            daily[key] = bucket
            pruneOldDays(now: now, calendar: calendar)
            return true
        }

        return lastCorePID != previousPID
            || lastCoreUpload != previousUpload
            || lastCoreDownload != previousDownload
    }

    public mutating func reset(keepCoreBaseline: Bool = true) {
        allTime = .zero
        daily = [:]
        if !keepCoreBaseline {
            lastCorePID = nil
            lastCoreUpload = 0
            lastCoreDownload = 0
        }
    }

    public func today(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TrafficBucket {
        daily[Self.dayKey(for: now, calendar: calendar)] ?? .zero
    }

    public func thisMonth(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TrafficBucket {
        let prefix = Self.monthPrefix(for: now, calendar: calendar)
        var sum = TrafficBucket.zero
        for (key, bucket) in daily where key.hasPrefix(prefix) {
            sum.add(upload: bucket.upload, download: bucket.download)
        }
        return sum
    }

    public static func dayKey(
        for date: Date,
        calendar: Calendar = .current
    ) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func monthPrefix(
        for date: Date,
        calendar: Calendar = .current
    ) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        return String(format: "%04d-%02d-", year, month)
    }

    private mutating func pruneOldDays(now: Date, calendar: Calendar) {
        guard daily.count > Self.maxRetainedDays,
              let cutoffDate = calendar.date(
                  byAdding: .day,
                  value: -(Self.maxRetainedDays - 1),
                  to: now
              ) else {
            return
        }
        let cutoffKey = Self.dayKey(for: cutoffDate, calendar: calendar)
        daily = daily.filter { $0.key >= cutoffKey }
    }
}

/// Persists `TrafficUsageLedger` atomically with `0600` permissions next to `config.json`.
public struct TrafficUsageStore: Sendable {
    public static let shared = TrafficUsageStore()

    public static var defaultFileURL: URL {
        ConfigStore.defaultFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("traffic.json")
    }

    public let fileURL: URL

    public init(fileURL: URL = TrafficUsageStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public func save(_ ledger: TrafficUsageLedger) throws {
        let fileManager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        let directoryExisted = fileManager.fileExists(atPath: directory.path)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: nil
        )
        if !directoryExisted {
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(ledger)

        try data.write(to: fileURL, options: [.atomic])
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }

    public func load() throws -> TrafficUsageLedger {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return TrafficUsageLedger()
        }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty {
            return TrafficUsageLedger()
        }
        return try JSONDecoder().decode(TrafficUsageLedger.self, from: data)
    }

    public func loadOrDefault() -> TrafficUsageLedger {
        (try? load()) ?? TrafficUsageLedger()
    }
}
