import Foundation

enum Format {
    static func percent(_ value: Double) -> String { String(format: "%.1f%%", value) }

    /// The two letters as flag characters.
    static func flag(_ country: String) -> String { String(String.UnicodeScalarView(country.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 - 65 + $0.value) })) }

    /// What a gauge shows, both numbers in the unit of the total.
    static func usage(_ used: Double, of total: Double) -> (used: String, total: String, unit: String) {
        let megabyte = 1_048_576.0, gigabyte = 1024 * megabyte
        let (size, unit) = total < 1000 * megabyte ? (megabyte, "MB") : total < 1000 * gigabyte ? (gigabyte, "GB") : (1024 * gigabyte, "TB")
        func number(_ bytes: Double, decimalsBelow limit: Double) -> String { String(format: size > megabyte && bytes / size < limit ? "%.1f" : "%.0f", bytes / size) }
        return (number(used, decimalsBelow: 99.95), number(total, decimalsBelow: 9.95), unit)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let kilobytes = (bytesPerSecond / 1000).rounded()
        if kilobytes < 1000 { return "\(Int(kilobytes)) KB/s" }
        let megabytes = bytesPerSecond / 1_000_000
        return megabytes < 999.95 ? String(format: "%.1f MB/s", megabytes) : String(format: "%.1f GB/s", megabytes / 1000)
    }
}
