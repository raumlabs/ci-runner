import AppKit
import CryptoKit
import RunnerCore
import Security

/// Keeps ci-runner up to date from its public releases (github.com/raumlabs/ci-runner-releases).
///
/// Every 6 hours, and from Settings, it asks GitHub for the newest release. A newer one is downloaded,
/// checked against GitHub's SHA-256 of the zip, unzipped, and kept only if it is ci-runner, of that
/// version, signed with Raum Labs Inc's Developer ID and accepted by Gatekeeper (notarized). It installs
/// when no job is running and no runner image is being made: the app quits (its runner loops stop first),
/// a small script puts the new app where the old one was, and opens it.
@MainActor
final class Updater: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case downloading(String)
        case ready(String)
        case installing(String)
        /// network, download, signature or install
        case failed(String)
        /// A newer version, but the app cannot replace itself where it is (App Translocation, a folder it
        /// may not write to): the menu links to the release instead.
        case cannotReplace(String)
    }

    static let latest = URL(string: "https://api.github.com/repos/raumlabs/ci-runner-releases/releases/latest")!
    nonisolated static let bundleID = "com.raumlabs.ci-runner"
    /// Raum Labs Inc's Developer ID team. A download signed by anyone else is not installed.
    nonisolated static let team = "29G58K327S"
    static let every: TimeInterval = 6 * 3600

    @Published private(set) var phase: Phase = .idle
    let current: Version
    private var release: Release?
    private var readyApp: URL?
    private var lastCheck: Date
    private var installAsked = false
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("\(Updater.bundleID)/Updates")

    init() {
        let shown = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        current = Version(shown) ?? Version("0")!
        // The first look comes a minute after launch, so starting the app stays quick.
        lastCheck = Date().addingTimeInterval(-Self.every + 60)
    }

    /// After a launch: says so if the app was just updated, and clears the downloads.
    func launched(notify: (String) -> Void) {
        if let from = Prefs.d.string(forKey: Prefs.updatedFrom) {
            Prefs.d.removeObject(forKey: Prefs.updatedFrom)
            if Version(from) == current { phase = .failed("install") } else { notify(L.updatedTo(current.description)) }
        }
        try? FileManager.default.removeItem(at: cache)
    }

    /// What the menu offers.
    var offer: UpdateOffer? {
        switch phase {
        case .ready(let v), .installing(let v): return UpdateOffer(version: v, installsItself: true, page: release?.page ?? "")
        case .cannotReplace(let v): return UpdateOffer(version: v, installsItself: false, page: release?.page ?? "")
        default: return nil
        }
    }

    /// One line for Settings.
    var status: String {
        switch phase {
        case .idle: return ""
        case .checking: return L.checkingForUpdates
        case .upToDate: return L.upToDate
        case .downloading(let v): return L.downloadingUpdate(v)
        case .ready(let v): return L.updateReady(v, automatic: Prefs.d.bool(forKey: Prefs.autoUpdate))
        case .installing(let v): return L.installingUpdate(v)
        case .failed(let code): return L.updateProblem(code)
        case .cannotReplace: return L.cannotReplaceHere
        }
    }

    var working: Bool {
        switch phase {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    /// On each of the app's ticks: looks for a new version when it is time, and installs a ready one when
    /// nothing would be cut short (busy: a job is running or the runner image is being made).
    func tick(now: Date, busy: Bool) {
        if now.timeIntervalSince(lastCheck) >= Self.every { check() }
        if case .ready = phase, !busy, installAsked || Prefs.d.bool(forKey: Prefs.autoUpdate) { install() }
    }

    /// From the menu: install the ready version as soon as no job is running.
    func installWhenIdle() { installAsked = true }

    func check() {
        guard !working else { return }
        lastCheck = Date()
        let before = phase
        phase = .checking
        Task {
            var request = URLRequest(url: Self.latest, timeoutInterval: 30)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("ci-runner/\(current)", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200, let found = Release.parse(data) else {
                phase = .failed("network")
                return
            }
            guard found.version > current else {
                phase = .upToDate
                return
            }
            release = found
            if case .ready(let v) = before, v == found.version.description, readyApp != nil {
                phase = before
            } else if !Self.canReplaceSelf {
                phase = .cannotReplace(found.version.description)
            } else {
                await download(found)
            }
        }
    }

    private func download(_ found: Release) async {
        let version = found.version.description
        phase = .downloading(version)
        readyApp = nil
        let dir = cache.appendingPathComponent(version)
        let fm = FileManager.default
        try? fm.removeItem(at: cache)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              let (file, response) = try? await URLSession.shared.download(from: found.zip),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            phase = .failed("download")
            return
        }
        let zip = dir.appendingPathComponent("ci-runner.zip")
        guard (try? fm.moveItem(at: file, to: zip)) != nil else {
            phase = .failed("download")
            return
        }
        let checked = await Task.detached { () -> URL? in
            if let want = found.sha256 {
                guard let data = try? Data(contentsOf: zip),
                      SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == want else { return nil }
            }
            guard Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path]).status == 0 else { return nil }
            let app = dir.appendingPathComponent("ci-runner.app")
            return Self.isGenuine(app, version: version) ? app : nil
        }.value
        guard let checked else {
            try? fm.removeItem(at: cache)
            phase = .failed("signature")
            return
        }
        readyApp = checked
        phase = .ready(version)
    }

    /// The app at url is ci-runner of this version, signed by Raum Labs Inc's Developer ID with every
    /// nested part intact, and Gatekeeper accepts it as notarized.
    nonisolated static func isGenuine(_ url: URL, version: String) -> Bool {
        guard let info = Bundle(url: url)?.infoDictionary,
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == version else { return false }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let developerID = "anchor apple generic and identifier \"\(bundleID)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(developerID as CFString, [], &requirement) == errSecSuccess, let requirement
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { return false }
        return Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", url.path]).status == 0
    }

    /// The app can put a new version where it is: not run from App Translocation's read-only copy, and
    /// its folder and bundle are writable.
    static var canReplaceSelf: Bool {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/") else { return false }
        let fm = FileManager.default
        return fm.isWritableFile(atPath: app.deletingLastPathComponent().path) && fm.isWritableFile(atPath: app.path)
    }

    private func install() {
        guard case .ready(let version) = phase, let app = readyApp else { return }
        phase = .installing(version)
        let script = cache.appendingPathComponent("install.sh")
        try? FileManager.default.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
        let logURL = Paths.logs.appendingPathComponent("update.log")
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        guard (try? Self.script.write(to: script, atomically: true, encoding: .utf8)) != nil,
              let log = try? FileHandle(forWritingTo: logURL) else {
            phase = .failed("install")
            return
        }
        log.seekToEndOfFile()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, "\(getpid())", Bundle.main.bundleURL.path, app.path]
        p.standardOutput = log
        p.standardError = log
        guard (try? p.run()) != nil else {
            phase = .failed("install")
            return
        }
        Prefs.d.set(current.description, forKey: Prefs.updatedFrom)
        NSApp.terminate(nil)
    }

    /// Run once the app has quit: puts the new app where the old one was (the old one back if that
    /// fails), then opens it. Arguments: the app's pid, its path, the checked new app.
    private static let script = #"""
    set -u
    pid=$1 old=$2 new=$3
    echo "$(date '+%F %T') installing $new over $old"
    for _ in $(seq 1 600); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$pid" 2>/dev/null; then echo "the app did not quit"; exit 1; fi
    previous="$(dirname "$old")/.ci-runner-previous.app"
    rm -rf "$previous"
    if ! mv "$old" "$previous"; then echo "could not move the old app aside"; open "$old"; exit 1; fi
    if ditto "$new" "$old"; then
      rm -rf "$previous"
      echo "$(date '+%F %T') installed"
    else
      echo "could not copy the new app; putting the old one back"
      rm -rf "$old"
      mv "$previous" "$old"
    fi
    open "$old"
    """#
}
