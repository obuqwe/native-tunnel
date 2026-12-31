# Third-Party Licenses

NativeVPN's original source code is licensed under the [MIT License](LICENSE). NativeVPN uses, builds, or redistributes the following third-party components. Each component remains under its own license; this document is a notice and summary, not a replacement for the complete upstream license texts.

## Component summary

| Component | Author / Project | License | Use in NativeVPN |
|---|---|---|---|
| **sing-box** | [SagerNet](https://github.com/SagerNet/sing-box) (nekohasekai and contributors) | **GPL-3.0-or-later** | Upstream VPN core and protocol/schema foundation; `sing-box-lx` is a fork of this project. |
| **sing-box-lx** | [Leadaxe](https://github.com/Leadaxe/sing-box-lx) | **GPL-3.0-or-later** | Desktop core built by `core/build-sing-box.sh` and bundled in `NativeVPN.app` as `sing-box`. |
| **GitHub mark** | [GitHub Primer Octicons](https://github.com/primer/octicons) | **MIT** | Settings link to the project repository. |
| **Yams** | [JP Simard](https://github.com/jpsim/Yams) | **MIT** | Swift package dependency used for Clash/Mihomo YAML parsing. |
| **sing-geosite** | [SagerNet/sing-geosite](https://github.com/SagerNet/sing-geosite) | **GPL-3.0-or-later** | Source of `.srs` domain Rule-Sets (including RU, CN, IR, ads, OpenAI, and Telegram). |
| **sing-geoip** | [SagerNet/sing-geoip](https://github.com/SagerNet/sing-geoip) | **GPL-3.0-or-later** | Source of `.srs` IP Rule-Sets (including RU, CN, and IR). |
| **roscomvpn-geoip** | [hydraponique/roscomvpn-geoip](https://github.com/hydraponique/roscomvpn-geoip) | See upstream repo | Source of built-in `roscomvpn-direct` and `roscomvpn-whitelist-ip` `.srs` IP Rule-Set presets. |
| **roscomvpn-geosite** | [hydraponique/roscomvpn-geosite](https://github.com/hydraponique/roscomvpn-geosite) | **MIT** | Source of built-in RoscomVPN `.srs` domain Rule-Set presets (`category-ru`, `category-geoblock-ru`, `whitelist`, `torrent`, `push`, `category-ads`, `youtube`, `twitch`, `github`, `steam`). |
| **roscomvpn-routing** | [hydraponique/roscomvpn-routing](https://github.com/hydraponique/roscomvpn-routing) | See upstream repo | Inspiration and rule structure for the built-in 1-click RoscomVPN `DEFAULT` and `WHITELIST` routing profiles. |

## sing-box

- Project: <https://github.com/SagerNet/sing-box>
- License: GNU General Public License v3.0 or later (GPL-3.0-or-later)
- Copyright: SagerNet contributors, including the upstream notice `Copyright (C) 2022 by nekohasekai`.

The upstream `sing-box` license includes an additional notice stating that no derivative work may use the application name or imply association with the application without prior consent. NativeVPN uses `sing-box-lx` as a separate third-party component and does not claim endorsement by or affiliation with SagerNet.

Full license text: <https://github.com/SagerNet/sing-box/blob/testing/LICENSE>

## sing-box-lx

- Project: <https://github.com/Leadaxe/sing-box-lx>
- License: GNU General Public License v3.0 or later (GPL-3.0-or-later)
- Maintainer: Leadaxe and contributors; based on SagerNet's `sing-box`.

NativeVPN builds `sing-box-lx` from source with `./core/build-sing-box.sh` and embeds the resulting binary in `NativeVPN.app`. The fork inherits the upstream GPL-3.0-or-later terms, including the upstream name/association notice. The corresponding source is available from the `sing-box-lx` repository, and the exact commit/version used by a build is recorded by the build script.

Full license text: <https://github.com/Leadaxe/sing-box-lx/blob/lx/LICENSE>

## GitHub mark

[Primer Octicons mark-github-16](https://github.com/primer/octicons/blob/main/icons/mark-github-16.svg) appears in the settings footer.

```text
MIT License

Copyright (c) 2026 GitHub Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Yams

- Project: <https://github.com/jpsim/Yams>
- License: MIT
- Copyright (c) 2016 JP Simard

Yams is used through Swift Package Manager to parse Clash/Mihomo YAML subscriptions.

```text
The MIT License (MIT)

Copyright (c) 2016 JP Simard.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Full upstream license: <https://github.com/jpsim/Yams/blob/main/LICENSE>

## SagerNet/sing-geosite and SagerNet/sing-geoip

- Projects:
  - <https://github.com/SagerNet/sing-geosite>
  - <https://github.com/SagerNet/sing-geoip>
- License: GNU General Public License v3.0 or later (GPL-3.0-or-later)
- Copyright: SagerNet contributors, including the upstream notice `Copyright (C) 2022 by nekohasekai`.

NativeVPN uses Rule-Set files from these projects as `.srs` data sources for built-in domain and IP presets. Rule-Sets are downloaded when selected/used; local `.srs` files are validated and confined to the daemon-owned rules directory.

Full license texts:

- <https://github.com/SagerNet/sing-geosite/blob/main/LICENSE>
- <https://github.com/SagerNet/sing-geoip/blob/main/LICENSE>

## hydraponique/roscomvpn-geoip, roscomvpn-geosite, and roscomvpn-routing

- Projects:
  - <https://github.com/hydraponique/roscomvpn-geoip>
  - <https://github.com/hydraponique/roscomvpn-geosite>
  - <https://github.com/hydraponique/roscomvpn-routing>
- Author: `hydraponique`
- Licenses: `roscomvpn-geosite` is licensed under the MIT License; see upstream repositories for `roscomvpn-geoip` and `roscomvpn-routing`.

NativeVPN references `.srs` Rule-Set builds published by these repositories (`direct.srs`, `whitelist.srs`, `category-ru.srs`, `category-geoblock-ru.srs`, `torrent.srs`, `push.srs`, `category-ads.srs`, `youtube.srs`, `twitch.srs`, `github.srs`, `steam.srs`) as optional built-in presets and 1-click routing profiles downloaded on demand when enabled by the user.

Full license text (`roscomvpn-geosite`):

- <https://github.com/hydraponique/roscomvpn-geosite/blob/master/LICENSE>

## Distribution note

NativeVPN's original code is MIT-licensed. Because release bundles include `sing-box-lx` (GPL-3.0-or-later) and may use GPL-3.0-or-later Rule-Set data, anyone redistributing a combined binary or archive must comply with all applicable licenses, including the GPL-3.0-or-later source and notice requirements and the MIT notice for Yams.

GNU GPL v3.0 text: <https://www.gnu.org/licenses/gpl-3.0.txt>
