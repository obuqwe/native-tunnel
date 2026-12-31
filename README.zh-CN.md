[English](README.md) | [Русский](README.ru.md) | [简体中文](README.zh-CN.md) | [فارسی](README.fa.md)

# Native（macOS）

**Native** 是一款轻量的原生 macOS VPN/代理客户端，以 `Native.app` 应用包发布。菜单栏应用使用 Swift 6、AppKit 与 SwiftUI 编写，以 `sing-box-lx` 1.14 作为统一内核，不依赖 Electron、WebView 或 Xcode 工程。

![Native for macOS](docs/preview.png)

## 核心特性

- **100% 原生 Swift 客户端** — AppKit 菜单栏界面 + SwiftUI 视图，不使用 Electron、WebView，也不依赖 Xcode。
- **极低内存占用** — 在 Apple Silicon 上实测 `phys_footprint`，隧道运行时总计约 30–45 MiB。
- **全面的协议支持** — 单一 `sing-box-lx` 1.14 内核支持现代 XTLS/REALITY、QUIC、WireGuard/AmneziaWG、代理链等。
- **按应用路由 + 深度辅助进程发现（AppCleaner 风格）** — 可将任意 `.app` 应用包或二进制文件拖放到 Apps 标签页；Native 会自动扫描相关的 `LaunchAgents`、`LaunchDaemons`、`PrivilegedHelperTools`、应用数据可执行文件以及运行中的子进程（`PPID`），并将它们归入同一张卡片、共用一个服务器选择器。直连应用会自动在 DNS 规则中绕过 `FakeIP`。
- **Kill Switch（`pf` anchor）** — TUN 模式下可选启用防泄漏保护，通过独立的 macOS `pf` anchor（`com.apple/nativevpn.killswitch`）实现；放行 LAN、DHCP 和隧道端点，并在正常断开或卸载守护进程时自动清除。
- **订阅、并行延迟测试与排序** — 自动解析 Base64/URI、Clash/Mihomo YAML、Xray JSON（含 Happ/v2rayN 数组）、sing-box JSON 以及 WireGuard/AmneziaWG `.conf`；在 Settings 中统一设置全局 HWID 与 User-Agent；使用 12 个 worker 并行测试延迟；支持自定义 ping URL 及预设；支持按延迟、名称 A–Z/Z–A、协议或原始顺序排序服务器。
- **现成 Rule-Set** — 俄罗斯（`geosite-ru`/`geoip-ru`）、中国（`geosite-cn`/`geoip-cn`）、伊朗（`geosite-ir`/`geoip-ir`）、AI 服务（`geosite-ai`：OpenAI、Claude、Gemini 等）、Apple 服务（`geosite-apple`）、Telegram 以及广告/追踪器；统一由支持拖放排序的优先级列表管理，并提供非模态撤销（Undo）。
- **原生 macOS 体验** — Light / Dark / System 外观选择器、4 种界面语言（`English`、`Русский`、`简体中文`、`فارسی`，支持 RTL）、登录时启动、带菜单栏角标的 GitHub Releases 后台更新检查，以及键盘快捷键（`⌘1`–`⌘5`，按住 `⌘` 时显示叠加角标，`⌘⇧K`、`⌘,`）。
- **Apple Silicon（`arm64`）与 Intel（`x86_64`）** — 为两种架构提供原生构建与发布压缩包。
- **加固的 root 守护进程** — `nativevpnd` 将二进制文件隔离在 root 所有的目录中，通过 `ConfigSanitizer` 校验配置，生成随机 256 位 Clash API 密钥，并在崩溃、`SIGKILL` 与睡眠/唤醒后恢复网络状态。

## 内存占用

Apple Silicon 上的真实 `phys_footprint` 测量结果：

| 组件 | 内存占用（`phys_footprint`） |
|---|---:|
| 菜单栏界面（`Native`） | 约 11 MiB |
| 特权守护进程（`nativevpnd`） | 约 3.2 MiB |
| 活动内核（`sing-box-lx`） | 约 16–30 MiB |
| **合计** | **约 30–45 MiB** |

内核占用取决于服务器数量、活动规则、Rule-Set 大小和流量特征。界面与菜单栏会显示实时的 UI/Core 内存值；内核支持 64、96 和 128 MB 的 `GOMEMLIMIT` 配置（默认 96 MB）。

## 支持的协议

Native 会为 `sing-box-lx` 1.14 编译严格的 JSON 配置（已基于 `1.14.9-lx` 验证）。构建启用了 `with_gvisor`、`with_quic`、`with_wireguard`、`with_utls`、`with_clash_api`、`with_xhttp` 和 `with_awg`。

| 协议 | 支持的变体与细节 |
|---|---|
| **VLESS** | XTLS-Reality、PQ Reality（ML-KEM-768 `hybrid` / `classical` key share）、XTLS-Vision（`flow`）、uTLS，以及 TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP 传输（包括 XHTTP 模式和扩展 `extra` 字段）。 |
| **VMess** | AEAD 与旧式加密、TLS/uTLS、TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP，以及 `packet_encoding`（`packetaddr` / `xudp`）。 |
| **Trojan** | TLS/uTLS、可选 Reality 字段，以及 TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP。 |
| **Shadowsocks** | 经典 SIP002 与旧式 URI 凭据、AEAD 加密、SS-2022 加密以及 SIP003 插件。 |
| **ShadowTLS** | 版本 1、2、3，支持 TLS 伪装。 |
| **Hysteria 1 / 2** | QUIC 传输、Hysteria 2 混淆（`salamander` / `gecko`）、带宽设置以及 TLS/ALPN。 |
| **TUIC v5** | QUIC、UUID + 密码认证、TLS、拥塞控制（`cubic` / `new_reno` / `bbr`）以及 UDP relay 模式（`native` / `quic`）。 |
| **AnyTLS** | TLS 传输与密码认证。 |
| **MASQUE** | `standard` 与 `cloudflare` 配置、HTTP/3（`h3`）、HTTP/2（`h2`）或 `auto`，支持 IPv4/IPv6 隧道地址。 |
| **WireGuard** | 原生 sing-box endpoint，使用 gVisor 用户态协议栈（`system: false`），支持密钥、预共享密钥、allowed IPs 和 MTU。 |
| **AmneziaWG** | 版本 1.5、2.0 和 3.x 参数，由 `sing-box-lx` WireGuard endpoint 承载（Jc/Jmin/Jmax、S1–S4、H1–H4、I1–I5，以及内核支持的 AWG 3.x 扩展）。 |
| **SSH** | 密码或私钥认证。 |
| **SOCKS5 / HTTP(S)** | SOCKS5 与 HTTP/HTTPS 出站，支持认证和可选的 `detour`。 |

任何受支持的 outbound 都可以通过 `detour` 链式经过另一个节点；循环引用会被检测并忽略。已验证的 JSON 架构、构建标签和准确字段名记录在 [`core/SCHEMA_NOTES.md`](core/SCHEMA_NOTES.md)。

## 订阅与 HWID

订阅和本地导入会自动解析以下格式：

- 明文或 Base64 编码的 URI 列表（`vless://`、`vmess://`、`trojan://`、`ss://`、`hy2://`、`hysteria://`、`tuic://`、`anytls://`、`wg://`、`awg://`、`socks://`、`http(s)://`、`ssh://`）；
- Clash / Mihomo YAML（`proxies:`）；
- Xray JSON，包括单个配置以及 Happ/v2rayN 多配置数组；
- sing-box JSON（`outbounds` 和 `endpoints`）；
- WireGuard 与 AmneziaWG `.conf` 文件。

应用会解析 `subscription-userinfo`、`profile-title`、`profile-update-interval`、`profile-web-page-url`、`support-url` 和 `announce` 响应头，显示流量配额与到期时间，并过滤信息型占位节点。刷新失败、空响应或达到 HWID 设备上限时，已缓存的服务器列表不会被覆盖。

### 延迟测试与排序

延迟测试使用最多 12 个并行 worker 执行，以加快大型订阅的测速。Settings 中可配置自定义 ping URL，并提供 Google、Cloudflare 与 Apple 预设。服务器列表可按延迟、名称 A–Z、名称 Z–A、协议或原始顺序排序。

### HWID 模式

| 模式 | `x-hwid` 发送的值 |
|---|---|
| `stableHMAC` **（默认）** | 以 `IOPlatformUUID` 为密钥，对应用专属的 v1 域分隔符计算 `HMAC-SHA256`，截取 128 位并格式化为 UUID。不会向服务商暴露原始硬件 UUID。 |
| `perDomainHMAC` | 以 `IOPlatformUUID` 为密钥，对应用专属的 v1 域分隔符与规范化后的订阅主机名计算 `HMAC-SHA256`，并格式化为 UUID。每个订阅域名获得隔离的标识符。 |
| `rawPlatformUUID` | 发送原始 `IOPlatformUUID`，用于兼容旧式面板。 |
| `custom` | 自定义 10–64 个字符，可使用 `A-Z`、`a-z`、`0-9`、`=` 或 `-`。 |
| `disabled` | 不发送 `x-hwid` 请求头。 |

HWID 模式与 User-Agent 可在 Settings 中全局设置，也可按订阅单独覆盖。订阅请求还会发送 `x-device-os: macOS`、`x-ver-os`、`x-device-model`，以及所选 `User-Agent` 预设（`Happ/2.0.0`、`v2RayTun/3.0.0`、`sing-box/1.14.0`、`clash.meta`、应用预设或自定义值）。HWID 状态响应头（`x-hwid-active`、`x-hwid-limit`、`x-hwid-max-devices-reached`、`x-hwid-not-supported`）会被解析并显示在界面中。

### 稳定的服务器绑定

订阅刷新时，Native 会通过三个层级保留路由绑定：

1. 精确匹配 `nodeKey`（`协议|规范化服务器|端口|规范化名称`）；
2. 通过协议 + 规范化服务器 + 端口进行唯一匹配，允许节点名称变化；
3. 去除动态负载/延迟/流量计数后，通过规范化显示名称进行唯一匹配，允许 IP relay 或 hostname 变化。

重新映射后的 key 会应用到当前选中的服务器、全局目标、Per-App 规则和主机规则。

## 按应用路由（Per-App）

可将任意 `.app` 应用包或二进制文件直接拖放到 Apps 标签页。对于应用包，Native 会执行 AppCleaner 风格的深度辅助进程发现：自动扫描相关的 `LaunchAgents`、`LaunchDaemons`、`PrivilegedHelperTools`、应用数据可执行文件以及运行中的子进程（`PPID`），并将发现的相关路径附加到同一张应用卡片中，使应用及其辅助进程共用一个服务器选择器。

每条 Per-App 规则可选择以下目标：

| 目标 | 行为 |
|---|---|
| **Direct** | 匹配的进程绕过 VPN。 |
| **Block** | 拒绝匹配的流量。 |
| **Global Proxy** | 通过当前全局代理发送匹配流量。 |
| **订阅 — 自动** | 使用该订阅独立的 `urltest` 组。 |
| **订阅 — 手动** | 使用该订阅的 `selector` 组。 |
| **特定服务器** | 使用订阅中选定的单个服务器；该服务器消失时可选回退到该订阅的自动组。 |

应用可按以下方式匹配：

- 已安装的 `.app` 包 — 前缀匹配同时覆盖主可执行文件与包内辅助进程；
- CLI 二进制或精确的可执行文件路径（支持拖放）；
- 进程名；
- 系统预设：Safari/WebKit（通过 `com.apple.WebKit.Networking` 覆盖所有 `WKWebView` 应用）、后台 `URLSession`（`nsurlsessiond`）、iCloud（`cloudd` / `bird`）或 App Store（`appstoreagent` / `storedownloadd`）。

任何应用或预设规则都可以附加域名后缀列表，编译为一条同时要求进程和域名匹配的 sing-box 规则（例如：只将 Telegram 通话路由到某个服务器，或只将浏览器中的 OpenAI 域名路由到另一个订阅）。

路由模式包括 **按规则**、**仅所选应用** 和 **全局**。匹配优先级为：Per-App 规则 → 从上到下的主机/Rule-Set 规则 → 未匹配流量的策略。Per-App 路由需要 **TUN** 模式；**System Proxy** 模式无需 root 即可运行，但只作用于代理层，无法区分进程。

此外，启用的 Direct 应用规则会写入 `dns.rules` 并排在 FakeIP 规则之前，因此直连应用会自动绕过 `FakeIP`。

## 供 Codex 和其他代理使用的本地 MCP 服务器

[Native 1.1.0](https://github.com/obuqwe/native-tunnel/releases/tag/v1.1.0) 支持按应用和域名检查流量路径、预览临时直连规则、验证新连接并撤销规则。无法确认实际路径时返回 `unknown`。

升级后请先断开 VPN，在设置中点击“安装守护进程”更新 `nativevpnd`，然后以 TUN 模式连接。在 **Native VPN MCP** 下开启 **Allow agents**。每次启动时默认关闭。若 Native 位于“应用程序”目录，请运行以下命令并新建 Codex 会话。

```sh
codex mcp add native-vpn -- "/Applications/Native.app/Contents/MacOS/nativevpn-mcp"
```

应用前需在 Native 中确认。规则覆盖该可执行文件路径下的所有进程及指定域名和子域名。一次仅允许一条例外，默认 15 分钟。即使代理退出，守护进程也会按时撤销规则。也可在设置中提前撤销。应用和撤销会中断现有连接。系统代理模式或启用 Kill Switch 时无法添加临时例外。[工具说明（俄语）](docs/MCP.ru.md)

设置底部显示当前版本，点击 GitHub 图标即可打开项目仓库。即使旧版应用通过 Rosetta 运行，更新程序也会为 Apple 芯片选择原生版本，并在安装前检查应用、MCP 服务器、守护进程和内核的架构。

## Rule-Set

Rule-Set 库包含基于 `SagerNet/sing-geosite` 和 `SagerNet/sing-geoip` 的现成 `.srs` 集合：

| 用途 | 域名 Rule-Set | IP Rule-Set |
|---|---|---|
| **俄罗斯（RU）** | `geosite-ru`（并额外覆盖 `.ru`、`.рф` / `xn--p1ai`、`.su` TLD） | `geoip-ru` |
| **中国（CN）** | `geosite-cn` | `geoip-cn` |
| **伊朗（IR）** | `geosite-ir` | `geoip-ir` |
| **AI 服务** | `geosite-ai`（OpenAI、Claude、Gemini 等） | — |
| **Apple 服务** | `geosite-apple` | — |
| **Telegram** | `geosite-telegram` | — |
| **广告与追踪器** | `geosite-ads`（`category-ads-all`） | — |

可将 Rule-Set 卡片（或现有规则）拖放到统一的规则列表中以设置优先级。移除的规则和 Rule-Set 可通过非模态撤销（Undo）操作恢复。Rule-Set 仅在实际使用时通过当前代理下载；本地 `.srs` 文件被限制在专用规则目录内。也支持自定义远程和本地 Rule-Set。

## 安全模型（`nativevpnd`）

- **权限分离** — GUI 以登录用户身份运行。Root 权限仅限 `nativevpnd` LaunchDaemon（`com.nativevpn.daemon`）；控制 Unix socket 以 `0600` 创建，并限定给配置的控制台 UID。
- **二进制隔离** — `nativevpnd` 与 `sing-box` 安装到 `/Library/Application Support/NativeVPN/bin`，属主为 `root:wheel`，权限为 `0755`。安装程序原子替换文件，并对安装后的副本进行 ad-hoc 签名。
- **按值传递配置** — JSON 配置直接通过 Unix socket 传输（绝不传递文件路径），限制为 4 MiB，并在启动前通过 `ConfigSanitizer` 校验。
- **严格的 `ConfigSanitizer` 规则** — 拒绝 `tor` 和 `derp` 类型的 outbound/endpoint，在任意层级拒绝 `executable_path`，阻止路径穿越（包括百分号编码及 Windows 风格变体），仅允许 `tun` 和 `mixed` inbound，将 `mixed` 限制在 loopback（`127.0.0.1` 或 `::1`），移除 `log.output`、远程 UI 和 CORS 设置，将本地 Rule-Set 路径限制在守护进程目录内（含 symlink 逃逸检查），并在启动内核前执行 `sing-box check`。
- **随机 Clash API 密钥** — 每次会话通过 `SecRandomCopyBytes` 生成新的 256 位（32 字节）密钥；消毒器强制 Clash API 仅监听 `127.0.0.1` 并使用该密钥。
- **可选 Kill Switch（`pf` anchor）** — 在 TUN 模式下，Native 可通过独立的 macOS `pf` anchor（`com.apple/nativevpn.killswitch`）提供防泄漏保护。规则放行 LAN、DHCP 和隧道端点；在正常断开或卸载守护进程时会自动清除该 anchor。
- **崩溃与睡眠恢复** — `NetworkRecovery` 在修改网络状态前写入原子会话标记。崩溃或 `SIGKILL` 后，启动恢复会关闭残留系统代理、清除残留 TUN DNS，并刷新 DNS（`dscacheutil` 与 `mDNSResponder`）。`NWPathMonitor` 与电源通知检测网络切换和唤醒事件，关闭失效连接；守护进程最多自动重启内核三次，并在会话结束时恢复网络状态。
- **双栈 TUN + FakeIP** — TUN 接口同时承载 IPv4 和 IPv6，并配置 IPv4/IPv6 FakeIP 网段，防止 IPv6 绕过策略。FakeIP 是针对 macOS `mDNSResponder` 解析问题的解决方案：即使 macOS 通过 `mDNSResponder` 解析域名，仍能为 Per-App 路由保留域名信息；可配置的 RealIP 例外可让本地/captive/STUN 域名绕过 FakeIP，Direct 应用规则也会在 FakeIP 兜底规则之前路由到直连 DNS。
- **内存保护** — 生成的配置包含 sing-box 的 `oom-killer` service，并以 `GOMEMLIMIT` 和 `GOGC` 启动内核。

## 从源码构建

环境要求：

- macOS 14 或更高版本，支持 Apple Silicon（`arm64`）或 Intel（`x86_64`）；
- Swift 6 工具链（Command Line Tools/SwiftPM 即可，无需 Xcode 工程）；
- Git 与 Go 1.26+（`core/build-sing-box.sh` 同时启用 `GOTOOLCHAIN=auto`）；
- 默认内核与发行版构建目标为 Apple Silicon（`darwin/arm64`）；Intel 构建请使用 `TARGET_ARCH=x86_64`。

构建、测试、打包并启动：

```bash
# 1. 克隆并构建 sing-box-lx（默认 darwin/arm64，ad-hoc 签名）
./core/build-sing-box.sh

# 2. 运行 VPNCore 测试，包括 sing-box check 校验
swift run VPNCoreTestRunner

# 3. 构建 dist/Native.app 并验证签名
./scripts/bundle.sh

# 4. 启动菜单栏应用
open dist/Native.app
```

`./core/build-sing-box.sh` 会将 `sing-box-lx`（`lx` 分支）克隆到 `.cache/sing-box-lx`，以 `CGO_ENABLED=0` 构建 `build/sing-box`，写入版本信息并进行 ad-hoc 签名。如需构建 Intel（`x86_64`）版本，请运行：

```bash
TARGET_ARCH=x86_64 OUTPUT_PATH=build/sing-box-x86_64 ./core/build-sing-box.sh
TARGET_ARCH=x86_64 SING_BOX_BIN=build/sing-box-x86_64 ./scripts/bundle.sh
```

`./scripts/bundle.sh` 会构建 release 版应用、`nativevpnd` 和 `nativevpn-mcp`，将 `sing-box` 和守护进程脚本嵌入 `Native.app`，为所有嵌套二进制签名，并执行 `codesign --verify --deep --strict`。

### 运行 TUN 模式

1. 打开 Native，进入 **设置（Settings）**，点击 **安装守护进程（Install daemon）**。安装程序会将 `nativevpnd` 和 `sing-box` 安装到 `/Library/Application Support/NativeVPN/bin`，安装 LaunchDaemon，并允许当前控制台用户访问。命令行方式：

   ```bash
   sudo ./scripts/install-daemon.sh dist/Native.app/Contents/Resources
   ```

2. 选择 **TUN（LaunchDaemon — 完整 Per-App）** 模式并连接。为防止流量泄漏，可在 TUN 模式下启用 **Kill Switch**；它会安装独立的 `com.apple/nativevpn.killswitch` `pf` anchor，并在正常断开或卸载守护进程时清除。
3. 在 macOS 26（Darwin 25）且没有其他活动 VPN/TUN 时，可运行双栈与 `process_path` 手动冒烟测试：

   ```bash
   sudo ./core/smoke-test-darwin25.sh
   ```

不安装守护进程时，**System Proxy** 模式会以非 root 身份启动本地内核，监听 `127.0.0.1:2080`，并可应用或重置 macOS 系统代理。该模式不提供按进程路由。

## 安装 GitHub Release 构建

### 方式一：通过 Homebrew（推荐 — 无 Gatekeeper 拦截提示）

```bash
brew install --cask obuqwe/tap/native
```

### 方式二：手动下载 `.dmg`

1. 从 [Releases](https://github.com/obuqwe/native-tunnel/releases) 下载适用于您 Mac 的 `.dmg` 映像：
   - Apple Silicon（M1–M4）：`Native-macos-arm64.dmg`
   - Intel Mac：`Native-macos-x86_64.dmg`
2. 打开 `.dmg`，将 **Native.app** 拖入 **Applications（应用程序）**。
3. **首次启动（Gatekeeper）：** 发布包使用 ad-hoc 签名（`codesign --sign -`），并非 Developer ID 签名或 Apple 公证，因此首次打开时 macOS 会弹出安全提示。可通过以下任一方式允许运行：
   - **通过系统设置（无需终端）：** 先尝试打开一次 **Native.app** → 点击**完成 / 好** → 打开**系统设置 → 隐私与安全性** → 向下滚动到底部 → 在 *Native* 旁点击**仍要打开**。
   - **通过终端**（校验哈希后执行）：

```bash
# 可选：校验下载的磁盘映像
shasum -a 256 -c --ignore-missing SHA256SUMS.txt

# 移除隔离属性并启动 Native
xattr -cr /Applications/Native.app && open /Applications/Native.app
```

> 此步骤仅在首次安装时需要执行一次。之后通过应用内置自动更新器（使用 `.zip` 包并校验 `SHA256SUMS.txt`）安装的更新会自动清除隔离属性并重新启动 **Native.app**。

## 项目结构

- `Sources/NativeVPNApp` — AppKit/SwiftUI 菜单栏客户端，打包为 `Native.app`；
- `Sources/NativeVPNDaemon` — 特权监控进程、`NetworkRecovery`、Kill Switch 执行、内存指标；
- `Sources/VPNCore` — 订阅解析器、HWID 提供器、配置编译器、`ConfigSanitizer`、Clash API 客户端；
- `Sources/SharedIPC` — 应用与守护进程共享的协议和分帧；
- `Tests/VPNCoreTests` — 订阅、HWID、编译器、消毒器及 `sing-box check` 测试；
- `core/` — `sing-box-lx` 构建脚本、架构说明、参考配置、冒烟测试；
- `scripts/` — `arm64`/`x86_64` 打包、守护进程安装与卸载脚本；
- `.github/workflows/ci-release.yml` — CI、测试、双架构 bundle 校验及按标签发布 GitHub Release。

## 免责声明

Native 是一款通用的开源 macOS 网络路由与隧道客户端。本项目不提供、内置、运营或推广任何 VPN 服务器或商业代理服务。用户需自行配置其网络节点，并自行负责遵守所在地区适用的法律法规。

## 许可证

Native 原创源代码采用 [MIT License](LICENSE)。第三方组件（包括 `sing-box-lx`、Yams、`sing-geosite` 和 `sing-geoip`）仍适用各自许可证，详见 [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md)。
