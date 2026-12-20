import Foundation
import RunnerCore

/// Runs one runner-loop.sh per slot and keeps them running while the runner is turned on, as launchd
/// did before. Stopping sends SIGTERM: the loop removes its VM and runner registration, then exits.
@MainActor
final class Runner {
    private var processes: [Int: Process] = [:]
    private var restartAt: [Int: Date] = [:]
    private var launchEnv: [String: String] = [:]
    private var launchSlots = 0
    private(set) var wanted = false

    var alive: Bool { processes.values.contains { $0.isRunning } }
    var pids: Set<Int32> { Set(processes.values.filter(\.isRunning).map(\.processIdentifier)) }

    func start(slots: Int, env: [String: String]) {
        wanted = true
        launchEnv = env
        launchSlots = slots
        for slot in 1...max(1, slots) where processes[slot]?.isRunning != true { launch(slot) }
    }

    /// Restarts slots that ended on their own, 30 s after they did (launchd's ThrottleInterval).
    func tick(now: Date) {
        guard wanted else { return }
        for (slot, at) in restartAt where at <= now {
            restartAt[slot] = nil
            if slot <= launchSlots { launch(slot) }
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

    private func launch(_ slot: Int) {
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
        p.arguments = [script.path, String(slot)]
        p.environment = launchEnv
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
    func takeOverLaunchAgents() -> Bool {
        let found = agents
        guard !found.isEmpty else { return true }
        if LocalVMs.list().contains(where: { $0.name.hasPrefix("raum-mac-") && $0.running }) { return false }
        for plist in found {
            let label = plist.deletingPathExtension().lastPathComponent
            Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
            try? FileManager.default.removeItem(at: plist)
        }
        return agents.isEmpty
    }
}
