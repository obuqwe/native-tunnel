import CryptoKit
import Foundation
import VPNCore

public func runSubscriptionTests(_ t: TestRunner) {
    runURIParserTests(t)
    runWireGuardConfTests(t)
    runClashYAMLTests(t)
    runXrayJSONTests(t)
    runSubscriptionParserTests(t)
    runHWIDProviderTests(t)
    runResponseHeaderTests(t)
    runSubscriptionMergerTests(t)
    runConfigStoreTests(t)
    runSettingsModelTests(t)
}

private func runXrayJSONTests(_ t: TestRunner) {
    t.test("SubscriptionParser: Xray JSON array (Happ/v2rayN) VLESS XHTTP + Hysteria2") {
        let json = """
        [
          {
            "remarks": "🇳🇱 NL XHTTP",
            "outbounds": [
              {
                "tag": "proxy",
                "protocol": "vless",
                "settings": {
                  "vnext": [{
                    "address": "nl.example.com",
                    "port": 443,
                    "users": [{ "id": "11111111-2222-3333-4444-555555555555", "encryption": "none", "flow": "" }]
                  }]
                },
                "streamSettings": {
                  "network": "xhttp",
                  "xhttpSettings": {
                    "mode": "packet-up",
                    "host": "cdn.example.com",
                    "path": "/xhttp",
                    "extra": { "xPaddingBytes": "100-1000" }
                  },
                  "security": "tls",
                  "tlsSettings": {
                    "serverName": "nl.example.com",
                    "fingerprint": "hellosafari_16_0",
                    "alpn": ["h2"]
                  }
                }
              },
              { "tag": "direct", "protocol": "freedom" }
            ]
          },
          {
            "remarks": "🇩🇪 DE HY2",
            "outbounds": [
              {
                "tag": "proxy",
                "protocol": "hysteria",
                "settings": { "address": "de.example.com", "port": 443, "version": 2 },
                "streamSettings": {
                  "network": "hysteria",
                  "hysteriaSettings": { "version": 2, "auth": "secret-hy2" },
                  "security": "tls",
                  "tlsSettings": { "serverName": "de.example.com", "alpn": ["h3"] }
                }
              }
            ]
          }
        ]
        """
        let parsed = SubscriptionParser.parse(rawText: json)
        try t.expectEqual(parsed.nodes.count, 2)
        try t.expectEqual(parsed.nodes[0].proto, .vless)
        try t.expectEqual(parsed.nodes[0].name, "🇳🇱 NL XHTTP")
        try t.expectEqual(parsed.nodes[0].transport?.type, "xhttp")
        try t.expectEqual(parsed.nodes[0].transport?.xhttpMode, "packet-up")
        try t.expectEqual(parsed.nodes[0].tls?.fingerprint, "safari")
        try t.expectEqual(parsed.nodes[1].proto, .hysteria2)
        try t.expectEqual(parsed.nodes[1].password, "secret-hy2")
    }
}

// MARK: - URI Parser

private func runURIParserTests(_ t: TestRunner) {
    t.test("URIParser: VLESS Reality + XHTTP + percent decoding") {
        let uri = "vless://11111111-2222-3333-4444-555555555555@edge.example.com:443?"
            + "security=reality&sni=reality.example.com&fp=chrome&pbk=Public%2BKey%3D&sid=a1b2"
            + "&flow=xtls-rprx-vision&type=xhttp&path=%2Fapi%2Fv1&host=cdn.example.com"
            + "&mode=packet-up&extra=%7B%22xPaddingBytes%22%3A%22100-1000%22%7D"
            + "&alpn=h2%2Chttp%2F1.1&allowInsecure=1&pqv=mlkem768%2Bpub"
            + "#%F0%9F%87%A9%F0%9F%87%AA%20DE%20Reality"

        let node = try requireValue(URIParser.parse(uri), "VLESS node")
        try t.expectEqual(node.proto, .vless)
        try t.expectEqual(node.server, "edge.example.com")
        try t.expectEqual(node.port, 443)
        try t.expectEqual(node.uuid, "11111111-2222-3333-4444-555555555555")
        try t.expectEqual(node.flow, "xtls-rprx-vision")
        try t.expectEqual(node.name, "🇩🇪 DE Reality")

        let tls = try requireValue(node.tls, "VLESS TLS")
        try t.expectEqual(tls.enabled, true)
        try t.expectEqual(tls.serverName, "reality.example.com")
        try t.expectEqual(tls.fingerprint, "chrome")
        try t.expectEqual(tls.realityPublicKey, "Public+Key=")
        try t.expectEqual(tls.realityShortID, "a1b2")
        try t.expectEqual(tls.realityMLKEM768, "mlkem768+pub")
        try t.expectEqual(tls.insecure, true)
        try t.expectEqual(tls.alpn, ["h2", "http/1.1"])

        let transport = try requireValue(node.transport, "VLESS transport")
        try t.expectEqual(transport.type, "xhttp")
        try t.expectEqual(transport.path, "/api/v1")
        try t.expectEqual(transport.host, "cdn.example.com")
        try t.expectEqual(transport.xhttpMode, "packet-up")
        try t.expectEqual(transport.xhttpExtraJSON, #"{"xPaddingBytes":"100-1000"}"#)

        let splitHTTP = try requireValue(
            URIParser.parse(
                "vless://uuid@split.example.com:443?security=tls&sni=split.example.com"
                    + "&type=splithttp&path=%2Fsplit&mode=stream-one#Split"
            ),
            "VLESS SplitHTTP"
        )
        try t.expectEqual(splitHTTP.transport?.type, "xhttp")
        try t.expectEqual(splitHTTP.transport?.xhttpMode, "stream-one")
    }

    t.test("URIParser: VMess base64 JSON and URL formats") {
        let payload: [String: Any] = [
            "v": "2",
            "ps": "VMess WS",
            "add": "vmess.example.com",
            "port": "443",
            "id": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            "aid": "2",
            "scy": "aes-128-gcm",
            "net": "ws",
            "type": "none",
            "host": "ws.example.com",
            "path": "/vmess",
            "tls": "tls",
            "sni": "vmess.example.com",
            "alpn": "h2,http/1.1",
            "fp": "chrome",
            "packetEncoding": "xudp",
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let vmessLink = "vmess://" + jsonData.base64EncodedString()

        let node = try requireValue(URIParser.parse(vmessLink), "VMess JSON node")
        try t.expectEqual(node.proto, .vmess)
        try t.expectEqual(node.name, "VMess WS")
        try t.expectEqual(node.server, "vmess.example.com")
        try t.expectEqual(node.port, 443)
        try t.expectEqual(node.uuid, "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        try t.expectEqual(node.alterId, 2)
        try t.expectEqual(node.method, "aes-128-gcm")
        try t.expectEqual(node.packetEncoding, "xudp")
        try t.expectEqual(node.tls?.enabled, true)
        try t.expectEqual(node.tls?.serverName, "vmess.example.com")
        try t.expectEqual(node.tls?.fingerprint, "chrome")
        try t.expectEqual(node.tls?.alpn, ["h2", "http/1.1"])
        try t.expectEqual(node.transport?.type, "ws")
        try t.expectEqual(node.transport?.path, "/vmess")
        try t.expectEqual(node.transport?.host, "ws.example.com")

        let urlNode = try requireValue(
            URIParser.parse(
                "vmess://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@vm.example.com:8443"
                    + "?encryption=auto&alterId=1&security=tls&sni=vm.example.com"
                    + "&fp=firefox&type=grpc&serviceName=vm-grpc&alpn=h2"
                    + "&allowInsecure=1#VMess%20gRPC"
            ),
            "VMess URL node"
        )
        try t.expectEqual(urlNode.uuid, "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        try t.expectEqual(urlNode.method, "auto")
        try t.expectEqual(urlNode.alterId, 1)
        try t.expectEqual(urlNode.name, "VMess gRPC")
        try t.expectEqual(urlNode.tls?.serverName, "vm.example.com")
        try t.expectEqual(urlNode.tls?.fingerprint, "firefox")
        try t.expectEqual(urlNode.tls?.insecure, true)
        try t.expectEqual(urlNode.transport?.type, "grpc")
        try t.expectEqual(urlNode.transport?.serviceName, "vm-grpc")
    }

    t.test("URIParser: Trojan TLS/Reality + WebSocket") {
        let node = try requireValue(
            URIParser.parse(
                "trojan://p%40ss%3Aword@trojan.example.com:443"
                    + "?sni=t.example.com&fp=firefox&pbk=trojanPub&sid=ff"
                    + "&type=ws&path=%2Ftr&host=cdn.t.example.com&alpn=h2"
                    + "&allowInsecure=1#Trojan%20WS"
            ),
            "Trojan node"
        )
        try t.expectEqual(node.proto, .trojan)
        try t.expectEqual(node.password, "p@ss:word")
        try t.expectEqual(node.name, "Trojan WS")
        try t.expectEqual(node.tls?.enabled, true)
        try t.expectEqual(node.tls?.serverName, "t.example.com")
        try t.expectEqual(node.tls?.fingerprint, "firefox")
        try t.expectEqual(node.tls?.realityPublicKey, "trojanPub")
        try t.expectEqual(node.tls?.realityShortID, "ff")
        try t.expectEqual(node.tls?.insecure, true)
        try t.expectEqual(node.tls?.alpn, ["h2"])
        try t.expectEqual(node.transport?.type, "ws")
        try t.expectEqual(node.transport?.path, "/tr")
        try t.expectEqual(node.transport?.host, "cdn.t.example.com")
    }

    t.test("URIParser: Shadowsocks 2022, SIP002 base64, legacy and plugin") {
        let ss2022 = try requireValue(
            URIParser.parse(
                "ss://2022-blake3-aes-128-gcm:s3cr3t%2Bkey%3D@ss2022.example.com:8388"
                    + "?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dcdn.example.com#SS-2022"
            ),
            "SS-2022 node"
        )
        try t.expectEqual(ss2022.proto, .shadowsocks)
        try t.expectEqual(ss2022.method, "2022-blake3-aes-128-gcm")
        try t.expectEqual(ss2022.password, "s3cr3t+key=")
        try t.expectEqual(ss2022.plugin, "obfs-local")
        try t.expectEqual(ss2022.pluginOpts, "obfs=http;obfs-host=cdn.example.com")

        let sip002Credentials = urlSafeBase64NoPadding("aes-256-gcm:pass:with:colon")
        let sip002 = try requireValue(
            URIParser.parse("ss://\(sip002Credentials)@sip.example.com:8388#SIP002"),
            "SIP002 node"
        )
        try t.expectEqual(sip002.method, "aes-256-gcm")
        try t.expectEqual(sip002.password, "pass:with:colon")
        try t.expectEqual(sip002.server, "sip.example.com")
        try t.expectEqual(sip002.port, 8388)
        try t.expectEqual(sip002.name, "SIP002")

        let legacyToken = Data(
            "chacha20-ietf-poly1305:legacy-secret@legacy.example.com:8389".utf8
        ).base64EncodedString()
        let legacy = try requireValue(
            URIParser.parse("ss://\(legacyToken)#Legacy"),
            "Legacy Shadowsocks node"
        )
        try t.expectEqual(legacy.method, "chacha20-ietf-poly1305")
        try t.expectEqual(legacy.password, "legacy-secret")
        try t.expectEqual(legacy.server, "legacy.example.com")
        try t.expectEqual(legacy.port, 8389)
        try t.expectEqual(legacy.name, "Legacy")
    }

    t.test("URIParser: Hysteria2 and Hysteria v1") {
        let hy2 = try requireValue(
            URIParser.parse(
                "hy2://p%40ss@hy2.example.com:443?sni=hy2.example.com&insecure=1"
                    + "&obfs=salamander&obfs-password=obfs%26secret"
                    + "&upmbps=100&downmbps=250&alpn=h3#Hy2"
            ),
            "Hysteria2 node"
        )
        try t.expectEqual(hy2.proto, .hysteria2)
        try t.expectEqual(hy2.password, "p@ss")
        try t.expectEqual(hy2.obfsType, "salamander")
        try t.expectEqual(hy2.obfsPassword, "obfs&secret")
        try t.expectEqual(hy2.upMbps, 100)
        try t.expectEqual(hy2.downMbps, 250)
        try t.expectEqual(hy2.tls?.enabled, true)
        try t.expectEqual(hy2.tls?.serverName, "hy2.example.com")
        try t.expectEqual(hy2.tls?.insecure, true)
        try t.expectEqual(hy2.tls?.alpn, ["h3"])

        let hy1 = try requireValue(
            URIParser.parse(
                "hysteria://hy1.example.com:443?auth=token123&peer=peer.example.com"
                    + "&upmbps=50&downmbps=120&obfs=xplus&alpn=h3&insecure=1#Hysteria"
            ),
            "Hysteria v1 node"
        )
        try t.expectEqual(hy1.proto, .hysteria)
        try t.expectEqual(hy1.password, "token123")
        try t.expectEqual(hy1.obfsType, "xplus")
        try t.expectEqual(hy1.upMbps, 50)
        try t.expectEqual(hy1.downMbps, 120)
        try t.expectEqual(hy1.tls?.serverName, "peer.example.com")
        try t.expectEqual(hy1.tls?.insecure, true)
        try t.expectEqual(hy1.tls?.alpn, ["h3"])
    }

    t.test("URIParser: TUIC, AnyTLS, SOCKS, HTTP(S), SSH") {
        let tuic = try requireValue(
            URIParser.parse(
                "tuic://uuid-tuic:pass%3Aword@tuic.example.com:443"
                    + "?sni=tuic.example.com&alpn=h3&congestion_control=bbr"
                    + "&udp_relay_mode=native&allow_insecure=1#TUIC"
            ),
            "TUIC node"
        )
        try t.expectEqual(tuic.proto, .tuic)
        try t.expectEqual(tuic.uuid, "uuid-tuic")
        try t.expectEqual(tuic.password, "pass:word")
        try t.expectEqual(tuic.congestionControl, "bbr")
        try t.expectEqual(tuic.udpRelayMode, "native")
        try t.expectEqual(tuic.tls?.serverName, "tuic.example.com")
        try t.expectEqual(tuic.tls?.insecure, true)
        try t.expectEqual(tuic.tls?.alpn, ["h3"])

        let anytls = try requireValue(
            URIParser.parse(
                "anytls://secret%21@any.example.com:443?sni=any.example.com"
                    + "&fp=chrome&alpn=h2&insecure=1#AnyTLS"
            ),
            "AnyTLS node"
        )
        try t.expectEqual(anytls.proto, .anytls)
        try t.expectEqual(anytls.password, "secret!")
        try t.expectEqual(anytls.tls?.serverName, "any.example.com")
        try t.expectEqual(anytls.tls?.fingerprint, "chrome")
        try t.expectEqual(anytls.tls?.insecure, true)

        let socks = try requireValue(
            URIParser.parse("socks5://user:p%40ss@socks.example.com:1080#SOCKS"),
            "SOCKS node"
        )
        try t.expectEqual(socks.proto, .socks)
        try t.expectEqual(socks.username, "user")
        try t.expectEqual(socks.password, "p@ss")

        let encodedSocksCredentials = Data("socksuser:sockspass".utf8).base64EncodedString()
        let socksBase64 = try requireValue(
            URIParser.parse("socks://\(encodedSocksCredentials)@socks2.example.com:1080#SOCKS64"),
            "SOCKS base64 node"
        )
        try t.expectEqual(socksBase64.username, "socksuser")
        try t.expectEqual(socksBase64.password, "sockspass")

        let http = try requireValue(
            URIParser.parse("http://user:pass@http.example.com:8080#HTTP"),
            "HTTP node"
        )
        try t.expectEqual(http.proto, .http)
        try t.expectEqual(http.username, "user")
        try t.expectEqual(http.password, "pass")
        try t.expectEqual(http.tls, nil)

        let https = try requireValue(
            URIParser.parse("https://user:pass@https.example.com:443?sni=tls.example.com#HTTPS"),
            "HTTPS node"
        )
        try t.expectEqual(https.proto, .http)
        try t.expectEqual(https.tls?.enabled, true)
        try t.expectEqual(https.tls?.serverName, "tls.example.com")

        let httpTLS = try requireValue(
            URIParser.parse(
                "http://user:pass@proxy.example.com:8080?security=tls"
                    + "&sni=tls.proxy.example.com#HTTP%20TLS"
            ),
            "HTTP over TLS node"
        )
        try t.expectEqual(httpTLS.tls?.enabled, true)
        try t.expectEqual(httpTLS.tls?.serverName, "tls.proxy.example.com")

        let ssh = try requireValue(
            URIParser.parse(
                "ssh://admin:sshpass@ssh.example.com:2222?privateKey=keydata#SSH"
            ),
            "SSH node"
        )
        try t.expectEqual(ssh.proto, .ssh)
        try t.expectEqual(ssh.username, "admin")
        try t.expectEqual(ssh.password, "sshpass")
        try t.expectEqual(ssh.privateKey, "keydata")
        try t.expectEqual(ssh.port, 2222)
    }

    t.test("URIParser: WireGuard and AmneziaWG") {
        let wg = try requireValue(
            URIParser.parse(
                "wg://private%2Bkey%3D@wg.example.com:51820"
                    + "?publicKey=public%2Bkey%3D"
                    + "&address=10.0.0.2%2F32%2Cfd00%3A%3A2%2F128"
                    + "&presharedKey=psk%3D&mtu=1420&reserved=1%2C2%2C3#WG"
            ),
            "WireGuard node"
        )
        try t.expectEqual(wg.proto, .wireguard)
        let wgConfig = try requireValue(wg.wireGuard, "WG config")
        try t.expectEqual(wgConfig.privateKey, "private+key=")
        try t.expectEqual(wgConfig.peerPublicKey, "public+key=")
        try t.expectEqual(wgConfig.preSharedKey, "psk=")
        try t.expectEqual(wgConfig.localAddresses, ["10.0.0.2/32", "fd00::2/128"])
        try t.expectEqual(wgConfig.mtu, 1420)
        try t.expectEqual(wgConfig.reserved, [1, 2, 3])

        let awg = try requireValue(
            URIParser.parse(
                "awg://privKey@awg.example.com:51820?publicKey=pubKey"
                    + "&address=10.0.0.3%2F32&jc=4&jmin=40&jmax=70"
                    + "&s1=10&s2=20&s3=30&s4=40"
                    + "&h1=100-200&h2=201&h3=301&h4=401&i1=%3Cb%200x1234%3E#AWG"
            ),
            "AmneziaWG node"
        )
        try t.expectEqual(awg.proto, .amneziawg)
        let awgConfig = try requireValue(awg.wireGuard, "AWG config")
        try t.expectEqual(awgConfig.jc, 4)
        try t.expectEqual(awgConfig.jmin, 40)
        try t.expectEqual(awgConfig.jmax, 70)
        try t.expectEqual(awgConfig.s1, 10)
        try t.expectEqual(awgConfig.s2, 20)
        try t.expectEqual(awgConfig.s3, 30)
        try t.expectEqual(awgConfig.s4, 40)
        try t.expectEqual(awgConfig.h1, "100-200")
        try t.expectEqual(awgConfig.h2, "201")
        try t.expectEqual(awgConfig.h3, "301")
        try t.expectEqual(awgConfig.h4, "401")
        try t.expectEqual(awgConfig.i1, "<b 0x1234>")
    }
}

// MARK: - WireGuard .conf

private func runWireGuardConfTests(_ t: TestRunner) {
    t.test("WireGuardConfParser: AmneziaWG INI with IPv6 endpoint") {
        let conf = """
        [Interface]
        PrivateKey = awg-private==
        Address = 10.8.0.2/32, fd00:8::2/128
        MTU = 1280 # inline comment
        Jc = 4
        Jmin = 40
        Jmax = 70
        S1 = 10
        S2 = 20
        S3 = 30
        S4 = 40
        H1 = 100-200
        H2 = 201
        H3 = 301
        H4 = 401
        I1 = <b 0x1234>
        I5 = <r 32>

        [Peer]
        PublicKey = awg-public==
        PresharedKey = awg-preshered==
        Endpoint = [2001:db8::1]:51820
        Reserved = 1, 2, 3
        """

        try t.expect(WireGuardConfParser.looksLikeConfig(conf))
        let node = try requireValue(
            WireGuardConfParser.parse(conf, defaultName: "WG Main"),
            "AWG conf node"
        )
        try t.expectEqual(node.name, "WG Main")
        try t.expectEqual(node.proto, .amneziawg)
        try t.expectEqual(node.server, "2001:db8::1")
        try t.expectEqual(node.port, 51820)

        let wg = try requireValue(node.wireGuard, "AWG config")
        try t.expectEqual(wg.privateKey, "awg-private==")
        try t.expectEqual(wg.peerPublicKey, "awg-public==")
        try t.expectEqual(wg.preSharedKey, "awg-preshered==")
        try t.expectEqual(wg.localAddresses, ["10.8.0.2/32", "fd00:8::2/128"])
        try t.expectEqual(wg.mtu, 1280)
        try t.expectEqual(wg.reserved, [1, 2, 3])
        try t.expectEqual(wg.jc, 4)
        try t.expectEqual(wg.jmin, 40)
        try t.expectEqual(wg.jmax, 70)
        try t.expectEqual(wg.s1, 10)
        try t.expectEqual(wg.s2, 20)
        try t.expectEqual(wg.s3, 30)
        try t.expectEqual(wg.s4, 40)
        try t.expectEqual(wg.h1, "100-200")
        try t.expectEqual(wg.h2, "201")
        try t.expectEqual(wg.h3, "301")
        try t.expectEqual(wg.h4, "401")
        try t.expectEqual(wg.i1, "<b 0x1234>")
        try t.expectEqual(wg.i5, "<r 32>")
    }

    t.test("WireGuardConfParser: plain WireGuard and bracket ::1 endpoint") {
        let standardConf = """
        [Interface]
        PrivateKey = wg-private
        Address = 10.9.0.2/32
        MTU = 1420

        [Peer]
        PublicKey = wg-public
        Endpoint = vpn.example.com:51820
        """
        let standard = try requireValue(
            WireGuardConfParser.parse(standardConf),
            "Standard WG node"
        )
        try t.expectEqual(standard.proto, .wireguard)
        try t.expectEqual(standard.server, "vpn.example.com")
        try t.expectEqual(standard.port, 51820)
        try t.expectEqual(standard.wireGuard?.localAddresses, ["10.9.0.2/32"])

        let loopbackConf = """
        [Interface]
        PrivateKey = private
        Address = 10.9.0.3/32

        [Peer]
        PublicKey = public
        Endpoint = [::1]:51820
        """
        let loopback = try requireValue(
            WireGuardConfParser.parse(loopbackConf),
            "IPv6 loopback WG node"
        )
        try t.expectEqual(loopback.server, "::1")
        try t.expectEqual(loopback.port, 51820)
    }
}

// MARK: - Clash YAML

private func runClashYAMLTests(_ t: TestRunner) {
    t.test("ClashYAMLParser: all proxy types, Reality, XHTTP, AWG, ShadowTLS") {
        let yaml = """
        proxies:
          - name: "VLESS Reality XHTTP"
            type: vless
            server: vless.example.com
            port: 443
            uuid: uuid-vless
            network: xhttp
            tls: true
            servername: cdn.example.com
            flow: xtls-rprx-vision
            client-fingerprint: chrome
            reality-opts:
              public-key: reality-pub
              short-id: abcd
            xhttp-opts:
              path: /xhttp
              host: xhttp.example.com
              mode: auto
              extra:
                xPaddingBytes: "100-1000"
            alpn: [h2, http/1.1]
            skip-cert-verify: true
          - name: "VMess WS"
            type: vmess
            server: vmess.example.com
            port: 8443
            uuid: uuid-vmess
            alterId: 0
            cipher: auto
            tls: true
            servername: vmess.example.com
            network: ws
            ws-opts:
              path: /ws
              headers:
                Host: ws.example.com
          - name: "Trojan gRPC"
            type: trojan
            server: trojan.example.com
            port: 443
            password: trojan-pass
            sni: trojan.example.com
            network: grpc
            grpc-opts:
              grpc-service-name: grpc-svc
          - name: "SS Obfs"
            type: ss
            server: ss.example.com
            port: 8388
            cipher: aes-256-gcm
            password: ss-pass
            plugin: obfs-local
            plugin-opts:
              obfs: http
              obfs-host: ss-cdn.example.com
          - name: "SS ShadowTLS"
            type: ss
            server: shadow.example.com
            port: 443
            cipher: aes-128-gcm
            password: inner-pass
            plugin: shadow-tls
            plugin-opts:
              host: cloudflare.example.com
              password: outer-pass
              version: 3
          - name: "Hy2"
            type: hysteria2
            server: hy2.example.com
            port: 443
            password: hy2-pass
            sni: hy2.example.com
            obfs: salamander
            obfs-password: obfs-pass
            up: "100 Mbps"
            down: "250 Mbps"
          - name: "Hy1"
            type: hysteria
            server: hy1.example.com
            port: 443
            auth-str: hy1-auth
            peer: hy1.example.com
            up: "50 Mbps"
            down: "100 Mbps"
            obfs: xplus
            alpn: [h3]
          - name: "TUIC"
            type: tuic
            server: tuic.example.com
            port: 443
            uuid: uuid-tuic
            password: tuic-pass
            sni: tuic.example.com
            congestion-controller: bbr
            udp-relay-mode: native
            alpn: [h3]
          - name: "AnyTLS"
            type: anytls
            server: any.example.com
            port: 443
            password: any-pass
            sni: any.example.com
            client-fingerprint: chrome
            alpn: [h2]
          - name: "WG AWG"
            type: wireguard
            server: wg.example.com
            port: 51820
            ip: 172.16.0.2/32
            ipv6: fd00::2/128
            private-key: wg-private
            public-key: wg-public
            pre-shared-key: wg-psk
            reserved: [1, 2, 3]
            mtu: 1280
            amnezia-wg-option:
              jc: 4
              jmin: 40
              jmax: 70
              s1: 10
              s2: 20
              h1: 100-200
              h2: 250
              h3: 1
              i1: "<b 0x1234>"
          - name: "SOCKS"
            type: socks5
            server: socks.example.com
            port: 1080
            username: socks-user
            password: socks-pass
          - name: "HTTP Proxy"
            type: http
            server: http.example.com
            port: 8080
            username: http-user
            password: http-pass
            tls: true
            sni: http.example.com
          - name: "SSH"
            type: ssh
            server: ssh.example.com
            port: 22
            username: ssh-user
            password: ssh-pass
            private-key: ssh-key
          - name: "Direct ShadowTLS"
            type: shadowtls
            server: direct-shadow.example.com
            port: 443
            password: stls-pass
            sni: direct-shadow.example.com
            version: 3
        """

        let nodes = ClashYAMLParser.parse(yaml: yaml)
        try t.expectEqual(nodes.count, 14, "Clash proxy count")

        let vless = try node(named: "VLESS Reality XHTTP", in: nodes)
        try t.expectEqual(vless.proto, .vless)
        try t.expectEqual(vless.uuid, "uuid-vless")
        try t.expectEqual(vless.flow, "xtls-rprx-vision")
        try t.expectEqual(vless.tls?.serverName, "cdn.example.com")
        try t.expectEqual(vless.tls?.fingerprint, "chrome")
        try t.expectEqual(vless.tls?.realityPublicKey, "reality-pub")
        try t.expectEqual(vless.tls?.realityShortID, "abcd")
        try t.expectEqual(vless.tls?.insecure, true)
        try t.expectEqual(vless.tls?.alpn, ["h2", "http/1.1"])
        try t.expectEqual(vless.transport?.type, "xhttp")
        try t.expectEqual(vless.transport?.path, "/xhttp")
        try t.expectEqual(vless.transport?.host, "xhttp.example.com")
        try t.expectEqual(vless.transport?.xhttpMode, "auto")
        try t.expectEqual(
            vless.transport?.xhttpExtraJSON,
            #"{"xPaddingBytes":"100-1000"}"#
        )

        let vmess = try node(named: "VMess WS", in: nodes)
        try t.expectEqual(vmess.proto, .vmess)
        try t.expectEqual(vmess.method, "auto")
        try t.expectEqual(vmess.alterId, 0)
        try t.expectEqual(vmess.tls?.enabled, true)
        try t.expectEqual(vmess.transport?.type, "ws")
        try t.expectEqual(vmess.transport?.path, "/ws")
        try t.expectEqual(vmess.transport?.host, "ws.example.com")
        try t.expectEqual(vmess.transport?.headers?["Host"], "ws.example.com")

        let trojan = try node(named: "Trojan gRPC", in: nodes)
        try t.expectEqual(trojan.proto, .trojan)
        try t.expectEqual(trojan.password, "trojan-pass")
        try t.expectEqual(trojan.tls?.serverName, "trojan.example.com")
        try t.expectEqual(trojan.transport?.type, "grpc")
        try t.expectEqual(trojan.transport?.serviceName, "grpc-svc")

        let ss = try node(named: "SS Obfs", in: nodes)
        try t.expectEqual(ss.proto, .shadowsocks)
        try t.expectEqual(ss.method, "aes-256-gcm")
        try t.expectEqual(ss.password, "ss-pass")
        try t.expectEqual(ss.plugin, "obfs-local")
        try t.expect(ss.pluginOpts?.contains("obfs=http") == true, "SS obfs option")
        try t.expect(
            ss.pluginOpts?.contains("obfs-host=ss-cdn.example.com") == true,
            "SS obfs-host option"
        )

        let shadowPlugin = try node(named: "SS ShadowTLS", in: nodes)
        try t.expectEqual(shadowPlugin.proto, .shadowtls)
        try t.expectEqual(shadowPlugin.method, "aes-128-gcm")
        try t.expectEqual(shadowPlugin.password, "inner-pass")
        try t.expectEqual(shadowPlugin.plugin, "shadow-tls")
        try t.expectEqual(shadowPlugin.shadowTLSVersion, 3)
        try t.expectEqual(shadowPlugin.tls?.serverName, "cloudflare.example.com")
        try t.expect(
            shadowPlugin.pluginOpts?.contains("password=outer-pass") == true,
            "ShadowTLS password retained in pluginOpts"
        )

        let hy2 = try node(named: "Hy2", in: nodes)
        try t.expectEqual(hy2.proto, .hysteria2)
        try t.expectEqual(hy2.password, "hy2-pass")
        try t.expectEqual(hy2.obfsType, "salamander")
        try t.expectEqual(hy2.obfsPassword, "obfs-pass")
        try t.expectEqual(hy2.upMbps, 100)
        try t.expectEqual(hy2.downMbps, 250)
        try t.expectEqual(hy2.tls?.serverName, "hy2.example.com")

        let hy1 = try node(named: "Hy1", in: nodes)
        try t.expectEqual(hy1.proto, .hysteria)
        try t.expectEqual(hy1.password, "hy1-auth")
        try t.expectEqual(hy1.obfsType, "xplus")
        try t.expectEqual(hy1.upMbps, 50)
        try t.expectEqual(hy1.downMbps, 100)
        try t.expectEqual(hy1.tls?.serverName, "hy1.example.com")
        try t.expectEqual(hy1.tls?.alpn, ["h3"])

        let tuic = try node(named: "TUIC", in: nodes)
        try t.expectEqual(tuic.proto, .tuic)
        try t.expectEqual(tuic.uuid, "uuid-tuic")
        try t.expectEqual(tuic.password, "tuic-pass")
        try t.expectEqual(tuic.congestionControl, "bbr")
        try t.expectEqual(tuic.udpRelayMode, "native")
        try t.expectEqual(tuic.tls?.serverName, "tuic.example.com")

        let anytls = try node(named: "AnyTLS", in: nodes)
        try t.expectEqual(anytls.proto, .anytls)
        try t.expectEqual(anytls.password, "any-pass")
        try t.expectEqual(anytls.tls?.fingerprint, "chrome")

        let wg = try node(named: "WG AWG", in: nodes)
        try t.expectEqual(wg.proto, .amneziawg)
        let wgConfig = try requireValue(wg.wireGuard, "Clash AWG config")
        try t.expectEqual(wgConfig.privateKey, "wg-private")
        try t.expectEqual(wgConfig.peerPublicKey, "wg-public")
        try t.expectEqual(wgConfig.preSharedKey, "wg-psk")
        try t.expectEqual(wgConfig.localAddresses, ["172.16.0.2/32", "fd00::2/128"])
        try t.expectEqual(wgConfig.reserved, [1, 2, 3])
        try t.expectEqual(wgConfig.mtu, 1280)
        try t.expectEqual(wgConfig.jc, 4)
        try t.expectEqual(wgConfig.jmin, 40)
        try t.expectEqual(wgConfig.jmax, 70)
        try t.expectEqual(wgConfig.s1, 10)
        try t.expectEqual(wgConfig.s2, 20)
        try t.expectEqual(wgConfig.h1, "100-200")
        try t.expectEqual(wgConfig.h2, "250")
        try t.expectEqual(wgConfig.h3, "1")
        try t.expectEqual(wgConfig.i1, "<b 0x1234>")

        let socks = try node(named: "SOCKS", in: nodes)
        try t.expectEqual(socks.proto, .socks)
        try t.expectEqual(socks.username, "socks-user")
        try t.expectEqual(socks.password, "socks-pass")

        let http = try node(named: "HTTP Proxy", in: nodes)
        try t.expectEqual(http.proto, .http)
        try t.expectEqual(http.username, "http-user")
        try t.expectEqual(http.password, "http-pass")
        try t.expectEqual(http.tls?.enabled, true)
        try t.expectEqual(http.tls?.serverName, "http.example.com")

        let ssh = try node(named: "SSH", in: nodes)
        try t.expectEqual(ssh.proto, .ssh)
        try t.expectEqual(ssh.username, "ssh-user")
        try t.expectEqual(ssh.password, "ssh-pass")
        try t.expectEqual(ssh.privateKey, "ssh-key")

        let directShadow = try node(named: "Direct ShadowTLS", in: nodes)
        try t.expectEqual(directShadow.proto, .shadowtls)
        try t.expectEqual(directShadow.password, "stls-pass")
        try t.expectEqual(directShadow.shadowTLSVersion, 3)
        try t.expectEqual(directShadow.tls?.serverName, "direct-shadow.example.com")
    }
}

// MARK: - Subscription Parser

private func runSubscriptionParserTests(_ t: TestRunner) {
    t.test("SubscriptionParser: plain URI list filters fake info nodes") {
        let text = """
        vless://uuid-valid-1@valid1.example.com:443?security=tls&sni=valid1.example.com#Valid%20One
        vless://fake@127.0.0.1:443#%F0%9F%93%8A%20Remaining:%2084%20GB
        vless://fake@0.0.0.0:443#Traffic%20Zero
        vless://fake@info.example.com:0#Traffic
        vless://fake@info.example.com:70000#Expire
        vless://fake@localhost:443#Max%20devices%20reached
        vless://fake@[::1]:443#%D0%9F%D1%80%D0%B5%D0%B2%D1%8B%D1%88%D0%B5%D0%BD%20%D0%BB%D0%B8%D0%BC%D0%B8%D1%82
        vless://uuid-valid-2@valid2.example.com:443#Traffic%20US
        vless://fake@127.0.0.1:443#%F0%9F%93%8A%20Remaining:%2084%20GB
        """

        let parsed = SubscriptionParser.parse(rawText: text, defaultNamePrefix: "Test")
        try t.expectEqual(parsed.nodes.count, 2, "valid node count")
        try t.expectEqual(
            Set(parsed.nodes.map(\.name)),
            Set(["Valid One", "Traffic US"])
        )
        try t.expect(parsed.nodes.allSatisfy { $0.server.hasSuffix("valid1.example.com") || $0.server.hasSuffix("valid2.example.com") })

        let expectedNotices: Set<String> = [
            "📊 Remaining: 84 GB",
            "Traffic Zero",
            "Traffic",
            "Expire",
            "Max devices reached",
            "Превышен лимит",
        ]
        try t.expectEqual(Set(parsed.infoNotices), expectedNotices)
        try t.expectEqual(parsed.infoNotices.count, 6, "notices deduplicated")
    }

    t.test("SubscriptionParser: Base64 URL-safe without padding") {
        let lines = [
            "vless://uuid-one@one.example.com:443#One",
            "vless://fake@127.0.0.1:443#%F0%9F%93%8A%20Remaining:%2010%20GB",
            "trojan://pass@two.example.com:443?sni=two.example.com&type=ws&path=%2Fws#Two",
            "vless://fake@info.example.com:0#Traffic",
        ].joined(separator: "\n")
        let encoded = urlSafeBase64NoPadding(lines)
        try t.expect(!encoded.contains("="), "no base64 padding")
        try t.expect(!encoded.contains("+"), "no standard plus")
        try t.expect(!encoded.contains("/"), "no standard slash")

        let parsed = SubscriptionParser.parse(rawText: encoded, defaultNamePrefix: "B64")
        try t.expectEqual(parsed.nodes.count, 2)
        try t.expectEqual(Set(parsed.nodes.map(\.name)), Set(["One", "Two"]))
        try t.expectEqual(
            Set(parsed.infoNotices),
            Set(["📊 Remaining: 10 GB", "Traffic"])
        )
    }

    t.test("SubscriptionParser: default name prefix and empty input") {
        let parsed = SubscriptionParser.parse(
            rawText: "vless://uuid@node.example.com:443",
            defaultNamePrefix: "My Sub"
        )
        try t.expectEqual(parsed.nodes.count, 1)
        try t.expectEqual(parsed.nodes.first?.name, "My Sub 1")
        try t.expectEqual(SubscriptionParser.parse(rawText: "   \n\t"), ParsedSubscriptionContent())
    }

    t.test("SubscriptionParser: auto-detects Clash YAML and WireGuard conf") {
        let yaml = """
        proxies:
          - name: Auto Clash
            type: trojan
            server: clash.example.com
            port: 443
            password: secret
            sni: clash.example.com
        """
        let clash = SubscriptionParser.parse(rawText: yaml)
        try t.expectEqual(clash.nodes.count, 1)
        try t.expectEqual(clash.nodes.first?.proto, .trojan)
        try t.expectEqual(clash.nodes.first?.name, "Auto Clash")

        let conf = """
        [Interface]
        PrivateKey = private
        Address = 10.0.0.2/32
        [Peer]
        PublicKey = public
        Endpoint = wg-auto.example.com:51820
        """
        let wg = SubscriptionParser.parse(rawText: conf, defaultNamePrefix: "Auto WG")
        try t.expectEqual(wg.nodes.count, 1)
        try t.expectEqual(wg.nodes.first?.proto, .wireguard)
        try t.expectEqual(wg.nodes.first?.name, "Auto WG")
        try t.expectEqual(wg.nodes.first?.server, "wg-auto.example.com")
    }

    t.test("SubscriptionParser: auto-detects Sing-box JSON outbounds and endpoints") {
        let json = """
        {
          "outbounds": [
            {
              "type": "vless",
              "tag": "SB VLESS",
              "server": "sb.example.com",
              "server_port": 443,
              "uuid": "11111111-1111-1111-1111-111111111111",
              "flow": "xtls-rprx-vision",
              "tls": {
                "enabled": true,
                "server_name": "reality.sb.example.com",
                "utls": {"enabled": true, "fingerprint": "chrome"},
                "reality": {
                  "enabled": true,
                  "public_key": "sb-pub",
                  "short_id": "abcd"
                }
              },
              "transport": {
                "type": "ws",
                "path": "/sb",
                "headers": {"Host": "sb-cdn.example.com"}
              }
            },
            {"type": "direct", "tag": "direct"},
            {
              "type": "custom-proto",
              "tag": "Raw PB",
              "server": "raw.example.com",
              "server_port": 9443
            }
          ],
          "endpoints": [
            {
              "type": "wireguard",
              "tag": "SB WG",
              "private_key": "sb-private",
              "address": ["172.16.0.2/32", "fd00::2/128"],
              "mtu": 1420,
              "peers": [
                {
                  "address": "wg-sb.example.com",
                  "port": 51820,
                  "public_key": "sb-public",
                  "pre_shared_key": "sb-psk",
                  "reserved": [1, 2, 3]
                }
              ]
            }
          ]
        }
        """

        let parsed = SubscriptionParser.parse(rawText: json)
        try t.expectEqual(parsed.nodes.count, 3, "Sing-box nodes")

        let vless = try node(named: "SB VLESS", in: parsed.nodes)
        try t.expectEqual(vless.proto, .vless)
        try t.expectEqual(vless.tls?.serverName, "reality.sb.example.com")
        try t.expectEqual(vless.tls?.fingerprint, "chrome")
        try t.expectEqual(vless.tls?.realityPublicKey, "sb-pub")
        try t.expectEqual(vless.tls?.realityShortID, "abcd")
        try t.expectEqual(vless.transport?.type, "ws")
        try t.expectEqual(vless.transport?.path, "/sb")
        try t.expectEqual(vless.transport?.host, "sb-cdn.example.com")

        let raw = try node(named: "Raw PB", in: parsed.nodes)
        try t.expectEqual(raw.proto, .rawSingBox)
        try t.expect(raw.rawSingBoxJSON?.contains("custom-proto") == true, "raw JSON preserved")

        let wg = try node(named: "SB WG", in: parsed.nodes)
        try t.expectEqual(wg.proto, .wireguard)
        try t.expectEqual(wg.server, "wg-sb.example.com")
        try t.expectEqual(wg.port, 51820)
        try t.expectEqual(wg.wireGuard?.privateKey, "sb-private")
        try t.expectEqual(wg.wireGuard?.peerPublicKey, "sb-public")
        try t.expectEqual(wg.wireGuard?.preSharedKey, "sb-psk")
        try t.expectEqual(wg.wireGuard?.localAddresses, ["172.16.0.2/32", "fd00::2/128"])
        try t.expectEqual(wg.wireGuard?.reserved, [1, 2, 3])
        try t.expectEqual(wg.wireGuard?.mtu, 1420)
    }
}

// MARK: - HWID Provider

private func runHWIDProviderTests(_ t: TestRunner) {
    t.test("HWIDProvider: stable/per-domain HMAC, raw, custom, disabled and regex") {
        let platformUUID = "TEST-PLATFORM-UUID-1234"
        let provider = HWIDProvider(
            platformUUID: platformUUID,
            deviceModel: "Mac15,3",
            osVersion: "26.6.2"
        )

        let stable = try requireValue(
            provider.generateHWID(mode: .stableHMAC),
            "stable HWID"
        )
        try t.expectEqual(
            stable,
            expectedUUIDHMAC(key: platformUUID, message: "NativeVPN-hwid-v1")
        )
        try t.expectEqual(stable.count, 36)
        try t.expectEqual(
            stable.split(separator: "-", omittingEmptySubsequences: false).map(\.count),
            [8, 4, 4, 4, 12]
        )
        try t.expect(try matchesRegex(#"^[a-zA-Z0-9=-]{10,64}$"#, stable), "stable regex")

        let perDomainUpper = try requireValue(
            provider.generateHWID(mode: .perDomainHMAC, host: "Sub.Example.COM"),
            "per-domain HWID upper"
        )
        let perDomainLower = try requireValue(
            provider.generateHWID(mode: .perDomainHMAC, host: "sub.example.com"),
            "per-domain HWID lower"
        )
        try t.expectEqual(perDomainUpper, perDomainLower)
        try t.expectEqual(
            perDomainUpper,
            expectedUUIDHMAC(
                key: platformUUID,
                message: "NativeVPN-hwid-v1|sub.example.com"
            )
        )
        try t.expect(perDomainUpper != stable, "per-domain must differ from stable")

        let otherDomain = try requireValue(
            provider.generateHWID(mode: .perDomainHMAC, host: "other.example.com"),
            "other domain HWID"
        )
        try t.expect(otherDomain != perDomainUpper, "domains must be isolated")
        try t.expect(
            try matchesRegex(#"^[a-zA-Z0-9=-]{10,64}$"#, perDomainUpper),
            "per-domain regex"
        )

        try t.expectEqual(
            provider.generateHWID(mode: .rawPlatformUUID),
            platformUUID
        )
        try t.expectEqual(
            provider.generateHWID(
                mode: .custom,
                customHWID: "  ABCDEFGHIJ=  "
            ),
            "ABCDEFGHIJ="
        )
        try t.expectEqual(
            provider.generateHWID(mode: .custom, customHWID: "too-short"),
            nil
        )
        try t.expectEqual(provider.generateHWID(mode: .disabled), nil)

        try t.expect(HWIDProvider.isValidHWID("ABCDEFGHIJ"), "10-char boundary")
        try t.expect(!HWIDProvider.isValidHWID("ABCDEFGHI"), "9-char invalid")
        try t.expect(
            HWIDProvider.isValidHWID(String(repeating: "A", count: 64)),
            "64-char boundary"
        )
        try t.expect(
            !HWIDProvider.isValidHWID(String(repeating: "A", count: 65)),
            "65-char invalid"
        )
        try t.expect(!HWIDProvider.isValidHWID("ABC_DEFGHI"), "underscore invalid")
        try t.expect(!HWIDProvider.isValidHWID("ABC DEFGHI"), "space invalid")
        try t.expect(HWIDProvider.isValidHWID("ABC=DEF-GH1"), "allowed = and -")
    }

    t.test("HWIDProvider: request headers and User-Agent presets") {
        let platformUUID = "HEADER-TEST-PLATFORM-UUID"
        let provider = HWIDProvider(
            platformUUID: platformUUID,
            deviceModel: "Mac15,3",
            osVersion: "26.6.2"
        )
        var subscription = Subscription(
            name: "Test",
            url: "https://Sub.Example.com/subscription"
        )
        var settings = AppSettings(globalHWIDMode: .stableHMAC)

        var headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(headers["x-device-os"], "macOS")
        try t.expectEqual(headers["x-ver-os"], "26.6.2")
        try t.expectEqual(headers["x-device-model"], "Mac15,3")
        try t.expectEqual(headers["User-Agent"], "Happ/2.0.0")
        try t.expectEqual(
            headers["x-hwid"],
            expectedUUIDHMAC(key: platformUUID, message: "NativeVPN-hwid-v1")
        )

        subscription.hwidModeOverride = .perDomainHMAC
        headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(
            headers["x-hwid"],
            expectedUUIDHMAC(
                key: platformUUID,
                message: "NativeVPN-hwid-v1|sub.example.com"
            )
        )

        subscription.userAgentPreset = .singBox
        try t.expectEqual(HWIDProvider.userAgent(for: subscription), "sing-box/1.14.0")
        subscription.userAgentPreset = .custom
        subscription.customUserAgent = "  NativeVPN-Test/9.9  "
        try t.expectEqual(HWIDProvider.userAgent(for: subscription), "NativeVPN-Test/9.9")
        headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(
            headers["User-Agent"],
            "Happ/2.0.0",
            "subscription headers must use the global User-Agent setting"
        )

        subscription.hwidModeOverride = .custom
        subscription.customHWIDOverride = "  ABCDEFGHIJ=  "
        headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(headers["x-hwid"], "ABCDEFGHIJ=")

        subscription.customHWIDOverride = "invalid value!"
        headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(headers["x-hwid"], nil)

        subscription.hwidModeOverride = .disabled
        headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(headers["x-hwid"], nil)
        try t.expectEqual(headers["x-device-os"], "macOS")

        subscription.hwidModeOverride = nil
        subscription.customHWIDOverride = nil
        settings.globalHWIDMode = .custom
        settings.globalCustomHWID = "GLOBAL-HWID-123"
        headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(headers["x-hwid"], "GLOBAL-HWID-123")
    }

    t.test("HWIDProvider: global User-Agent settings and fallback") {
        let provider = HWIDProvider(
            platformUUID: "GLOBAL-UA-PLATFORM-UUID",
            deviceModel: "Mac15,3",
            osVersion: "26.6.2"
        )
        var settings = AppSettings()
        try t.expectEqual(HWIDProvider.userAgent(for: settings), "Happ/2.0.0")

        settings.globalUserAgentPreset = .singBox
        try t.expectEqual(HWIDProvider.userAgent(for: settings), "sing-box/1.14.0")

        settings.globalUserAgentPreset = .custom
        settings.globalCustomUserAgent = "  NativeVPN-Global/2.0  "
        try t.expectEqual(
            HWIDProvider.userAgent(for: settings),
            "NativeVPN-Global/2.0"
        )

        let subscription = Subscription(
            name: "Override ignored for headers",
            url: "https://sub.example.com/subscription",
            userAgentPreset: .v2rayTun,
            customUserAgent: "Subscription-Only/1.0"
        )
        let headers = provider.requestHeaders(for: subscription, settings: settings)
        try t.expectEqual(headers["User-Agent"], "NativeVPN-Global/2.0")

        settings.globalCustomUserAgent = "   "
        try t.expectEqual(
            HWIDProvider.userAgent(for: settings),
            UserAgentPreset.nativeVPN.rawValue
        )

        settings.globalUserAgentPreset = nil
        settings.globalCustomUserAgent = nil
        try t.expectEqual(HWIDProvider.userAgent(for: settings), "Happ/2.0.0")
    }

    t.test("HWIDProvider: reads real macOS system identity") {
        let shared = HWIDProvider.shared
        try t.expect(!shared.platformUUID.isEmpty, "IOPlatformUUID")
        try t.expect(!shared.deviceModel.isEmpty, "hw.model")
        try t.expectEqual(
            shared.osVersion.split(separator: ".").count,
            3,
            "major.minor.patch OS version"
        )
        let cached = HWIDProvider()
        try t.expectEqual(cached.platformUUID, shared.platformUUID)
        try t.expectEqual(cached.deviceModel, shared.deviceModel)
        try t.expectEqual(cached.osVersion, shared.osVersion)
    }
}

// MARK: - Response Headers

private func runResponseHeaderTests(_ t: TestRunner) {
    t.test("SubscriptionResponseHeaderParser: case-insensitive headers and base64") {
        let title = "Моя подписка"
        let announce = "Плановое обслуживание\nсегодня в 03:00"
        let headers: [String: String] = [
            "Subscription-Userinfo": "upload=1024; download=2048; total=10737418240; expire=1798761600",
            "Profile-Title": "base64:" + Data(title.utf8).base64EncodedString(),
            "Content-Disposition": "attachment; filename=\"fallback.yaml\"; filename*=UTF-8''My%20Subscription.yaml",
            "Profile-Update-Interval": "12",
            "Profile-Web-Page-Url": "https://provider.example.com/sub",
            "Support-Url": "https://provider.example.com/support",
            "Announce": "base64:" + Data(announce.utf8).base64EncodedString(),
            "X-Hwid-Active": "true",
            "X-Hwid-Limit": "5",
            "X-Hwid-Max-Devices-Reached": "false",
            "X-Hwid-Not-Supported": "0",
        ]

        let parsed = SubscriptionResponseHeaderParser.parse(headers: headers)
        try t.expectEqual(parsed.userInfo?.uploadBytes, 1024)
        try t.expectEqual(parsed.userInfo?.downloadBytes, 2048)
        try t.expectEqual(parsed.userInfo?.usedBytes, 3072)
        try t.expectEqual(parsed.userInfo?.totalBytes, 10_737_418_240)
        try t.expectEqual(parsed.userInfo?.expireTimestamp, 1_798_761_600)
        try t.expectEqual(parsed.profileTitle, title)
        try t.expectEqual(parsed.announce, announce)
        try t.expectEqual(parsed.contentDispositionFilename, "My Subscription.yaml")
        try t.expectEqual(parsed.filename, "My Subscription.yaml")
        try t.expectEqual(parsed.updateIntervalHours, 12)
        try t.expectEqual(parsed.webPageURL, "https://provider.example.com/sub")
        try t.expectEqual(parsed.supportURL, "https://provider.example.com/support")
        try t.expectEqual(parsed.hwidStatus?.active, true)
        try t.expectEqual(parsed.hwidStatus?.limit, 5)
        try t.expectEqual(parsed.hwidStatus?.maxDevicesReached, false)
        try t.expectEqual(parsed.hwidStatus?.notSupported, false)
    }

    t.test("SubscriptionResponseHeaderParser: HWID flags and missing status") {
        let reached = SubscriptionResponseHeaderParser.parse(headers: [
            "x-hwid-active": "0",
            "x-hwid-limit": "2",
            "x-hwid-max-devices-reached": "1",
            "x-hwid-not-supported": "true",
        ])
        try t.expectEqual(reached.hwidStatus?.active, false)
        try t.expectEqual(reached.hwidStatus?.limit, 2)
        try t.expectEqual(reached.hwidStatus?.maxDevicesReached, true)
        try t.expectEqual(reached.hwidStatus?.notSupported, true)

        let plain = SubscriptionResponseHeaderParser.parse(headers: [
            "Content-Type": "text/plain",
        ])
        try t.expectEqual(plain.hwidStatus, nil)
        try t.expectEqual(plain.profileTitle, nil)
        try t.expectEqual(plain.userInfo, nil)

        let quoted = SubscriptionResponseHeaderParser.parse(headers: [
            "content-disposition": "attachment; filename=\"simple%20name.json\"",
        ])
        try t.expectEqual(quoted.contentDispositionFilename, "simple%20name.json")
    }
}

// MARK: - Subscription Merger

private func runSubscriptionMergerTests(_ t: TestRunner) {
    t.test("SubscriptionMerger: 3-level key remapping updates routing targets") {
        let subscriptionID = UUID()
        let otherSubscriptionID = UUID()
        let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
        let fetchDate = Date(timeIntervalSince1970: 1_700_003_600)

        let deOld = ServerNode(
            name: "DE-1 [Load: 48%]",
            proto: .vless,
            server: "de.example.com",
            port: 443
        )
        let deNew = ServerNode(
            name: "DE-1 [Load: 71%]",
            proto: .vless,
            server: "de.example.com",
            port: 443
        )
        try t.expectEqual(deOld.strippedName, "DE-1")
        try t.expectEqual(deOld.nodeKey, deNew.nodeKey, "load change keeps nodeKey")

        let relayOld = ServerNode(
            name: "NL Relay [Load: 48%]",
            proto: .vless,
            server: "relay-a.example.com",
            port: 443
        )
        let relayNew = ServerNode(
            name: "NL Relay [Load: 71%]",
            proto: .vless,
            server: "relay-b.example.com",
            port: 443
        )
        try t.expect(relayOld.nodeKey != relayNew.nodeKey, "relay IP changes nodeKey")

        let renameOld = ServerNode(
            name: "FR Legacy Name",
            proto: .vless,
            server: "fr.example.com",
            port: 443
        )
        let renameNew = ServerNode(
            name: "FR Renamed",
            proto: .vless,
            server: "fr.example.com",
            port: 443
        )
        try t.expect(renameOld.nodeKey != renameNew.nodeKey, "rename changes nodeKey")

        let existing = Subscription(
            id: subscriptionID,
            name: "Test Subscription",
            url: "https://provider.example.com/sub",
            lastUpdated: initialDate,
            lastError: "old error",
            infoNotices: ["old notice"],
            nodes: [deOld, relayOld, renameOld],
            selectedNodeKey: relayOld.nodeKey
        )

        let headers = SubscriptionResponseHeaders(
            userInfo: SubscriptionUserInfo(
                uploadBytes: 100,
                downloadBytes: 200,
                totalBytes: 10_000,
                expireTimestamp: 1_800_000_000
            ),
            updateIntervalHours: 6,
            webPageURL: "https://provider.example.com",
            supportURL: "https://provider.example.com/support",
            announce: "Maintenance",
            hwidStatus: HWIDResponseStatus(
                active: true,
                limit: 5,
                maxDevicesReached: false,
                notSupported: false
            )
        )
        let fetchResult = SubscriptionFetchResult(
            nodes: [deNew, relayNew, renameNew],
            infoNotices: ["📊 Quota: 50 GB"],
            responseHeaders: headers,
            error: nil,
            httpStatusCode: 200,
            fetchedAt: fetchDate
        )

        var config = NativeVPNConfig(
            subscriptions: [existing],
            activeGlobalTarget: .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: relayOld.nodeKey,
                fallbackToSubAuto: true
            ),
            appRules: [
                AppRule(
                    displayName: "Relay App",
                    matchType: .exactPath("/Applications/Relay.app"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: relayOld.nodeKey,
                        fallbackToSubAuto: false
                    )
                ),
                AppRule(
                    displayName: "DE App",
                    matchType: .exactPath("/Applications/DE.app"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: deOld.nodeKey,
                        fallbackToSubAuto: true
                    )
                ),
                AppRule(
                    displayName: "Other Subscription",
                    matchType: .exactPath("/Applications/Other.app"),
                    target: .specificServer(
                        subscriptionID: otherSubscriptionID,
                        nodeKey: relayOld.nodeKey,
                        fallbackToSubAuto: false
                    )
                ),
            ],
            hostRules: [
                HostRule(
                    name: "Rename Host",
                    matchKind: .domain,
                    values: ["rename.example.com"],
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: renameOld.nodeKey,
                        fallbackToSubAuto: false
                    )
                ),
                HostRule(
                    name: "Relay Host",
                    matchKind: .domainSuffix,
                    values: ["relay.example.com"],
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: relayOld.nodeKey,
                        fallbackToSubAuto: true
                    )
                ),
            ]
        )

        let merge = try requireValue(
            SubscriptionMerger.merge(
                subscriptionID: subscriptionID,
                result: fetchResult,
                config: &config
            ),
            "merge result"
        )

        try t.expectEqual(merge.nodesUpdated, true)
        try t.expectEqual(merge.error, nil)
        var expectedDE = deNew
        expectedDE.id = deOld.id
        try t.expectEqual(
            merge.subscription.nodes,
            [expectedDE, relayNew, renameNew]
        )
        try t.expectEqual(
            merge.remappedNodeKeys,
            [
                relayOld.nodeKey: relayNew.nodeKey,
                renameOld.nodeKey: renameNew.nodeKey,
            ]
        )
        try t.expectEqual(merge.subscription.selectedNodeKey, relayNew.nodeKey)
        try t.expectEqual(merge.subscription.lastError, nil)
        try t.expectEqual(merge.subscription.lastUpdated, fetchDate)
        try t.expectEqual(merge.subscription.infoNotices, ["📊 Quota: 50 GB"])
        try t.expectEqual(merge.subscription.userInfo, headers.userInfo)
        try t.expectEqual(merge.subscription.autoUpdateIntervalHours, 6)
        try t.expectEqual(merge.subscription.webPageURL, "https://provider.example.com")
        try t.expectEqual(merge.subscription.supportURL, "https://provider.example.com/support")
        try t.expectEqual(merge.subscription.announce, "Maintenance")
        try t.expectEqual(merge.subscription.hwidStatus, headers.hwidStatus)

        try t.expectEqual(config.subscriptions.first?.selectedNodeKey, relayNew.nodeKey)
        try t.expectEqual(
            config.activeGlobalTarget,
            .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: relayNew.nodeKey,
                fallbackToSubAuto: true
            )
        )
        try t.expectEqual(
            config.appRules[0].target,
            .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: relayNew.nodeKey,
                fallbackToSubAuto: false
            )
        )
        try t.expectEqual(
            config.appRules[1].target,
            .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: deOld.nodeKey,
                fallbackToSubAuto: true
            )
        )
        try t.expect(
            config.subscriptions[0].nodes.contains(where: {
                $0.nodeKey == deOld.nodeKey && $0.name == "DE-1 [Load: 71%]"
            }),
            "specificServer survives Load 48% -> 71%"
        )
        try t.expectEqual(
            config.appRules[2].target,
            .specificServer(
                subscriptionID: otherSubscriptionID,
                nodeKey: relayOld.nodeKey,
                fallbackToSubAuto: false
            ),
            "other subscription target untouched"
        )
        try t.expectEqual(
            config.hostRules[0].target,
            .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: renameNew.nodeKey,
                fallbackToSubAuto: false
            )
        )
        try t.expectEqual(
            config.hostRules[1].target,
            .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: relayNew.nodeKey,
                fallbackToSubAuto: true
            )
        )
    }

    t.test("SubscriptionMerger: preserves ServerNode.id and ignores metadata-only node changes") {
        let subscriptionID = UUID()
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let fetchDate = Date(timeIntervalSince1970: 1_700_003_600)
        let oldNode = ServerNode(
            name: "DE-1 [Load: 48%]",
            proto: .vless,
            server: "de.example.com",
            port: 443,
            uuid: "b831381d-6324-4d53-ad4f-8cda48b30811"
        )
        let incomingNode = ServerNode(
            name: "DE-1 [Load: 72%]",
            proto: .vless,
            server: "de.example.com",
            port: 443,
            uuid: "b831381d-6324-4d53-ad4f-8cda48b30811"
        )
        try t.expectEqual(oldNode.nodeKey, incomingNode.nodeKey)
        try t.expect(oldNode.id != incomingNode.id, "fresh parse generates a new id")

        let existing = Subscription(
            id: subscriptionID,
            name: "Stable IDs",
            url: "https://provider.example.com/sub",
            lastUpdated: oldDate,
            announce: "Old announcement",
            userInfo: SubscriptionUserInfo(uploadBytes: 1, downloadBytes: 2),
            nodes: [oldNode],
            selectedNodeKey: oldNode.nodeKey
        )
        let result = SubscriptionFetchResult(
            nodes: [incomingNode],
            responseHeaders: SubscriptionResponseHeaders(
                userInfo: SubscriptionUserInfo(
                    uploadBytes: 3,
                    downloadBytes: 4
                ),
                announce: "New announcement"
            ),
            fetchedAt: fetchDate
        )

        let merged = SubscriptionMerger.merge(
            existing: existing,
            result: result
        )
        let mergedNode = try requireValue(
            merged.subscription.nodes.first,
            "merged node"
        )
        try t.expectEqual(mergedNode.id, oldNode.id)
        try t.expect(
            mergedNode.hasSameCoreConfiguration(as: oldNode),
            "metadata-only update must not require a core reload"
        )
        try t.expectEqual(merged.subscription.lastUpdated, fetchDate)
        try t.expectEqual(merged.subscription.announce, "New announcement")
        try t.expectEqual(
            merged.subscription.userInfo,
            SubscriptionUserInfo(uploadBytes: 3, downloadBytes: 4)
        )

        var changedEndpoint = incomingNode
        changedEndpoint.port = 8443
        try t.expect(
            !changedEndpoint.hasSameCoreConfiguration(as: oldNode),
            "network parameter changes must require a core reload"
        )
    }

    t.test("SubscriptionMerger: protects cached nodes on empty response") {
        let subscriptionID = UUID()
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let node = ServerNode(
            name: "Cached Node",
            proto: .vless,
            server: "cached.example.com",
            port: 443
        )
        let existing = Subscription(
            id: subscriptionID,
            name: "Cached",
            url: "https://provider.example.com/sub",
            lastUpdated: oldDate,
            lastError: nil,
            infoNotices: ["old notice"],
            nodes: [node],
            selectedNodeKey: node.nodeKey
        )
        let newStatus = HWIDResponseStatus(
            active: false,
            limit: 1,
            maxDevicesReached: false,
            notSupported: true
        )
        let result = SubscriptionFetchResult(
            nodes: [],
            infoNotices: ["📊 Remaining: 5 GB"],
            responseHeaders: SubscriptionResponseHeaders(hwidStatus: newStatus),
            error: nil,
            httpStatusCode: 200,
            fetchedAt: Date(timeIntervalSince1970: 1_700_005_000)
        )

        let merged = SubscriptionMerger.merge(existing: existing, result: result)
        try t.expectEqual(merged.nodesUpdated, false)
        try t.expectEqual(merged.subscription.nodes, existing.nodes)
        try t.expectEqual(merged.subscription.selectedNodeKey, existing.selectedNodeKey)
        try t.expectEqual(merged.subscription.lastUpdated, oldDate)
        try t.expectEqual(merged.subscription.lastError, SubscriptionMerger.noValidNodesError)
        try t.expectEqual(merged.subscription.infoNotices, ["📊 Remaining: 5 GB"])
        try t.expectEqual(merged.subscription.hwidStatus, newStatus)
        try t.expect(merged.remappedNodeKeys.isEmpty, "no remap when cache preserved")
    }

    t.test("SubscriptionMerger: protects cache on error and HWID device limit") {
        let subscriptionID = UUID()
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let cachedNode = ServerNode(
            name: "Cached Node",
            proto: .trojan,
            server: "cached.example.com",
            port: 443,
            password: "secret"
        )
        let incomingNode = ServerNode(
            name: "Incoming Node",
            proto: .trojan,
            server: "incoming.example.com",
            port: 443,
            password: "secret"
        )
        let existing = Subscription(
            id: subscriptionID,
            name: "Cached",
            url: "https://provider.example.com/sub",
            lastUpdated: oldDate,
            infoNotices: ["old notice"],
            nodes: [cachedNode],
            selectedNodeKey: cachedNode.nodeKey
        )

        let errorStatus = HWIDResponseStatus(
            active: true,
            limit: 3,
            maxDevicesReached: false,
            notSupported: false
        )
        let errorResult = SubscriptionFetchResult(
            nodes: [incomingNode],
            infoNotices: ["Bad gateway"],
            responseHeaders: SubscriptionResponseHeaders(hwidStatus: errorStatus),
            error: "HTTP 502",
            httpStatusCode: 502,
            fetchedAt: Date(timeIntervalSince1970: 1_700_006_000)
        )
        let errorMerge = SubscriptionMerger.merge(existing: existing, result: errorResult)
        try t.expectEqual(errorMerge.nodesUpdated, false)
        try t.expectEqual(errorMerge.subscription.nodes, existing.nodes)
        try t.expectEqual(errorMerge.subscription.selectedNodeKey, existing.selectedNodeKey)
        try t.expectEqual(errorMerge.subscription.lastUpdated, oldDate)
        try t.expectEqual(errorMerge.subscription.lastError, "HTTP 502")
        try t.expectEqual(errorMerge.subscription.infoNotices, ["Bad gateway"])
        try t.expectEqual(errorMerge.subscription.hwidStatus, errorStatus)
        try t.expect(errorMerge.remappedNodeKeys.isEmpty, "no remap on error")

        let limitStatus = HWIDResponseStatus(
            active: true,
            limit: 2,
            maxDevicesReached: true,
            notSupported: false
        )
        let limitResult = SubscriptionFetchResult(
            nodes: [incomingNode],
            infoNotices: ["Max devices reached"],
            responseHeaders: SubscriptionResponseHeaders(hwidStatus: limitStatus),
            error: nil,
            httpStatusCode: 200,
            fetchedAt: Date(timeIntervalSince1970: 1_700_007_000)
        )
        let limitMerge = SubscriptionMerger.merge(existing: existing, result: limitResult)
        try t.expectEqual(limitMerge.nodesUpdated, false)
        try t.expectEqual(limitMerge.subscription.nodes, existing.nodes)
        try t.expectEqual(limitMerge.subscription.selectedNodeKey, existing.selectedNodeKey)
        try t.expectEqual(limitMerge.subscription.lastUpdated, oldDate)
        try t.expectEqual(limitMerge.subscription.lastError, SubscriptionMerger.maxDevicesReachedError)
        try t.expectEqual(limitMerge.subscription.infoNotices, ["Max devices reached"])
        try t.expectEqual(limitMerge.subscription.hwidStatus, limitStatus)
        try t.expect(limitMerge.remappedNodeKeys.isEmpty, "no remap when device limit reached")
    }
}

// MARK: - Config Store

private func runConfigStoreTests(_ t: TestRunner) {
    t.test("ConfigStore: atomic roundtrip and 0600 permissions") {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeVPNTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("config.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let store = ConfigStore(fileURL: fileURL)
        try t.expectEqual(try store.loadIfExists(), nil)
        try t.expectEqual(try store.load().subscriptions.count, 0)

        let subscriptionID = UUID()
        let node = ServerNode(
            name: "Node 1",
            proto: .vless,
            server: "vless.example.com",
            port: 443,
            uuid: "uuid-1"
        )
        let config = NativeVPNConfig(
            schemaVersion: 1,
            settings: AppSettings(
                tunnelMode: .tun,
                routingMode: .rule,
                defaultUnmatchedDirect: false,
                globalHWIDMode: .perDomainHMAC,
                globalCustomHWID: "CUSTOM-HWID-123",
                memoryLimitMB: 96,
                gogc: 100,
                mixedProxyPort: 2080,
                clashAPIPort: 19090,
                tunInterfaceName: "utun99",
                dns: DNSConfig(),
                launchAtLogin: true
            ),
            subscriptions: [
                Subscription(
                    id: subscriptionID,
                    name: "Saved Subscription",
                    url: "https://provider.example.com/sub",
                    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
                    nodes: [node],
                    selectedNodeKey: node.nodeKey
                ),
            ],
            activeGlobalTarget: .specificServer(
                subscriptionID: subscriptionID,
                nodeKey: node.nodeKey,
                fallbackToSubAuto: true
            ),
            appRules: [
                AppRule(
                    displayName: "Curl",
                    matchType: .processName("curl"),
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: node.nodeKey,
                        fallbackToSubAuto: false
                    )
                ),
            ],
            hostRules: [
                HostRule(
                    name: "Example",
                    matchKind: .domainSuffix,
                    values: ["example.com"],
                    target: .specificServer(
                        subscriptionID: subscriptionID,
                        nodeKey: node.nodeKey,
                        fallbackToSubAuto: true
                    )
                ),
            ]
        )

        try store.save(config)
        try t.expect(store.configExists, "file exists after save")
        let loaded = try store.load()
        try t.expectEqual(loaded, config)

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
        try t.expectEqual(permissions & 0o777, 0o600, "configuration file must be 0600")

        try t.expect(
            ConfigStore.defaultFileURL.path.hasSuffix(
                "/Library/Application Support/NativeVPN/config.json"
            ),
            "default configuration path"
        )

        try Data("{broken-json".utf8).write(to: fileURL, options: [.atomic])
        do {
            _ = try store.load()
            try t.expect(false, "corrupt JSON must throw")
        } catch is ConfigStoreError {
            // Expected.
        }
    }
}

// MARK: - App Settings Models

private func runSettingsModelTests(_ t: TestRunner) {
    t.test("CoreMemoryPolicy: defaults, clamping, and soft GOMEMLIMIT") {
        try t.expectEqual(AppSettings().gogc, 50)
        try t.expectEqual(CoreMemoryPolicy.clampedMemoryLimitMB(1), 32)
        try t.expectEqual(CoreMemoryPolicy.clampedMemoryLimitMB(96), 96)
        try t.expectEqual(CoreMemoryPolicy.clampedMemoryLimitMB(1024), 512)
        try t.expectEqual(CoreMemoryPolicy.clampedGOGC(1), 10)
        try t.expectEqual(CoreMemoryPolicy.clampedGOGC(50), 50)
        try t.expectEqual(CoreMemoryPolicy.clampedGOGC(999), 200)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 32), 24)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 64), 48)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 96), 72)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 128), 96)
        try t.expectEqual(CoreMemoryPolicy.softGoMemoryLimitMiB(for: 512), 384)
    }

    t.test("AppSettings: legacy JSON without new optional fields uses defaults") {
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

        try t.expect(settings.globalUserAgentPreset == nil)
        try t.expect(settings.globalCustomUserAgent == nil)
        try t.expectEqual(settings.effectiveUserAgentPreset, .happ)
        try t.expectEqual(settings.effectiveCustomUserAgent, "")
        try t.expect(settings.serverSortOrder == nil)
        try t.expectEqual(settings.effectiveServerSortOrder, .original)
        try t.expect(settings.pingTestURL == nil)
        try t.expectEqual(
            settings.effectivePingTestURL,
            "https://www.gstatic.com/generate_204"
        )
        try t.expectEqual(
            AppSettings.defaultPingTestURL,
            "https://www.gstatic.com/generate_204"
        )
        try t.expect(settings.autoCheckUpdates == nil)
        try t.expectEqual(settings.effectiveAutoCheckUpdates, true)
        try t.expect(settings.updateRepository == nil)
        try t.expectEqual(settings.effectiveUpdateRepository, "")
    }

    t.test("AppSettings: effective getters validate and round-trip new fields") {
        var settings = AppSettings()
        settings.globalUserAgentPreset = .custom
        settings.globalCustomUserAgent = "  Agent/1.0  "
        settings.serverSortOrder = .pingAsc
        settings.pingTestURL = "  https://ping.example.com/204  "
        settings.autoCheckUpdates = false
        settings.updateRepository = "  owner/repo  "

        try t.expectEqual(settings.effectiveUserAgentPreset, .custom)
        try t.expectEqual(settings.effectiveCustomUserAgent, "  Agent/1.0  ")
        try t.expectEqual(settings.effectiveServerSortOrder, .pingAsc)
        try t.expectEqual(
            settings.effectivePingTestURL,
            "https://ping.example.com/204"
        )
        try t.expectEqual(settings.effectiveAutoCheckUpdates, false)
        try t.expectEqual(settings.effectiveUpdateRepository, "owner/repo")

        settings.pingTestURL = "ftp://ping.example.com/204"
        try t.expectEqual(
            settings.effectivePingTestURL,
            AppSettings.defaultPingTestURL
        )
        settings.pingTestURL = "   "
        try t.expectEqual(
            settings.effectivePingTestURL,
            AppSettings.defaultPingTestURL
        )
        settings.updateRepository = "   "
        try t.expectEqual(settings.effectiveUpdateRepository, "")

        settings.pingTestURL = "https://ping.example.com/204"
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        try t.expectEqual(decoded.effectiveUserAgentPreset, .custom)
        try t.expectEqual(decoded.effectiveServerSortOrder, .pingAsc)
        try t.expectEqual(
            decoded.effectivePingTestURL,
            "https://ping.example.com/204"
        )
        try t.expectEqual(decoded.effectiveAutoCheckUpdates, false)
    }
}

// MARK: - Helpers

private func requireValue<T>(_ value: T?, _ label: String) throws -> T {
    guard let value else {
        throw TestFailure("\(label): expected a value, got nil")
    }
    return value
}

private func node(named name: String, in nodes: [ServerNode]) throws -> ServerNode {
    guard let node = nodes.first(where: { $0.name == name }) else {
        throw TestFailure("Node not found: \(name)")
    }
    return node
}

private func matchesRegex(_ pattern: String, _ value: String) throws -> Bool {
    let regex = try NSRegularExpression(pattern: pattern)
    let range = NSRange(value.startIndex..<value.endIndex, in: value)
    return regex.firstMatch(in: value, range: range) != nil
}

private func urlSafeBase64NoPadding(_ value: String) -> String {
    Data(value.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func expectedUUIDHMAC(key: String, message: String) -> String {
    let mac = HMAC<SHA256>.authenticationCode(
        for: Data(message.utf8),
        using: SymmetricKey(data: Data(key.utf8))
    )
    let hex = mac.prefix(16).map { String(format: "%02x", $0) }.joined()
    let chars = Array(hex)
    return [
        String(chars[0..<8]),
        String(chars[8..<12]),
        String(chars[12..<16]),
        String(chars[16..<20]),
        String(chars[20..<32]),
    ].joined(separator: "-")
}
