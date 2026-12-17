# sing-box-lx 1.14: точная JSON-схема для NativeVPN

Документ фиксирует реальную схему `sing-box-lx` из исходников и проверенного
бинарника. Эталон для машинной проверки лежит в
`core/reference-config.json`; его полная копия приведена в конце этого файла.

## Проверенная сборка

| Параметр | Значение |
|---|---|
| Flavor | `lx` |
| Репозиторий | `https://github.com/Leadaxe/sing-box-lx.git` |
| Ветка | `lx` |
| Commit | `d5b7200f0eb148c8f95fcbd407c0fdff77c36e98` |
| База upstream | `1.14.9` (`upstream.version`) |
| Версия бинарника | `1.14.9-lx.git.d5b7200f` |
| Go | `go1.26.0` (`GOTOOLCHAIN=auto`, из `go.mod: go 1.26.0`) |
| Цель | `darwin/arm64`, `CGO_ENABLED=0` |
| Бинарник | `build/sing-box` |
| Размер | `44 975 952` байт |
| Подпись | ad-hoc (`codesign --force --sign -`) |
| SHA-256 | `4c5a1459f0853b45a40390b60022d2615c66df3c777f909f76b32ada0690a675` |

Точный набор build-тегов:

```text
with_gvisor,with_quic,with_wireguard,with_utls,with_clash_api,badlinkname,tfogo_checklinkname0,http2legacy,with_xhttp,with_awg
```

Флаги линковки:

```text
-X github.com/sagernet/sing-box/constant.Version=1.14.9-lx.git.d5b7200f
-checklinkname=0 -s -w -buildid=
```

Проверка:

```sh
./core/build-sing-box.sh
./build/sing-box check -c core/reference-config.json
```

`sing-box check` завершился с кодом `0` и не вывел ошибок. Повторная сборка того
же коммита дала побайтно одинаковый SHA-256.

### Что включено и что выключено в бинарнике

Включено:

- `with_gvisor`: стеки `gvisor`/`mixed` для TUN, userspace-стек WireGuard при
  `system: false`, userspace-стек MASQUE;
- `with_quic`: `hysteria2`, `tuic`, `masque`, DNS over QUIC/HTTP3;
- `with_wireguard`: endpoint `wireguard`;
- `with_utls`: uTLS и REALITY-клиент;
- `with_clash_api`: `experimental.clash_api`;
- `with_xhttp`: транспорт `type: "xhttp"` у VLESS/VMess/Trojan;
- `with_awg`: поля AmneziaWG в endpoint `wireguard`;
- `badlinkname`, `tfogo_checklinkname0`, `http2legacy`, `-checklinkname=0`.

Выключено:

- `with_tailscale`, `with_v2ray_api`, `with_acme`, `with_dhcp`,
  `with_naive_outbound`, `with_purego`, `with_lx_idle_suspend`;
- также не включены `with_lxd`, `with_lx_command`, `with_openvpn`,
  `with_openconnect`, `with_trusttunnel`, `with_lx_chain`, `with_lx_impair`.

Практические следствия:

- конфиг с `naive`, Tailscale, DHCP DNS, `v2ray_api`, ACME, `chain`, `impair`
  или `openvpn`/`openconnect` получит ошибку «not included in this build»;
- `lx.wg.idle` синтаксически принимается, но в текущем desktop-бинарнике не
  исполняется без `with_lx_idle_suspend`: при запуске будет предупреждение
  `lx.wg.idle.* is ignored: this build lacks idle-suspend support`;
- при необходимости idle-suspend можно включить без правки скрипта:
  `CORE_EXTRA_TAGS=with_lx_idle_suspend ./core/build-sing-box.sh`;
- сборка идёт с `CGO_ENABLED=0`, поэтому `tls.engine: "apple"` отклоняется
  (`Apple TLS engine is not available on non-Apple platforms`). Не задавайте
  `tls.engine` или используйте `"go"`;
- `oom-killer` на Darwin без CGO работает через таймер; нативный
  `DISPATCH_SOURCE_TYPE_MEMORYPRESSURE` включается только в CGO-сборке
  (`darwin && cgo`).

## Общие правила декодирования

1. Декодер строгий: неизвестное поле — ошибка (`json: unknown field ...`).
   Опечатки и поля из старых версий не игнорируются.
2. Многие поля типа `Listable` принимают либо одиночное значение, либо массив.
   Для генератора из Swift безопаснее всегда писать массивы там, где схема
   допускает список, и строки там, где поле строго строковое (`masque.vhttp`,
   `socks.version`).
3. `endpoints` и `outbounds` находятся в одном пространстве тегов: дублирование
   тега между ними запрещено. `inbounds` имеет отдельное пространство тегов.
4. WireGuard в sing-box 1.14 — **только** элемент `endpoints`.
   `{"type":"wireguard"}` внутри `outbounds` удалён и возвращает ошибку
   «WireGuard outbound is deprecated ... use WireGuard endpoint instead».
5. `sing-box check` вызывает создание `box` (`box.New`), а не только разбор
   JSON: он проверяет конструкторы outbound/endpoint/DNS/service, доступность
   build-тегов, длины ключей и ограничения. Старт TUN, сетевой обмен и
   `process_path` он не проверяет — для этого нужен smoke-тест.

## 1. `endpoints`: WireGuard + AmneziaWG + `lx.wg.idle`

### Точная форма

```json
{
  "type": "wireguard",
  "tag": "wg-awg",
  "system": false,
  "mtu": 1280,
  "address": [
    "10.66.66.2/32",
    "fd42:42:42::2/128"
  ],
  "private_key": "usPnwgHGqzDYkuwUcDe4nXqj6ZyxL3g0uNwwcsSjqcs=",
  "peers": [
    {
      "address": "192.0.2.1",
      "port": 51820,
      "public_key": "xlTvw9l0d9JrgoGuqTNIcl4MCnEa/MSeC52DrCHxw3A=",
      "pre_shared_key": "hHv0e7RbIHsa1BgrTXOXC4JqCGzCDPTwMQDQzG/x10s=",
      "allowed_ips": [
        "0.0.0.0/0",
        "::/0"
      ],
      "persistent_keepalive_interval": "25-35"
    }
  ],
  "jc": 4,
  "jmin": 40,
  "jmax": 70,
  "s1": 12,
  "s2": 12,
  "s3": 12,
  "s4": 12,
  "h1": "100-200",
  "h2": 201,
  "h3": 202,
  "h4": "203-204",
  "i1": "<b 0x0844818000010003><r 12>",
  "i2": "<c><t><r 10>",
  "i3": "",
  "i4": "",
  "i5": ""
}
```

Ключевые поля:

- `type`: строго `"wireguard"`;
- `tag`: обязателен для ссылок из `route` и групп;
- `system`: `false` (по умолчанию) — userspace-стек gVisor, требует
  `with_gvisor`; `true` — системный интерфейс;
- `name`: имя системного интерфейса (используется при `system: true`);
- `address`: список локальных IPv4/IPv6-префиксов;
- `private_key`: base64 32 байта; `peers[].public_key` — base64 32 байта;
- `peers[].allowed_ips`: обязателен непустой список;
- `peers[].reserved`: либо отсутствует, либо ровно 3 байта;
- `mtu`: по умолчанию `1408`, но при активном `s4 > 0` код выбирает `1280`;
  при ручном `mtu` выше бюджета пути будет предупреждение;
- `listen_port` и `detour` взаимоисключающие.

### AmneziaWG 2.0/3.x

Поля AmneziaWG **встроены прямо в корень endpoint `wireguard`**, отдельного
объекта `"amneziawg": {}` нет:

- `jc`, `jmin`, `jmax`, `s1`, `s2`, `s3`, `s4`: беззнаковые числа;
  требуется `jmin <= jmax`;
- `h1`, `h2`, `h3`, `h4`: число (`uint32`) **или** строка `"N"` / `"N-M"`
  (включающий диапазон);
- `i1`…`i5`: строки CPS; регистр ключевых слов (`<b ...>`, `<c>`, `<t>`,
  `<r N>`) важен; пустая строка означает «не задано»;
- `peers[].persistent_keepalive_interval`: число секунд или строка
  `"min-max"` (диапазон — только при `with_awg`);
- дополнительные поля AWG 3.x (если понадобятся): `header_protection_key`
  (base64 32 байта; при задании каждый из `s1`…`s4` должен быть не меньше 12),
  `content_padding_addition`, `rekey_after_time`, `rekey_timeout`,
  `reject_after_time`, `keepalive_timeout`, `max_handshake_attempts` (диапазоны),
  `random_trailers`, `disable_cookies`;
- sugar-поля `id`, `ip`, `ib` описывают маскировочный `i1` и взаимоисключают
  явный `i1` для того же профиля.

### `lx.wg.idle` и `lx.wg.buffers`

Корневой блок конфигурации:

```json
{
  "lx": {
    "wg": {
      "idle": {
        "suspend": "30s",
        "suspend_reachable": "5m",
        "teardown": "10m",
        "lazy_build": true,
        "build_max": 4,
        "build_overflow": "wait"
      },
      "buffers": {
        "read_datagram_count": 8,
        "send_by_mtu": true
      }
    }
  }
}
```

Точные имена полей `lx.wg.idle`:

- `suspend` — duration, порог простоя; `0`/отсутствие выключает idle-тик;
- `suspend_reachable` — duration, порог для endpoint'ов в дереве маршрутизации;
  должен быть не меньше `suspend` и задаваться вместе с ним;
- `teardown` — duration; отсутствие наследует `suspend_reachable`, строка `"0"`
  запрещает полный teardown;
- `lazy_build` — bool; требует `suspend`;
- `build_max` — int; `0` означает отсутствие лимита;
- `build_overflow` — `"wait"` (по умолчанию) или `"build"`.

Старые плоские ключи `lx.wg.idle_suspend`, `idle_suspend_reachable`,
`idle_teardown`, `lazy_build`, `build_max`, `build_overflow` удалены и дают
ошибку с указанием нового пути, например:

```text
lx.wg: lx.wg.idle_suspend is moved to lx.wg.idle.suspend
```

`lx.wg.buffers` действует в любой сборке:

- `read_datagram_count`: `1..128`, по умолчанию `128`;
- `send_by_mtu`: bool, по умолчанию `true`.

Важно: текущий бинарник собран без `with_lx_idle_suspend` (desktop-набор),
поэтому блок `lx.wg.idle` проходит `check`, но при реальном запуске игнорируется
с одним предупреждением.

## 2. `outbounds`

### VLESS + REALITY + XHTTP

```json
{
  "type": "vless",
  "tag": "vless-reality-xhttp",
  "server": "198.51.100.10",
  "server_port": 443,
  "uuid": "b831381d-6324-4d53-ad4f-8cda48b30811",
  "flow": "",
  "tls": {
    "enabled": true,
    "server_name": "www.example.com",
    "utls": {
      "enabled": true,
      "fingerprint": "chrome"
    },
    "reality": {
      "enabled": true,
      "public_key": "jNXHt1yRo0vDuchQlIP6Z0ZvjT3KtzVI-T4E7RoLJS0",
      "short_id": "0123456789abcdef"
    }
  },
  "transport": {
    "type": "xhttp",
    "host": "www.example.com",
    "path": "/xhttp",
    "mode": "auto",
    "x_padding_bytes": "100-1000",
    "headers": {
      "User-Agent": "Mozilla/5.0"
    }
  }
}
```

Нюансы:

- `tls.reality` вложен в `tls`, а `utls.enabled: true` обязателен для REALITY;
- `transport.type: "xhttp"` находится внутри `transport` (не отдельным
  `xhttp`-объектом);
- `transport.mode`: `auto`, `packet-up`, `stream-up`, `stream-one`;
- `transport.host` у XHTTP — строка; `headers` — map строк;
- XHTTP-диапазоны (`x_padding_bytes`, `uplink_chunk_size`,
  `sc_max_each_post_bytes`, `sc_min_posts_interval_ms`) пишутся строкой
  `"min-max"` или одним числом;
- `transport.xmux` поддерживает поля `max_concurrency`, `max_connections`,
  `c_max_reuse_times`, `h_max_request_times`, `h_max_reusable_secs`
  (значение: `"min-max"`, число или `[min,max]`) и `h_keep_alive_period`
  (целое число секунд);
- остальные XHTTP-поля: `no_grpc_header`, `session_placement`/`session_key`,
  `seq_placement`/`seq_key`, `session_table`/`session_length`,
  `uplink_data_placement`/`uplink_data_key`/`uplink_chunk_size`/
  `uplink_http_method`, `x_padding_obfs_mode`, `x_padding_key`,
  `x_padding_header`, `x_padding_placement`, `x_padding_method`;
- `tls.reality.key_share` (lx): `"hybrid"` или `"classical"`;
  `tls.reality.client_version` (lx): строка вида `"26.3.27"`.

### Остальные outbound-типы

| `type` | Ключевые поля | Нюансы |
|---|---|---|
| `vmess` | `server`, `server_port`, `uuid`, `security`, `alter_id`, `tls`, `transport` | `security`: `auto`, `none`, `zero`, `aes-128-cfb`, `aes-128-gcm`, `chacha20-poly1305`; `packet_encoding`: `packetaddr` или `xudp` |
| `trojan` | `server`, `server_port`, `password`, `tls`, `transport` | `tls.enabled: true` фактически обязателен |
| `shadowsocks` | `server`, `server_port`, `method`, `password` | для `2022-blake3-aes-128-gcm` пароль — base64 16 байт; для 256-битных методов — 32 байта |
| `shadowtls` | `server`, `server_port`, `version: 3`, `password`, `tls` | `version` — число `1`/`2`/`3` (по умолчанию `1`); без `tls.enabled: true` ошибка; `strict_mode` относится к inbound, не к outbound |
| `hysteria2` | `server`, `server_port`, `password`, `tls`, `obfs` | `obfs`: `{"type":"salamander","password":"..."}` или `gecko` с `password`, `min_packet_size`, `max_packet_size`; поддержка QUIC-полей `idle_timeout`, `keep_alive_period`, `stream_receive_window`, `connection_receive_window`, `max_concurrent_streams`, `initial_packet_size`, `disable_path_mtu_discovery`; окна памяти используют `MB`, не `MiB` |
| `tuic` | `server`, `server_port`, `uuid`, `password`, `tls` | `uuid` обязан быть валидным UUID; `congestion_control`: `cubic`/`new_reno`/`bbr`; `udp_relay_mode`: `native`/`quic`; `tls.enabled: true` обязателен |
| `anytls` | `server`, `server_port`, `password`, `tls` | `tls.enabled: true` обязателен; опционально `idle_session_check_interval`, `idle_session_timeout`, `min_idle_session`, `client_metadata` |
| `masque` | `server`, `server_port`, `profile`, `vhttp`, `ip` и/или `ipv6`, `tls` | см. ниже |
| `ssh` | `server`, `server_port`, `user`, `password` или `private_key`/`private_key_path` | TLS-блока нет; `private_key` — строка или массив строк |
| `socks` | `server`, `server_port`, `version` | `version` — **строка** `"4"`, `"4a"` или `"5"` (по умолчанию `"5"`); `udp_over_tcp` — bool или объект |
| `http` | `server`, `server_port`, `username`, `password`, опционально `tls` | поля `path`, `headers` допустимы |
| `selector` | `outbounds` (непустой массив), `default` | `default` должен входить в `outbounds`; `interrupt_exist_connections` — bool |
| `urltest` | `outbounds`, `url`, `interval` | `tolerance`: число миллисекунд или `false`; `true` запрещён; lx-режим `mode`: `fastest` (по умолчанию), `balancer`, `failover`; для `balancer` доступен `balancer: {pool, pool_tolerance, sticky_hash}` |
| `direct` | `tag` | `override_address`/`override_port` удалены; используйте route rule actions |

### MASQUE

Минимальная проверенная форма для профиля `standard`:

```json
{
  "type": "masque",
  "tag": "masque",
  "server": "198.51.100.18",
  "server_port": 443,
  "profile": "standard",
  "vhttp": "h3",
  "uri": "https://masque.example.com/.well-known/masque/ip/*/*/",
  "ip": "172.16.0.2/32",
  "mtu": 1280,
  "tls": {
    "enabled": true,
    "server_name": "masque.example.com",
    "insecure": true
  }
}
```

Критичные отличия от старых версий и от других outbound'ов:

- версия HTTP-транспорта задаётся полем `vhttp` (`"auto"`, `"h3"`, `"h2"`), а не
  `network`;
- ключ `network` удалён: `outbounds[].network: json: unknown field "network"`;
- список L4-протоколов туннеля задаётся полем `network_list` (`tcp`/`udp`);
- `profile`: `"cloudflare"` (по умолчанию) или `"standard"`;
- для `"standard"` обязателен `uri`; для `"cloudflare"` нужны `private_key` и
  `public_key` (base64 DER ECDSA);
- нужен хотя бы один из `ip` / `ipv6`;
- TLS задаётся стандартным блоком `tls`; `sni`/`skip_cert_verify` на корне —
  устаревшие алиасы;
- `mtu` по умолчанию `1280`; для `h2`/`auto` максимум `16000`.

## 3. `inbounds`

### TUN (dual-stack, system stack)

```json
{
  "type": "tun",
  "tag": "tun-in",
  "address": [
    "172.19.0.1/30",
    "fdfe:dcba:9876::1/126"
  ],
  "auto_route": true,
  "strict_route": true,
  "stack": "system"
}
```

Нюансы:

- `address` — новый список адресов; `inet4_address`/`inet6_address`,
  `inet4_route_address`/`inet6_route_address`, `gso` удалены;
- `stack`: `"system"`, `"gvisor"` или `"mixed"`; без явного значения при
  наличии `with_gvisor` выбирается `mixed`, иначе `system`;
- `strict_route` принимается на macOS, но в `sing-tun` для Darwin фактически не
  применяется (строгие правила реализованы для Linux и Windows);
- если `interface_name` не задан, на macOS выбирается следующий свободный
  `utunN`; явное имя должно соответствовать формату `utunN`;
- `dns_mode` (новое в 1.14): `"disabled"`, `"native"`, `"hijack"`;
  `dns_address` — список адресов DNS-хайджека;
- при `auto_route: true` задайте `route.auto_detect_interface: true` (или
  `route.default_interface`), иначе исходящие соединения самого ядра могут
  уйти обратно в TUN;
- legacy-поля inbound (`sniff`, `sniff_override_destination`, `domain_strategy`
  и т. п.) удалены в 1.13 и заменены действиями route rules (`action: "sniff"`,
  `action: "resolve"`, `action: "route-options"`).

### Mixed

```json
{
  "type": "mixed",
  "tag": "mixed-in",
  "listen": "127.0.0.1",
  "listen_port": 2080
}
```

Допустимы также `users`, `set_system_proxy`, `tls` и общие поля `listen_*` /
`detour`. Локальный mixed-inbound в эталонном конфиге намеренно слушает только
`127.0.0.1`.

## 4. DNS: новый типизированный формат 1.14

```json
{
  "dns": {
    "servers": [
      {
        "type": "local",
        "tag": "dns-local"
      },
      {
        "type": "udp",
        "tag": "dns-udp",
        "server": "1.1.1.1",
        "server_port": 53
      },
      {
        "type": "https",
        "tag": "dns-https",
        "server": "1.1.1.1",
        "server_port": 443,
        "path": "/dns-query",
        "tls": {
          "enabled": true,
          "server_name": "cloudflare-dns.com",
          "alpn": [
            "h2"
          ]
        }
      },
      {
        "type": "fakeip",
        "tag": "dns-fakeip",
        "inet4_range": "198.18.0.0/15",
        "inet6_range": "2001:2::/48"
      }
    ],
    "rules": [
      {
        "query_type": [
          "A",
          "AAAA"
        ],
        "action": "route",
        "server": "dns-fakeip"
      },
      {
        "domain_suffix": [
          ".lan"
        ],
        "action": "route",
        "server": "dns-local"
      },
      {
        "action": "route",
        "server": "dns-https"
      }
    ],
    "final": "dns-https"
  }
}
```

Точные правила:

- `dns.servers` — массив объектов с обязательным `type`; `tag` нужен для ссылок
  из DNS-правил, `final` и `route.default_domain_resolver`;
- `type: "local"`: без `server`; опционально `prefer_go`, `neighbor_domain`
  (суффиксы начинаются с `.`), dialer-поля;
- `type: "udp"`: обязателен `server`; `server_port` по умолчанию `53`;
- `type: "https"`: обязателен `server`; `server_port` по умолчанию `443`;
  `path` по умолчанию `/dns-query`; TLS-настройки — в `tls`;
- `type: "fakeip"`: только диапазоны `inet4_range` и `inet6_range`; поля
  `server` нет;
- если `server` — домен, ему нужен `domain_resolver` (в самом DNS-сервере или
  общий `route.default_domain_resolver`);
- старый формат сервера без `type` и верхнеуровневый `dns.fakeip` удалены:
  `legacy DNS server formats are deprecated in sing-box 1.12.0 and removed in
  sing-box 1.14.0`;
- DNS-правило выбирает сервер через action `route`:
  `{ "action": "route", "server": "dns-https" }`.

### `route.default_domain_resolver`

Допустимы две формы:

```json
{
  "route": {
    "default_domain_resolver": "dns-local"
  }
}
```

или объект:

```json
{
  "route": {
    "default_domain_resolver": {
      "server": "dns-local",
      "strategy": "prefer_ipv4"
    }
  }
}
```

Поля объекта: обязательный `server` (тег DNS-сервера), опционально `strategy`
(`prefer_ipv4`, `prefer_ipv6`, `ipv4_only`, `ipv6_only`, `as_is`), `timeout`,
`disable_cache`, `disable_optimistic_cache`, `rewrite_ttl`, `client_subnet`.

## 5. `services`: OOM killer

```json
{
  "services": [
    {
      "type": "oom-killer",
      "tag": "oom-killer",
      "memory_limit": "150MB",
      "safety_margin": "16MB",
      "min_interval": "250ms",
      "max_interval": "5s"
    }
  ]
}
```

Точные поля:

- `type`: строго `"oom-killer"` (через дефис), `tag` опционален;
- `memory_limit` и `safety_margin`: целое число байт или строка с единицей;
  парсер `MemoryBytes` понимает `B`, `K`/`KB`, `M`/`MB`, `G`/`GB`, `T`/`TB`,
  `P`/`PB`, `E`/`EB` (без учёта регистра) и трактует `MB` как `1024^2`;
- **`MiB` не поддерживается**: `memory_limit: "150MiB"` даёт ошибку
  `unsupported unit: MiB`; используйте `"150MB"` или число байт;
- `min_interval`, `max_interval`: Go duration (`"250ms"`, `"5s"`), должны быть
  `> 0`, причём `max_interval >= min_interval`; значения по умолчанию —
  `100ms` и `10s`;
- если задан `memory_limit`, стандартный запас `safety_margin` равен 5 MB;
- на Darwin в этой `CGO_ENABLED=0` сборке сервис работает через таймер; нативный
  dispatch-монитор критического давления доступен только при CGO.

## 6. `experimental`: Clash API и cache file

```json
{
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:9090",
      "secret": "nativevpn-reference-secret",
      "default_mode": "Rule"
    },
    "cache_file": {
      "enabled": true,
      "path": "/tmp/nativevpn-sing-box-check-cache.db",
      "cache_id": "reference-config",
      "store_fakeip": true
    }
  }
}
```

Нюансы:

- `clash_api.external_controller` — адрес `host:port`, `secret` — строка
  (передаётся как `Authorization: Bearer <secret>`);
- `cache_file` — отдельный верхнеуровневый блок `experimental.cache_file`;
- `cache_file.enabled: true` обязателен, иначе остальные поля не активируют
  файл кэша;
- `store_fakeip: true` хранит fake-IP в `cache_file`;
- поля `clash_api.cache_file`, `cache_id`, `store_mode`, `store_selected`,
  `store_fakeip` удалены и отклоняются:
  `cache_file and related fields in Clash API is deprecated in sing-box 1.8.0,
  use experimental.cache_file instead`.

## 7. `process_path` и smoke-тест на macOS 26 / Darwin 25

Точная форма правила:

```json
{
  "process_path": [
    "/usr/bin/curl"
  ],
  "outbound": "capture-proxy"
}
```

- `process_path` сравнивает **полный путь** к исполняемому файлу; имя процесса
  без пути — это `process_name` (сравнение по `filepath.Base`);
- при наличии process-правила поиск процесса включается автоматически;
  `route.find_process: true` дополнительно включает логирование найденного пути
  даже без process-правил;
- на macOS поиск доступен в standalone-бинаре через sysctl PCB-списки и
  `proc_pidpath`; для smoke-теста запуск под `sudo`;
- `route` должен иметь `auto_detect_interface: true` (или
  `default_interface`), чтобы исходящие соединения самого ядра не зацикливались
  через TUN.

Скрипт ручного smoke-теста:

```sh
sudo ./core/smoke-test-darwin25.sh
```

Он делает следующее:

1. проверяет Darwin `25.x` (macOS 26.x), наличие бинарника и отсутствие другого
   активного TUN-маршрута для `192.0.2.1` или `default` (защита от
   вмешательства в уже работающий VPN);
2. запускает временный TUN с адресами `172.19.0.1/30` и
   `fdfe:dcba:9876::1/126`, `stack: "system"`, `auto_route: true`,
   `strict_route: true`;
3. ждёт новый `utunN`, проверяет оба адреса и что `route -n get 192.0.2.1`
   указывает на этот `utunN`;
4. поднимает локальный HTTP-capture на `127.0.0.1`, маршрутизирует
   `process_path: ["/usr/bin/curl"]` на него, а `final` — в `block`;
5. запускает `/usr/bin/curl http://192.0.2.1/smoke`; успех доказывает и
   перехват трафика TUN, и совпадение `process_path`;
6. проверяет в логе строку `found process path: /usr/bin/curl`, завершает
   `sing-box` по `SIGTERM` и убеждается, что временный `utunN` исчез.

Скрипт не меняет постоянных настроек. При наличии другого VPN/`utun` с
маршрутом по умолчанию он откажется запускаться, пока тот не отключён.

## 8. Полный проверенный эталонный конфиг

Файл `core/reference-config.json` и блок ниже идентичны. Проверка:
`./build/sing-box check -c core/reference-config.json` — код `0`.

```json
{
  "log": {
    "level": "info",
    "timestamp": true
  },
  "dns": {
    "servers": [
      {
        "type": "local",
        "tag": "dns-local"
      },
      {
        "type": "udp",
        "tag": "dns-udp",
        "server": "1.1.1.1",
        "server_port": 53
      },
      {
        "type": "https",
        "tag": "dns-https",
        "server": "1.1.1.1",
        "server_port": 443,
        "path": "/dns-query",
        "tls": {
          "enabled": true,
          "server_name": "cloudflare-dns.com",
          "alpn": [
            "h2"
          ]
        }
      },
      {
        "type": "fakeip",
        "tag": "dns-fakeip",
        "inet4_range": "198.18.0.0/15",
        "inet6_range": "2001:2::/48"
      }
    ],
    "rules": [
      {
        "query_type": [
          "A",
          "AAAA"
        ],
        "action": "route",
        "server": "dns-fakeip"
      },
      {
        "domain_suffix": [
          ".lan"
        ],
        "action": "route",
        "server": "dns-local"
      },
      {
        "action": "route",
        "server": "dns-https"
      }
    ],
    "final": "dns-https"
  },
  "endpoints": [
    {
      "type": "wireguard",
      "tag": "wg-awg",
      "system": false,
      "mtu": 1280,
      "address": [
        "10.66.66.2/32",
        "fd42:42:42::2/128"
      ],
      "private_key": "usPnwgHGqzDYkuwUcDe4nXqj6ZyxL3g0uNwwcsSjqcs=",
      "peers": [
        {
          "address": "192.0.2.1",
          "port": 51820,
          "public_key": "xlTvw9l0d9JrgoGuqTNIcl4MCnEa/MSeC52DrCHxw3A=",
          "pre_shared_key": "hHv0e7RbIHsa1BgrTXOXC4JqCGzCDPTwMQDQzG/x10s=",
          "allowed_ips": [
            "0.0.0.0/0",
            "::/0"
          ],
          "persistent_keepalive_interval": "25-35"
        }
      ],
      "jc": 4,
      "jmin": 40,
      "jmax": 70,
      "s1": 12,
      "s2": 12,
      "s3": 12,
      "s4": 12,
      "h1": "100-200",
      "h2": 201,
      "h3": 202,
      "h4": "203-204",
      "i1": "<b 0x0844818000010003><r 12>",
      "i2": "<c><t><r 10>",
      "i3": "",
      "i4": "",
      "i5": ""
    }
  ],
  "inbounds": [
    {
      "type": "tun",
      "tag": "tun-in",
      "address": [
        "172.19.0.1/30",
        "fdfe:dcba:9876::1/126"
      ],
      "auto_route": true,
      "strict_route": true,
      "stack": "system"
    },
    {
      "type": "mixed",
      "tag": "mixed-in",
      "listen": "127.0.0.1",
      "listen_port": 2080
    }
  ],
  "outbounds": [
    {
      "type": "vless",
      "tag": "vless-reality-xhttp",
      "server": "198.51.100.10",
      "server_port": 443,
      "uuid": "b831381d-6324-4d53-ad4f-8cda48b30811",
      "flow": "",
      "tls": {
        "enabled": true,
        "server_name": "www.example.com",
        "utls": {
          "enabled": true,
          "fingerprint": "chrome"
        },
        "reality": {
          "enabled": true,
          "public_key": "jNXHt1yRo0vDuchQlIP6Z0ZvjT3KtzVI-T4E7RoLJS0",
          "short_id": "0123456789abcdef"
        }
      },
      "transport": {
        "type": "xhttp",
        "host": "www.example.com",
        "path": "/xhttp",
        "mode": "auto",
        "x_padding_bytes": "100-1000",
        "headers": {
          "User-Agent": "Mozilla/5.0"
        }
      }
    },
    {
      "type": "vmess",
      "tag": "vmess-ws",
      "server": "198.51.100.11",
      "server_port": 443,
      "uuid": "b831381d-6324-4d53-ad4f-8cda48b30812",
      "security": "auto",
      "alter_id": 0,
      "tls": {
        "enabled": true,
        "server_name": "vmess.example.com"
      },
      "transport": {
        "type": "ws",
        "path": "/vmess",
        "headers": {
          "Host": "vmess.example.com"
        },
        "max_early_data": 2048,
        "early_data_header_name": "Sec-WebSocket-Protocol"
      }
    },
    {
      "type": "trojan",
      "tag": "trojan",
      "server": "198.51.100.12",
      "server_port": 443,
      "password": "trojan-password",
      "tls": {
        "enabled": true,
        "server_name": "trojan.example.com"
      }
    },
    {
      "type": "shadowsocks",
      "tag": "shadowsocks",
      "server": "198.51.100.13",
      "server_port": 8388,
      "method": "2022-blake3-aes-128-gcm",
      "password": "8JCsPssfgS8tiRwiMlhARg=="
    },
    {
      "type": "shadowtls",
      "tag": "shadowtls",
      "server": "198.51.100.14",
      "server_port": 443,
      "version": 3,
      "password": "shadowtls-password",
      "tls": {
        "enabled": true,
        "server_name": "shadowtls.example.com",
        "utls": {
          "enabled": true,
          "fingerprint": "chrome"
        }
      }
    },
    {
      "type": "hysteria2",
      "tag": "hysteria2",
      "server": "198.51.100.15",
      "server_port": 8443,
      "password": "hysteria2-password",
      "up_mbps": 100,
      "down_mbps": 100,
      "obfs": {
        "type": "salamander",
        "password": "obfs-password"
      },
      "tls": {
        "enabled": true,
        "server_name": "hysteria2.example.com",
        "alpn": [
          "h3"
        ]
      }
    },
    {
      "type": "tuic",
      "tag": "tuic",
      "server": "198.51.100.16",
      "server_port": 8443,
      "uuid": "b831381d-6324-4d53-ad4f-8cda48b30813",
      "password": "tuic-password",
      "congestion_control": "bbr",
      "udp_relay_mode": "native",
      "tls": {
        "enabled": true,
        "server_name": "tuic.example.com",
        "alpn": [
          "h3"
        ]
      }
    },
    {
      "type": "anytls",
      "tag": "anytls",
      "server": "198.51.100.17",
      "server_port": 443,
      "password": "anytls-password",
      "tls": {
        "enabled": true,
        "server_name": "anytls.example.com"
      }
    },
    {
      "type": "masque",
      "tag": "masque",
      "server": "198.51.100.18",
      "server_port": 443,
      "profile": "standard",
      "vhttp": "h3",
      "uri": "https://masque.example.com/.well-known/masque/ip/*/*/",
      "ip": "172.16.0.2/32",
      "mtu": 1280,
      "tls": {
        "enabled": true,
        "server_name": "masque.example.com",
        "insecure": true
      }
    },
    {
      "type": "ssh",
      "tag": "ssh",
      "server": "198.51.100.19",
      "server_port": 22,
      "user": "demo",
      "password": "demo-password"
    },
    {
      "type": "socks",
      "tag": "socks",
      "server": "198.51.100.20",
      "server_port": 1080,
      "version": "5",
      "username": "demo",
      "password": "demo-password"
    },
    {
      "type": "http",
      "tag": "http",
      "server": "198.51.100.21",
      "server_port": 8080,
      "username": "demo",
      "password": "demo-password"
    },
    {
      "type": "urltest",
      "tag": "urltest-auto",
      "outbounds": [
        "vless-reality-xhttp",
        "vmess-ws",
        "trojan",
        "shadowsocks",
        "shadowtls",
        "hysteria2",
        "tuic",
        "anytls",
        "masque",
        "ssh",
        "socks",
        "http"
      ],
      "url": "https://www.gstatic.com/generate_204",
      "interval": "3m",
      "tolerance": 50
    },
    {
      "type": "selector",
      "tag": "selector",
      "outbounds": [
        "urltest-auto",
        "direct"
      ],
      "default": "urltest-auto"
    },
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "auto_detect_interface": true,
    "default_domain_resolver": {
      "server": "dns-local",
      "strategy": "prefer_ipv4"
    },
    "rules": [
      {
        "action": "sniff"
      },
      {
        "protocol": "dns",
        "action": "hijack-dns"
      },
      {
        "ip_is_private": true,
        "outbound": "direct"
      }
    ],
    "final": "selector"
  },
  "services": [
    {
      "type": "oom-killer",
      "tag": "oom-killer",
      "memory_limit": "150MB",
      "safety_margin": "16MB",
      "min_interval": "250ms",
      "max_interval": "5s"
    }
  ],
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:9090",
      "secret": "nativevpn-reference-secret",
      "default_mode": "Rule"
    },
    "cache_file": {
      "enabled": true,
      "path": "/tmp/nativevpn-sing-box-check-cache.db",
      "cache_id": "reference-config",
      "store_fakeip": true
    }
  },
  "lx": {
    "wg": {
      "idle": {
        "suspend": "30s",
        "suspend_reachable": "5m",
        "teardown": "10m",
        "lazy_build": true,
        "build_max": 4,
        "build_overflow": "wait"
      },
      "buffers": {
        "read_datagram_count": 8,
        "send_by_mtu": true
      }
    }
  }
}
```
