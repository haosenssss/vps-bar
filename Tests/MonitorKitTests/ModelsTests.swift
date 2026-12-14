import Foundation
import Testing
@testable import MonitorKit

@Test(arguments: [(0, Level.ok), (59.4, .ok), (59.6, .warn), (60, .warn), (84.4, .warn), (84.6, .high), (85, .high), (100, .high)])
func levelMatchesTheNumberShown(value: Double, expected: Level) {
    #expect(Level(percent: value) == expected)
}

@Test func formatsRates() {
    #expect(Format.rate(0) == "0 KB/s")
    #expect(Format.rate(800_000) == "800 KB/s")
    #expect(Format.rate(999_600) == "1.0 MB/s")
    #expect(Format.rate(1_240_000) == "1.2 MB/s")
    #expect(Format.rate(1_200_000_000) == "1.2 GB/s")
}

@Test func splitsHistoryWhereTheHostWasDown() {
    let start = Date(timeIntervalSince1970: 0)
    let points = [0.0, 60, 120, 900, 960].map { Sample(date: start + $0, cpu: 1, memory: 1, disk: 1, sent: 0, received: 0) }
    let runs = points.splitAtGaps(longerThan: TimeRange.hour.interval * 2.5)
    #expect(runs.map(\.count) == [3, 2])
    #expect([Sample]().splitAtGaps(longerThan: 1).isEmpty)
}

@Test(arguments: Language.allCases)
func elapsedTimeUsesTheLargestUnit(language: Language) {
    let text = Strings(language)
    let expected: [(TimeInterval, String, String)] = [
        (5, "5s", "5 秒"), (59, "59s", "59 秒"), (60, "1 min", "1 分钟"), (7200, "2h", "2 小时"), (86_400 * 155, "155d", "155 天"),
    ]
    for (seconds, english, chinese) in expected {
        #expect(text.duration(seconds) == (language == .english ? english : chinese))
    }
}
