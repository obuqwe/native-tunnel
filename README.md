[English](README.md) | [Русский](README.ru.md) | [简体中文](README.zh-CN.md) | [فارسی](README.fa.md)

# Native for macOS

Native is a lightweight, fully native VPN/proxy client for macOS that ships as `Native.app`. The menu-bar app is written in Swift 6 with AppKit and SwiftUI, uses `sing-box-lx` 1.14 as its single core, and runs without Electron, WebView, or an Xcode project.

![Native for macOS](docs/preview.png)

## Highlights

- **100% native Swift client** — AppKit menu-bar UI + SwiftUI views, no Electron, no WebView, and no Xcode dependency.
- **Low memory footprint** — measured `phys_footprint` on Apple Silicon is about 30–45 MiB in total with an active tunnel.
- **Broad protocol support** — one `sing-box-lx` 1.14 core covers modern XTLS/REALITY, QUIC, WireGuard/AmneziaWG, proxy chaining, and more.
- **Per-App routing + deep helper discovery (AppCleaner-style)** — drag and drop any `.app` bundle or binary onto the Apps tab; Native automatically scans related `LaunchAgents`, `LaunchDaemons`, `PrivilegedHelperTools`, app-data executables, and running child processes (`PPID`), grouping them into one card with one server selector. Direct apps automatically bypass `FakeIP` in DNS rules.
- **Kill Switch (`pf` anchor)** — optional TUN-mode leak protection through an isolated macOS `pf` anchor (`com.apple/nativevpn.killswitch`). It allows LAN, DHCP, and tunnel endpoints, and clears automatically on normal disconnect or daemon uninstall.
- **Subscriptions, parallel ping, and sorting** — parses Base64/URI lists, Clash/Mihomo YAML, Xray JSON (including Happ/v2rayN arrays), sing-box JSON, and WireGuard/AmneziaWG `.conf`; global HWID and User-Agent controls in Settings; 12-worker parallel latency testing; custom ping URL with presets; and server sorting by ping, name A–Z/Z–A, protocol, or original order.
- **Ready-to-use Rule-Sets** — Russia (`geosite-ru`/`geoip-ru`), China (`geosite-cn`/`geoip-cn`), Iran (`geosite-ir`/`geoip-ir`), AI Services (`geosite-ai`: OpenAI, Claude, Gemini, etc.), Apple Services (`geosite-apple`), Telegram, and Ads/Trackers, managed in one unified drag-and-drop priority list with non-modal Undo.
- **Native macOS polish** — Light / Dark / System appearance selector, 4-language UI (`English`, `Русский`, `简体中文`, `فارسی` with RTL), Launch at Login, background GitHub Releases update checker with a menu-bar badge, and keyboard shortcuts (`⌘1`–`⌘5` with hold-`⌘` overlay badges, `⌘⇧K`, `⌘,`).
- **Apple Silicon (`arm64`) & Intel (`x86_64`)** — native builds and release archives for both architectures.
- **Hardened root daemon** — `nativevpnd` isolates binaries in a root-owned directory, validates configs with `ConfigSanitizer`, generates a random 256-bit Clash API secret, and restores network state after crashes, `SIGKILL`, and sleep/wake.

## Memory footprint

Real Apple Silicon measurements using `phys_footprint`:

| Component | Memory (`phys_footprint`) |
|---|---:|
| Menu-bar UI (`Native`) | ~11 MiB |
| Privileged daemon (`nativevpnd`) | ~3.2 MiB |
| Active core (`sing-box-lx`) | ~16–30 MiB |
| **Total** | **~30–45 MiB** |

The core footprint depends on the number of servers, active rules, Rule-Set sizes, and traffic profile. The UI and menu bar display live UI/Core memory values, and the core supports `GOMEMLIMIT` profiles of 64, 96, and 128 MB (96 MB by default).

## Supported protocols

Native compiles a strict JSON configuration for `sing-box-lx` 1.14 (verified against `1.14.9-lx`). The build includes `with_gvisor`, `with_quic`, `with_wireguard`, `with_utls`, `with_clash_api`, `with_xhttp`, and `with_awg`.

| Protocol | Supported variants and details |
|---|---|
| **VLESS** | XTLS-Reality, PQ Reality (ML-KEM-768 `hybrid` / `classical` key share), XTLS-Vision (`flow`), uTLS, and TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP transports (including XHTTP modes and extended `extra` fields). |
| **VMess** | AEAD and legacy ciphers, TLS/uTLS, TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP, and `packet_encoding` (`packetaddr` / `xudp`). |
| **Trojan** | TLS/uTLS, optional Reality fields, and TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP. |
| **Shadowsocks** | Classic SIP002 and legacy URI credentials, AEAD ciphers, SS-2022 ciphers, and SIP003 plugins. |
| **ShadowTLS** | Versions 1, 2, and 3 with TLS camouflage. |
| **Hysteria 1 / 2** | QUIC transport, Hysteria 2 obfuscation (`salamander` / `gecko`), bandwidth settings, and TLS/ALPN. |
| **TUIC v5** | QUIC, UUID + password authentication, TLS, congestion control (`cubic` / `new_reno` / `bbr`), and UDP relay modes (`native` / `quic`). |
| **AnyTLS** | TLS transport with password authentication. |
| **MASQUE** | `standard` and `cloudflare` profiles, HTTP/3 (`h3`), HTTP/2 (`h2`), or `auto`, with IPv4/IPv6 tunnel addresses. |
| **WireGuard** | Native sing-box endpoint using the gVisor userspace stack (`system: false`), with keys, preshared key, allowed IPs, and MTU. |
| **AmneziaWG** | Versions 1.5, 2.0, and 3.x parameters carried by the `sing-box-lx` WireGuard endpoint (Jc/Jmin/Jmax, S1–S4, H1–H4, I1–I5, and AWG 3.x extensions supported by the core). |
| **SSH** | Password or private-key authentication. |
| **SOCKS5 / HTTP(S)** | SOCKS5 and HTTP/HTTPS outbounds, including authentication and optional `detour`. |

Any supported outbound can be chained through another node with `detour`; circular references are detected and ignored. The verified JSON schema, build tags, and exact field names are documented in [`core/SCHEMA_NOTES.md`](core/SCHEMA_NOTES.md).

## Subscriptions and HWID

Subscriptions and local imports are parsed automatically from:

- Plain or Base64-encoded URI lists (`vless://`, `vmess://`, `trojan://`, `ss://`, `hy2://`, `hysteria://`, `tuic://`, `anytls://`, `wg://`, `awg://`, `socks://`, `http(s)://`, `ssh://`);
- Clash / Mihomo YAML (`proxies:`);
- Xray JSON, including single configs and Happ/v2rayN multi-config arrays;
- sing-box JSON (`outbounds` and `endpoints`);
- WireGuard and AmneziaWG `.conf` files.

The app parses `subscription-userinfo`, `profile-title`, `profile-update-interval`, `profile-web-page-url`, `support-url`, and `announce` headers, displays traffic quota and expiry, and filters informational dummy nodes. A failed refresh, an empty response, or a reached HWID device limit never overwrites the cached server list.

### Latency testing and sorting

Latency checks run in parallel with 12 workers, making large subscriptions faster to measure. Settings provides a custom ping URL field with Google, Cloudflare, and Apple presets. The server list can be sorted by ping, name A–Z, name Z–A, protocol, or original order.

### HWID modes

| Mode | Value sent in `x-hwid` |
|---|---|
| `stableHMAC` **(default)** | `HMAC-SHA256` keyed by `IOPlatformUUID` with an app-specific v1 domain separator, truncated to 128 bits and formatted as a UUID. The raw hardware UUID is not disclosed. |
| `perDomainHMAC` | `HMAC-SHA256` keyed by `IOPlatformUUID` over the app-specific v1 domain separator and the normalized subscription host, formatted as a UUID. Each subscription host receives an isolated identifier. |
| `rawPlatformUUID` | Raw `IOPlatformUUID` for compatibility with legacy panels. |
| `custom` | User-defined 10–64 character value using `A-Z`, `a-z`, `0-9`, `=` or `-`. |
| `disabled` | No `x-hwid` header is sent. |

Global HWID mode and User-Agent are configured in Settings and can be overridden per subscription. Subscription requests also send `x-device-os: macOS`, `x-ver-os`, `x-device-model`, and the selected `User-Agent` preset (`Happ/2.0.0`, `v2RayTun/3.0.0`, `sing-box/1.14.0`, `clash.meta`, the app preset, or custom). HWID status headers (`x-hwid-active`, `x-hwid-limit`, `x-hwid-max-devices-reached`, `x-hwid-not-supported`) are parsed and shown in the UI.

### Stable server bindings

When a subscription is refreshed, Native preserves routing bindings in three levels:

1. Exact `nodeKey` match (`protocol|normalized-server|port|normalized-name`);
2. Unique match by protocol + normalized server + port, allowing the node name to change;
3. Unique match by normalized display name with dynamic load/ping/traffic counters stripped, allowing an IP relay or hostname to change.

Remapped keys are applied to the selected server, the global target, Per-App rules, and host rules.

## Per-App routing

Individual `.app` bundles or binaries can be dragged and dropped directly into the Apps tab. For app bundles, Native performs AppCleaner-style deep helper discovery: it scans related `LaunchAgents`, `LaunchDaemons`, `PrivilegedHelperTools`, app-data executables, and running child processes (`PPID`), then attaches discovered paths to the same app card so the app and its helpers share one server selector.

Each Per-App rule can target:

| Target | Behavior |
|---|---|
| **Direct** | Bypass the VPN for matching processes. |
| **Block** | Reject matching traffic. |
| **Global Proxy** | Send matching traffic through the active global proxy. |
| **Subscription — Auto** | Send traffic through a separate subscription `urltest` group. |
| **Subscription — Manual** | Send traffic through that subscription's `selector` group. |
| **Specific server** | Send traffic through one chosen server from a subscription, with an optional fallback to that subscription's Auto group if the server disappears. |

Applications can be matched by:

- An installed `.app` bundle — prefix matching covers both the main executable and helper processes inside the bundle;
- A CLI binary or exact executable path, including drag and drop;
- A process name;
- A system preset: Safari/WebKit (including all `WKWebView` apps via `com.apple.WebKit.Networking`), background `URLSession` (`nsurlsessiond`), iCloud (`cloudd` / `bird`), or App Store (`appstoreagent` / `storedownloadd`).

Any app or preset rule can be combined with an optional list of domain suffixes, producing a single sing-box rule that matches both the process and the domains (for example, route only Telegram's calls to one server or only OpenAI domains from a browser through another subscription).

Routing modes are **Rules**, **Selected apps only**, and **Global**. Evaluation priority is: Per-App rules first, then host/Rule-Set rules from top to bottom, then the configured policy for unmatched traffic. Per-App routing requires **TUN** mode; **System Proxy** mode works without root but operates at the proxy level and cannot distinguish processes.

Enabled Direct app rules are also emitted into `dns.rules` before the FakeIP catch-all, so direct apps automatically bypass `FakeIP`.

## Local MCP server for Codex and other agents

[Native 1.1.0](https://github.com/obuqwe/native-tunnel/releases/tag/v1.1.0) includes `nativevpn-mcp`. Ask an agent to check which route an app uses for a domain, preview a 15-minute direct exception, verify a new connection and remove the exception. If the route cannot be confirmed, Native reports `unknown`.

1. After upgrading, disconnect and click **Settings → Install daemon** to update `nativevpnd`. Connect in TUN mode.
2. Enable **Settings → Native VPN MCP → Allow agents** for this session. Access starts off each time Native opens.
3. For an installation in Applications, register the bundled executable in Codex and start a new session.

```sh
codex mcp add native-vpn -- "/Applications/Native.app/Contents/MacOS/nativevpn-mcp"
```

Native asks before applying a rule. It covers every process at the selected executable path and the specified domains, including subdomains. One exception can run at a time. The daemon expires it even if the agent exits. You can also revoke it in Settings. Applying or removing a rule interrupts existing connections. Temporary exceptions are unavailable with System Proxy or an active Kill Switch.

The five tools are `route_inspect`, `bypass_plan`, `bypass_apply`, `route_verify` and `bypass_revert`. Other clients can launch the same executable over stdio. [Full tool reference in Russian](docs/MCP.ru.md).

The bottom of Settings shows the installed version and a GitHub icon that opens the project repository. Updates prefer the native build for your Mac, including when a previous Intel build is running under Rosetta. Native checks the app, MCP helper, daemon and core before installing an update.

## Rule-Sets

The Rule-Set library contains ready-to-use `.srs` sets built on `SagerNet/sing-geosite` and `SagerNet/sing-geoip`:

| Purpose | Domain Rule-Set | IP Rule-Set |
|---|---|---|
| **Russia (RU)** | `geosite-ru` (plus `.ru`, `.рф` / `xn--p1ai`, `.su` TLD fallback) | `geoip-ru` |
| **China (CN)** | `geosite-cn` | `geoip-cn` |
| **Iran (IR)** | `geosite-ir` | `geoip-ir` |
| **AI Services** | `geosite-ai` (OpenAI, Claude, Gemini, etc.) | — |
| **Apple Services** | `geosite-apple` | — |
| **Telegram** | `geosite-telegram` | — |
| **Ads and trackers** | `geosite-ads` (`category-ads-all`) | — |

Drag Rule-Set cards (or existing rules) to arrange priority in the single unified rules list. Removed rules and Rule-Sets can be restored through a non-modal Undo action. Rule-Sets are downloaded only when used, through the active proxy, and local `.srs` files are confined to a dedicated rules directory. Custom remote and local Rule-Sets are supported as well.

## Security model (`nativevpnd`)

- **Privilege separation** — the GUI runs as the logged-in user. Root privileges are limited to the `nativevpnd` LaunchDaemon (`com.nativevpn.daemon`); the control socket is created with mode `0600` and scoped to the configured console UID.
- **Isolated binaries** — `nativevpnd` and `sing-box` are installed into `/Library/Application Support/NativeVPN/bin` with `root:wheel` ownership and `0755` permissions. The installer replaces them atomically and ad-hoc signs the installed copies.
- **Configuration passed by value** — configuration JSON is sent over the Unix socket itself (never as a filesystem path), capped at 4 MiB, and validated by `ConfigSanitizer` before launch.
- **Hard `ConfigSanitizer` rules** — rejects `tor` and `derp` outbound/endpoint types, rejects `executable_path` at any depth, blocks path traversal (including percent-encoded and Windows-style variants), allows only `tun` and `mixed` inbounds, restricts `mixed` inbound to loopback (`127.0.0.1` or `::1`), strips `log.output` and remote UI/CORS settings, confines local Rule-Set paths to the daemon directory (including symlink-escape checks), and runs `sing-box check` before starting the core.
- **Random Clash API secret** — each session generates a new 256-bit (32-byte) secret with `SecRandomCopyBytes`; the sanitizer forces the Clash API to `127.0.0.1` with that secret.
- **Optional Kill Switch (`pf` anchor)** — in TUN mode, Native can install an isolated macOS `pf` anchor (`com.apple/nativevpn.killswitch`) for leak protection. The anchor allows LAN, DHCP, and tunnel endpoints, and is cleared automatically on normal disconnect or daemon uninstall.
- **Crash and sleep recovery** — `NetworkRecovery` writes an atomic session marker before changing network state. After a crash or `SIGKILL`, startup recovery disables stale system proxies, clears stale TUN DNS values, and flushes DNS (`dscacheutil` and `mDNSResponder`). `NWPathMonitor` and system power notifications detect network changes and wake events, closing stale active connections; the daemon automatically restarts the core up to three times and restores network state when a session ends.
- **Dual-stack TUN + FakeIP** — the TUN interface carries both IPv4 and IPv6 with IPv4/IPv6 FakeIP ranges, preventing IPv6 from bypassing policy. FakeIP is the macOS `mDNSResponder` workaround: it preserves domain awareness for Per-App routing even when macOS resolves names through `mDNSResponder`; configurable RealIP bypass domains keep local/captive/STUN domains outside FakeIP, and Direct app rules are routed to direct DNS before the FakeIP catch-all.
- **Memory guard** — the generated config includes the sing-box `oom-killer` service and launches the core with `GOMEMLIMIT` and `GOGC`.

## Build from source

Requirements:

- macOS 14 or newer on Apple Silicon (`arm64`) or Intel (`x86_64`);
- Swift 6 toolchain (Command Line Tools/SwiftPM are sufficient; no Xcode project is used);
- Git and Go 1.26+ (`core/build-sing-box.sh` also enables `GOTOOLCHAIN=auto`);
- The default core and release build target Apple Silicon (`darwin/arm64`); set `TARGET_ARCH=x86_64` for Intel.

Build, test, bundle, and launch:

```bash
# 1. Clone and build sing-box-lx (darwin/arm64 by default, ad-hoc signed)
./core/build-sing-box.sh

# 2. Run VPNCore tests, including sing-box check validation
swift run VPNCoreTestRunner

# 3. Build dist/Native.app and verify its signature
./scripts/bundle.sh

# 4. Launch the menu-bar app
open dist/Native.app
```

`./core/build-sing-box.sh` clones `sing-box-lx` (branch `lx`) into `.cache/sing-box-lx`, builds `build/sing-box` with `CGO_ENABLED=0`, stamps the version, and ad-hoc signs the binary. To build for Intel (`x86_64`), run:

```bash
TARGET_ARCH=x86_64 OUTPUT_PATH=build/sing-box-x86_64 ./core/build-sing-box.sh
TARGET_ARCH=x86_64 SING_BOX_BIN=build/sing-box-x86_64 ./scripts/bundle.sh
```

`./scripts/bundle.sh` builds the app, `nativevpnd` and `nativevpn-mcp`, embeds `sing-box` and the daemon scripts into `Native.app`, signs every nested binary, and runs `codesign --verify --deep --strict`.

### Running TUN mode

1. Open Native, go to **Settings**, and click **Install daemon**. The installer places `nativevpnd` and `sing-box` in `/Library/Application Support/NativeVPN/bin`, installs the LaunchDaemon, and makes the daemon reachable to the current console user. From the command line you can use:

   ```bash
   sudo ./scripts/install-daemon.sh dist/Native.app/Contents/Resources
   ```

2. Select **TUN (LaunchDaemon — full Per-App)** as the tunnel mode and connect. To prevent leaks, enable **Kill Switch** in TUN mode; it installs the isolated `com.apple/nativevpn.killswitch` `pf` anchor and clears it on normal disconnect or daemon uninstall.
3. On macOS 26 (Darwin 25), with no other active VPN/TUN, you can run the manual dual-stack and `process_path` smoke test:

   ```bash
   sudo ./core/smoke-test-darwin25.sh
   ```

Without installing the daemon, **System Proxy** mode runs the local core without root, listens on `127.0.0.1:2080`, and can apply or reset the macOS system proxy. It does not provide per-process routing.

## Installing a GitHub Release build

### Option 1: Homebrew (recommended — no Gatekeeper prompt)

```bash
brew install --cask obuqwe/tap/native
```

### Option 2: Direct `.dmg` download

1. Download the `.dmg` for your Mac from [Releases](https://github.com/obuqwe/native-tunnel/releases):
   - Apple Silicon (M1–M4): `Native-macos-arm64.dmg`
   - Intel Mac: `Native-macos-x86_64.dmg`
2. Open the `.dmg` and drag **Native.app** into **Applications**.
3. **First launch (Gatekeeper):** release builds are ad-hoc signed (`codesign --sign -`), not Developer ID signed or notarized, so macOS will show a warning once on first launch. You can allow it in either of two ways:
   - **Via System Settings (no terminal):** try opening **Native.app** once → click **Done / OK** → open **System Settings → Privacy & Security** → scroll to the bottom → click **Open Anyway** next to *Native*.
   - **Via Terminal** (after verifying the checksum):

```bash
# Optional: verify the downloaded disk image
shasum -a 256 -c --ignore-missing SHA256SUMS.txt

# Remove quarantine and launch Native
xattr -cr /Applications/Native.app && open /Applications/Native.app
```

> This step is only needed once on initial install. Future updates downloaded via the built-in auto-updater (using the `.zip` asset + `SHA256SUMS.txt` verification) clear quarantine and relaunch **Native.app** automatically.

## Project layout

- `Sources/NativeVPNApp` — AppKit/SwiftUI menu-bar client packaged as `Native.app`;
- `Sources/NativeVPNDaemon` — privileged supervisor, `NetworkRecovery`, Kill Switch enforcement, memory metrics;
- `Sources/VPNCore` — subscription parsers, HWID provider, config compiler, `ConfigSanitizer`, Clash API client;
- `Sources/SharedIPC` — protocol and framing shared by the app and daemon;
- `Tests/VPNCoreTests` — subscription, HWID, compiler, sanitizer, and `sing-box check` tests;
- `core/` — `sing-box-lx` build script, schema notes, reference config, smoke test;
- `scripts/` — `arm64`/`x86_64` bundle build, daemon install, and daemon uninstall scripts;
- `.github/workflows/ci-release.yml` — CI, tests, dual-architecture bundle verification, and tagged GitHub Release publishing.

## Disclaimer

Native is a general-purpose open-source network routing and tunneling client for macOS. This project does not provide, bundle, operate, or promote any VPN servers or commercial proxy services. Users are solely responsible for supplying their own network endpoints and complying with applicable local laws and regulations.

## License

Native's original source code is released under the [MIT License](LICENSE). Third-party components, including `sing-box-lx`, Yams, `sing-geosite`, and `sing-geoip`, remain under their respective licenses documented in [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).
