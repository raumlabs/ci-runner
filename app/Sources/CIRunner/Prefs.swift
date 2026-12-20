import Foundation

/// Settings, in UserDefaults. The settings window binds to the same keys with @AppStorage.
enum Prefs {
    static let runnerEnabled = "runnerEnabled"
    static let slots = "slots"
    static let vmSize = "vmSize"              // "cores,megabytes"
    static let keepAwake = "keepAwake"
    static let elapsedInBar = "elapsedInBar"
    static let notifyDone = "notifyDone"
    static let notifyFailed = "notifyFailed"
    static let notifyAttention = "notifyAttention"
    static let usageInterval = "usageInterval"
    static let hiddenItems = "hiddenItems"
    static let openAtLogin = "openAtLogin"
    static let language = "language"          // "system", "ko", "en" or "ja"

    static func register() {
        UserDefaults.standard.register(defaults: [
            runnerEnabled: true, slots: 1, vmSize: "8,16384", keepAwake: true, elapsedInBar: true,
            notifyDone: false, notifyFailed: true, notifyAttention: true, usageInterval: 2.0,
            hiddenItems: [String](), openAtLogin: true, language: "system",
        ])
    }

    static var d: UserDefaults { .standard }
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
    static let logs = home.appendingPathComponent("Library/Logs/raumlabs-ci-runner")
    static let support = home.appendingPathComponent("Library/Application Support/ci-runner")
    static let status = support.appendingPathComponent("Status")
    /// The VM tool, inside this app next to its executable.
    static var civm: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/civm") }
    static let launchAgents = home.appendingPathComponent("Library/LaunchAgents")
    /// runner-loop.sh, settings.sh and prepare-image.sh, copied into the app by build.sh.
    static var scripts: URL { Bundle.main.resourceURL!.appendingPathComponent("runner") }
    static let tokenPage = URL(string: "https://github.com/settings/personal-access-tokens/new")!
    static let tokenList = URL(string: "https://github.com/settings/personal-access-tokens")!
}
