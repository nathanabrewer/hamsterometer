import Foundation

public enum Format {
    public static func percent(_ value: Float) -> String {
        "\(Int((max(0, value) * 100).rounded()))%"
    }

    public static func percent(_ value: Double) -> String {
        percent(Float(value))
    }

    /// "21.4" for fractional core counts, "36" for whole ones.
    public static func cores(_ value: Float) -> String {
        value >= 9.95 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    /// Memory sizes use binary units, as Activity Monitor does.
    public static func memory(_ bytes: Double) -> String {
        scaled(bytes, base: 1024, units: ["B", "KB", "MB", "GB", "TB"])
    }

    /// Transfer amounts use decimal units, as Finder and network tools do.
    public static func bytes(_ bytes: Double) -> String {
        scaled(bytes, base: 1000, units: ["B", "KB", "MB", "GB", "TB"])
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        bytes(bytesPerSecond) + "/s"
    }

    /// Menu bar form: "1.2M", "340K", "0".
    public static func compactRate(_ bytesPerSecond: Double) -> String {
        let units = ["", "K", "M", "G", "T"]
        var value = max(0, bytesPerSecond)
        var index = 0
        while value >= 1000, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        if index == 0 { return value < 1 ? "0" : String(format: "%.0f", value) }
        return value < 10 ? String(format: "%.1f%@", value, units[index]) : String(format: "%.0f%@", value, units[index])
    }

    public static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(secs)s" }
        return "\(secs)s"
    }

    private static func scaled(_ value: Double, base: Double, units: [String]) -> String {
        var value = max(0, value)
        var index = 0
        while value >= base, index < units.count - 1 {
            value /= base
            index += 1
        }
        if index == 0 { return String(format: "%.0f %@", value, units[0]) }
        let digits = value < 10 ? 1 : 0
        return String(format: "%.\(digits)f %@", value, units[index])
    }
}

extension Duration {
    var seconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
