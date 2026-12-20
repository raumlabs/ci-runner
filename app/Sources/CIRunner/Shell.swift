import Foundation

/// Runs a short command and returns its exit status and output. For commands that finish in a moment
/// (civm list, security); long ones use Process directly.
enum Shell {
    struct Result { let status: Int32; let out: String; let err: String }

    @discardableResult
    static func run(_ path: String, _ args: [String], stdin: String? = nil, env: [String: String]? = nil) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let env { p.environment = env }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let input = Pipe()
        p.standardInput = stdin == nil ? FileHandle.nullDevice : input
        do { try p.run() } catch { return Result(status: -1, out: "", err: "\(error)") }
        if let stdin {
            input.fileHandleForWriting.write(Data(stdin.utf8))
            try? input.fileHandleForWriting.close()
        }
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Result(status: p.terminationStatus, out: String(decoding: o, as: UTF8.self),
                      err: String(decoding: e, as: UTF8.self))
    }

    /// Runs `run` off the main thread and hands the result back on it.
    static func background(_ path: String, _ args: [String], stdin: String? = nil,
                           done: @escaping @MainActor (Result) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let r = run(path, args, stdin: stdin)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(r) } }
        }
    }

    /// The environment a runner script gets: a PATH with Homebrew and the system tools, and civm.
    static func scriptEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["CIVM"] = Paths.civm.path
        env["OWNER"] = Prefs.ownerName
        env["OWNER_KIND"] = Prefs.isOrganization ? "org" : "user"
        env["LABEL"] = Prefs.labelName
        env["KEYCHAIN_SERVICE"] = Prefs.d.string(forKey: Prefs.keychainService) ?? "ci-runner"
        env["KEYCHAIN_ACCOUNT"] = Prefs.d.string(forKey: Prefs.keychainAccount) ?? "github"
        env["LOG_DIR"] = Paths.logs.path
        for (k, v) in extra { env[k] = v }
        return env
    }
}

func processAlive(_ pid: Int32) -> Bool { pid > 0 && kill(pid, 0) == 0 }
