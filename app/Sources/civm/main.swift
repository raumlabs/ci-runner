// civm: the VMs ci-runner runs jobs in. The runner scripts call it; ci-runner.app carries it.
//
//   civm list [--quiet]                  VMs, with "running" or "stopped"
//   civm pull [--concurrency N] <image>  fetch an image (ghcr.io/cirruslabs/…:tag), N disk layers at a time (8)
//   civm clone <vm or image> <name>      a new VM from an image or another VM (pulls a missing image)
//   civm set <name> [--cpu N] [--memory MB] [--disk-size GB]   (the disk only grows)
//   civm run <name>                      run it, without a window, until it shuts down or is stopped
//   civm ip <name>                       its IP address
//   civm exec [-i] <name> <command…>     run a command in it as admin (-i: pass this stdin on)
//   civm stop <name> [--timeout S]       shut it down, turning it off after S seconds (default 30)
//   civm delete <name>
//   civm rename <name> <new name>
//   civm key                             the public SSH key VMs should accept
import Foundation
import VMKit

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("civm: \(message)\n".utf8))
    exit(code)
}

func usage() -> Never {
    fail("usage: civm list|pull|clone|set|run|ip|exec|stop|delete|rename|key …", code: 2)
}

/// `--name value` from args, removing both.
func option(_ name: String, _ args: inout [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

func flag(_ name: String, _ args: inout [String]) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

func pull(_ ref: Reference, concurrency: Int = 8) -> VMDir {
    let done = Store.image(ref)
    if done.exists { return done }
    print("pulling \(ref)")
    let box = PullResult()
    let semaphore = DispatchSemaphore(value: 0)
    let printer = ProgressPrinter()
    Task.detached {
        do { box.dir = try await Puller(ref).pull(concurrency: concurrency) { printer.show($0) } } catch { box.error = error }
        semaphore.signal()
    }
    semaphore.wait()
    if let error = box.error { fail("could not pull \(ref): \(error)") }
    print("pulled \(ref)")
    return box.dir!
}

final class PullResult: @unchecked Sendable { var dir: VMDir?; var error: Error? }

/// "pulling 41%" lines, one per whole percent: the app reads them for its progress ring.
final class ProgressPrinter: @unchecked Sendable {
    private var last = -1
    private let lock = NSLock()
    func show(_ fraction: Double) {
        let percent = Int(fraction * 100)
        lock.lock(); defer { lock.unlock() }
        guard percent != last else { return }
        last = percent
        print("pulling \(percent)%")
        fflush(stdout)
    }
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { usage() }
args.removeFirst()

do {
    switch command {
    case "list":
        let quiet = flag("--quiet", &args) || flag("-q", &args)
        for name in Store.list() {
            if quiet { print(name); continue }
            let running = (try? Store.vm(name))?.runningPID != nil
            print("\(name)\t\(running ? "running" : "stopped")")
        }

    case "pull":
        let concurrency = option("--concurrency", &args).map { Int($0) ?? 0 } ?? 8
        guard args.count == 1, let ref = Reference(args[0]), concurrency > 0 else { usage() }
        _ = pull(ref, concurrency: concurrency)

    case "clone":
        guard args.count == 2 else { usage() }
        let source = try Reference(args[0]).map { pull($0) } ?? Store.vm(args[0])
        try Ops.clone(source, to: args[1])

    case "set":
        let cpu = option("--cpu", &args).map { Int($0) ?? -1 }
        let memory = option("--memory", &args).map { Int($0) ?? -1 }
        let disk = option("--disk-size", &args).map { Int($0) ?? -1 }
        guard args.count == 1, cpu != -1, memory != -1, disk != -1 else { usage() }
        try Ops.set(try Store.vm(args[0]), cpu: cpu, memoryMB: memory, diskGB: disk)

    case "run":
        _ = flag("--no-graphics", &args)
        guard args.count == 1 else { usage() }
        let dir = try Store.vm(args[0])
        guard dir.exists else { throw VMError.missing(args[0]) }
        // Kept for the life of the process: the VM runs only while its Machine exists.
        let machine = MainActor.assumeIsolated { Machine(dir) }
        try MainActor.assumeIsolated { try machine.start() }
        // The main thread's run loop serves the main queue, where the VM and its callbacks live.
        withExtendedLifetime(machine) { while true { RunLoop.main.run() } }

    case "ip":
        guard args.count == 1 else { usage() }
        print(try Ops.address(try Store.vm(args[0])))

    case "exec":
        let stdin = flag("-i", &args)
        guard args.count >= 2 else { usage() }
        try Ops.exec(try Store.vm(args[0]), command: Array(args.dropFirst()), stdin: stdin)

    case "stop":
        let timeout = option("--timeout", &args).flatMap { Double($0) } ?? 30
        guard args.count == 1 else { usage() }
        try Ops.stop(try Store.vm(args[0]), timeout: timeout)

    case "delete":
        guard args.count == 1 else { usage() }
        try Ops.delete(try Store.vm(args[0]))

    case "rename":
        guard args.count == 2 else { usage() }
        try Ops.rename(try Store.vm(args[0]), to: args[1])

    case "key":
        try Remote.prepare()
        print(try String(contentsOf: Remote.publicKey, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))

    default:
        usage()
    }
} catch {
    fail("\(error)")
}
