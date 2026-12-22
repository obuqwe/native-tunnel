import Foundation
import SharedIPC
import VPNCore

public func runCompilerAndSanitizerTests(_ t: TestRunner) {
    t.test("SingBoxConfigCompiler: all protocols, routing, pruning, groups and sing-box check") {
        let fixture = try makeCompilerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        let compiled = try SingBoxConfigCompiler.compile(
            config: fixture.config,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        try t.expect(
            compiled.warnings.isEmpty,
            "unexpected compiler warnings: \(compiled.warnings)"
        )

        let json = try parseJSONObject(compiled.jsonData)

        // Inbounds
        let inbounds = try dictionaryArray(json["inbounds"], "inbounds")
        try t.expectEqual(inbounds.count, 2)
        let tun = try requireValue(inbounds.first(where: { $0["type"] as? String == "tun" }), "tun inbound")
        try t.expectEqual(tun["tag"] as? String, "tun-in")
        try t.expectEqual(tun["interface_name"] as? String, "utun99")
        try t.expectEqual(
            tun["address"] as? [String],
            ["172.19.0.1/30", "fdfe:dcba:9876::1/126"]
        )
        try t.expectEqual(tun["auto_route"] as? Bool, true)
        try t.expectEqual(tun["strict_route"] as? Bool, true)
        try t.expectEqual(tun["stack"] as? String, "system")
        try t.expectEqual(tun["mtu"] as? Int, 4064)
        try t.expectEqual(tun["udp_timeout"] as? String, "2m")

        let log = try requireDictionary(json["log"], "log")
        try t.expectEqual(log["level"] as? String, "warn")

        let mixed = try requireValue(inbounds.first(where: { $0["type"] as? String == "mixed" }), "mixed inbound")
        try t.expectEqual(mixed["tag"] as? String, "mixed-in")
        try t.expectEqual(mixed["listen"] as? String, "127.0.0.1")
        try t.expectEqual(mixed["listen_port"] as? Int, 2080)

        // DNS
        let dns = try requireDictionary(json["dns"], "dns")
        let dnsServers = try dictionaryArray(dns["servers"], "dns.servers")
        let dnsByTag = Dictionary(uniqueKeysWithValues: dnsServers.compactMap { server -> (String, [String: Any])? in
            guard let tag = server["tag"] as? String else { return nil }
            return (tag, server)
        })

        let bootstrap = try requireValue(dnsByTag["dns-bootstrap"], "dns-bootstrap")
        try t.expectEqual(bootstrap["type"] as? String, "local")

        let directDNS = try requireValue(dnsByTag["dns-direct"], "dns-direct")
        try t.expectEqual(directDNS["type"] as? String, "local")

        let remoteDNS = try requireValue(dnsByTag["dns-remote"], "dns-remote")
        try t.expectEqual(remoteDNS["type"] as? String, "https")
        try t.expectEqual(remoteDNS["server"] as? String, "1.1.1.1")
        try t.expectEqual(remoteDNS["server_port"] as? Int, 443)
        try t.expectEqual(remoteDNS["path"] as? String, "/dns-query")
        try t.expectEqual(remoteDNS["detour"] as? String, "vpn-outbound")
        let remoteTLS = try requireDictionary(remoteDNS["tls"], "dns-remote.tls")
        try t.expectEqual(remoteTLS["enabled"] as? Bool, true)
        try t.expectEqual(remoteTLS["alpn"] as? [String], ["h2"])

        let fakeIPDNS = try requireValue(dnsByTag["dns-fakeip"], "dns-fakeip")
        try t.expectEqual(fakeIPDNS["type"] as? String, "fakeip")
        try t.expectEqual(fakeIPDNS["inet4_range"] as? String, "198.18.0.0/16")
        try t.expectEqual(fakeIPDNS["inet6_range"] as? String, "fc00::/113")

        let dnsRules = try dictionaryArray(dns["rules"], "dns.rules")
        try t.expect(!dnsRules.isEmpty)
        let bypassRule = try requireValue(
            dnsRules.first(where: {
                ($0["domain_suffix"] as? [String])?.contains("captive.apple.com") == true
            }),
            "fakeIPBypassDomains remote rule"
        )
        try t.expectEqual(bypassRule["server"] as? String, "dns-remote")
        try t.expectEqual(bypassRule["action"] as? String, "route")
        let bypassSuffixes = try requireValue(bypassRule["domain_suffix"] as? [String], "bypass domain_suffix")
        try t.expect(!bypassSuffixes.contains("local"))
        try t.expect(!bypassSuffixes.contains("lan"))
        try t.expect(bypassSuffixes.contains("captive.apple.com"))

        let localBypassRule = try requireValue(
            dnsRules.first(where: {
                ($0["domain_suffix"] as? [String])?.contains("local") == true
                    && ($0["server"] as? String) == "dns-direct"
            }),
            "fakeIPBypassDomains local rule"
        )
        try t.expectEqual(localBypassRule["action"] as? String, "route")
        let localBypassSuffixes = try requireValue(
            localBypassRule["domain_suffix"] as? [String],
            "local bypass domain_suffix"
        )
        try t.expect(localBypassSuffixes.contains("local"))
        try t.expect(localBypassSuffixes.contains("lan"))

        try t.expect(
            dnsRules.contains(where: {
                ($0["domain_suffix"] as? [String]) == ["direct.example", "local.example"]
                    && ($0["server"] as? String) == "dns-direct"
            }),
            "direct host rule must resolve through dns-direct"
        )

        let fakeIPRule = try requireValue(dnsRules.last, "last dns rule")
        try t.expectEqual(fakeIPRule["query_type"] as? [String], ["A", "AAAA"])
        try t.expectEqual(fakeIPRule["server"] as? String, "dns-fakeip")
        try t.expectEqual(fakeIPRule["action"] as? String, "route")
        try t.expectEqual(fakeIPRule["rewrite_ttl"] as? Int, 1)
        try t.expectEqual(dns["final"] as? String, "dns-remote")

        // Protocol outbounds
        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
        let endpoints = try dictionaryArray(json["endpoints"], "endpoints")
        let outboundsByTag = Dictionary(uniqueKeysWithValues: outbounds.compactMap { item -> (String, [String: Any])? in
            guard let tag = item["tag"] as? String else { return nil }
            return (tag, item)
        })
        let endpointsByTag = Dictionary(uniqueKeysWithValues: endpoints.compactMap { item -> (String, [String: Any])? in
            guard let tag = item["tag"] as? String else { return nil }
            return (tag, item)
        })

        func tag(_ name: String) throws -> String {
            try requireValue(compiled.outboundTagsByNodeKey[try requireValue(fixture.keys[name], "fixture key \(name)")], "compiled tag for \(name)")
        }

        let vlessTag = try tag("vless")
        let vless = try requireValue(outboundsByTag[vlessTag], "VLESS outbound")
        try t.expectEqual(vless["type"] as? String, "vless")
        try t.expectEqual(vless["uuid"] as? String, "b831381d-6324-4d53-ad4f-8cda48b30811")
        let vlessTLS = try requireDictionary(vless["tls"], "VLESS tls")
        let utls = try requireDictionary(vlessTLS["utls"], "VLESS utls")
        try t.expectEqual(utls["enabled"] as? Bool, true)
        try t.expectEqual(utls["fingerprint"] as? String, "chrome")
        let reality = try requireDictionary(vlessTLS["reality"], "VLESS reality")
        try t.expectEqual(reality["enabled"] as? Bool, true)
        try t.expectEqual(reality["public_key"] as? String, "jNXHt1yRo0vDuchQlIP6Z0ZvjT3KtzVI-T4E7RoLJS0")
        try t.expectEqual(reality["short_id"] as? String, "0123456789abcdef")
        try t.expectEqual(reality["key_share"] as? String, "hybrid")
        let xhttp = try requireDictionary(vless["transport"], "VLESS transport")
        try t.expectEqual(xhttp["type"] as? String, "xhttp")
        try t.expectEqual(xhttp["host"] as? String, "www.example.com")
        try t.expectEqual(xhttp["path"] as? String, "/xhttp")
        try t.expectEqual(xhttp["mode"] as? String, "auto")
        try t.expectEqual(xhttp["x_padding_bytes"] as? String, "100-1000")
        let xhttpHeaders = try requireDictionary(xhttp["headers"], "XHTTP headers")
        try t.expectEqual(xhttpHeaders["User-Agent"] as? String, "Mozilla/5.0")

        let vmess = try requireValue(outboundsByTag[try tag("vmess")], "VMess outbound")
        try t.expectEqual(vmess["type"] as? String, "vmess")
        try t.expectEqual(vmess["security"] as? String, "auto")
        try t.expectEqual(vmess["packet_encoding"] as? String, "xudp")
        let vmessTransport = try requireDictionary(vmess["transport"], "VMess transport")
        try t.expectEqual(vmessTransport["type"] as? String, "ws")
        try t.expectEqual(vmessTransport["path"] as? String, "/vmess")
        let vmessHeaders = try requireDictionary(vmessTransport["headers"], "VMess headers")
        try t.expectEqual(vmessHeaders["Host"] as? String, "vmess.example.com")

        let trojan = try requireValue(outboundsByTag[try tag("trojan")], "Trojan outbound")
        try t.expectEqual(trojan["type"] as? String, "trojan")
        try t.expectEqual(trojan["password"] as? String, "trojan-password")
        try t.expectEqual((trojan["tls"] as? [String: Any])?["enabled"] as? Bool, true)

        let shadowsocks = try requireValue(outboundsByTag[try tag("shadowsocks")], "Shadowsocks outbound")
        try t.expectEqual(shadowsocks["type"] as? String, "shadowsocks")
        try t.expectEqual(shadowsocks["method"] as? String, "2022-blake3-aes-128-gcm")
        try t.expectEqual(shadowsocks["password"] as? String, "8JCsPssfgS8tiRwiMlhARg==")

        let shadowTLS = try requireValue(outboundsByTag[try tag("shadowtls")], "ShadowTLS outbound")
        try t.expectEqual(shadowTLS["type"] as? String, "shadowtls")
        try t.expectEqual(shadowTLS["version"] as? Int, 3)
        try t.expectEqual((shadowTLS["tls"] as? [String: Any])?["enabled"] as? Bool, true)

        let hysteria2 = try requireValue(outboundsByTag[try tag("hysteria2")], "Hysteria2 outbound")
        try t.expectEqual(hysteria2["type"] as? String, "hysteria2")
        try t.expectEqual(hysteria2["up_mbps"] as? Int, 100)
        try t.expectEqual(hysteria2["down_mbps"] as? Int, 100)
        let hysteria2Obfs = try requireDictionary(hysteria2["obfs"], "Hysteria2 obfs")
        try t.expectEqual(hysteria2Obfs["type"] as? String, "salamander")
        try t.expectEqual(hysteria2Obfs["password"] as? String, "obfs-password")

        let hysteria = try requireValue(outboundsByTag[try tag("hysteria")], "Hysteria outbound")
        try t.expectEqual(hysteria["type"] as? String, "hysteria")
        try t.expectEqual(hysteria["auth_str"] as? String, "hysteria-auth")
        try t.expectEqual(hysteria["obfs"] as? String, "hysteria-obfs")

        let tuic = try requireValue(outboundsByTag[try tag("tuic")], "TUIC outbound")
        try t.expectEqual(tuic["type"] as? String, "tuic")
        try t.expectEqual(tuic["uuid"] as? String, "b831381d-6324-4d53-ad4f-8cda48b30813")
        try t.expectEqual(tuic["congestion_control"] as? String, "bbr")
        try t.expectEqual(tuic["udp_relay_mode"] as? String, "native")

        let anyTLS = try requireValue(outboundsByTag[try tag("anytls")], "AnyTLS outbound")
        try t.expectEqual(anyTLS["type"] as? String, "anytls")
        try t.expectEqual((anyTLS["tls"] as? [String: Any])?["enabled"] as? Bool, true)

        let masque = try requireValue(outboundsByTag[try tag("masque")], "MASQUE outbound")
        try t.expectEqual(masque["type"] as? String, "masque")
        try t.expectEqual(masque["profile"] as? String, "standard")
        try t.expectEqual(masque["vhttp"] as? String, "h3")
        try t.expectEqual(masque["ip"] as? String, "172.16.0.2/32")
        try t.expectEqual(masque["mtu"] as? Int, 1280)
        try t.expect(
            masque["uri"] as? String == "https://masque.example.com/.well-known/masque/ip/*/*/",
            "MASQUE standard URI missing"
        )
        try t.expectEqual((masque["tls"] as? [String: Any])?["server_name"] as? String, "masque.example.com")
        try t.expectEqual((masque["tls"] as? [String: Any])?["insecure"] as? Bool, true)

        let ssh = try requireValue(outboundsByTag[try tag("ssh")], "SSH outbound")
        try t.expectEqual(ssh["type"] as? String, "ssh")
        try t.expectEqual(ssh["user"] as? String, "demo")
        try t.expectEqual(ssh["password"] as? String, "demo-password")
        let detourBaseTag = try tag("detourBase")
        try t.expectEqual(ssh["detour"] as? String, detourBaseTag)
        try t.expect(outboundsByTag[detourBaseTag] != nil, "detour base outbound must be emitted")

        let socks = try requireValue(outboundsByTag[try tag("socks")], "SOCKS outbound")
        try t.expectEqual(socks["type"] as? String, "socks")
        try t.expectEqual(socks["version"] as? String, "5")

        let http = try requireValue(outboundsByTag[try tag("http")], "HTTP outbound")
        try t.expectEqual(http["type"] as? String, "http")

        let raw = try requireValue(outboundsByTag[try tag("raw")], "raw sing-box outbound")
        try t.expectEqual(raw["type"] as? String, "http")
        try t.expectEqual(raw["username"] as? String, "raw")

        let unusedKey = try requireValue(fixture.keys["unused"], "unused key")
        try t.expect(compiled.outboundTagsByNodeKey[unusedKey] == nil, "unused node must be pruned")
        try t.expect(
            !outbounds.contains(where: { ($0["server"] as? String) == "203.0.113.10" }),
            "unused subscription node must not be compiled"
        )

        // WireGuard and AmneziaWG endpoints
        try t.expectEqual(endpoints.count, 2)
        try t.expect(
            !outbounds.contains(where: { ($0["type"] as? String) == "wireguard" }),
            "WireGuard must not appear in outbounds"
        )

        let wgTag = try tag("wireguard")
        let wg = try requireValue(endpointsByTag[wgTag], "WireGuard endpoint")
        try t.expectEqual(wg["type"] as? String, "wireguard")
        try t.expectEqual(wg["system"] as? Bool, false)
        try t.expectEqual(wg["mtu"] as? Int, 1280)
        try t.expectEqual(
            wg["address"] as? [String],
            ["10.66.66.2/32", "fd42:42:42::2/128"]
        )
        let wgPeers = try dictionaryArray(wg["peers"], "WireGuard peers")
        try t.expectEqual(wgPeers.count, 1)
        try t.expectEqual(wgPeers[0]["address"] as? String, "192.0.2.1")
        try t.expectEqual(wgPeers[0]["port"] as? Int, 51820)
        try t.expectEqual(wgPeers[0]["allowed_ips"] as? [String], ["0.0.0.0/0", "::/0"])
        try t.expectEqual(wgPeers[0]["reserved"] as? [Int], [1, 2, 3])

        let awgTag = try tag("amneziawg")
        let awg = try requireValue(endpointsByTag[awgTag], "AmneziaWG endpoint")
        try t.expectEqual(awg["type"] as? String, "wireguard")
        try t.expectEqual(awg["system"] as? Bool, false)
        try t.expectEqual(awg["mtu"] as? Int, 1280)
        try t.expectEqual(awg["jc"] as? Int, 4)
        try t.expectEqual(awg["jmin"] as? Int, 40)
        try t.expectEqual(awg["jmax"] as? Int, 70)
        try t.expectEqual(awg["s1"] as? Int, 12)
        try t.expectEqual(awg["s2"] as? Int, 12)
        try t.expectEqual(awg["s3"] as? Int, 12)
        try t.expectEqual(awg["s4"] as? Int, 12)
        try t.expectEqual(awg["h1"] as? String, "100-200")
        try t.expectEqual(awg["h2"] as? String, "201")
        try t.expectEqual(awg["h4"] as? String, "203-204")
        try t.expectEqual(awg["i1"] as? String, "<b 0x0844818000010003><r 12>")
        try t.expectEqual(awg["i2"] as? String, "<c><t><r 10>")
        try t.expectEqual(awg["i3"] as? String, "")
        try t.expect(awg["amneziawg"] == nil, "AWG fields must live at endpoint root")

        // Groups and pruning
        let autoATag = try requireValue(compiled.subscriptionAutoTags[fixture.subAID], "Sub A auto tag")
        try t.expectEqual(autoATag, "sub_\(shortID(fixture.subAID))__auto")
        let autoA = try requireValue(outboundsByTag[autoATag], "Sub A urltest")
        try t.expectEqual(autoA["type"] as? String, "urltest")
        try t.expectEqual(autoA["url"] as? String, "https://www.gstatic.com/generate_204")
        try t.expectEqual(autoA["interval"] as? String, "10m")
        try t.expectEqual(autoA["idle_timeout"] as? String, "30m")
        let autoMembers = try requireValue(autoA["outbounds"] as? [String], "Sub A auto members")
        try t.expect(autoMembers.contains(vlessTag))
        try t.expect(autoMembers.contains(try tag("vmess")))
        for subscriptionID in [fixture.subBID, fixture.subCID, fixture.subDID, fixture.subFID] {
            try t.expect(
                compiled.subscriptionAutoTags[subscriptionID] == nil,
                "urltest must only be created for explicit auto links"
            )
            try t.expect(
                !outbounds.contains(where: {
                    ($0["tag"] as? String) == "sub_\(shortID(subscriptionID))__auto"
                }),
                "unused urltest group must be pruned"
            )
        }

        let selectATag = try requireValue(compiled.subscriptionSelectTags[fixture.subAID], "Sub A select tag")
        try t.expectEqual(selectATag, "sub_\(shortID(fixture.subAID))__select")
        let selectA = try requireValue(outboundsByTag[selectATag], "Sub A selector")
        try t.expectEqual(selectA["type"] as? String, "selector")
        try t.expectEqual(selectA["default"] as? String, vlessTag)

        let selectBTag = try requireValue(compiled.subscriptionSelectTags[fixture.subBID], "Sub B select tag")
        let selectB = try requireValue(outboundsByTag[selectBTag], "Sub B selector")
        try t.expectEqual(selectB["default"] as? String, wgTag)
        try t.expectEqual(selectB["outbounds"] as? [String], [wgTag])

        let globalProxy = try requireValue(outboundsByTag["global-proxy"], "global-proxy")
        try t.expectEqual(globalProxy["type"] as? String, "selector")
        try t.expectEqual(globalProxy["default"] as? String, autoATag)
        let globalMembers = try requireValue(globalProxy["outbounds"] as? [String], "global-proxy members")
        try t.expect(globalMembers.contains(autoATag))
        try t.expect(globalMembers.contains("direct"))
        try t.expect(!globalMembers.contains("global-proxy"), "global-proxy must not reference itself")

        let direct = try requireValue(outboundsByTag["direct"], "direct outbound")
        try t.expectEqual(direct["type"] as? String, "direct")

        // Route rules and priority ordering
        let route = try requireDictionary(json["route"], "route")
        try t.expectEqual(route["auto_detect_interface"] as? Bool, true)
        try t.expectEqual(route["default_domain_resolver"] as? String, "dns-bootstrap")
        try t.expectEqual(route["final"] as? String, "global-proxy")

        let routeRules = try dictionaryArray(route["rules"], "route.rules")
        try t.expect(routeRules.count >= 10)
        try t.expectEqual(routeRules[0]["action"] as? String, "sniff")
        try t.expectEqual(routeRules[1]["protocol"] as? String, "dns")
        try t.expectEqual(routeRules[1]["action"] as? String, "hijack-dns")
        try t.expectEqual(routeRules[2]["ip_is_private"] as? Bool, true)
        try t.expectEqual(routeRules[2]["outbound"] as? String, "direct")

        // Combined App + Domain rule comes before generic per-app rules.
        let combined = routeRules[3]
        try t.expectEqual(combined["domain_suffix"] as? [String], ["openai.com", "chatgpt.com"])
        try t.expectEqual(
            combined["process_path"] as? [String],
            ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"]
        )
        try t.expectEqual(combined["outbound"] as? String, awgTag)

        let combinedIndex = 3
        let telegramIndex = try requireIndex(
            in: routeRules,
            where: { $0["outbound"] as? String == autoATag && $0["process_path_regex"] != nil }
        )
        let discordIndex = try requireIndex(
            in: routeRules,
            where: { $0["outbound"] as? String == wgTag && $0["process_path_regex"] != nil }
        )
        try t.expect(combinedIndex < telegramIndex)
        try t.expect(combinedIndex < discordIndex)

        let telegramRule = routeRules[telegramIndex]
        try t.expectEqual(
            telegramRule["process_path_regex"] as? [String],
            [#"^/Applications/Telegram\.app/"#]
        )

        let discordRule = routeRules[discordIndex]
        try t.expectEqual(
            discordRule["process_path_regex"] as? [String],
            [#"^/Applications/Discord\.app/"#]
        )

        let safariRule = try requireValue(
            routeRules.first(where: {
                ($0["process_path_regex"] as? [String]) == SystemAppPreset.safariWebKit.processPathRegexes
            }),
            "Safari preset rule"
        )
        try t.expectEqual(safariRule["outbound"] as? String, "direct")

        let processNameRule = try requireValue(
            routeRules.first(where: { ($0["process_name"] as? [String]) == ["curl"] }),
            "process_name rule"
        )
        try t.expectEqual(processNameRule["outbound"] as? String, "direct")

        let directHostRule = try requireValue(
            routeRules.first(where: {
                ($0["domain_suffix"] as? [String]) == ["direct.example", "local.example"]
            }),
            "direct host rule"
        )
        try t.expectEqual(directHostRule["outbound"] as? String, "direct")

        let rejectRule = try requireValue(
            routeRules.first(where: {
                ($0["domain_suffix"] as? [String]) == ["blocked.example"]
            }),
            "reject host rule"
        )
        try t.expectEqual(rejectRule["action"] as? String, "reject")
        try t.expect(rejectRule["outbound"] == nil, "reject rule must not use legacy block outbound")

        let ruleSetHostRule = try requireValue(
            routeRules.first(where: {
                ($0["rule_set"] as? [String]) == ["geosite-openai"]
            }),
            "rule_set host rule"
        )
        try t.expectEqual(ruleSetHostRule["outbound"] as? String, autoATag)

        let portRule = try requireValue(
            routeRules.first(where: { ($0["port"] as? [Int]) == [443] }),
            "port host rule"
        )
        try t.expectEqual(portRule["port_range"] as? [String], ["8443:8445"])
        try t.expectEqual(portRule["outbound"] as? String, "global-proxy")

        let routeRuleSets = try dictionaryArray(route["rule_set"], "route.rule_set")
        try t.expectEqual(routeRuleSets.count, 2)
        let openaiRS = try requireValue(
            routeRuleSets.first(where: { ($0["tag"] as? String) == "geosite-openai" }),
            "geosite-openai rule set"
        )
        try t.expectEqual(openaiRS["type"] as? String, "local")
        try t.expectEqual(
            openaiRS["path"] as? String,
            fixture.ruleSetsDirectory.appendingPathComponent("geosite-openai.json").path
        )

        // Services and experimental
        let services = try dictionaryArray(json["services"], "services")
        try t.expect(
            services.isEmpty,
            "services must not include oom-killer on darwin without cgo"
        )

        let lx = try requireDictionary(json["lx"], "lx")
        let lxWG = try requireDictionary(lx["wg"], "lx.wg")
        let lxIdle = try requireDictionary(lxWG["idle"], "lx.wg.idle")
        try t.expectEqual(lxIdle["suspend"] as? String, "30s")
        try t.expectEqual(lxIdle["suspend_reachable"] as? String, "5m")
        try t.expectEqual(lxIdle["teardown"] as? String, "10m")
        try t.expectEqual(lxIdle["lazy_build"] as? Bool, true)
        try t.expectEqual(lxIdle["build_max"] as? Int, 4)
        try t.expectEqual(lxIdle["build_overflow"] as? String, "wait")
        let lxBuffers = try requireDictionary(lxWG["buffers"], "lx.wg.buffers")
        try t.expectEqual(lxBuffers["read_datagram_count"] as? Int, 16)
        try t.expectEqual(lxBuffers["send_by_mtu"] as? Bool, true)

        let experimental = try requireDictionary(json["experimental"], "experimental")
        let clashAPI = try requireDictionary(experimental["clash_api"], "clash_api")
        try t.expectEqual(clashAPI["external_controller"] as? String, "127.0.0.1:19090")
        try t.expectEqual(clashAPI["secret"] as? String, fixture.clashSecret)

        let cacheFile = try requireDictionary(experimental["cache_file"], "cache_file")
        try t.expectEqual(cacheFile["enabled"] as? Bool, true)
        try t.expectEqual(cacheFile["path"] as? String, fixture.cacheFilePath)
        try t.expectEqual(cacheFile["store_fakeip"] as? Bool, true)

        // Integration: real binary validation
        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )

    }

    t.test("SingBoxConfigCompiler: memory tuning fields and FakeIP cache flags") {
        let fixture = try makeCompilerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        let tunCompiled = try SingBoxConfigCompiler.compile(
            config: fixture.config,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        let tunJSON = try parseJSONObject(tunCompiled.jsonData)
        let tunInbounds = try dictionaryArray(
            tunJSON["inbounds"],
            "tun inbounds"
        )
        let tun = try requireValue(
            tunInbounds.first(where: { $0["type"] as? String == "tun" }),
            "tun inbound"
        )
        try t.expectEqual(tun["mtu"] as? Int, 4064)
        try t.expectEqual(tun["udp_timeout"] as? String, "2m")

        let tunLog = try requireDictionary(tunJSON["log"], "tun log")
        try t.expectEqual(tunLog["level"] as? String, "warn")

        let tunDNS = try requireDictionary(tunJSON["dns"], "tun dns")
        let tunDNSServers = try dictionaryArray(
            tunDNS["servers"],
            "tun dns.servers"
        )
        let fakeIP = try requireValue(
            tunDNSServers.first(where: { $0["tag"] as? String == "dns-fakeip" }),
            "dns-fakeip"
        )
        try t.expectEqual(fakeIP["inet4_range"] as? String, "198.18.0.0/16")
        try t.expectEqual(fakeIP["inet6_range"] as? String, "fc00::/113")

        let tunExperimental = try requireDictionary(
            tunJSON["experimental"],
            "tun experimental"
        )
        let tunCache = try requireDictionary(
            tunExperimental["cache_file"],
            "tun cache_file"
        )
        try t.expectEqual(tunCache["store_fakeip"] as? Bool, true)

        let tunCheck = try runSingBoxCheck(
            jsonData: tunCompiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            tunCheck.status,
            0,
            "sing-box check failed for P1 tuning fields:\n\(tunCheck.output)"
        )

        var systemProxyConfig = fixture.config
        systemProxyConfig.settings.tunnelMode = .systemProxy
        let systemProxyCompiled = try SingBoxConfigCompiler.compile(
            config: systemProxyConfig,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        let systemProxyJSON = try parseJSONObject(systemProxyCompiled.jsonData)
        let systemProxyExperimental = try requireDictionary(
            systemProxyJSON["experimental"],
            "systemProxy experimental"
        )
        let systemProxyCache = try requireDictionary(
            systemProxyExperimental["cache_file"],
            "systemProxy cache_file"
        )
        try t.expectEqual(systemProxyCache["store_fakeip"] as? Bool, false)

        let systemProxyCheck = try runSingBoxCheck(
            jsonData: systemProxyCompiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            systemProxyCheck.status,
            0,
            "sing-box check failed for systemProxy cache flags:\n\(systemProxyCheck.output)"
        )
    }

    t.test("SingBoxConfigCompiler: lx.wg idle and buffers require endpoints") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let subscriptionID = UUID(
            uuidString: "89898989-8989-4989-8989-898989898989"
        )!
        let node = ServerNode(
            name: "WireGuard LX",
            proto: .wireguard,
            server: "192.0.2.50",
            port: 51820,
            wireGuard: WireGuardConfig(
                privateKey: "usPnwgHGqzDYkuwUcDe4nXqj6ZyxL3g0uNwwcsSjqcs=",
                peerPublicKey: "xlTvw9l0d9JrgoGuqTNIcl4MCnEa/MSeC52DrCHxw3A=",
                preSharedKey: "hHv0e7RbIHsa1BgrTXOXC4JqCGzCDPTwMQDQzG/x10s=",
                localAddresses: ["10.66.66.2/32"],
                mtu: 1280,
                reserved: [1, 2, 3]
            )
        )
        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: true,
                mixedProxyPort: 2084,
                clashAPIPort: 19094
            ),
            subscriptions: [
                Subscription(
                    id: subscriptionID,
                    name: "WireGuard LX",
                    enabled: true,
                    nodes: [node]
                ),
            ],
            activeGlobalTarget: .subscriptionSelect(
                subscriptionID: subscriptionID
            )
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "wg-lx-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let endpoints = try dictionaryArray(json["endpoints"], "endpoints")
        try t.expectEqual(endpoints.count, 1)

        let lx = try requireDictionary(json["lx"], "lx")
        let wg = try requireDictionary(lx["wg"], "lx.wg")
        let idle = try requireDictionary(wg["idle"], "lx.wg.idle")
        try t.expectEqual(idle["suspend"] as? String, "30s")
        try t.expectEqual(idle["suspend_reachable"] as? String, "5m")
        try t.expectEqual(idle["teardown"] as? String, "10m")
        try t.expectEqual(idle["lazy_build"] as? Bool, true)
        try t.expectEqual(idle["build_max"] as? Int, 4)
        try t.expectEqual(idle["build_overflow"] as? String, "wait")

        let buffers = try requireDictionary(
            wg["buffers"],
            "lx.wg.buffers"
        )
        try t.expectEqual(buffers["read_datagram_count"] as? Int, 16)
        try t.expectEqual(buffers["send_by_mtu"] as? Bool, true)

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed for lx config:\n\(checkResult.output)"
        )
    }

    t.test("SingBoxConfigCompiler: systemProxy mode, no proxy, appOnly and no FakeIP") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let settings = AppSettings(
            tunnelMode: .systemProxy,
            routingMode: .appOnly,
            defaultUnmatchedDirect: true,
            memoryLimitMB: 64,
            gogc: 100,
            mixedProxyPort: 2081,
            clashAPIPort: 19091,
            tunInterfaceName: "utun99",
            dns: DNSConfig(
                enableFakeIP: true,
                directDNSServer: "local",
                remoteDNSServer: "https://1.1.1.1/dns-query",
                bootstrapDNS: "local",
                fakeIPBypassDomains: ["local", "lan"]
            )
        )
        let config = NativeVPNConfig(
            settings: settings,
            activeGlobalTarget: .direct,
            hostRules: [
                HostRule(
                    name: "Ignored in appOnly",
                    matchKind: .domainSuffix,
                    values: ["should-not-compile.example"],
                    target: .block
                ),
            ]
        )

        let compiled = try SingBoxConfigCompiler().compile(
            config: config,
            clashAPISecret: "no-proxy-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)

        let inbounds = try dictionaryArray(json["inbounds"], "inbounds")
        try t.expectEqual(inbounds.count, 1)
        try t.expectEqual(inbounds[0]["type"] as? String, "mixed")
        try t.expectEqual(inbounds[0]["listen_port"] as? Int, 2081)

        let endpoints = try dictionaryArray(json["endpoints"], "endpoints")
        try t.expect(endpoints.isEmpty, "systemProxy config must not compile endpoints")
        try t.expect(
            json["lx"] == nil,
            "lx configuration must be omitted when there are no endpoints"
        )

        let dns = try requireDictionary(json["dns"], "dns")
        let servers = try dictionaryArray(dns["servers"], "dns.servers")
        try t.expect(!servers.contains(where: { $0["tag"] as? String == "dns-fakeip" }))
        let remoteDNS = try requireValue(servers.first(where: { $0["tag"] as? String == "dns-remote" }), "dns-remote")
        try t.expectEqual(remoteDNS["detour"] as? String, "direct")
        try t.expectEqual(dns["final"] as? String, "dns-direct")

        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
        try t.expect(!outbounds.contains(where: { $0["type"] as? String == "urltest" }))
        let globalProxy = try requireValue(
            outbounds.first(where: { $0["tag"] as? String == "global-proxy" }),
            "global-proxy"
        )
        try t.expectEqual(globalProxy["outbounds"] as? [String], ["direct"])
        try t.expectEqual(globalProxy["default"] as? String, "direct")

        let route = try requireDictionary(json["route"], "route")
        try t.expectEqual(route["final"] as? String, "direct")
        try t.expectEqual(route["default_domain_resolver"] as? String, "dns-bootstrap")
        let rules = try dictionaryArray(route["rules"], "route.rules")
        try t.expectEqual(rules.count, 3)
        try t.expect(
            !rules.contains(where: {
                ($0["domain_suffix"] as? [String]) == ["should-not-compile.example"]
            }),
            "host rules must be skipped in appOnly mode"
        )

        let experimental = try requireDictionary(json["experimental"], "experimental")
        let cacheFile = try requireDictionary(experimental["cache_file"], "cache_file")
        try t.expectEqual(cacheFile["store_fakeip"] as? Bool, false)

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )

    }

    t.test("SingBoxConfigCompiler: urltest uses configured ping URL and safe fallbacks") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let subscription = Subscription(
            name: "Ping URL Subscription",
            url: "https://ping.example.com/subscription",
            nodes: [
                ServerNode(
                    name: "Ping Node",
                    proto: .vless,
                    server: "198.51.100.60",
                    port: 443,
                    uuid: "b831381d-6324-4d53-ad4f-8cda48b30819"
                ),
            ]
        )

        func compiledUrlTestURL(_ pingTestURL: String?) throws -> String? {
            var settings = AppSettings()
            settings.pingTestURL = pingTestURL
            let config = NativeVPNConfig(
                settings: settings,
                subscriptions: [subscription],
                activeGlobalTarget: .subscriptionAuto(
                    subscriptionID: subscription.id
                )
            )
            let compiled = try SingBoxConfigCompiler.compile(
                config: config,
                clashAPISecret: "ping-url-secret",
                cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
                ruleSetsDirectory: tempDirectory.path
            )
            let json = try parseJSONObject(compiled.jsonData)
            let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
            let urltest = try requireValue(
                outbounds.first(where: { $0["type"] as? String == "urltest" }),
                "urltest outbound"
            )
            return urltest["url"] as? String
        }

        try t.expectEqual(
            try compiledUrlTestURL("  https://ping.example.com/generate_204  "),
            "https://ping.example.com/generate_204"
        )
        try t.expectEqual(
            try compiledUrlTestURL(nil),
            AppSettings.defaultPingTestURL
        )
        try t.expectEqual(
            try compiledUrlTestURL("   "),
            AppSettings.defaultPingTestURL
        )
        try t.expectEqual(
            try compiledUrlTestURL("ping.example.com/generate_204"),
            AppSettings.defaultPingTestURL
        )
        try t.expectEqual(
            try compiledUrlTestURL("ftp://ping.example.com/generate_204"),
            AppSettings.defaultPingTestURL
        )
    }

    t.test("NativeVPNConfig.defaultRuleSets: combined AI and Apple rules") {
        let definitions = NativeVPNConfig.defaultRuleSets()

        let ai = try requireValue(
            definitions.first(where: { $0.tag == "geosite-ai" }),
            "geosite-ai rule set"
        )
        try t.expectEqual(
            ai.displayName,
            "AI Services (OpenAI, Claude, Gemini)"
        )
        try t.expectEqual(
            ai.remoteURL,
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ai-!cn.srs"
        )
        try t.expectEqual(ai.enabled, false)

        let apple = try requireValue(
            definitions.first(where: { $0.tag == "geosite-apple" }),
            "geosite-apple rule set"
        )
        try t.expectEqual(
            apple.displayName,
            "Apple Services (iCloud, App Store, Apple ID)"
        )
        try t.expectEqual(
            apple.remoteURL,
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-apple.srs"
        )
        try t.expectEqual(apple.enabled, false)

        try t.expect(
            !definitions.contains(where: { $0.tag == "geosite-openai" }),
            "default rule sets must use the combined geosite-ai entry"
        )
    }

    t.test("SingBoxConfigCompiler: geosite-ru HostRule also covers .ru/.рф/.su TLDs") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: false,
                mixedProxyPort: 2083,
                clashAPIPort: 19093
            ),
            hostRules: [
                HostRule(
                    name: "Российские домены",
                    matchKind: .ruleSet,
                    values: ["geosite-ru"],
                    target: .direct
                ),
            ],
            ruleSets: [
                RuleSetDefinition(
                    tag: "geosite-ru",
                    displayName: "Российские домены (geosite-ru)",
                    remoteURL: "https://example.invalid/geosite-ru.srs",
                    enabled: true
                ),
            ]
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "geosite-ru-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let route = try requireDictionary(json["route"], "route")
        let rules = try dictionaryArray(route["rules"], "route.rules")
        let routeRuleSets = try dictionaryArray(route["rule_set"], "route.rule_set")

        let ruleSetIndex = try requireIndex(in: rules, where: {
            ($0["rule_set"] as? [String]) == ["geosite-ru"]
                && ($0["outbound"] as? String) == "direct"
        })
        let tldIndex = try requireIndex(in: rules, where: {
            ($0["domain_suffix"] as? [String]) == ["ru", "xn--p1ai", "su"]
                && ($0["outbound"] as? String) == "direct"
        })
        try t.expect(
            ruleSetIndex < tldIndex,
            "geosite-ru TLD fallback must immediately follow its rule_set rule"
        )
        try t.expectEqual(
            rules.filter { ($0["rule_set"] as? [String]) == ["geosite-ru"] }.count,
            1,
            "geosite-ru must not be emitted twice for an explicit HostRule"
        )
        try t.expectEqual(
            rules.filter {
                ($0["domain_suffix"] as? [String]) == ["ru", "xn--p1ai", "su"]
            }.count,
            1,
            "RU TLD fallback must be emitted once"
        )
        try t.expect(
            routeRuleSets.contains(where: { ($0["tag"] as? String) == "geosite-ru" }),
            "geosite-ru must be registered in route.rule_set"
        )
    }

    t.test("SingBoxConfigCompiler: geosite-cn and geosite-ir also cover .cn/.ir TLDs") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let chinaRuleSet = RuleSetDefinition(
            tag: "geosite-cn",
            displayName: "Китайские домены (geosite-cn)",
            remoteURL: "https://example.invalid/geosite-cn.srs",
            enabled: true
        )
        let iranRuleSet = RuleSetDefinition(
            tag: "geosite-ir",
            displayName: "Иранские домены (geosite-ir)",
            remoteURL: "https://example.invalid/geosite-ir.srs",
            enabled: true
        )
        try t.expectEqual(chinaRuleSet.effectiveTarget, .direct)
        try t.expectEqual(iranRuleSet.effectiveTarget, .direct)

        let hostRuleConfig = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: false,
                mixedProxyPort: 2084,
                clashAPIPort: 19094
            ),
            hostRules: [
                HostRule(
                    name: "Китайские домены",
                    matchKind: .ruleSet,
                    values: ["geosite-cn"],
                    target: .direct
                ),
                HostRule(
                    name: "Иранские домены",
                    matchKind: .ruleSet,
                    values: ["geosite-ir"],
                    target: .direct
                ),
            ],
            ruleSets: [chinaRuleSet, iranRuleSet]
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: hostRuleConfig,
            clashAPISecret: "geosite-cn-ir-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let route = try requireDictionary(json["route"], "route")
        let rules = try dictionaryArray(route["rules"], "route.rules")
        let routeRuleSets = try dictionaryArray(route["rule_set"], "route.rule_set")

        let cnRuleIndex = try requireIndex(in: rules, where: {
            ($0["rule_set"] as? [String]) == ["geosite-cn"]
                && ($0["outbound"] as? String) == "direct"
        })
        let cnTldIndex = try requireIndex(in: rules, where: {
            ($0["domain_suffix"] as? [String]) == ["cn"]
                && ($0["outbound"] as? String) == "direct"
        })
        try t.expect(
            cnTldIndex == cnRuleIndex + 1,
            "geosite-cn HostRule must be followed by its .cn TLD fallback"
        )

        let irRuleIndex = try requireIndex(in: rules, where: {
            ($0["rule_set"] as? [String]) == ["geosite-ir"]
                && ($0["outbound"] as? String) == "direct"
        })
        let irTldIndex = try requireIndex(in: rules, where: {
            ($0["domain_suffix"] as? [String]) == ["ir"]
                && ($0["outbound"] as? String) == "direct"
        })
        try t.expect(
            irTldIndex == irRuleIndex + 1,
            "geosite-ir HostRule must be followed by its .ir TLD fallback"
        )
        try t.expect(
            routeRuleSets.contains(where: { ($0["tag"] as? String) == "geosite-cn" })
                && routeRuleSets.contains(where: { ($0["tag"] as? String) == "geosite-ir" }),
            "CN and IR rule sets must be registered in route.rule_set"
        )

        // Also verify the auto-emitted fallback branch (enabled Rule-Sets without HostRules).
        let autoEmitConfig = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: false,
                mixedProxyPort: 2084,
                clashAPIPort: 19094
            ),
            hostRules: [],
            ruleSets: [chinaRuleSet, iranRuleSet]
        )
        let autoCompiled = try SingBoxConfigCompiler.compile(
            config: autoEmitConfig,
            clashAPISecret: "geosite-cn-ir-auto-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("auto-cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let autoJSON = try parseJSONObject(autoCompiled.jsonData)
        let autoRoute = try requireDictionary(autoJSON["route"], "route")
        let autoRules = try dictionaryArray(autoRoute["rules"], "route.rules")
        let autoCnIndex = try requireIndex(in: autoRules, where: {
            ($0["rule_set"] as? [String]) == ["geosite-cn"]
        })
        try t.expect(
            autoRules.indices.contains(autoCnIndex + 1)
                && (autoRules[autoCnIndex + 1]["domain_suffix"] as? [String]) == ["cn"],
            "auto-emitted geosite-cn must be followed by .cn TLD fallback"
        )
        let autoIrIndex = try requireIndex(in: autoRules, where: {
            ($0["rule_set"] as? [String]) == ["geosite-ir"]
        })
        try t.expect(
            autoRules.indices.contains(autoIrIndex + 1)
                && (autoRules[autoIrIndex + 1]["domain_suffix"] as? [String]) == ["ir"],
            "auto-emitted geosite-ir must be followed by .ir TLD fallback"
        )
    }

    t.test("SingBoxConfigCompiler: local .srs cache is scoped to the remote URL hash") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let ruleSetsDirectory = tempDirectory.appendingPathComponent(
            "rulesets",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: ruleSetsDirectory,
            withIntermediateDirectories: true
        )

        let subscriptionID = UUID(
            uuidString: "90909090-9090-4090-8090-909090909090"
        )!
        let node = ServerNode(
            name: "Local Rule Set Node",
            proto: .http,
            server: "198.51.100.60",
            port: 8080,
            password: "local-srs-password",
            username: "local-srs"
        )
        let originalURL = "https://example.invalid/geosite-local.srs"
        let changedURL = "https://example.invalid/geosite-local-v2.srs"
        let ruleSet = RuleSetDefinition(
            tag: "geosite-local",
            displayName: "Local SRS",
            remoteURL: originalURL,
            enabled: true,
            target: .direct
        )
        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: true,
                mixedProxyPort: 2085,
                clashAPIPort: 19095
            ),
            subscriptions: [
                Subscription(
                    id: subscriptionID,
                    name: "Local SRS",
                    enabled: true,
                    nodes: [node]
                ),
            ],
            activeGlobalTarget: .subscriptionSelect(
                subscriptionID: subscriptionID
            ),
            ruleSets: [ruleSet]
        )

        func compileRuleSets(remoteURL: String) throws -> [String: Any] {
            var updatedConfig = config
            updatedConfig.ruleSets[0].remoteURL = remoteURL
            let compiled = try SingBoxConfigCompiler.compile(
                config: updatedConfig,
                clashAPISecret: "local-srs-secret",
                cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
                ruleSetsDirectory: ruleSetsDirectory.path
            )
            let json = try parseJSONObject(compiled.jsonData)
            let route = try requireDictionary(json["route"], "route")
            let dictionaries = try dictionaryArray(
                route["rule_set"],
                "route.rule_set"
            )
            let dictionary = try requireValue(
                dictionaries.first(where: {
                    ($0["tag"] as? String) == "geosite-local"
                }),
                "geosite-local rule set"
            )
            return [
                "compiled": compiled,
                "json": json,
                "ruleSet": dictionary,
            ]
        }

        let srsData = try requireValue(
            Data(
                base64Encoded: "U1JTAnjaYmRgYmBkAAMBCINx1apVPLn5yXqpOQW5iRWpXP8ZAAEAAP//TcwHgw=="
            ),
            "valid SRS fixture"
        )

        // A legacy un-hashed <tag>.srs file must never override the configured URL.
        let staleUnhashedURL = ruleSetsDirectory.appendingPathComponent(
            "geosite-local.srs"
        )
        try srsData.write(to: staleUnhashedURL, options: .atomic)

        let remoteCompiled = try compileRuleSets(remoteURL: originalURL)
        let remoteRuleSet = try requireDictionary(
            remoteCompiled["ruleSet"],
            "remote rule set"
        )
        try t.expectEqual(remoteRuleSet["type"] as? String, "remote")
        try t.expectEqual(remoteRuleSet["url"] as? String, originalURL)

        let originalFileName = try requireValue(
            SingBoxConfigCompiler.cachedRemoteRuleSetFileName(
                tag: "geosite-local",
                remoteURL: originalURL
            ),
            "hash-scoped rule-set filename"
        )
        try t.expect(
            originalFileName.hasPrefix("geosite-local-")
                && originalFileName.hasSuffix(".srs"),
            "cache filename must contain tag and URL hash"
        )
        let cachedOriginalURL = ruleSetsDirectory.appendingPathComponent(
            originalFileName
        )
        try srsData.write(to: cachedOriginalURL, options: .atomic)

        let localCompiled = try compileRuleSets(remoteURL: originalURL)
        let localRuleSet = try requireDictionary(
            localCompiled["ruleSet"],
            "local rule set"
        )
        try t.expectEqual(localRuleSet["type"] as? String, "local")
        try t.expectEqual(localRuleSet["format"] as? String, "binary")
        try t.expectEqual(localRuleSet["path"] as? String, cachedOriginalURL.path)

        let changedURLCompiled = try compileRuleSets(remoteURL: changedURL)
        let changedRuleSet = try requireDictionary(
            changedURLCompiled["ruleSet"],
            "rule set after URL change"
        )
        try t.expectEqual(
            changedRuleSet["type"] as? String,
            "remote",
            "changed remoteURL must not reuse the old URL-scoped cache"
        )
        try t.expectEqual(changedRuleSet["url"] as? String, changedURL)
        let changedFileName = try requireValue(
            SingBoxConfigCompiler.cachedRemoteRuleSetFileName(
                tag: "geosite-local",
                remoteURL: changedURL
            ),
            "changed rule-set filename"
        )
        try t.expect(
            changedFileName != originalFileName,
            "different remote URLs must produce different cache filenames"
        )

        let compiled = try requireValue(
            localCompiled["compiled"] as? CompiledSingBoxConfig,
            "local compiled config"
        )
        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed for local .srs:\n\(checkResult.output)"
        )
    }

    t.test("CoreMemoryPolicy: soft GOMEMLIMIT stays below the clamped RAM limit") {
        try t.expectEqual(CoreMemoryPolicy.clampedMemoryLimitMB(1), 32)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 32), 24)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 64), 48)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 96), 72)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 128), 96)
    }

    t.test("SingBoxConfigCompiler: globalProxy fallback uses selected/first subscription without urltest") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let subscriptionID = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!
        let node = ServerNode(
            name: "Fallback HTTP",
            proto: .http,
            server: "198.51.100.77",
            port: 8080,
            password: "secret",
            username: "fallback"
        )
        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: true,
                mixedProxyPort: 2082,
                clashAPIPort: 19092
            ),
            subscriptions: [
                Subscription(
                    id: subscriptionID,
                    name: "Fallback",
                    enabled: true,
                    nodes: [node],
                    selectedNodeKey: node.nodeKey
                ),
            ],
            activeGlobalTarget: .globalProxy
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "fallback-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
        let nodeTag = try requireValue(compiled.outboundTagsByNodeKey[node.nodeKey], "fallback node tag")

        try t.expect(!outbounds.contains(where: { $0["type"] as? String == "urltest" }))
        let globalProxy = try requireValue(
            outbounds.first(where: { $0["tag"] as? String == "global-proxy" }),
            "global-proxy"
        )
        let members = try requireValue(globalProxy["outbounds"] as? [String], "global-proxy members")
        try t.expect(members.contains(nodeTag))
        try t.expectEqual(globalProxy["default"] as? String, nodeTag)
        try t.expectEqual(compiled.subscriptionAutoTags[subscriptionID], nil)
        try t.expectEqual(
            compiled.subscriptionSelectTags[subscriptionID],
            "sub_\(shortID(subscriptionID))__select"
        )
    }

    t.test("SingBoxConfigCompiler: specificServer fallbackToSubAuto creates urltest and falls back") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let subscriptionID = UUID(uuidString: "88888888-8888-4888-8888-888888888888")!
        let nodeA = ServerNode(
            name: "Fallback Node A",
            proto: .http,
            server: "198.51.100.81",
            port: 8080,
            password: "a",
            username: "a"
        )
        let nodeB = ServerNode(
            name: "Fallback Node B",
            proto: .http,
            server: "198.51.100.82",
            port: 8080,
            password: "b",
            username: "b"
        )
        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: true,
                mixedProxyPort: 2083,
                clashAPIPort: 19093
            ),
            subscriptions: [
                Subscription(
                    id: subscriptionID,
                    name: "Fallback Subscription",
                    enabled: true,
                    nodes: [nodeA, nodeB]
                ),
            ],
            activeGlobalTarget: .subscriptionSelect(subscriptionID: subscriptionID),
            appRules: [
                AppRule(
                    displayName: "Existing node with fallback",
                    matchType: .processName("existing-node"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: nodeA.nodeKey,
                        fallbackToSubAuto: true
                    )
                ),
                AppRule(
                    displayName: "Missing node with fallback",
                    matchType: .processName("missing-node"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: "missing-node-key",
                        fallbackToSubAuto: true
                    )
                ),
            ]
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "fallback-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")

        let autoTag = try requireValue(compiled.subscriptionAutoTags[subscriptionID], "auto tag")
        let autoGroup = try requireValue(
            outbounds.first(where: { $0["tag"] as? String == autoTag }),
            "urltest group"
        )
        try t.expectEqual(autoGroup["type"] as? String, "urltest")
        let autoMembers = try requireValue(autoGroup["outbounds"] as? [String], "urltest members")
        let nodeATag = try requireValue(compiled.outboundTagsByNodeKey[nodeA.nodeKey], "node A tag")
        let nodeBTag = try requireValue(compiled.outboundTagsByNodeKey[nodeB.nodeKey], "node B tag")
        try t.expectEqual(autoMembers, [nodeATag, nodeBTag])

        let route = try requireDictionary(json["route"], "route")
        let rules = try dictionaryArray(route["rules"], "route.rules")
        let existingRule = try requireValue(
            rules.first(where: { ($0["process_name"] as? [String]) == ["existing-node"] }),
            "existing node rule"
        )
        try t.expectEqual(existingRule["outbound"] as? String, nodeATag)
        let missingRule = try requireValue(
            rules.first(where: { ($0["process_name"] as? [String]) == ["missing-node"] }),
            "missing node rule"
        )
        try t.expectEqual(missingRule["outbound"] as? String, autoTag)

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )
    }

    t.test("SingBoxConfigCompiler: missing specificServer without fallback blocks traffic") {
        let tempDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let subscriptionID = UUID(
            uuidString: "89898989-8989-4898-8989-898989898989"
        )!
        let existingNode = ServerNode(
            name: "Existing HTTP",
            proto: .http,
            server: "198.51.100.89",
            port: 8080,
            password: "existing",
            username: "existing"
        )
        let missingNodeKey = "removed-server-node-key"
        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .systemProxy,
                routingMode: .rule,
                defaultUnmatchedDirect: false,
                mixedProxyPort: 2084,
                clashAPIPort: 19094
            ),
            subscriptions: [
                Subscription(
                    id: subscriptionID,
                    name: "Changed Subscription",
                    enabled: true,
                    nodes: [existingNode]
                ),
            ],
            activeGlobalTarget: .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: missingNodeKey,
                fallbackToSubAuto: false
            ),
            appRules: [
                AppRule(
                    displayName: "Existing specific server",
                    matchType: .processName("existing-specific"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: existingNode.nodeKey,
                        fallbackToSubAuto: false
                    )
                ),
                AppRule(
                    displayName: "Removed specific server",
                    matchType: .processName("removed-specific"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: missingNodeKey,
                        fallbackToSubAuto: false
                    )
                ),
            ]
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "missing-specific-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
        let globalProxy = try requireValue(
            outbounds.first(where: { $0["tag"] as? String == "global-proxy" }),
            "global-proxy"
        )
        let members = try requireValue(
            globalProxy["outbounds"] as? [String],
            "global-proxy members"
        )
        try t.expectEqual(globalProxy["default"] as? String, "block")
        try t.expect(members.contains("block"), "global-proxy must include the block outbound")
        try t.expect(
            !members.contains("direct"),
            "missing selected server must not expose direct as a global-proxy route"
        )
        let blockOutbound = try requireValue(
            outbounds.first(where: { $0["tag"] as? String == "block" }),
            "block outbound"
        )
        try t.expectEqual(blockOutbound["type"] as? String, "block")

        let route = try requireDictionary(json["route"], "route")
        try t.expectEqual(route["final"] as? String, "global-proxy")
        let rules = try dictionaryArray(route["rules"], "route.rules")
        let existingRule = try requireValue(
            rules.first(where: {
                ($0["process_name"] as? [String]) == ["existing-specific"]
            }),
            "existing server rule"
        )
        let existingTag = try requireValue(
            compiled.outboundTagsByNodeKey[existingNode.nodeKey],
            "existing server tag"
        )
        try t.expectEqual(existingRule["outbound"] as? String, existingTag)

        let removedRule = try requireValue(
            rules.first(where: {
                ($0["process_name"] as? [String]) == ["removed-specific"]
            }),
            "removed server rule"
        )
        try t.expectEqual(removedRule["action"] as? String, "reject")
        try t.expect(
            removedRule["outbound"] == nil,
            "missing specificServer must reject instead of routing direct"
        )
        try t.expect(
            compiled.warnings.contains(where: {
                $0.contains(missingNodeKey) && $0.contains("blocking traffic")
            }),
            "compiler must emit an explicit warning for the blocked route"
        )

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )

        var blockedOnlyConfig = config
        blockedOnlyConfig.appRules = [
            AppRule(
                displayName: "Only removed server",
                matchType: .processName("only-removed-specific"),
                target: .specificServer(
                    subscriptionID: subscriptionID,
                    nodeKey: missingNodeKey,
                    fallbackToSubAuto: false
                )
            ),
        ]
        let blockedOnlyCompiled = try SingBoxConfigCompiler.compile(
            config: blockedOnlyConfig,
            clashAPISecret: "blocked-only-secret",
            cacheFilePath: tempDirectory.appendingPathComponent("blocked-cache.db").path,
            ruleSetsDirectory: tempDirectory.path
        )
        let blockedOnlyJSON = try parseJSONObject(blockedOnlyCompiled.jsonData)
        let blockedOnlyOutbounds = try dictionaryArray(
            blockedOnlyJSON["outbounds"],
            "outbounds"
        )
        let blockedOnlyGlobal = try requireValue(
            blockedOnlyOutbounds.first(where: {
                ($0["tag"] as? String) == "global-proxy"
            }),
            "blocked-only global-proxy"
        )
        try t.expectEqual(blockedOnlyGlobal["default"] as? String, "block")
        try t.expectEqual(
            blockedOnlyGlobal["outbounds"] as? [String],
            ["block"],
            "without any compiled server, global-proxy must fail closed through block"
        )
        let blockedOnlyDNS = try requireDictionary(
            blockedOnlyJSON["dns"],
            "blocked-only dns"
        )
        let blockedOnlyDNSServers = try dictionaryArray(
            blockedOnlyDNS["servers"],
            "blocked-only dns.servers"
        )
        let blockedOnlyRemoteDNS = try requireValue(
            blockedOnlyDNSServers.first(where: {
                ($0["tag"] as? String) == "dns-remote"
            }),
            "blocked-only dns-remote"
        )
        try t.expectEqual(
            blockedOnlyRemoteDNS["detour"] as? String,
            "vpn-outbound",
            "remote DNS must not leak direct when the selected server is missing"
        )
        let blockedOnlyCheck = try runSingBoxCheck(
            jsonData: blockedOnlyCompiled.jsonData,
            temporaryDirectory: tempDirectory
        )
        try t.expectEqual(
            blockedOnlyCheck.status,
            0,
            "sing-box check failed for fail-closed config:\n\(blockedOnlyCheck.output)"
        )
    }

    t.test("SingBoxConfigCompiler: fail-closed for unresolved Auto/Select/Fallback, malformed VLESS, and local remoteDNS") {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nativevpn-failclosed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let disabledSubID = UUID()
        let malformedSubID = UUID()
        let malformedNode = ServerNode(
            name: "Broken VLESS",
            proto: .vless,
            server: "",
            port: 0,
            uuid: ""
        )
        let disabledSub = Subscription(
            id: disabledSubID,
            name: "Disabled Sub",
            enabled: false,
            nodes: [
                ServerNode(
                    name: "Valid But Disabled",
                    proto: .vless,
                    server: "1.2.3.4",
                    port: 443,
                    uuid: "11111111-1111-1111-1111-111111111111"
                ),
            ]
        )
        let malformedSub = Subscription(
            id: malformedSubID,
            name: "Malformed Sub",
            enabled: true,
            nodes: [malformedNode]
        )

        let targetsToVerify: [RouteTarget] = [
            .subscriptionAuto(subscriptionID: disabledSubID),
            .subscriptionSelect(subscriptionID: disabledSubID),
            .specificServer(subscriptionID: disabledSubID, nodeKey: "missing", fallbackToSubAuto: true),
            .specificServer(subscriptionID: malformedSubID, nodeKey: malformedNode.nodeKey, fallbackToSubAuto: true),
            .specificServer(subscriptionID: malformedSubID, nodeKey: malformedNode.nodeKey, fallbackToSubAuto: false),
        ]

        for target in targetsToVerify {
            var config = NativeVPNConfig()
            config.subscriptions = [disabledSub, malformedSub]
            config.activeGlobalTarget = target
            config.settings.dns.remoteDNSServer = "local"

            let compiled = try SingBoxConfigCompiler.compile(
                config: config,
                clashAPISecret: "fail-closed-secret",
                cacheFilePath: tempDirectory.appendingPathComponent("cache.db").path,
                ruleSetsDirectory: tempDirectory.path
            )
            let json = try parseJSONObject(compiled.jsonData)
            let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
            let globalProxy = try requireValue(
                outbounds.first(where: { ($0["tag"] as? String) == "global-proxy" }),
                "global-proxy"
            )
            try t.expectEqual(globalProxy["outbounds"] as? [String], ["block"])
            try t.expectEqual(globalProxy["default"] as? String, "block")

            let vpnOutbound = try requireValue(
                outbounds.first(where: { ($0["tag"] as? String) == "vpn-outbound" }),
                "vpn-outbound"
            )
            try t.expectEqual(vpnOutbound["outbounds"] as? [String], ["block"])
            try t.expectEqual(vpnOutbound["default"] as? String, "block")

            let dns = try requireDictionary(json["dns"], "dns")
            let dnsServers = try dictionaryArray(dns["servers"], "dns.servers")
            let remoteDNS = try requireValue(
                dnsServers.first(where: { ($0["tag"] as? String) == "dns-remote" }),
                "dns-remote"
            )
            try t.expectEqual(remoteDNS["type"] as? String, "https")
            try t.expectEqual(remoteDNS["detour"] as? String, "vpn-outbound")
        }
    }

    t.test("ConfigSanitizer: rejects tor, derp and executable_path at any depth") {
        let fixture = try makeSanitizerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        var torRoot = fixture.json
        var outbounds = try dictionaryArray(torRoot["outbounds"], "outbounds")
        outbounds.append(["type": "tor", "tag": "tor-out"])
        torRoot["outbounds"] = outbounds
        let torError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(torRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .forbiddenOutboundType = torError else {
            throw TestFailure("Expected forbiddenOutboundType, got \(torError)")
        }

        var derpRoot = fixture.json
        var endpoints = try dictionaryArray(derpRoot["endpoints"], "endpoints")
        endpoints.append(["type": "derp", "tag": "derp-out"])
        derpRoot["endpoints"] = endpoints
        let derpError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(derpRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .forbiddenOutboundType = derpError else {
            throw TestFailure("Expected forbiddenOutboundType for derp, got \(derpError)")
        }

        var executableRoot = fixture.json
        var experimental = try requireDictionary(executableRoot["experimental"], "experimental")
        experimental["executable_path"] = "/bin/sh"
        executableRoot["experimental"] = experimental
        let executableError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(executableRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .executablePathForbidden = executableError else {
            throw TestFailure("Expected executablePathForbidden, got \(executableError)")
        }
    }

    t.test("ConfigSanitizer: rejects non-approved inbounds and non-loopback mixed listen") {
        let fixture = try makeSanitizerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        var publicListenRoot = fixture.json
        var inbounds = try dictionaryArray(publicListenRoot["inbounds"], "inbounds")
        for index in inbounds.indices where inbounds[index]["type"] as? String == "mixed" {
            inbounds[index]["listen"] = "0.0.0.0"
        }
        publicListenRoot["inbounds"] = inbounds
        let listenError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(publicListenRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .forbiddenInboundListen = listenError else {
            throw TestFailure("Expected forbiddenInboundListen, got \(listenError)")
        }

        var inboundTypeRoot = fixture.json
        var typedInbounds = try dictionaryArray(inboundTypeRoot["inbounds"], "inbounds")
        typedInbounds.append([
            "type": "socks",
            "tag": "socks-in",
            "listen": "127.0.0.1",
            "listen_port": 1080,
        ])
        inboundTypeRoot["inbounds"] = typedInbounds
        let typeError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(inboundTypeRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .forbiddenInboundType = typeError else {
            throw TestFailure("Expected forbiddenInboundType, got \(typeError)")
        }
    }

    t.test("ConfigSanitizer: confines local rule_set paths and blocks traversal/symlink escape") {
        let fixture = try makeSanitizerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        var outsideRoot = fixture.json
        try replaceLocalRuleSetPath(in: &outsideRoot, with: "/etc/passwd")
        let outsideError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(outsideRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .ruleSetPathRejected = outsideError else {
            throw TestFailure("Expected ruleSetPathRejected, got \(outsideError)")
        }

        var traversalRoot = fixture.json
        let traversalPath = fixture.ruleSetsDirectory.path + "/../escape.json"
        try replaceLocalRuleSetPath(in: &traversalRoot, with: traversalPath)
        let traversalError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(traversalRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .pathTraversal = traversalError else {
            throw TestFailure("Expected pathTraversal, got \(traversalError)")
        }

        let symlinkURL = fixture.ruleSetsDirectory.appendingPathComponent("escape.json")
        try FileManager.default.createSymbolicLink(
            at: symlinkURL,
            withDestinationURL: URL(fileURLWithPath: "/etc/passwd")
        )
        var symlinkRoot = fixture.json
        try replaceLocalRuleSetPath(in: &symlinkRoot, with: symlinkURL.path)
        let symlinkError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                try serializeJSON(symlinkRoot),
                enforcedPort: 29090,
                enforcedSecret: "s",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .ruleSetPathRejected = symlinkError else {
            throw TestFailure("Expected symlink escape to be ruleSetPathRejected, got \(symlinkError)")
        }
    }

    t.test("ConfigSanitizer: overrides unsafe settings, strips UI/log output, and passes sing-box check") {
        let fixture = try makeSanitizerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        var root = fixture.json
        var log = try requireDictionary(root["log"], "log")
        log["output"] = "/tmp/nativevpn-untrusted.log"
        root["log"] = log

        var experimental = try requireDictionary(root["experimental"], "experimental")
        var clashAPI = try requireDictionary(experimental["clash_api"], "clash_api")
        clashAPI["external_controller"] = "0.0.0.0:9999"
        clashAPI["secret"] = "attacker-secret"
        clashAPI["external_ui"] = "/tmp/evil-ui"
        clashAPI["external_ui_download_url"] = "http://evil.invalid/ui.zip"
        clashAPI["external_ui_download_detour"] = "direct"
        clashAPI["access_control_allow_origin"] = ["*"]
        experimental["clash_api"] = clashAPI

        var cacheFile = try requireDictionary(experimental["cache_file"], "cache_file")
        cacheFile["path"] = "/tmp/attacker-cache.db"
        experimental["cache_file"] = cacheFile
        root["experimental"] = experimental

        let enforcedCache = fixture.tempDirectory.appendingPathComponent("enforced-cache.db").path
        let sanitizedResult = try ConfigSanitizer.sanitize(
            try serializeJSON(root),
            enforcedPort: 29090,
            enforcedSecret: "enforced-secret",
            enforcedCachePath: enforcedCache,
            allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
        )
        let sanitizedData = sanitizedResult.data
        let sanitized = try parseJSONObject(sanitizedData)
        try t.expectEqual(sanitizedResult.metadata.clashAPIPort, 29090)
        try t.expectEqual(sanitizedResult.metadata.mixedProxyPort, 2080)
        try t.expectEqual(sanitizedResult.metadata.hasTUN, true)
        try t.expectEqual(sanitizedResult.metadata.tunInterfaceName, "utun99")

        let sanitizedLog = try requireDictionary(sanitized["log"], "sanitized log")
        try t.expect(sanitizedLog["output"] == nil, "log.output must be removed")
        try t.expectEqual(sanitizedLog["level"] as? String, "warn")
        try t.expectEqual(sanitizedLog["timestamp"] as? Bool, true)

        let sanitizedExperimental = try requireDictionary(sanitized["experimental"], "sanitized experimental")
        let sanitizedClash = try requireDictionary(sanitizedExperimental["clash_api"], "sanitized clash_api")
        try t.expectEqual(sanitizedClash["external_controller"] as? String, "127.0.0.1:29090")
        try t.expectEqual(sanitizedClash["secret"] as? String, "enforced-secret")
        for removedKey in [
            "external_ui",
            "external_ui_download_url",
            "external_ui_download_detour",
            "access_control_allow_origin",
        ] {
            try t.expect(sanitizedClash[removedKey] == nil, "\(removedKey) must be stripped")
        }

        let sanitizedCache = try requireDictionary(sanitizedExperimental["cache_file"], "sanitized cache_file")
        try t.expectEqual(sanitizedCache["path"] as? String, enforcedCache)
        try t.expectEqual(sanitizedCache["enabled"] as? Bool, true)

        let sanitizedLX = try requireDictionary(sanitized["lx"], "sanitized lx")
        let sanitizedLXWG = try requireDictionary(
            sanitizedLX["wg"],
            "sanitized lx.wg"
        )
        let sanitizedLXIdle = try requireDictionary(
            sanitizedLXWG["idle"],
            "sanitized lx.wg.idle"
        )
        try t.expectEqual(sanitizedLXIdle["build_max"] as? Int, 4)

        let route = try requireDictionary(sanitized["route"], "sanitized route")
        let ruleSets = try dictionaryArray(route["rule_set"], "route.rule_set")
        try t.expectEqual(ruleSets.count, 2)
        let openaiSanitizedRS = try requireValue(
            ruleSets.first(where: { ($0["tag"] as? String) == "geosite-openai" }),
            "sanitized geosite-openai"
        )
        try t.expectEqual(
            openaiSanitizedRS["path"] as? String,
            fixture.ruleSetsDirectory.appendingPathComponent("geosite-openai.json").path
        )

        let checkResult = try runSingBoxCheck(
            jsonData: sanitizedData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sanitized config failed sing-box check:\n\(checkResult.output)"
        )
    }

    t.test("ConfigSanitizer: accepts clean compiler output and enforces IPC payload cap") {
        let fixture = try makeSanitizerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        let sanitized = try ConfigSanitizer.sanitize(
            fixture.compiledData,
            enforcedPort: 29091,
            enforcedSecret: "clean-secret",
            enforcedCachePath: fixture.tempDirectory.appendingPathComponent("clean-cache.db").path,
            allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
        )
        let sanitizedData = sanitized.data
        let checkResult = try runSingBoxCheck(
            jsonData: sanitizedData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "clean sanitized config failed sing-box check:\n\(checkResult.output)"
        )

        let hugeData = Data(count: IPCConstants.maxPayloadBytes + 1)
        let sizeError = try expectSanitizerError {
            try ConfigSanitizer.sanitize(
                hugeData,
                enforcedPort: 29091,
                enforcedSecret: "clean-secret",
                enforcedCachePath: fixture.cachePath,
                allowedRuleSetDirectory: fixture.ruleSetsDirectory.path
            )
        }
        guard case .payloadTooLarge = sizeError else {
            throw TestFailure("Expected payloadTooLarge, got \(sizeError)")
        }
    }

    t.test("ClashAPIClient: decodes connections and proxies models") {
        let connectionsJSON = Data("""
        {
          "downloadTotal": 2048,
          "uploadTotal": 1024,
          "memory": 4096,
          "connections": [
            {
              "id": "conn-1",
              "metadata": {
                "network": "tcp",
                "type": "tun/tun-in",
                "sourceIP": "172.19.0.2",
                "sourcePort": 51234,
                "destinationIP": "203.0.113.10",
                "destinationPort": "443",
                "host": "api.openai.com",
                "dnsMode": "normal",
                "processPath": "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
              },
              "upload": 300,
              "download": 700,
              "start": "2026-12-17T10:00:00Z",
              "chains": ["sub_auto", "global-proxy"],
              "rule": "domain_suffix => route"
            }
          ]
        }
        """.utf8)
        let snapshot = try JSONDecoder().decode(ClashConnectionsSnapshot.self, from: connectionsJSON)
        try t.expectEqual(snapshot.downloadTotal, 2048)
        try t.expectEqual(snapshot.uploadTotal, 1024)
        try t.expectEqual(snapshot.connections.count, 1)
        let connection = snapshot.connections[0]
        try t.expectEqual(connection.metadata.processPath, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        try t.expectEqual(connection.metadata.host, "api.openai.com")
        try t.expectEqual(connection.metadata.destinationIP, "203.0.113.10")
        try t.expectEqual(connection.metadata.sourcePort, "51234")
        try t.expectEqual(connection.rule, "domain_suffix => route")
        try t.expectEqual(connection.chains, ["sub_auto", "global-proxy"])
        try t.expectEqual(connection.upload, 300)
        try t.expectEqual(connection.download, 700)

        let proxiesJSON = Data("""
        {
          "proxies": {
            "global-proxy": {
              "name": "global-proxy",
              "type": "Selector",
              "udp": true,
              "now": "sub_test__auto",
              "all": ["sub_test__auto", "direct"],
              "history": []
            },
            "node-1": {
              "name": "node-1",
              "type": "VLESS",
              "udp": true,
              "history": [{"time": "2026-12-17T10:00:00Z", "delay": 42}]
            }
          }
        }
        """.utf8)
        let envelope = try JSONDecoder().decode(TestProxiesEnvelope.self, from: proxiesJSON)
        try t.expectEqual(envelope.proxies.count, 2)
        try t.expectEqual(envelope.proxies["global-proxy"]?.now, "sub_test__auto")
        try t.expectEqual(envelope.proxies["node-1"]?.history.first?.delay, 42)
    }

    t.test("AppRule: decodes legacy JSON without extraProcessPaths") {
        let rule = AppRule(
            displayName: "Legacy App",
            bundleID: "com.example.legacy",
            matchType: .bundlePrefix("/Applications/Legacy.app"),
            target: .globalProxy
        )
        var legacyJSON = try parseJSONObject(
            try JSONEncoder().encode(rule)
        )
        try t.expect(
            legacyJSON["extraProcessPaths"] == nil,
            "nil extraProcessPaths must be omitted from encoded JSON"
        )
        legacyJSON.removeValue(forKey: "extraProcessPaths")

        let decoded = try JSONDecoder().decode(
            AppRule.self,
            from: try serializeJSON(legacyJSON)
        )
        try t.expect(
            decoded.extraProcessPaths == nil,
            "legacy AppRule JSON must decode with nil extraProcessPaths"
        )
        try t.expectEqual(decoded.effectiveExtraProcessPaths, [])
    }

    t.test("SingBoxConfigCompiler: emits extra process paths as separate safe rules") {
        let fixture = try makeCompilerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        let acmeSuffixes = ["api.example.test", "cdn.example.test"]
        let acmeHelperPath = "/Library/PrivilegedHelperTools/com.example.acme.helper"
        let expandedAgentPath = URL(
            fileURLWithPath: (
                "~/Library/Application Support/Acme Suite/acme-agent"
                    as NSString
            ).expandingTildeInPath
        ).standardizedFileURL.path

        let acmeRule = AppRule(
            displayName: "Acme Suite with helpers",
            matchType: .bundlePrefix("/Applications/Acme Suite.app"),
            target: .direct,
            domainSuffixes: acmeSuffixes,
            extraProcessPaths: [
                "  \(acmeHelperPath)  ",
                "~/Library/Application Support/Acme Suite/acme-agent",
                "/Applications/Acme Companion.app/",
                " \(acmeHelperPath) ",
                "/Applications/Acme Companion.app",
                "",
            ]
        )
        let betaRule = AppRule(
            displayName: "Beta Tool without domain filter",
            matchType: .bundlePrefix("/Applications/Beta Tool.app"),
            target: .direct,
            extraProcessPaths: [
                "/Library/PrivilegedHelperTools/com.example.beta.helper",
                "/Applications/Beta Agent.app",
            ]
        )

        var config = fixture.config
        config.appRules.append(contentsOf: [acmeRule, betaRule])

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let route = try requireDictionary(json["route"], "route")
        let routeRules = try dictionaryArray(route["rules"], "route.rules")

        try t.expect(
            routeRules.allSatisfy {
                $0["process_path"] == nil || $0["process_path_regex"] == nil
            },
            "sing-box rule must never mix process_path and process_path_regex"
        )

        let acmePrimary = try requireIndex(in: routeRules) {
            ($0["process_path_regex"] as? [String])
                == [#"^/Applications/Acme Suite\.app/"#]
                && ($0["domain_suffix"] as? [String]) == acmeSuffixes
        }
        let acmeExtraBundle = try requireIndex(in: routeRules) {
            ($0["process_path_regex"] as? [String])
                == [#"^/Applications/Acme Companion\.app/"#]
                && ($0["domain_suffix"] as? [String]) == acmeSuffixes
        }
        let acmeExtraExact = try requireIndex(in: routeRules) {
            ($0["process_path"] as? [String])
                == [acmeHelperPath, expandedAgentPath]
                && ($0["domain_suffix"] as? [String]) == acmeSuffixes
        }

        try t.expectEqual(acmeExtraBundle, acmePrimary + 1)
        try t.expectEqual(acmeExtraExact, acmePrimary + 2)
        try t.expectEqual(routeRules[acmePrimary]["outbound"] as? String, "direct")
        try t.expectEqual(routeRules[acmeExtraBundle]["outbound"] as? String, "direct")
        try t.expectEqual(routeRules[acmeExtraExact]["outbound"] as? String, "direct")

        let betaPrimary = try requireIndex(in: routeRules) {
            ($0["process_path_regex"] as? [String])
                == [#"^/Applications/Beta Tool\.app/"#]
                && $0["domain_suffix"] == nil
        }
        let betaExtraBundle = try requireIndex(in: routeRules) {
            ($0["process_path_regex"] as? [String])
                == [#"^/Applications/Beta Agent\.app/"#]
                && $0["domain_suffix"] == nil
        }
        let betaExtraExact = try requireIndex(in: routeRules) {
            ($0["process_path"] as? [String])
                == ["/Library/PrivilegedHelperTools/com.example.beta.helper"]
                && $0["domain_suffix"] == nil
        }

        try t.expectEqual(betaExtraBundle, betaPrimary + 1)
        try t.expectEqual(betaExtraExact, betaPrimary + 2)
        try t.expectEqual(routeRules[betaPrimary]["outbound"] as? String, "direct")
        try t.expectEqual(routeRules[betaExtraBundle]["outbound"] as? String, "direct")
        try t.expectEqual(routeRules[betaExtraExact]["outbound"] as? String, "direct")

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )
    }

    t.test("SingBoxConfigCompiler: direct app rules bypass FakeIP for DNS") {
        let fixture = try makeCompilerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        let directSuffixes = [
            "  direct-dns.example.test  ",
            "api.direct-dns.example.test",
            "direct-dns.example.test",
        ]
        let cleanedDirectSuffixes = [
            "direct-dns.example.test",
            "api.direct-dns.example.test",
        ]
        let directBundlePattern = #"^/Applications/Direct DNS Test\.app/"#
        let directHelperBundlePattern = #"^/Applications/Direct DNS Helper\.app/"#
        let directHelperPath = "/Library/PrivilegedHelperTools/com.example.directdns.helper"

        let proxySuffix = "proxy-dns.example.test"
        let proxyBundlePattern = #"^/Applications/Proxy DNS Test\.app/"#
        let proxyHelperBundlePattern = #"^/Applications/Proxy DNS Helper\.app/"#
        let proxyHelperPath = "/Library/PrivilegedHelperTools/com.example.proxydns.helper"

        var config = fixture.config
        config.appRules.append(contentsOf: [
            AppRule(
                displayName: "Direct DNS Test",
                matchType: .bundlePrefix("/Applications/Direct DNS Test.app"),
                target: .direct,
                domainSuffixes: directSuffixes,
                extraProcessPaths: [
                    directHelperPath,
                    "/Applications/Direct DNS Helper.app",
                ]
            ),
            AppRule(
                displayName: "Proxy DNS Test",
                matchType: .bundlePrefix("/Applications/Proxy DNS Test.app"),
                target: .globalProxy,
                domainSuffixes: [proxySuffix],
                extraProcessPaths: [
                    proxyHelperPath,
                    "/Applications/Proxy DNS Helper.app",
                ]
            ),
        ])

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let dns = try requireDictionary(json["dns"], "dns")
        let dnsRules = try dictionaryArray(dns["rules"], "dns.rules")

        func isDirectRoute(_ rule: [String: Any]) -> Bool {
            rule["action"] as? String == "route"
                && rule["server"] as? String == "dns-direct"
        }

        try t.expect(
            dnsRules.allSatisfy {
                $0["process_path"] == nil || $0["process_path_regex"] == nil
            },
            "DNS rule must never mix process_path and process_path_regex"
        )

        let directPrimary = try requireIndex(in: dnsRules) {
            isDirectRoute($0)
                && ($0["process_path_regex"] as? [String]) == [directBundlePattern]
                && ($0["domain_suffix"] as? [String]) == cleanedDirectSuffixes
        }
        let directExtraBundle = try requireIndex(in: dnsRules) {
            isDirectRoute($0)
                && ($0["process_path_regex"] as? [String]) == [directHelperBundlePattern]
                && ($0["domain_suffix"] as? [String]) == cleanedDirectSuffixes
        }
        let directExtraExact = try requireIndex(in: dnsRules) {
            isDirectRoute($0)
                && ($0["process_path"] as? [String]) == [directHelperPath]
                && ($0["domain_suffix"] as? [String]) == cleanedDirectSuffixes
        }
        let fakeIPIndex = try requireIndex(in: dnsRules) {
            ($0["query_type"] as? [String]) == ["A", "AAAA"]
                && ($0["server"] as? String) == "dns-fakeip"
        }

        try t.expect(
            directPrimary < fakeIPIndex,
            "direct app DNS rule must precede the dns-fakeip rule"
        )
        try t.expect(
            directExtraBundle < fakeIPIndex,
            "direct app helper bundle DNS rule must precede the dns-fakeip rule"
        )
        try t.expect(
            directExtraExact < fakeIPIndex,
            "direct app helper binary DNS rule must precede the dns-fakeip rule"
        )

        try t.expect(
            !dnsRules.contains(where: { rule in
                (rule["process_path_regex"] as? [String])?.contains(proxyBundlePattern) == true
                    || (rule["process_path_regex"] as? [String])?.contains(proxyHelperBundlePattern) == true
                    || (rule["process_path"] as? [String])?.contains(proxyHelperPath) == true
                    || (rule["domain_suffix"] as? [String])?.contains(proxySuffix) == true
            }),
            "globalProxy app rule must not emit a dns-direct rule"
        )

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )
    }

    t.test("RuleSetDefinition: default and legacy nil effectiveTarget classification") {
        let expected: [String: RouteTarget] = [
            "geosite-ru": .direct,
            "geoip-ru": .direct,
            "geosite-cn": .direct,
            "geoip-cn": .direct,
            "geosite-ir": .direct,
            "geoip-ir": .direct,
            "roscomvpn-direct": .direct,
            "roscomvpn-ru": .direct,
            "roscomvpn-whitelist-ip": .direct,
            "roscomvpn-whitelist": .direct,
            "roscomvpn-torrent": .direct,
            "roscomvpn-push": .direct,
            "geosite-ads": .block,
            "roscomvpn-ads": .block,
            "geosite-ai": .globalProxy,
            "geosite-apple": .globalProxy,
            "geosite-telegram": .globalProxy,
            "roscomvpn-geoblock-ru": .globalProxy,
            "roscomvpn-youtube": .globalProxy,
            "roscomvpn-twitch": .globalProxy,
            "roscomvpn-github": .globalProxy,
            "roscomvpn-steam": .globalProxy,
        ]

        let defaults = NativeVPNConfig.defaultRuleSets()
        let defaultsByTag = Dictionary(uniqueKeysWithValues: defaults.map { ($0.tag, $0) })

        for (tag, expectedTarget) in expected {
            let def = try requireValue(defaultsByTag[tag], "defaultRuleSets missing \(tag)")
            try t.expectEqual(def.target, expectedTarget, "explicit target mismatch for \(tag)")
            try t.expectEqual(def.effectiveTarget, expectedTarget, "effectiveTarget mismatch for \(tag)")

            let legacy = RuleSetDefinition(
                tag: def.tag,
                displayName: def.displayName,
                remoteURL: def.remoteURL,
                localFileName: def.localFileName,
                enabled: def.enabled,
                target: nil
            )
            try t.expectEqual(legacy.effectiveTarget, expectedTarget, "legacy nil target mismatch for \(tag)")
        }
    }

    t.test("SingBoxConfigCompiler: roscomvpn-ru TLD fallbacks, domain-only direct DNS rule-sets, and direct domain_resolver") {
        let fixture = try makeCompilerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        var config = fixture.config
        config.settings.tunnelMode = .tun
        config.settings.dns.enableFakeIP = true
        config.settings.routingMode = .rule
        config.settings.killSwitchEnabled = false
        config.hostRules = []
        config.appRules = []

        let directDomainTags: Set<String> = ["geosite-ru", "roscomvpn-ru", "roscomvpn-whitelist"]
        let directIPTags: Set<String> = ["geoip-ru", "roscomvpn-direct", "roscomvpn-whitelist-ip"]
        let enabledTags = directDomainTags.union(directIPTags)

        config.ruleSets = NativeVPNConfig.defaultRuleSets().map { def in
            var copy = def
            copy.enabled = enabledTags.contains(def.tag)
            if copy.enabled {
                copy.localFileName = nil
                copy.remoteURL = "https://example.com/\(def.tag).srs"
            }
            return copy
        }

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        let json = try parseJSONObject(compiled.jsonData)

        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
        let directOutbound = try requireValue(
            outbounds.first(where: { ($0["tag"] as? String) == "direct" }),
            "direct outbound"
        )
        try t.expectEqual(directOutbound["domain_resolver"] as? String, "dns-direct")

        let route = try requireDictionary(json["route"], "route")
        let routeRules = try dictionaryArray(route["rules"], "route.rules")
        let roscomRURouteIndex = try requireIndex(in: routeRules) { rule in
            (rule["rule_set"] as? [String]) == ["roscomvpn-ru"]
                && (rule["outbound"] as? String) == "direct"
        }
        try t.expect(
            roscomRURouteIndex + 1 < routeRules.count,
            "expected TLD fallback immediately after roscomvpn-ru route rule"
        )
        let roscomRUTLDRule = routeRules[roscomRURouteIndex + 1]
        try t.expectEqual(roscomRUTLDRule["domain_suffix"] as? [String], ["ru", "xn--p1ai", "su"])
        try t.expectEqual(roscomRUTLDRule["outbound"] as? String, "direct")

        let dns = try requireDictionary(json["dns"], "dns")
        let dnsRules = try dictionaryArray(dns["rules"], "dns.rules")
        let fakeIPIndex = try requireIndex(in: dnsRules) { rule in
            (rule["server"] as? String) == "dns-fakeip"
        }

        for tag in directDomainTags {
            let idx = try requireIndex(in: dnsRules) { rule in
                (rule["rule_set"] as? [String])?.contains(tag) == true
                    && (rule["server"] as? String) == "dns-direct"
                    && (rule["action"] as? String) == "route"
            }
            try t.expect(idx < fakeIPIndex, "DNS rule for \(tag) must precede dns-fakeip")
        }

        for tag in directIPTags {
            try t.expect(
                !dnsRules.contains(where: { rule in
                    (rule["rule_set"] as? [String])?.contains(tag) == true
                }),
                "IP-only rule-set \(tag) must not be emitted in dns.rules"
            )
        }

        let dnsTLDIndex = try requireIndex(in: dnsRules) { rule in
            (rule["domain_suffix"] as? [String]) == ["ru", "xn--p1ai", "su"]
                && (rule["server"] as? String) == "dns-direct"
                && (rule["action"] as? String) == "route"
        }
        try t.expect(dnsTLDIndex < fakeIPIndex, "roscomvpn-ru TLD fallback must precede dns-fakeip")

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )
    }

    t.test("SingBoxConfigCompiler: strict Kill Switch routes direct rules and defaultUnmatchedDirect through global-proxy") {
        let fixture = try makeCompilerFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempDirectory) }

        var config = fixture.config
        config.settings.tunnelMode = .tun
        config.settings.routingMode = .rule
        config.settings.defaultUnmatchedDirect = true
        config.settings.killSwitchEnabled = true
        config.settings.dns.enableFakeIP = true
        config.hostRules = [
            HostRule(
                enabled: true,
                name: "Direct site",
                matchKind: .domainSuffix,
                values: ["direct.example"],
                target: .direct
            ),
        ]
        config.appRules = [
            AppRule(
                enabled: true,
                displayName: "Curl",
                matchType: .processName("curl"),
                target: .direct
            ),
        ]
        config.ruleSets = NativeVPNConfig.defaultRuleSets().map { def in
            var copy = def
            copy.enabled = (def.tag == "geosite-ru")
            if copy.enabled {
                copy.localFileName = nil
                copy.remoteURL = "https://example.com/geosite-ru.srs"
            }
            return copy
        }

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: fixture.clashSecret,
            cacheFilePath: fixture.cacheFilePath,
            ruleSetsDirectory: fixture.ruleSetsDirectory.path
        )
        try t.expect(
            compiled.warnings.contains(where: { $0.contains("Kill Switch") }),
            "expected warning explaining Kill Switch direct override"
        )

        let json = try parseJSONObject(compiled.jsonData)
        let route = try requireDictionary(json["route"], "route")
        try t.expectEqual(route["final"] as? String, "global-proxy")

        let routeRules = try dictionaryArray(route["rules"], "route.rules")
        try t.expect(
            routeRules.contains(where: {
                ($0["ip_is_private"] as? Bool) == true
                    && ($0["outbound"] as? String) == "direct"
            }),
            "ip_is_private must stay on direct"
        )
        try t.expect(
            routeRules.contains(where: {
                ($0["domain_suffix"] as? [String]) == ["direct.example"]
                    && ($0["outbound"] as? String) == "global-proxy"
            }),
            "direct hostRule must route through global-proxy under Kill Switch"
        )
        try t.expect(
            routeRules.contains(where: {
                ($0["process_name"] as? [String]) == ["curl"]
                    && ($0["outbound"] as? String) == "global-proxy"
            }),
            "direct appRule must route through global-proxy under Kill Switch"
        )
        try t.expect(
            routeRules.contains(where: {
                ($0["rule_set"] as? [String]) == ["geosite-ru"]
                    && ($0["outbound"] as? String) == "global-proxy"
            }),
            "direct rule-set must route through global-proxy under Kill Switch"
        )

        let dns = try requireDictionary(json["dns"], "dns")
        let dnsRules = try dictionaryArray(dns["rules"], "dns.rules")
        try t.expect(
            !dnsRules.contains(where: {
                ($0["domain_suffix"] as? [String])?.contains("direct.example") == true
                    && ($0["server"] as? String) == "dns-direct"
            }),
            "public direct hostRule must not use dns-direct under Kill Switch"
        )
        try t.expect(
            !dnsRules.contains(where: {
                ($0["rule_set"] as? [String])?.contains("geosite-ru") == true
                    && ($0["server"] as? String) == "dns-direct"
            }),
            "public direct rule-set must not use dns-direct under Kill Switch"
        )
        try t.expect(
            dnsRules.contains(where: {
                ($0["domain_suffix"] as? [String])?.contains("local") == true
                    && ($0["server"] as? String) == "dns-direct"
            }),
            "local/LAN suffixes must remain on dns-direct under Kill Switch"
        )

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: fixture.tempDirectory
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )
    }

    t.test("SingBoxConfigCompiler: proxy exception above direct rule-set preserves DNS parity and skips unknown custom rule-set in DNS") {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nativevpn-dns-parity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subID = UUID()
        let node = ServerNode(
            name: "DE-1",
            proto: .vless,
            server: "198.51.100.10",
            port: 443,
            uuid: "11111111-1111-1111-1111-111111111111"
        )
        var config = NativeVPNConfig()
        config.subscriptions = [Subscription(id: subID, name: "Main", enabled: true, nodes: [node])]
        config.activeGlobalTarget = .subscriptionSelect(subscriptionID: subID)
        config.settings.killSwitchEnabled = false
        config.settings.dns.enableFakeIP = true
        config.ruleSets.append(
            RuleSetDefinition(
                tag: "custom-mixed-cidrs",
                displayName: "Custom CIDRs",
                remoteURL: "https://example.com/custom-cidrs.srs",
                enabled: true,
                target: .direct
            )
        )
        if let idx = config.ruleSets.firstIndex(where: { $0.tag == "roscomvpn-ru" }) {
            config.ruleSets[idx].enabled = true
        }
        config.hostRules = [
            HostRule(
                enabled: true,
                name: "Blocked RU site via VPN",
                matchKind: .domainSuffix,
                values: ["blocked.ru"],
                target: .globalProxy
            ),
            HostRule(
                enabled: true,
                name: "RoscomVPN RU",
                matchKind: .ruleSet,
                values: ["roscomvpn-ru"],
                target: .direct
            ),
            HostRule(
                enabled: true,
                name: "Custom mixed",
                matchKind: .ruleSet,
                values: ["custom-mixed-cidrs"],
                target: .direct
            ),
        ]

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "dns-parity-secret",
            cacheFilePath: tempDir.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: tempDir.path
        )
        let json = try parseJSONObject(compiled.jsonData)
        let dns = try requireDictionary(json["dns"], "dns")
        let dnsRules = try dictionaryArray(dns["rules"], "dns.rules")

        let proxyRuleIndex = try requireIndex(in: dnsRules) {
            ($0["domain_suffix"] as? [String]) == ["blocked.ru"]
                && ($0["server"] as? String) == "dns-fakeip"
        }
        let directRuleSetIndex = try requireIndex(in: dnsRules) {
            ($0["rule_set"] as? [String]) == ["roscomvpn-ru"]
                && ($0["server"] as? String) == "dns-direct"
        }
        try t.expect(
            proxyRuleIndex < directRuleSetIndex,
            "Proxy exception DNS rule must precede lower direct rule-set in dns.rules"
        )
        try t.expect(
            !dnsRules.contains(where: {
                ($0["rule_set"] as? [String])?.contains("custom-mixed-cidrs") == true
            }),
            "Unknown custom rule-sets must not be emitted into dns.rules"
        )

        let checkResult = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDir
        )
        try t.expectEqual(
            checkResult.status,
            0,
            "sing-box check failed:\n\(checkResult.output)"
        )
    }

    t.test("SingBoxConfigCompiler: skipUncachedRemoteRuleSets avoids remote rule-sets, keeps TLD fallback and prefetch") {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let ruleSetsDir = tempDir.appendingPathComponent("rulesets", isDirectory: true)
        try FileManager.default.createDirectory(at: ruleSetsDir, withIntermediateDirectories: true)

        let sub = Subscription(
            name: "Cold Start Sub",
            enabled: true,
            nodes: [
                ServerNode(
                    name: "VLESS Node",
                    proto: .vless,
                    server: "198.51.100.77",
                    port: 443,
                    uuid: "b831381d-6324-4d53-ad4f-8cda48b30877"
                ),
            ]
        )

        let geositeRUURL = "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-ru.srs"
        let geositeCachedURL = "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-openai.srs"
        let config = NativeVPNConfig(
            settings: AppSettings(
                tunnelMode: .tun,
                routingMode: .rule,
                defaultUnmatchedDirect: false,
                mixedProxyPort: 2097,
                clashAPIPort: 19197,
                tunInterfaceName: "utun99"
            ),
            subscriptions: [sub],
            activeGlobalTarget: .subscriptionAuto(subscriptionID: sub.id),
            hostRules: [
                HostRule(
                    name: "RU direct",
                    matchKind: .ruleSet,
                    values: ["geosite-ru"],
                    target: .direct
                ),
                HostRule(
                    name: "OpenAI proxy",
                    matchKind: .ruleSet,
                    values: ["geosite-openai"],
                    target: .globalProxy
                ),
            ],
            ruleSets: [
                RuleSetDefinition(
                    tag: "geosite-ru",
                    displayName: "RU",
                    remoteURL: geositeRUURL,
                    enabled: true
                ),
                RuleSetDefinition(
                    tag: "geosite-openai",
                    displayName: "OpenAI",
                    remoteURL: geositeCachedURL,
                    enabled: true
                ),
            ]
        )

        let compiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "cold-start-secret",
            cacheFilePath: tempDir.appendingPathComponent("cache.db").path,
            ruleSetsDirectory: ruleSetsDir.path,
            skipUncachedRemoteRuleSets: true
        )

        // Warnings emitted for uncached tags.
        try t.expect(
            compiled.warnings.contains(where: { $0.contains("geosite-ru") && $0.contains("not cached yet") }),
            "expected warning for uncached geosite-ru, got: \(compiled.warnings)"
        )
        try t.expect(
            compiled.warnings.contains(where: { $0.contains("geosite-openai") && $0.contains("not cached yet") }),
            "expected warning for uncached geosite-openai, got: \(compiled.warnings)"
        )

        let json = try parseJSONObject(compiled.jsonData)
        let route = try requireDictionary(json["route"], "route")
        let routeRules = try dictionaryArray(route["rules"], "route.rules")
        let routeRuleSets = (route["rule_set"] as? [[String: Any]]) ?? []

        // Zero remote rule-sets and uncached tags omitted from route.rule_set.
        try t.expect(
            !routeRuleSets.contains(where: { ($0["type"] as? String) == "remote" }),
            "skipUncachedRemoteRuleSets must emit zero remote rule-sets"
        )
        try t.expect(
            routeRuleSets.isEmpty,
            "uncached remote rule-sets must be omitted from route.rule_set"
        )

        // .ru / .рф / .su TLD fallback MUST still exist in route.rules and dns.rules.
        try t.expect(
            routeRules.contains(where: {
                ($0["domain_suffix"] as? [String]) == ["ru", "xn--p1ai", "su"]
                    && ($0["outbound"] as? String) == "direct"
            }),
            "route.rules must retain .ru/.рф/.su TLD fallback when geosite-ru is uncached"
        )
        try t.expect(
            !routeRules.contains(where: { $0["rule_set"] != nil }),
            "route.rules must not reference uncached rule-sets"
        )

        // Prefetch routing rule for NativeVPNApp over mixed-in -> vpn-outbound MUST remain.
        try t.expect(
            routeRules.contains(where: {
                ($0["inbound"] as? [String]) == ["mixed-in"]
                    && ($0["process_name"] as? [String]) == ["NativeVPNApp"]
                    && ($0["outbound"] as? String) == "vpn-outbound"
                    && (($0["domain"] as? [String])?.contains("raw.githubusercontent.com") == true)
            }),
            "route.rules must keep remoteRuleSetHosts prefetch rule even when rule-sets are uncached"
        )

        let dns = try requireDictionary(json["dns"], "dns")
        try t.expect(
            dns["independent_cache"] == nil,
            "deprecated independent_cache must not be emitted"
        )
        let dnsRules = try dictionaryArray(dns["rules"], "dns.rules")
        try t.expect(
            !dnsRules.contains(where: { $0["rule_set"] != nil }),
            "dns.rules must not reference uncached rule-sets"
        )
        try t.expect(
            dnsRules.contains(where: {
                ($0["domain_suffix"] as? [String]) == ["ru", "xn--p1ai", "su"]
                    && ($0["server"] as? String) == "dns-direct"
            }),
            "dns.rules must retain .ru/.рф/.su TLD fallback when geosite-ru is uncached"
        )

        // Anti-flapping tolerance on urltest.
        let outbounds = try dictionaryArray(json["outbounds"], "outbounds")
        let urltest = try requireValue(
            outbounds.first(where: { ($0["type"] as? String) == "urltest" }),
            "urltest outbound"
        )
        try t.expectEqual(urltest["tolerance"] as? Int, 100)

        let coldCheck = try runSingBoxCheck(
            jsonData: compiled.jsonData,
            temporaryDirectory: tempDir
        )
        try t.expectEqual(
            coldCheck.status,
            0,
            "sing-box check failed for skipUncachedRemoteRuleSets cold start:\n\(coldCheck.output)"
        )

        // Now place a valid cached .srs for geosite-openai on disk and verify it compiles as local.
        let srsData = try requireValue(
            Data(
                base64Encoded: "U1JTAnjaYmRgYmBkAAMBCINx1apVPLn5yXqpOQW5iRWpXP8ZAAEAAP//TcwHgw=="
            ),
            "valid SRS fixture"
        )
        let cachedFileName = try requireValue(
            SingBoxConfigCompiler.cachedRemoteRuleSetFileName(
                tag: "geosite-openai",
                remoteURL: geositeCachedURL
            ),
            "cached filename for geosite-openai"
        )
        let cachedURL = ruleSetsDir.appendingPathComponent(cachedFileName)
        try srsData.write(to: cachedURL, options: .atomic)

        let warmCompiled = try SingBoxConfigCompiler.compile(
            config: config,
            clashAPISecret: "warm-start-secret",
            cacheFilePath: tempDir.appendingPathComponent("cache-warm.db").path,
            ruleSetsDirectory: ruleSetsDir.path,
            skipUncachedRemoteRuleSets: true
        )
        let warmJSON = try parseJSONObject(warmCompiled.jsonData)
        let warmRoute = try requireDictionary(warmJSON["route"], "warm route")
        let warmRuleSets = try dictionaryArray(warmRoute["rule_set"], "warm route.rule_set")
        try t.expectEqual(warmRuleSets.count, 1)
        try t.expectEqual(warmRuleSets[0]["tag"] as? String, "geosite-openai")
        try t.expectEqual(warmRuleSets[0]["type"] as? String, "local")
        try t.expectEqual(warmRuleSets[0]["path"] as? String, cachedURL.path)

        let warmCheck = try runSingBoxCheck(
            jsonData: warmCompiled.jsonData,
            temporaryDirectory: tempDir
        )
        try t.expectEqual(
            warmCheck.status,
            0,
            "sing-box check failed for cached local .srs with skipUncachedRemoteRuleSets:\n\(warmCheck.output)"
        )
    }
}

// MARK: - Fixture Types

private struct CompilerFixture {
    let config: NativeVPNConfig
    let tempDirectory: URL
    let ruleSetsDirectory: URL
    let cacheFilePath: String
    let clashSecret: String
    let subAID: UUID
    let subBID: UUID
    let subCID: UUID
    let subDID: UUID
    let subFID: UUID
    let keys: [String: String]
}

private struct SanitizerFixture {
    let json: [String: Any]
    let compiledData: Data
    let tempDirectory: URL
    let ruleSetsDirectory: URL
    let cachePath: String
}

private struct TestProxiesEnvelope: Decodable {
    let proxies: [String: ClashProxyInfo]
}

// MARK: - Fixture Builders

private func makeCompilerFixture() throws -> CompilerFixture {
    let tempDirectory = try makeTemporaryDirectory()
    let ruleSetsDirectory = tempDirectory.appendingPathComponent("rulesets", isDirectory: true)
    try FileManager.default.createDirectory(
        at: ruleSetsDirectory,
        withIntermediateDirectories: true,
        attributes: nil
    )
    let localRuleSet = ruleSetsDirectory.appendingPathComponent("geosite-openai.json")
    let ruleSetContent = #"{"version":3,"rules":[{"domain_suffix":["openai.com","chatgpt.com"]}]}"#
    try Data(ruleSetContent.utf8).write(to: localRuleSet, options: .atomic)

    let subAID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    let subBID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    let subCID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    let subDID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    let subFID = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!

    let detourBase = ServerNode(
        name: "Detour Base HTTP",
        proto: .http,
        server: "198.51.100.23",
        port: 8080,
        password: "detour-password",
        username: "detour"
    )

    let vless = ServerNode(
        name: "VLESS Reality XHTTP",
        proto: .vless,
        server: "198.51.100.10",
        port: 443,
        uuid: "b831381d-6324-4d53-ad4f-8cda48b30811",
        tls: TLSConfig(
            enabled: true,
            serverName: "www.example.com",
            insecure: false,
            alpn: ["h2"],
            fingerprint: "chrome",
            realityPublicKey: "jNXHt1yRo0vDuchQlIP6Z0ZvjT3KtzVI-T4E7RoLJS0",
            realityShortID: "0123456789abcdef",
            realityMLKEM768: "hybrid"
        ),
        transport: TransportConfig(
            type: "xhttp",
            path: "/xhttp",
            host: "www.example.com",
            xhttpMode: "auto",
            xhttpExtraJSON: #"{"x_padding_bytes":"100-1000","headers":{"User-Agent":"Mozilla/5.0"}}"#
        )
    )
    let vmess = ServerNode(
        name: "VMess WS",
        proto: .vmess,
        server: "198.51.100.11",
        port: 443,
        uuid: "b831381d-6324-4d53-ad4f-8cda48b30812",
        method: "auto",
        alterId: 0,
        packetEncoding: "xudp",
        tls: TLSConfig(enabled: true, serverName: "vmess.example.com"),
        transport: TransportConfig(
            type: "ws",
            path: "/vmess",
            host: "vmess.example.com"
        )
    )
    let trojan = ServerNode(
        name: "Trojan TLS",
        proto: .trojan,
        server: "198.51.100.12",
        port: 443,
        password: "trojan-password",
        tls: TLSConfig(enabled: true, serverName: "trojan.example.com")
    )
    let shadowsocks = ServerNode(
        name: "Shadowsocks 2022",
        proto: .shadowsocks,
        server: "198.51.100.13",
        port: 8388,
        password: "8JCsPssfgS8tiRwiMlhARg==",
        method: "2022-blake3-aes-128-gcm"
    )
    let shadowTLS = ServerNode(
        name: "ShadowTLS v3",
        proto: .shadowtls,
        server: "198.51.100.14",
        port: 443,
        password: "shadowtls-password",
        shadowTLSVersion: 3,
        tls: TLSConfig(
            enabled: true,
            serverName: "shadowtls.example.com",
            insecure: false,
            fingerprint: "chrome"
        )
    )
    let hysteria2 = ServerNode(
        name: "Hysteria2",
        proto: .hysteria2,
        server: "198.51.100.15",
        port: 8443,
        password: "hysteria2-password",
        obfsType: "salamander",
        obfsPassword: "obfs-password",
        upMbps: 100,
        downMbps: 100,
        tls: TLSConfig(
            enabled: true,
            serverName: "hysteria2.example.com",
            insecure: false,
            alpn: ["h3"]
        )
    )
    let hysteria = ServerNode(
        name: "Hysteria v1",
        proto: .hysteria,
        server: "198.51.100.15",
        port: 8444,
        password: "hysteria-auth",
        obfsType: "xplus",
        obfsPassword: "hysteria-obfs",
        upMbps: 100,
        downMbps: 100,
        tls: TLSConfig(
            enabled: true,
            serverName: "hysteria.example.com",
            insecure: false,
            alpn: ["h3"]
        )
    )
    let tuic = ServerNode(
        name: "TUIC",
        proto: .tuic,
        server: "198.51.100.16",
        port: 8443,
        uuid: "b831381d-6324-4d53-ad4f-8cda48b30813",
        password: "tuic-password",
        congestionControl: "bbr",
        udpRelayMode: "native",
        tls: TLSConfig(
            enabled: true,
            serverName: "tuic.example.com",
            insecure: false,
            alpn: ["h3"]
        )
    )
    let anyTLS = ServerNode(
        name: "AnyTLS",
        proto: .anytls,
        server: "198.51.100.17",
        port: 443,
        password: "anytls-password",
        tls: TLSConfig(enabled: true, serverName: "anytls.example.com")
    )
    let masque = ServerNode(
        name: "MASQUE Standard",
        proto: .masque,
        server: "198.51.100.18",
        port: 443,
        tls: TLSConfig(
            enabled: true,
            serverName: "masque.example.com",
            insecure: true
        ),
        rawSingBoxJSON: #"{"profile":"standard","vhttp":"h3","uri":"https://masque.example.com/.well-known/masque/ip/*/*/","ip":"172.16.0.2/32","mtu":1280}"#
    )
    let ssh = ServerNode(
        name: "SSH",
        proto: .ssh,
        server: "198.51.100.19",
        port: 22,
        password: "demo-password",
        username: "demo",
        detourNodeKey: detourBase.nodeKey
    )
    let socks = ServerNode(
        name: "SOCKS5",
        proto: .socks,
        server: "198.51.100.20",
        port: 1080,
        password: "demo-password",
        username: "demo"
    )
    let http = ServerNode(
        name: "HTTP Proxy",
        proto: .http,
        server: "198.51.100.21",
        port: 8080,
        password: "demo-password",
        username: "demo"
    )
    let raw = ServerNode(
        name: "Raw Sing-box",
        proto: .rawSingBox,
        server: "198.51.100.22",
        port: 8080,
        rawSingBoxJSON: #"{"type":"http","server":"198.51.100.22","server_port":8080,"username":"raw","password":"raw-pass"}"#
    )

    let wireGuard = WireGuardConfig(
        privateKey: "usPnwgHGqzDYkuwUcDe4nXqj6ZyxL3g0uNwwcsSjqcs=",
        peerPublicKey: "xlTvw9l0d9JrgoGuqTNIcl4MCnEa/MSeC52DrCHxw3A=",
        preSharedKey: "hHv0e7RbIHsa1BgrTXOXC4JqCGzCDPTwMQDQzG/x10s=",
        localAddresses: ["10.66.66.2/32", "fd42:42:42::2/128"],
        mtu: 1280,
        reserved: [1, 2, 3]
    )
    let wgNode = ServerNode(
        name: "WireGuard",
        proto: .wireguard,
        server: "192.0.2.1",
        port: 51820,
        wireGuard: wireGuard
    )
    let awgConfig = WireGuardConfig(
        privateKey: "usPnwgHGqzDYkuwUcDe4nXqj6ZyxL3g0uNwwcsSjqcs=",
        peerPublicKey: "xlTvw9l0d9JrgoGuqTNIcl4MCnEa/MSeC52DrCHxw3A=",
        preSharedKey: "hHv0e7RbIHsa1BgrTXOXC4JqCGzCDPTwMQDQzG/x10s=",
        localAddresses: ["10.66.66.2/32", "fd42:42:42::2/128"],
        mtu: 1280,
        reserved: nil,
        jc: 4,
        jmin: 40,
        jmax: 70,
        s1: 12,
        s2: 12,
        s3: 12,
        s4: 12,
        h1: "100-200",
        h2: "201",
        h3: "202",
        h4: "203-204",
        i1: "<b 0x0844818000010003><r 12>",
        i2: "<c><t><r 10>",
        i3: "",
        i4: "",
        i5: ""
    )
    let awgNode = ServerNode(
        name: "AmneziaWG",
        proto: .amneziawg,
        server: "192.0.2.2",
        port: 51821,
        wireGuard: awgConfig
    )
    let unusedNode = ServerNode(
        name: "Unused Node",
        proto: .http,
        server: "203.0.113.10",
        port: 8080,
        password: "unused-password",
        username: "unused"
    )

    let subA = Subscription(
        id: subAID,
        name: "Core Outbounds",
        enabled: true,
        nodes: [
            vless,
            vmess,
            trojan,
            shadowsocks,
            shadowTLS,
            hysteria2,
            hysteria,
            tuic,
            anyTLS,
            masque,
            ssh,
            socks,
            http,
            raw,
        ],
        selectedNodeKey: vless.nodeKey
    )
    let subB = Subscription(
        id: subBID,
        name: "WireGuard Subscription",
        enabled: true,
        nodes: [wgNode],
        selectedNodeKey: wgNode.nodeKey
    )
    let subC = Subscription(
        id: subCID,
        name: "AmneziaWG Subscription",
        enabled: true,
        nodes: [awgNode]
    )
    let subD = Subscription(
        id: subDID,
        name: "Unused Subscription",
        enabled: true,
        nodes: [unusedNode]
    )
    let subF = Subscription(
        id: subFID,
        name: "Detour Pool",
        enabled: true,
        nodes: [detourBase]
    )

    let appRules = [
        AppRule(
            displayName: "Telegram via Sub A auto",
            matchType: .bundlePrefix("/Applications/Telegram.app"),
            target: .subscriptionAuto(subscriptionID: subAID)
        ),
        AppRule(
            displayName: "Discord via Sub B WireGuard",
            matchType: .bundlePrefix("/Applications/Discord.app"),
            target: .specificServer(
                subscriptionID: subBID,
                nodeKey: wgNode.nodeKey,
                fallbackToSubAuto: false
            )
        ),
        AppRule(
            displayName: "Chrome + OpenAI via AWG",
            matchType: .exactPath("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
            target: .specificServer(
                subscriptionID: subCID,
                nodeKey: awgNode.nodeKey,
                fallbackToSubAuto: false
            ),
            domainSuffixes: ["openai.com", "chatgpt.com"]
        ),
        AppRule(
            displayName: "Safari preset direct",
            matchType: .systemPreset(.safariWebKit),
            target: .direct
        ),
        AppRule(
            displayName: "curl processName direct",
            matchType: .processName("curl"),
            target: .direct
        ),
    ]

    let hostRules = [
        HostRule(
            name: "Direct domains",
            matchKind: .domainSuffix,
            values: ["direct.example", "local.example"],
            target: .direct
        ),
        HostRule(
            name: "Blocked domains",
            matchKind: .domainSuffix,
            values: ["blocked.example"],
            target: .block
        ),
        HostRule(
            name: "OpenAI rule set",
            matchKind: .ruleSet,
            values: ["geosite-openai"],
            target: .subscriptionAuto(subscriptionID: subAID)
        ),
        HostRule(
            name: "Ports",
            matchKind: .port,
            values: ["443", "8443-8445"],
            target: .globalProxy
        ),
        HostRule(
            name: "IP CIDR",
            matchKind: .ipCIDR,
            values: ["203.0.113.0/24"],
            target: .direct
        ),
    ]

    let ruleSets = [
        RuleSetDefinition(
            tag: "geosite-openai",
            displayName: "OpenAI",
            remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-openai.srs",
            localFileName: "geosite-openai.json",
            enabled: true
        ),
        RuleSetDefinition(
            tag: "unused-rule-set",
            displayName: "Unused",
            remoteURL: "https://example.invalid/unused.srs",
            enabled: true
        ),
    ]

    let settings = AppSettings(
        tunnelMode: .tun,
        routingMode: .rule,
        defaultUnmatchedDirect: false,
        memoryLimitMB: 96,
        gogc: 100,
        mixedProxyPort: 2080,
        clashAPIPort: 19090,
        tunInterfaceName: "utun99",
        dns: DNSConfig(
            enableFakeIP: true,
            directDNSServer: "local",
            remoteDNSServer: "https://1.1.1.1/dns-query",
            bootstrapDNS: "local",
            fakeIPBypassDomains: ["local", "lan", "captive.apple.com"]
        )
    )

    let config = NativeVPNConfig(
        settings: settings,
        subscriptions: [subA, subB, subC, subD, subF],
        activeGlobalTarget: .subscriptionAuto(subscriptionID: subAID),
        appRules: appRules,
        hostRules: hostRules,
        ruleSets: ruleSets
    )

    let keys: [String: String] = [
        "vless": vless.nodeKey,
        "vmess": vmess.nodeKey,
        "trojan": trojan.nodeKey,
        "shadowsocks": shadowsocks.nodeKey,
        "shadowtls": shadowTLS.nodeKey,
        "hysteria2": hysteria2.nodeKey,
        "hysteria": hysteria.nodeKey,
        "tuic": tuic.nodeKey,
        "anytls": anyTLS.nodeKey,
        "masque": masque.nodeKey,
        "ssh": ssh.nodeKey,
        "socks": socks.nodeKey,
        "http": http.nodeKey,
        "raw": raw.nodeKey,
        "wireguard": wgNode.nodeKey,
        "amneziawg": awgNode.nodeKey,
        "unused": unusedNode.nodeKey,
        "detourBase": detourBase.nodeKey,
    ]

    return CompilerFixture(
        config: config,
        tempDirectory: tempDirectory,
        ruleSetsDirectory: ruleSetsDirectory,
        cacheFilePath: tempDirectory.appendingPathComponent("nativevpn-cache.db").path,
        clashSecret: "test-clash-secret",
        subAID: subAID,
        subBID: subBID,
        subCID: subCID,
        subDID: subDID,
        subFID: subFID,
        keys: keys
    )
}

private func makeSanitizerFixture() throws -> SanitizerFixture {
    let compilerFixture = try makeCompilerFixture()
    let compiled = try SingBoxConfigCompiler.compile(
        config: compilerFixture.config,
        clashAPISecret: compilerFixture.clashSecret,
        cacheFilePath: compilerFixture.cacheFilePath,
        ruleSetsDirectory: compilerFixture.ruleSetsDirectory.path
    )
    let json = try parseJSONObject(compiled.jsonData)
    return SanitizerFixture(
        json: json,
        compiledData: compiled.jsonData,
        tempDirectory: compilerFixture.tempDirectory,
        ruleSetsDirectory: compilerFixture.ruleSetsDirectory,
        cachePath: compilerFixture.cacheFilePath
    )
}

// MARK: - Helpers

private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("NativeVPNCompilerTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
    return url
}

private func parseJSONObject(_ data: Data) throws -> [String: Any] {
    let object: Any
    do {
        object = try JSONSerialization.jsonObject(with: data, options: [])
    } catch {
        throw TestFailure("Invalid JSON: \(error)")
    }
    guard let dictionary = object as? [String: Any] else {
        throw TestFailure("Expected JSON object")
    }
    return dictionary
}

private func serializeJSON(_ object: [String: Any]) throws -> Data {
    do {
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    } catch {
        throw TestFailure("Failed to serialize test JSON: \(error)")
    }
}

private func requireValue<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else {
        throw TestFailure("Missing required value: \(message)")
    }
    return value
}

private func requireDictionary(_ value: Any?, _ name: String) throws -> [String: Any] {
    guard let dictionary = value as? [String: Any] else {
        throw TestFailure("\(name) is not an object")
    }
    return dictionary
}

private func dictionaryArray(_ value: Any?, _ name: String) throws -> [[String: Any]] {
    guard let array = value as? [Any] else {
        throw TestFailure("\(name) is not an array")
    }
    var result: [[String: Any]] = []
    for (index, item) in array.enumerated() {
        guard let dictionary = item as? [String: Any] else {
            throw TestFailure("\(name)[\(index)] is not an object")
        }
        result.append(dictionary)
    }
    return result
}

private func requireIndex(
    in rules: [[String: Any]],
    where predicate: ([String: Any]) -> Bool
) throws -> Int {
    guard let index = rules.firstIndex(where: predicate) else {
        throw TestFailure("Expected rule was not found")
    }
    return index
}

private func expectSanitizerError<Result>(
    _ body: () throws -> Result
) throws -> SanitizerError {
    do {
        _ = try body()
    } catch let error as SanitizerError {
        return error
    } catch {
        throw error
    }
    throw TestFailure("Expected SanitizerError, but sanitize succeeded")
}

private func shortID(_ id: UUID) -> String {
    let compact = id.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    return String(compact.prefix(8))
}

private func replaceLocalRuleSetPath(
    in root: inout [String: Any],
    with newPath: String
) throws {
    var route = try requireDictionary(root["route"], "route")
    var ruleSets = try dictionaryArray(route["rule_set"], "route.rule_set")
    guard !ruleSets.isEmpty else {
        throw TestFailure("Expected at least one local rule_set")
    }
    ruleSets[0]["path"] = newPath
    route["rule_set"] = ruleSets
    root["route"] = route
}

private struct SingBoxCheckResult {
    let status: Int32
    let output: String
}

private func runSingBoxCheck(
    jsonData: Data,
    temporaryDirectory: URL
) throws -> SingBoxCheckResult {
    let binaryPath = singBoxBinaryPath()
    let inputURL = temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString).json")
    try jsonData.write(to: inputURL, options: .atomic)
    defer { try? FileManager.default.removeItem(at: inputURL) }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: binaryPath)
    process.arguments = ["check", "-c", inputURL.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe

    do {
        try process.run()
    } catch {
        throw TestFailure("Failed to launch \(binaryPath): \(error)")
    }

    let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(data: outputData, encoding: .utf8) ?? ""
    return SingBoxCheckResult(status: process.terminationStatus, output: output)
}

private func singBoxBinaryPath() -> String {
    if let override = ProcessInfo.processInfo.environment["NATIVEVPN_SING_BOX_BIN"],
       !override.isEmpty {
        return override
    }

    let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let fromSource = repositoryRoot.appendingPathComponent("build/sing-box").path
    if FileManager.default.isExecutableFile(atPath: fromSource) {
        return fromSource
    }

    let fromWorkingDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("build/sing-box")
        .path
    if FileManager.default.isExecutableFile(atPath: fromWorkingDirectory) {
        return fromWorkingDirectory
    }
    return fromSource
}
