import Foundation
import Testing
@testable import MonitorKit

@Test(arguments: [(0, Level.ok), (59.94, .ok), (59.96, .warn), (60, .warn), (84.94, .warn), (84.96, .high), (85, .high), (100, .high)])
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

@Test func formatsUsageWithTheUnitOfTheTotal() {
    let megabyte = 1_048_576.0, gigabyte = 1024 * megabyte
    #expect(Format.usage(34.4 * megabyte, of: 200 * megabyte) == ("34", "200", "MB"))
    #expect(Format.usage(495_185_920, of: 2_062_295_040) == ("0.5", "1.9", "GB"))
    #expect(Format.usage(0.24 * gigabyte, of: 98.31 * gigabyte) == ("0.2", "98", "GB"))
    #expect(Format.usage(53.2 * gigabyte, of: 120 * gigabyte) == ("53.2", "120", "GB"))
    #expect(Format.usage(800 * gigabyte, of: 1536 * gigabyte) == ("0.8", "1.5", "TB"))
}

@Test func sortsProbesIntoTheLastHour() {
    let now = Date(timeIntervalSince1970: 100_000)
    func probe(_ minutesAgo: Double, _ total: Int, _ answered: Int, _ milliseconds: Double) -> Probe {
        Probe(date: now - minutesAgo * 60, total: total, answered: answered, milliseconds: milliseconds)
    }
    let probes = [probe(61, 2, 0, 0), probe(59, 2, 2, 160), probe(58, 2, 1, 110), probe(2, 2, 0, 0), probe(0, 2, 2, 180)]
    let slots = probes.slots(now: now)
    #expect(slots.count == 20)
    #expect(slots[0]?.delay == 90 && slots[0]?.loss == 25)
    #expect(slots[1] == nil, "nothing was measured")
    #expect(slots[19]?.delay == 90 && slots[19]?.loss == 50)
    #expect([probe(2, 2, 0, 0)].slots(now: now)[19]?.delay == nil, "no answer has no delay")
    #expect([Probe]().combined == nil)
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
