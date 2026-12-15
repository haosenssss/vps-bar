import Foundation
import Testing
@testable import MonitorKit

private func host(_ name: String, _ status: MonitoredHost.Status = .up, alert: Bool = false, latest: Sample? = nil) -> MonitoredHost {
    MonitoredHost(id: name, name: name, status: status, uptime: 1, latest: latest, hasTriggeredAlert: alert)
}

/// What most tests do not need.
extension HubReading {
    func latency(hostID: String) async throws -> [Carrier: [Probe]] { [:] }
    func watch(hostIDs: [String], onReading: @escaping @Sendable (String, Reading) async -> Void) async throws {}
}

private actor LiveHub: HubReading {
    private(set) var isWatched = false
    func hosts() async throws -> [MonitoredHost] {
        [host("a", latest: Sample(date: .now - 30, cpu: 1, memory: 0, disk: 0, sent: 0, received: 0)), host("b", .down)]
    }
    func history(hostID: String, range: TimeRange) async throws -> [Sample] { [] }
    func watch(hostIDs: [String], onReading: @escaping @Sendable (String, Reading) async -> Void) async throws {
        #expect(hostIDs == ["a"], "a host that is off has nothing to say")
        isWatched = true
        defer { isWatched = false }
        await onReading("a", Reading(sample: Sample(date: .now, cpu: 42, memory: 0, disk: 0, sent: 0, received: 0), details: nil))
        try await Task.sleep(for: .seconds(60))
    }
}

private actor FakeHub: HubReading {
    var result: Result<[MonitoredHost], HubError>
    var historyDelay: [String: Duration] = [:]
    var historyFails = false
    init(_ result: Result<[MonitoredHost], HubError>) { self.result = result }
    func set(_ result: Result<[MonitoredHost], HubError>) { self.result = result }
    func delay(_ id: String, _ duration: Duration) { historyDelay[id] = duration }
    func failHistory() { historyFails = true }
    func hosts() async throws -> [MonitoredHost] { try result.get() }
    func history(hostID: String, range: TimeRange) async throws -> [Sample] {
        if let delay = historyDelay[hostID] { try await Task.sleep(for: delay) }
        if historyFails { throw HubError.badResponse(status: 502) }
        return [Sample(date: .now, cpu: hostID == "a" ? 1 : 2, memory: range.length, disk: 0, sent: 0, received: 0)]
    }
}

@MainActor struct MonitorStoreTests {
    @Test func oneFailedUpdateIsForgivenTwoAreNot() async {
        let hub = FakeHub(.success([host("a"), host("b")]))
        let store = MonitorStore(hub: hub)
        #expect(store.connection == .connecting)
        await store.refresh()
        #expect(store.connection == .online && store.summary == .online(2) && !store.needsAttention)

        await hub.set(.failure(.badResponse(status: 502)))
        await store.refresh()
        #expect(store.connection == .online)
        await store.refresh()
        #expect(store.connection == .unreachable && store.needsAttention)
        #expect(store.hosts.count == 2, "the last data stays visible")
        #expect(store.summary == .unreachable)

        await hub.set(.success([host("a")]))
        await store.refresh()
        #expect(store.connection == .online && store.summary == .online(1))
    }

    @Test func offlineComesBeforeAlerts() async {
        let store = MonitorStore(hub: FakeHub(.success([host("a", .down, alert: true), host("b", alert: true), host("c", .paused)])))
        await store.refresh()
        #expect(store.summary == .offline(1) && store.needsAttention)
    }

    @Test func alertsAreCountedWhenAllAreUp() async {
        let store = MonitorStore(hub: FakeHub(.success([host("a", alert: true), host("b")])))
        await store.refresh()
        #expect(store.summary == .alerting(1) && store.needsAttention)
    }

    @Test func withoutAHubNothingRuns() async {
        let store = MonitorStore(hub: nil)
        await store.refresh()
        #expect(store.connection == .notConfigured && !store.needsAttention)
    }

    @Test func lateHistoryOfAnotherHostIsIgnored() async {
        let hub = FakeHub(.success([]))
        await hub.delay("a", .milliseconds(80))
        let store = MonitorStore(hub: hub)
        store.toggle("a")
        let slow = Task { await store.loadHistory() }
        try? await Task.sleep(for: .milliseconds(20))
        store.toggle("b")
        await store.loadHistory()
        await slow.value
        #expect(store.expandedID == "b")
        guard case .loaded(let samples) = store.history else { Issue.record("no history"); return }
        #expect(samples.first?.cpu == 2)
    }

    @Test func switchingTheRangeNeverWaitsOrLosesTheCurve() async {
        let hub = FakeHub(.success([]))
        let store = MonitorStore(hub: hub)
        store.toggle("a")
        await store.loadHistory()
        await hub.failHistory()
        for attempt in 1...2 {
            for range in [TimeRange.hour, .week, .day] {
                store.select(range)
                guard case .loaded(let samples) = store.history else { Issue.record("\(range) is not there, attempt \(attempt)"); return }
                #expect(samples.first?.memory == range.length)
            }
            await store.loadHistory()
        }
        store.toggle("b")
        guard case .loading = store.history else { Issue.record("curves of another host"); return }
        await store.loadHistory()
        guard case .failed = store.history else { Issue.record("the failure is hidden"); return }
    }

    @Test func showsACurveOnlyForTheChosenMetric() {
        let store = MonitorStore(hub: nil)
        store.toggle("a")
        #expect(store.metric == nil, "a card opens without a curve")
        store.select(.memory)
        #expect(store.metric == .memory)
        store.select(.network)
        #expect(store.metric == .network)
        store.select(.network)
        #expect(store.metric == nil, "the second click closes it")
        store.select(.cpu)
        store.toggle("b")
        #expect(store.expandedID == "b" && store.metric == nil)
    }

    @Test func watchesLiveOnlyWhileThePanelIsOpen() async throws {
        let hub = LiveHub()
        let store = MonitorStore(hub: hub)
        await store.refresh()
        #expect(!store.isLive && store.hosts[0].latest?.cpu == 1)
        store.setPanelOpen(true)
        for _ in 0..<100 where !store.isLive { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.isLive && store.hosts[0].latest?.cpu == 42)
        await store.refresh()
        #expect(store.hosts[0].latest?.cpu == 42, "the older record does not replace it")
        store.setPanelOpen(false)
        for _ in 0..<100 where await hub.isWatched { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await !hub.isWatched && !store.isLive)
        store.stop()
    }

    @Test func updatesFasterWhileOpenOrFailing() async {
        let hub = FakeHub(.success([]))
        let store = MonitorStore(hub: hub)
        await store.refresh()
        #expect(store.refreshDelay == .seconds(60))
        store.setPanelOpen(true)
        #expect(store.refreshDelay == .seconds(10))
        store.setPanelOpen(false)
        await hub.set(.failure(.badResponse(status: 500)))
        await store.refresh()
        #expect(store.refreshDelay == .seconds(10))
        store.stop()
    }
}
