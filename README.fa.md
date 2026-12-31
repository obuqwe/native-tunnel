[English](README.md) | [Русский](README.ru.md) | [简体中文](README.zh-CN.md) | [فارسی](README.fa.md)

# Native برای macOS

کلاینت **Native** یک VPN/پروکسی سبک و کاملاً بومی برای macOS است که در قالب `Native.app` منتشر می‌شود. اپلیکیشن نوار منو با Swift 6، AppKit و SwiftUI نوشته شده، از `sing-box-lx` 1.14 به‌عنوان هستهٔ واحد استفاده می‌کند و بدون Electron، WebView یا پروژهٔ Xcode کار می‌کند.

![Native برای macOS](docs/preview.png)

## ویژگی‌های کلیدی

- **کلاینت ۱۰۰٪ بومی Swift** — رابط AppKit در نوار منو و نماهای SwiftUI، بدون Electron، WebView و وابستگی به Xcode.
- **مصرف حافظه بسیار کم** — اندازه‌گیری واقعی `phys_footprint` روی Apple Silicon در حالت تونل فعال حدود ۳۰ تا ۴۵ MiB در مجموع است.
- **پشتیبانی گسترده از پروتکل‌ها** — یک هسته واحد `sing-box-lx` 1.14 شامل XTLS/REALITY مدرن، QUIC، WireGuard/AmneziaWG، زنجیره پروکسی و بیشتر است.
- **مسیریابی Per-App + کشف عمیق ابزارهای کمکی (به سبک AppCleaner)** — هر بستهٔ `.app` یا باینری را به تب Apps بکشید و رها کنید؛ Native به‌طور خودکار `LaunchAgents`، `LaunchDaemons`، `PrivilegedHelperTools`، فایل‌های اجرایی دادهٔ برنامه و فرایندهای فرزند در حال اجرا (`PPID`) را پیدا می‌کند و همه را در یک کارت با یک انتخاب‌گر سرور گروه‌بندی می‌کند. برنامه‌های Direct به‌طور خودکار از `FakeIP` در قوانین DNS عبور می‌کنند.
- **محافظت Kill Switch (لنگر `pf`)** — محافظت اختیاری در برابر نشت داده در حالت TUN از طریق یک لنگر جداگانهٔ `pf` در macOS (`com.apple/nativevpn.killswitch`). این قواعد LAN، DHCP و نقاط انتهایی تونل را مجاز می‌کنند و هنگام قطع عادی یا حذف دیمن به‌طور خودکار پاک می‌شوند.
- **اشتراک‌ها، پینگ موازی و مرتب‌سازی** — تجزیهٔ فهرست‌های Base64/URI، Clash/Mihomo YAML، Xray JSON (شامل آرایه‌های Happ/v2rayN)، sing-box JSON و فایل‌های `.conf` مربوط به WireGuard/AmneziaWG؛ تنظیم سراسری HWID و User-Agent در **Settings**؛ سنجش تأخیر به‌صورت موازی با ۱۲ کارگر؛ URL سفارشی پینگ همراه با پیش‌تنظیم‌ها؛ و مرتب‌سازی سرورها بر اساس پینگ، نام A–Z/Z–A، پروتکل یا ترتیب اصلی.
- **مجموعه‌های آمادهٔ Rule-Set** — روسیه (`geosite-ru`/`geoip-ru`)، چین (`geosite-cn`/`geoip-cn`)، ایران (`geosite-ir`/`geoip-ir`)، سرویس‌های هوش مصنوعی (`geosite-ai`: OpenAI، Claude، Gemini و غیره)، سرویس‌های Apple (`geosite-apple`)، Telegram و تبلیغات/ردیاب‌ها؛ در یک فهرست اولویت واحد با کشیدن‌و‌رها کردن و واگرد (Undo) غیرمودال.
- **تکمیل‌های بومی macOS** — انتخاب ظاهر Light / Dark / System، رابط کاربری چهارزبانه (`English`، `Русский`، `简体中文`، `فارسی` با پشتیبانی RTL)، اجرا هنگام ورود، بررسی پس‌زمینهٔ به‌روزرسانی‌های GitHub Releases با نشان روی نوار منو، و میان‌برهای صفحه‌کلید (`⌘1`–`⌘5` با نشان‌های پوششی هنگام نگه‌داشتن `⌘`، `⌘⇧K`، `⌘,`).
- **پشتیبانی از Apple Silicon (`arm64`) و Intel (`x86_64`)** — بیلدها و بسته‌های انتشار بومی برای هر دو معماری.
- **دیمن root سخت‌شده** — `nativevpnd` باینری‌ها را در پوشه‌ای متعلق به root جدا می‌کند، پیکربندی را با `ConfigSanitizer` بررسی می‌کند، یک secret تصادفی ۲۵۶ بیتی برای Clash API می‌سازد و پس از کرش، `SIGKILL` و خواب/بیداری شبکه را بازیابی می‌کند.

## مصرف حافظه

اندازه‌گیری واقعی `phys_footprint` روی Apple Silicon:

| مؤلفه | حافظه (`phys_footprint`) |
|---|---:|
| رابط نوار منو (`Native`) | حدود 11 MiB |
| دیمن با دسترسی root (`nativevpnd`) | حدود 3.2 MiB |
| هسته فعال (`sing-box-lx`) | حدود 16–30 MiB |
| **مجموع** | **حدود 30–45 MiB** |

مصرف هسته به تعداد سرورها، قوانین فعال، اندازه Rule-Setها و الگوی ترافیک بستگی دارد. رابط کاربری و نوار منو مقادیر زنده حافظه UI/Core را نشان می‌دهند؛ هسته از پروفایل‌های `GOMEMLIMIT` با مقادیر 64، 96 و 128 MB (به‌طور پیش‌فرض 96 MB) پشتیبانی می‌کند.

## پروتکل‌های پشتیبانی‌شده

Native یک پیکربندی JSON سخت‌گیرانه برای `sing-box-lx` 1.14 تولید می‌کند (تأییدشده روی `1.14.9-lx`). بیلد شامل تگ‌های `with_gvisor`، `with_quic`، `with_wireguard`، `with_utls`، `with_clash_api`، `with_xhttp` و `with_awg` است.

| پروتکل | نسخه‌ها و جزئیات پشتیبانی‌شده |
|---|---|
| **VLESS** | XTLS-Reality، PQ Reality (key share با ML-KEM-768 در حالت `hybrid` / `classical`)، XTLS-Vision (`flow`)، uTLS و ترنسپورت‌های TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP (شامل حالت‌های XHTTP و فیلدهای گسترده `extra`). |
| **VMess** | رمزنگاری‌های AEAD و قدیمی، TLS/uTLS، TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP و `packet_encoding` (`packetaddr` / `xudp`). |
| **Trojan** | TLS/uTLS، فیلدهای اختیاری Reality و TCP / WebSocket / gRPC / HTTPUpgrade / XHTTP. |
| **Shadowsocks** | اعتبارنامه‌های کلاسیک SIP002 و URI قدیمی، رمزنگاری‌های AEAD، رمزنگاری‌های SS-2022 و افزونه‌های SIP003. |
| **ShadowTLS** | نسخه‌های 1، 2 و 3 با استتار TLS. |
| **Hysteria 1 / 2** | ترنسپورت QUIC، مبهم‌سازی Hysteria 2 (`salamander` / `gecko`)، تنظیمات پهنای باند و TLS/ALPN. |
| **TUIC v5** | QUIC، احراز هویت با UUID + رمز عبور، TLS، کنترل ازدحام (`cubic` / `new_reno` / `bbr`) و حالت‌های UDP relay (`native` / `quic`). |
| **AnyTLS** | ترنسپورت TLS با احراز هویت رمز عبور. |
| **MASQUE** | پروفایل‌های `standard` و `cloudflare`، HTTP/3 (`h3`)، HTTP/2 (`h2`) یا `auto`، همراه با آدرس‌های تونل IPv4/IPv6. |
| **WireGuard** | endpoint بومی sing-box با پشته فضای کاربر gVisor (`system: false`)، همراه با کلیدها، preshared key، allowed IPها و MTU. |
| **AmneziaWG** | پارامترهای نسخه‌های 1.5، 2.0 و 3.x در WireGuard endpoint هسته `sing-box-lx` (Jc/Jmin/Jmax، S1–S4، H1–H4، I1–I5 و افزونه‌های AWG 3.x پشتیبانی‌شده توسط هسته). |
| **SSH** | احراز هویت با رمز عبور یا کلید خصوصی. |
| **SOCKS5 / HTTP(S)** | outboundهای SOCKS5 و HTTP/HTTPS، شامل احراز هویت و `detour` اختیاری. |

هر outbound پشتیبانی‌شده را می‌توان با `detour` از طریق گره دیگری زنجیره کرد؛ ارجاع‌های چرخه‌ای شناسایی و نادیده گرفته می‌شوند. طرح JSON تأییدشده، تگ‌های بیلد و نام دقیق فیلدها در [`core/SCHEMA_NOTES.md`](core/SCHEMA_NOTES.md) مستند شده‌اند.

## اشتراک‌ها و HWID

اشتراک‌ها و ورودی‌های محلی به‌طور خودکار از این قالب‌ها خوانده می‌شوند:

- فهرست‌های URI ساده یا Base64 (`vless://`، `vmess://`، `trojan://`، `ss://`، `hy2://`، `hysteria://`، `tuic://`، `anytls://`، `wg://`، `awg://`، `socks://`، `http(s)://`، `ssh://`)؛
- Clash / Mihomo YAML (`proxies:`)؛
- Xray JSON، شامل پیکربندی تکی و آرایه‌های چندپیکربندی Happ/v2rayN؛
- sing-box JSON (`outbounds` و `endpoints`)؛
- فایل‌های `.conf` مربوط به WireGuard و AmneziaWG.

اپلیکیشن هدرهای `subscription-userinfo`، `profile-title`، `profile-update-interval`، `profile-web-page-url`، `support-url` و `announce` را تجزیه می‌کند، حجم مصرفی و تاریخ انقضا را نمایش می‌دهد و گره‌های اطلاعاتی ساختگی را فیلتر می‌کند. خطای به‌روزرسانی، پاسخ خالی یا رسیدن به محدودیت دستگاه HWID هرگز فهرست کش‌شده سرورها را بازنویسی نمی‌کند.

### سنجش تأخیر و مرتب‌سازی

سنجش تأخیر به‌صورت موازی و با ۱۲ کارگر انجام می‌شود تا اشتراک‌های بزرگ سریع‌تر آزمایش شوند. در **Settings** می‌توان URL سفارشی برای پینگ تعیین کرد و از پیش‌تنظیم‌های Google، Cloudflare و Apple استفاده کرد. فهرست سرورها را می‌توان بر اساس پینگ، نام A–Z، نام Z–A، پروتکل یا ترتیب اصلی مرتب کرد.

### حالت‌های HWID

| حالت | مقدار ارسال‌شده در `x-hwid` |
|---|---|
| `stableHMAC` **(پیش‌فرض)** | محاسبهٔ `HMAC-SHA256` با کلید `IOPlatformUUID` و یک جداکنندهٔ دامنهٔ نسخهٔ ۱ اختصاصی برنامه، کوتاه‌شده به ۱۲۸ بیت و قالب‌بندی‌شده به‌صورت UUID. UUID سخت‌افزاری خام به ارائه‌دهنده افشا نمی‌شود. |
| `perDomainHMAC` | محاسبهٔ `HMAC-SHA256` با کلید `IOPlatformUUID` روی جداکنندهٔ دامنهٔ نسخهٔ ۱ اختصاصی برنامه به‌همراه میزبان نرمال‌شدهٔ اشتراک، با قالب UUID. هر میزبان اشتراک شناسه‌ای جداگانه دریافت می‌کند. |
| `rawPlatformUUID` | مقدار خام `IOPlatformUUID` برای سازگاری با پنل‌های قدیمی. |
| `custom` | مقدار سفارشی ۱۰ تا ۶۴ کاراکتری از `A-Z`، `a-z`، `0-9`، `=` یا `-`. |
| `disabled` | هدر `x-hwid` ارسال نمی‌شود. |

حالت HWID و User-Agent به‌صورت سراسری در **Settings** تنظیم می‌شوند و می‌توان آن‌ها را برای هر اشتراک بازنویسی کرد. درخواست‌های اشتراک همچنین شامل `x-device-os: macOS`، `x-ver-os`، `x-device-model` و پیش‌تنظیم انتخاب‌شدهٔ `User-Agent` هستند (`Happ/2.0.0`، `v2RayTun/3.0.0`، `sing-box/1.14.0`، `clash.meta`، پیش‌تنظیم برنامه یا مقدار سفارشی). هدرهای وضعیت HWID در پاسخ (`x-hwid-active`، `x-hwid-limit`، `x-hwid-max-devices-reached`، `x-hwid-not-supported`) تجزیه و در رابط کاربری نمایش داده می‌شوند.

### حفظ پایدار اتصال سرورها

هنگام به‌روزرسانی اشتراک، Native اتصال‌های مسیریابی را در سه سطح حفظ می‌کند:

1. تطابق دقیق `nodeKey` (`پروتکل|سرور-نرمال‌شده|پورت|نام-نرمال‌شده`)؛
2. تطابق یکتا بر اساس پروتکل + سرور نرمال‌شده + پورت، با اجازه تغییر نام گره؛
3. تطابق یکتا بر اساس نام نمایشی نرمال‌شده پس از حذف شمارنده‌های پویا مانند بار/پینگ/ترافیک، با اجازه تغییر IP relay یا hostname.

کلیدهای بازنگاشت‌شده روی سرور انتخابی، مقصد سراسری، قوانین Per-App و قوانین میزبان اعمال می‌شوند.

## مسیریابی Per-App

می‌توان هر بستهٔ `.app` یا باینری را مستقیماً به تب Apps کشید و رها کرد. برای بسته‌های برنامه، Native کشف عمیق ابزارهای کمکی به سبک AppCleaner را انجام می‌دهد: `LaunchAgents`، `LaunchDaemons`، `PrivilegedHelperTools`، فایل‌های اجرایی دادهٔ برنامه و فرایندهای فرزند در حال اجرا (`PPID`) را بررسی می‌کند و مسیرهای کشف‌شده را به همان کارت برنامه متصل می‌کند تا برنامه و ابزارهای کمکی آن از یک انتخاب‌گر سرور مشترک استفاده کنند.

برای هر قانون Per-App می‌توان یکی از این مقصدها را انتخاب کرد:

| مقصد | رفتار |
|---|---|
| **Direct** | دور زدن VPN برای پروسه‌های منطبق. |
| **Block** | مسدود کردن ترافیک منطبق. |
| **Global Proxy** | ارسال ترافیک منطبق از پروکسی سراسری فعال. |
| **اشتراک — خودکار** | گروه `urltest` جداگانه همان اشتراک. |
| **اشتراک — انتخاب دستی** | گروه `selector` همان اشتراک. |
| **سرور مشخص** | یک سرور انتخاب‌شده از اشتراک، با امکان بازگشت اختیاری به گروه خودکار همان اشتراک در صورت ناپدید شدن سرور. |

برنامه‌ها را می‌توان بر اساس موارد زیر تطبیق داد:

- بسته نصب‌شده `.app` — تطابق پیشوندی مسیر، هم فایل اجرایی اصلی و هم پروسه‌های کمکی داخل بسته را پوشش می‌دهد؛
- باینری CLI یا مسیر دقیق فایل اجرایی، همراه با پشتیبانی از کشیدن‌و‌رها کردن؛
- نام پروسه؛
- پیش‌تنظیم سیستمی: Safari/WebKit (شامل همه برنامه‌های `WKWebView` از طریق `com.apple.WebKit.Networking`)، دانلودهای پس‌زمینه `URLSession` (`nsurlsessiond`)، iCloud (`cloudd` / `bird`) یا App Store (`appstoreagent` / `storedownloadd`).

هر قانون برنامه یا پیش‌تنظیم را می‌توان با فهرستی از پسوندهای دامنه ترکیب کرد تا یک قانون sing-box ساخته شود که هم پروسه و هم دامنه را تطبیق دهد (برای مثال، ارسال فقط تماس‌های Telegram از یک سرور یا فقط دامنه‌های OpenAI در مرورگر از اشتراکی دیگر).

حالت‌های مسیریابی شامل **بر اساس قوانین**، **فقط برنامه‌های انتخاب‌شده** و **سراسری** هستند. اولویت ارزیابی چنین است: ابتدا قوانین Per-App، سپس قوانین میزبان/Rule-Set از بالا به پایین، و در پایان سیاست تعیین‌شده برای ترافیک بدون تطابق. مسیریابی Per-App به حالت **TUN** نیاز دارد؛ حالت **System Proxy** بدون root کار می‌کند اما در سطح پروکسی عمل می‌کند و نمی‌تواند پروسه‌ها را تشخیص دهد.

قوانین فعال Direct برای برنامه‌ها نیز پیش از قاعدهٔ FakeIP در `dns.rules` نوشته می‌شوند، بنابراین برنامه‌های مستقیم به‌طور خودکار از `FakeIP` عبور می‌کنند.

## سرور محلی MCP برای Codex و دیگر عامل‌ها

در [Native 1.1.0](https://github.com/obuqwe/native-tunnel/releases/tag/v1.1.0) می‌توانید مسیر اتصال یک برنامه به دامنه‌ای مشخص را بررسی کنید، پیش‌نمایش یک استثنای موقت را ببینید و پس از بررسی اتصال جدید، آن را لغو کنید. اگر مسیر قابل تأیید نباشد، نتیجه `unknown` است.

پس از به‌روزرسانی، VPN را قطع کنید و در تنظیمات «نصب دیمن» را بزنید تا `nativevpnd` به‌روز شود. در حالت TUN وصل شوید و در بخش **Native VPN MCP** گزینه **Allow agents** را فعال کنید. این گزینه در هر بار اجرا خاموش است. اگر برنامه در Applications نصب شده، دستور زیر را اجرا کنید و یک نشست جدید Codex باز کنید.

```sh
codex mcp add native-vpn -- "/Applications/Native.app/Contents/MacOS/nativevpn-mcp"
```

اعمال قانون به تأیید شما در Native نیاز دارد. قانون همهٔ فرایندهای همان مسیر اجرایی و دامنه‌های انتخابی و زیردامنه‌هایشان را پوشش می‌دهد. فقط یک استثنا به‌طور هم‌زمان مجاز است. دیمن حتی پس از خروج عامل، آن را پس از زمان تعیین‌شده (پیش‌فرض ۱۵ دقیقه) لغو می‌کند. لغو زودتر از تنظیمات امکان‌پذیر است. اعمال و لغو قانون اتصال‌های جاری را قطع می‌کند. در حالت System Proxy یا با Kill Switch فعال، استثنای موقت در دسترس نیست. [راهنمای ابزارها به روسی](docs/MCP.ru.md)

پایین تنظیمات، نسخهٔ نصب‌شده و آیکون GitHub برای باز کردن مخزن پروژه دیده می‌شود. حتی اگر نسخهٔ قبلی با Rosetta اجرا شده باشد، به‌روزرسانی متناسب با پردازندهٔ مک انتخاب می‌شود. معماری برنامه، سرور MCP، دیمن و هسته پیش از نصب بررسی می‌شود.

## Rule-Setها

کتابخانه Rule-Set شامل مجموعه‌های آماده `.srs` بر پایه `SagerNet/sing-geosite` و `SagerNet/sing-geoip` است:

| کاربرد | Rule-Set دامنه | Rule-Set IP |
|---|---|---|
| **روسیه (RU)** | `geosite-ru` (به‌همراه fallback برای TLDهای `.ru`، `.рф` / `xn--p1ai` و `.su`) | `geoip-ru` |
| **چین (CN)** | `geosite-cn` | `geoip-cn` |
| **ایران (IR)** | `geosite-ir` | `geoip-ir` |
| **سرویس‌های هوش مصنوعی** | `geosite-ai` (OpenAI، Claude، Gemini و غیره) | — |
| **سرویس‌های Apple** | `geosite-apple` | — |
| **Telegram** | `geosite-telegram` | — |
| **تبلیغات و ردیاب‌ها** | `geosite-ads` (`category-ads-all`) | — |

کارت‌های Rule-Set (و قوانین موجود) را در فهرست واحد و مرتب قوانین بکشید و رها کنید تا اولویت تعیین شود. قوانین و Rule-Setهای حذف‌شده را می‌توان با اقدام واگرد (Undo) غیرمودال بازگرداند. Rule-Setها فقط هنگام استفاده و از طریق پروکسی فعال دانلود می‌شوند؛ فایل‌های محلی `.srs` به یک پوشهٔ اختصاصی قوانین محدود هستند. Rule-Setهای سفارشی راه‌دور و محلی نیز پشتیبانی می‌شوند.

## مدل امنیتی (`nativevpnd`)

- **تفکیک دسترسی‌ها** — رابط گرافیکی با کاربر واردشده اجرا می‌شود. دسترسی root فقط به LaunchDaemon دیمن `nativevpnd` (`com.nativevpn.daemon`) محدود است؛ سوکت کنترل با مجوز `0600` ساخته شده و به UID کاربر کنسول محدود می‌شود.
- **باینری‌های جدا‌شده** — `nativevpnd` و `sing-box` در `/Library/Application Support/NativeVPN/bin` با مالکیت `root:wheel` و مجوز `0755` نصب می‌شوند. نصب‌کننده فایل‌ها را به‌صورت اتمیک جایگزین کرده و نسخه‌های نصب‌شده را با امضای ad-hoc امضا می‌کند.
- **انتقال پیکربندی بر اساس مقدار** — JSON پیکربندی مستقیماً از طریق Unix socket ارسال می‌شود (هرگز به‌صورت مسیر فایل)، حداکثر ۴ MiB است و پیش از اجرا توسط `ConfigSanitizer` تأیید می‌شود.
- **قوانین سخت‌گیرانه `ConfigSanitizer`** — انواع outbound/endpoint مربوط به `tor` و `derp` را رد می‌کند، `executable_path` را در هر عمقی رد می‌کند، path traversal را مسدود می‌کند (از جمله نسخه‌های percent-encoded و Windows-style)، فقط inboundهای `tun` و `mixed` را می‌پذیرد، `mixed` را به loopback (`127.0.0.1` یا `::1`) محدود می‌کند، `log.output` و تنظیمات remote UI/CORS را حذف می‌کند، مسیرهای محلی Rule-Set را به پوشه دیمن محدود می‌کند (با بررسی خروج از طریق symlink) و پیش از راه‌اندازی هسته `sing-box check` را اجرا می‌کند.
- **secret تصادفی Clash API** — هر نشست یک secret جدید ۲۵۶ بیتی (۳۲ بایتی) با `SecRandomCopyBytes` می‌سازد؛ sanitizer به‌اجبار Clash API را روی `127.0.0.1` با همان secret تنظیم می‌کند.
- **محافظت Kill Switch اختیاری (لنگر `pf`)** — در حالت TUN، Native می‌تواند یک لنگر جداگانهٔ `pf` در macOS (`com.apple/nativevpn.killswitch`) برای محافظت در برابر نشت داده نصب کند. این قواعد LAN، DHCP و نقاط انتهایی تونل را مجاز می‌کنند و لنگر هنگام قطع عادی یا حذف دیمن به‌طور خودکار پاک می‌شود.
- **بازیابی پس از کرش و خواب** — `NetworkRecovery` پیش از تغییر وضعیت شبکه یک نشانگر نشست اتمیک ذخیره می‌کند. پس از کرش یا `SIGKILL`، بازیابی هنگام راه‌اندازی پروکسی‌های سیستمی باقی‌مانده را خاموش، DNSهای قدیمی TUN را پاک و کش DNS را با `dscacheutil` و `mDNSResponder` بازنشانی می‌کند. `NWPathMonitor` و اعلان‌های برق، تغییر شبکه و بیداری سیستم را تشخیص می‌دهند و اتصال‌های کهنه را می‌بندند؛ دیمن هسته را حداکثر سه بار به‌طور خودکار راه‌اندازی مجدد می‌کند و در پایان نشست وضعیت شبکه را بازیابی می‌کند.
- **TUN دوپشته + FakeIP** — رابط TUN هم‌زمان IPv4 و IPv6 و محدوده‌های FakeIP برای هر دو خانواده آدرس را حمل می‌کند تا IPv6 نتواند سیاست را دور بزند. FakeIP راهکار مشکل تفکیک نام از طریق `mDNSResponder` در macOS است: حتی زمانی که macOS نام‌ها را از طریق `mDNSResponder` حل می‌کند، آگاهی از دامنه را برای مسیریابی Per-App حفظ می‌کند؛ استثناهای قابل‌تنظیم RealIP دامنه‌های محلی/captive/STUN را خارج از FakeIP نگه می‌دارند و قوانین Direct برنامه‌ها پیش از قاعدهٔ FakeIP به DNS مستقیم هدایت می‌شوند.
- **محافظت از حافظه** — پیکربندی تولیدشده سرویس `oom-killer` مربوط به sing-box را شامل می‌شود و هسته با `GOMEMLIMIT` و `GOGC` اجرا می‌شود.

## ساخت از کد منبع

پیش‌نیازها:

- macOS 14 یا جدیدتر روی Apple Silicon (`arm64`) یا Intel (`x86_64`)؛
- ابزار Swift 6 (Command Line Tools/SwiftPM کافی است؛ پروژه Xcode استفاده نمی‌شود)؛
- Git و Go 1.26+ (`core/build-sing-box.sh` همچنین `GOTOOLCHAIN=auto` را فعال می‌کند)؛
- هدف پیش‌فرض بیلد هسته و نسخه انتشار Apple Silicon (`darwin/arm64`) است؛ برای Intel مقدار `TARGET_ARCH=x86_64` را تنظیم کنید.

ساخت، آزمون، بسته‌بندی و اجرا:

```bash
# 1. دریافت و ساخت sing-box-lx (به‌طور پیش‌فرض darwin/arm64، امضای ad-hoc)
./core/build-sing-box.sh

# 2. اجرای آزمون‌های VPNCore همراه با اعتبارسنجی sing-box check
swift run VPNCoreTestRunner

# 3. ساخت dist/Native.app و بررسی امضا
./scripts/bundle.sh

# 4. اجرای اپلیکیشن نوار منو
open dist/Native.app
```

اسکریپت `./core/build-sing-box.sh` مخزن `sing-box-lx` (شاخهٔ `lx`) را در `.cache/sing-box-lx` کلون می‌کند، `build/sing-box` را با `CGO_ENABLED=0` می‌سازد، نسخه را در آن ثبت می‌کند و باینری را با امضای ad-hoc امضا می‌کند. برای ساخت نسخهٔ Intel (`x86_64`) اجرا کنید:

```bash
TARGET_ARCH=x86_64 OUTPUT_PATH=build/sing-box-x86_64 ./core/build-sing-box.sh
TARGET_ARCH=x86_64 SING_BOX_BIN=build/sing-box-x86_64 ./scripts/bundle.sh
```

اسکریپت `./scripts/bundle.sh` نسخه‌های release اپلیکیشن، `nativevpnd` و `nativevpn-mcp` را می‌سازد، `sing-box` و اسکریپت‌های دیمن را در `Native.app` جاسازی می‌کند، همهٔ باینری‌های داخلی را امضا می‌کند و سپس `codesign --verify --deep --strict` را اجرا می‌کند.

### اجرای حالت TUN

1. Native را باز کنید، به **Settings** بروید و روی **Install daemon** کلیک کنید. نصب‌کننده `nativevpnd` و `sing-box` را در `/Library/Application Support/NativeVPN/bin` قرار می‌دهد، LaunchDaemon را نصب می‌کند و دسترسی را برای کاربر کنسول فعلی فراهم می‌کند. از خط فرمان می‌توانید اجرا کنید:

   ```bash
   sudo ./scripts/install-daemon.sh dist/Native.app/Contents/Resources
   ```

2. حالت **TUN (LaunchDaemon — full Per-App)** را انتخاب کرده و متصل شوید. برای محافظت در برابر نشت داده، **Kill Switch** را در حالت TUN فعال کنید؛ این گزینه لنگر جداگانهٔ `pf` با نام `com.apple/nativevpn.killswitch` را نصب می‌کند و هنگام قطع عادی یا حذف دیمن آن را پاک می‌کند.
3. در macOS 26 (Darwin 25) و بدون VPN/TUN فعال دیگری، می‌توانید آزمون دستی دوپشته و `process_path` را اجرا کنید:

   ```bash
   sudo ./core/smoke-test-darwin25.sh
   ```

بدون نصب دیمن، حالت **System Proxy** هسته محلی را بدون root اجرا می‌کند، روی `127.0.0.1:2080` گوش می‌دهد و می‌تواند پروکسی سیستمی macOS را فعال یا بازنشانی کند. این حالت مسیریابی بر اساس پروسه ارائه نمی‌دهد.

## نصب نسخه GitHub Releases

### روش ۱: از طریق Homebrew (پیشنهادی — بدون هشدار Gatekeeper)

```bash
brew install --cask obuqwe/tap/native
```

### روش ۲: دانلود مستقیم `.dmg`

1. فایل `.dmg` مناسب مک خود را از بخش [Releases](https://github.com/obuqwe/native-tunnel/releases) دانلود کنید:
   - Apple Silicon (M1–M4): `Native-macos-arm64.dmg`
   - Intel Mac: `Native-macos-x86_64.dmg`
2. فایل `.dmg` را باز کرده و **Native.app** را به پوشه **Applications** بکشید.
3. **اولین اجرا (Gatekeeper):** نسخه‌های منتشرشده با امضای ad-hoc (`codesign --sign -`) امضا می‌شوند و دارای امضای Developer ID یا notarization نیستند؛ بنابراین macOS در اولین اجرا یک هشدار نمایش می‌دهد. از یکی از دو روش زیر اجازه اجرا بدهید:
   - **از طریق تنظیمات سیستم (بدون ترمینال):** یک بار **Native.app** را باز کنید ← روی **Done / OK** کلیک کنید ← به **System Settings ← Privacy & Security** بروید ← به پایین صفحه اسکرول کنید ← کنار *Native* روی **Open Anyway** کلیک کنید.
   - **از طریق ترمینال** (پس از بررسی checksum):

```bash
# اختیاری: بررسی فایل dmg دانلودشده
shasum -a 256 -c --ignore-missing SHA256SUMS.txt

# حذف صفت quarantine و اجرای Native
xattr -cr /Applications/Native.app && open /Applications/Native.app
```

> این مرحله فقط **یک بار** هنگام نصب اولیه لازم است. به‌روزرسانی‌های بعدی از طریق به‌روزرسانی خودکار درون‌برنامه‌ای (با فایل `.zip` و تأیید `SHA256SUMS.txt`) به‌صورت خودکار quarantine را پاک کرده و **Native.app** را دوباره اجرا می‌کنند.

## ساختار پروژه

- `Sources/NativeVPNApp` — کلاینت AppKit/SwiftUI در نوار منو، بسته‌بندی‌شده به‌صورت `Native.app`؛
- `Sources/NativeVPNDaemon` — ناظر با دسترسی root، `NetworkRecovery`، اجرای Kill Switch و متریک‌های حافظه؛
- `Sources/VPNCore` — تجزیه‌کننده‌های اشتراک، ارائه‌دهنده HWID، کامپایلر پیکربندی، `ConfigSanitizer` و کلاینت Clash API؛
- `Sources/SharedIPC` — پروتکل و framing مشترک میان برنامه و دیمن؛
- `Tests/VPNCoreTests` — آزمون‌های اشتراک، HWID، کامپایلر، sanitizer و `sing-box check`؛
- `core/` — اسکریپت ساخت `sing-box-lx`، یادداشت‌های طرح، پیکربندی مرجع و smoke test؛
- `scripts/` — ساخت بسته برای `arm64`/`x86_64`، نصب و حذف دیمن؛
- `.github/workflows/ci-release.yml` — CI، آزمون‌ها، بررسی بسته‌های هر دو معماری و انتشار GitHub Release بر اساس تگ‌ها.

## سلب مسئولیت

Native یک کلاینت متن‌باز همه‌منظوره برای مسیریابی و تونل‌زنی شبکه در macOS است. این پروژه هیچ سرور VPN یا سرویس پروکسی تجاری را ارائه، همراه، اداره یا تبلیغ نمی‌کند. مسئولیت تنظیم سرورهای شبکه و رعایت قوانین و مقررات محلی صرفاً بر عهده کاربر است.

## مجوز

کد منبع اصلی Native تحت [مجوز MIT](LICENSE) منتشر می‌شود. اجزای شخص ثالث، از جمله `sing-box-lx`، Yams، `sing-geosite` و `sing-geoip`، تحت مجوزهای مربوط به خود هستند که در [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md) توضیح داده شده‌اند.
