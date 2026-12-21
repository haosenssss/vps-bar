import Foundation

/// A server as its provider describes it.
struct NewServer: Equatable {
    let name: String
    let hostname: String
    let port: String

    /// Accepts an IP address or a host name.
    init?(name: String, address: String, port: String) {
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil, address.wholeMatch(of: /[A-Za-z0-9:][A-Za-z0-9.:-]*/) != nil else { return nil }
        // Several colons are an IPv6 address, a single one is a port that belongs in its own field.
        guard address.count(where: { $0 == ":" }) != 1, let number = UInt16(port), number > 0 else { return nil }
        self.name = name
        hostname = address
        self.port = String(number)
    }
}

extension SSH {
    /// Uses the root password once to install a key of its own, then adds the server to the SSH config.
    func enroll(_ server: NewServer, password: String, askpass: String) async throws {
        let key = keyFile(for: server.name)
        try FileManager.default.createDirectory(
            at: URL(filePath: key).deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: key) {
            try await check(Command.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", server.name, "-f", key]), server.name)
        }
        let options = [
            "-T", "-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password,keyboard-interactive", "-o", "NumberOfPasswordPrompts=1",
            "-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=15", "-p", server.port, "-l", "root",
        ]
        // ssh reads a password only from a terminal or from this helper program.
        let environment = ["SSH_ASKPASS": askpass, "SSH_ASKPASS_REQUIRE": "force", "VPSBAR_PASSWORD": password]
        let publicKey = try String(contentsOfFile: key + ".pub", encoding: .utf8)
        func installKey() async throws -> Command.Result {
            try await Command.run(
                "/usr/bin/ssh", configArguments + options + ["--", server.hostname, "umask 077; mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"],
                input: publicKey, environment: environment)
        }
        let first = try await installKey()
        // After a reinstall, or when the IP had another owner. Typing the root password vouches for the new host key.
        let changed = first.errors.contains("REMOTE HOST IDENTIFICATION HAS CHANGED")
        if changed {
            let files = try await settings(of: server.hostname, port: server.port)["userknownhostsfile"]
            try await forgetHostKey(server.hostname.lowercased(), port: server.port, in: files, for: server.name)
        }
        try check(changed ? try await installKey() : first, server.name)
        try await addToConfig(server)
    }

    private func addToConfig(_ server: NewServer) async throws {
        if !FileManager.default.fileExists(atPath: configPath) {
            FileManager.default.createFile(atPath: configPath, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let file = try FileHandle(forUpdating: URL(filePath: configPath))
        defer { try? file.close() }
        let oldEnd = try file.seekToEnd()
        try file.write(contentsOf: Data(entry(server.name, hostname: server.hostname, port: server.port).utf8))
        do {
            try await check(Command.run("/usr/bin/ssh", configArguments + ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "--", server.name, "true"]), server.name)
        } catch {
            try file.truncate(atOffset: oldEnd)
            throw error
        }
    }

    /// Takes the app's key off a server it added, which ends the app's access. Keys of entries written by hand stay.
    /// Returns false when the key had to stay, because root could not log in with a password afterwards.
    func takeOwnKeyOff(_ name: String) async throws -> Bool {
        guard try ownEntry(name) != nil else { return true }
        let key = try String(contentsOfFile: keyFile(for: name) + ".pub", encoding: .utf8).split(separator: " ").prefix(2).joined(separator: " ")
        return try await call("remove_app_key", on: name, ["PUBLIC_KEY": key]) != "kept"
    }

    /// Takes back what `enroll` added on the Mac, so the server can be added again after a reinstall: its config entry and its host key.
    /// An entry written or changed by hand is the user's and stays, and so does a host key that another entry still needs.
    func forget(_ name: String) async throws {
        guard let entry = try ownEntry(name) else { return }
        let knownHosts = try await settings(of: name)["userknownhostsfile"]

        let rest = entry.config.replacingCharacters(in: entry.range, with: "")
        let file = try FileHandle(forUpdating: URL(filePath: configPath))
        defer { try? file.close() }
        try file.write(contentsOf: Data(rest.utf8))
        try file.truncate(atOffset: UInt64(rest.utf8.count))

        for other in Self.names(inConfig: rest) where !other.contains(where: { "*?!".contains($0) }) {
            if let address = try? await address(of: other), address.hostname == entry.hostname, address.port == entry.port { return }
        }
        try await forgetHostKey(entry.hostname, port: entry.port, in: knownHosts, for: name)
    }

    /// `files` as `ssh -G` lists them, separated by spaces.
    private func forgetHostKey(_ hostname: String, port: String, in files: String?, for name: String) async throws {
        let host = port == "22" ? hostname : "[\(hostname)]:\(port)"
        // /dev/null and files that do not exist yet hold nothing to forget.
        for file in (files ?? "").split(separator: " ").map(String.init)
        where (try? FileManager.default.attributesOfItem(atPath: file)[.type] as? FileAttributeType) == .typeRegular {
            try check(await Command.run("/usr/bin/ssh-keygen", ["-R", host, "-f", file]), name)
        }
    }

    /// The entry `enroll` wrote, nil when there is none or it was changed by hand. The host name in lower case, as ssh uses it.
    private func ownEntry(_ name: String) throws -> (config: String, range: Range<String.Index>, hostname: String, port: String)? {
        guard FileManager.default.fileExists(atPath: configPath) else { return nil }
        let config = try String(contentsOfFile: configPath, encoding: .utf8)
        // Control characters stand in for the address, they appear in no name and no path.
        let pattern = try Regex(NSRegularExpression.escapedPattern(for: entry(name, hostname: "\u{1}", port: "\u{2}"))
            .replacingOccurrences(of: "\u{1}", with: #"(\S+)"#).replacingOccurrences(of: "\u{2}", with: #"(\d+)"#))
        guard let match = config.firstMatch(of: pattern), let hostname = match.output[1].substring?.lowercased(), let port = match.output[2].substring.map(String.init)
        else { return nil }
        return (config, match.range, hostname, port)
    }

    /// The key the app makes for a server, next to the config.
    private func keyFile(for name: String) -> String {
        URL(filePath: configPath).deletingLastPathComponent().appending(path: "\(name)_ed25519").path(percentEncoded: false)
    }

    /// Exactly what the app writes, `forget` recognizes it by that.
    private func entry(_ name: String, hostname: String, port: String) -> String {
        """

        Host \(name)
          HostName \(hostname)
          Port \(port)
          User root
          IdentityFile \(NSString(string: keyFile(for: name)).abbreviatingWithTildeInPath)
          IdentitiesOnly yes

        """
    }

    private func check(_ result: Command.Result, _ name: String) throws {
        guard result.status != 0 else { return }
        throw HubError.message("\(name): \(result.errors.split(whereSeparator: \.isNewline).last.map(String.init) ?? "failed with status \(result.status)")")
    }
}
