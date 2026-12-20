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
@MainActor
final class Setup {
    private(set) var image: ImageState = .missing
    private(set) var token = false
    private(set) var settings: [String: String] = [:]
    private var imageChecked = Date.distantPast
    private var building: Process?

    init() {
        settings = Setup.readSettings()
    }

    var ready: Bool { SetupState(image: image, token: token).ready }
    var state: SetupState { SetupState(image: image, token: token) }
    var imageName: String { settings["IMAGE"] ?? "raum-runner" }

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
        token = Shell.run("/usr/bin/security", ["find-generic-password", "-s", keychainService, "-a", keychainAccount]).status == 0

        let busy: Bool = { if case .pulling = image { return true }; return image == .building }()
        if !busy, force || image != .ready || Date().timeIntervalSince(imageChecked) > 300 {
            imageChecked = Date()
            let name = imageName
            let has = LocalVMs.list().contains { $0.name == name }
            if has { image = .ready } else if image == .ready { image = .missing }
        }
    }

    var keychainService: String { settings["KEYCHAIN_SERVICE"] ?? "raumlabs-ci-runner" }
    var keychainAccount: String { settings["KEYCHAIN_ACCOUNT"] ?? "github" }

    // MARK: The runner image

    /// Free space the image needs: the Cirrus image (about 90 GB) and the runner image cloned from it.
    static let imageSpace: UInt64 = 120_000_000_000

    /// Runs prepare-image.sh, reading civm's pull progress ("pulling 41%") from its output.
    func buildImage(env: [String: String], freeSpace: UInt64, done: @escaping @MainActor () -> Void) {
        guard building == nil else { return }
        guard freeSpace >= Setup.imageSpace else { image = .noSpace; return }
        image = .pulling(nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Paths.scripts.appendingPathComponent("prepare-image.sh").path]
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        let log = Paths.logs.appendingPathComponent("prepare-image.log")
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
                    if let fraction { self.image = .pulling(fraction) }
                    else if phaseBuild { self.image = .building }
                }
            }
        }
        p.terminationHandler = { proc in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    try? logHandle?.close()
                    self.building = nil
                    self.image = proc.terminationStatus == 0 ? .ready : .failed
                    self.refresh(force: true)
                    done()
                }
            }
        }
        do { try p.run(); building = p } catch { image = .failed }
    }

    func cancelImage() {
        building?.terminate()
    }

    nonisolated static func lastPercent(in text: String) -> Double? {
        let matches = text.matches(of: #/(\d{1,3}(?:\.\d+)?)\s?%/#)
        guard let last = matches.last, let v = Double(last.1), v <= 100 else { return nil }
        return v / 100
    }

    // MARK: The token

    enum PasteResult { case saved, noToken, rejected, failed }

    /// Takes a GitHub token from the clipboard, checks with GitHub that it can see the org's runners,
    /// and stores it in the login keychain through `security` (on its stdin, never its arguments).
    /// The clipboard is cleared afterwards if it still holds the token.
    func pasteToken(done: @escaping @MainActor (PasteResult) -> Void) {
        let board = NSPasteboard.general
        let change = board.changeCount
        let text = (board.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.wholeMatch(of: #/(github_pat_|ghp_)[A-Za-z0-9_]{20,}/#) != nil else { done(.noToken); return }
        let org = settings["ORG"] ?? "raumlabs"
        let service = keychainService, account = keychainAccount
        Task.detached {
            var request = URLRequest(url: URL(string: "https://api.github.com/orgs/\(org)/actions/runners?per_page=1")!)
            request.setValue("Bearer \(text)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let status = (try? await URLSession.shared.data(for: request))
                .flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
            guard status == 200 else {
                await MainActor.run { done(status == nil ? .failed : .rejected) }
                return
            }
            let stored = Shell.run("/usr/bin/security", ["add-generic-password", "-U", "-s", service, "-a", account, "-w"],
                                   stdin: "\(text)\n\(text)\n").status == 0
            await MainActor.run {
                if stored, board.changeCount == change { board.clearContents() }
                self.refresh()
                done(stored ? .saved : .failed)
            }
        }
    }
}
