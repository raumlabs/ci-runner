import Foundation
import RunnerCore

/// Runs one runner-loop.sh per slot and keeps them running while the runner is turned on, as launchd
/// did before. Stopping sends SIGTERM: the loop removes its VM and runner registration, then exits.
/// Slots are named as the loop names them: "1", "2" for macOS jobs, "linux-1", "linux-2", … for Linux jobs,
/// each with the environment of its kind.
@MainActor
final class Runner {
    private var processes: [String: Process] = [:]
    private var restartAt: [String: Date] = [:]
    private var launchEnvs: [String: [String: String]] = [:]
    private(set) var wanted = false

    var alive: Bool { processes.values.contains { $0.isRunning } }
    var pids: Set<Int32> { Set(processes.values.filter(\.isRunning).map(\.processIdentifier)) }

    /// Starts the slots, each with its environment, after `stop` has ended any earlier ones.
    func start(_ slots: [String: [String: String]]) {
        wanted = true
        launchEnvs = slots
        for slot in slots.keys.sorted() where processes[slot]?.isRunning != true { launch(slot) }
    }

    /// The slot names for `count` macOS slots and `linux` Linux slots.
    static func slotNames(macOS count: Int, linux: Int) -> (macOS: [String], linux: [String]) {
        ((1...max(1, count)).map(String.init), linux > 0 ? (1...linux).map { "linux-\($0)" } : [])
    }

    /// Restarts slots that ended on their own, 30 s after they did (launchd's ThrottleInterval).
    func tick(now: Date) {
        guard wanted else { return }
        for (slot, at) in restartAt where at <= now {
            restartAt[slot] = nil
            if launchEnvs[slot] != nil { launch(slot) }
        }
    }

    func stop(then done: @escaping @MainActor () -> Void = {}) {
        wanted = false
        restartAt = [:]
        let running = processes.values.filter(\.isRunning)
        running.forEach { $0.terminate() }
        DispatchQueue.global().async {
            // The loop handles TERM once its current sleep or civm call returns: allow 40 s.
            let deadline = Date().addingTimeInterval(40)
            while running.contains(where: \.isRunning), Date() < deadline { usleep(200_000) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done() } }
        }
    }

    private func launch(_ slot: String) {
        let script = Paths.scripts.appendingPathComponent("runner-loop.sh")
        let log = Paths.logs.appendingPathComponent("slot-\(slot).log")
        try? FileManager.default.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: log.path) {
            FileManager.default.createFile(atPath: log.path, contents: nil)
        }
        guard let out = try? FileHandle(forWritingTo: log) else { return }
        out.seekToEndOfFile()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, slot]
        p.environment = launchEnvs[slot]
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.processes[slot] = nil
                    if self.wanted { self.restartAt[slot] = Date().addingTimeInterval(30) }
                }
            }
        }
        do {
            try p.run()
            processes[slot] = p
        } catch {
            restartAt[slot] = Date().addingTimeInterval(30)
        }
    }

    // MARK: Reading what the loops write

    func states(now: Date) -> [SlotState] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.logs, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("slot-") && $0.pathExtension == "json" }
            .compactMap { url in try? Data(contentsOf: url) }
            .compactMap(SlotState.decode)
            .filter { processAlive($0.pid) && $0.state != "stopped" }
    }

    func recent(limit: Int) -> [JobRecord] {
        let url = Paths.logs.appendingPathComponent("jobs.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return JobRecord.recent(fromJSONLines: text, limit: limit)
    }

    // MARK: The LaunchAgent install.sh made, replaced by this app

    private var agents: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.launchAgents, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("com.raumlabs.ci-runner.") && $0.pathExtension == "plist" }
    }

    /// Stops and removes install.sh's LaunchAgents, once no job VM of theirs is running (stopping a slot
    /// mid-job would fail the job). True when none is left.
    func takeOverLaunchAgents(image: String) -> Bool {
        let found = agents
        guard !found.isEmpty else { return true }
        if LocalVMs.list().contains(where: { $0.name != image && $0.running }) { return false }
        for plist in found {
            let label = plist.deletingPathExtension().lastPathComponent
            Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
            try? FileManager.default.removeItem(at: plist)
        }
        return agents.isEmpty
    }
}
