import Foundation

/// The things the runner scripts do to VMs.
public enum Ops {
    /// Copies `source` (a VM or a pulled image) to a new VM `name`. The files are APFS clones, so this
    /// is instant. The copy gets its own MAC address when another VM already uses the source's, so two
    /// VMs running at once get different IP addresses.
    public static func clone(_ source: VMDir, to name: String) throws {
        guard source.exists else { throw VMError.missing(source.name) }
        let target = try Store.vm(name)
        guard !target.exists else { throw VMError.exists(name) }
        let fm = FileManager.default
        try fm.createDirectory(at: Store.vms, withIntermediateDirectories: true)
        let temp = VMDir(url: Store.vms.appendingPathComponent(".\(name).\(UUID().uuidString)"))
        try fm.createDirectory(at: temp.url, withIntermediateDirectories: false)
        do {
            for (from, to) in [(source.config, temp.config), (source.nvram, temp.nvram), (source.disk, temp.disk)] {
                try fm.copyItem(at: from, to: to)
            }
            var config = try temp.readConfig()
            let inUse = Set(Store.list().compactMap { try? Store.vm($0).readConfig().macAddress.lowercased() })
            if inUse.contains(config.macAddress.lowercased()) {
                var mac = VMConfig.randomMACAddress()
                while inUse.contains(mac) { mac = VMConfig.randomMACAddress() }
                config.setMACAddress(mac)
                try config.write(to: temp.config)
            }
            if target.exists { throw VMError.exists(name) }
            try fm.moveItem(at: temp.url, to: target.url)
        } catch {
            try? fm.removeItem(at: temp.url)
            throw error
        }
    }

    /// Changes a VM's CPU count and memory, and grows its disk to `diskGB` (10^9 bytes). The disk only
    /// grows, while the VM is off: the guest then has to grow its partition and file system into the room
    /// (prepare-image.sh does this for the Linux image). The file stays sparse, so the room costs nothing
    /// until the guest writes to it.
    public static func set(_ dir: VMDir, cpu: Int?, memoryMB: Int?, diskGB: Int? = nil) throws {
        guard dir.exists else { throw VMError.missing(dir.name) }
        var config = try dir.readConfig()
        if let cpu { try config.setCPU(cpu) }
        if let memoryMB { try config.setMemory(megabytes: memoryMB) }
        if let diskGB {
            if dir.runningPID != nil { throw VMError.running(dir.name) }
            let size = UInt64(diskGB) * 1_000_000_000
            let current = (try FileManager.default.attributesOfItem(atPath: dir.disk.path)[.size] as? NSNumber)?.uint64Value ?? 0
            guard size >= current else {
                throw VMError.badConfig("the disk is \(current / 1_000_000_000) GB and can only grow, not shrink to \(diskGB) GB")
            }
            if size > current {
                let handle = try FileHandle(forWritingTo: dir.disk)
                defer { try? handle.close() }
                try handle.truncate(atOffset: size)
            }
        }
        try config.write(to: dir.config)
    }

    public static func delete(_ dir: VMDir) throws {
        guard dir.exists || FileManager.default.fileExists(atPath: dir.url.path) else { throw VMError.missing(dir.name) }
        if dir.runningPID != nil { throw VMError.running(dir.name) }
        try FileManager.default.removeItem(at: dir.url)
    }

    public static func rename(_ dir: VMDir, to name: String) throws {
        guard dir.exists else { throw VMError.missing(dir.name) }
        if dir.runningPID != nil { throw VMError.running(dir.name) }
        let target = try Store.vm(name)
        guard !FileManager.default.fileExists(atPath: target.url.path) else { throw VMError.exists(name) }
        try FileManager.default.moveItem(at: dir.url, to: target.url)
    }

    /// Asks the VM's process to shut the guest down, and turns the VM off if it is still on after
    /// `timeout` seconds. Returns once the process has gone.
    public static func stop(_ dir: VMDir, timeout: TimeInterval) throws {
        guard let pid = dir.runningPID else { throw VMError.notRunning(dir.name) }
        kill(pid, timeout <= 0 ? SIGINT : SIGTERM)
        if waitForExit(pid, seconds: max(timeout, 0) + 15) { return }
        kill(pid, SIGINT)
        if waitForExit(pid, seconds: 15) { return }
        kill(pid, SIGKILL)
        _ = waitForExit(pid, seconds: 5)
        try? FileManager.default.removeItem(at: dir.pidFile)
    }

    static func waitForExit(_ pid: Int32, seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if kill(pid, 0) != 0 && errno == ESRCH { return true }
            usleep(200_000)
        }
        return false
    }

    public static func address(_ dir: VMDir) throws -> String {
        guard dir.exists else { throw VMError.missing(dir.name) }
        guard let ip = Leases.address(for: try dir.readConfig().macAddress) else { throw VMError.noAddress(dir.name) }
        return ip
    }

    /// Runs `command` in the VM over SSH in place of this process, so its output and exit status are
    /// the command's own. Does not return unless ssh could not be started.
    public static func exec(_ dir: VMDir, command: [String], stdin: Bool) throws -> Never {
        guard dir.runningPID != nil else { throw VMError.notRunning(dir.name) }
        let address = try address(dir)
        try Remote.prepare()
        let keyOnly = ProcessInfo.processInfo.environment["CIVM_KEY_ONLY"] == "1"
        let args = ["ssh"] + Remote.sshArguments(address: address, command: command, stdin: stdin, keyOnly: keyOnly)
        let env = Remote.sshEnvironment(keyOnly: keyOnly).map { "\($0.key)=\($0.value)" }
        let cArgs = args.map { strdup($0) } + [nil]
        let cEnv = env.map { strdup($0) } + [nil]
        execve("/usr/bin/ssh", cArgs, cEnv)
        throw VMError.unsupported("could not run ssh: \(String(cString: strerror(errno)))")
    }
}
