import Foundation

/// The addresses macOS's DHCP server handed to VMs on the shared network, from /var/db/dhcpd_leases.
///
/// ```
/// {
///     name=admins-Virtual-Machine
///     ip_address=192.168.64.5
///     hw_address=1,a2:f4:9b:b0:a0:68
///     identifier=1,a2:f4:9b:b0:a0:68
///     lease=0x6766a9b1
/// }
/// ```
/// The MAC address drops leading zeros ("a:2:…"), and `lease` is when it expires, in hex seconds.
public enum Leases {
    public static let file = URL(fileURLWithPath: "/var/db/dhcpd_leases")

    /// The address leased to `mac` that expires last and has not expired yet.
    public static func address(for mac: String, in text: String, now: Date = Date()) -> String? {
        guard let wanted = normalize(mac) else { return nil }
        var best: (ip: String, expires: Double)?
        for block in text.components(separatedBy: "}") {
            var fields: [String: String] = [:]
            for line in block.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard let eq = trimmed.firstIndex(of: "=") else { continue }
                fields[String(trimmed[..<eq])] = String(trimmed[trimmed.index(after: eq)...])
            }
            guard let hw = fields["hw_address"], let ip = fields["ip_address"], let lease = fields["lease"] else { continue }
            let parts = hw.split(separator: ",", maxSplits: 1)
            guard parts.count == 2, parts[0] == "1", normalize(String(parts[1])) == wanted else { continue }
            let hex = lease.hasPrefix("0x") ? String(lease.dropFirst(2)) : lease
            guard let expires = UInt64(hex, radix: 16).map({ Double($0) }), expires > now.timeIntervalSince1970 else { continue }
            if best == nil || expires > best!.expires { best = (ip, expires) }
        }
        return best?.ip
    }

    public static func address(for mac: String) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return address(for: mac, in: text)
    }

    /// "a:2:3b:…" and "0a:02:3b:…" both as "0a:02:3b:…".
    static func normalize(_ mac: String) -> String? {
        let parts = mac.lowercased().split(separator: ":")
        guard parts.count == 6 else { return nil }
        var out: [String] = []
        for p in parts {
            guard let byte = UInt8(p, radix: 16) else { return nil }
            out.append(String(format: "%02x", byte))
        }
        return out.joined(separator: ":")
    }
}
