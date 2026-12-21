import Foundation

struct SSHAddress: Equatable, Sendable {
    let user: String
    let hostname: String
    let port: String
}

/// Runs work on the servers from the user's SSH config.
struct SSH: Sendable {
    /// Another config file than ~/.ssh/config, for tests.
    var configFile: String?
    var script: @Sendable () throws -> String = { try SSH.bundledScript() }

    /// Without a shared connection, because its background process would keep our output pipe open.
    private static let options = [
        "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=4", "-o", "ControlPath=none",
    ]

    var configArguments: [String] { configFile.map { ["-F", $0] } ?? [] }

    private static func bundledScript() throws -> String {
        guard let url = Bundle.main.url(forResource: "remote", withExtension: "sh") else { throw HubError.message("remote.sh is missing from the app") }
        return try String(contentsOf: url, encoding: .utf8)
    }

    var configPath: String { configFile ?? NSString(string: "~/.ssh/config").expandingTildeInPath }

    /// shortcut: reads only the main file, follow `Include` when someone splits their config.
    func isConfigured(_ name: String) throws -> Bool {
        guard FileManager.default.fileExists(atPath: configPath) else { return false }
        return Self.names(inConfig: try String(contentsOfFile: configPath, encoding: .utf8)).contains(name)
    }

    static func names(inConfig config: String) -> Set<String> {
        Set(config.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let words = line.split { $0 == " " || $0 == "\t" || $0 == "=" }.map(String.init)
            return words.first?.lowercased() == "host" ? Array(words.dropFirst()) : []
        })
    }

    func address(of name: String) async throws -> SSHAddress {
        let settings = try await settings(of: name)
        return SSHAddress(user: settings["user"] ?? "", hostname: settings["hostname"] ?? name, port: settings["port"] ?? "22")
    }

    /// What ssh would use for a name. Host names come back in lower case.
    func settings(of name: String, port: String? = nil) async throws -> [String: String] {
        let result = try await Command.run("/usr/bin/ssh", configArguments + ["-G"] + (port.map { ["-p", $0] } ?? []) + ["--", name])
        guard result.status == 0 else { throw HubError.message(result.errors) }
        return Dictionary(
            result.output.split(whereSeparator: \.isNewline).map { line in
                let parts = line.split(separator: " ", maxSplits: 1)
                return (String(parts[0]), parts.count > 1 ? String(parts[1]) : "")
            }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether the server still takes the key from the config, it does not after a reinstall.
    func logsIn(_ name: String) async -> Bool {
        (try? await Command.run("/usr/bin/ssh", configArguments + Self.options + ["--", name, "true"]))?.status == 0
    }

    /// Alpine comes without bash.
    private static let bash = "command -v bash >/dev/null || apk add -q bash </dev/null >&2 || exit 1; exec bash -s"

    /// Calls a function from remote.sh. Everything travels over stdin, so secrets never show up in a process list.
    @discardableResult
    func call(_ function: String, on name: String, _ variables: [String: String] = [:]) async throws -> String {
        let assignments = variables.map { "\($0.key)=\(Self.quoted($0.value))" }.joined(separator: "\n")
        // Commands in the script must not read the rest of the script as their input.
        let input = "\(assignments)\n\(try script())\n\(function) </dev/null\n"
        let result = try await Command.run("/usr/bin/ssh", configArguments + Self.options + ["--", name, Self.bash], input: input)
        guard result.status == 0 else {
            let reason = result.errors.split(whereSeparator: \.isNewline).last.map(String.init)
            throw HubError.message("\(name): \(reason ?? "failed with status \(result.status)")")
        }
        return result.output
    }

    func download(_ path: String, from name: String, to file: URL) async throws {
        FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil, attributes: [.posixPermissions: 0o600])
        try await transfer(name, "cat \(Self.quoted(path))", outputFile: file)
    }

    func upload(_ file: URL, to name: String, _ path: String) async throws {
        try await transfer(name, "umask 077; cat > \(Self.quoted(path))", inputFile: file)
    }

    private func transfer(_ name: String, _ command: String, inputFile: URL? = nil, outputFile: URL? = nil) async throws {
        let result = try await Command.run("/usr/bin/ssh", configArguments + Self.options + ["--", name, command], inputFile: inputFile, outputFile: outputFile)
        guard result.status == 0 else { throw HubError.message("\(name): \(result.errors)") }
    }

    static func quoted(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
}

extension Process {
    /// Waits for the end of a process. `waitUntilExit` can miss it and block forever when called from async code.
    struct Exit: Sendable {
        fileprivate let stream: AsyncStream<Never>
        func wait() async { for await _ in stream {} }
    }

    /// Call before `run`.
    func observeExit() -> Exit {
        let (stream, continuation) = AsyncStream<Never>.makeStream()
        terminationHandler = { _ in continuation.finish() }
        return Exit(stream: stream)
    }
}

enum Command {
    struct Result: Sendable {
        let status: Int32
        let output: String
        let errors: String
    }

    static func run(_ path: String, _ arguments: [String], input: String = "", environment: [String: String] = [:], inputFile: URL? = nil, outputFile: URL? = nil) async throws -> Result {
        let process = Process(), stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        if let inputFile { process.standardInput = try FileHandle(forReadingFrom: inputFile) } else { process.standardInput = stdin }
        if let outputFile { process.standardOutput = try FileHandle(forWritingTo: outputFile) } else { process.standardOutput = stdout }
        process.standardError = stderr
        // Without this the whole app would be killed when the command ends before reading its input.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let exit = process.observeExit()
        try process.run()
        // An unused pipe never ends by itself, because only the command would have closed it.
        if outputFile != nil { try stdout.fileHandleForWriting.close() }
        // All three pipes at once, a full one would block the command.
        async let output = read(stdout)
        async let errors = read(stderr)
        async let written: Void = write(input, to: stdin)
        let (outputText, errorText, _) = await (output, errors, written)
        await exit.wait()
        return Result(status: process.terminationStatus, output: outputText, errors: errorText)
    }

    private static func onThread<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in DispatchQueue.global().async { continuation.resume(returning: work()) } }
    }

    private static func read(_ pipe: Pipe) async -> String {
        let handle = pipe.fileHandleForReading
        return await onThread { String(decoding: handle.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func write(_ text: String, to pipe: Pipe) async {
        let handle = pipe.fileHandleForWriting
        await onThread {
            // Fails when the command ends early, its own error message says why.
            try? handle.write(contentsOf: Data(text.utf8))
            try? handle.close()
        }
    }
}
