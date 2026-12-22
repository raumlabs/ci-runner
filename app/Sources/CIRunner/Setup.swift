import AppKit
import RunnerCore

/// The local VMs, from `civm list`.
enum LocalVMs {
    struct VM { let name: String; let running: Bool }

    static func list() -> [VM] {
        let r = Shell.run(Paths.civm.path, ["list"])
        guard r.status == 0 else { return [] }
        return r.out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            guard parts.count == 2 else { return nil }
            return VM(name: String(parts[0]), running: parts[1] == "running")
        }
    }
}

/// What the runner needs before it can start: the runner image and the GitHub token. The image it
/// makes by itself (civm, inside this app, pulls Cirrus Labs' image); the token the person pastes.
/// With Linux jobs turned on there is a second image, for them, which their slots wait for.
@MainActor
final class Setup {
    private(set) var image: ImageState = .missing
    private(set) var linuxImage: ImageState = .missing
    private(set) var token = false
    private(set) var settings: [String: String] = [:]
    private var imageChecked = Date.distantPast
    private var building: Process?
    private var linuxBuilding: Process?

    init() {
        settings = Setup.readSettings()
    }

    var ready: Bool { state.ready }
    var state: SetupState { SetupState(account: Prefs.ownerName, image: image, token: token) }
    var imageName: String { settings["MACOS_IMAGE"] ?? "ci-runner" }
    var linuxImageName: String { settings["LINUX_IMAGE"] ?? "ci-runner-linux" }

    /// settings.sh's plain NAME=value lines, for what the settings window shows.
    static func readSettings() -> [String: String] {
        let url = Paths.scripts.appendingPathComponent("settings.sh")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].allSatisfy({ $0.isUppercase || $0 == "_" || $0.isNumber }) else { continue }
            var v = String(parts[1])
            if v.hasPrefix("${"), let colon = v.range(of: ":-") { v = String(v[colon.upperBound...].dropLast()) }
            out[String(parts[0])] = v.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return out
    }

    // MARK: Checking

    func refresh(force: Bool = false) {
        // A token counts once it was checked against the account now connected.
        let stored = Shell.run("/usr/bin/security", ["find-generic-password", "-s", keychainService, "-a", keychainAccount]).status == 0
        token = stored && !Prefs.ownerName.isEmpty
            && Prefs.d.string(forKey: Prefs.tokenOwner)?.lowercased() == Prefs.ownerName.lowercased()

        if force || image != .ready || linuxImage != .ready || Date().timeIntervalSince(imageChecked) > 300 {
            imageChecked = Date()
            let names = Set(LocalVMs.list().map(\.name))
            if building == nil { image = Setup.found(names.contains(imageName), was: image) }
            if linuxBuilding == nil { linuxImage = Setup.found(names.contains(linuxImageName), was: linuxImage) }
        }
    }

    /// An image's state once civm has been asked whether it is there: a failed or full-disk attempt stays
    /// so until the person tries again.
    static func found(_ present: Bool, was state: ImageState) -> ImageState {
        if present { return .ready }
        return state == .ready ? .missing : state
    }

    var keychainService: String { Prefs.d.string(forKey: Prefs.keychainService) ?? "ci-runner" }
    var keychainAccount: String { Prefs.d.string(forKey: Prefs.keychainAccount) ?? "github" }

    // MARK: The runner image

    /// Free space an image needs: the Cirrus image and the runner image cloned from it. macOS's is about
    /// 90 GB; Ubuntu's is 5 GB, growing as its jobs fill their disks.
    static let imageSpace: UInt64 = 120_000_000_000
    static let linuxImageSpace: UInt64 = 30_000_000_000

    /// Runs prepare-image.sh for the macOS image, or with `linux` for the Linux image, reading civm's pull
    /// progress ("pulling 41%") from its output.
    func buildImage(linux: Bool = false, env: [String: String], freeSpace: UInt64, done: @escaping @MainActor () -> Void) {
        guard (linux ? linuxBuilding : building) == nil else { return }
        let set: @MainActor (ImageState) -> Void = { [unowned self] state in
            if linux { self.linuxImage = state } else { self.image = state }
        }
        guard freeSpace >= (linux ? Setup.linuxImageSpace : Setup.imageSpace) else { set(.noSpace); return }
        set(.pulling(nil))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Paths.scripts.appendingPathComponent("prepare-image.sh").path]
        var env = env
        env["GUEST"] = linux ? "linux" : "macos"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        let log = Paths.logs.appendingPathComponent(linux ? "prepare-image-linux.log" : "prepare-image.log")
        try? FileManager.default.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let logHandle = try? FileHandle(forWritingTo: log)
        pipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            logHandle?.write(data)
            let text = String(decoding: data, as: UTF8.self)
            // "cloning …" and "pulled …" mean the base image is here and the runner image is being made;
            // "pulling 41%" lines come only while the base image downloads.
            let fraction = text.contains("pulling") ? Setup.lastPercent(in: text) : nil
            let phaseBuild = text.contains("cloning ") || text.contains("pulled ") || text.contains("runner.tar.gz: OK")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let fraction { set(.pulling(fraction)) }
                    else if phaseBuild { set(.building) }
                }
            }
        }
        p.terminationHandler = { proc in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    try? logHandle?.close()
                    if linux { self.linuxBuilding = nil } else { self.building = nil }
                    set(proc.terminationStatus == 0 ? .ready : .failed)
                    self.refresh(force: true)
                    done()
                }
            }
        }
        do {
            try p.run()
            if linux { linuxBuilding = p } else { building = p }
        } catch { set(.failed) }
    }

    func cancelImage() {
        building?.terminate()
        linuxBuilding?.terminate()
    }

    nonisolated static func lastPercent(in text: String) -> Double? {
        let matches = text.matches(of: #/(\d{1,3}(?:\.\d+)?)\s?%/#)
        guard let last = matches.last, let v = Double(last.1), v <= 100 else { return nil }
        return v / 100
    }

    // MARK: The token

    enum PasteResult { case saved, noToken, rejected, doesNotFit, failed }

    /// Takes a GitHub token from the clipboard, checks with GitHub that it can manage runners for the
    /// connected account (an organization's runners, or a personal account's repos' runners), and stores
    /// it in the login keychain through `security` (on its stdin, never its arguments). The clipboard is
    /// cleared afterwards if it still holds the token.
    func pasteToken(done: @escaping @MainActor (PasteResult) -> Void) {
        let board = NSPasteboard.general
        let change = board.changeCount
        let text = (board.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.wholeMatch(of: #/(github_pat_|ghp_)[A-Za-z0-9_]{20,}/#) != nil else { done(.noToken); return }
        let owner = Prefs.ownerName, organization = Prefs.isOrganization
        let service = keychainService, account = keychainAccount
        Task.detached {
            let result = await Setup.check(token: text, owner: owner, organization: organization)
            guard result == .saved else { await MainActor.run { done(result) }; return }
            let stored = Shell.run("/usr/bin/security", ["add-generic-password", "-U", "-s", service, "-a", account, "-w"],
                                   stdin: "\(text)\n\(text)\n").status == 0
            await MainActor.run {
                if stored {
                    Prefs.d.set(owner, forKey: Prefs.tokenOwner)
                    if board.changeCount == change { board.clearContents() }
                }
                self.refresh()
                done(stored ? .saved : .failed)
            }
        }
    }

    /// Whether `token` may manage runners for `owner`: an organization's runner list must open; for a
    /// personal account the token must be the account's own and open a private repo's runner list.
    nonisolated static func check(token: String, owner: String, organization: Bool) async -> PasteResult {
        func get(_ path: String) async -> (Int, Data)? {
            var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
            return (status, data)
        }
        guard let me = await get("user") else { return .failed }
        guard me.0 == 200 else { return .rejected }
        if organization {
            guard let runners = await get("orgs/\(owner)/actions/runners?per_page=1") else { return .failed }
            return runners.0 == 200 ? .saved : .doesNotFit
        }
        let login = ((try? JSONSerialization.jsonObject(with: me.1)) as? [String: Any])?["login"] as? String ?? ""
        guard login.lowercased() == owner.lowercased() else { return .doesNotFit }
        guard let repos = await get("user/repos?affiliation=owner&visibility=private&per_page=1"), repos.0 == 200 else { return .doesNotFit }
        let first = ((try? JSONSerialization.jsonObject(with: repos.1)) as? [[String: Any]])?.first?["name"] as? String
        guard let repo = first else { return .saved }
        guard let runners = await get("repos/\(owner)/\(repo)/actions/runners?per_page=1") else { return .failed }
        return runners.0 == 200 ? .saved : .doesNotFit
    }
}
