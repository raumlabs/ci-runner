import Foundation

/// Where VMs and pulled images live, and the files of one VM.
///
/// A VM is a folder holding `config.json` (CPU, memory, MAC address and the Mac's hardware identity),
/// `disk.img` and `nvram.bin`, the same layout Cirrus Labs' images use. Pulled images sit under
/// `Images/<registry>/<repository>/<tag>` and are cloned into `VMs/<name>`; a clone is an APFS copy, so it
/// takes no time and no space until the VM writes to its disk.
public enum Store {
    /// `~/Library/Application Support/ci-runner`, or `CIVM_HOME` when set (the tests use their own).
    public static var root: URL {
        if let home = ProcessInfo.processInfo.environment["CIVM_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ci-runner")
    }
    public static var vms: URL { root.appendingPathComponent("VMs") }
    public static var images: URL { root.appendingPathComponent("Images") }
    public static var ssh: URL { root.appendingPathComponent("ssh") }

    public static func vm(_ name: String) throws -> VMDir {
        guard isValidName(name) else { throw VMError.badName(name) }
        return VMDir(url: vms.appendingPathComponent(name))
    }

    public static func image(_ ref: Reference) -> VMDir {
        VMDir(url: images.appendingPathComponent(ref.host).appendingPathComponent(ref.repository).appendingPathComponent(ref.tag))
    }

    /// A VM by name, or a pulled image by reference ("ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2").
    public static func source(_ nameOrRef: String) throws -> VMDir {
        if let ref = Reference(nameOrRef) { return image(ref) }
        return try vm(nameOrRef)
    }

    /// The VMs, by name.
    public static func list() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: vms.path)) ?? []
        return names.filter { isValidName($0) && FileManager.default.fileExists(atPath: vms.appendingPathComponent($0).appendingPathComponent("config.json").path) }
            .sorted()
    }

    public static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
    }
}

public enum VMError: Error, CustomStringConvertible {
    case badName(String)
    case missing(String)
    case exists(String)
    case running(String)
    case notRunning(String)
    case badConfig(String)
    case noAddress(String)
    case unsupported(String)
    case registry(String)

    public var description: String {
        switch self {
        case .badName(let n): return "\"\(n)\" is not a VM name (letters, digits, - _ . only)"
        case .missing(let n): return "no VM or image \(n)"
        case .exists(let n): return "\(n) already exists"
        case .running(let n): return "\(n) is running"
        case .notRunning(let n): return "\(n) is not running"
        case .badConfig(let why): return "bad config.json: \(why)"
        case .noAddress(let n): return "\(n) has no IP address yet"
        case .unsupported(let why): return why
        case .registry(let why): return why
        }
    }
}

/// One VM's folder.
public struct VMDir: Sendable {
    public let url: URL
    public var name: String { url.lastPathComponent }
    public var config: URL { url.appendingPathComponent("config.json") }
    public var disk: URL { url.appendingPathComponent("disk.img") }
    public var nvram: URL { url.appendingPathComponent("nvram.bin") }
    /// Written by `civm run` while the VM runs: its process id.
    public var pidFile: URL { url.appendingPathComponent("run.pid") }

    public var exists: Bool { FileManager.default.fileExists(atPath: config.path) }

    /// The process running this VM, when there is one.
    public var runningPID: Int32? {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0,
              kill(pid, 0) == 0 || errno == EPERM else { return nil }
        return pid
    }

    public func readConfig() throws -> VMConfig { try VMConfig(contentsOf: config) }
}
