import SwiftUI

struct HostCard: View {
    let host: MonitoredHost
    let store: MonitorStore
    let preferences: Preferences
    let now: Date
    let isHub: Bool
    let country: String?

    @State private var isHovered = false

    private var strings: Strings { preferences.strings }
    /// Without the hub there is no fresh data for any host, so none may look healthy.
    private var isStale: Bool { store.connection == .unreachable }
    private var isDown: Bool { host.status == .down && !isStale }
    private var isExpanded: Bool { store.expandedID == host.id }
    private var hasNumbers: Bool { isStale || host.status == .up }
    private var sample: Sample? { hasNumbers ? host.latest : nil }
    private var details: Details? { hasNumbers ? host.details : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { store.toggle(host.id) } label: { header }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isExpanded ? .isSelected : [])
            metrics
            if isExpanded {
                if let metric = store.metric { HostHistory(metric: metric, host: host, store: store, preferences: preferences, now: now) }
                LatencyView(probes: store.latency, now: now, strings: strings).padding(.top, 2)
            }
        }
        .padding(.horizontal, 12).padding(.top, 11).padding(.bottom, isExpanded ? 13 : 7)
        .background {
            RoundedRectangle(cornerRadius: 14).fill(Theme.card).strokeBorder(Theme.line.opacity(isHovered ? 1 : 0.6))
                .shadow(color: .black.opacity(isHovered ? 0.12 : 0.06), radius: isHovered ? 8 : 4, y: 2)
        }
        .contentShape(.rect)
        .onTapGesture { store.toggle(host.id) }
        .onHover { isHovered = $0 }
        .task(id: isExpanded) { if isExpanded { await store.loadHistory() } }
    }

    private var header: some View {
        HStack(spacing: 8) {
            dot
            Text(host.name).font(.poppins(14.5, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            if isHub { HubTag(strings: strings) }
            Spacer(minLength: 4)
            Text(statusText).font(.poppins(11, isDown ? .semibold : .regular)).foregroundStyle(isDown ? Theme.color(.high) : Theme.muted)
                .padding(.horizontal, 8).padding(.vertical, 1).background(Theme.raised, in: .capsule).fixedSize()
            if let os = host.os { Image(nsImage: OSLogo.image(for: os)).resizable().frame(width: 16, height: 16).help(os).accessibilityLabel(os) }
            if let country { Text(Format.flag(country)).font(.system(size: 18)).frame(height: 16) }
        }
        .contentShape(.rect)
    }

    /// In a closed card they open it, in an open one each shows its curve.
    private var metrics: some View {
        HStack(spacing: 4) {
            ForEach(Metric.allCases, id: \.self) { metric in
                let isShown = isExpanded && store.metric == metric
                Button { isExpanded ? store.select(metric) : store.toggle(host.id) } label: {
                    MetricTile(metric: metric, title: strings.name(metric), sample: sample, details: details, strings: strings)
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background(isShown ? Theme.raised.opacity(0.5) : .clear, in: .rect(cornerRadius: 9))
                        .overlay { if isShown { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isShown ? .isSelected : [])
            }
        }
        .opacity(isStale || sample == nil ? 0.6 : 1)
    }

    @ViewBuilder private var dot: some View {
        if host.status == .up, !isStale {
            Circle().fill(Theme.online).frame(width: 10, height: 10)
        } else {
            Circle().strokeBorder(isDown ? Theme.color(.high) : Theme.muted, lineWidth: 2).frame(width: 10, height: 10)
        }
    }

    private var statusText: String {
        switch host.status {
        case .up: strings.onlineFor(host.uptime)
        case .down: host.latest.map { strings.offlineFor(now.timeIntervalSince($0.date)) } ?? strings.offlineNow
        case .paused: strings.paused
        case .pending: strings.pending
        }
    }
}

/// A gauge for what has a maximum, the two speeds for the network.
private struct MetricTile: View {
    let metric: Metric
    let title: String
    let sample: Sample?
    let details: Details?
    let strings: Strings

    var body: some View {
        VStack(spacing: 2) {
            Group {
                switch metric {
                case .cpu: Gauge(percent: sample?.cpu, value: sample.map { "\(Int($0.cpu.rounded()))" }, unit: "%", minimum: "0%", maximum: "100%")
                case .memory: gauge(sample?.memory, details?.memoryUsed, details?.memoryTotal)
                case .disk: gauge(sample?.disk, details?.diskUsed, details?.diskTotal)
                case .network: speeds
                }
            }
            .frame(height: Gauge.height)
            Label(title, systemImage: icon.name).labelStyle(TintedLabel(tint: Color(hex: icon.tint)))
        }
        .accessibilityElement(children: .combine)
    }

    private func gauge(_ percent: Double?, _ used: Double?, _ total: Double?) -> Gauge {
        guard let used, let total, total > 0 else { return Gauge(percent: percent, value: nil, unit: "", maximum: "") }
        let usage = Format.usage(used, of: total)
        return Gauge(percent: percent, value: usage.used, unit: usage.unit, maximum: "\(usage.total) \(usage.unit)")
    }

    private var icon: (name: String, tint: UInt32) {
        switch metric {
        case .cpu: ("cpu", 0x4A9FDB)
        case .memory: ("memorychip", 0x4DB37E)
        case .disk: ("internaldrive", 0xE0823D)
        case .network: ("arrow.up.arrow.down", 0x8E63D2)
        }
    }

    private var speeds: some View {
        VStack(alignment: .leading, spacing: 3) {
            speed("chevron.up", strings.upload, sample?.sent, Theme.up)
            speed("chevron.down", strings.download, sample?.received, Theme.down)
        }
    }

    private func speed(_ icon: String, _ label: String, _ value: Double?, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            Text(value.map(Format.rate) ?? "–").font(.poppins(11.5, .medium)).monospacedDigit().lineLimit(1).fixedSize()
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value.map(Format.rate) ?? "–")")
    }
}

/// Like the speedometer of a car: empty on the left, full on the right and open at the bottom.
private struct Gauge: View {
    static let height: CGFloat = 59
    private static let diameter: CGFloat = 54
    private static let lineWidth: CGFloat = 5
    /// The part of the circle that is drawn.
    private static let arc = 2.0 / 3
    private static let start = Angle.degrees(150)

    let percent: Double?
    let value: String?
    let unit: String
    var minimum = "0"
    let maximum: String

    private var level: Level { Level(percent: percent ?? 0) }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                track(to: 1).stroke(Theme.track, style: stroke)
                track(to: min(1, max(0, percent ?? 0) / 100)).stroke(Theme.bar(level), style: stroke).opacity(percent == nil ? 0 : 1)
                    .animation(.easeOut(duration: 0.5), value: percent)
                VStack(spacing: -3) {
                    Text(value ?? "–").font(.poppins(13, .semibold)).monospacedDigit().foregroundStyle(level == .ok ? Theme.ink : Theme.color(level))
                    Text(unit).font(.poppins(8.5)).foregroundStyle(Theme.muted)
                }
            }
            .padding(Self.lineWidth / 2).frame(width: Self.diameter, height: Self.diameter)
            // Centered below the two ends of the arc.
            HStack(spacing: 0) {
                Text(minimum).frame(width: Self.diameter * 0.8)
                Text(maximum).fixedSize().frame(width: Self.diameter * 0.8)
            }
            .frame(width: Self.diameter)
            .font(.poppins(9)).monospacedDigit().foregroundStyle(Theme.muted).padding(.top, Self.diameter * 0.75 + 4.5)
        }
        .frame(height: Self.height, alignment: .top)
    }

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round) }
    private func track(to part: Double) -> some Shape { Circle().trim(from: 0, to: Self.arc * part).rotation(Self.start) }
}

private struct TintedLabel: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10, weight: .medium)).foregroundStyle(tint)
            configuration.title.font(.poppins(11)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }
}

/// The curve of one metric. The network has two, because a relay sends what it receives and one line would hide the other.
struct HostHistory: View {
    let metric: Metric
    let host: MonitoredHost
    let store: MonitorStore
    let preferences: Preferences
    let now: Date

    /// Two missed records in a row count as an outage.
    private static let gapFactor = 2.5
    /// The same for every metric, so nothing moves when another one is chosen.
    private static let height: CGFloat = 98

    @State private var hovered: Sample?

    private var strings: Strings { preferences.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SegmentedChoice(values: TimeRange.allCases, selection: store.range, title: strings.name, select: store.select)
            switch store.history {
            case .loading: placeholder { ProgressView().controlSize(.small) }
            case .failed: message(strings.historyFailed)
            case .loaded(let samples) where samples.isEmpty: message(strings.noHistory)
            case .loaded(let samples): charts(samples)
            }
        }
        .padding(.bottom, 2)
    }

    private func message(_ text: String) -> some View {
        placeholder { Text(text).font(.poppins(11.5)).foregroundStyle(Theme.muted) }
    }

    /// As high as the charts, so the panel does not jump when they appear.
    private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
        charts([]).hidden().overlay(content: content)
    }

    private func charts(_ samples: [Sample]) -> some View {
        VStack(spacing: 4) {
            curves(samples).frame(height: Self.height)
            HStack {
                Text(strings.start(of: store.range))
                Spacer()
                Text(strings.now)
            }
            .font(.poppins(10.5)).foregroundStyle(Theme.muted)
        }
    }

    private func curves(_ samples: [Sample]) -> some View {
        VStack(spacing: 3) {
            if metric == .network {
                // One scale for both, so they can be compared.
                let maximum = samples.reduce(1) { max($0, $1.sent, $1.received) }
                ForEach([
                    ChartSeries(title: strings.upload, color: Theme.up, isPercent: false, value: \.sent),
                    ChartSeries(title: strings.download, color: Theme.down, isPercent: false, value: \.received),
                ], id: \.title) { series in
                    HStack {
                        Text(series.title).foregroundStyle(Theme.muted)
                        Spacer()
                        if host.status == .up, let latest = host.latest { Text(series.text(series.value(latest))).monospacedDigit().foregroundStyle(Theme.ink) }
                    }
                    .font(.poppins(11.5))
                    chart(series, samples, maximum: maximum)
                }
            } else {
                chart(ChartSeries(title: strings.name(metric), color: preferences.palette.color, isPercent: true, value: value), samples, maximum: 100)
            }
        }
    }

    private func value(_ sample: Sample) -> Double {
        switch metric {
        case .cpu: sample.cpu
        case .memory: sample.memory
        case .disk: sample.disk
        case .network: sample.received
        }
    }

    private func chart(_ series: ChartSeries, _ samples: [Sample], maximum: Double) -> some View {
        ChartView(
            series: series, runs: samples.splitAtGaps(longerThan: store.range.interval * Self.gapFactor), maximum: maximum,
            range: store.range, now: now, strings: strings, hovered: $hovered)
    }
}
