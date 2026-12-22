import Foundation

/// A VM's config.json. Kept as the JSON it was read from, so fields this tool does not use pass through
/// a change untouched.
public struct VMConfig {
    public private(set) var fields: [String: Any]

    public init(contentsOf url: URL) throws {
        guard let data = try? Data(contentsOf: url) else { throw VMError.missing(url.deletingLastPathComponent().lastPathComponent) }
        try self.init(data: data)
    }

    public init(data: Data) throws {
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw VMError.badConfig("not a JSON object")
        }
        self.fields = fields
        for key in ["macAddress", "cpuCount", "memorySize"] where fields[key] == nil {
            throw VMError.badConfig("no \(key)")
        }
        switch os {
        case "darwin":
            // A macOS VM carries the Mac hardware identity it was installed with; a Linux VM has none.
            for key in ["ecid", "hardwareModel"] where fields[key] == nil { throw VMError.badConfig("no \(key)") }
        case "linux":
            guard arch == "arm64" else { throw VMError.unsupported("only arm64 Linux VMs run on Apple silicon, not \(arch)") }
        default:
            throw VMError.unsupported("\(os) VMs are not supported: only macOS and Linux")
        }
    }

    public var os: String { fields["os"] as? String ?? "darwin" }
    public var arch: String { fields["arch"] as? String ?? "arm64" }
    public var isLinux: Bool { os == "linux" }
    public var cpuCount: Int { (fields["cpuCount"] as? NSNumber)?.intValue ?? 4 }
    public var cpuCountMin: Int { (fields["cpuCountMin"] as? NSNumber)?.intValue ?? 1 }
    public var memorySize: UInt64 { (fields["memorySize"] as? NSNumber)?.uint64Value ?? 8 << 30 }
    public var memorySizeMin: UInt64 { (fields["memorySizeMin"] as? NSNumber)?.uint64Value ?? 1 << 30 }
    public var macAddress: String { fields["macAddress"] as? String ?? "" }
    public var ecid: Data? { (fields["ecid"] as? String).flatMap { Data(base64Encoded: $0) } }
    public var hardwareModel: Data? { (fields["hardwareModel"] as? String).flatMap { Data(base64Encoded: $0) } }
    public var displayWidth: Int { ((fields["display"] as? [String: Any])?["width"] as? NSNumber)?.intValue ?? 1024 }
    public var displayHeight: Int { ((fields["display"] as? [String: Any])?["height"] as? NSNumber)?.intValue ?? 768 }

    public mutating func setCPU(_ count: Int) throws {
        guard count >= cpuCountMin else { throw VMError.badConfig("this image needs at least \(cpuCountMin) CPUs") }
        fields["cpuCount"] = count
    }

    public mutating func setMemory(megabytes: Int) throws {
        let bytes = UInt64(megabytes) * 1024 * 1024
        guard bytes >= memorySizeMin else { throw VMError.badConfig("this image needs at least \(memorySizeMin >> 20) MB") }
        fields["memorySize"] = bytes
    }

    public mutating func setMACAddress(_ mac: String) { fields["macAddress"] = mac }

    public func write(to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    /// A random, locally administered unicast MAC address, as Virtualization makes them.
    public static func randomMACAddress() -> String {
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = (bytes[0] & 0b1111_1100) | 0b10
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }
}
