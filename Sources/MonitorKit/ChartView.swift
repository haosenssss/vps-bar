import SwiftUI

struct ChartSeries {
    let title: String
    /// The level color applies to percentages only, traffic has no maximum to compare with.
    let isPercent: Bool
    let value: (Sample) -> Double

    func text(_ value: Double) -> String { isPercent ? Format.percent(value) : Format.rate(value) }
}

struct ChartView: View {
    let series: ChartSeries
    let runs: [[Sample]]
    let maximum: Double
    let range: TimeRange
    let now: Date
    let accent: Color
    let strings: Strings
    let current: Double?

    @State private var hovered: Sample?

    private static let height: CGFloat = 44

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(series.title).font(.poppins(11.5)).foregroundStyle(Theme.muted)
                Spacer()
                if let current {
                    Text(series.text(current))
                        .font(.poppins(12, series.isPercent ? .semibold : .medium)).monospacedDigit()
                        .foregroundStyle(series.isPercent ? Theme.color(Level(percent: current)) : Theme.ink)
                }
            }
            GeometryReader { geometry in
                plot(in: geometry.size)
                    .contentShape(.rect)
                    .onContinuousHover { phase in
                        if case .active(let location) = phase { hovered = nearest(to: location.x, width: geometry.size.width) } else { hovered = nil }
                    }
            }
            .frame(height: Self.height)
        }
        .accessibilityElement(children: .combine)
    }

    private func plot(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                area(run, size).fill(accent.opacity(0.14))
                line(run, size).stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            Rectangle().fill(Theme.line).frame(height: 1).offset(y: size.height - 1)
            if let hovered { marker(hovered, size) }
        }
    }

    @ViewBuilder private func marker(_ sample: Sample, _ size: CGSize) -> some View {
        let position = point(sample, size)
        Rectangle().fill(Theme.muted).frame(width: 1, height: size.height).offset(x: position.x)
        Circle().fill(accent).stroke(Theme.surface, lineWidth: 2).frame(width: 8, height: 8).offset(x: position.x - 4, y: position.y - 4)
        Text("\(series.text(series.value(sample))), \(strings.ago(now.timeIntervalSince(sample.date)))")
            .font(.poppins(10.5)).monospacedDigit()
            .foregroundStyle(Theme.surface)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Theme.ink, in: .rect(cornerRadius: 4))
            .fixedSize()
            .alignmentGuide(.leading) { label in -min(max(0, position.x - label.width / 2), max(0, size.width - label.width)) }
            .offset(y: -16)
            .allowsHitTesting(false)
    }

    private func point(_ sample: Sample, _ size: CGSize) -> CGPoint {
        let age = now.timeIntervalSince(sample.date) / range.length
        let level = maximum > 0 ? min(1, series.value(sample) / maximum) : 0
        return CGPoint(x: size.width * min(1, max(0, 1 - age)), y: 2 + (size.height - 4) * (1 - level))
    }

    private func line(_ run: [Sample], _ size: CGSize) -> Path {
        Path { path in
            path.addLines(run.map { point($0, size) })
            // A lone sample would draw nothing, so give it a visible dot.
            if run.count == 1 { path.addLine(to: point(run[0], size)) }
        }
    }

    private func area(_ run: [Sample], _ size: CGSize) -> Path {
        guard let first = run.first, let last = run.last else { return Path() }
        return Path { path in
            path.addLines([CGPoint(x: point(first, size).x, y: size.height)] + run.map { point($0, size) } + [CGPoint(x: point(last, size).x, y: size.height)])
            path.closeSubpath()
        }
    }

    private func nearest(to x: CGFloat, width: CGFloat) -> Sample? {
        guard width > 0 else { return nil }
        let date = now.addingTimeInterval(-range.length * (1 - x / width))
        return runs.joined().min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}
