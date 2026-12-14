import SwiftUI

struct HostRow: View {
    let host: MonitoredHost
    let store: MonitorStore
    let preferences: Preferences
    let now: Date
    let isHub: Bool

    @State private var isHovered = false

    private var strings: Strings { preferences.strings }
    /// Without the hub there is no fresh data for any host, so none may look healthy.
    private var isStale: Bool { store.connection == .unreachable }
    private var isDown: Bool { host.status == .down && !isStale }
    private var isExpanded: Bool { store.expandedID == host.id }
    private var shownSample: Sample? { isStale || host.status == .up ? host.latest : nil }

    var body: some View {
        VStack(spacing: 0) {
            Button { store.toggle(host.id) } label: { overview }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .accessibilityAddTraits(isExpanded ? .isSelected : [])
            if isExpanded { HostDetail(host: host, store: store, preferences: preferences, now: now) }
        }
        .task(id: isExpanded) { if isExpanded { await store.loadHistory() } }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                dot
                Text(host.name).font(.poppins(14, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                if isHub { HubTag(strings: strings) }
                Spacer()
                Text(statusText).font(.poppins(11.5, isDown ? .semibold : .regular)).foregroundStyle(isDown ? Theme.color(.high) : Theme.muted)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    MetricView(title: strings.cpu, percent: shownSample?.cpu)
                    MetricView(title: strings.memory, percent: shownSample?.memory)
                    MetricView(title: strings.disk, percent: shownSample?.disk)
                }
                HStack(spacing: 18) {
                    rate("↓", strings.download, shownSample?.received)
                    rate("↑", strings.upload, shownSample?.sent)
                }
            }
            .padding(.leading, 16)
            .opacity(isStale || shownSample == nil ? 0.6 : 1)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(isHovered ? Theme.raised : .clear)
        .contentShape(.rect)
    }

    @ViewBuilder private var dot: some View {
        if host.status == .up, !isStale {
            Circle().fill(Theme.online).frame(width: 8, height: 8)
        } else {
            Circle().strokeBorder(isDown ? Theme.color(.high) : Theme.muted, lineWidth: 2).frame(width: 8, height: 8)
        }
    }

    private var statusText: String {
        switch host.status {
        case .up: strings.duration(host.uptime)
        case .down: host.latest.map { strings.offlineFor(now.timeIntervalSince($0.date)) } ?? strings.offlineNow
        case .paused: strings.paused
        case .pending: strings.pending
        }
    }

    private func rate(_ arrow: String, _ label: String, _ value: Double?) -> some View {
        HStack(spacing: 4) {
            Text(arrow).foregroundStyle(Theme.muted)
            Text(value.map(Format.rate) ?? "–").font(.poppins(12, .medium)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .font(.poppins(11.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value.map(Format.rate) ?? "–")")
    }
}

struct MetricView: View {
    let title: String
    let percent: Double?

    private var color: Color { percent.map { Theme.color(Level(percent: $0)) } ?? Theme.muted }

    var body: some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.poppins(11.5)).foregroundStyle(Theme.muted)
                Spacer(minLength: 2)
                Text(percent.map(Format.percent) ?? "–").font(.poppins(13, .semibold)).monospacedDigit().foregroundStyle(color)
            }
            Capsule().fill(color.opacity(0.2)).frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(color).frame(width: $0.size.width * min(1, (percent ?? 0) / 100)) }
                }
                .accessibilityHidden(true)
        }
    }
}

struct HostDetail: View {
    let host: MonitoredHost
    let store: MonitorStore
    let preferences: Preferences
    let now: Date

    /// Two missed records in a row count as an outage.
    private static let gapFactor = 2.5

    private var strings: Strings { preferences.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SegmentedChoice(values: TimeRange.allCases, selection: store.range, title: strings.name, select: store.select)
            switch store.history {
            case .loading: placeholder { ProgressView().controlSize(.small) }
            case .failed: message(strings.historyFailed)
            case .loaded(let samples) where samples.isEmpty: message(strings.noHistory)
            case .loaded(let samples): charts(samples)
            }
        }
        .padding(.leading, 30).padding(.trailing, 14).padding(.bottom, 14)
    }

    private func message(_ text: String) -> some View {
        placeholder { Text(text).font(.poppins(11.5)).foregroundStyle(Theme.muted) }
    }

    /// As high as the charts, so the panel does not jump when they appear.
    private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
        charts([]).hidden().overlay(content: content)
    }

    private func charts(_ samples: [Sample]) -> some View {
        let runs = samples.splitAtGaps(longerThan: store.range.interval * Self.gapFactor)
        // Download and upload share one scale so they can be compared.
        let traffic = samples.reduce(1) { max($0, $1.sent, $1.received) }
        func chart(_ title: String, _ percent: Bool, _ value: @escaping (Sample) -> Double) -> ChartView {
            ChartView(
                series: ChartSeries(title: title, isPercent: percent, value: value), runs: runs, maximum: percent ? 100 : traffic,
                range: store.range, now: now, accent: preferences.palette.color, strings: strings,
                current: host.status == .up ? host.latest.map(value) : nil)
        }
        return VStack(spacing: 12) {
            HStack(spacing: 14) { chart(strings.cpu, true, \.cpu); chart(strings.memory, true, \.memory) }
            HStack(spacing: 14) { chart(strings.download, false, \.received); chart(strings.upload, false, \.sent) }
            chart(strings.disk, true, \.disk)
            HStack {
                Text(strings.start(of: store.range))
                Spacer()
                Text(strings.now)
            }
            .font(.poppins(10.5)).foregroundStyle(Theme.muted).padding(.top, -6)
        }
    }
}
