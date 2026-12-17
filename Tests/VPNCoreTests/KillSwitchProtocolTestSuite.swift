import Foundation
import SharedIPC
import VPNCore

func runKillSwitchProtocolTests(_ t: TestRunner) {
    t.test("AppSettings: legacy JSON defaults Kill Switch off") {
        let legacyJSON = """
        {
          "tunnelMode": "tun",
          "routingMode": "rule",
          "defaultUnmatchedDirect": false,
          "globalHWIDMode": "stableHMAC",
          "globalCustomHWID": "",
          "memoryLimitMB": 96,
          "gogc": 100,
          "mixedProxyPort": 2080,
          "clashAPIPort": 19090,
          "tunInterfaceName": "utun99",
          "dns": {
            "enableFakeIP": true,
            "directDNSServer": "local",
            "remoteDNSServer": "https://1.1.1.1/dns-query",
            "bootstrapDNS": "local",
            "fakeIPBypassDomains": ["local", "lan"]
          },
          "launchAtLogin": false
        }
        """

        let settings = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(legacyJSON.utf8)
        )

        try t.expect(settings.killSwitchEnabled == nil)
        try t.expectEqual(settings.effectiveKillSwitchEnabled, false)
    }

    t.test("AppSettings: killSwitchEnabled round-trips") {
        var settings = AppSettings()
        settings.killSwitchEnabled = true

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        try t.expectEqual(decoded.killSwitchEnabled, true)
        try t.expectEqual(decoded.effectiveKillSwitchEnabled, true)

        settings.killSwitchEnabled = false
        let disabledData = try JSONEncoder().encode(settings)
        let disabledDecoded = try JSONDecoder().decode(
            AppSettings.self,
            from: disabledData
        )
        try t.expectEqual(disabledDecoded.killSwitchEnabled, false)
        try t.expectEqual(disabledDecoded.effectiveKillSwitchEnabled, false)
    }

    t.test("IPCProtocol: start payload carries Kill Switch fields") {
        let request = DaemonRequest.start(
            StartPayload(
                configJSON: Data("{\"inbounds\":[]}".utf8),
                memoryLimitMB: 96,
                gogc: 100,
                enableSystemProxy: false,
                systemProxyPort: nil,
                killSwitchEnabled: true,
                killSwitchAllowedIPs: [
                    "203.0.113.10",
                    "2001:db8::10",
                ],
                killSwitchTunInterface: "utun99"
            )
        )

        let encoded = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(
            DaemonRequest.self,
            from: encoded
        )

        guard case .start(let payload) = decoded else {
            throw TestFailure("Expected start request, got \(decoded)")
        }
        try t.expectEqual(payload.killSwitchEnabled, true)
        try t.expectEqual(
            payload.killSwitchAllowedIPs,
            ["203.0.113.10", "2001:db8::10"]
        )
        try t.expectEqual(payload.killSwitchTunInterface, "utun99")
    }

    t.test("IPCProtocol: legacy start payload and status still decode") {
        let legacyPayloadJSON = """
        {
          "configJSON": "e30=",
          "memoryLimitMB": 96,
          "gogc": 100,
          "enableSystemProxy": false
        }
        """
        let payload = try JSONDecoder().decode(
            StartPayload.self,
            from: Data(legacyPayloadJSON.utf8)
        )
        try t.expectEqual(payload.configJSON, Data("{}".utf8))
        try t.expect(payload.killSwitchEnabled == nil)
        try t.expect(payload.killSwitchAllowedIPs == nil)
        try t.expect(payload.killSwitchTunInterface == nil)

        let legacyStatusJSON = """
        {
          "isRunning": false,
          "daemonPID": 42,
          "uptimeSeconds": 12.5,
          "corePhysFootprintBytes": 0,
          "daemonPhysFootprintBytes": 1024
        }
        """
        let legacyStatus = try JSONDecoder().decode(
            DaemonStatus.self,
            from: Data(legacyStatusJSON.utf8)
        )
        try t.expect(legacyStatus.killSwitchActive == nil)

        var status = DaemonStatus(
            isRunning: true,
            daemonPID: 42,
            killSwitchActive: true
        )
        let statusData = try JSONEncoder().encode(status)
        let decodedStatus = try JSONDecoder().decode(
            DaemonStatus.self,
            from: statusData
        )
        try t.expectEqual(decodedStatus.killSwitchActive, true)

        status.killSwitchActive = false
        let disabledStatus = try JSONDecoder().decode(
            DaemonStatus.self,
            from: JSONEncoder().encode(status)
        )
        try t.expectEqual(disabledStatus.killSwitchActive, false)
    }

    t.test("IPCProtocol: resetKillSwitch command round-trips") {
        let encoded = try JSONEncoder().encode(DaemonRequest.resetKillSwitch)
        let decoded = try JSONDecoder().decode(
            DaemonRequest.self,
            from: encoded
        )
        guard case .resetKillSwitch = decoded else {
            throw TestFailure("Expected resetKillSwitch, got \(decoded)")
        }
    }
}
