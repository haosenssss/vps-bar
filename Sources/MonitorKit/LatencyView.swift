import SwiftUI

/// Delay and packet loss to the three networks in China over the last hour.
struct LatencyView: View {
    let probes: [Carrier: [Probe]]
    let now: Date
    let strings: Strings

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Carrier.allCases, id: \.self) { carrier in
                let list = probes[carrier] ?? [], slots = list.slots(now: now)
                HStack(spacing: 0) {
                    LatencyBars(title: strings.name(carrier), slots: slots, total: list.combined, strings: strings, text: { $0.delay.map { "\(Int($0.rounded())) ms" } }, color: { $0.delay.map(Theme.delay) ?? Theme.lost })
                    Spacer(minLength: 0)
                    LatencyBars(title: strings.loss, slots: slots, total: list.combined, strings: strings, text: { Format.percent($0.loss) }, color: { $0.loss > 0 ? Theme.lost : Theme.answered })
                }
            }
        }
    }
}

private struct LatencyBars: View {
    let title: String
    let slots: [Latency?]
    let total: Latency?
    let strings: Strings
    let text: (Latency) -> String?
    let color: (Latency) -> Color

    /// Whole pixels on a Retina screen, otherwise some bars get wider than others.
    private static let barWidth: CGFloat = 6
    private static let gap: CGFloat = 1.5

    @State private var hovered: Int?

    /// The part under the pointer, or the whole hour.
    private var shown: Latency? { hovered.map { slots[$0] } ?? total }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(hovered.map { strings.ago(Double(slots.count - $0) * [Probe].slotLength) } ?? title).foregroundStyle(hovered == nil ? Theme.ink : Theme.muted)
                Spacer(minLength: 2)
                Text(shown.flatMap(text) ?? "–").font(.poppins(12, .medium)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            .font(.poppins(11.5)).lineLimit(1)
            GeometryReader { geometry in
                HStack(spacing: Self.gap) {
                    ForEach(slots.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 1).fill(slots[index].map(color) ?? Theme.track).frame(width: Self.barWidth).opacity(hovered == nil || hovered == index ? 1 : 0.5)
                    }
                }
                .contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let location) = phase {
                        hovered = min(slots.count - 1, max(0, Int(location.x / geometry.size.width * Double(slots.count))))
                    } else { hovered = nil }
                }
            }
            .frame(height: 13)
        }
        .frame(width: Double(slots.count) * (Self.barWidth + Self.gap) - Self.gap)
        .accessibilityElement(children: .combine)
    }
}
