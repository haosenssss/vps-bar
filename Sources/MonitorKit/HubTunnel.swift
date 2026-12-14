import Foundation

/// Reaches the hub, which only listens on its own 127.0.0.1, through SSH port forwarding.
actor HubTunnel {
    private static let openTimeout: TimeInterval = 20

    private let ssh: SSH
    private let host: String
    private let hubPort: UInt16
    private var process: Process?
    private var opening: Task<URL, Error>?
    private var url: URL?

    init(ssh: SSH = SSH(), host: String, hubPort: UInt16 = 8090) {
        self.ssh = ssh
        self.host = host
        self.hubPort = hubPort
    }

    static func arguments(host: String, localPort: UInt16, hubPort: UInt16) -> [String] {
        [
            "-T", "-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2", "-o", "ControlPath=none",
            "-L", "127.0.0.1:\(localPort):127.0.0.1:\(hubPort)", "--", host,
            // Ends when our end of stdin closes, so ssh never outlives the app, even after a crash.
            "cat >/dev/null",
        ]
    }

    /// Opens the tunnel, or returns the open one. Callers that arrive while it opens share the result.
    func baseURL() async throws -> URL {
        if let url, process?.isRunning == true { return url }
        if let opening { return try await opening.value }
        let task = Task { try await open() }
        opening = task
        defer { opening = nil }
        return try await task.value
    }

    func close() {
        process?.terminate()
        process = nil
        url = nil
    }

    private func open() async throws -> URL {
        close()
        let port = try LocalPort.unused()
        let process = Process(), input = Pipe(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        process.arguments = ssh.configArguments + Self.arguments(host: host, localPort: port, hubPort: hubPort)
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        let exit = process.observeExit()
        try process.run()
        self.process = process

        let deadline = Date.now.addingTimeInterval(Self.openTimeout)
        while process.isRunning, Date.now < deadline {
            if LocalPort.accepts(port) {
                let opened = URL(string: "http://127.0.0.1:\(port)")!
                url = opened
                return opened
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let timedOut = process.isRunning
        process.terminate()
        await exit.wait()
        let reason = String(decoding: errors.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw HubError.tunnelFailed(timedOut ? "Timed out connecting to \(host)" : reason)
    }
}

enum LocalPort {
    static func unused() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(descriptor) }
        var address = loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1 }
        }
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return UInt16(bigEndian: address.sin_port)
    }

    static func accepts(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(descriptor) }
        var address = loopback(port: port)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    private static func loopback(port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return address
    }
}
