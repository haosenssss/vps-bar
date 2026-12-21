import Foundation

/// Installs and removes what the servers need.
struct HubManager: Sendable {
    /// Existing hubs and their backups have this account, so it stays although the app got a new name.
    static let email = "admin@hostmonitor.local"
    private static let appearTimeout: TimeInterval = 90
    private static let archivePath = "/var/lib/beszel-move.tar.gz"
    private static let dataFolder = "var/lib/beszel/beszel_data/"

    var ssh = SSH()

    func setUpHub(on name: String, password: String) async throws {
        try await ssh.call("install_hub", on: name, ["EMAIL": Self.email, "PASSWORD": password])
    }

    func add(_ name: String, hub: String, client: BeszelClient) async throws {
        let address = try await ssh.address(of: name), hubAddress = try await ssh.address(of: hub)
        let isHub = address.hostname == hubAddress.hostname && address.port == hubAddress.port
        let hubKey = try await client.publicKey()
        // Outside the cleanup below: this refuses a server that already has an agent, which must stay untouched.
        let publicKey = try await ssh.call("prepare_host", on: name)
        do {
            if !isHub { try await connect(name, publicKey: publicKey, hub: hub, hubAddress: hubAddress) }
            let token = try await client.openEnrollment()
            try await ssh.call("install_agent", on: name, ["NAME": name, "HUB_KEY": hubKey, "TOKEN": token, "IS_HUB": isHub ? "yes" : "no"])
            try await client.createAlerts(hostID: try await waitForHost(name, client: client))
            try await client.closeEnrollment()
        } catch {
            // Leaves nothing behind, so the next attempt starts clean. The first error is the one to report.
            try? await client.closeEnrollment()
            _ = try? await ssh.call("remove_agent", on: name)
            if !isHub { _ = try? await ssh.call("revoke_host", on: hub, ["NAME": name]) }
            throw error
        }
    }

    private func connect(_ name: String, publicKey: String, hub: String, hubAddress: SSHAddress) async throws {
        let hostKey = try await ssh.call("allow_host", on: hub, ["NAME": name, "PUBLIC_KEY": publicKey])
        try await ssh.call("install_tunnel", on: name, ["HUB_ADDRESS": hubAddress.hostname, "HUB_SSH_PORT": hubAddress.port, "HUB_HOST_KEY": hostKey])
    }

    private func waitForHost(_ name: String, client: BeszelClient) async throws -> String {
        let deadline = Date.now.addingTimeInterval(Self.appearTimeout)
        while Date.now < deadline {
            if let host = try await client.hosts().first(where: { $0.name == name && $0.status == .up }) { return host.id }
            try await Task.sleep(for: .seconds(2))
        }
        throw HubError.message("\(name): the agent did not reach the hub")
    }

    enum MoveStep: Sendable { case copying, starting, reconnecting(String) }

    /// Copies the running hub to this Mac, in the form `install_hub` continues from.
    func backUp(_ hub: String, client: BeszelClient, to file: URL) async throws {
        let zip = FileManager.default.temporaryDirectory.appending(path: "hub-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        try await client.createBackup()
        try await ssh.download("/\(Self.dataFolder)backups/\(BeszelClient.backupName)", from: hub, to: zip)
        try await client.deleteBackup()
        // Reading the zip to the end also proves that it is complete.
        let result = try await Command.run("/usr/bin/tar", [
            "-czf", file.path(percentEncoded: false), "--no-xattrs", "-s", ",^,\(Self.dataFolder),", "@\(zip.path(percentEncoded: false))",
        ])
        guard result.status == 0 else { throw HubError.message(result.errors) }
    }

    /// Moves the hub with its history, account and alerts. The old one resumes when the new one does not start.
    /// With a `backup`, a hub on a server that no longer answers continues from that file.
    /// `connect` is called once the new hub runs and returns a client for it. Returns the servers that need `reconnect` later, with the reason.
    func move(
        from old: String, to new: String, backup: URL? = nil, connect: @MainActor () async throws -> BeszelClient,
        report: @MainActor (MoveStep) -> Void
    ) async throws -> [String: String] {
        try await ssh.call("require_free_for_hub", on: new)
        await report(.copying)
        let copy = FileManager.default.temporaryDirectory.appending(path: "hub-\(UUID().uuidString).tar.gz")
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            let archive: URL
            do {
                try await ssh.call("pack_hub", on: old)
                archive = copy
            } catch {
                guard let backup else { throw error }
                archive = backup
            }
            if archive == copy { try await ssh.download(Self.archivePath, from: old, to: copy) }
            try await ssh.upload(archive, to: new, Self.archivePath)
            await report(.starting)
            try await ssh.call("install_hub", on: new, ["FROM_ARCHIVE": "yes"])
        } catch {
            _ = try? await ssh.call("resume_hub", on: old)
            throw error
        }
        let client = try await connect()
        let hosts = try await client.hosts()
        var failures: [String: String] = [:]
        // Right away, two running hubs would both send alerts.
        do { try await ssh.call("remove_hub", on: old) } catch HubError.message(let reason) { failures[old] = reason }
        for host in hosts where failures[host.name] == nil {
            await report(.reconnecting(host.name))
            do { try await reconnect(host, hub: new, client: client) } catch HubError.message(let reason) { failures[host.name] = reason }
        }
        return failures
    }

    /// Points a host that already has an agent at the current hub.
    func reconnect(_ host: MonitoredHost, hub: String, client: BeszelClient) async throws {
        let address = try await ssh.address(of: host.name), hubAddress = try await ssh.address(of: hub)
        let isHub = address.hostname == hubAddress.hostname && address.port == hubAddress.port
        if !isHub { try await connect(host.name, publicKey: try await ssh.call("tunnel_key", on: host.name), hub: hub, hubAddress: hubAddress) }
        try await ssh.call("point_agent", on: host.name, ["IS_HUB": isHub ? "yes" : "no"])
        if isHub { try await ssh.call("revoke_host", on: hub, ["NAME": host.name]) }

        let deadline = Date.now.addingTimeInterval(Self.appearTimeout)
        while Date.now < deadline {
            // The copied database still says "up", only a new sample proves the connection.
            if let current = try await client.hosts().first(where: { $0.id == host.id }), current.status == .up, current.latest?.date != host.latest?.date { return }
            try await Task.sleep(for: .seconds(2))
        }
        throw HubError.message("\(host.name): the agent did not reach the hub")
    }

    /// Ends the access first, so a server that is switched off can be removed too.
    /// Returns why the agent could not be uninstalled, and whether the app's key had to stay on the server.
    func remove(_ host: MonitoredHost, hub: String, client: BeszelClient) async throws -> (leftover: String?, keptKey: Bool) {
        try await ssh.call("revoke_host", on: hub, ["NAME": host.name])
        try await client.delete(hostID: host.id)
        let leftover: String?
        do {
            try await ssh.call("remove_agent", on: host.name)
            leftover = nil
        } catch HubError.message(let reason) {
            leftover = reason
        }
        // The app reaches the hub through its entry.
        guard host.name != hub else { return (leftover, false) }
        // A server that could not be reached keeps the key, it may be gone or reinstalled anyway.
        let keptKey = leftover == nil ? try await !ssh.takeOwnKeyOff(host.name) : false
        if !keptKey { try await ssh.forget(host.name) }
        return (leftover, keptKey)
    }
}

enum Telegram {
    /// Finds the chat of the person who wrote to the bot and returns the address Beszel sends to.
    static func address(botToken: String, session: URLSession = .shared) async throws -> String? {
        struct Updates: Decodable {
            struct Update: Decodable {
                struct Message: Decodable {
                    struct Chat: Decodable { let id: Int64; let type: String }
                    let chat: Chat
                }
                let message: Message?
            }
            let result: [Update]
        }
        let token = botToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.wholeMatch(of: /[0-9]+:[A-Za-z0-9_-]+/) != nil, let url = URL(string: "https://api.telegram.org/bot\(token)/getUpdates") else {
            throw HubError.badResponse(status: 401)
        }
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw HubError.badResponse(status: status) }
        let chat = try JSONDecoder().decode(Updates.self, from: data).result.compactMap(\.message?.chat).last { $0.type == "private" }
        return chat.map { "telegram://\(token)@telegram?chats=\($0.id)" }
    }
}
