import Foundation
import Observation

@MainActor @Observable
final class MonitorStore {
    enum Connection { case notConfigured, connecting, online, unreachable }
    enum Summary: Equatable { case notConfigured, connecting, unreachable, offline(Int), alerting(Int), online(Int) }
    enum History { case loading, loaded([Sample]), failed }

    private static let openDelay = Duration.seconds(10)
    private static let idleDelay = Duration.seconds(60)
    /// One failed update is normal after the Mac wakes or changes network.
    private static let failuresBeforeUnreachable = 2

    private(set) var connection: Connection
    private(set) var hosts: [MonitoredHost] = []
    private(set) var lastUpdate: Date?
    private(set) var isPanelOpen = false
    private(set) var expandedID: String?
    private(set) var range = TimeRange.day
    /// The curves of the open host. All ranges are loaded together, so switching between them does not wait.
    private var histories: [TimeRange: History] = [:]
    var history: History { histories[range] ?? .loading }

    private var hub: (any HubReading)?
    private var failures = 0
    private var loop: Task<Void, Never>?

    init(hub: (any HubReading)?) {
        self.hub = hub
        connection = hub == nil ? .notConfigured : .connecting
    }

    func connect(_ newHub: any HubReading) {
        hub = newHub
        failures = 0
        connection = .connecting
        start()
    }

    var summary: Summary {
        switch connection {
        case .notConfigured: return .notConfigured
        case .connecting: return .connecting
        case .unreachable: return .unreachable
        case .online:
            let offline = hosts.count { $0.status == .down }
            if offline > 0 { return .offline(offline) }
            let alerting = hosts.count { $0.hasTriggeredAlert }
            return alerting > 0 ? .alerting(alerting) : .online(hosts.count { $0.status == .up })
        }
    }

    var needsAttention: Bool {
        switch summary {
        case .unreachable, .offline, .alerting: true
        case .notConfigured, .connecting, .online: false
        }
    }

    var refreshDelay: Duration { isPanelOpen || failures > 0 ? Self.openDelay : Self.idleDelay }

    /// Updates now and then keeps updating. Call again to update without waiting.
    func start() {
        guard hub != nil else { return }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let delay = self?.refreshDelay else { return }
                try? await Task.sleep(for: delay)
            }
        }
    }

    func stop() { loop?.cancel() }

    func setPanelOpen(_ isOpen: Bool) {
        guard isOpen != isPanelOpen else { return }
        isPanelOpen = isOpen
        if isOpen { start() }
    }

    func toggle(_ hostID: String) {
        expandedID = expandedID == hostID ? nil : hostID
        histories = [:]
    }

    func select(_ newRange: TimeRange) { range = newRange }

    func refresh() async {
        guard let hub else { return }
        do {
            let latest = try await hub.hosts()
            guard !Task.isCancelled else { return }
            hosts = latest
            lastUpdate = .now
            failures = 0
            connection = .online
        } catch {
            // A cancelled update was replaced by a newer one, so it says nothing about the hub.
            guard !Task.isCancelled else { return }
            NSLog("Update failed: \(error)")
            failures += 1
            if failures >= Self.failuresBeforeUnreachable { connection = .unreachable }
        }
        if isPanelOpen, expandedID != nil { await loadHistory() }
    }

    func loadHistory() async {
        guard let hub, let hostID = expandedID else { return }
        await withTaskGroup(of: (TimeRange, [Sample]?).self) { group in
            for range in TimeRange.allCases {
                group.addTask {
                    do { return (range, try await hub.history(hostID: hostID, range: range)) } catch {
                        NSLog("History failed: \(error)")
                        return (range, nil)
                    }
                }
            }
            for await (range, samples) in group {
                // The user may have opened another host while this was loading.
                guard !Task.isCancelled, hostID == expandedID else { return }
                // A failed update keeps the last curve.
                if let samples { histories[range] = .loaded(samples) } else if histories[range] == nil { histories[range] = .failed }
            }
        }
    }
}
