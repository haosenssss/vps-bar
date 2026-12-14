import Foundation

public enum Level: Sendable {
    case ok, warn, high

    static let warnAt = 60
    static let highAt = 85

    /// Uses the rounded value so the color always agrees with the number on screen.
    init(percent: Double) {
        let shown = Int(percent.rounded())
        self = shown >= Self.highAt ? .high : shown >= Self.warnAt ? .warn : .ok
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

public struct MonitoredHost: Equatable, Identifiable, Sendable {
    public enum Status: String, Sendable { case up, down, paused, pending }

    public let id: String
    let name: String
    let status: Status
    let uptime: TimeInterval
    let latest: Sample?
    let hasTriggeredAlert: Bool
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
