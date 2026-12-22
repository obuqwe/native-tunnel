import Foundation
import VPNCore

func runTrafficUsageTests(_ t: TestRunner) {
    var utcCalendar = Calendar(identifier: .gregorian)
    utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!

    func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    t.test("TrafficUsageLedger: monotonic accumulation and same-PID restart avoid double-count") {
        var ledger = TrafficUsageLedger()
        let day1 = makeDate(2026, 12, 20)

        ledger.recordSample(upload: 100, download: 500, corePID: 4242, now: day1, calendar: utcCalendar)
        try t.expectEqual(ledger.allTime, TrafficBucket(upload: 100, download: 500))
        try t.expectEqual(ledger.today(now: day1, calendar: utcCalendar), TrafficBucket(upload: 100, download: 500))

        // Second poll from same PID adds only delta
        ledger.recordSample(upload: 250, download: 1_500, corePID: 4242, now: day1, calendar: utcCalendar)
        try t.expectEqual(ledger.allTime, TrafficBucket(upload: 250, download: 1_500))

        // Identical sample after app restart reattaching to same PID adds 0
        let changed = ledger.recordSample(upload: 250, download: 1_500, corePID: 4242, now: day1, calendar: utcCalendar)
        try t.expect(!changed, "identical sample should not mutate ledger")
        try t.expectEqual(ledger.allTime, TrafficBucket(upload: 250, download: 1_500))

        // New sing-box PID resets core counters and adds cleanly on top
        ledger.recordSample(upload: 50, download: 200, corePID: 9999, now: day1, calendar: utcCalendar)
        try t.expectEqual(ledger.allTime, TrafficBucket(upload: 300, download: 1_700))
        try t.expectEqual(ledger.today(now: day1, calendar: utcCalendar), TrafficBucket(upload: 300, download: 1_700))
    }

    t.test("TrafficUsageLedger: day rollover, month sum, reset baseline, and 90-day pruning") {
        var ledger = TrafficUsageLedger()
        let nov15 = makeDate(2026, 11, 15)
        let dec01 = makeDate(2026, 12, 1)
        let dec22 = makeDate(2026, 12, 22)

        ledger.recordSample(upload: 10, download: 90, corePID: 100, now: nov15, calendar: utcCalendar)
        ledger.recordSample(upload: 30, download: 190, corePID: 100, now: dec01, calendar: utcCalendar)
        ledger.recordSample(upload: 80, download: 490, corePID: 100, now: dec22, calendar: utcCalendar)

        try t.expectEqual(ledger.today(now: dec22, calendar: utcCalendar), TrafficBucket(upload: 50, download: 300))
        try t.expectEqual(ledger.thisMonth(now: dec22, calendar: utcCalendar), TrafficBucket(upload: 70, download: 400))
        try t.expectEqual(ledger.allTime, TrafficBucket(upload: 80, download: 490))

        // Reset while connected keeps core baseline so next poll only adds new traffic
        ledger.reset(keepCoreBaseline: true)
        try t.expectEqual(ledger.allTime, .zero)
        ledger.recordSample(upload: 90, download: 510, corePID: 100, now: dec22, calendar: utcCalendar)
        try t.expectEqual(ledger.allTime, TrafficBucket(upload: 10, download: 20))
        try t.expectEqual(ledger.today(now: dec22, calendar: utcCalendar), TrafficBucket(upload: 10, download: 20))

        // Pruning keeps at most 90 recent days while preserving allTime
        let start = makeDate(2026, 1, 1)
        var longLedger = TrafficUsageLedger()
        for dayOffset in 0..<110 {
            let date = utcCalendar.date(byAdding: .day, value: dayOffset, to: start)!
            longLedger.recordSample(
                upload: Int64(dayOffset + 1) * 10,
                download: Int64(dayOffset + 1) * 20,
                corePID: 500,
                now: date,
                calendar: utcCalendar
            )
        }
        try t.expect(longLedger.daily.count <= TrafficUsageLedger.maxRetainedDays, "daily map should prune to <= 90 days")
        try t.expectEqual(longLedger.allTime, TrafficBucket(upload: 1_100, download: 2_200))
    }

    t.test("TrafficUsageStore: atomic save/load roundtrip with 0600 permissions") {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nativevpn-traffic-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileURL = tmpDir.appendingPathComponent("traffic.json")
        let store = TrafficUsageStore(fileURL: fileURL)

        var ledger = TrafficUsageLedger()
        let now = makeDate(2026, 12, 22)
        ledger.recordSample(upload: 1_024, download: 8_192, corePID: 777, now: now, calendar: utcCalendar)

        try store.save(ledger)
        let loaded = try store.load()
        try t.expectEqual(loaded, ledger)

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        try t.expectEqual(perms, 0o600)
    }
}
