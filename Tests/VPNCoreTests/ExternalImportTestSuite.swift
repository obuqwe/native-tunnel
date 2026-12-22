import Foundation
import VPNCore

func runExternalImportTests(_ t: TestRunner) {
    t.test("ExternalConfigImporter.clashYAMLSubscriptionsNodesAndRules") {
        let yaml = """
        items:
          - uid: abc
            type: remote
            name: My Sub
            url: https://sub.example.com/api/v1/client/subscribe?token=123
        proxies:
          - name: DE-01
            type: ss
            server: 1.2.3.4
            port: 8388
            cipher: aes-256-gcm
            password: secret
        rules:
          - DOMAIN,gigs.api.2gis.ru,PROXY
          - DOMAIN-SUFFIX,2gis.com,DIRECT
          - IP-CIDR,10.20.0.0/16,DIRECT,no-resolve
          - GEOSITE,category-ads-all,REJECT
          - PROCESS-NAME,Telegram,PROXY
          - PROCESS-PATH,/Applications/Discord.app,PROXY
          - MATCH,PROXY
        """

        let preview = ExternalConfigImporter.parseContent(
            yaml,
            fileName: "clash.yaml",
            sourceName: "Clash Verge"
        )

        try t.expectEqual(preview.subscriptions.count, 1)
        try t.expectEqual(preview.subscriptions[0].name, "My Sub")
        try t.expectEqual(preview.nodes.count, 1)
        try t.expectEqual(preview.nodes[0].node.server, "1.2.3.4")
        try t.expectEqual(preview.hostRules.count, 4)
        try t.expectEqual(preview.appRules.count, 2)

        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .domain && $0.rule.values == ["gigs.api.2gis.ru"] && $0.rule.target == .globalProxy
        })
        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .domainSuffix && $0.rule.values == ["2gis.com"] && $0.rule.target == .direct
        })
        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .ruleSet && $0.rule.values == ["geosite-ads"] && $0.rule.target == .block
        })
        try t.expect(preview.appRules.contains {
            $0.rule.matchType == .processName("Telegram") && $0.rule.target == .globalProxy
        })
        try t.expect(preview.appRules.contains {
            $0.rule.matchType == .bundlePrefix("/Applications/Discord.app") && $0.rule.target == .globalProxy
        })
    }

    t.test("ExternalConfigImporter.singBoxJSONRulesAndProcessMatch") {
        let json = """
        {
          "route": {
            "rules": [
              { "action": "sniff" },
              { "protocol": "dns", "action": "hijack-dns" },
              { "ip_is_private": true, "outbound": "direct" },
              { "process_path_regex": ["^/Applications/Spotify\\\\.app/"], "outbound": "proxy" },
              { "domain_suffix": ["2gis.ru", "2gis.com"], "outbound": "direct" },
              { "rule_set": ["geosite-ads"], "action": "reject" }
            ]
          }
        }
        """

        let preview = ExternalConfigImporter.parseContent(
            json,
            fileName: "config.json",
            sourceName: "sing-box"
        )

        try t.expectEqual(preview.appRules.count, 1)
        try t.expectEqual(
            preview.appRules[0].rule.matchType,
            .bundlePrefix("/Applications/Spotify.app")
        )
        try t.expectEqual(preview.hostRules.count, 3)
        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .domainSuffix && $0.rule.values == ["2gis.com"] && $0.rule.target == .direct
        })
        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .ruleSet && $0.rule.values == ["geosite-ads"] && $0.rule.target == .block
        })
    }

    t.test("ExternalConfigImporter.xrayJSONRoutingAndDeepLinks") {
        let json = """
        {
          "routing": {
            "rules": [
              {
                "type": "field",
                "domain": ["full:api.example.org", "domain:2gis.com", "geosite:apple"],
                "outboundTag": "direct"
              },
              {
                "type": "field",
                "ip": ["geoip:ru", "1.1.1.0/24"],
                "outboundTag": "direct"
              }
            ]
          }
        }
        """

        let preview = ExternalConfigImporter.parseContent(json, fileName: "xray.json", sourceName: "v2rayN")
        try t.expectEqual(preview.hostRules.count, 5)
        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .domain && $0.rule.values == ["api.example.org"] && $0.rule.target == .direct
        })
        try t.expect(preview.hostRules.contains {
            $0.rule.matchKind == .ruleSet && $0.rule.values == ["geoip-ru"] && $0.rule.target == .direct
        })

        let deepLinks = """
        clash://install-config?url=https%3A%2F%2Fpanel.example.net%2Fsub%2Fabc&name=WorkVPN
        sing-box://import-remote-profile?url=https%3A%2F%2Fbox.example.net%2Fprofile#Home
        """
        let linkPreview = ExternalConfigImporter.parseContent(deepLinks, fileName: "links.txt", sourceName: "Links")
        try t.expectEqual(linkPreview.subscriptions.count, 2)
        try t.expectEqual(linkPreview.subscriptions[0].name, "WorkVPN")
    }

    t.test("ExternalConfigImporter.applyDeduplicatesAndPrioritizesSpecificRules") {
        var config = NativeVPNConfig()
        config.hostRules = [
            HostRule(name: "RU", matchKind: .ruleSet, values: ["geosite-ru"], target: .direct),
        ]

        let yaml = """
        items:
          - type: remote
            name: SubA
            url: https://sub.example.com/a
        rules:
          - DOMAIN,gigs.api.2gis.ru,PROXY
          - DOMAIN-SUFFIX,2gis.com,DIRECT
          - PROCESS-NAME,curl,DIRECT
        """

        let preview = ExternalConfigImporter.parseContent(yaml, fileName: "test.yaml", sourceName: "Clash")
        let summary1 = ExternalConfigImporter.apply(
            preview: preview,
            selection: preview.defaultSelection(),
            to: &config
        )

        try t.expectEqual(summary1.addedSubscriptions, 1)
        try t.expectEqual(summary1.addedHostRules, 2)
        try t.expectEqual(summary1.addedAppRules, 1)
        try t.expectEqual(summary1.skippedDuplicates, 0)

        // Imported rules are appended in original order without jumping ahead of existing rules.
        let ruleSetIndex = config.hostRules.firstIndex(where: { $0.matchKind == .ruleSet })!
        let domainIndex = config.hostRules.firstIndex(where: { $0.values == ["gigs.api.2gis.ru"] })!
        try t.expect(domainIndex > ruleSetIndex, "Imported host rules must append after existing rules")

        // Re-applying same preview should skip all duplicates
        let summary2 = ExternalConfigImporter.apply(
            preview: preview,
            selection: preview.defaultSelection(),
            to: &config
        )
        try t.expectEqual(summary2.totalAdded, 0)
        try t.expectEqual(summary2.skippedDuplicates, 4)
    }

    t.test("ExternalConfigImporter.preservesOverlappingOrderAndSkipsCompoundRules") {
        // 1. Overlapping rules must not be reordered across intermediate rules.
        let overlapYAML = """
        rules:
          - DOMAIN-SUFFIX,foo.example.com,DIRECT
          - DOMAIN-SUFFIX,example.com,PROXY
          - DOMAIN-SUFFIX,bar.example.com,DIRECT
        """
        let overlapPreview = ExternalConfigImporter.parseContent(
            overlapYAML,
            fileName: "overlap.yaml",
            sourceName: "Clash"
        )
        var config = NativeVPNConfig()
        // Include a disabled rule that must NOT block importing the enabled rule.
        config.hostRules = [
            HostRule(
                enabled: false,
                name: "Disabled foo",
                matchKind: .domainSuffix,
                values: ["foo.example.com"],
                target: .direct
            ),
        ]
        let summary = ExternalConfigImporter.apply(
            preview: overlapPreview,
            selection: overlapPreview.defaultSelection(),
            to: &config
        )
        try t.expectEqual(summary.addedHostRules, 3)
        let enabledRules = config.hostRules.filter(\.enabled)
        try t.expectEqual(enabledRules.count, 3)
        try t.expectEqual(enabledRules[0].values, ["foo.example.com"])
        try t.expectEqual(enabledRules[0].target, .direct)
        try t.expectEqual(enabledRules[1].values, ["example.com"])
        try t.expectEqual(enabledRules[1].target, .globalProxy)
        try t.expectEqual(enabledRules[2].values, ["bar.example.com"])
        try t.expectEqual(enabledRules[2].target, .direct)

        // 2. Compound sing-box rules (domain+port, process+domain) and Xray rules (domain+port)
        // must be skipped with warnings rather than split into OR rules.
        let compoundSingBox = """
        {
          "route": {
            "rules": [
              { "domain_suffix": ["corp.example.com"], "port": [443], "outbound": "direct" },
              { "process_name": ["curl"], "domain": ["exact.example.com"], "outbound": "direct" }
            ]
          }
        }
        """
        let sbPreview = ExternalConfigImporter.parseContent(
            compoundSingBox,
            fileName: "compound.json",
            sourceName: "sing-box"
        )
        try t.expectEqual(sbPreview.hostRules.count, 0)
        try t.expectEqual(sbPreview.appRules.count, 0)
        try t.expect(sbPreview.warnings.count >= 2, "Compound sing-box rules must emit warnings")

        let compoundXray = """
        {
          "routing": {
            "rules": [
              { "domain": ["domain:corp.example.com"], "port": "443", "outboundTag": "direct" }
            ]
          }
        }
        """
        let xrayPreview = ExternalConfigImporter.parseContent(
            compoundXray,
            fileName: "xray.json",
            sourceName: "Xray"
        )
        try t.expectEqual(xrayPreview.hostRules.count, 0)
        try t.expect(!xrayPreview.warnings.isEmpty, "Compound Xray rules must emit warnings")
    }

    t.test("ExternalConfigImporter.scanInstalledAppsTempHome") {
        let tmpHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("nativevpn-import-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpHome) }

        let clashDir = tmpHome.appendingPathComponent(".config/clash-verge")
        try FileManager.default.createDirectory(at: clashDir, withIntermediateDirectories: true)

        let profilesYAML = """
        items:
          - type: remote
            name: AutoDetectedSub
            url: https://detected.example.com/sub
        """
        try profilesYAML.write(
            to: clashDir.appendingPathComponent("profiles.yaml"),
            atomically: true,
            encoding: .utf8
        )

        let found = ExternalConfigImporter.scanInstalledApps(homeDirectory: tmpHome)
        try t.expectEqual(found.count, 1)
        try t.expectEqual(found[0].sourceName, "Clash Verge")
        try t.expectEqual(found[0].subscriptions.count, 1)
        try t.expectEqual(found[0].subscriptions[0].name, "AutoDetectedSub")
    }

    t.test("ExternalConfigImporter.mapsOpenAIAndPreservesRoscomVPNAndDirectAliases") {
        let singBoxJSON = """
        {
          "route": {
            "rules": [
              { "rule_set": ["roscomvpn-ru"], "outbound": "direct_ru" },
              { "rule_set": ["roscomvpn-geoblock-ru"], "outbound": "proxy" },
              { "rule_set": ["geosite-openai"], "outbound": "proxy" },
              { "domain_suffix": ["a.ru"], "outbound": "ru_direct" },
              { "domain_suffix": ["b.ru"], "outbound": "domestic" },
              { "domain_suffix": ["c.ru"], "outbound": "russia" }
            ]
          }
        }
        """
        let preview = ExternalConfigImporter.parseContent(
            singBoxJSON,
            fileName: "rules.json",
            sourceName: "sing-box"
        )
        let rules = preview.hostRules.map(\.rule)
        try t.expect(rules.contains(where: { $0.matchKind == .ruleSet && $0.values == ["roscomvpn-ru"] && $0.target == .direct }))
        try t.expect(rules.contains(where: { $0.matchKind == .ruleSet && $0.values == ["roscomvpn-geoblock-ru"] && $0.target == .globalProxy }))
        try t.expect(rules.contains(where: { $0.matchKind == .ruleSet && $0.values == ["geosite-ai"] && $0.target == .globalProxy }))
        try t.expect(rules.contains(where: { $0.matchKind == .domainSuffix && $0.values == ["a.ru"] && $0.target == .direct }))
        try t.expect(rules.contains(where: { $0.matchKind == .domainSuffix && $0.values == ["b.ru"] && $0.target == .direct }))
        try t.expect(rules.contains(where: { $0.matchKind == .domainSuffix && $0.values == ["c.ru"] && $0.target == .direct }))
    }
}
