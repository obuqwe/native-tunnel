import Foundation
import VPNCore

enum L10n {
    private struct Translation: Sendable {
        let en: String
        let ru: String
        let zhHans: String
        let fa: String
    }

    private static let translations: [String: Translation] = [
        // MARK: Common
        "common.cancel": Translation(
            en: "Cancel",
            ru: "Отмена",
            zhHans: "取消",
            fa: "انصراف"
        ),
        "common.add": Translation(
            en: "Add",
            ru: "Добавить",
            zhHans: "添加",
            fa: "افزودن"
        ),
        "common.save": Translation(
            en: "Save",
            ru: "Сохранить",
            zhHans: "保存",
            fa: "ذخیره"
        ),
        "common.close": Translation(
            en: "Close",
            ru: "Закрыть",
            zhHans: "关闭",
            fa: "بستن"
        ),
        "common.copy": Translation(
            en: "Copy",
            ru: "Копировать",
            zhHans: "复制",
            fa: "کپی"
        ),
        "common.copied": Translation(
            en: "Copied",
            ru: "Скопировано",
            zhHans: "已复制",
            fa: "کپی شد"
        ),
        "common.undo": Translation(
            en: "Undo",
            ru: "Отменить",
            zhHans: "撤销",
            fa: "واگرد"
        ),
        "common.edit": Translation(
            en: "Edit",
            ru: "Редактировать",
            zhHans: "编辑",
            fa: "ویرایش"
        ),
        "common.delete": Translation(
            en: "Delete",
            ru: "Удалить",
            zhHans: "删除",
            fa: "حذف"
        ),
        "common.route": Translation(
            en: "Route",
            ru: "Маршрут",
            zhHans: "路由",
            fa: "مسیر"
        ),
        "common.hide": Translation(
            en: "Hide",
            ru: "Скрыть",
            zhHans: "隐藏",
            fa: "پنهان کردن"
        ),
        "common.enabled": Translation(
            en: "Enabled",
            ru: "Включено",
            zhHans: "已启用",
            fa: "فعال"
        ),
        "common.unit.mb": Translation(
            en: "%@ MB",
            ru: "%@ МБ",
            zhHans: "%@ MB",
            fa: "%@ مگابایت"
        ),
        "common.unit.ms": Translation(
            en: "%@ ms",
            ru: "%@ мс",
            zhHans: "%@ 毫秒",
            fa: "%@ میلی‌ثانیه"
        ),

        // MARK: Window, Tabs & Menus
        "window.app_name": Translation(
            en: "Native",
            ru: "Native",
            zhHans: "Native",
            fa: "Native"
        ),
        "window.title_format": Translation(
            en: "Native — %@",
            ru: "Native — %@",
            zhHans: "Native — %@",
            fa: "Native — %@"
        ),
        "discovery.process_fallback": Translation(
            en: "Process",
            ru: "Процесс",
            zhHans: "进程",
            fa: "فرایند"
        ),
        "tab.subscriptions": Translation(
            en: "Subscriptions",
            ru: "Подписки",
            zhHans: "订阅",
            fa: "اشتراک‌ها"
        ),
        "tab.apps": Translation(
            en: "Apps",
            ru: "Приложения",
            zhHans: "应用",
            fa: "برنامه‌ها"
        ),
        "tab.rules": Translation(
            en: "Rules",
            ru: "Правила",
            zhHans: "规则",
            fa: "قوانین"
        ),
        "tab.connections": Translation(
            en: "Connections",
            ru: "Соединения",
            zhHans: "连接",
            fa: "اتصال‌ها"
        ),
        "tab.settings": Translation(
            en: "Settings",
            ru: "Настройки",
            zhHans: "设置",
            fa: "تنظیمات"
        ),
        "menu.about": Translation(
            en: "About Native",
            ru: "О Native",
            zhHans: "关于 Native",
            fa: "دربارهٔ Native"
        ),
        "menu.hide": Translation(
            en: "Hide Native",
            ru: "Скрыть Native",
            zhHans: "隐藏 Native",
            fa: "پنهان کردن Native"
        ),
        "menu.quit": Translation(
            en: "Quit Native",
            ru: "Выйти из Native",
            zhHans: "退出 Native",
            fa: "خروج از Native"
        ),
        "menu.edit": Translation(
            en: "Edit",
            ru: "Правка",
            zhHans: "编辑",
            fa: "ویرایش"
        ),
        "menu.undo": Translation(
            en: "Undo",
            ru: "Отменить",
            zhHans: "撤销",
            fa: "واگرد"
        ),
        "menu.redo": Translation(
            en: "Redo",
            ru: "Повторить",
            zhHans: "重做",
            fa: "ازنو"
        ),
        "menu.cut": Translation(
            en: "Cut",
            ru: "Вырезать",
            zhHans: "剪切",
            fa: "برش"
        ),
        "menu.copy": Translation(
            en: "Copy",
            ru: "Копировать",
            zhHans: "复制",
            fa: "کپی"
        ),
        "menu.paste": Translation(
            en: "Paste",
            ru: "Вставить",
            zhHans: "粘贴",
            fa: "چسباندن"
        ),
        "menu.select_all": Translation(
            en: "Select All",
            ru: "Выбрать всё",
            zhHans: "全选",
            fa: "انتخاب همه"
        ),
        "menu.window": Translation(
            en: "Window",
            ru: "Окно",
            zhHans: "窗口",
            fa: "پنجره"
        ),
        "menu.view": Translation(
            en: "View",
            ru: "Вид",
            zhHans: "显示",
            fa: "نما"
        ),
        "menu.toggle_connection": Translation(
            en: "Connect / Disconnect",
            ru: "Подключить / Отключить",
            zhHans: "连接 / 断开",
            fa: "اتصال / قطع اتصال"
        ),
        "subscriptions.delete_confirm.title": Translation(
            en: "Delete subscription “%@”?",
            ru: "Удалить подписку «%@»?",
            zhHans: "删除订阅“%@”？",
            fa: "اشتراک «%@» حذف شود؟"
        ),
        "subscriptions.delete_confirm.message": Translation(
            en: "All servers from this subscription will be removed. Routing rules pointing to it will fall back to default.",
            ru: "Все серверы этой подписки будут удалены. Правила, ссылающиеся на неё, перейдут на маршрут по умолчанию.",
            zhHans: "此订阅中的所有服务器将被移除，指向它的路由规则将回退到默认路由。",
            fa: "تمام سرورهای این اشتراک حذف می‌شوند و قوانین مرتبط به مسیر پیش‌فرض برمی‌گردند."
        ),
        "subscriptions.delete_confirm.action": Translation(
            en: "Delete subscription",
            ru: "Удалить подписку",
            zhHans: "删除订阅",
            fa: "حذف اشتراک"
        ),
        "apps.more_options": Translation(
            en: "More…",
            ru: "Ещё…",
            zhHans: "更多…",
            fa: "بیشتر…"
        ),
        "apps.picker.added": Translation(
            en: "Added",
            ru: "Добавлено",
            zhHans: "已添加",
            fa: "اضافه شده"
        ),
        "connections.paused_banner": Translation(
            en: "Live updates paused — table shows a snapshot.",
            ru: "Обновление приостановлено — в таблице показан снимок соединений.",
            zhHans: "实时刷新已暂停 — 表格显示当前快照。",
            fa: "به‌روزرسانی زنده متوقف شده است — جدول یک تصویر ثابت را نشان می‌دهد."
        ),
        "connections.filter_empty": Translation(
            en: "No connections match this filter.",
            ru: "Нет соединений по этому фильтру.",
            zhHans: "没有匹配此筛选条件的连接。",
            fa: "هیچ اتصالی با این فیلتر مطابقت ندارد."
        ),
        "connections.context.copy_host": Translation(
            en: "Copy host",
            ru: "Копировать хост",
            zhHans: "复制主机",
            fa: "کپی میزبان"
        ),
        "connections.context.copy_process_path": Translation(
            en: "Copy process path",
            ru: "Копировать путь процесса",
            zhHans: "复制进程路径",
            fa: "کپی مسیر پردازش"
        ),
        "settings.tunnel.uninstall_confirm.title": Translation(
            en: "Uninstall privileged TUN daemon?",
            ru: "Удалить системную службу TUN?",
            zhHans: "卸载特权 TUN 后台服务？",
            fa: "سرویس سیستمی TUN حذف شود؟"
        ),
        "settings.tunnel.uninstall_confirm.message": Translation(
            en: "TUN mode and per-app routing will stop working until the daemon is installed again. System Proxy mode remains available.",
            ru: "Режим TUN и маршрутизация приложений перестанут работать до повторной установки службы. Режим System Proxy останется доступным.",
            zhHans: "在重新安装服务前，TUN 模式与按应用分流将不可用。系统代理模式仍可使用。",
            fa: "تا زمان نصب مجدد سرویس، حالت TUN و مسیریابی برنامه‌ها کار نخواهند کرد. حالت پروکسی سیستم همچنان در دسترس است."
        ),
        "status.undo_deleted": Translation(
            en: "Deleted “%@”",
            ru: "Удалено: «%@»",
            zhHans: "已删除“%@”",
            fa: "«%@» حذف شد"
        ),
        "status.undo_restored": Translation(
            en: "Restored",
            ru: "Восстановлено",
            zhHans: "已恢复",
            fa: "بازیابی شد"
        ),
        "menu.close_window": Translation(
            en: "Close",
            ru: "Закрыть",
            zhHans: "关闭",
            fa: "بستن"
        ),
        "menu.minimize": Translation(
            en: "Minimize",
            ru: "Свернуть",
            zhHans: "最小化",
            fa: "کوچک‌کردن"
        ),
        "menu.zoom": Translation(
            en: "Zoom",
            ru: "Развернуть",
            zhHans: "缩放",
            fa: "بزرگ‌نمایی"
        ),

        // MARK: Status Bar
        "statusbar.ram_line": Translation(
            en: "UI: %1$@ | Core: %2$@",
            ru: "Интерфейс: %1$@ | Ядро: %2$@",
            zhHans: "界面：%1$@ | 核心：%2$@",
            fa: "رابط: %1$@ | هسته: %2$@"
        ),
        "statusbar.status_line": Translation(
            en: "%1$@ • %2$@",
            ru: "%1$@ • %2$@",
            zhHans: "%1$@ • %2$@",
            fa: "%1$@ • %2$@"
        ),
        "statusbar.mode": Translation(
            en: "Mode: %@",
            ru: "Режим: %@",
            zhHans: "模式：%@",
            fa: "حالت: %@"
        ),
        "statusbar.connect": Translation(
            en: "Connect",
            ru: "Подключить",
            zhHans: "连接",
            fa: "اتصال"
        ),
        "statusbar.disconnect": Translation(
            en: "Disconnect",
            ru: "Отключить",
            zhHans: "断开连接",
            fa: "قطع اتصال"
        ),
        "statusbar.routing_mode": Translation(
            en: "Routing mode",
            ru: "Режим маршрутизации",
            zhHans: "路由模式",
            fa: "حالت مسیریابی"
        ),
        "statusbar.no_subscriptions": Translation(
            en: "No enabled subscriptions",
            ru: "Нет включённых подписок",
            zhHans: "没有已启用的订阅",
            fa: "هیچ اشتراک فعالی وجود ندارد"
        ),
        "statusbar.auto_fastest": Translation(
            en: "Auto (fastest)",
            ru: "Авто (быстрейший)",
            zhHans: "自动（最快）",
            fa: "خودکار (سریع‌ترین)"
        ),
        "statusbar.open": Translation(
            en: "Open Native…",
            ru: "Открыть Native…",
            zhHans: "打开 Native…",
            fa: "باز کردن Native…"
        ),
        "statusbar.quit": Translation(
            en: "Quit Native",
            ru: "Выйти из Native",
            zhHans: "退出 Native",
            fa: "خروج از Native"
        ),
        "statusbar.tooltip": Translation(
            en: "%1$@ • UI: %2$@ | Core: %3$@",
            ru: "%1$@ • Интерфейс: %2$@ | Ядро: %3$@",
            zhHans: "%1$@ • 界面：%2$@ | 核心：%3$@",
            fa: "%1$@ • رابط: %2$@ | هسته: %3$@"
        ),
        "statusbar.update_available": Translation(
            en: "Update available: v%@",
            ru: "Доступно обновление: v%@",
            zhHans: "有可用更新：v%@",
            fa: "به‌روزرسانی در دسترس است: v%@"
        ),

        // MARK: Connection Status & Header
        "connection.state.disconnected": Translation(
            en: "Disconnected",
            ru: "Отключено",
            zhHans: "已断开",
            fa: "قطع‌شده"
        ),
        "connection.state.connecting": Translation(
            en: "Connecting…",
            ru: "Подключение…",
            zhHans: "正在连接…",
            fa: "در حال اتصال…"
        ),
        "connection.state.connected": Translation(
            en: "Connected",
            ru: "Подключено",
            zhHans: "已连接",
            fa: "متصل"
        ),
        "connection.state.disconnecting": Translation(
            en: "Disconnecting…",
            ru: "Отключение…",
            zhHans: "正在断开…",
            fa: "در حال قطع اتصال…"
        ),
        "connection.state.failed": Translation(
            en: "Connection failed",
            ru: "Ошибка подключения",
            zhHans: "连接失败",
            fa: "خطا در اتصال"
        ),
        "connection.server_unreachable": Translation(
            en: "Server is not responding",
            ru: "Сервер не отвечает",
            zhHans: "服务器无响应",
            fa: "سرور پاسخ نمی‌دهد"
        ),
        "connection.switch_best_server": Translation(
            en: "Switch to best",
            ru: "Переключить на лучший",
            zhHans: "切换到最佳",
            fa: "تغییر به بهترین"
        ),
        "header.mode.tun": Translation(
            en: "TUN",
            ru: "TUN",
            zhHans: "TUN",
            fa: "TUN"
        ),
        "header.mode.system_proxy": Translation(
            en: "System Proxy",
            ru: "System Proxy",
            zhHans: "系统代理",
            fa: "پروکسی سیستم"
        ),
        "header.summary": Translation(
            en: "%1$@ • %2$@ • UI %3$@ | Core %4$@",
            ru: "%1$@ • %2$@ • Интерфейс %3$@ | Ядро %4$@",
            zhHans: "%1$@ • %2$@ • 界面 %3$@ | 核心 %4$@",
            fa: "%1$@ • %2$@ • رابط %3$@ | هسته %4$@"
        ),
        "header.daemon_banner": Translation(
            en: "TUN (Per-App) requires installing the nativevpnd daemon once, or use System Proxy without root.",
            ru: "Для режима TUN (Per-App) нужно один раз установить демон nativevpnd, либо используйте System Proxy без root.",
            zhHans: "TUN（Per-App）模式需要先安装一次 nativevpnd 守护进程，或使用无需 root 的系统代理。",
            fa: "حالت TUN (Per-App) به نصب یک‌بارهٔ دیمن nativevpnd نیاز دارد، یا از پروکسی سیستم بدون root استفاده کنید."
        ),
        "header.install_daemon": Translation(
            en: "Install daemon",
            ru: "Установить демон",
            zhHans: "安装守护进程",
            fa: "نصب دیمن"
        ),
        "header.use_system_proxy": Translation(
            en: "Use System Proxy",
            ru: "Использовать System Proxy",
            zhHans: "使用系统代理",
            fa: "استفاده از پروکسی سیستم"
        ),

        // MARK: Modes & Enumerations
        "routing.rule": Translation(
            en: "By rules",
            ru: "По правилам",
            zhHans: "按规则",
            fa: "طبق قوانین"
        ),
        "routing.appOnly": Translation(
            en: "Selected apps only",
            ru: "Только выбранные приложения",
            zhHans: "仅所选应用",
            fa: "فقط برنامه‌های انتخاب‌شده"
        ),
        "routing.global": Translation(
            en: "All traffic",
            ru: "Весь трафик",
            zhHans: "全部流量",
            fa: "همهٔ ترافیک"
        ),
        "tunnel.tun": Translation(
            en: "TUN (LaunchDaemon — full Per-App)",
            ru: "TUN (LaunchDaemon — полный Per-App)",
            zhHans: "TUN（LaunchDaemon — 完整 Per-App）",
            fa: "TUN (LaunchDaemon — Per-App کامل)"
        ),
        "tunnel.systemProxy": Translation(
            en: "System Proxy (no root)",
            ru: "System Proxy (без root)",
            zhHans: "系统代理（无需 root）",
            fa: "پروکسی سیستم (بدون root)"
        ),
        "hwid.stableHMAC": Translation(
            en: "Stable HMAC",
            ru: "Стабильный HMAC",
            zhHans: "稳定 HMAC",
            fa: "HMAC پایدار"
        ),
        "hwid.perDomainHMAC": Translation(
            en: "Per domain",
            ru: "На домен",
            zhHans: "按域名",
            fa: "به‌ازای هر دامنه"
        ),
        "hwid.rawPlatformUUID": Translation(
            en: "Raw IOPlatformUUID",
            ru: "Сырой IOPlatformUUID",
            zhHans: "原始 IOPlatformUUID",
            fa: "IOPlatformUUID خام"
        ),
        "hwid.custom": Translation(
            en: "Custom",
            ru: "Кастомный",
            zhHans: "自定义",
            fa: "سفارشی"
        ),
        "hwid.disabled": Translation(
            en: "Disabled",
            ru: "Отключён",
            zhHans: "已禁用",
            fa: "غیرفعال"
        ),
        "ua.custom": Translation(
            en: "Custom",
            ru: "Другой (custom)",
            zhHans: "自定义",
            fa: "سفارشی"
        ),
        "hostmatch.domain": Translation(
            en: "Domain",
            ru: "Домен",
            zhHans: "域名",
            fa: "دامنه"
        ),
        "hostmatch.domainSuffix": Translation(
            en: "Domain suffix",
            ru: "Суффикс домена",
            zhHans: "域名后缀",
            fa: "پسوند دامنه"
        ),
        "hostmatch.domainKeyword": Translation(
            en: "Keyword",
            ru: "Ключевое слово",
            zhHans: "关键词",
            fa: "کلیدواژه"
        ),
        "hostmatch.domainRegex": Translation(
            en: "Domain regex",
            ru: "Regex домена",
            zhHans: "域名正则",
            fa: "عبارت باقاعدهٔ دامنه"
        ),
        "hostmatch.ipCIDR": Translation(
            en: "IP CIDR",
            ru: "IP CIDR",
            zhHans: "IP CIDR",
            fa: "IP CIDR"
        ),
        "hostmatch.port": Translation(
            en: "Port",
            ru: "Порт",
            zhHans: "端口",
            fa: "پورت"
        ),
        "hostmatch.ruleSet": Translation(
            en: "Rule-Set",
            ru: "Rule-Set",
            zhHans: "规则集",
            fa: "مجموعه‌قوانین"
        ),
        "appmatch.bundle": Translation(
            en: ".app: %@",
            ru: ".app: %@",
            zhHans: "应用包：%@",
            fa: "بستهٔ .app: %@"
        ),
        "appmatch.exactPath": Translation(
            en: "Binary: %@",
            ru: "Бинарник: %@",
            zhHans: "可执行文件：%@",
            fa: "فایل اجرایی: %@"
        ),
        "appmatch.processName": Translation(
            en: "Process: %@",
            ru: "Процесс: %@",
            zhHans: "进程：%@",
            fa: "فرایند: %@"
        ),
        "appmatch.systemPreset": Translation(
            en: "System preset: %@",
            ru: "Системный пресет: %@",
            zhHans: "系统预设：%@",
            fa: "پیش‌تنظیم سیستم: %@"
        ),

        // MARK: System App Presets
        "preset.safari.name": Translation(
            en: "Safari / WebKit (all WKWebView)",
            ru: "Safari / WebKit (все WKWebView)",
            zhHans: "Safari / WebKit（所有 WKWebView）",
            fa: "Safari / WebKit (همهٔ WKWebView)"
        ),
        "preset.safari.warning": Translation(
            en: "macOS routes Safari and all WKWebView apps through the shared com.apple.WebKit.Networking process.",
            ru: "macOS направляет сетевой трафик Safari и всех WKWebView-приложений через общий процесс com.apple.WebKit.Networking.",
            zhHans: "macOS 会通过共享的 com.apple.WebKit.Networking 进程路由 Safari 和所有 WKWebView 应用。",
            fa: "macOS ترافیک Safari و همهٔ برنامه‌های WKWebView را از فرایند مشترک com.apple.WebKit.Networking عبور می‌دهد."
        ),
        "preset.urlsession.name": Translation(
            en: "URLSession Background (nsurlsessiond)",
            ru: "URLSession Background (nsurlsessiond)",
            zhHans: "URLSession 后台（nsurlsessiond）",
            fa: "پس‌زمینهٔ URLSession (nsurlsessiond)"
        ),
        "preset.urlsession.warning": Translation(
            en: "Background downloads from system and third-party apps go through the shared nsurlsessiond.",
            ru: "Фоновые загрузки системных и сторонних приложений идут через общий nsurlsessiond.",
            zhHans: "系统和第三方应用的后台下载都会经过共享的 nsurlsessiond。",
            fa: "دانلودهای پس‌زمینهٔ برنامه‌های سیستمی و شخص ثالث از nsurlsessiond مشترک عبور می‌کنند."
        ),
        "preset.icloud.name": Translation(
            en: "iCloud (cloudd / bird)",
            ru: "iCloud (cloudd / bird)",
            zhHans: "iCloud（cloudd / bird）",
            fa: "iCloud (cloudd / bird)"
        ),
        "preset.icloud.warning": Translation(
            en: "Shared iCloud synchronization system daemons.",
            ru: "Общие системные демоны синхронизации iCloud.",
            zhHans: "共享的 iCloud 同步系统守护进程。",
            fa: "دیمن‌های سیستمی مشترک همگام‌سازی iCloud."
        ),
        "preset.appstore.name": Translation(
            en: "App Store (storedownloadd)",
            ru: "App Store (storedownloadd)",
            zhHans: "App Store（storedownloadd）",
            fa: "App Store (storedownloadd)"
        ),
        "preset.appstore.warning": Translation(
            en: "App Store system download daemons.",
            ru: "Системные демоны загрузок App Store.",
            zhHans: "App Store 系统下载守护进程。",
            fa: "دیمن‌های سیستمی دانلود App Store."
        ),

        // MARK: Built-in Rule-Sets & Language
        "ruleset.geosite-ru": Translation(
            en: "Russian domains (geosite-ru)",
            ru: "Российские домены (geosite-ru)",
            zhHans: "俄罗斯域名（geosite-ru）",
            fa: "دامنه‌های روسیه (geosite-ru)"
        ),
        "ruleset.geoip-ru": Translation(
            en: "Russian IPs (geoip-ru)",
            ru: "Российские IP (geoip-ru)",
            zhHans: "俄罗斯 IP（geoip-ru）",
            fa: "نشانی‌های IP روسیه (geoip-ru)"
        ),
        "ruleset.geosite-cn": Translation(
            en: "Chinese domains (geosite-cn)",
            ru: "Китайские домены (geosite-cn)",
            zhHans: "中国域名（geosite-cn）",
            fa: "دامنه‌های چین (geosite-cn)"
        ),
        "ruleset.geoip-cn": Translation(
            en: "Chinese IPs (geoip-cn)",
            ru: "Китайские IP (geoip-cn)",
            zhHans: "中国 IP（geoip-cn）",
            fa: "نشانی‌های IP چین (geoip-cn)"
        ),
        "ruleset.geosite-ir": Translation(
            en: "Iranian domains (geosite-ir)",
            ru: "Иранские домены (geosite-ir)",
            zhHans: "伊朗域名（geosite-ir）",
            fa: "دامنه‌های ایران (geosite-ir)"
        ),
        "ruleset.geoip-ir": Translation(
            en: "Iranian IPs (geoip-ir)",
            ru: "Иранские IP (geoip-ir)",
            zhHans: "伊朗 IP（geoip-ir）",
            fa: "نشانی‌های IP ایران (geoip-ir)"
        ),
        "ruleset.geosite-ads": Translation(
            en: "Ads & trackers (geosite-ads)",
            ru: "Реклама и трекеры (geosite-ads)",
            zhHans: "广告与跟踪器（geosite-ads）",
            fa: "تبلیغات و ردیاب‌ها (geosite-ads)"
        ),
        "ruleset.geosite-openai": Translation(
            en: "OpenAI / ChatGPT",
            ru: "OpenAI / ChatGPT",
            zhHans: "OpenAI / ChatGPT",
            fa: "OpenAI / ChatGPT"
        ),
        "ruleset.geosite-ai": Translation(
            en: "AI Services (OpenAI, Claude, Gemini)",
            ru: "Сервисы ИИ (OpenAI, Claude, Gemini)",
            zhHans: "AI 服务（OpenAI、Claude、Gemini）",
            fa: "سرویس‌های هوش مصنوعی (OpenAI، Claude، Gemini)"
        ),
        "ruleset.geosite-apple": Translation(
            en: "Apple Services (iCloud, App Store, Apple ID)",
            ru: "Сервисы Apple (iCloud, App Store, Apple ID)",
            zhHans: "Apple 服务（iCloud、App Store、Apple ID）",
            fa: "سرویس‌های Apple (iCloud، App Store، Apple ID)"
        ),
        "ruleset.geosite-telegram": Translation(
            en: "Telegram",
            ru: "Telegram",
            zhHans: "Telegram",
            fa: "تلگرام"
        ),
        "ruleset.roscomvpn-direct": Translation(
            en: "RoscomVPN: Direct IPs (RU)",
            ru: "RoscomVPN: Прямые IP (РФ)",
            zhHans: "RoscomVPN：俄罗斯直连 IP",
            fa: "RoscomVPN: آی‌پی‌های مستقیم روسیه"
        ),
        "ruleset.roscomvpn-ru": Translation(
            en: "RoscomVPN: Russian domains",
            ru: "RoscomVPN: Российские домены",
            zhHans: "RoscomVPN：俄罗斯域名",
            fa: "RoscomVPN: دامنه‌های روسیه"
        ),
        "ruleset.roscomvpn-geoblock-ru": Translation(
            en: "RoscomVPN: Geoblocked in RU (VPN)",
            ru: "RoscomVPN: Заблокированные в РФ (VPN)",
            zhHans: "RoscomVPN：俄罗斯受限服务（VPN）",
            fa: "RoscomVPN: سرویس‌های محدودشده در روسیه (VPN)"
        ),
        "ruleset.roscomvpn-whitelist-ip": Translation(
            en: "RoscomVPN: Whitelist IPs (RU)",
            ru: "RoscomVPN: Белый список IP (РФ)",
            zhHans: "RoscomVPN：俄罗斯白名单 IP",
            fa: "RoscomVPN: آی‌پی‌های لیست سفید روسیه"
        ),
        "ruleset.roscomvpn-whitelist": Translation(
            en: "RoscomVPN: Whitelist domains (RU)",
            ru: "RoscomVPN: Белый список доменов (РФ)",
            zhHans: "RoscomVPN：俄罗斯白名单域名",
            fa: "RoscomVPN: دامنه‌های لیست سفید روسیه"
        ),
        "ruleset.roscomvpn-torrent": Translation(
            en: "RoscomVPN: Torrent (Direct)",
            ru: "RoscomVPN: Торренты (Direct)",
            zhHans: "RoscomVPN：Torrent（直连）",
            fa: "RoscomVPN: تورنت (مستقیم)"
        ),
        "ruleset.roscomvpn-push": Translation(
            en: "RoscomVPN: Push notifications (Direct)",
            ru: "RoscomVPN: Push-уведомления (Direct)",
            zhHans: "RoscomVPN：推送通知（直连）",
            fa: "RoscomVPN: اعلان‌های پوش (مستقیم)"
        ),
        "ruleset.roscomvpn-ads": Translation(
            en: "RoscomVPN: Ads & trackers (Block)",
            ru: "RoscomVPN: Реклама и трекеры (Block)",
            zhHans: "RoscomVPN：广告与追踪器（阻止）",
            fa: "RoscomVPN: تبلیغات و ردیاب‌ها (مسدود)"
        ),
        "ruleset.roscomvpn-youtube": Translation(
            en: "RoscomVPN: YouTube",
            ru: "RoscomVPN: YouTube",
            zhHans: "RoscomVPN：YouTube",
            fa: "RoscomVPN: یوتیوب"
        ),
        "ruleset.roscomvpn-twitch": Translation(
            en: "RoscomVPN: Twitch",
            ru: "RoscomVPN: Twitch",
            zhHans: "RoscomVPN：Twitch",
            fa: "RoscomVPN: توییچ"
        ),
        "ruleset.roscomvpn-github": Translation(
            en: "RoscomVPN: GitHub",
            ru: "RoscomVPN: GitHub",
            zhHans: "RoscomVPN：GitHub",
            fa: "RoscomVPN: گیت‌هاب"
        ),
        "ruleset.roscomvpn-steam": Translation(
            en: "RoscomVPN: Steam",
            ru: "RoscomVPN: Steam",
            zhHans: "RoscomVPN：Steam",
            fa: "RoscomVPN: استیم"
        ),
        "rules.presets_menu": Translation(
            en: "Presets",
            ru: "Пресеты",
            zhHans: "预设",
            fa: "پیش‌تنظیم‌ها"
        ),
        "rules.presets_menu_help": Translation(
            en: "Apply ready-made routing profiles (RoscomVPN by hydraponique)",
            ru: "Применить готовый профиль маршрутизации (RoscomVPN от hydraponique)",
            zhHans: "应用预设路由配置（hydraponique 的 RoscomVPN）",
            fa: "اعمال پروفایل‌های آماده مسیریابی (RoscomVPN از hydraponique)"
        ),
        "rules.preset.roscomvpn_section": Translation(
            en: "RoscomVPN (github.com/hydraponique)",
            ru: "RoscomVPN (github.com/hydraponique)",
            zhHans: "RoscomVPN (github.com/hydraponique)",
            fa: "RoscomVPN (github.com/hydraponique)"
        ),
        "rules.preset.roscomvpn_default": Translation(
            en: "Standard (RU/BY Direct + VPN + AdBlock)",
            ru: "Стандартный (РФ/РБ Direct + VPN + AdBlock)",
            zhHans: "标准模式（俄/白直连 + VPN + 去广告）",
            fa: "استاندارد (مستقیم RU/BY + VPN + مسدودسازی تبلیغات)"
        ),
        "rules.preset.roscomvpn_whitelist": Translation(
            en: "Whitelist (only RU whitelist Direct, rest VPN)",
            ru: "Белый список (Direct только РФ-белый список, остальное VPN)",
            zhHans: "白名单模式（仅白名单直连，其余走 VPN）",
            fa: "لیست سفید (فقط لیست سفید مستقیم، بقیه VPN)"
        ),
        "status.roscomvpn_preset_applied": Translation(
            en: "Applied RoscomVPN routing profile (%@) — rules by hydraponique",
            ru: "Применён профиль RoscomVPN (%@) — правила от hydraponique",
            zhHans: "已应用 RoscomVPN 路由预设（%@）— 规则来自 hydraponique",
            fa: "پروفایل RoscomVPN (%@) اعمال شد — قوانین از hydraponique"
        ),
        "language.auto": Translation(
            en: "Auto",
            ru: "Авто",
            zhHans: "自动",
            fa: "خودکار"
        ),

        // MARK: Route Picker
        "route.direct": Translation(
            en: "Direct",
            ru: "Напрямую (Direct)",
            zhHans: "直连",
            fa: "مستقیم"
        ),
        "route.block": Translation(
            en: "Block",
            ru: "Блокировать (Block)",
            zhHans: "阻止",
            fa: "مسدود کردن"
        ),
        "route.globalProxy": Translation(
            en: "Global proxy",
            ru: "Глобальный прокси",
            zhHans: "全局代理",
            fa: "پروکسی سراسری"
        ),
        "route.subscription": Translation(
            en: "Subscription “%@”",
            ru: "Подписка «%@»",
            zhHans: "订阅“%@”",
            fa: "اشتراک «%@»"
        ),
        "route.subscriptionAuto": Translation(
            en: "Subscription “%@” — Auto (best)",
            ru: "Подписка «%@» — Авто (лучший)",
            zhHans: "订阅“%@” — 自动（最佳）",
            fa: "اشتراک «%@» — خودکار (بهترین)"
        ),
        "route.subscriptionManual": Translation(
            en: "Subscription “%@” — Manual selection",
            ru: "Подписка «%@» — Ручной выбор",
            zhHans: "订阅“%@” — 手动选择",
            fa: "اشتراک «%@» — انتخاب دستی"
        ),
        "route.fallback": Translation(
            en: "Fall back to Auto if unavailable",
            ru: "Fallback на авто при исчезновении",
            zhHans: "不可用时回退到自动",
            fa: "در صورت در دسترس نبودن، به حالت خودکار برگرد"
        ),

        // MARK: Subscriptions
        "subscriptions.from_clipboard": Translation(
            en: "From clipboard",
            ru: "Из буфера",
            zhHans: "从剪贴板",
            fa: "از کلیپ‌بورد"
        ),
        "subscriptions.import_file": Translation(
            en: "Import from file",
            ru: "Импорт из файла",
            zhHans: "从文件导入",
            fa: "واردکردن از فایل"
        ),
        "subscriptions.refresh_all": Translation(
            en: "Refresh all",
            ru: "Обновить все",
            zhHans: "全部刷新",
            fa: "به‌روزرسانی همه"
        ),
        "subscriptions.add_url": Translation(
            en: "Add URL",
            ru: "Добавить URL",
            zhHans: "添加 URL",
            fa: "افزودن URL"
        ),
        "subscriptions.add_by_url": Translation(
            en: "Add by URL…",
            ru: "Добавить по URL…",
            zhHans: "通过 URL 添加…",
            fa: "افزودن با URL…"
        ),
        "subscriptions.add_menu_help": Translation(
            en: "Add or import subscription",
            ru: "Добавить или импортировать подписку",
            zhHans: "添加或导入订阅",
            fa: "افزودن یا واردکردن اشتراک"
        ),
        "subscriptions.add_url_sheet.title": Translation(
            en: "Add subscription by URL",
            ru: "Добавить подписку по URL",
            zhHans: "通过 URL 添加订阅",
            fa: "افزودن اشتراک با URL"
        ),
        "subscriptions.url_placeholder": Translation(
            en: "https://provider.example/subscription",
            ru: "https://provider.example/subscription",
            zhHans: "https://provider.example/subscription",
            fa: "https://provider.example/subscription"
        ),
        "subscriptions.empty_title": Translation(
            en: "No subscriptions yet",
            ru: "Подписок пока нет",
            zhHans: "暂无订阅",
            fa: "هنوز اشتراکی وجود ندارد"
        ),
        "subscriptions.empty_description": Translation(
            en: "Add a subscription URL, paste a URI, Base64, Clash, or sing-box config from the clipboard, or import a .conf file.",
            ru: "Добавьте URL подписки, вставьте URI/Base64/Clash/sing-box из буфера или импортируйте .conf.",
            zhHans: "添加订阅 URL，从剪贴板粘贴 URI、Base64、Clash 或 sing-box 配置，或导入 .conf 文件。",
            fa: "یک URL اشتراک اضافه کنید، پیکربندی URI، Base64، Clash یا sing-box را از کلیپ‌بورد بچسبانید، یا فایل .conf را وارد کنید."
        ),
        "subscriptions.enable_help": Translation(
            en: "Enable subscription",
            ru: "Включить подписку",
            zhHans: "启用订阅",
            fa: "فعال‌کردن اشتراک"
        ),
        "subscriptions.name_placeholder": Translation(
            en: "Subscription name",
            ru: "Название подписки",
            zhHans: "订阅名称",
            fa: "نام اشتراک"
        ),
        "subscriptions.local_badge": Translation(
            en: "Local",
            ru: "локальная",
            zhHans: "本地",
            fa: "محلی"
        ),
        "subscriptions.delete_help": Translation(
            en: "Delete subscription",
            ru: "Удалить подписку",
            zhHans: "删除订阅",
            fa: "حذف اشتراک"
        ),
        "subscriptions.servers_disclosure": Translation(
            en: "Servers (%@)",
            ru: "Серверы (%@)",
            zhHans: "服务器（%@）",
            fa: "سرورها (%@)"
        ),
        "subscriptions.sort.label": Translation(
            en: "Sort",
            ru: "Сортировка",
            zhHans: "排序",
            fa: "مرتب‌سازی"
        ),
        "sort.original": Translation(
            en: "Original order",
            ru: "Исходный порядок",
            zhHans: "原始顺序",
            fa: "ترتیب اصلی"
        ),
        "sort.pingAsc": Translation(
            en: "By ping",
            ru: "По пингу",
            zhHans: "按延迟",
            fa: "بر اساس پینگ"
        ),
        "sort.nameAsc": Translation(
            en: "Name: A–Z",
            ru: "Имя: A–Z",
            zhHans: "名称：A–Z",
            fa: "نام: A–Z"
        ),
        "sort.nameDesc": Translation(
            en: "Name: Z–A",
            ru: "Имя: Z–A",
            zhHans: "名称：Z–A",
            fa: "نام: Z–A"
        ),
        "sort.proto": Translation(
            en: "Protocol",
            ru: "Протокол",
            zhHans: "协议",
            fa: "پروتکل"
        ),
        "subscriptions.hwid_ua_disclosure": Translation(
            en: "HWID & User-Agent",
            ru: "HWID и User-Agent",
            zhHans: "HWID 与 User-Agent",
            fa: "HWID و User-Agent"
        ),
        "subscriptions.traffic": Translation(
            en: "Traffic: %1$@ / %2$@",
            ru: "Трафик: %1$@ / %2$@",
            zhHans: "流量：%1$@ / %2$@",
            fa: "ترافیک: %1$@ / %2$@"
        ),
        "subscriptions.used": Translation(
            en: "Used: %@",
            ru: "Использовано: %@",
            zhHans: "已使用：%@",
            fa: "مصرف‌شده: %@"
        ),
        "subscriptions.until": Translation(
            en: "Until %@",
            ru: "До %@",
            zhHans: "有效期至 %@",
            fa: "تا %@"
        ),
        "subscriptions.updated": Translation(
            en: "Updated: %@",
            ru: "Обновлено: %@",
            zhHans: "更新时间：%@",
            fa: "به‌روزرسانی: %@"
        ),
        "subscriptions.metadata_pending": Translation(
            en: "Traffic metadata has not been loaded yet",
            ru: "Метаданные трафика ещё не загружены",
            zhHans: "尚未加载流量元数据",
            fa: "فرادادهٔ ترافیک هنوز بارگذاری نشده است"
        ),
        "subscriptions.hwid_not_supported": Translation(
            en: "HWID not supported",
            ru: "HWID не поддерживается",
            zhHans: "不支持 HWID",
            fa: "HWID پشتیبانی نمی‌شود"
        ),
        "subscriptions.hwid_active": Translation(
            en: "HWID active",
            ru: "HWID активен",
            zhHans: "HWID 已激活",
            fa: "HWID فعال است"
        ),
        "subscriptions.hwid_inactive": Translation(
            en: "HWID inactive",
            ru: "HWID не активен",
            zhHans: "HWID 未激活",
            fa: "HWID فعال نیست"
        ),
        "subscriptions.device_limit": Translation(
            en: "Device limit: %@",
            ru: "Лимит устройств: %@",
            zhHans: "设备限制：%@",
            fa: "محدودیت دستگاه‌ها: %@"
        ),
        "subscriptions.device_limit_reached": Translation(
            en: "Device limit reached: increase the limit with your provider or change the HWID mode.",
            ru: "Лимит устройств достигнут: увеличьте лимит у провайдера или измените режим HWID.",
            zhHans: "已达到设备上限：请向服务商提高限额，或更改 HWID 模式。",
            fa: "به محدودیت دستگاه‌ها رسیده‌اید: سقف را نزد ارائه‌دهنده افزایش دهید یا حالت HWID را تغییر دهید."
        ),
        "subscriptions.refresh": Translation(
            en: "Refresh",
            ru: "Обновить",
            zhHans: "刷新",
            fa: "به‌روزرسانی"
        ),
        "subscriptions.ping": Translation(
            en: "Ping",
            ru: "Пинг",
            zhHans: "测速",
            fa: "پینگ"
        ),
        "subscriptions.ping_all": Translation(
            en: "Ping all",
            ru: "Пинг всех",
            zhHans: "全部测速",
            fa: "پینگ همه"
        ),
        "subscriptions.server_selection_note": Translation(
            en: "Server selection is applied live through Clash API while connected.",
            ru: "Выбор сервера применяется на лету через Clash API при активном подключении.",
            zhHans: "连接时，服务器选择会通过 Clash API 实时生效。",
            fa: "انتخاب سرور هنگام اتصال به‌صورت زنده از طریق Clash API اعمال می‌شود."
        ),
        "subscriptions.auto_fastest": Translation(
            en: "Auto (fastest)",
            ru: "Авто (быстрейший)",
            zhHans: "自动（最快）",
            fa: "خودکار (سریع‌ترین)"
        ),
        "subscriptions.no_servers": Translation(
            en: "No servers loaded",
            ru: "Серверы не загружены",
            zhHans: "尚未加载服务器",
            fa: "سروری بارگذاری نشده است"
        ),
        "subscriptions.unavailable": Translation(
            en: "Unavailable",
            ru: "недоступен",
            zhHans: "不可用",
            fa: "در دسترس نیست"
        ),
        "subscriptions.hwid_for": Translation(
            en: "HWID for subscription",
            ru: "HWID для подписки",
            zhHans: "订阅的 HWID",
            fa: "HWID برای اشتراک"
        ),
        "subscriptions.same_as_global": Translation(
            en: "Same as global settings",
            ru: "Как в глобальных настройках",
            zhHans: "与全局设置相同",
            fa: "مانند تنظیمات سراسری"
        ),
        "subscriptions.custom_hwid_placeholder": Translation(
            en: "Custom HWID (10–64 characters: A-Z, a-z, 0-9, =, -)",
            ru: "Кастомный HWID (10–64 символа: A-Z, a-z, 0-9, =, -)",
            zhHans: "自定义 HWID（10–64 个字符：A-Z、a-z、0-9、=、-）",
            fa: "HWID سفارشی (۱۰ تا ۶۴ نویسه: A-Z، a-z، 0-9، =، -)"
        ),
        "subscriptions.custom_hwid_error": Translation(
            en: "Custom HWID must contain 10–64 characters: A-Z, a-z, 0-9, = or -.",
            ru: "Кастомный HWID должен содержать 10–64 символа: A-Z, a-z, 0-9, = или -.",
            zhHans: "自定义 HWID 必须包含 10–64 个字符：A-Z、a-z、0-9、= 或 -。",
            fa: "HWID سفارشی باید ۱۰ تا ۶۴ نویسه داشته باشد: A-Z، a-z، 0-9، = یا -."
        ),
        "subscriptions.current_hwid": Translation(
            en: "Current x-hwid: %@",
            ru: "Текущий x-hwid: %@",
            zhHans: "当前 x-hwid：%@",
            fa: "x-hwid فعلی: %@"
        ),
        "subscriptions.hwid_not_sent": Translation(
            en: "not sent",
            ru: "не отправляется",
            zhHans: "未发送",
            fa: "ارسال نمی‌شود"
        ),
        "subscriptions.user_agent": Translation(
            en: "User-Agent",
            ru: "User-Agent",
            zhHans: "User-Agent",
            fa: "User-Agent"
        ),
        "subscriptions.custom_ua_placeholder": Translation(
            en: "Custom User-Agent",
            ru: "Свой User-Agent",
            zhHans: "自定义 User-Agent",
            fa: "User-Agent سفارشی"
        ),
        "subscriptions.import_default_name": Translation(
            en: "Import",
            ru: "Импорт",
            zhHans: "导入",
            fa: "ورود"
        ),
        "subscriptions.clipboard_name": Translation(
            en: "Clipboard",
            ru: "Буфер обмена",
            zhHans: "剪贴板",
            fa: "کلیپ‌بورد"
        ),
        "subscriptions.source.clipboard": Translation(
            en: "clipboard",
            ru: "буфера обмена",
            zhHans: "剪贴板",
            fa: "کلیپ‌بورد"
        ),
        "subscriptions.source.file": Translation(
            en: "file",
            ru: "файла",
            zhHans: "文件",
            fa: "فایل"
        ),

        // MARK: Apps Routing
        "apps.pick": Translation(
            en: "Pick app",
            ru: "Выбрать приложение",
            zhHans: "选择应用",
            fa: "انتخاب برنامه"
        ),
        "apps.preset": Translation(
            en: "System preset",
            ru: "Системный пресет",
            zhHans: "系统预设",
            fa: "پیش‌تنظیم سیستم"
        ),
        "apps.binary": Translation(
            en: "Binary / CLI",
            ru: "Бинарник / CLI",
            zhHans: "可执行文件 / CLI",
            fa: "فایل اجرایی / CLI"
        ),
        "apps.path": Translation(
            en: "Path / exclusion",
            ru: "Путь / исключение",
            zhHans: "路径 / 排除项",
            fa: "مسیر / استثنا"
        ),
        "apps.empty_title": Translation(
            en: "No per-app rules yet",
            ru: "Per-App правил пока нет",
            zhHans: "暂无按应用规则",
            fa: "هنوز قانونی برای هر برنامه وجود ندارد"
        ),
        "apps.empty_description": Translation(
            en: "Add an app, system preset, or binary and choose its route.",
            ru: "Добавьте приложение, системный пресет или бинарник и выберите для него маршрут.",
            zhHans: "添加应用、系统预设或可执行文件，然后选择其路由。",
            fa: "یک برنامه، پیش‌تنظیم سیستم یا فایل اجرایی اضافه کنید و مسیر آن را انتخاب کنید."
        ),
        "apps.domain_filter_placeholder": Translation(
            en: "Domain filters, comma-separated (optional)",
            ru: "Фильтр доменов через запятую (опционально)",
            zhHans: "域名过滤，以逗号分隔（可选）",
            fa: "فیلتر دامنه‌ها با ویرگول (اختیاری)"
        ),
        "apps.picker.title": Translation(
            en: "Choose an app",
            ru: "Выбор приложения",
            zhHans: "选择应用",
            fa: "انتخاب یک برنامه"
        ),
        "apps.picker.search": Translation(
            en: "Search by name, Bundle ID, or path",
            ru: "Поиск по имени, Bundle ID или пути",
            zhHans: "按名称、Bundle ID 或路径搜索",
            fa: "جستجو بر اساس نام، Bundle ID یا مسیر"
        ),
        "apps.picker.running_only": Translation(
            en: "Running only",
            ru: "Только запущенные",
            zhHans: "仅正在运行",
            fa: "فقط در حال اجرا"
        ),
        "apps.picker.running": Translation(
            en: "running",
            ru: "запущено",
            zhHans: "运行中",
            fa: "در حال اجرا"
        ),
        "apps.picker.found": Translation(
            en: "Found: %@",
            ru: "Найдено: %@",
            zhHans: "已找到：%@",
            fa: "پیداشده: %@"
        ),
        "apps.preset_sheet.title": Translation(
            en: "Application system preset",
            ru: "Системный пресет приложения",
            zhHans: "应用系统预设",
            fa: "پیش‌تنظیم سیستمی برنامه"
        ),
        "apps.preset_sheet.picker": Translation(
            en: "Preset",
            ru: "Пресет",
            zhHans: "预设",
            fa: "پیش‌تنظیم"
        ),
        "apps.preset_sheet.add": Translation(
            en: "Add rule",
            ru: "Добавить правило",
            zhHans: "添加规则",
            fa: "افزودن قانون"
        ),
        "apps.process_sheet.title": Translation(
            en: "Rule by path or process name",
            ru: "Правило по пути или имени процесса",
            zhHans: "按路径或进程名创建规则",
            fa: "قانون بر اساس مسیر یا نام فرایند"
        ),
        "apps.process_sheet.description": Translation(
            en: "Paste a copied binary or .app path (for example, /Users/.../ag_proxy) or a process name (curl). It is added as a VPN exclusion (Direct) by default.",
            ru: "Вставьте скопированный путь к бинарнику или .app (например, /Users/.../ag_proxy) либо имя процесса (curl). По умолчанию добавляется как исключение из VPN (Direct).",
            zhHans: "粘贴已复制的可执行文件或 .app 路径（例如 /Users/.../ag_proxy），或进程名（curl）。默认会作为 VPN 排除项（直连）添加。",
            fa: "مسیر کپی‌شدهٔ فایل اجرایی یا .app (مثلاً /Users/.../ag_proxy) یا نام فرایند (curl) را بچسبانید. به‌طور پیش‌فرض به‌عنوان استثنای VPN (مستقیم) اضافه می‌شود."
        ),
        "apps.process_sheet.placeholder": Translation(
            en: "/path/to/binary or process name",
            ru: "/путь/к/бинарнику или имя процесса",
            zhHans: "/可执行文件路径或进程名",
            fa: "/مسیر/فایل اجرایی یا نام فرایند"
        ),
        "apps.process_sheet.paste": Translation(
            en: "Paste",
            ru: "Вставить",
            zhHans: "粘贴",
            fa: "چسباندن"
        ),
        "apps.process_sheet.route": Translation(
            en: "Route:",
            ru: "Маршрут:",
            zhHans: "路由：",
            fa: "مسیر:"
        ),
        "apps.drop.overlay": Translation(
            en: "Drop a .app or binary to add",
            ru: "Отпустите .app или бинарник, чтобы добавить",
            zhHans: "拖放 .app 或可执行文件以添加",
            fa: "برای افزودن، فایل .app یا فایل اجرایی را رها کنید"
        ),
        "apps.drop.invalid": Translation(
            en: "Drop an .app bundle or executable binary.",
            ru: "Перетащите .app или исполняемый бинарник.",
            zhHans: "请拖放 .app 应用包或可执行二进制文件。",
            fa: "یک بستهٔ .app یا فایل اجرایی را رها کنید."
        ),
        "apps.scan_helpers": Translation(
            en: "Find helpers",
            ru: "Найти хелперы",
            zhHans: "查找辅助进程",
            fa: "یافتن ابزارهای کمکی"
        ),
        "apps.scanning_helpers": Translation(
            en: "Scanning…",
            ru: "Поиск…",
            zhHans: "正在扫描…",
            fa: "در حال جستجو…"
        ),
        "apps.scan_helpers_help": Translation(
            en: "Scan LaunchAgents, helper tools, app data, and child processes",
            ru: "Искать LaunchAgent, хелперы, данные приложения и дочерние процессы",
            zhHans: "扫描 LaunchAgent、辅助工具、应用数据和子进程",
            fa: "جستجوی LaunchAgentها، ابزارهای کمکی، داده‌های برنامه و فرایندهای فرزند"
        ),
        "apps.related.title": Translation(
            en: "Related processes found for %@",
            ru: "Найдены связанные процессы для %@",
            zhHans: "已为 %@ 找到相关进程",
            fa: "فرایندهای مرتبط برای %@ پیدا شدند"
        ),
        "apps.related.description": Translation(
            en: "Select any helpers or background processes that should use the same route as %@.",
            ru: "Выберите хелперы и фоновые процессы, которые должны использовать тот же маршрут, что и %@.",
            zhHans: "选择应与 %@ 使用相同路由的辅助进程或后台进程。",
            fa: "هر ابزار کمکی یا فرایند پس‌زمینه‌ای را که باید از همان مسیر %@ استفاده کند انتخاب کنید."
        ),
        "apps.related.skip": Translation(
            en: "Skip",
            ru: "Пропустить",
            zhHans: "跳过",
            fa: "رد کردن"
        ),
        "apps.related.add_selected": Translation(
            en: "Add selected (%@)",
            ru: "Добавить выбранные (%@)",
            zhHans: "添加所选（%@）",
            fa: "افزودن انتخاب‌شده‌ها (%@)"
        ),
        "apps.related.select_all": Translation(
            en: "Select all",
            ru: "Выбрать все",
            zhHans: "全选",
            fa: "انتخاب همه"
        ),
        "apps.related.clear_selection": Translation(
            en: "Clear selection",
            ru: "Снять выбор",
            zhHans: "清除选择",
            fa: "پاک کردن انتخاب"
        ),
        "apps.related.selected_count": Translation(
            en: "Selected: %@",
            ru: "Выбрано: %@",
            zhHans: "已选择：%@",
            fa: "انتخاب‌شده: %@"
        ),
        "apps.related.source.launchAgent": Translation(
            en: "LaunchAgent",
            ru: "LaunchAgent",
            zhHans: "启动代理",
            fa: "عامل اجرا"
        ),
        "apps.related.source.launchDaemon": Translation(
            en: "LaunchDaemon",
            ru: "LaunchDaemon",
            zhHans: "系统守护进程",
            fa: "دیمن سیستم"
        ),
        "apps.related.source.privilegedHelper": Translation(
            en: "Helper",
            ru: "Хелпер",
            zhHans: "辅助工具",
            fa: "ابزار کمکی"
        ),
        "apps.related.source.appData": Translation(
            en: "App Data",
            ru: "Данные приложения",
            zhHans: "应用数据",
            fa: "داده‌های برنامه"
        ),
        "apps.related.source.runningChild": Translation(
            en: "Child Process",
            ru: "Дочерний процесс",
            zhHans: "子进程",
            fa: "فرایند فرزند"
        ),
        "apps.related.empty": Translation(
            en: "No related processes found for %@",
            ru: "Связанные процессы для %@ не найдены",
            zhHans: "未找到 %@ 的相关进程",
            fa: "هیچ فرایند مرتبطی برای %@ پیدا نشد"
        ),
        "apps.related.all_added": Translation(
            en: "All discovered related processes are already attached to %@",
            ru: "Все найденные связанные процессы уже добавлены к %@",
            zhHans: "%@ 的所有相关进程均已添加",
            fa: "همهٔ فرایندهای مرتبط پیداشده از قبل به %@ متصل شده‌اند"
        ),
        "apps.extra_paths_count": Translation(
            en: "Helpers (%@)",
            ru: "Хелперы (%@)",
            zhHans: "辅助进程（%@）",
            fa: "ابزارهای کمکی (%@)"
        ),
        "apps.remove_extra_path": Translation(
            en: "Remove helper: %@",
            ru: "Удалить хелпер: %@",
            zhHans: "移除辅助进程：%@",
            fa: "حذف ابزار کمکی: %@"
        ),

        // MARK: Rules
        "rules.priority_label": Translation(
            en: "Priority:",
            ru: "Приоритет:",
            zhHans: "优先级：",
            fa: "اولویت:"
        ),
        "rules.priority_description": Translation(
            en: "1. Apps → 2. Rules below (top to bottom) → 3. Remaining traffic:",
            ru: "1. Приложения → 2. Правила ниже (сверху вниз) → 3. Остальной трафик:",
            zhHans: "1. 应用 → 2. 下方规则（从上到下）→ 3. 其余流量：",
            fa: "۱. برنامه‌ها → ۲. قوانین زیر (از بالا به پایین) → ۳. ترافیک باقی‌مانده:"
        ),
        "rules.remaining.picker": Translation(
            en: "Remaining traffic",
            ru: "Остальной трафик",
            zhHans: "其余流量",
            fa: "ترافیک باقی‌مانده"
        ),
        "rules.remaining.help": Translation(
            en: "What to do with traffic that does not match any app or rule",
            ru: "Что делать с трафиком, который не совпал с приложениями и правилами",
            zhHans: "如何处理未匹配任何应用或规则的流量",
            fa: "با ترافیکی که با هیچ برنامه یا قانونی مطابقت ندارد چه شود"
        ),
        "rules.remaining.globalProxy": Translation(
            en: "Global proxy",
            ru: "Глобальный прокси",
            zhHans: "全局代理",
            fa: "پروکسی سراسری"
        ),
        "rules.remaining.direct": Translation(
            en: "Direct",
            ru: "Напрямую",
            zhHans: "直连",
            fa: "مستقیم"
        ),
        "rules.remaining.appOnly": Translation(
            en: "Selected apps only",
            ru: "Только приложения",
            zhHans: "仅所选应用",
            fa: "فقط برنامه‌های انتخاب‌شده"
        ),
        "rules.app_only_warning": Translation(
            en: "Rules below are not applied while “Selected apps only” mode is enabled.",
            ru: "Правила ниже сейчас не применяются: включён режим «Только выбранные приложения».",
            zhHans: "启用“仅所选应用”模式时，下方规则不会生效。",
            fa: "تا زمانی که حالت «فقط برنامه‌های انتخاب‌شده» فعال است، قوانین زیر اعمال نمی‌شوند."
        ),
        "rules.enable_rules": Translation(
            en: "Enable rules",
            ru: "Включить правила",
            zhHans: "启用规则",
            fa: "فعال‌کردن قوانین"
        ),
        "rules.kill_switch_direct_warning": Translation(
            en: "Kill Switch forces all internet traffic through VPN and pauses Direct split-tunnel rules while active.",
            ru: "Kill Switch направляет весь интернет-трафик через VPN и приостанавливает правила Direct (раздельное туннелирование), пока включён.",
            zhHans: "断网保护启用时，所有互联网流量将强制走 VPN，直连分流规则将暂停生效。",
            fa: "تا زمانی که کیل‌سوییچ فعال است، تمام ترافیک اینترنت از VPN عبور می‌کند و قوانین اتصال مستقیم (Direct) موقتاً متوقف می‌شوند."
        ),
        "rules.disable_kill_switch": Translation(
            en: "Disable Kill Switch",
            ru: "Выключить Kill Switch",
            zhHans: "关闭断网保护",
            fa: "غیرفعال‌کردن کیل‌سوییچ"
        ),
        "rules.active_title": Translation(
            en: "Active routing rules",
            ru: "Активные правила маршрутизации",
            zhHans: "活动路由规则",
            fa: "قوانین فعال مسیریابی"
        ),
        "rules.quick_placeholder": Translation(
            en: "Domain or IP (e.g. 2ip.ru, *.openai.com, 1.1.1.1/32)",
            ru: "Домен или IP (напр. 2ip.ru, *.openai.com, 1.1.1.1/32)",
            zhHans: "域名或 IP（例如 2ip.ru、*.openai.com、1.1.1.1/32）",
            fa: "دامنه یا IP (مثلاً 2ip.ru، *.openai.com، 1.1.1.1/32)"
        ),
        "rules.advanced": Translation(
            en: "Advanced…",
            ru: "Расширенное…",
            zhHans: "高级…",
            fa: "پیشرفته…"
        ),
        "rules.advanced_help": Translation(
            en: "Regex, ports, multiple values, and exact match type",
            ru: "Regex, порты, несколько значений и точный тип совпадения",
            zhHans: "正则表达式、端口、多个值以及精确匹配类型",
            fa: "عبارت باقاعده، پورت‌ها، چند مقدار و نوع تطبیق دقیق"
        ),
        "rules.quick_hint": Translation(
            en: "The type is detected automatically: domain → domain suffix, IP/CIDR → IP rule.",
            ru: "Тип определяется автоматически: домен → суффикс домена, IP/CIDR → IP-правило.",
            zhHans: "类型会自动识别：域名 → 域名后缀，IP/CIDR → IP 规则。",
            fa: "نوع به‌طور خودکار تشخیص داده می‌شود: دامنه → پسوند دامنه، IP/CIDR → قانون IP."
        ),
        "rules.empty_title": Translation(
            en: "No rules yet",
            ru: "Правил пока нет",
            zhHans: "暂无规则",
            fa: "هنوز قانونی وجود ندارد"
        ),
        "rules.empty_description": Translation(
            en: "Add a domain or IP using the field above, or drag a Rule-Set here from the library.",
            ru: "Добавьте домен или IP строкой выше либо перетащите сюда Rule-Set из библиотеки.",
            zhHans: "请使用上方输入框添加域名或 IP，或从库中将规则集拖到这里。",
            fa: "دامنه یا IP را با فیلد بالا اضافه کنید، یا یک مجموعه‌قوانین را از کتابخانه به اینجا بکشید."
        ),
        "rules.end_drop": Translation(
            en: "Drag a Rule-Set here to append it",
            ru: "Перетащите Rule-Set сюда, чтобы добавить в конец",
            zhHans: "将规则集拖到这里以添加到末尾",
            fa: "برای افزودن به انتها، مجموعه‌قوانین را به اینجا بکشید"
        ),
        "rules.library_title": Translation(
            en: "Rule-Sets library (.srs)",
            ru: "Библиотека Rule-Sets (.srs)",
            zhHans: "规则集库（.srs）",
            fa: "کتابخانهٔ مجموعه‌قوانین (.srs)"
        ),
        "rules.library_description": Translation(
            en: "Drag a card into active rules or use “+ To rules”. Rule-Sets download only when enabled.",
            ru: "Перетащите карточку в активные правила или добавьте кнопкой «+ В правила». Наборы загружаются только при использовании.",
            zhHans: "将卡片拖入生效规则，或使用“+ 添加到规则”。规则集仅在启用时下载。",
            fa: "کارت را به قوانین فعال بکشید یا از «+ به قوانین» استفاده کنید. مجموعه‌ها فقط در صورت فعال‌بودن دانلود می‌شوند."
        ),
        "rules.custom_ruleset": Translation(
            en: "+ Custom Rule-Set",
            ru: "+ Свой Rule-Set",
            zhHans: "+ 自定义规则集",
            fa: "+ مجموعه‌قوانین سفارشی"
        ),
        "rules.library_empty": Translation(
            en: "No Rule-Sets configured. Create a custom set, then add it to the rules.",
            ru: "Rule-Sets не настроены. Создайте свой набор, затем добавьте его в правила.",
            zhHans: "尚未配置规则集。请创建自定义规则集，然后将其添加到规则中。",
            fa: "هیچ مجموعه‌قوانینی پیکربندی نشده است. یک مجموعهٔ سفارشی بسازید و سپس آن را به قوانین اضافه کنید."
        ),
        "rules.folder.russia": Translation(
            en: "Russia (RU)",
            ru: "Россия (РФ)",
            zhHans: "俄罗斯（RU）",
            fa: "روسیه (RU)"
        ),
        "rules.folder.services": Translation(
            en: "Services & AI",
            ru: "Сервисы и ИИ",
            zhHans: "服务与 AI",
            fa: "سرویس‌ها و هوش مصنوعی"
        ),
        "rules.folder.ads": Translation(
            en: "Ads & Trackers",
            ru: "Реклама и трекеры",
            zhHans: "广告与追踪器",
            fa: "تبلیغات و ردیاب‌ها"
        ),
        "rules.folder.china": Translation(
            en: "China (CN)",
            ru: "Китай (CN)",
            zhHans: "中国（CN）",
            fa: "چین (CN)"
        ),
        "rules.folder.iran": Translation(
            en: "Iran (IR)",
            ru: "Иран (IR)",
            zhHans: "伊朗（IR）",
            fa: "ایران (IR)"
        ),
        "rules.folder.custom": Translation(
            en: "Custom",
            ru: "Пользовательские",
            zhHans: "自定义",
            fa: "سفارشی"
        ),
        "rules.folder.in_rules_count": Translation(
            en: "%@ in rules",
            ru: "%@ в правилах",
            zhHans: "%@ 已添加",
            fa: "%@ در قوانین"
        ),
        "rules.drag_row_help": Translation(
            en: "Drag the row to change priority",
            ru: "Перетащите строку, чтобы изменить приоритет",
            zhHans: "拖动行以更改优先级",
            fa: "برای تغییر اولویت، ردیف را بکشید"
        ),
        "rules.enabled_on": Translation(
            en: "Rule enabled",
            ru: "Правило включено",
            zhHans: "规则已启用",
            fa: "قانون فعال است"
        ),
        "rules.enabled_off": Translation(
            en: "Rule disabled",
            ru: "Правило выключено",
            zhHans: "规则已禁用",
            fa: "قانون غیرفعال است"
        ),
        "rules.move_up": Translation(
            en: "Move up",
            ru: "Выше",
            zhHans: "上移",
            fa: "بالا"
        ),
        "rules.move_down": Translation(
            en: "Move down",
            ru: "Ниже",
            zhHans: "下移",
            fa: "پایین"
        ),
        "rules.drag_ruleset_help": Translation(
            en: "Drag the Rule-Set into the rule list",
            ru: "Перетащите Rule-Set в список правил",
            zhHans: "将规则集拖入规则列表",
            fa: "مجموعه‌قوانین را به فهرست قوانین بکشید"
        ),
        "rules.in_rules_badge": Translation(
            en: "In rules",
            ru: "В правилах",
            zhHans: "已在规则中",
            fa: "در قوانین"
        ),
        "rules.ruleset_ram_badge": Translation(
            en: "RAM +15–25 MB",
            ru: "RAM +15–25 МБ",
            zhHans: "内存 +15–25 MB",
            fa: "RAM +۱۵–۲۵ مگابایت"
        ),
        "rules.ruleset_ram_warning": Translation(
            en: "geosite-ads (category-ads-all) can increase sing-box memory usage by about 15–25 MB.",
            ru: "geosite-ads (category-ads-all) может повысить расход RAM sing-box примерно на 15–25 МБ.",
            zhHans: "geosite-ads（category-ads-all）可能使 sing-box 内存占用增加约 15–25 MB。",
            fa: "geosite-ads (category-ads-all) می‌تواند مصرف حافظهٔ sing-box را حدود ۱۵ تا ۲۵ مگابایت افزایش دهد."
        ),
        "rules.edit_ruleset_help": Translation(
            en: "Edit Rule-Set",
            ru: "Редактировать Rule-Set",
            zhHans: "编辑规则集",
            fa: "ویرایش مجموعه‌قوانین"
        ),
        "rules.delete_ruleset_with_rule_help": Translation(
            en: "Delete the Rule-Set and its rule from the list",
            ru: "Удалить Rule-Set и правило из списка",
            zhHans: "从列表中删除规则集及其规则",
            fa: "حذف مجموعه‌قوانین و قانون آن از فهرست"
        ),
        "rules.delete_ruleset_help": Translation(
            en: "Delete Rule-Set",
            ru: "Удалить Rule-Set",
            zhHans: "删除规则集",
            fa: "حذف مجموعه‌قوانین"
        ),
        "rules.add_to_rules": Translation(
            en: "+ To rules",
            ru: "+ В правила",
            zhHans: "+ 添加到规则",
            fa: "+ به قوانین"
        ),
        "rules.add_to_rules_existing_help": Translation(
            en: "Show and enable the rule in the list above",
            ru: "Показать и включить правило в списке выше",
            zhHans: "在上方列表中显示并启用该规则",
            fa: "قانون را در فهرست بالا نمایش داده و فعال کنید"
        ),
        "rules.add_to_rules_help": Translation(
            en: "Add the Rule-Set to active rules",
            ru: "Добавить Rule-Set в активные правила",
            zhHans: "将规则集添加到活动规则",
            fa: "افزودن مجموعه‌قوانین به قوانین فعال"
        ),
        "rules.editor.new": Translation(
            en: "New rule",
            ru: "Новое правило",
            zhHans: "新规则",
            fa: "قانون جدید"
        ),
        "rules.editor.edit": Translation(
            en: "Edit rule",
            ru: "Редактирование правила",
            zhHans: "编辑规则",
            fa: "ویرایش قانون"
        ),
        "rules.editor.name": Translation(
            en: "Name",
            ru: "Название",
            zhHans: "名称",
            fa: "نام"
        ),
        "rules.editor.name_placeholder": Translation(
            en: "For example, Block trackers",
            ru: "Например, Блокировка трекеров",
            zhHans: "例如：阻止跟踪器",
            fa: "برای مثال، مسدود کردن ردیاب‌ها"
        ),
        "rules.editor.type": Translation(
            en: "Type",
            ru: "Тип",
            zhHans: "类型",
            fa: "نوع"
        ),
        "rules.editor.values": Translation(
            en: "Values (one per line or comma-separated)",
            ru: "Значения (по одному на строку или через запятую)",
            zhHans: "值（每行一个或以逗号分隔）",
            fa: "مقادیر (هر خط یک مقدار یا با ویرگول جدا شوند)"
        ),
        "rules.editor.route": Translation(
            en: "Route",
            ru: "Маршрут",
            zhHans: "路由",
            fa: "مسیر"
        ),
        "rules.editor.enabled": Translation(
            en: "Rule enabled",
            ru: "Правило включено",
            zhHans: "启用规则",
            fa: "قانون فعال باشد"
        ),
        "rules.editor.validation_name": Translation(
            en: "Enter a rule name",
            ru: "Введите название правила",
            zhHans: "请输入规则名称",
            fa: "نام قانون را وارد کنید"
        ),
        "rules.editor.validation_values": Translation(
            en: "Add at least one value",
            ru: "Добавьте хотя бы одно значение",
            zhHans: "请至少添加一个值",
            fa: "حداقل یک مقدار اضافه کنید"
        ),
        "rules.editor.validation_missing_rulesets": Translation(
            en: "Unknown Rule-Set: %@. Add it to the library first.",
            ru: "Нет такого Rule-Set: %@. Добавьте его в библиотеке.",
            zhHans: "未知规则集：%@。请先将其添加到库中。",
            fa: "مجموعه‌قوانین ناشناخته: %@. ابتدا آن را به کتابخانه اضافه کنید."
        ),
        "rules.editor.hint.domain": Translation(
            en: "Exact domain match: example.com",
            ru: "Точное совпадение домена: example.com",
            zhHans: "精确匹配域名：example.com",
            fa: "تطبیق دقیق دامنه: example.com"
        ),
        "rules.editor.hint.domainSuffix": Translation(
            en: "Domain and all subdomains: example.com",
            ru: "Домен и все поддомены: example.com",
            zhHans: "域名及所有子域名：example.com",
            fa: "دامنه و همهٔ زیردامنه‌ها: example.com"
        ),
        "rules.editor.hint.domainKeyword": Translation(
            en: "Domain substring: tracker",
            ru: "Подстрока домена: tracker",
            zhHans: "域名子串：tracker",
            fa: "زیررشتهٔ دامنه: tracker"
        ),
        "rules.editor.hint.domainRegex": Translation(
            en: "Regular expression: ^ads\\..*",
            ru: "Регулярное выражение: ^ads\\..*",
            zhHans: "正则表达式：^ads\\..*",
            fa: "عبارت باقاعده: ^ads\\..*"
        ),
        "rules.editor.hint.ipCIDR": Translation(
            en: "IP address or subnet: 10.0.0.0/8, 2001:db8::/32",
            ru: "IP-адрес или подсеть: 10.0.0.0/8, 2001:db8::/32",
            zhHans: "IP 地址或子网：10.0.0.0/8、2001:db8::/32",
            fa: "نشانی IP یا زیرشبکه: 10.0.0.0/8، 2001:db8::/32"
        ),
        "rules.editor.hint.port": Translation(
            en: "Port or range: 443, 8000-8100",
            ru: "Порт или диапазон: 443, 8000-8100",
            zhHans: "端口或范围：443、8000-8100",
            fa: "پورت یا بازه: 443، 8000-8100"
        ),
        "rules.editor.hint.ruleSetTags": Translation(
            en: "Rule-Set tags: %@",
            ru: "Теги Rule-Set: %@",
            zhHans: "规则集标签：%@",
            fa: "برچسب‌های مجموعه‌قوانین: %@"
        ),
        "rules.editor.hint.ruleSetEmpty": Translation(
            en: "Add a Rule-Set to the library first.",
            ru: "Сначала добавьте Rule-Set в библиотеке.",
            zhHans: "请先将规则集添加到库中。",
            fa: "ابتدا یک مجموعه‌قوانین به کتابخانه اضافه کنید."
        ),
        "rules.ruleset_editor.new": Translation(
            en: "New Rule-Set",
            ru: "Новый Rule-Set",
            zhHans: "新规则集",
            fa: "مجموعه‌قوانین جدید"
        ),
        "rules.ruleset_editor.edit": Translation(
            en: "Edit Rule-Set",
            ru: "Редактирование Rule-Set",
            zhHans: "编辑规则集",
            fa: "ویرایش مجموعه‌قوانین"
        ),
        "rules.ruleset_editor.description": Translation(
            en: "Rule-Sets are stored in the library. To activate one, drag its card into active rules or use “+ To rules”.",
            ru: "Набор хранится в библиотеке. Чтобы включить его, перетащите карточку в активные правила или добавьте кнопкой «+ В правила».",
            zhHans: "规则集保存在库中。将卡片拖入生效规则或使用“+ 添加到规则”即可启用。",
            fa: "مجموعه‌قوانین در کتابخانه ذخیره می‌شود. برای فعال‌کردن، کارت آن را به قوانین فعال بکشید یا از «+ به قوانین» استفاده کنید."
        ),
        "rules.ruleset_editor.tag": Translation(
            en: "Tag",
            ru: "Тег",
            zhHans: "标签",
            fa: "برچسب"
        ),
        "rules.ruleset_editor.name": Translation(
            en: "Name",
            ru: "Название",
            zhHans: "名称",
            fa: "نام"
        ),
        "rules.ruleset_editor.remote_url": Translation(
            en: "Remote URL (.srs)",
            ru: "Remote URL (.srs)",
            zhHans: "远程 URL（.srs）",
            fa: "URL راه دور (.srs)"
        ),
        "rules.ruleset_editor.local_file": Translation(
            en: "Local file (optional)",
            ru: "Локальный файл (опционально)",
            zhHans: "本地文件（可选）",
            fa: "فایل محلی (اختیاری)"
        ),
        "rules.ruleset_editor.target": Translation(
            en: "Default route",
            ru: "Маршрут по умолчанию",
            zhHans: "默认路由",
            fa: "مسیر پیش‌فرض"
        ),
        "rules.ruleset_editor.name_placeholder": Translation(
            en: "Russian domains",
            ru: "Российские домены",
            zhHans: "俄罗斯域名",
            fa: "دامنه‌های روسیه"
        ),
        "rules.ruleset_editor.validation_tag": Translation(
            en: "Enter a Rule-Set tag",
            ru: "Введите тег Rule-Set",
            zhHans: "请输入规则集标签",
            fa: "برچسب مجموعه‌قوانین را وارد کنید"
        ),
        "rules.ruleset_editor.validation_duplicate": Translation(
            en: "A Rule-Set with this tag already exists",
            ru: "Rule-Set с таким тегом уже есть",
            zhHans: "已存在使用此标签的规则集",
            fa: "مجموعه‌قوانینی با این برچسب از قبل وجود دارد"
        ),
        "rules.ruleset_editor.validation_source": Translation(
            en: "Specify a remote URL or a local file",
            ru: "Укажите remote URL или локальный файл",
            zhHans: "请指定远程 URL 或本地文件",
            fa: "یک URL راه دور یا فایل محلی مشخص کنید"
        ),

        // MARK: Settings
        "settings.memory_header": Translation(
            en: "UI: %1$@ | Core: %2$@",
            ru: "Интерфейс: %1$@ | Ядро: %2$@",
            zhHans: "界面：%1$@ | 核心：%2$@",
            fa: "رابط: %1$@ | هسته: %2$@"
        ),
        "settings.language.section": Translation(
            en: "Interface language",
            ru: "Язык интерфейса",
            zhHans: "界面语言",
            fa: "زبان رابط کاربری"
        ),
        "settings.language.label": Translation(
            en: "Language",
            ru: "Язык",
            zhHans: "语言",
            fa: "زبان"
        ),
        "settings.startup.section": Translation(
            en: "Startup & Updates",
            ru: "Запуск и обновления",
            zhHans: "启动与更新",
            fa: "راه‌اندازی و به‌روزرسانی‌ها"
        ),
        "settings.appearance.label": Translation(
            en: "Appearance",
            ru: "Оформление",
            zhHans: "外观",
            fa: "ظاهر"
        ),
        "settings.appearance.system": Translation(
            en: "System",
            ru: "Системное",
            zhHans: "跟随系统",
            fa: "سیستم"
        ),
        "settings.appearance.light": Translation(
            en: "Light",
            ru: "Светлое",
            zhHans: "浅色",
            fa: "روشن"
        ),
        "settings.appearance.dark": Translation(
            en: "Dark",
            ru: "Тёмное",
            zhHans: "深色",
            fa: "تیره"
        ),
        "settings.startup.launch_at_login": Translation(
            en: "Launch at login",
            ru: "Запускать при входе",
            zhHans: "登录时启动",
            fa: "اجرا هنگام ورود"
        ),
        "settings.startup.auto_check_updates": Translation(
            en: "Check for updates in background",
            ru: "Проверять обновления в фоне",
            zhHans: "在后台检查更新",
            fa: "بررسی به‌روزرسانی‌ها در پس‌زمینه"
        ),
        "settings.updates.repository": Translation(
            en: "GitHub repository",
            ru: "Репозиторий GitHub",
            zhHans: "GitHub 仓库",
            fa: "مخزن GitHub"
        ),
        "settings.updates.repo_placeholder": Translation(
            en: "owner/native-vpn",
            ru: "owner/native-vpn",
            zhHans: "owner/native-vpn",
            fa: "owner/native-vpn"
        ),
        "settings.updates.repository_hint": Translation(
            en: "Use owner/repo for a public GitHub repository. Leave empty to disable update checks.",
            ru: "Укажите owner/repo публичного репозитория GitHub. Оставьте пустым, чтобы отключить проверку обновлений.",
            zhHans: "填写公开 GitHub 仓库的 owner/repo。留空可禁用更新检查。",
            fa: "برای یک مخزن عمومی GitHub از قالب owner/repo استفاده کنید. برای غیرفعال‌کردن بررسی به‌روزرسانی، خالی بگذارید."
        ),
        "settings.github.open": Translation(
            en: "Open the Native repository on GitHub",
            ru: "Открыть репозиторий Native на GitHub",
            zhHans: "在 GitHub 上打开 Native 仓库",
            fa: "باز کردن مخزن Native در GitHub"
        ),
        "settings.updates.current_version": Translation(
            en: "Current version: %@",
            ru: "Текущая версия: %@",
            zhHans: "当前版本：%@",
            fa: "نسخهٔ فعلی: %@"
        ),
        "settings.updates.check_now": Translation(
            en: "Check now",
            ru: "Проверить сейчас",
            zhHans: "立即检查",
            fa: "بررسی اکنون"
        ),
        "settings.updates.checking": Translation(
            en: "Checking…",
            ru: "Проверка…",
            zhHans: "正在检查…",
            fa: "در حال بررسی…"
        ),
        "settings.updates.available_status": Translation(
            en: "Update v%@ is available.",
            ru: "Доступно обновление v%@.",
            zhHans: "有可用更新 v%@。",
            fa: "به‌روزرسانی v%@ در دسترس است."
        ),
        "settings.updates.download": Translation(
            en: "Download v%@",
            ru: "Скачать v%@",
            zhHans: "下载 v%@",
            fa: "دانلود v%@"
        ),
        "settings.updates.update_to": Translation(
            en: "Update to v%@",
            ru: "Обновить до v%@",
            zhHans: "更新至 v%@",
            fa: "به‌روزرسانی به v%@"
        ),
        "settings.updates.release_notes": Translation(
            en: "GitHub",
            ru: "GitHub",
            zhHans: "GitHub",
            fa: "GitHub"
        ),
        "settings.updates.confirm.title": Translation(
            en: "Download and install Native v%@?",
            ru: "Скачать и установить Native v%@?",
            zhHans: "下载并安装 Native v%@？",
            fa: "دانلود و نصب Native v%@؟"
        ),
        "settings.updates.confirm.message": Translation(
            en: "Native will download the update, verify its checksum and signature, replace the app bundle, and relaunch automatically.",
            ru: "Native скачает обновление, проверит контрольную сумму и подпись, обновит приложение и перезапустится автоматически.",
            zhHans: "Native 将下载更新、校验哈希与签名、替换应用包并自动重新启动。",
            fa: "‏Native به‌روزرسانی را دانلود می‌کند، کنترول‌جمع و امضا را بررسی کرده، بسته برنامه را جایگزین و به‌صورت خودکار دوباره اجرا می‌شود."
        ),
        "settings.updates.install_and_restart": Translation(
            en: "Update & Restart",
            ru: "Обновить и перезапустить",
            zhHans: "更新并重启",
            fa: "به‌روزرسانی و راه‌اندازی مجدد"
        ),
        "settings.updates.state.downloading": Translation(
            en: "Downloading update…",
            ru: "Скачивание обновления…",
            zhHans: "正在下载更新…",
            fa: "در حال دانلود به‌روزرسانی…"
        ),
        "settings.updates.state.verifying": Translation(
            en: "Verifying checksum and signature…",
            ru: "Проверка контрольной суммы и подписи…",
            zhHans: "正在校验哈希与签名…",
            fa: "در حال بررسی کنترول‌جمع و امضا…"
        ),
        "settings.updates.state.installing": Translation(
            en: "Installing update…",
            ru: "Установка обновления…",
            zhHans: "正在安装更新…",
            fa: "در حال نصب به‌روزرسانی…"
        ),
        "settings.updates.state.relaunching": Translation(
            en: "Relaunching Native…",
            ru: "Перезапуск Native…",
            zhHans: "正在重新启动 Native…",
            fa: "در حال راه‌اندازی مجدد Native…"
        ),
        "settings.updates.install_failed": Translation(
            en: "Update failed: %@",
            ru: "Не удалось установить обновление: %@",
            zhHans: "更新失败：%@",
            fa: "نصب به‌روزرسانی ناموفق بود: %@"
        ),
        "settings.updates.error.no_package": Translation(
            en: "No compatible update package was found in this release.",
            ru: "В релизе не найден совместимый пакет обновления.",
            zhHans: "此发布版本中未找到兼容的更新包。",
            fa: "بسته به‌روزرسانی سازگار در این نسخه یافت نشد."
        ),
        "settings.updates.error.not_bundled": Translation(
            en: "In-app updates only work when running from Native.app.",
            ru: "Автообновление работает только при запуске из Native.app.",
            zhHans: "应用内更新仅在从 Native.app 运行时可用。",
            fa: "به‌روزرسانی درون‌برنامه‌ای فقط هنگام اجرا از Native.app کار می‌کند."
        ),
        "settings.updates.error.checksum": Translation(
            en: "Checksum verification failed. Update aborted for safety.",
            ru: "Не совпала контрольная сумма SHA-256. Обновление отменено.",
            zhHans: "SHA-256 校验失败，为安全起见已中止更新。",
            fa: "تأیید کنترول‌جمع SHA-256 ناموفق بود. به‌روزرسانی برای امنیت لغو شد."
        ),
        "settings.updates.error.signature": Translation(
            en: "App bundle signature verification failed. Update aborted.",
            ru: "Не прошла проверка подписи приложения. Обновление отменено.",
            zhHans: "应用包签名验证失败，已中止更新。",
            fa: "تأیید امضای بسته برنامه ناموفق بود. به‌روزرسانی لغو شد."
        ),
        "settings.updates.up_to_date": Translation(
            en: "You are using the latest version (v%@).",
            ru: "Установлена последняя версия (v%@).",
            zhHans: "已是最新版本（v%@）。",
            fa: "شما از آخرین نسخه (v%@) استفاده می‌کنید."
        ),
        "settings.updates.repository_required": Translation(
            en: "Release source is attached automatically in GitHub builds.",
            ru: "Источник обновлений привязывается автоматически в релизной сборке с GitHub.",
            zhHans: "从 GitHub 构建的发布版本会自动关联更新源。",
            fa: "منبع به‌روزرسانی در نسخه‌های منتشرشده از GitHub به‌صورت خودکار متصل می‌شود."
        ),
        "settings.updates.invalid_repository": Translation(
            en: "Repository must be in owner/repo format without spaces.",
            ru: "Репозиторий должен быть в формате owner/repo без пробелов.",
            zhHans: "仓库必须采用不含空格的 owner/repo 格式。",
            fa: "مخزن باید بدون فاصله و با قالب owner/repo باشد."
        ),
        "settings.updates.invalid_response": Translation(
            en: "GitHub returned an unexpected response.",
            ru: "GitHub вернул неожиданный ответ.",
            zhHans: "GitHub 返回了意外的响应。",
            fa: "GitHub پاسخ غیرمنتظره‌ای برگرداند."
        ),
        "settings.updates.http_error": Translation(
            en: "GitHub returned HTTP %@.",
            ru: "GitHub вернул HTTP %@.",
            zhHans: "GitHub 返回了 HTTP %@。",
            fa: "GitHub کد HTTP %@ را برگرداند."
        ),
        "settings.updates.check_failed": Translation(
            en: "Could not check for updates: %@",
            ru: "Не удалось проверить обновления: %@",
            zhHans: "无法检查更新：%@",
            fa: "بررسی به‌روزرسانی‌ها ناموفق بود: %@"
        ),
        "error.launch_at_login": Translation(
            en: "Could not update Launch at Login: %@",
            ru: "Не удалось настроить запуск при входе: %@",
            zhHans: "无法更新“登录时启动”设置：%@",
            fa: "تنظیم اجرا هنگام ورود ناموفق بود: %@"
        ),
        "settings.hwid.section": Translation(
            en: "HWID & User-Agent",
            ru: "HWID и User-Agent",
            zhHans: "HWID 与 User-Agent",
            fa: "HWID و User-Agent"
        ),
        "settings.hwid.current": Translation(
            en: "Current HWID",
            ru: "Текущий HWID",
            zhHans: "当前 HWID",
            fa: "HWID فعلی"
        ),
        "settings.hwid.mode": Translation(
            en: "Mode",
            ru: "Режим",
            zhHans: "模式",
            fa: "حالت"
        ),
        "settings.hwid.picker": Translation(
            en: "HWID mode",
            ru: "Режим HWID",
            zhHans: "HWID 模式",
            fa: "حالت HWID"
        ),
        "settings.hwid.custom_placeholder": Translation(
            en: "Custom HWID (10–64 characters: A-Z, a-z, 0-9, =, -)",
            ru: "Кастомный HWID (10–64 символа: A-Z, a-z, 0-9, =, -)",
            zhHans: "自定义 HWID（10–64 个字符：A-Z、a-z、0-9、=、-）",
            fa: "HWID سفارشی (۱۰ تا ۶۴ نویسه: A-Z، a-z، 0-9، =، -)"
        ),
        "settings.hwid.custom_error": Translation(
            en: "HWID must contain 10–64 characters: A-Z, a-z, 0-9, = or -.",
            ru: "HWID должен содержать 10–64 символа: A-Z, a-z, 0-9, = или -.",
            zhHans: "HWID 必须包含 10–64 个字符：A-Z、a-z、0-9、= 或 -。",
            fa: "HWID باید ۱۰ تا ۶۴ نویسه داشته باشد: A-Z، a-z، 0-9، = یا -."
        ),
        "settings.hwid.description": Translation(
            en: "Stable HMAC uses IOPlatformUUID and does not expose it to the provider. “Per domain” isolates the HWID for each subscription host.",
            ru: "Стабильный HMAC использует IOPlatformUUID и не раскрывает его провайдеру. «На домен» изолирует HWID для каждого хоста подписки.",
            zhHans: "稳定 HMAC 使用 IOPlatformUUID，但不会向服务商泄露原始值。“按域名”会为每个订阅主机隔离 HWID。",
            fa: "HMAC پایدار از IOPlatformUUID استفاده می‌کند و آن را به ارائه‌دهنده نشان نمی‌دهد. «به‌ازای هر دامنه» HWID را برای هر میزبان اشتراک جدا می‌کند."
        ),
        "settings.hwid.user_agent": Translation(
            en: "User-Agent",
            ru: "User-Agent",
            zhHans: "User-Agent",
            fa: "User-Agent"
        ),
        "settings.hwid.custom_ua_placeholder": Translation(
            en: "Custom User-Agent",
            ru: "Свой User-Agent",
            zhHans: "自定义 User-Agent",
            fa: "User-Agent سفارشی"
        ),
        "settings.hwid.ua_description": Translation(
            en: "Used for all subscription requests. An empty custom value falls back to NativeVPN/1.0.",
            ru: "Используется для всех запросов подписок. Если своё значение пустое, используется NativeVPN/1.0.",
            zhHans: "用于所有订阅请求。自定义值为空时回退为 NativeVPN/1.0。",
            fa: "برای همهٔ درخواست‌های اشتراک استفاده می‌شود. مقدار سفارشی خالی به NativeVPN/1.0 برمی‌گردد."
        ),
        "settings.hwid.current_per_domain": Translation(
            en: "HMAC is calculated separately for each subscription domain",
            ru: "HMAC вычисляется отдельно для домена каждой подписки",
            zhHans: "针对每个订阅域名分别计算 HMAC",
            fa: "HMAC برای دامنهٔ هر اشتراک به‌صورت جداگانه محاسبه می‌شود"
        ),
        "settings.hwid.current_disabled": Translation(
            en: "Disabled (x-hwid is not sent)",
            ru: "Отключён (x-hwid не отправляется)",
            zhHans: "已禁用（不发送 x-hwid）",
            fa: "غیرفعال (x-hwid ارسال نمی‌شود)"
        ),
        "settings.hwid.current_unavailable": Translation(
            en: "Unavailable",
            ru: "Недоступен",
            zhHans: "不可用",
            fa: "در دسترس نیست"
        ),
        "settings.hwid.copied": Translation(
            en: "HWID copied to the clipboard",
            ru: "HWID скопирован в буфер обмена",
            zhHans: "HWID 已复制到剪贴板",
            fa: "HWID در کلیپ‌بورد کپی شد"
        ),
        "settings.tunnel.section": Translation(
            en: "Interception mode",
            ru: "Режим перехвата",
            zhHans: "流量截获模式",
            fa: "حالت رهگیری"
        ),
        "settings.tunnel.mode": Translation(
            en: "Mode",
            ru: "Режим",
            zhHans: "模式",
            fa: "حالت"
        ),
        "settings.tunnel.picker": Translation(
            en: "Interception mode",
            ru: "Режим перехвата",
            zhHans: "流量截获模式",
            fa: "حالت رهگیری"
        ),
        "settings.tunnel.description": Translation(
            en: "TUN requires the LaunchDaemon and provides full per-process Per-App routing. System Proxy starts a local sing-box without root and works through the mixed port.",
            ru: "TUN требует установленный LaunchDaemon и обеспечивает полный Per-App на уровне процессов. System Proxy запускает локальный sing-box без root и работает через mixed-порт.",
            zhHans: "TUN 需要安装 LaunchDaemon，并提供完整的按进程 Per-App 路由。系统代理无需 root 即可启动本地 sing-box，并通过混合端口工作。",
            fa: "TUN به LaunchDaemon نیاز دارد و مسیریابی کامل Per-App در سطح فرایند را فراهم می‌کند. پروکسی سیستم بدون root یک sing-box محلی را راه‌اندازی می‌کند و از طریق پورت ترکیبی کار می‌کند."
        ),
        "settings.tunnel.kill_switch": Translation(
            en: "Kill Switch",
            ru: "Kill Switch",
            zhHans: "断网保护",
            fa: "کیل‌سوییچ"
        ),
        "settings.tunnel.kill_switch_description": Translation(
            en: "Forces all internet traffic through VPN (pausing Direct split-tunnel rules such as RU sites while active) and blocks non-LAN traffic if the core stops unexpectedly. Clears automatically on normal disconnect.",
            ru: "Направляет весь интернет-трафик через VPN (приостанавливая правила Direct, например сайты РФ, пока включён) и блокирует нелокальный трафик при неожиданном падении ядра. Автоматически снимается при обычном отключении.",
            zhHans: "强制所有互联网流量通过 VPN（启用期间会暂停直连分流规则，如俄罗斯站点），并在核心意外停止时阻止非局域网流量泄漏。正常断开连接时会自动解除。",
            fa: "تمام ترافیک اینترنت را از VPN عبور می‌دهد (تا زمان فعال بودن، قوانین اتصال مستقیم مانند سایت‌های روسیه متوقف می‌شوند) و در صورت توقف غیرمنتظرهٔ هسته، ترافیک غیرمحلی را مسدود می‌کند. هنگام قطع اتصال معمولی به‌طور خودکار پاک می‌شود."
        ),
        "settings.tunnel.kill_switch_active": Translation(
            en: "Kill Switch active",
            ru: "Kill Switch активен",
            zhHans: "断网保护已启用",
            fa: "کیل‌سوییچ فعال است"
        ),
        "settings.tunnel.kill_switch_reset": Translation(
            en: "Reset Kill Switch",
            ru: "Сбросить Kill Switch",
            zhHans: "重置断网保护",
            fa: "بازنشانی کیل‌سوییچ"
        ),
        "settings.tunnel.daemon": Translation(
            en: "LaunchDaemon nativevpnd",
            ru: "LaunchDaemon nativevpnd",
            zhHans: "LaunchDaemon nativevpnd",
            fa: "LaunchDaemon nativevpnd"
        ),
        "settings.tunnel.daemon_working": Translation(
            en: "Working…",
            ru: "Выполняется…",
            zhHans: "正在执行…",
            fa: "در حال انجام…"
        ),
        "settings.tunnel.daemon_available": Translation(
            en: "Available",
            ru: "Доступен",
            zhHans: "可用",
            fa: "در دسترس"
        ),
        "settings.tunnel.daemon_unavailable": Translation(
            en: "Unavailable",
            ru: "Недоступен",
            zhHans: "不可用",
            fa: "در دسترس نیست"
        ),
        "settings.tunnel.daemon_pid": Translation(
            en: "Daemon PID: %@",
            ru: "PID демона: %@",
            zhHans: "守护进程 PID：%@",
            fa: "PID دیمن: %@"
        ),
        "settings.tunnel.install": Translation(
            en: "Install daemon",
            ru: "Установить демон",
            zhHans: "安装守护进程",
            fa: "نصب دیمن"
        ),
        "settings.tunnel.uninstall": Translation(
            en: "Uninstall daemon",
            ru: "Удалить демон",
            zhHans: "卸载守护进程",
            fa: "حذف دیمن"
        ),
        "settings.tunnel.local_proxy": Translation(
            en: "Local mixed proxy",
            ru: "Локальный mixed-прокси",
            zhHans: "本地混合代理",
            fa: "پروکسی ترکیبی محلی"
        ),
        "settings.tunnel.binary": Translation(
            en: "Binary: %@",
            ru: "Бинарник: %@",
            zhHans: "可执行文件：%@",
            fa: "فایل اجرایی: %@"
        ),
        "settings.tunnel.binary_missing": Translation(
            en: "The sing-box binary was not found. Expected paths: app resources, ./build/sing-box, /Library/Application Support/NativeVPN/bin/sing-box.",
            ru: "Бинарник sing-box не найден. Ожидаемые пути: ресурсы приложения, ./build/sing-box, /Library/Application Support/NativeVPN/bin/sing-box.",
            zhHans: "未找到 sing-box 可执行文件。预期路径：应用资源、./build/sing-box、/Library/Application Support/NativeVPN/bin/sing-box。",
            fa: "فایل اجرایی sing-box پیدا نشد. مسیرهای مورد انتظار: منابع برنامه، ./build/sing-box، /Library/Application Support/NativeVPN/bin/sing-box."
        ),
        "settings.tunnel.apply_proxy": Translation(
            en: "Apply system proxy",
            ru: "Применить системный прокси",
            zhHans: "应用系统代理",
            fa: "اعمال پروکسی سیستم"
        ),
        "settings.tunnel.reset_proxy": Translation(
            en: "Reset system proxy",
            ru: "Сбросить системный прокси",
            zhHans: "重置系统代理",
            fa: "بازنشانی پروکسی سیستم"
        ),
        "settings.dns.fakeip": Translation(
            en: "FakeIP (recommended for Per-App)",
            ru: "FakeIP (рекомендуется для Per-App)",
            zhHans: "FakeIP（推荐用于 Per-App）",
            fa: "FakeIP (توصیه‌شده برای Per-App)"
        ),
        "settings.dns.description": Translation(
            en: "FakeIP maps domain lookups to processes in TUN mode. Direct, Remote, and Bootstrap servers are used for DNS routing.",
            ru: "FakeIP сопоставляет доменные запросы с процессами в TUN-режиме. Direct/Remote/Bootstrap серверы используются для маршрутизации DNS.",
            zhHans: "FakeIP 在 TUN 模式下将域名查询映射到进程。DNS 路由使用 Direct、Remote 和 Bootstrap 服务器。",
            fa: "FakeIP در حالت TUN جستجوهای دامنه را به فرایندها نگاشت می‌کند. سرورهای Direct، Remote و Bootstrap برای مسیریابی DNS استفاده می‌شوند."
        ),
        "settings.dns.direct": Translation(
            en: "Direct DNS",
            ru: "Прямой DNS",
            zhHans: "直连 DNS",
            fa: "DNS مستقیم"
        ),
        "settings.dns.direct_placeholder": Translation(
            en: "local or 77.88.8.8",
            ru: "local или 77.88.8.8",
            zhHans: "local 或 77.88.8.8",
            fa: "local یا 77.88.8.8"
        ),
        "settings.dns.remote": Translation(
            en: "Remote DNS",
            ru: "Удалённый DNS",
            zhHans: "远程 DNS",
            fa: "DNS راه دور"
        ),
        "settings.dns.bootstrap": Translation(
            en: "Bootstrap DNS",
            ru: "Bootstrap DNS",
            zhHans: "引导 DNS",
            fa: "DNS راه‌انداز"
        ),
        "settings.dns.bootstrap_placeholder": Translation(
            en: "local or 1.1.1.1",
            ru: "local или 1.1.1.1",
            zhHans: "local 或 1.1.1.1",
            fa: "local یا 1.1.1.1"
        ),
        "settings.dns.bypass_title": Translation(
            en: "RealIP exclusions (FakeIP bypass)",
            ru: "RealIP-исключения (FakeIP bypass)",
            zhHans: "RealIP 排除项（FakeIP 绕过）",
            fa: "استثناهای RealIP (عبور از FakeIP)"
        ),
        "settings.dns.no_exclusions": Translation(
            en: "No exclusions",
            ru: "Исключений нет",
            zhHans: "没有排除项",
            fa: "هیچ استثنایی وجود ندارد"
        ),
        "settings.dns.delete_exclusion": Translation(
            en: "Delete exclusion",
            ru: "Удалить исключение",
            zhHans: "删除排除项",
            fa: "حذف استثنا"
        ),
        "settings.ping.section": Translation(
            en: "Ping / Latency Test",
            ru: "Проверка задержки (Ping)",
            zhHans: "Ping / 延迟测试",
            fa: "تست پینگ / تأخیر"
        ),
        "settings.ping.url": Translation(
            en: "Test URL",
            ru: "URL проверки",
            zhHans: "测试 URL",
            fa: "نشانی آزمایش"
        ),
        "settings.ping.presets": Translation(
            en: "Presets",
            ru: "Пресеты",
            zhHans: "预设",
            fa: "پیش‌تنظیم‌ها"
        ),
        "settings.ping.google": Translation(
            en: "Google (gstatic)",
            ru: "Google (gstatic)",
            zhHans: "Google（gstatic）",
            fa: "Google (gstatic)"
        ),
        "settings.ping.cloudflare": Translation(
            en: "Cloudflare",
            ru: "Cloudflare",
            zhHans: "Cloudflare",
            fa: "Cloudflare"
        ),
        "settings.ping.apple": Translation(
            en: "Apple",
            ru: "Apple",
            zhHans: "Apple",
            fa: "Apple"
        ),
        "settings.ping.invalid_url": Translation(
            en: "URL must start with http:// or https://.",
            ru: "URL должен начинаться с http:// или https://.",
            zhHans: "URL 必须以 http:// 或 https:// 开头。",
            fa: "نشانی باید با http:// یا https:// آغاز شود."
        ),
        "settings.ping.description": Translation(
            en: "Used by sing-box URL tests and in-app latency checks. Leave empty to use the default Google endpoint.",
            ru: "Используется в URL-тестах sing-box и проверке задержки в приложении. Оставьте пустым, чтобы использовать стандартный адрес Google.",
            zhHans: "用于 sing-box URL 测试和应用内延迟检查。留空则使用默认的 Google 地址。",
            fa: "در تست‌های URL مربوط به sing-box و سنجش تأخیر در برنامه استفاده می‌شود. برای استفاده از نشانی پیش‌فرض Google، خالی بگذارید."
        ),
        "settings.performance.section": Translation(
            en: "Performance and RAM",
            ru: "Производительность и RAM",
            zhHans: "性能与内存",
            fa: "کارایی و حافظه"
        ),
        "settings.performance.profile": Translation(
            en: "GOMEMLIMIT profile",
            ru: "Профиль GOMEMLIMIT",
            zhHans: "GOMEMLIMIT 配置",
            fa: "پروفایل GOMEMLIMIT"
        ),
        "settings.performance.description": Translation(
            en: "Limits sing-box memory usage. 96 MB is recommended; 64 MB saves memory, and 128 MB gives headroom for large subscriptions.",
            ru: "Ограничивает потребление памяти ядром sing-box. Рекомендуется 96 МБ; 64 МБ — экономия, 128 МБ — запас для больших подписок.",
            zhHans: "限制 sing-box 核心的内存占用。推荐 96 MB；64 MB 更节省内存，128 MB 为大订阅留出余量。",
            fa: "مصرف حافظهٔ هستهٔ sing-box را محدود می‌کند. ۹۶ مگابایت توصیه می‌شود؛ ۶۴ مگابایت صرفه‌جویی و ۱۲۸ مگابایت برای اشتراک‌های بزرگ فضای بیشتری فراهم می‌کند."
        ),
        "settings.performance.ui": Translation(
            en: "UI (phys_footprint)",
            ru: "Интерфейс (phys_footprint)",
            zhHans: "界面（phys_footprint）",
            fa: "رابط (phys_footprint)"
        ),
        "settings.performance.core": Translation(
            en: "Core (sing-box)",
            ru: "Ядро (sing-box)",
            zhHans: "核心（sing-box）",
            fa: "هسته (sing-box)"
        ),
        "settings.performance.refresh": Translation(
            en: "Refresh memory",
            ru: "Обновить память",
            zhHans: "刷新内存",
            fa: "به‌روزرسانی حافظه"
        ),
        "settings.performance.show_json": Translation(
            en: "Show compiled sing-box.json",
            ru: "Показать скомпилированный sing-box.json",
            zhHans: "显示编译后的 sing-box.json",
            fa: "نمایش sing-box.json کامپایل‌شده"
        ),
        "settings.performance.export": Translation(
            en: "Export config.json",
            ru: "Экспорт config.json",
            zhHans: "导出 config.json",
            fa: "خروجی config.json"
        ),
        "settings.performance.import": Translation(
            en: "Import config.json",
            ru: "Импорт config.json",
            zhHans: "导入 config.json",
            fa: "ورود config.json"
        ),
        "settings.pid": Translation(
            en: "PID %@",
            ru: "PID %@",
            zhHans: "PID %@",
            fa: "PID %@"
        ),
        "settings.compiled.title": Translation(
            en: "Compiled sing-box.json",
            ru: "Скомпилированный sing-box.json",
            zhHans: "编译后的 sing-box.json",
            fa: "sing-box.json کامپایل‌شده"
        ),

        // MARK: Connections
        "connections.filter_placeholder": Translation(
            en: "Filter: process, host, rule, outbound…",
            ru: "Фильтр: процесс, хост, правило, выход…",
            zhHans: "过滤：进程、主机、规则、出口…",
            fa: "فیلتر: فرایند، میزبان، قانون، خروجی…"
        ),
        "connections.reset": Translation(
            en: "Reset",
            ru: "Сброс",
            zhHans: "重置",
            fa: "بازنشانی"
        ),
        "connections.empty_title": Translation(
            en: "No active connection",
            ru: "Нет активного подключения",
            zhHans: "没有活动连接",
            fa: "هیچ اتصال فعالی وجود ندارد"
        ),
        "connections.empty_description": Translation(
            en: "Live connections and core logs will appear after connecting.",
            ru: "Живые соединения и логи ядра появятся после подключения.",
            zhHans: "连接后会显示实时连接和核心日志。",
            fa: "اتصال‌های زنده و گزارش‌های هسته پس از برقراری اتصال نمایش داده می‌شوند."
        ),
        "connections.active_stats": Translation(
            en: "Active: %1$@ • ↑ %2$@ / ↓ %3$@",
            ru: "Активных: %1$@ • ↑ %2$@ / ↓ %3$@",
            zhHans: "活动：%1$@ • ↑ %2$@ / ↓ %3$@",
            fa: "فعال: %1$@ • ↑ %2$@ / ↓ %3$@"
        ),
        "connections.traffic.today": Translation(
            en: "Today:",
            ru: "Сегодня:",
            zhHans: "今天：",
            fa: "امروز:"
        ),
        "connections.traffic.month": Translation(
            en: "Month:",
            ru: "Месяц:",
            zhHans: "本月：",
            fa: "این ماه:"
        ),
        "connections.traffic.all_time": Translation(
            en: "All time:",
            ru: "Всего:",
            zhHans: "总计：",
            fa: "کل:"
        ),
        "connections.traffic.reset": Translation(
            en: "Reset",
            ru: "Сбросить",
            zhHans: "重置",
            fa: "بازنشانی"
        ),
        "connections.traffic.reset_help": Translation(
            en: "Clear recorded traffic statistics",
            ru: "Сбросить накопленную статистику трафика",
            zhHans: "清除累计流量统计",
            fa: "پاک‌کردن آمار ترافیک ثبت‌شده"
        ),
        "connections.traffic.reset_title": Translation(
            en: "Reset traffic statistics?",
            ru: "Сбросить статистику трафика?",
            zhHans: "重置流量统计？",
            fa: "بازنشانی آمار ترافیک؟"
        ),
        "connections.traffic.reset_message": Translation(
            en: "Today, monthly, and all-time traffic counters will be cleared.",
            ru: "Счётчики трафика за сегодня, за месяц и за всё время будут обнулены.",
            zhHans: "今天、本月以及历史总流量统计将被清空。",
            fa: "شمارنده‌های ترافیک امروز، این ماه و کل پاک خواهند شد."
        ),
        "connections.traffic.reset_confirm": Translation(
            en: "Reset",
            ru: "Сбросить",
            zhHans: "重置",
            fa: "بازنشانی"
        ),
        "connections.pause": Translation(
            en: "Pause",
            ru: "Пауза",
            zhHans: "暂停",
            fa: "توقف موقت"
        ),
        "connections.resume": Translation(
            en: "Resume",
            ru: "Продолжить",
            zhHans: "继续",
            fa: "ادامه"
        ),
        "connections.process_rule": Translation(
            en: "Rule for process",
            ru: "Правило для процесса",
            zhHans: "为进程创建规则",
            fa: "قانون برای فرایند"
        ),
        "connections.domain_rule": Translation(
            en: "Rule for domain",
            ru: "Правило для домена",
            zhHans: "为域名创建规则",
            fa: "قانون برای دامنه"
        ),
        "connections.close_all": Translation(
            en: "Close all",
            ru: "Сбросить все",
            zhHans: "全部关闭",
            fa: "بستن همه"
        ),
        "connections.logs_title": Translation(
            en: "Core logs (%@/500)",
            ru: "Логи ядра (%@/500)",
            zhHans: "核心日志（%@/500）",
            fa: "گزارش‌های هسته (%@/500)"
        ),
        "connections.logs_empty": Translation(
            en: "No logs yet",
            ru: "Логов пока нет",
            zhHans: "暂无日志",
            fa: "هنوز گزارشی وجود ندارد"
        ),
        "connections.column.process": Translation(
            en: "Process",
            ru: "Процесс",
            zhHans: "进程",
            fa: "فرایند"
        ),
        "connections.column.host": Translation(
            en: "Host / IP",
            ru: "Хост / IP",
            zhHans: "主机 / IP",
            fa: "میزبان / IP"
        ),
        "connections.column.rule": Translation(
            en: "Rule",
            ru: "Правило",
            zhHans: "规则",
            fa: "قانون"
        ),
        "connections.column.outbound": Translation(
            en: "Outbound",
            ru: "Выход",
            zhHans: "出口",
            fa: "خروجی"
        ),
        "connections.column.traffic": Translation(
            en: "↑ / ↓",
            ru: "↑ / ↓",
            zhHans: "↑ / ↓",
            fa: "↑ / ↓"
        ),
        "connections.rule.app": Translation(
            en: "App: %@",
            ru: "Приложение: %@",
            zhHans: "应用：%@",
            fa: "برنامه: %@"
        ),
        "connections.rule.process": Translation(
            en: "Process: %@",
            ru: "Процесс: %@",
            zhHans: "进程：%@",
            fa: "فرایند: %@"
        ),
        "connections.rule.domain": Translation(
            en: "Domain: %@",
            ru: "Домен: %@",
            zhHans: "域名：%@",
            fa: "دامنه: %@"
        ),
        "connections.rule.ip": Translation(
            en: "IP: %@",
            ru: "IP: %@",
            zhHans: "IP：%@",
            fa: "آی‌پی: %@"
        ),
        "connections.rule.lan": Translation(
            en: "Local network (LAN)",
            ru: "Локальная сеть (LAN)",
            zhHans: "局域网（LAN）",
            fa: "شبکه محلی (LAN)"
        ),
        "connections.rule.default": Translation(
            en: "Default route",
            ru: "По умолчанию",
            zhHans: "默认路由",
            fa: "مسیر پیش‌فرض"
        ),

        // MARK: Status, Errors & Dialogs
        "error.load_config": Translation(
            en: "Failed to read config.json: %@",
            ru: "Не удалось прочитать config.json: %@",
            zhHans: "无法读取 config.json：%@",
            fa: "خواندن config.json ناموفق بود: %@"
        ),
        "error.save_config": Translation(
            en: "Failed to save config.json: %@",
            ru: "Не удалось сохранить config.json: %@",
            zhHans: "无法保存 config.json：%@",
            fa: "ذخیرهٔ config.json ناموفق بود: %@"
        ),
        "status.connected_system_proxy": Translation(
            en: "Connected (System Proxy 127.0.0.1:%@)",
            ru: "Подключено (System Proxy 127.0.0.1:%@)",
            zhHans: "已连接（系统代理 127.0.0.1:%@）",
            fa: "متصل شد (پروکسی سیستم 127.0.0.1:%@)"
        ),
        "status.local_mixed_proxy": Translation(
            en: "Local mixed proxy is running on 127.0.0.1:%@",
            ru: "Локальный mixed-прокси запущен на 127.0.0.1:%@",
            zhHans: "本地混合代理正在 127.0.0.1:%@ 上运行",
            fa: "پروکسی ترکیبی محلی روی 127.0.0.1:%@ در حال اجراست"
        ),
        "error.stop_daemon": Translation(
            en: "Failed to stop the daemon: %@",
            ru: "Не удалось остановить демон: %@",
            zhHans: "无法停止守护进程：%@",
            fa: "توقف دیمن ناموفق بود: %@"
        ),
        "status.tunnel_selected": Translation(
            en: "TUN mode (LaunchDaemon) selected",
            ru: "Выбран режим TUN (LaunchDaemon)",
            zhHans: "已选择 TUN 模式（LaunchDaemon）",
            fa: "حالت TUN (LaunchDaemon) انتخاب شد"
        ),
        "status.system_proxy_selected": Translation(
            en: "System Proxy mode (no root) selected",
            ru: "Выбран режим System Proxy (без root)",
            zhHans: "已选择系统代理模式（无需 root）",
            fa: "حالت پروکسی سیستم (بدون root) انتخاب شد"
        ),
        "error.connections_require_active": Translation(
            en: "Connections are available only while connected",
            ru: "Соединения доступны только при активном подключении",
            zhHans: "仅在已连接时才能查看连接",
            fa: "اتصال‌ها فقط هنگام برقراری اتصال در دسترس هستند"
        ),
        "status.connections_closed": Translation(
            en: "All connections closed",
            ru: "Все соединения сброшены",
            zhHans: "已关闭所有连接",
            fa: "همهٔ اتصال‌ها بسته شدند"
        ),
        "error.close_connections": Translation(
            en: "Failed to close connections: %@",
            ru: "Не удалось сбросить соединения: %@",
            zhHans: "无法关闭连接：%@",
            fa: "بستن اتصال‌ها ناموفق بود: %@"
        ),
        "status.settings_applied": Translation(
            en: "Settings applied",
            ru: "Настройки применены",
            zhHans: "设置已应用",
            fa: "تنظیمات اعمال شد"
        ),
        "status.kill_switch_reset": Translation(
            en: "Kill Switch reset",
            ru: "Kill Switch сброшен",
            zhHans: "断网保护已重置",
            fa: "کیل‌سوییچ بازنشانی شد"
        ),
        "error.kill_switch_reset": Translation(
            en: "Could not reset Kill Switch: %@",
            ru: "Не удалось сбросить Kill Switch: %@",
            zhHans: "无法重置断网保护：%@",
            fa: "بازنشانی کیل‌سوییچ ناموفق بود: %@"
        ),
        "error.apply_settings": Translation(
            en: "Failed to apply settings: %@",
            ru: "Не удалось применить настройки: %@",
            zhHans: "无法应用设置：%@",
            fa: "اعمال تنظیمات ناموفق بود: %@"
        ),
        "error.singbox_stopped": Translation(
            en: "The sing-box core stopped",
            ru: "Ядро sing-box остановлено",
            zhHans: "sing-box 核心已停止",
            fa: "هستهٔ sing-box متوقف شد"
        ),
        "error.daemon_connection_lost": Translation(
            en: "Connection to nativevpnd lost",
            ru: "Потеряна связь с nativevpnd",
            zhHans: "与 nativevpnd 的连接已断开",
            fa: "ارتباط با nativevpnd قطع شد"
        ),
        "error.daemon_connection_lost_detail": Translation(
            en: "Connection to nativevpnd lost: %@",
            ru: "Потеряна связь с nativevpnd: %@",
            zhHans: "与 nativevpnd 的连接已断开：%@",
            fa: "ارتباط با nativevpnd قطع شد: %@"
        ),
        "error.local_singbox_stopped": Translation(
            en: "Local sing-box stopped",
            ru: "Локальный sing-box остановлен",
            zhHans: "本地 sing-box 已停止",
            fa: "sing-box محلی متوقف شد"
        ),
        "error.singbox_not_running": Translation(
            en: "The sing-box core is not running",
            ru: "Ядро sing-box не запущено",
            zhHans: "sing-box 核心未运行",
            fa: "هستهٔ sing-box در حال اجرا نیست"
        ),
        "status.connected_tun": Translation(
            en: "Connected (TUN)",
            ru: "Подключено (TUN)",
            zhHans: "已连接（TUN）",
            fa: "متصل شد (TUN)"
        ),
        "error.daemon_unavailable_hint": Translation(
            en: "The nativevpnd daemon is unavailable. Install the LaunchDaemon in Settings or choose System Proxy mode (no root).",
            ru: "Демон nativevpnd недоступен. Установите LaunchDaemon во вкладке «Настройки» или выберите режим System Proxy (без root).",
            zhHans: "nativevpnd 守护进程不可用。请在“设置”中安装 LaunchDaemon，或选择系统代理模式（无需 root）。",
            fa: "دیمن nativevpnd در دسترس نیست. LaunchDaemon را در تنظیمات نصب کنید یا حالت پروکسی سیستم (بدون root) را انتخاب کنید."
        ),
        "error.daemon_rejected": Translation(
            en: "The daemon rejected the request (code %@)",
            ru: "Демон отклонил запрос (код %@)",
            zhHans: "守护进程拒绝了请求（代码 %@）",
            fa: "دیمن درخواست را رد کرد (کد %@)"
        ),
        "error.with_code": Translation(
            en: "%1$@ (code %2$@)",
            ru: "%1$@ (код %2$@)",
            zhHans: "%1$@（代码 %2$@）",
            fa: "%1$@ (کد %2$@)"
        ),
        "error.process_input_required": Translation(
            en: "Enter a path or process name",
            ru: "Введите путь или имя процесса",
            zhHans: "请输入路径或进程名",
            fa: "مسیر یا نام فرایند را وارد کنید"
        ),
        "panel.choose_binary_title": Translation(
            en: "Choose an executable or .app",
            ru: "Выберите исполняемый файл или .app",
            zhHans: "选择可执行文件或 .app",
            fa: "یک فایل اجرایی یا .app انتخاب کنید"
        ),
        "panel.add_rule_prompt": Translation(
            en: "Add rule",
            ru: "Добавить правило",
            zhHans: "添加规则",
            fa: "افزودن قانون"
        ),
        "error.connection_no_process": Translation(
            en: "The connection has no process information",
            ru: "У соединения нет данных о процессе",
            zhHans: "该连接没有进程信息",
            fa: "این اتصال اطلاعات فرایند ندارد"
        ),
        "status.rule_saved": Translation(
            en: "Rule saved",
            ru: "Правило сохранено",
            zhHans: "规则已保存",
            fa: "قانون ذخیره شد"
        ),
        "status.rule_duplicate": Translation(
            en: "Rule “%@” is already in the list",
            ru: "Правило «%@» уже есть в списке",
            zhHans: "规则“%@”已在列表中",
            fa: "قانون «%@» از قبل در فهرست است"
        ),
        "status.rule_enabled": Translation(
            en: "Rule “%@” was already present — enabled",
            ru: "Правило «%@» уже было — включено",
            zhHans: "规则“%@”已存在 — 已启用",
            fa: "قانون «%@» از قبل وجود داشت — فعال شد"
        ),
        "status.ip_rule_added": Translation(
            en: "IP/CIDR added: %@",
            ru: "Добавлен IP/CIDR: %@",
            zhHans: "已添加 IP/CIDR：%@",
            fa: "IP/CIDR اضافه شد: %@"
        ),
        "status.domain_rule_added": Translation(
            en: "Domain added: %@",
            ru: "Добавлен домен: %@",
            zhHans: "已添加域名：%@",
            fa: "دامنه اضافه شد: %@"
        ),
        "error.connection_no_domain": Translation(
            en: "The connection has no domain",
            ru: "У соединения нет домена",
            zhHans: "该连接没有域名",
            fa: "این اتصال دامنه ندارد"
        ),
        "error.connection_invalid_domain": Translation(
            en: "Invalid connection domain",
            ru: "Некорректный домен соединения",
            zhHans: "连接域名无效",
            fa: "دامنهٔ اتصال نامعتبر است"
        ),
        "status.domain_rule_exists": Translation(
            en: "A rule for domain %@ already exists",
            ru: "Правило для домена %@ уже существует",
            zhHans: "域名 %@ 的规则已存在",
            fa: "قانونی برای دامنهٔ %@ از قبل وجود دارد"
        ),
        "status.domain_rule_added_for_host": Translation(
            en: "Rule added for domain %@",
            ru: "Добавлено правило для домена %@",
            zhHans: "已为域名 %@ 添加规则",
            fa: "قانون برای دامنهٔ %@ اضافه شد"
        ),
        "status.ruleset_saved": Translation(
            en: "Rule-Set saved",
            ru: "Rule-Set сохранён",
            zhHans: "规则集已保存",
            fa: "مجموعه‌قوانین ذخیره شد"
        ),
        "error.ruleset_empty_tag": Translation(
            en: "The Rule-Set has an empty tag",
            ru: "У Rule-Set пустой тег",
            zhHans: "规则集的标签为空",
            fa: "برچسب مجموعه‌قوانین خالی است"
        ),
        "status.ruleset_already_enabled": Translation(
            en: "Rule-Set was already in the rules — rule enabled",
            ru: "Rule-Set уже в правилах — правило включено",
            zhHans: "规则集已在规则中 — 已启用规则",
            fa: "مجموعه‌قوانین از قبل در قوانین بود — قانون فعال شد"
        ),
        "status.ruleset_already_added": Translation(
            en: "Rule-Set is already added to rules",
            ru: "Rule-Set уже добавлен в правила",
            zhHans: "规则集已添加到规则中",
            fa: "مجموعه‌قوانین از قبل به قوانین اضافه شده است"
        ),
        "status.ruleset_added": Translation(
            en: "Rule-Set “%@” added to rules",
            ru: "Rule-Set «%@» добавлен в правила",
            zhHans: "规则集“%@”已添加到规则",
            fa: "مجموعه‌قوانین «%@» به قوانین اضافه شد"
        ),
        "status.enabled_ruleset_migrated": Translation(
            en: "Enabled Rule-Set added to the shared rule list",
            ru: "Включённый Rule-Set добавлен в общий список правил",
            zhHans: "已启用的规则集已添加到共享规则列表",
            fa: "مجموعه‌قوانین فعال به فهرست مشترک قوانین اضافه شد"
        ),
        "status.enabled_rulesets_migrated": Translation(
            en: "%@ enabled Rule-Sets added to the shared rule list",
            ru: "Включённые Rule-Sets добавлены в общий список правил: %@",
            zhHans: "已将 %@ 个已启用的规则集添加到共享规则列表",
            fa: "%@ مجموعه‌قوانین فعال به فهرست مشترک قوانین اضافه شد"
        ),
        "status.ruleset_removed": Translation(
            en: "Rule-Set “%@” removed",
            ru: "Rule-Set «%@» удалён",
            zhHans: "规则集“%@”已删除",
            fa: "مجموعه‌قوانین «%@» حذف شد"
        ),
        "preview.compile_error": Translation(
            en: "Compilation error:\n%@",
            ru: "Ошибка компиляции:\n%@",
            zhHans: "编译错误：\n%@",
            fa: "خطای کامپایل:\n%@"
        ),
        "panel.export_title": Translation(
            en: "Export Native configuration",
            ru: "Экспорт конфигурации Native",
            zhHans: "导出 Native 配置",
            fa: "خروجی پیکربندی Native"
        ),
        "status.config_exported": Translation(
            en: "Configuration exported",
            ru: "Конфигурация экспортирована",
            zhHans: "配置已导出",
            fa: "پیکربندی خروجی گرفته شد"
        ),
        "error.config_export": Translation(
            en: "Failed to export the configuration: %@",
            ru: "Не удалось экспортировать конфигурацию: %@",
            zhHans: "无法导出配置：%@",
            fa: "خروجی گرفتن از پیکربندی ناموفق بود: %@"
        ),
        "panel.import_config_title": Translation(
            en: "Import config.json",
            ru: "Импорт config.json",
            zhHans: "导入 config.json",
            fa: "ورود config.json"
        ),
        "panel.import_prompt": Translation(
            en: "Import",
            ru: "Импортировать",
            zhHans: "导入",
            fa: "واردکردن"
        ),
        "status.config_imported": Translation(
            en: "Configuration imported",
            ru: "Конфигурация импортирована",
            zhHans: "配置已导入",
            fa: "پیکربندی وارد شد"
        ),
        "error.config_import": Translation(
            en: "Failed to import config.json: %@",
            ru: "Не удалось импортировать config.json: %@",
            zhHans: "无法导入 config.json：%@",
            fa: "واردکردن config.json ناموفق بود: %@"
        ),
        "error.system_proxy_requires_connection": Translation(
            en: "Connect in System Proxy mode (no root) first",
            ru: "Сначала подключитесь в режиме System Proxy (без root)",
            zhHans: "请先以系统代理模式（无需 root）连接",
            fa: "ابتدا در حالت پروکسی سیستم (بدون root) متصل شوید"
        ),
        "status.system_proxy_applied": Translation(
            en: "System proxy is set to 127.0.0.1:%@",
            ru: "Системный прокси направлен на 127.0.0.1:%@",
            zhHans: "系统代理已设为 127.0.0.1:%@",
            fa: "پروکسی سیستم روی 127.0.0.1:%@ تنظیم شد"
        ),
        "error.system_proxy_apply": Translation(
            en: "Failed to configure the system proxy",
            ru: "Не удалось настроить системный прокси",
            zhHans: "无法配置系统代理",
            fa: "پیکربندی پروکسی سیستم ناموفق بود"
        ),
        "status.system_proxy_reset": Translation(
            en: "System proxy reset",
            ru: "Системный прокси сброшен",
            zhHans: "系统代理已重置",
            fa: "پروکسی سیستم بازنشانی شد"
        ),
        "status.daemon_installing": Translation(
            en: "Installing LaunchDaemon…",
            ru: "Установка LaunchDaemon…",
            zhHans: "正在安装 LaunchDaemon…",
            fa: "در حال نصب LaunchDaemon…"
        ),
        "error.install_script_missing": Translation(
            en: "The install-daemon.sh script was not found in app resources",
            ru: "Скрипт install-daemon.sh не найден в ресурсах приложения",
            zhHans: "在应用资源中未找到 install-daemon.sh 脚本",
            fa: "اسکریپت install-daemon.sh در منابع برنامه پیدا نشد"
        ),
        "status.daemon_installed": Translation(
            en: "LaunchDaemon installed and available",
            ru: "LaunchDaemon установлен и доступен",
            zhHans: "LaunchDaemon 已安装并可用",
            fa: "LaunchDaemon نصب شد و در دسترس است"
        ),
        "status.daemon_install_completed": Translation(
            en: "The installation script finished, but the daemon is not responding yet",
            ru: "Скрипт установки завершён, но демон пока не отвечает",
            zhHans: "安装脚本已结束，但守护进程尚未响应",
            fa: "اسکریپت نصب تمام شد، اما دیمن هنوز پاسخ نمی‌دهد"
        ),
        "status.daemon_uninstalling": Translation(
            en: "Removing LaunchDaemon…",
            ru: "Удаление LaunchDaemon…",
            zhHans: "正在移除 LaunchDaemon…",
            fa: "در حال حذف LaunchDaemon…"
        ),
        "error.uninstall_script_missing": Translation(
            en: "The uninstall-daemon.sh script was not found in app resources",
            ru: "Скрипт uninstall-daemon.sh не найден в ресурсах приложения",
            zhHans: "在应用资源中未找到 uninstall-daemon.sh 脚本",
            fa: "اسکریپت uninstall-daemon.sh در منابع برنامه پیدا نشد"
        ),
        "status.daemon_uninstalled": Translation(
            en: "LaunchDaemon removed",
            ru: "LaunchDaemon удалён",
            zhHans: "LaunchDaemon 已移除",
            fa: "LaunchDaemon حذف شد"
        ),
        "daemon.action.install": Translation(
            en: "installation",
            ru: "установки",
            zhHans: "安装",
            fa: "نصب"
        ),
        "daemon.action.uninstall": Translation(
            en: "removal",
            ru: "удаления",
            zhHans: "卸载",
            fa: "حذف"
        ),
        "daemon.install_hint_code5": Translation(
            en: "macOS could not register the background item (code 5 / EIO / launchctl bootstrap). Open System Settings -> General -> Login Items & Extensions, allow com.nativevpn.daemon (remove the old entry if needed), and try again.",
            ru: "macOS не смогла зарегистрировать фоновый объект (код 5 / EIO / launchctl bootstrap). Откройте: Системные настройки -> Основные -> Объекты входа и фоновые объекты, разрешите com.nativevpn.daemon (при необходимости удалите старую запись) и повторите операцию.",
            zhHans: "macOS 无法注册后台项目（代码 5 / EIO / launchctl bootstrap）。请打开“系统设置”→“通用”→“登录项与扩展”，允许 com.nativevpn.daemon（如有需要请先移除旧条目），然后重试。",
            fa: "macOS نتوانست مورد پس‌زمینه را ثبت کند (کد 5 / EIO / launchctl bootstrap). به System Settings -> General -> Login Items & Extensions بروید، com.nativevpn.daemon را مجاز کنید (در صورت نیاز ورودی قدیمی را حذف کنید) و دوباره تلاش کنید."
        ),
        "error.daemon_code5": Translation(
            en: "Failed to perform LaunchDaemon %1$@ (code 5 / EIO). %2$@",
            ru: "Ошибка %1$@ LaunchDaemon (код 5 / EIO). %2$@",
            zhHans: "LaunchDaemon %1$@ 失败（代码 5 / EIO）。%2$@",
            fa: "خطا در %1$@ LaunchDaemon (کد 5 / EIO). %2$@"
        ),
        "error.daemon_action": Translation(
            en: "Failed to perform LaunchDaemon %1$@: %2$@",
            ru: "Ошибка %1$@ LaunchDaemon: %2$@",
            zhHans: "LaunchDaemon %1$@ 失败：%2$@",
            fa: "خطا در %1$@ LaunchDaemon: %2$@"
        ),
        "error.osascript_exit": Translation(
            en: "osascript exited with code %@",
            ru: "osascript завершился с кодом %@",
            zhHans: "osascript 退出，代码 %@",
            fa: "osascript با کد %@ خارج شد"
        ),
        "status.app_rule_exists": Translation(
            en: "A rule for “%@” is already added",
            ru: "Правило для «%@» уже добавлено",
            zhHans: "“%@”的规则已添加",
            fa: "قانونی برای «%@» از قبل اضافه شده است"
        ),
        "status.app_rule_added": Translation(
            en: "Rule for “%@” added",
            ru: "Добавлено правило для «%@»",
            zhHans: "已添加“%@”的规则",
            fa: "قانون برای «%@» اضافه شد"
        ),
        "rules.validation.enter_domain_ip": Translation(
            en: "Enter a domain or IP address",
            ru: "Введите домен или IP-адрес",
            zhHans: "请输入域名或 IP 地址",
            fa: "دامنه یا نشانی IP را وارد کنید"
        ),
        "rules.validation.invalid_ip_cidr": Translation(
            en: "Invalid IP address or CIDR",
            ru: "Некорректный IP-адрес или CIDR",
            zhHans: "IP 地址或 CIDR 无效",
            fa: "نشانی IP یا CIDR نامعتبر است"
        ),
        "rules.validation.unsupported_scheme": Translation(
            en: "Use an http:// or https:// link, or enter just a domain",
            ru: "Поддерживаются ссылки http:// и https:// или просто домен",
            zhHans: "请使用 http:// 或 https:// 链接，或直接输入域名",
            fa: "از پیوند http:// یا https:// استفاده کنید، یا فقط دامنه وارد کنید"
        ),
        "rules.validation.enter_domain": Translation(
            en: "Enter a domain, for example 2ip.ru",
            ru: "Введите домен, например 2ip.ru",
            zhHans: "请输入域名，例如 2ip.ru",
            fa: "دامنه را وارد کنید، مثلاً 2ip.ru"
        ),
        "rules.validation.no_login": Translation(
            en: "Enter only the domain, without a username",
            ru: "Укажите только домен без логина",
            zhHans: "只输入域名，不要包含用户名",
            fa: "فقط دامنه را بدون نام کاربری وارد کنید"
        ),
        "rules.validation.port_in_advanced": Translation(
            en: "Specify a port in the “Advanced…” editor",
            ru: "Порт укажите в «Расширенном…» редакторе",
            zhHans: "请在“高级…”编辑器中指定端口",
            fa: "پورت را در ویرایشگر «پیشرفته…» مشخص کنید"
        ),
        "rules.validation.spaces": Translation(
            en: "A domain must not contain spaces",
            ru: "Домен не должен содержать пробелы",
            zhHans: "域名不能包含空格",
            fa: "دامنه نباید فاصله داشته باشد"
        ),
        "rules.validation.too_long": Translation(
            en: "The domain is too long",
            ru: "Слишком длинный домен",
            zhHans: "域名过长",
            fa: "دامنه بیش از حد طولانی است"
        ),
        "rules.validation.need_zone": Translation(
            en: "Enter a domain with a zone, for example 2ip.ru",
            ru: "Введите домен с зоной, например 2ip.ru",
            zhHans: "请输入带顶级域的域名，例如 2ip.ru",
            fa: "دامنه را همراه با پسوند وارد کنید، مثلاً 2ip.ru"
        ),
        "rules.validation.check_domain": Translation(
            en: "Check the domain, for example 2ip.ru or *.openai.com",
            ru: "Проверьте домен: например, 2ip.ru или *.openai.com",
            zhHans: "请检查域名，例如 2ip.ru 或 *.openai.com",
            fa: "دامنه را بررسی کنید، مثلاً 2ip.ru یا *.openai.com"
        ),
        "rules.validation.mask_prefix": Translation(
            en: "Wildcards are supported only at the beginning: *.example.com",
            ru: "Маска поддерживается только в начале: *.example.com",
            zhHans: "通配符只能放在开头：*.example.com",
            fa: "نویسهٔ عام فقط در ابتدا پشتیبانی می‌شود: *.example.com"
        ),
        "error.subscription_url": Translation(
            en: "Enter a valid HTTP(S) subscription URL",
            ru: "Введите корректный HTTP(S) URL подписки",
            zhHans: "请输入有效的 HTTP(S) 订阅 URL",
            fa: "یک URL معتبر HTTP(S) برای اشتراک وارد کنید"
        ),
        "error.subscription_no_url": Translation(
            en: "Subscription “%@” does not have a valid URL to refresh",
            ru: "У подписки «%@» нет корректного URL для обновления",
            zhHans: "订阅“%@”没有可用于刷新的有效 URL",
            fa: "اشتراک «%@» URL معتبری برای به‌روزرسانی ندارد"
        ),
        "error.subscription_refresh": Translation(
            en: "Failed to refresh “%@”: %@",
            ru: "Не удалось обновить «%@»: %@",
            zhHans: "无法刷新“%@”：%@",
            fa: "به‌روزرسانی «%@» ناموفق بود: %@"
        ),
        "status.subscription_refreshed": Translation(
            en: "Subscription “%@” updated (%@ servers)",
            ru: "Подписка «%@» обновлена (%@ серверов)",
            zhHans: "订阅“%@”已更新（%@ 台服务器）",
            fa: "اشتراک «%@» به‌روزرسانی شد (%@ سرور)"
        ),
        "status.subscription_added": Translation(
            en: "Subscription added, loading servers…",
            ru: "Подписка добавлена, загружаю серверы…",
            zhHans: "订阅已添加，正在加载服务器…",
            fa: "اشتراک اضافه شد، در حال بارگذاری سرورها…"
        ),
        "error.no_subscriptions_to_refresh": Translation(
            en: "No subscriptions with a URL to refresh",
            ru: "Нет подписок с URL для обновления",
            zhHans: "没有可刷新的 URL 订阅",
            fa: "هیچ اشتراکی با URL برای به‌روزرسانی وجود ندارد"
        ),
        "error.clipboard_empty": Translation(
            en: "The clipboard is empty or contains no text",
            ru: "Буфер обмена пуст или не содержит текста",
            zhHans: "剪贴板为空或不包含文本",
            fa: "کلیپ‌بورد خالی است یا متنی ندارد"
        ),
        "panel.import_subscription_title": Translation(
            en: "Import a subscription, URI, Clash YAML, sing-box JSON, or .conf",
            ru: "Импорт подписки, URI, Clash YAML, sing-box JSON или .conf",
            zhHans: "导入订阅、URI、Clash YAML、sing-box JSON 或 .conf",
            fa: "واردکردن اشتراک، URI، Clash YAML، sing-box JSON یا .conf"
        ),
        "error.read_file": Translation(
            en: "Failed to read the file: %@",
            ru: "Не удалось прочитать файл: %@",
            zhHans: "无法读取文件：%@",
            fa: "خواندن فایل ناموفق بود: %@"
        ),
        "status.subscription_deleted": Translation(
            en: "Subscription deleted",
            ru: "Подписка удалена",
            zhHans: "订阅已删除",
            fa: "اشتراک حذف شد"
        ),
        "status.active_server": Translation(
            en: "Active server: %@",
            ru: "Активный сервер: %@",
            zhHans: "活动服务器：%@",
            fa: "سرور فعال: %@"
        ),
        "status.switched_best_server": Translation(
            en: "Switched to best server: %1$@ (%2$@ ms)",
            ru: "Переключено на лучший сервер: %1$@ (%2$@ мс)",
            zhHans: "已切换到最佳服务器：%1$@（%2$@ 毫秒）",
            fa: "به بهترین سرور تغییر یافت: %1$@ (%2$@ میلی‌ثانیه)"
        ),
        "error.switch_server": Translation(
            en: "Failed to switch server: %@",
            ru: "Не удалось переключить сервер: %@",
            zhHans: "无法切换服务器：%@",
            fa: "تغییر سرور ناموفق بود: %@"
        ),
        "status.auto_selected": Translation(
            en: "Auto (fastest): %@",
            ru: "Авто (быстрейший): %@",
            zhHans: "自动（最快）：%@",
            fa: "خودکار (سریع‌ترین): %@"
        ),
        "error.enable_auto": Translation(
            en: "Failed to enable automatic selection: %@",
            ru: "Не удалось включить авто-выбор: %@",
            zhHans: "无法启用自动选择：%@",
            fa: "فعال‌کردن انتخاب خودکار ناموفق بود: %@"
        ),
        "error.import_no_data": Translation(
            en: "No data to import from %@",
            ru: "Нет данных для импорта из %@",
            zhHans: "没有可从%@导入的数据",
            fa: "داده‌ای برای واردکردن از %@ وجود ندارد"
        ),
        "error.import_unrecognized": Translation(
            en: "Could not recognize the data from %@. Supported formats: URI, Base64, Clash YAML, sing-box JSON, WireGuard/AmneziaWG .conf, and subscription URLs.",
            ru: "Не удалось распознать данные из %@. Поддерживаются URI, Base64, Clash YAML, sing-box JSON, WireGuard/AmneziaWG .conf и URL подписки.",
            zhHans: "无法识别来自%@的数据。支持的格式：URI、Base64、Clash YAML、sing-box JSON、WireGuard/AmneziaWG .conf 以及订阅 URL。",
            fa: "داده‌های دریافتی از %@ شناسایی نشد. قالب‌های پشتیبانی‌شده: URI، Base64، Clash YAML، sing-box JSON، WireGuard/AmneziaWG .conf و URL اشتراک."
        ),
        "status.imported_servers": Translation(
            en: "Imported %@ servers",
            ru: "Импортировано серверов: %@",
            zhHans: "已导入 %@ 台服务器",
            fa: "%@ سرور وارد شد"
        ),

        // MARK: IPC & Local Runner
        "ipc.invalid_socket_path": Translation(
            en: "The IPC socket path is too long",
            ru: "Путь к IPC-сокету слишком длинный",
            zhHans: "IPC 套接字路径过长",
            fa: "مسیر سوکت IPC بیش از حد طولانی است"
        ),
        "ipc.daemon_unavailable": Translation(
            en: "The nativevpnd daemon is unavailable",
            ru: "Демон nativevpnd недоступен",
            zhHans: "nativevpnd 守护进程不可用",
            fa: "دیمن nativevpnd در دسترس نیست"
        ),
        "ipc.timeout": Translation(
            en: "Timed out waiting for the daemon response (%@ s)",
            ru: "Превышено время ожидания ответа демона (%@ с)",
            zhHans: "等待守护进程响应超时（%@ 秒）",
            fa: "مهلت انتظار پاسخ دیمن تمام شد (%@ ثانیه)"
        ),
        "ipc.posix": Translation(
            en: "IPC error (%1$@, code %2$@): %3$@",
            ru: "Ошибка IPC (%1$@, код %2$@): %3$@",
            zhHans: "IPC 错误（%1$@，代码 %2$@）：%3$@",
            fa: "خطای IPC (%1$@، کد %2$@): %3$@"
        ),
        "ipc.transport": Translation(
            en: "IPC transport error: %@",
            ru: "Ошибка IPC-транспорта: %@",
            zhHans: "IPC 传输错误：%@",
            fa: "خطای انتقال IPC: %@"
        ),
        "ipc.decoding": Translation(
            en: "Invalid daemon response: %@",
            ru: "Некорректный ответ демона: %@",
            zhHans: "守护进程响应无效：%@",
            fa: "پاسخ دیمن نامعتبر است: %@"
        ),
        "ipc.unexpected": Translation(
            en: "Unexpected daemon response",
            ru: "Неожиданный ответ демона",
            zhHans: "意外的守护进程响应",
            fa: "پاسخ غیرمنتظرهٔ دیمن"
        ),
        "local.binary_not_found": Translation(
            en: "The sing-box binary was not found. Expected paths: app resources, ./build/sing-box, or /Library/Application Support/NativeVPN/bin/sing-box.",
            ru: "Бинарник sing-box не найден. Ожидаемые пути: ресурсы приложения, ./build/sing-box или /Library/Application Support/NativeVPN/bin/sing-box.",
            zhHans: "未找到 sing-box 可执行文件。预期路径：应用资源、./build/sing-box 或 /Library/Application Support/NativeVPN/bin/sing-box。",
            fa: "فایل اجرایی sing-box پیدا نشد. مسیرهای مورد انتظار: منابع برنامه، ./build/sing-box یا /Library/Application Support/NativeVPN/bin/sing-box."
        ),
        "local.launch_failed": Translation(
            en: "Failed to launch local sing-box: %@",
            ru: "Не удалось запустить локальный sing-box: %@",
            zhHans: "无法启动本地 sing-box：%@",
            fa: "راه‌اندازی sing-box محلی ناموفق بود: %@"
        ),
        "local.exit_code": Translation(
            en: "exit code %@",
            ru: "код выхода %@",
            zhHans: "退出代码 %@",
            fa: "کد خروج %@"
        ),
        "local.exited_code": Translation(
            en: "Local sing-box exited with code %@",
            ru: "Локальный sing-box завершился с кодом %@",
            zhHans: "本地 sing-box 已退出，代码 %@",
            fa: "sing-box محلی با کد %@ خارج شد"
        ),
        "proxy.list_failed": Translation(
            en: "Failed to list network services: %@",
            ru: "Не удалось получить список сетевых сервисов: %@",
            zhHans: "无法获取网络服务列表：%@",
            fa: "دریافت فهرست سرویس‌های شبکه ناموفق بود: %@"
        ),
        "proxy.no_services": Translation(
            en: "No macOS network services were found",
            ru: "Сетевые сервисы macOS не найдены",
            zhHans: "未找到 macOS 网络服务",
            fa: "هیچ سرویس شبکه‌ای در macOS پیدا نشد"
        ),
        "proxy.admin_required": Translation(
            en: "administrator privileges may be required",
            ru: "возможно, требуются права администратора",
            zhHans: "可能需要管理员权限",
            fa: "ممکن است به دسترسی مدیر نیاز باشد"
        ),
        "proxy.enable_failed": Translation(
            en: "Could not enable the system proxy automatically (%1$@). Set HTTP and SOCKS5 proxy %2$@:%3$@ manually in Network settings.",
            ru: "Не удалось автоматически включить системный прокси (%1$@). Укажите HTTP и SOCKS5 прокси %2$@:%3$@ вручную в настройках сети.",
            zhHans: "无法自动启用系统代理（%1$@）。请在“网络”设置中手动设置 HTTP 和 SOCKS5 代理 %2$@:%3$@。",
            fa: "فعال‌کردن خودکار پروکسی سیستم ممکن نشد (%1$@). پروکسی HTTP و SOCKS5 را به‌صورت دستی روی %2$@:%3$@ در تنظیمات شبکه تنظیم کنید."
        ),
        "proxy.partial": Translation(
            en: "The system proxy was not enabled for all services: %@",
            ru: "Системный прокси включён не для всех сервисов: %@",
            zhHans: "系统代理未对所有服务启用：%@",
            fa: "پروکسی سیستم برای همهٔ سرویس‌ها فعال نشد: %@"
        ),
        "proxy.reset_failed": Translation(
            en: "Failed to reset the system proxy: %@",
            ru: "Не удалось сбросить системный прокси: %@",
            zhHans: "无法重置系统代理：%@",
            fa: "بازنشانی پروکسی سیستم ناموفق بود: %@"
        ),
        // MARK: External Import
        "import.external.menu_title": Translation(
            en: "Import from Other Apps…",
            ru: "Импорт из других приложений…",
            zhHans: "从其他应用导入…",
            fa: "وارد کردن از برنامه‌های دیگر…"
        ),
        "import.external.title": Translation(
            en: "Import from Other Apps & Configs",
            ru: "Импорт из других приложений и конфигов",
            zhHans: "从其他应用和配置导入",
            fa: "وارد کردن از برنامه‌ها و تنظیمات دیگر"
        ),
        "import.external.subtitle": Translation(
            en: "Scan installed macOS VPN clients (Shadowrocket, v2RayTun, V2Box, Clash Verge, ClashX, Mihomo Party, FlClash, Hiddify, v2rayN, Nekoray, sing-box) or choose any YAML / JSON / .conf file or folder.",
            ru: "Сканирует установленные VPN-клиенты на Mac (Shadowrocket, v2RayTun, V2Box, Clash Verge, ClashX, Mihomo Party, FlClash, Hiddify, v2rayN, Nekoray, sing-box) или любой файл / папку YAML, JSON, .conf.",
            zhHans: "扫描已安装的 macOS VPN 客户端（Shadowrocket、v2RayTun、V2Box、Clash Verge、ClashX、Mihomo Party、FlClash、Hiddify、v2rayN、Nekoray、sing-box），或选择任意 YAML / JSON / .conf 文件或文件夹。",
            fa: "کلاینت‌های VPN نصب‌شده روی مک (Shadowrocket، v2RayTun، V2Box، Clash Verge، ClashX، Mihomo Party، FlClash، Hiddify، v2rayN، Nekoray، sing-box) یا هر فایل/پوشهٔ YAML، JSON، .conf را اسکن می‌کند."
        ),
        "import.external.rescan": Translation(
            en: "Rescan",
            ru: "Пересканировать",
            zhHans: "重新扫描",
            fa: "اسکن مجدد"
        ),
        "import.external.choose_file": Translation(
            en: "Choose File or Folder…",
            ru: "Выбрать файл или папку…",
            zhHans: "选择文件或文件夹…",
            fa: "انتخاب فایل یا پوشه…"
        ),
        "import.external.scanning": Translation(
            en: "Scanning installed apps…",
            ru: "Сканирование установленных приложений…",
            zhHans: "正在扫描已安装的应用…",
            fa: "در حال اسکن برنامه‌های نصب‌شده…"
        ),
        "import.external.empty_title": Translation(
            en: "No external VPN configs found automatically",
            ru: "Конфиги других VPN-приложений не найдены автоматически",
            zhHans: "未自动检测到其他 VPN 应用配置",
            fa: "تنظیمات برنامهٔ VPN دیگری به‌صورت خودکار پیدا نشد"
        ),
        "import.external.empty_description": Translation(
            en: "Use \"Choose File or Folder…\" to import a Clash YAML, sing-box / Xray JSON, Shadowrocket / Surge .conf, WireGuard .conf, or URI list.",
            ru: "Нажмите «Выбрать файл или папку…», чтобы импортировать Clash YAML, sing-box / Xray JSON, Shadowrocket / Surge .conf, WireGuard .conf или список ссылок.",
            zhHans: "点击“选择文件或文件夹…”以导入 Clash YAML、sing-box / Xray JSON、Shadowrocket / Surge .conf、WireGuard .conf 或节点链接列表。",
            fa: "برای وارد کردن Clash YAML، sing-box / Xray JSON، Shadowrocket / Surge .conf، WireGuard .conf یا فهرست لینک‌ها، «انتخاب فایل یا پوشه…» را بزنید."
        ),
        "import.external.section.subscriptions": Translation(
            en: "Subscriptions",
            ru: "Подписки",
            zhHans: "订阅",
            fa: "اشتراک‌ها"
        ),
        "import.external.section.nodes": Translation(
            en: "Servers",
            ru: "Серверы",
            zhHans: "服务器",
            fa: "سرورها"
        ),
        "import.external.section.host_rules": Translation(
            en: "Domain & IP Rules",
            ru: "Правила доменов и IP",
            zhHans: "域名与 IP 规则",
            fa: "قوانین دامنه و IP"
        ),
        "import.external.section.app_rules": Translation(
            en: "App & Process Rules",
            ru: "Правила приложений и процессов",
            zhHans: "应用与进程规则",
            fa: "قوانین برنامه‌ها و پردازش‌ها"
        ),
        "import.external.select_all": Translation(
            en: "Select All",
            ru: "Выбрать всё",
            zhHans: "全选",
            fa: "انتخاب همه"
        ),
        "import.external.deselect_all": Translation(
            en: "Deselect All",
            ru: "Снять всё",
            zhHans: "取消全选",
            fa: "لغو انتخاب همه"
        ),
        "import.external.apply_button": Translation(
            en: "Import (%@)",
            ru: "Импортировать (%@)",
            zhHans: "导入（%@）",
            fa: "وارد کردن (%@)"
        ),
        "import.external.summary": Translation(
            en: "Imported: %1$@ subs, %2$@ servers, %3$@ host rules, %4$@ app rules",
            ru: "Импортировано: %1$@ подписок, %2$@ серверов, %3$@ правил доменов, %4$@ правил приложений",
            zhHans: "已导入：%1$@ 个订阅、%2$@ 个服务器、%3$@ 条域名规则、%4$@ 条应用规则",
            fa: "وارد شد: %1$@ اشتراک، %2$@ سرور، %3$@ قانون دامنه، %4$@ قانون برنامه"
        ),
        "import.external.nothing_added": Translation(
            en: "All selected items already exist in Native.",
            ru: "Все выбранные элементы уже есть в Native.",
            zhHans: "所有选中项已存在于 Native 中。",
            fa: "همهٔ موارد انتخاب‌شده از قبل در Native وجود دارند."
        ),
        "rules.compact": Translation(
            en: "Group Rules",
            ru: "Сгруппировать",
            zhHans: "合并规则",
            fa: "گروه‌بندی قوانین"
        ),
        "rules.compact_help": Translation(
            en: "Merge rules of the same type and route target into compact rule folders to save RAM",
            ru: "Объединить однотипные правила с одинаковым маршрутом в компактные папки для экономии RAM",
            zhHans: "将相同类型与路由目标的规则合并为紧凑规则组以节省内存",
            fa: "قوانین هم‌نوع با مسیر یکسان را در پوشه‌های فشرده ادغام می‌کند تا مصرف رم کاهش یابد"
        ),
        "status.rules_compacted": Translation(
            en: "Grouped %1$@ rules into %2$@",
            ru: "Правила сгруппированы: %1$@ → %2$@",
            zhHans: "已将 %1$@ 条规则合并为 %2$@ 条",
            fa: "%1$@ قانون در %2$@ پوشه گروه‌بندی شد"
        ),

        // MARK: Site Checkup
        "checkup.button_help": Translation(
            en: "Network Checkup — DNS leak test, service access, and site diagnostics",
            ru: "Диагностика сети — проверка DNS, доступности сервисов и сайтов",
            zhHans: "网络诊断 — DNS 泄漏检测、服务解锁与站点排查",
            fa: "بررسی شبکه — تست نشت DNS، دسترسی سرویس‌ها و عیب‌یابی سایت"
        ),
        "checkup.title": Translation(
            en: "Network Checkup",
            ru: "Диагностика сети",
            zhHans: "网络诊断",
            fa: "بررسی شبکه"
        ),
        "checkup.subtitle": Translation(
            en: "Check DNS leaks, AI & streaming access, or diagnose a specific site.",
            ru: "Проверка утечки DNS, доступности AI/стриминга и диагностика сайтов.",
            zhHans: "检测 DNS 泄漏、AI 与流媒体解锁状态，或排查单个站点。",
            fa: "بررسی نشت DNS، دسترسی به AI و استریم، یا عیب‌یابی یک سایت."
        ),
        "checkup.placeholder": Translation(
            en: "Domain or URL (e.g. mail.google.com)",
            ru: "Домен или URL (например, mail.google.com)",
            zhHans: "域名或网址（例如 mail.google.com）",
            fa: "دامنه یا نشانی (مثلاً mail.google.com)"
        ),
        "checkup.check_button": Translation(
            en: "Check",
            ru: "Проверить",
            zhHans: "检查",
            fa: "بررسی"
        ),
        "checkup.invalid_host": Translation(
            en: "Enter a valid domain name or URL.",
            ru: "Введите корректный домен или URL.",
            zhHans: "请输入有效的域名或网址。",
            fa: "یک دامنه یا نشانی معتبر وارد کنید."
        ),
        "checkup.running": Translation(
            en: "Checking…",
            ru: "Проверка…",
            zhHans: "正在检查…",
            fa: "در حال بررسی…"
        ),
        "checkup.step.dns": Translation(
            en: "System DNS",
            ru: "Системный DNS",
            zhHans: "系统 DNS",
            fa: "DNS سیستم"
        ),
        "checkup.step.browser": Translation(
            en: "Browser / TUN path",
            ru: "Путь браузера / TUN",
            zhHans: "浏览器 / TUN 路径",
            fa: "مسیر مرورگر / TUN"
        ),
        "checkup.step.proxy": Translation(
            en: "VPN proxy (127.0.0.1:%@)",
            ru: "VPN-прокси (127.0.0.1:%@)",
            zhHans: "VPN 代理 (127.0.0.1:%@)",
            fa: "پروکسی VPN (127.0.0.1:%@)"
        ),
        "checkup.dns.fakeip_active": Translation(
            en: "FakeIP active: %@",
            ru: "FakeIP активен: %@",
            zhHans: "FakeIP 已生效：%@",
            fa: "FakeIP فعال است: %@"
        ),
        "checkup.dns.real_ip": Translation(
            en: "Real IP: %@",
            ru: "Реальный IP: %@",
            zhHans: "真实 IP：%@",
            fa: "IP واقعی: %@"
        ),
        "checkup.dns.fakeip_warning": Translation(
            en: "Real IP returned (%@) while FakeIP is enabled in TUN mode. Try reconnecting or reinstalling the daemon.",
            ru: "Возвращён реальный IP (%@), хотя FakeIP включён в режиме TUN. Попробуйте переподключиться или переустановить демон.",
            zhHans: "TUN 模式下已启用 FakeIP，但返回了真实 IP（%@）。请尝试重连或重新安装守护进程。",
            fa: "با وجود فعال بودن FakeIP در حالت TUN، IP واقعی برگردانده شد (%@). اتصال مجدد یا نصب مجدد دیمن را امتحان کنید."
        ),
        "checkup.dns.failed": Translation(
            en: "DNS lookup failed: %@",
            ru: "Ошибка DNS: %@",
            zhHans: "DNS 解析失败：%@",
            fa: "خطای DNS: %@"
        ),
        "checkup.http.ok": Translation(
            en: "HTTP %1$@ • %2$@ ms",
            ru: "HTTP %1$@ • %2$@ мс",
            zhHans: "HTTP %1$@ • %2$@ 毫秒",
            fa: "HTTP %1$@ • %2$@ میلی‌ثانیه"
        ),
        "checkup.error.timeout": Translation(
            en: "Timeout (%@ ms)",
            ru: "Тайм-аут (%@ мс)",
            zhHans: "超时（%@ 毫秒）",
            fa: "پایان زمان (%@ میلی‌ثانیه)"
        ),
        "checkup.error.dns": Translation(
            en: "DNS error: %@",
            ru: "Ошибка DNS: %@",
            zhHans: "DNS 错误：%@",
            fa: "خطای DNS: %@"
        ),
        "checkup.error.tls": Translation(
            en: "TLS / connection reset: %@",
            ru: "Сброс TLS / соединения: %@",
            zhHans: "TLS / 连接被重置：%@",
            fa: "خطای TLS / قطع اتصال: %@"
        ),
        "checkup.error.connection": Translation(
            en: "Connection error: %@",
            ru: "Ошибка соединения: %@",
            zhHans: "连接错误：%@",
            fa: "خطای اتصال: %@"
        ),
        "checkup.diag.ok": Translation(
            en: "Site is reachable.",
            ru: "Сайт доступен.",
            zhHans: "站点可以正常访问。",
            fa: "سایت در دسترس است."
        ),
        "checkup.diag.tun_conflict": Translation(
            en: "VPN proxy works, but browser/TUN path failed. This usually means a DNS conflict, ISP DNS poisoning, or a Direct routing rule.",
            ru: "VPN-прокси работает, но путь браузера/TUN не отвечает. Обычно это конфликт DNS, подмена DNS провайдером или правило Direct.",
            zhHans: "VPN 代理可用，但浏览器/TUN 路径失败。通常是 DNS 冲突、DNS 污染或误走了直连规则。",
            fa: "پروکسی VPN کار می‌کند، اما مسیر مرورگر/TUN ناموفق بود. معمولاً به دلیل تداخل DNS، آلودگی DNS یا قانون مسیر مستقیم است."
        ),
        "checkup.diag.proxy_failed": Translation(
            en: "The current VPN server cannot reach this site.",
            ru: "Текущий VPN-сервер не может открыть этот сайт.",
            zhHans: "当前 VPN 服务器无法访问此站点。",
            fa: "سرور فعلی VPN نمی‌تواند به این سایت دسترسی پیدا کند."
        ),
        "checkup.action.add_vpn": Translation(
            en: "Add to VPN",
            ru: "Добавить в VPN",
            zhHans: "加入 VPN",
            fa: "افزودن به VPN"
        ),
        "checkup.action.add_direct": Translation(
            en: "Add to Direct",
            ru: "Добавить в Direct",
            zhHans: "加入直连",
            fa: "افزودن به مستقیم"
        ),
        "checkup.action.reconnect": Translation(
            en: "Reconnect",
            ru: "Переподключить",
            zhHans: "重新连接",
            fa: "اتصال مجدد"
        ),
        "checkup.action.switch_server": Translation(
            en: "Switch to working server",
            ru: "Найти рабочий сервер",
            zhHans: "切换到可用服务器",
            fa: "تغییر به سرور سالم"
        ),
        "checkup.action.done_added_vpn": Translation(
            en: "Added %@ to VPN rules.",
            ru: "%@ добавлен в правила VPN.",
            zhHans: "已将 %@ 加入 VPN 规则。",
            fa: "%@ به قوانین VPN اضافه شد."
        ),
        "checkup.action.done_added_direct": Translation(
            en: "Added %@ to Direct rules.",
            ru: "%@ добавлен в правила Direct.",
            zhHans: "已将 %@ 加入直连规则。",
            fa: "%@ به قوانین مستقیم اضافه شد."
        ),
        "checkup.action.switching": Translation(
            en: "Probing servers for %@…",
            ru: "Поиск сервера для %@…",
            zhHans: "正在为 %@ 探测可用服务器…",
            fa: "در حال بررسی سرورها برای %@…"
        ),
        "checkup.action.reconnecting": Translation(
            en: "Reconnecting…",
            ru: "Переподключение…",
            zhHans: "正在重连…",
            fa: "در حال اتصال مجدد…"
        ),
        "checkup.tab.services_dns": Translation(
            en: "Services & DNS",
            ru: "Сервисы и DNS",
            zhHans: "服务与 DNS",
            fa: "سرویس‌ها و DNS"
        ),
        "checkup.tab.site": Translation(
            en: "Site Checkup",
            ru: "Проверка сайта",
            zhHans: "站点诊断",
            fa: "بررسی سایت"
        ),
        "checkup.run_all": Translation(
            en: "Run Checkup",
            ru: "Проверить всё",
            zhHans: "全部检测",
            fa: "اجرای بررسی"
        ),
        "checkup.recheck": Translation(
            en: "Recheck",
            ru: "Повторить",
            zhHans: "重新检测",
            fa: "بررسی مجدد"
        ),
        "checkup.dns_section": Translation(
            en: "IP & DNS Leak Check",
            ru: "IP и проверка утечки DNS",
            zhHans: "IP 与 DNS 泄漏检测",
            fa: "IP و تست نشت DNS"
        ),
        "checkup.dns.exit_ip": Translation(
            en: "Exit IP",
            ru: "Внешний IP",
            zhHans: "出口 IP",
            fa: "IP خروجی"
        ),
        "checkup.dns.resolvers": Translation(
            en: "DNS Resolver",
            ru: "DNS-резолвер",
            zhHans: "DNS 解析器",
            fa: "حل‌کنندهٔ DNS"
        ),
        "checkup.dns.system_macos": Translation(
            en: "macOS DNS",
            ru: "Системный DNS",
            zhHans: "系统 DNS",
            fa: "DNS سیستم"
        ),
        "checkup.dns.status_safe": Translation(
            en: "No DNS leak",
            ru: "Утечки DNS нет",
            zhHans: "无 DNS 泄漏",
            fa: "بدون نشت DNS"
        ),
        "checkup.dns.status_leak": Translation(
            en: "Possible DNS leak",
            ru: "Возможна утечка DNS",
            zhHans: "可能存在 DNS 泄漏",
            fa: "احتمال نشت DNS"
        ),
        "checkup.dns.status_warn": Translation(
            en: "Check DNS",
            ru: "Проверьте DNS",
            zhHans: "请检查 DNS",
            fa: "DNS را بررسی کنید"
        ),
        "checkup.dns.unavailable": Translation(
            en: "DNS check service unavailable",
            ru: "Сервис проверки DNS недоступен",
            zhHans: "DNS 检测服务不可用",
            fa: "سرویس بررسی DNS در دسترس نیست"
        ),
        "checkup.services_section": Translation(
            en: "Services (AI & Streaming)",
            ru: "Сервисы (AI и стриминг)",
            zhHans: "服务可用性（AI 与流媒体）",
            fa: "سرویس‌ها (هوش مصنوعی و استریم)"
        ),
        "checkup.services_hint": Translation(
            en: "Click a service to diagnose its routing",
            ru: "Нажмите на сервис для детальной проверки",
            zhHans: "点击服务可排查其路由",
            fa: "برای بررسی دقیق روی سرویس کلیک کنید"
        ),
        "checkup.service.ok": Translation(
            en: "Available",
            ru: "Доступен",
            zhHans: "可用",
            fa: "در دسترس"
        ),
        "checkup.service.originals": Translation(
            en: "Originals only",
            ru: "Только Originals",
            zhHans: "仅自制剧",
            fa: "فقط آثار اصلی"
        ),
        "checkup.service.restricted": Translation(
            en: "Restricted",
            ru: "Ограничен",
            zhHans: "受限",
            fa: "محدود شده"
        ),
        "checkup.service.blocked": Translation(
            en: "Blocked",
            ru: "Заблокирован",
            zhHans: "已屏蔽",
            fa: "مسدود"
        ),
        "checkup.service.failed": Translation(
            en: "Unavailable",
            ru: "Недоступен",
            zhHans: "不可用",
            fa: "ناموجود"
        ),
        "checkup.service.timeout": Translation(
            en: "Timeout",
            ru: "Таймаут",
            zhHans: "超时",
            fa: "وقفه زمانی"
        ),
    ]

    private static let automaticCode: String = {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        if preferred.hasPrefix("ru") {
            return "ru"
        }
        if preferred.hasPrefix("zh") {
            return "zh-Hans"
        }
        if preferred.hasPrefix("fa") {
            return "fa"
        }
        return "en"
    }()

    static func resolvedCode(for language: AppLanguage) -> String {
        switch language {
        case .en:
            return "en"
        case .ru:
            return "ru"
        case .zhHans:
            return "zh-Hans"
        case .fa:
            return "fa"
        case .auto:
            return automaticCode
        }
    }

    static func isRTL(_ language: AppLanguage) -> Bool {
        resolvedCode(for: language) == "fa"
    }

    static func t(_ key: String, _ language: AppLanguage) -> String {
        guard let translation = translations[key] else {
            return key
        }
        switch resolvedCode(for: language) {
        case "ru":
            return translation.ru
        case "zh-Hans":
            return translation.zhHans
        case "fa":
            return translation.fa
        default:
            return translation.en
        }
    }

    static func format(
        _ key: String,
        _ language: AppLanguage,
        _ arguments: String...
    ) -> String {
        let template = t(key, language)
        guard !arguments.isEmpty else {
            return template
        }
        return String(
            format: template,
            locale: Locale(identifier: "en_US_POSIX"),
            arguments: arguments
        )
    }

    static func languageDisplayName(
        _ language: AppLanguage,
        in displayLanguage: AppLanguage
    ) -> String {
        switch language {
        case .auto:
            return t("language.auto", displayLanguage)
        case .en:
            return "English"
        case .ru:
            return "Русский"
        case .zhHans:
            return "简体中文"
        case .fa:
            return "فارسی"
        }
    }

    static func ruleSetDisplayName(
        tag: String,
        fallback: String,
        language: AppLanguage
    ) -> String {
        builtInRuleSetDisplayName(tag: tag, language: language) ?? fallback
    }

    static func builtInRuleSetDisplayName(
        tag: String,
        language: AppLanguage
    ) -> String? {
        let key = "ruleset.\(normalizedTag(tag))"
        guard translations[key] != nil else {
            return nil
        }
        return t(key, language)
    }

    static func isBuiltInRuleSet(tag: String) -> Bool {
        translations["ruleset.\(normalizedTag(tag))"] != nil
    }

    static func routingModeName(
        _ mode: RoutingMode,
        _ language: AppLanguage
    ) -> String {
        switch mode {
        case .rule:
            return t("routing.rule", language)
        case .appOnly:
            return t("routing.appOnly", language)
        case .global:
            return t("routing.global", language)
        }
    }

    static func appearanceDisplayName(
        _ appearance: AppAppearance,
        _ language: AppLanguage
    ) -> String {
        switch appearance {
        case .system:
            return t("settings.appearance.system", language)
        case .light:
            return t("settings.appearance.light", language)
        case .dark:
            return t("settings.appearance.dark", language)
        }
    }

    static func serverSortOrderName(
        _ order: ServerSortOrder,
        _ language: AppLanguage
    ) -> String {
        switch order {
        case .original:
            return t("sort.original", language)
        case .pingAsc:
            return t("sort.pingAsc", language)
        case .nameAsc:
            return t("sort.nameAsc", language)
        case .nameDesc:
            return t("sort.nameDesc", language)
        case .proto:
            return t("sort.proto", language)
        }
    }

    static func tunnelModeName(
        _ mode: TunnelMode,
        _ language: AppLanguage
    ) -> String {
        switch mode {
        case .tun:
            return t("tunnel.tun", language)
        case .systemProxy:
            return t("tunnel.systemProxy", language)
        }
    }

    static func hwidModeName(
        _ mode: HWIDMode,
        _ language: AppLanguage
    ) -> String {
        switch mode {
        case .stableHMAC:
            return t("hwid.stableHMAC", language)
        case .perDomainHMAC:
            return t("hwid.perDomainHMAC", language)
        case .rawPlatformUUID:
            return t("hwid.rawPlatformUUID", language)
        case .custom:
            return t("hwid.custom", language)
        case .disabled:
            return t("hwid.disabled", language)
        }
    }

    static func userAgentPresetName(
        _ preset: UserAgentPreset,
        _ language: AppLanguage
    ) -> String {
        switch preset {
        case .nativeVPN, .happ, .v2rayTun, .singBox, .clashMeta:
            return preset.rawValue
        case .custom:
            return t("ua.custom", language)
        }
    }

    static func hostMatchKindName(
        _ kind: HostMatchKind,
        _ language: AppLanguage
    ) -> String {
        switch kind {
        case .domain:
            return t("hostmatch.domain", language)
        case .domainSuffix:
            return t("hostmatch.domainSuffix", language)
        case .domainKeyword:
            return t("hostmatch.domainKeyword", language)
        case .domainRegex:
            return t("hostmatch.domainRegex", language)
        case .ipCIDR:
            return t("hostmatch.ipCIDR", language)
        case .port:
            return t("hostmatch.port", language)
        case .ruleSet:
            return t("hostmatch.ruleSet", language)
        }
    }

    static func appMatchTypeName(
        _ matchType: AppMatchType,
        _ language: AppLanguage
    ) -> String {
        switch matchType {
        case .bundlePrefix(let path):
            return format("appmatch.bundle", language, path)
        case .exactPath(let path):
            return format("appmatch.exactPath", language, path)
        case .processName(let name):
            return format("appmatch.processName", language, name)
        case .systemPreset(let preset):
            return format(
                "appmatch.systemPreset",
                language,
                systemAppPresetName(preset, language)
            )
        }
    }

    static func relatedProcessSourceName(
        _ source: RelatedProcessCandidate.Source,
        _ language: AppLanguage
    ) -> String {
        switch source {
        case .launchAgent:
            return t("apps.related.source.launchAgent", language)
        case .launchDaemon:
            return t("apps.related.source.launchDaemon", language)
        case .privilegedHelper:
            return t("apps.related.source.privilegedHelper", language)
        case .appData:
            return t("apps.related.source.appData", language)
        case .runningChild:
            return t("apps.related.source.runningChild", language)
        }
    }

    static func systemAppPresetName(
        _ preset: SystemAppPreset,
        _ language: AppLanguage
    ) -> String {
        switch preset {
        case .safariWebKit:
            return t("preset.safari.name", language)
        case .urlSessionDaemon:
            return t("preset.urlsession.name", language)
        case .iCloud:
            return t("preset.icloud.name", language)
        case .appStore:
            return t("preset.appstore.name", language)
        }
    }

    static func systemAppPresetWarning(
        _ preset: SystemAppPreset,
        _ language: AppLanguage
    ) -> String {
        switch preset {
        case .safariWebKit:
            return t("preset.safari.warning", language)
        case .urlSessionDaemon:
            return t("preset.urlsession.warning", language)
        case .iCloud:
            return t("preset.icloud.warning", language)
        case .appStore:
            return t("preset.appstore.warning", language)
        }
    }

    private static func normalizedTag(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
