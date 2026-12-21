import AppKit
import Observation

/// What the windows can do: choose the hub, add and remove servers, connect Telegram.
@MainActor @Observable
final class HubController {
    private static let hubKey = "hub"
    private static let lostHostsKey = "lostHosts"
    private static let abandonedHubKey = "abandonedHub"
    private static let backedUpHostsKey = "backedUpHosts"
    private static let countriesKey = "countries"
    private static let pingHostsKey = "pingHosts"
    private static let choresDelay = Duration.seconds(600)
    private static let connectingDelay = Duration.seconds(5)

    let store: MonitorStore
    private(set) var hub: String?
    /// The server being changed. One at a time, because adding two at once would share the registration token.
    private(set) var busyServer: String?
    private(set) var problem: String?
    private(set) var moveStep: HubManager.MoveStep?
    /// Hosts that were off while the hub moved. They still look for the old one.
    private(set) var lostHosts: Set<String> { didSet { defaults.set(Array(lostHosts), forKey: Self.lostHostsKey) } }
    /// Two letters by host name.
    private(set) var countries: [String: String] { didSet { defaults.set(countries, forKey: Self.countriesKey) } }
    /// Hosts whose agent may send a ping.
    private var pingHosts: Set<String> { didSet { defaults.set(Array(pingHosts), forKey: Self.pingHostsKey) } }
    /// Visited once per start, a server that does not answer would otherwise be called all day.
    private var visitedHosts: Set<String> = []
    private(set) var lastBackup: Date?
    private(set) var backupProblem: String?
    private(set) var thresholds: [AlertKind: Double] = [:]
    private(set) var thresholdProblem: String?
    private(set) var isTelegramConnected: Bool?
    private(set) var isTelegramBusy = false
    private(set) var telegramMessage: String?

    private let backups: BackupFolder
    private var chores: Task<Void, Never>?
    private let manager: HubManager
    private let defaults: UserDefaults
    private let strings: @MainActor () -> Strings
    private var client: BeszelClient?
    private var tunnel: HubTunnel?
    private var hubURL: (@Sendable () async throws -> URL)?

    var isConnected: Bool { client != nil }

    /// Where the hub can go. A dead hub cannot list its hosts, the last backup knows them.
    var moveTargets: [String] {
        let isUnknown = store.hosts.isEmpty && store.connection == .unreachable
        return (isUnknown ? defaults.stringArray(forKey: Self.backedUpHostsKey) ?? [] : store.hosts.map(\.name)).filter { $0 != hub }
    }

    init(store: MonitorStore, manager: HubManager = HubManager(), backups: BackupFolder = BackupFolder(), defaults: UserDefaults = .standard, strings: @escaping @MainActor () -> Strings) {
        self.store = store
        self.manager = manager
        self.backups = backups
        self.defaults = defaults
        self.strings = strings
        hub = defaults.string(forKey: Self.hubKey)
        lostHosts = Set(defaults.stringArray(forKey: Self.lostHostsKey) ?? [])
        pingHosts = Set(defaults.stringArray(forKey: Self.pingHostsKey) ?? [])
        countries = defaults.dictionary(forKey: Self.countriesKey) as? [String: String] ?? [:]
        lastBackup = backups.latest?.date
    }

    // MARK: Connection

    func connect() {
        if let test = HubConnection.fromEnvironment() { return use(test.login, test.baseURL) }
        guard let hub else { return }
        do {
            guard let password = try Keychain.password(account: hub) else { throw HubError.message(strings().passwordMissing) }
            let tunnel = HubTunnel(ssh: manager.ssh, host: hub)
            self.tunnel = tunnel
            use(HubLogin(email: HubManager.email, password: password)) { try await tunnel.baseURL() }
            startChores(hub)
        } catch {
            problem = describe(error)
        }
    }

    private func use(_ login: HubLogin, _ baseURL: @escaping @Sendable () async throws -> URL) {
        let client = BeszelClient(login: login, baseURL: baseURL)
        self.client = client
        hubURL = baseURL
        store.connect(client)
    }

    func suspend() { store.stop() }

    /// The old tunnel is usually dead after sleep but takes a while to notice.
    func resume() {
        Task {
            await tunnel?.close()
            store.start()
        }
    }

    // MARK: Chores

    /// What the app does by itself now and then.
    private func startChores(_ hub: String) {
        chores?.cancel()
        chores = Task { [weak self] in
            while !Task.isCancelled {
                guard let isOnline = self.map({ $0.store.connection == .online }) else { return }
                if isOnline {
                    await self?.visitNewHosts()
                    await self?.backUpIfDue(hub)
                }
                try? await Task.sleep(for: isOnline ? Self.choresDelay : Self.connectingDelay)
            }
        }
    }

    /// Prepares the latency checks and finds the country for the flag.
    private func visitNewHosts() async {
        guard busyServer == nil else { return }
        for name in store.hosts.filter({ $0.status == .up }).map(\.name) where !visitedHosts.contains(name) {
            visitedHosts.insert(name)
            do {
                if !pingHosts.contains(name) {
                    try await manager.ssh.call("allow_ping", on: name)
                    pingHosts.insert(name)
                }
                if countries[name] == nil {
                    let code = try await manager.ssh.call("country", on: name)
                    if Locale.Region(code).isISORegion { countries[name] = code }
                }
            } catch { NSLog("Could not prepare \(name): \(error)") }
        }
        do { try await client?.watchLatency(hostIDs: store.hosts.filter { pingHosts.contains($0.name) }.map(\.id)) } catch { NSLog("Latency checks failed: \(error)") }
    }

    func setCountry(_ code: String, of name: String) { countries[name] = code }

    private func backUpIfDue(_ hub: String) async {
        // Without a connection there is nothing to copy, the panel already says so.
        guard let client, busyServer == nil, store.connection == .online, backups.isDue() else { return }
        do {
            try await backups.add { [manager] in try await manager.backUp(hub, client: client, to: $0) }
            defaults.set(store.hosts.map(\.name), forKey: Self.backedUpHostsKey)
            backupProblem = nil
        } catch {
            backupProblem = strings().backupFailed(describe(error))
        }
        lastBackup = backups.latest?.date
    }

    // MARK: Servers

    /// Sets up SSH first when an address is given. Returns whether everything worked.
    func add(name: String, address: String, port: String, password: String) async -> Bool {
        await change(name) {
            if !address.isEmpty { try await enroll(name: name, address: address, port: port, password: password) }
            if client == nil { try await installHub(on: name) }
            try await addToHub(name)
        }
    }

    private func enroll(name: String, address: String, port: String, password: String) async throws {
        guard let server = NewServer(name: name, address: address, port: port) else { throw HubError.message(strings().badNameOrAddress) }
        if try manager.ssh.isConfigured(name) {
            // Left from an earlier attempt, or written by hand.
            let known = try await manager.ssh.address(of: name)
            guard known.hostname == server.hostname, known.port == server.port else { throw HubError.message(strings().nameTaken(name)) }
            if await manager.ssh.logsIn(name) { return }
            // Reinstalled since: the old host key and the lost key are in the way. An entry written by hand is the user's to fix.
            guard !password.isEmpty else { throw HubError.message(strings().passwordNeeded) }
            try await manager.ssh.forget(name)
            guard try !manager.ssh.isConfigured(name) else { throw HubError.message(strings().sshEntryBroken(name)) }
        }
        guard !password.isEmpty else { throw HubError.message(strings().passwordNeeded) }
        guard let askpass = Bundle.main.path(forResource: "askpass", ofType: "sh") else { throw HubError.message("askpass.sh is missing from the app") }
        try await manager.ssh.enroll(server, password: password, askpass: askpass)
    }

    private func installHub(on name: String) async throws {
        let password = Self.newPassword()
        try Keychain.save(password, account: name)
        do {
            try await manager.setUpHub(on: name, password: password)
        } catch {
            Keychain.delete(account: name)
            throw error
        }
        switchHub(to: name)
    }

    private func switchHub(to name: String) {
        hub = name
        defaults.set(name, forKey: Self.hubKey)
        connect()
    }

    /// `fromBackup` continues from the last backup when the old server does not answer. What came after it is lost, so the user has to agree.
    func moveHub(to name: String, fromBackup: Bool) async {
        _ = await change(name) {
            guard let old = hub, old != name, let password = try Keychain.password(account: old) else { throw HubError.message(strings().passwordMissing) }
            let oldTunnel = tunnel, backup = fromBackup ? backups.latest?.file : nil
            try Keychain.save(password, account: name)
            store.stop()
            defer { moveStep = nil }
            let failures: [String: String]
            do {
                failures = try await manager.move(from: old, to: name, backup: backup, connect: {
                    switchHub(to: name)
                    await oldTunnel?.close()
                    Keychain.delete(account: old)
                    guard let client else { throw HubError.message(strings().passwordMissing) }
                    return client
                }, report: { moveStep = $0 })
            } catch {
                if hub == old { Keychain.delete(account: name) }
                store.start()
                throw error
            }
            lostHosts = Set(failures.keys)
            defaults.set(failures[old] == nil ? nil : old, forKey: Self.abandonedHubKey)
            await store.refresh()
            if !failures.isEmpty { throw HubError.message(strings().hostsLeftBehind(failures.values.sorted().joined(separator: "\n"))) }
        }
    }

    func reconnect(_ host: MonitoredHost) async {
        _ = await change(host.name) {
            guard let client, let hub else { return }
            try await removeAbandonedHub(on: host.name)
            try await manager.reconnect(host, hub: hub, client: client)
            lostHosts.remove(host.name)
            await store.refresh()
        }
    }

    func remove(_ host: MonitoredHost) async {
        _ = await change(host.name) {
            guard let client, let hub else { return }
            // A server that stays dead must still be removable.
            try? await removeAbandonedHub(on: host.name)
            let (leftover, keptKey) = try await manager.remove(host, hub: hub, client: client)
            lostHosts.remove(host.name)
            pingHosts.remove(host.name)
            visitedHosts.remove(host.name)
            countries[host.name] = nil
            await store.refresh()
            if let leftover { throw HubError.message(strings().agentLeftBehind(leftover)) }
            if keptKey { throw HubError.message(strings().keyKept) }
        }
    }

    /// A hub that was restored elsewhere starts again when its old server is back.
    private func removeAbandonedHub(on name: String) async throws {
        guard defaults.string(forKey: Self.abandonedHubKey) == name else { return }
        try await manager.ssh.call("remove_hub", on: name)
        defaults.removeObject(forKey: Self.abandonedHubKey)
    }

    private func addToHub(_ name: String) async throws {
        guard let client, let hub else { return }
        try await manager.add(name, hub: hub, client: client)
        pingHosts.insert(name)
        await store.refresh()
    }

    private func change(_ name: String, _ work: () async throws -> Void) async -> Bool {
        guard busyServer == nil else { return false }
        busyServer = name
        problem = nil
        do { try await work() } catch { problem = describe(error) }
        busyServer = nil
        Task { await visitNewHosts() }
        return problem == nil
    }

    private static func newPassword() -> String {
        let characters = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        return String((0..<32).map { _ in characters.randomElement()! })
    }

    // MARK: Alert thresholds

    func loadThresholds() async {
        guard let client, store.connection == .online else { return }
        do {
            thresholds = try await client.thresholds()
            thresholdProblem = nil
        } catch { thresholdProblem = describe(error) }
    }

    func setThreshold(_ kind: AlertKind, _ percent: Double) async {
        guard let client else { return }
        do {
            try await client.setThreshold(kind, percent, hostIDs: store.hosts.map(\.id))
            thresholds[kind] = percent
            thresholdProblem = nil
        } catch { thresholdProblem = describe(error) }
    }

    // MARK: Telegram

    func loadTelegram() async {
        guard let client else { return }
        do { isTelegramConnected = try await client.notificationAddresses().contains { $0.hasPrefix("telegram://") } } catch { telegramMessage = describe(error) }
    }

    func connectTelegram(token: String) async {
        await changeTelegram { client in
            let address: String?
            do { address = try await Telegram.address(botToken: token) } catch HubError.badResponse(status: 401), HubError.badResponse(status: 404) {
                throw HubError.message(strings().telegramBadToken)
            }
            guard let address else { throw HubError.message(strings().telegramNoChat) }
            try await client.sendTest(to: address)
            try await client.saveNotificationAddresses([address])
            isTelegramConnected = true
            telegramMessage = strings().telegramTestSent
        }
    }

    func testTelegram() async {
        await changeTelegram { client in
            for address in try await client.notificationAddresses() { try await client.sendTest(to: address) }
            telegramMessage = strings().telegramTestSent
        }
    }

    func disconnectTelegram() async {
        await changeTelegram { client in
            try await client.saveNotificationAddresses([])
            isTelegramConnected = false
        }
    }

    private func changeTelegram(_ work: (BeszelClient) async throws -> Void) async {
        guard let client, !isTelegramBusy else { return }
        isTelegramBusy = true
        telegramMessage = nil
        do { try await work(client) } catch { telegramMessage = describe(error) }
        isTelegramBusy = false
    }

    // MARK: Beszel in the browser

    func openBeszel() async {
        do {
            guard let hubURL else { return }
            NSWorkspace.shared.open(try await hubURL())
        } catch { NSLog("Could not open Beszel: \(error)") }
    }

    func copyPassword() {
        guard let hub, let password = try? Keychain.password(account: hub) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(password, forType: .string)
        // Asks clipboard managers not to keep it.
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }

    private func describe(_ error: Error) -> String {
        NSLog("\(error)")
        return switch error {
        case HubError.message(let text), HubError.tunnelFailed(let text): text
        case HubError.badResponse(let status): strings().unexpectedAnswer(status)
        default: error.localizedDescription
        }
    }
}
