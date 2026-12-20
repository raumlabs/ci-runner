import Foundation

/// How times, sizes and rates read in the menu.
public enum Format {
    /// Time since something began, as the menu bar shows it: "45초", "6분", "1시간 12분" (in the chosen language).
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return L.seconds(s) }
        let m = s / 60
        if m < 60 { return L.minutes(m) }
        let h = m / 60, rest = m % 60
        return rest == 0 ? L.hours(h) : L.hours(h) + L.unitGap + L.minutes(rest)
    }

    /// How long a finished job took: "45초", "7분 32초", "1시간 3분".
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return L.seconds(s) }
        let m = s / 60, sec = s % 60
        if m < 60 { return sec == 0 ? L.minutes(m) : L.minutes(m) + L.unitGap + L.seconds(sec) }
        let h = m / 60, rest = m % 60
        return rest == 0 ? L.hours(h) : L.hours(h) + L.unitGap + L.minutes(rest)
    }

    public static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }

    /// "52 GB", "7.5 GB": whole numbers from 10 GB up.
    public static func gigabytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        return gb >= 10 ? "\(Int(gb.rounded())) GB" : String(format: "%.1f GB", gb)
    }

    /// Memory in use against the total: "52 / 64 GB".
    public static func memory(used: UInt64, total: UInt64) -> String {
        let u = Double(used) / 1_073_741_824, t = Double(total) / 1_073_741_824
        let us = u >= 10 ? "\(Int(u.rounded()))" : String(format: "%.1f", u)
        return "\(us) / \(Int(t.rounded())) GB"
    }

    /// Free disk space in decimal units, as Finder counts it: "1.1 TB 남음", "512 GB 남음".
    public static func diskFree(_ bytes: UInt64) -> String {
        let tb = Double(bytes) / 1e12
        if tb >= 1 { return L.free(String(format: "%.1f TB", tb)) }
        return L.free("\(Int((Double(bytes) / 1e9).rounded())) GB")
    }

    /// Network rates in MB/s: "↓ 11 · ↑ 0.2 MB/s".
    public static func network(down: Double, up: Double) -> String {
        "↓ \(mb(down)) · ↑ \(mb(up)) MB/s"
    }

    static func mb(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond) / 1e6
        if v >= 10 { return "\(Int(v.rounded()))" }
        if v >= 0.1 || v == 0 { return String(format: "%.1f", v) }
        return String(format: "%.2f", v)
    }
}
