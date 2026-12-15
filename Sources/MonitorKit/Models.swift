import Foundation

public enum Level: Sendable {
    case ok, warn, high

    static let warnAt = 60
    static let highAt = 85

    /// Uses the rounded value so the color always agrees with the number on screen.
    init(percent: Double) {
        let shown = (percent * 10).rounded() / 10
        self = shown >= Double(Self.highAt) ? .high : shown >= Double(Self.warnAt) ? .warn : .ok
    }
}

/// What can trigger an alert by its percentage, with the names Beszel uses.
enum AlertKind: String, CaseIterable, Sendable { case cpu = "CPU", memory = "Memory", disk = "Disk" }

public struct Sample: Equatable, Sendable {
    let date: Date
    let cpu: Double
    let memory: Double
    let disk: Double
    /// Bytes per second.
    let sent: Double
    let received: Double
}

/// The numbers behind the percentages, all sizes in bytes.
struct Details: Equatable, Sendable {
    let memoryUsed, memoryTotal: Double
    let diskUsed, diskTotal: Double
}

struct Reading: Equatable, Sendable {
    let sample: Sample
    let details: Details?
}

public struct MonitoredHost: Equatable, Identifiable, Sendable {
    public enum Status: String, Sendable { case up, down, paused, pending }

    public let id: String
    let name: String
    let status: Status
    let uptime: TimeInterval
    var latest: Sample?
    let hasTriggeredAlert: Bool
    var details: Details?
    var os: String?
}

/// What a card shows, and what can be opened as a curve.
enum Metric: CaseIterable, Sendable { case cpu, memory, disk, network }

/// The three networks in China, each with a public test server in Shanghai.
enum Carrier: String, CaseIterable, Sendable {
    case telecom = "ct", unicom = "cu", mobile = "cm"

    var target: String { "sh-\(rawValue)-v4.ip.zstaticcdn.com" }
}

/// How often a target answered within a minute.
struct Probe: Equatable, Sendable {
    let date: Date
    let total: Int
    let answered: Int
    /// All answers together.
    let milliseconds: Double
}

struct Latency: Equatable, Sendable {
    /// The average, nil when nothing answered.
    let delay: Double?
    let loss: Double
}

extension Array where Element == Probe {
    static var slotCount: Int { 20 }
    static var slotLength: TimeInterval { 3600 / Double(slotCount) }

    var combined: Latency? {
        let total = reduce(0) { $0 + $1.total }, answered = reduce(0) { $0 + $1.answered }
        guard total > 0 else { return nil }
        return Latency(delay: answered > 0 ? reduce(0) { $0 + $1.milliseconds } / Double(answered) : nil, loss: 100 * Double(total - answered) / Double(total))
    }

    /// The last hour in equal parts, oldest first. A part without a measurement is nil.
    func slots(now: Date) -> [Latency?] {
        let groups = Dictionary(grouping: self) { Int((now.timeIntervalSince($0.date) / Self.slotLength).rounded(.down)) }
        return (0..<Self.slotCount).reversed().map { groups[$0]?.combined }
    }
}

enum TimeRange: String, CaseIterable, Sendable {
    case hour, day, week

    var length: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 86_400
        case .week: 7 * 86_400
        }
    }

    /// Beszel keeps 1m records for 1 hour, 20m for 1 day and 120m for 7 days.
    var recordType: String {
        switch self {
        case .hour: "1m"
        case .day: "20m"
        case .week: "120m"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .hour: 60
        case .day: 20 * 60
        case .week: 120 * 60
        }
    }
}

extension Array where Element == Sample {
    /// Splits the series so an outage shows as a gap instead of a straight line.
    func splitAtGaps(longerThan limit: TimeInterval) -> [[Sample]] {
        reduce(into: [[Sample]]()) { runs, sample in
            if let last = runs.last?.last, sample.date.timeIntervalSince(last.date) <= limit {
                runs[runs.count - 1].append(sample)
            } else {
                runs.append([sample])
            }
        }
    }
}
