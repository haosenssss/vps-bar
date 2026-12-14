import Foundation

/// A server as its provider describes it.
struct NewServer: Equatable {
    let name: String
    let hostname: String
    let port: String

    /// Accepts an IP address or a host name, with an optional `:port`.
    init?(name: String, address: String) {
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil, address.wholeMatch(of: /[A-Za-z0-9:][A-Za-z0-9.:-]*/) != nil else { return nil }
        let parts = address.split(separator: ":", omittingEmptySubsequences: false)
        self.name = name
        // Several colons are an IPv6 address.
        hostname = parts.count == 2 ? String(parts[0]) : address
        port = parts.count == 2 ? String(parts[1]) : "22"
        guard !hostname.isEmpty, UInt16(port) != nil else { return nil }
    }
}

extension SSH {
    /// Uses the root password once to install a key of its own, then adds the server to the SSH config.
    func enroll(_ server: NewServer, password: String, askpass: String) async throws {
        let folder = URL(filePath: configPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = folder.appending(path: "\(server.name)_ed25519").path()
        if !FileManager.default.fileExists(atPath: key) {
            try await check(Command.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", server.name, "-f", key]), server.name)
        }
        let options = [
            "-T", "-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password,keyboard-interactive", "-o", "NumberOfPasswordPrompts=1",
            "-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=15", "-p", server.port, "-l", "root",
        ]
        // ssh reads a password only from a terminal or from this helper program.
        let environment = ["SSH_ASKPASS": askpass, "SSH_ASKPASS_REQUIRE": "force", "VPSBAR_PASSWORD": password]
        try await check(
            Command.run(
                "/usr/bin/ssh", configArguments + options + ["--", server.hostname, "umask 077; mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"],
                input: try String(contentsOfFile: key + ".pub", encoding: .utf8), environment: environment), server.name)
        try await addToConfig(server, key: key)
    }

    private func addToConfig(_ server: NewServer, key: String) async throws {
        if !FileManager.default.fileExists(atPath: configPath) {
            FileManager.default.createFile(atPath: configPath, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let file = try FileHandle(forUpdating: URL(filePath: configPath))
        defer { try? file.close() }
        let oldEnd = try file.seekToEnd()
        let entry = """

            Host \(server.name)
              HostName \(server.hostname)
              Port \(server.port)
              User root
              IdentityFile \(NSString(string: key).abbreviatingWithTildeInPath)
              IdentitiesOnly yes

            """
        try file.write(contentsOf: Data(entry.utf8))
        do {
            try await check(Command.run("/usr/bin/ssh", configArguments + ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "--", server.name, "true"]), server.name)
        } catch {
            try file.truncate(atOffset: oldEnd)
            throw error
        }
    }

    private func check(_ result: Command.Result, _ name: String) throws {
        guard result.status != 0 else { return }
        throw HubError.message("\(name): \(result.errors.split(whereSeparator: \.isNewline).last.map(String.init) ?? "failed with status \(result.status)")")
    }
}
