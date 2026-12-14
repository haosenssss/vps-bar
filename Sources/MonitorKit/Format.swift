import Foundation

enum Format {
    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func rate(_ bytesPerSecond: Double) -> String {
        let kilobytes = (bytesPerSecond / 1000).rounded()
        if kilobytes < 1000 { return "\(Int(kilobytes)) KB/s" }
        let megabytes = bytesPerSecond / 1_000_000
        return megabytes < 999.95 ? String(format: "%.1f MB/s", megabytes) : String(format: "%.1f GB/s", megabytes / 1000)
    }
}
