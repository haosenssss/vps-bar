import Foundation

enum Language: String, CaseIterable, Sendable {
    case english = "en", chinese = "zh"

    var name: String { self == .english ? "English" : "简体中文" }
}

struct Strings {
    let language: Language
    init(_ language: Language) { self.language = language }

    private func pick(_ english: String, _ chinese: String) -> String { language == .english ? english : chinese }

    func duration(_ seconds: TimeInterval) -> String {
        let value = max(0, Int(seconds))
        switch value {
        case ..<60: return pick("\(value)s", "\(value) 秒")
        case ..<3600: return pick("\(value / 60) min", "\(value / 60) 分钟")
        case ..<86_400: return pick("\(value / 3600)h", "\(value / 3600) 小时")
        default: return pick("\(value / 86_400)d", "\(value / 86_400) 天")
        }
    }

    func online(_ count: Int) -> String { pick(count == 1 ? "1 host online" : "\(count) hosts online", "\(count) 台在线") }
    func offline(_ count: Int) -> String { pick(count == 1 ? "1 host offline" : "\(count) hosts offline", "\(count) 台离线") }
    func alerting(_ count: Int) -> String { pick(count == 1 ? "1 host has an alert" : "\(count) hosts have alerts", "\(count) 台有报警") }
    func updated(_ ago: TimeInterval) -> String { pick("Updated \(duration(ago)) ago", "\(duration(ago))前更新") }
    func lastData(_ ago: TimeInterval) -> String { pick("Last data \(duration(ago)) ago", "数据停在 \(duration(ago))前") }
    func offlineFor(_ time: TimeInterval) -> String { pick("Offline \(duration(time))", "离线 \(duration(time))") }
    func ago(_ time: TimeInterval) -> String { pick("\(duration(time)) ago", "\(duration(time))前") }

    var hubUnreachable: String { pick("Hub unreachable", "连不上主程序") }
    var connecting: String { pick("Connecting", "正在连接") }
    var noHub: String { pick("No hub yet", "还没有主程序") }
    var noHosts: String { pick("No hosts yet", "还没有主机") }
    var noHistory: String { pick("No history yet", "还没有历史数据") }
    var historyFailed: String { pick("Could not load history", "历史数据加载失败") }
    var offlineNow: String { pick("Offline", "离线") }
    var paused: String { pick("Paused", "已暂停") }
    var pending: String { pick("Waiting for data", "等待数据") }
    var pinned: String { pick("Pinned", "已固定") }
    var cpu: String { "CPU" }
    var memory: String { pick("Memory", "内存") }
    var disk: String { pick("Disk", "硬盘") }
    var network: String { pick("Network", "网络") }
    func name(_ metric: Metric) -> String {
        switch metric {
        case .cpu: cpu
        case .memory: memory
        case .disk: disk
        case .network: network
        }
    }
    func name(_ carrier: Carrier) -> String {
        switch carrier {
        case .telecom: pick("China Telecom", "电信")
        case .unicom: pick("China Unicom", "联通")
        case .mobile: pick("China Mobile", "移动")
        }
    }
    var loss: String { pick("Packet loss", "丢包") }
    var live: String { pick("Live", "实时") }
    var country: String { pick("Country", "国家或地区") }
    func onlineFor(_ time: TimeInterval) -> String { pick("Up \(duration(time))", "在线 \(duration(time))") }
    var download: String { pick("Download", "下载") }
    var upload: String { pick("Upload", "上传") }
    var now: String { pick("Now", "现在") }
    var settings: String { pick("Settings", "设置") }
    var quit: String { pick("Quit", "退出") }
    var appearance: String { pick("Appearance", "外观") }
    var color: String { pick("Color", "配色") }
    var openAtLogin: String { pick("Open at login", "登录时打开") }
    var loginItemFailed: String { pick("macOS refused the change. Try System Settings, Login Items.", "系统没有允许这项更改，请到系统设置的登录项里修改。") }
    var alertThresholds: String { pick("Alert thresholds", "报警阈值") }
    var alertThresholdsHelp: String { pick("All hosts, after 10 minutes above", "对所有主机生效，超过 10 分钟后报警") }
    var beszelHelp: String { pick("More alerts. Log in as \(HubManager.email)", "更多报警设置，登录名 \(HubManager.email)") }
    func name(_ kind: AlertKind) -> String {
        switch kind {
        case .cpu: cpu
        case .memory: memory
        case .disk: disk
        }
    }
    var openBeszel: String { pick("Open Beszel", "打开 Beszel") }
    var hub: String { pick("Hub", "主程序") }
    var hubLocation: String { pick("Hub location", "主程序位置") }
    func moveQuestion(_ name: String) -> String {
        pick("Move the hub to \(name)? History and alert settings move with it. Monitoring pauses for a few minutes.", "把主程序搬到 \(name)？历史数据和报警设置会一起搬过去，监控会中断几分钟。")
    }
    func restoreQuestion(from old: String, to new: String, age: TimeInterval) -> String {
        pick("\(old) does not answer. Start the hub on \(new) from the backup made \(ago(age))? Newer history is lost. When \(old) is back, choose Reconnect for it in Add host.", "\(old) 没有响应。用\(ago(age))的备份在 \(new) 上启动主程序？备份之后的历史数据会丢失。\(old) 恢复后，请在添加主机窗口里点它的重新连接。")
    }
    var restoreHub: String { pick("Restore hub", "从备份恢复") }
    func lastBackup(_ age: TimeInterval?) -> String {
        guard let age else { return pick("No backup on this Mac yet", "这台 Mac 上还没有备份") }
        return pick("Backed up to this Mac \(ago(age))", "\(ago(age))备份到这台 Mac")
    }
    func backupFailed(_ reason: String) -> String { pick("The daily backup failed. \(reason)", "每日备份失败。\(reason)") }
    var moveHub: String { pick("Move hub", "开始搬迁") }
    var cancel: String { pick("Cancel", "取消") }
    var reconnect: String { pick("Reconnect", "重新连接") }
    var noOtherHost: String { pick("Add another host to be able to move it", "再添加一台主机后才能更换") }
    func hostsLeftBehind(_ reasons: String) -> String {
        pick("The hub moved, but some hosts could not follow. Open Add host and choose Reconnect when they are back.\n\(reasons)", "主程序已搬好，但有主机没跟上。等它们恢复后，在添加主机窗口里点重新连接。\n\(reasons)")
    }
    func describe(_ step: HubManager.MoveStep) -> String {
        switch step {
        case .copying: pick("Copying the data", "正在复制数据")
        case .starting: pick("Starting the hub", "正在启动主程序")
        case .reconnecting(let name): pick("Reconnecting \(name)", "正在重新连接 \(name)")
        }
    }
    var hubHelp: String { pick("Stores history and sends alerts", "保存历史数据并发送报警") }
    var setUpHub: String { pick("Set up", "开始设置") }
    var chooseHubHelp: String {
        pick("The first server becomes the hub. It stores the history and sends the alerts, so use one that is always on.", "第一台服务器会放主程序。它负责保存历史数据和发送报警，所以要用一台一直开着的。")
    }
    var hosts: String { pick("Hosts", "主机") }
    var addHost: String { pick("Add host", "添加主机") }
    var add: String { pick("Add", "添加") }
    var remove: String { pick("Remove", "移除") }
    var working: String { pick("Working", "正在处理") }
    var addHostHelp: String {
        pick("If ssh with this name already works, the name is enough. Otherwise the password is used once to install a key.", "如果已经能用这个名字 ssh 登录，只填名字就行。否则会用一次密码来安装密钥，密码不会保存。")
    }
    var serverName: String { pick("Name", "名字") }
    var serverAddress: String { pick("IP address", "IP 地址") }
    var sshPort: String { pick("SSH port", "SSH 端口") }
    var rootPassword: String { pick("Root password", "root 密码") }
    var badNameOrAddress: String { pick("Use letters, digits, dots and dashes for the name, an IP address or host name, and a port from 1 to 65535", "名字只能用字母、数字、点和横线。地址填 IP 或域名，端口填 1 到 65535") }
    func nameTaken(_ name: String) -> String { pick("\(name) is already another server in your SSH config", "SSH 配置里的 \(name) 已经是另一台服务器") }
    func sshEntryBroken(_ name: String) -> String { pick("ssh \(name) no longer works, maybe the server was reinstalled. Fix or delete its entry in ~/.ssh/config, then try again.", "ssh \(name) 已经连不上了，可能是服务器重装过。请修改或删掉 ~/.ssh/config 里它的配置，再试一次。") }
    var passwordNeeded: String { pick("Enter the root password to set up this server", "请填写 root 密码，用来设置这台服务器") }
    func removeQuestion(_ name: String) -> String { pick("Remove \(name)?", "移除 \(name)？") }
    var removeHelp: String { pick("Its history is deleted, the agent is uninstalled, and the SSH entry and key VPS Bar added for it are removed.", "它的历史数据会被删除，服务器上的采集程序会卸载，VPS Bar 为它添加的 SSH 配置和密钥也会删掉。") }
    var keyKept: String { pick("Removed. Its SSH key and entry stay, because the server does not let root log in with a password and you would be locked out.", "已移除。它的 SSH 密钥和配置保留了：这台服务器不允许 root 用密码登录，删掉的话你就登不上了。") }
    func agentLeftBehind(_ reason: String) -> String { pick("Removed, but its agent could not be uninstalled. \(reason)", "已移除，但服务器上的采集程序没能卸载。\(reason)") }
    var passwordMissing: String { pick("The hub password is missing from the keychain", "钥匙串里找不到主程序的密码") }
    func unexpectedAnswer(_ status: Int) -> String { pick("The hub answered with status \(status)", "主程序返回了状态码 \(status)") }
    var telegram: String { pick("Telegram alerts", "Telegram 报警") }
    var telegramHelp: String { pick("Create a bot with @BotFather, send it any message, then paste its token.", "用 @BotFather 建一个机器人，给它发一条消息，再把 token 粘贴到这里。") }
    var telegramConnected: String { pick("Connected", "已连接") }
    var telegramBadToken: String { pick("Telegram does not know this token", "Telegram 不认识这个 token") }
    var telegramNoChat: String { pick("Send your bot a message in Telegram first, then try again", "请先在 Telegram 里给机器人发一条消息，然后再试") }
    var telegramTestSent: String { pick("Test message sent", "测试消息已发送") }
    var botToken: String { pick("Bot token", "机器人 token") }
    var connect: String { pick("Connect", "连接") }
    var disconnect: String { pick("Disconnect", "断开") }
    var sendTest: String { pick("Send test", "发送测试") }
    var copyPassword: String { pick("Copy password", "复制密码") }
    var languageLabel: String { pick("Language", "语言") }

    func name(_ range: TimeRange) -> String {
        switch range {
        case .hour: pick("1h", "1 小时")
        case .day: pick("24h", "24 小时")
        case .week: pick("7d", "7 天")
        }
    }

    func start(of range: TimeRange) -> String { pick("\(name(range)) ago", "\(name(range))前") }

    func name(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: pick("System", "跟随系统")
        case .light: pick("Light", "浅色")
        case .dark: pick("Dark", "深色")
        }
    }

    func name(_ palette: Palette) -> String {
        switch palette {
        case .clay: pick("Clay", "陶土")
        case .rose: pick("Rose", "玫瑰")
        case .plum: pick("Plum", "梅紫")
        case .indigo: pick("Indigo", "靛蓝")
        case .ocean: pick("Ocean", "海蓝")
        case .teal: pick("Teal", "青绿")
        case .moss: pick("Moss", "苔绿")
        case .mono: pick("Mono", "素灰")
        }
    }
}
