import AppKit
import CoreText
import SwiftUI
import Testing
@testable import MonitorKit

/// Every carrier has its usual delay, and now and then an answer is missing.
private func sampleLatency(_ delays: [Double] = [80, 84, 101]) -> [Carrier: [Probe]] {
    Dictionary(uniqueKeysWithValues: zip(Carrier.allCases, delays).enumerated().map { row, pair in
        (pair.0, (0..<60).map { minute in
            let isLost = (minute * 7 + row * 5) % [61, 29, 11][row] == 3
            let delay = pair.1 + 9 * sin(Double(minute) * 0.9 + Double(row)) + 4 * sin(Double(minute) * 2.3)
            return Probe(date: .now.addingTimeInterval(-Double(minute) * 60 - 20), total: 2, answered: isLost ? 1 : 2, milliseconds: delay * (isLost ? 1 : 2))
        })
    })
}

private func sampleDetails(_ sample: Sample) -> Details {
    let gigabyte = 1_073_741_824.0
    return Details(memoryUsed: 2 * gigabyte * sample.memory / 100, memoryTotal: 2 * gigabyte, diskUsed: 40 * gigabyte * sample.disk / 100, diskTotal: 40 * gigabyte)
}

private struct SampleHub: HubReading {
    var list: [MonitoredHost]
    var isSlow = false
    func hosts() async throws -> [MonitoredHost] { list }
    func latency(hostID: String) async throws -> [Carrier: [Probe]] { sampleLatency() }
    func history(hostID: String, range: TimeRange) async throws -> [Sample] {
        if isSlow { try await Task.sleep(for: .seconds(60)) }
        let count = Int(range.length / range.interval)
        return (0..<count).filter { !(30...38).contains($0) }.map { index in
            let wave = abs(sin(Double(index) * 1.7) * sin(Double(index) * 0.4))
            return Sample(
                date: .now.addingTimeInterval(-Double(count - index) * range.interval), cpu: 8 + wave * 60, memory: 70 + wave * 5, disk: 55,
                sent: wave * 4e5, received: wave * 1.2e6)
        }
    }
}

private func host(_ name: String, _ cpu: Double, _ memory: Double, _ disk: Double, status: MonitoredHost.Status = .up, alert: Bool = false) -> MonitoredHost {
    let sample = Sample(date: .now.addingTimeInterval(status == .up ? -20 : -200), cpu: cpu, memory: memory, disk: disk, sent: 8e5, received: 1.2e6)
    return MonitoredHost(id: name, name: name, status: status, uptime: 13_400_000, latest: sample, hasTriggeredAlert: alert, details: sampleDetails(sample), os: "Ubuntu 24.04.4 LTS")
}

/// Calm curves that follow the day and end at the current values, for the picture in the README.
private struct ShowcaseHub: HubReading {
    let list: [MonitoredHost]
    func hosts() async throws -> [MonitoredHost] { list }
    func latency(hostID: String) async throws -> [Carrier: [Probe]] { sampleLatency() }
    func history(hostID: String, range: TimeRange) async throws -> [Sample] {
        guard let latest = list.first(where: { $0.id == hostID })?.latest else { return [] }
        let count = Int(range.length / range.interval)
        return (0...count).map { index in
            let age = Double(count - index) * range.interval / 86_400
            func wave(_ size: Double, _ shift: Double) -> Double {
                // The second part does not repeat every day, so a week looks like seven different days.
                func at(_ age: Double) -> Double {
                    let day = sin((age + shift) * 2 * .pi) * (0.8 + 0.35 * sin(age * 2.3 + shift))
                    return day + 0.35 * sin(age * 11 + shift) + 0.3 * sin((age * 5.3 + shift) * 2 * .pi) + 0.2 * sin((age * 17.7 + shift) * 2 * .pi)
                }
                return size * (at(age) - at(0))
            }
            return Sample(
                date: .now.addingTimeInterval(-age * 86_400), cpu: max(2, latest.cpu + wave(15, 0.55)), memory: latest.memory + wave(4, 0.2),
                disk: latest.disk - age * 0.5, sent: max(2e4, latest.sent + wave(2.2e5, 0.6)), received: max(5e4, latest.received + wave(4.6e5, 0.5)))
        }
    }
}

/// Half of the README picture: the panel under its icon in the menu bar.
private struct Showcase: View {
    static let size = NSSize(width: 440, height: 876)
    let panel: PanelView
    let time: String
    let backdrop: Color

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Spacer()
                Image(nsImage: StatusItemController.icon).padding(.horizontal, 8).padding(.vertical, 4).background(.primary.opacity(0.14), in: .rect(cornerRadius: 5))
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text(time).font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 16).frame(height: 28).background(.primary.opacity(0.07))
            panel.frame(width: PanelView.width).shadow(color: .black.opacity(0.22), radius: 16, y: 8)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(backdrop)
    }
}

/// Draws the real views to PNG files for a look by eye: SNAPSHOT_DIR=<folder> swift test
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] != nil))
@MainActor struct SnapshotTests {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] ?? "")

    init() {
        let fonts = URL(filePath: #filePath).appending(path: "../../../Fonts").standardized
        for weight in ["Regular", "Medium", "SemiBold"] {
            CTFontManagerRegisterFontsForURL(fonts.appending(path: "Poppins-\(weight).ttf") as CFURL, .process, nil)
        }
        #expect(NSFont(name: "Poppins-SemiBold", size: 12) != nil)
    }

    private func draw(_ view: some View, _ name: String, size: NSSize, dark: Bool) async throws {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = hosting
        try await Task.sleep(for: .milliseconds(400))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }

    private func preferences(_ language: Language = .english, _ palette: Palette = .clay) -> Preferences {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "snapshot")!)
        preferences.language = language
        preferences.palette = palette
        return preferences
    }

    private func controller(_ store: MonitorStore, _ language: Language = .english) -> HubController {
        let defaults = UserDefaults(suiteName: "snapshot")!
        defaults.set("tokyo", forKey: "hub")
        defaults.set(["tokyo": "JP", "paris": "FR", "oslo": "NO"], forKey: "countries")
        return HubController(store: store, manager: HubManager(ssh: SSH(configFile: folder.appending(path: "config").path(percentEncoded: false))), backups: BackupFolder(url: folder.appending(path: "backups")), defaults: defaults) { Strings(language) }
    }

    private func drawPanel(_ hosts: [MonitoredHost], _ name: String, expand: String? = nil, metric: Metric? = nil, dark: Bool = false, language: Language = .english, palette: Palette = .clay, height: CGFloat = 900, isSlow: Bool = false) async throws -> CGFloat {
        let store = MonitorStore(hub: SampleHub(list: hosts, isSlow: isSlow))
        await store.refresh()
        if let expand { store.toggle(expand) }
        if let metric { store.select(metric) }
        var reported: CGFloat = 0
        let panel = PanelView(
            controller: controller(store, language), preferences: preferences(language, palette), isPinned: false, maxHeight: height,
            openSettings: {}, openServers: {}, onHeightChange: { reported = $0 })
        try await draw(panel, name, size: NSSize(width: PanelView.width, height: height), dark: dark)
        return reported
    }

    @Test func panels() async throws {
        let two = [host("tokyo", 2, 21, 34), host("paris", 1, 25, 55)]
        _ = try await drawPanel(two, "overview")
        _ = try await drawPanel([host("tokyo", 2, 21, 34), host("paris", 91, 72, 55, alert: true)], "expanded", expand: "paris", metric: .memory)
        _ = try await drawPanel(two, "latency", expand: "tokyo")
        _ = try await drawPanel([host("tokyo", 2, 21, 34), host("paris", 1, 25, 55, status: .down)], "offline-zh", expand: "tokyo", metric: .network, dark: true, language: .chinese, palette: .plum)
    }

    @Test func readme() async throws {
        func host(_ name: String, _ os: String, _ days: Double, _ cpu: Double, _ memory: Double, _ disk: Double, _ sent: Double, _ received: Double) -> MonitoredHost {
            let sample = Sample(date: .now, cpu: cpu, memory: memory, disk: disk, sent: sent, received: received)
            return MonitoredHost(id: name, name: name, status: .up, uptime: days * 86_400, latest: sample, hasTriggeredAlert: false, details: sampleDetails(sample), os: os)
        }
        let hosts = [host("tokyo", "Ubuntu", 155, 24, 41, 34, 4.2e5, 9.6e5), host("paris", "Debian", 62, 67, 58, 71, 7.4e5, 1.8e6), host("oslo", "Alpine", 9, 6, 22, 18, 3.1e4, 8.8e4)]
        for (name, open, metric, range, palette, time, backdrop) in [
            ("light", "tokyo", Metric.cpu, TimeRange.day, Palette.clay, "Mon 9:41", Color(hex: 0xEAD3C6)), ("dark", "paris", .network, .week, .ocean, "Mon 21:41", Color(hex: 0x2C4258)),
        ] {
            let store = MonitorStore(hub: ShowcaseHub(list: hosts))
            await store.refresh()
            store.toggle(open)
            store.select(metric)
            store.select(range)
            let panel = PanelView(controller: controller(store), preferences: preferences(.english, palette), isPinned: false, maxHeight: 836, openSettings: {}, openServers: {})
            try await draw(Showcase(panel: panel, time: time, backdrop: backdrop), "readme-\(name)", size: Showcase.size, dark: name == "dark")
        }
        let halves = try ["light", "dark"].map { try #require(NSImage(contentsOf: folder.appending(path: "readme-\($0).png"))) }
        let size = NSSize(width: Showcase.size.width * 2, height: Showcase.size.height)
        try await draw(HStack(spacing: 0) { ForEach(halves, id: \.self) { Image(nsImage: $0).resizable() } }, "readme", size: size, dark: false)
    }

    @Test func loadingDoesNotChangeTheHeight() async throws {
        let loading = try await drawPanel([host("tokyo", 2, 21, 34)], "loading", expand: "tokyo", metric: .cpu, isSlow: true)
        let loaded = try await drawPanel([host("tokyo", 2, 21, 34)], "loaded", expand: "tokyo", metric: .cpu)
        #expect(loading == loaded && loaded > 300)
    }

    /// Real clicks: the first one opens a card, then each metric shows and hides its own curve.
    @Test func clicksOpenTheCardFirstAndThenTheCurves() async throws {
        let store = MonitorStore(hub: SampleHub(list: [host("tokyo", 2, 21, 34), host("paris", 1, 25, 55)]))
        await store.refresh()
        let size = NSSize(width: PanelView.width, height: 900)
        let hosting = FirstClickHostingView(rootView: PanelView(controller: controller(store), preferences: preferences(), isPinned: false, maxHeight: size.height, openSettings: {}, openServers: {}))
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            try await Task.sleep(for: .milliseconds(300))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                window.sendEvent(try #require(event))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let ringY: CGFloat = 106, cpuX: CGFloat = 63, memoryX: CGFloat = 145
        try await click(cpuX, ringY)
        #expect(store.expandedID == "tokyo" && store.metric == nil, "a ring in a closed card only opens it")
        try await click(cpuX, ringY)
        #expect(store.metric == .cpu)
        try await click(memoryX, ringY)
        #expect(store.expandedID == "tokyo" && store.metric == .memory)
        try await click(memoryX, ringY)
        #expect(store.expandedID == "tokyo" && store.metric == nil)
        try await click(cpuX, 62)
        #expect(store.expandedID == nil, "the name closes the card")
    }

    @Test func everyCurveIsEquallyHigh() async throws {
        var heights: [CGFloat] = []
        for metric in Metric.allCases { heights.append(try await drawPanel([host("tokyo", 2, 21, 34)], "curve-\(metric)", expand: "tokyo", metric: metric)) }
        #expect(Set(heights).count == 1, "\(heights)")
    }

    @Test func manyHostsScrollInsideTheScreen() async throws {
        let many = (1...20).map { host("host-\($0)", 10, 20, 30) }
        #expect(try await drawPanel(many, "many", height: 500) <= 500)
    }

    @Test func settings() async throws {
        let store = MonitorStore(hub: SampleHub(list: [host("tokyo", 2, 21, 34), host("paris", 1, 25, 55)]))
        await store.refresh()
        try await BackupFolder(url: folder.appending(path: "backups")).add(date: .now.addingTimeInterval(-3 * 3600)) { try Data().write(to: $0) }
        let controller = controller(store)
        try await draw(HubRow(controller: controller, strings: Strings(.english), openServers: {}, target: "paris").background(Theme.surface), "move", size: NSSize(width: 480, height: 180), dark: false)
        try await draw(AlertRow(controller: controller, strings: Strings(.english)).background(Theme.surface), "alerts", size: NSSize(width: 480, height: 70), dark: false)
        try await drawDeadHub()
        try await draw(SettingsView(preferences: preferences(), controller: controller, openServers: {}), "settings", size: NSSize(width: 480, height: 440), dark: false)
    }

    private func drawDeadHub() async throws {
        struct DeadHub: HubReading {
            func hosts() async throws -> [MonitoredHost] { throw HubError.tunnelFailed("") }
            func history(hostID: String, range: TimeRange) async throws -> [Sample] { [] }
        }
        let store = MonitorStore(hub: DeadHub())
        for _ in 0..<2 { await store.refresh() }
        UserDefaults(suiteName: "snapshot")!.set(["tokyo", "paris"], forKey: "backedUpHosts")
        let dead = controller(store)
        #expect(dead.moveTargets == ["paris"], "known from the backup")
        try await draw(HubRow(controller: dead, strings: Strings(.english), openServers: {}, target: "paris").background(Theme.surface), "restore", size: NSSize(width: 480, height: 220), dark: false)
    }

    @Test func servers() async throws {
        let store = MonitorStore(hub: SampleHub(list: [host("tokyo", 2, 21, 34), host("paris", 1, 25, 55)]))
        await store.refresh()
        try await draw(ServersView(controller: controller(store), preferences: preferences()), "servers", size: NSSize(width: 460, height: 370), dark: true)
    }
}
