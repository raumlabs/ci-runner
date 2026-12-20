import Foundation

/// Settings, in UserDefaults. The settings window binds to the same keys with @AppStorage.
enum Prefs {
    static let runnerEnabled = "runnerEnabled"
    static let slots = "slots"
    static let vmSize = "vmSize"              // "cores,megabytes"
    static let keepAwake = "keepAwake"
    static let resourceCheck = "resourceCheck"     // take jobs only with room for the VM
    static let onlyOnPower = "onlyOnPower"
    static let onlyWhenIdle = "onlyWhenIdle"
    static let autoUpdate = "autoUpdate"           // install new versions by itself
    static let updatedFrom = "updatedFrom"         // the version an update started from, until the next launch
    static let elapsedInBar = "elapsedInBar"
    static let notifyDone = "notifyDone"
    static let notifyFailed = "notifyFailed"
    static let notifyAttention = "notifyAttention"
    static let usageInterval = "usageInterval"
    static let hiddenItems = "hiddenItems"
    static let openAtLogin = "openAtLogin"
    static let language = "language"          // "system", "ko", "en" or "ja"
    static let owner = "owner"                // the GitHub account or organization
    static let ownerKind = "ownerKind"        // "org" or "user"
    static let label = "label"                // what workflows ask for: runs-on: [self-hosted, <label>]
    static let tokenOwner = "tokenOwner"      // the account the stored token was checked against
    static let keychainService = "keychainService"
    static let keychainAccount = "keychainAccount"

    static func register() {
        UserDefaults.standard.register(defaults: [
            runnerEnabled: true, slots: 1, vmSize: "8,16384", keepAwake: true, elapsedInBar: true,
            resourceCheck: true, onlyOnPower: false, onlyWhenIdle: false, autoUpdate: true,
            notifyDone: false, notifyFailed: true, notifyAttention: true, usageInterval: 2.0,
            hiddenItems: [String](), openAtLogin: true, language: "system",
            owner: "", ownerKind: "org", label: "ci-runner", tokenOwner: "",
            keychainService: "ci-runner", keychainAccount: "github",
        ])
    }

    static var d: UserDefaults { .standard }
    static var ownerName: String { d.string(forKey: owner) ?? "" }
    static var isOrganization: Bool { d.string(forKey: ownerKind) != "user" }
    static var labelName: String {
        let l = (d.string(forKey: label) ?? "").filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }
        return l.isEmpty ? "ci-runner" : l
    }

    /// A Mac set up before accounts could be chosen ran for raumlabs, with the label raum-mac and the
    /// token under "raumlabs-ci-runner": it keeps all three, and its logs and image move to the new names.
    static func carryOverEarlierSetup() {
        let fm = FileManager.default
        let oldLogs = Paths.home.appendingPathComponent("Library/Logs/raumlabs-ci-runner")
        if fm.fileExists(atPath: oldLogs.path), !fm.fileExists(atPath: Paths.logs.path) {
            try? fm.moveItem(at: oldLogs, to: Paths.logs)
        }
        let oldImage = Paths.support.appendingPathComponent("VMs/raum-runner")
        let image = Paths.support.appendingPathComponent("VMs/ci-runner")
        if fm.fileExists(atPath: oldImage.path), !fm.fileExists(atPath: image.path) {
            try? fm.moveItem(at: oldImage, to: image)
        }
        guard ownerName.isEmpty,
              Shell.run("/usr/bin/security", ["find-generic-password", "-s", "raumlabs-ci-runner", "-a", "github"]).status == 0
        else { return }
        d.set("raumlabs", forKey: owner)
        d.set("org", forKey: ownerKind)
        d.set("raum-mac", forKey: label)
        d.set("raumlabs-ci-runner", forKey: keychainService)
        d.set("raumlabs", forKey: tokenOwner)
    }
    static var hidden: Set<String> { Set(d.stringArray(forKey: hiddenItems) ?? []) }

    static func setHidden(_ id: String, _ hide: Bool) {
        var h = hidden
        if hide { h.insert(id) } else { h.remove(id) }
        d.set(Array(h).sorted(), forKey: hiddenItems)
    }

    static var vm: (cpu: Int, memoryMB: Int) {
        let parts = (d.string(forKey: vmSize) ?? "8,16384").split(separator: ",").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : (8, 16384)
    }
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let logs = home.appendingPathComponent("Library/Logs/ci-runner")
    static let support = home.appendingPathComponent("Library/Application Support/ci-runner")
    static let status = support.appendingPathComponent("Status")
    /// The VM tool, inside this app next to its executable.
    static var civm: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/civm") }
    static let launchAgents = home.appendingPathComponent("Library/LaunchAgents")
    /// runner-loop.sh, settings.sh and prepare-image.sh, copied into the app by build.sh.
    static var scripts: URL { Bundle.main.resourceURL!.appendingPathComponent("runner") }
    static let tokenPage = URL(string: "https://github.com/settings/personal-access-tokens/new")!
    static func gitHubUser(_ name: String) -> URL? {
        URL(string: "https://api.github.com/users/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)")
    }
    static let tokenList = URL(string: "https://github.com/settings/personal-access-tokens")!
}
