import Foundation

/// This Mac's usage at one moment.
public struct Usage: Equatable, Sendable {
    public var cpu: Double                 // 0…1
    public var memoryUsed: UInt64
    public var memoryTotal: UInt64
    public var diskFree: UInt64
    public var diskTotal: UInt64
    public var down: Double                // bytes a second
    public var up: Double
    public var battery: Int?               // percent; nil on a Mac without one
    public var charging: Bool

    public init(cpu: Double, memoryUsed: UInt64, memoryTotal: UInt64, diskFree: UInt64, diskTotal: UInt64,
                down: Double, up: Double, battery: Int?, charging: Bool) {
        self.cpu = cpu; self.memoryUsed = memoryUsed; self.memoryTotal = memoryTotal; self.diskFree = diskFree
        self.diskTotal = diskTotal; self.down = down; self.up = up; self.battery = battery; self.charging = charging
    }
}

public enum ImageState: Equatable, Sendable { case ready, missing, pulling(Double?), building, failed, noSpace }

public struct SetupState: Equatable, Sendable {
    /// The GitHub account or organization, empty until one is connected.
    public var account: String
    public var image: ImageState
    /// A token for that account is in the keychain.
    public var token: Bool
    public init(account: String, image: ImageState, token: Bool) {
        self.account = account; self.image = image; self.token = token
    }
    public var ready: Bool { !account.isEmpty && image == .ready && token }
}

public struct ProviderEntry: Equatable, Sendable {
    public var id: String
    public var status: ProviderStatus
    public init(id: String, status: ProviderStatus) { self.id = id; self.status = status }
}

/// Everything the menu is drawn from.
public struct Snapshot: Equatable, Sendable {
    public var setup: SetupState
    public var runnerEnabled: Bool
    public var runnerAlive: Bool
    public var slots: [SlotState]
    public var recent: [JobRecord]
    public var providers: [ProviderEntry]
    public var usage: Usage?
    public var elapsedInBar: Bool
    public var hidden: Set<String>
    /// Runs whose failed jobs were sent to run again from the menu: their failure is no longer shown.
    public var retried: Set<String>
    /// A newer version of ci-runner, once it is downloaded and checked (or found, when it can't install itself).
    public var update: UpdateOffer?
    public var now: Date

    public init(setup: SetupState, runnerEnabled: Bool, runnerAlive: Bool, slots: [SlotState] = [],
                recent: [JobRecord] = [], providers: [ProviderEntry] = [], usage: Usage? = nil,
                elapsedInBar: Bool = true, hidden: Set<String> = [], retried: Set<String> = [],
                update: UpdateOffer? = nil, now: Date) {
        self.setup = setup; self.runnerEnabled = runnerEnabled; self.runnerAlive = runnerAlive
        self.slots = slots; self.recent = recent; self.providers = providers; self.usage = usage
        self.elapsedInBar = elapsedInBar; self.hidden = hidden; self.retried = retried; self.update = update
        self.now = now
    }
}

/// The right-hand side of a menu row.
public enum RowValue: Equatable, Sendable {
    case text(String)
    case spinner(String)                   // the macOS spinner, then the text
    case ring(Double, String)              // a progress ring, then the text
    case meter(Double, String, warn: Bool) // the text, then an 8-step level meter
    case check
    case error(String)                     // a red dot, then the text: something failed
    case pending(String)                   // an orange dot, then the text: waiting
}

public enum MenuAction: Equatable, Sendable {
    case open(String)
    case rerun(repo: String, runID: Int, url: String)
    case connectAccount, pasteToken, openTokenPage, buildImage
    case startRunner, stopRunner
    case activityMonitor
    case signal(provider: String, signal: String)
    case installUpdate
    case settings, quit
}

public enum MenuEntry: Equatable, Sendable {
    case header(String)
    case item(id: String, title: String, value: RowValue? = nil, action: MenuAction? = nil, key: String? = nil,
              submenu: [MenuEntry]? = nil, emphasized: Bool = false)
    case separator
}

/// What the menu bar shows.
public enum BarIcon: Equatable, Sendable {
    case idle                              // a dot
    case running(String?)                  // the spinner, and the time if asked for
    case progress(Double, String)          // a ring and the percent
    case attention                         // the cat and an orange mark: waiting on the person
    case error                             // the cat and a red mark: something failed
    case off                               // a hollow dot: the runner is turned off
}

public enum MenuModel {
    public static let maxVMs = 2

    public static func build(_ s: Snapshot) -> (bar: BarIcon, entries: [MenuEntry]) {
        var sections: [[MenuEntry]] = []
        var bar: BarIcon = .idle

        if !s.hidden.contains("ci") {
            let (ci, ciBar) = ciSection(s)
            sections.append(ci)
            bar = ciBar
            if s.setup.ready, let failed = lastFailure(s) { sections.append(failureSection(failed)) }
            if s.setup.ready, !s.recent.isEmpty { sections.append(recentSection(s)) }
        }
        for p in s.providers where !s.hidden.contains(p.id) {
            sections.append(providerSection(p))
            if bar == .idle {
                if let f = p.status.progress { bar = .progress(f, Format.percent(f)) }
                else if p.status.state == "running" { bar = .running(nil) }
                else if p.status.state == "warning" { bar = .attention }
            }
        }
        if !s.hidden.contains("mac"), let u = s.usage {
            // Out of the slots this Mac runs (macOS and Linux together), or macOS's two when none runs yet.
            sections.append(macSection(u, vms: s.slots.filter(\.holdsVM).count, of: s.slots.isEmpty ? maxVMs : s.slots.count))
        }

        var entries: [MenuEntry] = []
        for (i, section) in sections.enumerated() {
            if i > 0 { entries.append(.separator) }
            entries += section
        }
        if !entries.isEmpty { entries.append(.separator) }
        if let offer = s.update {
            if offer.installsItself {
                // It installs when no job is running; until then the row says it waits for the job.
                let busy = s.slots.contains(where: \.holdsVM)
                entries.append(.item(id: "update", title: L.installUpdate(offer.version),
                                     value: busy ? .pending(L.afterTheJob) : nil, action: .installUpdate))
            } else {
                entries.append(.item(id: "update", title: L.getVersion(offer.version),
                                     action: offer.page.isEmpty ? nil : .open(offer.page)))
            }
        }
        entries.append(.item(id: "settings", title: L.settings, action: .settings))
        entries.append(.item(id: "quit", title: L.quit, action: .quit))
        return (bar, entries)
    }

    static func ciSection(_ s: Snapshot) -> ([MenuEntry], BarIcon) {
        guard s.setup.ready else { return setupSection(s.setup) }

        var e: [MenuEntry] = [.header(L.ciRunner)]
        var bar: BarIcon = .idle
        if !s.runnerEnabled {
            e.append(.item(id: "ci-state", title: L.runnerIsOff))
            e.append(.item(id: "ci-toggle", title: L.turnRunnerOn, action: .startRunner))
            return (e, .off)
        }

        let active = s.slots.filter(\.holdsVM).sorted { $0.slot < $1.slot }
        if !active.isEmpty {
            for slot in active {
                let title = slot.title.isEmpty ? L.jobStarting : slot.title
                e.append(.item(id: "job-\(slot.slot)", title: title,
                               value: .spinner(Format.elapsed(s.now.timeIntervalSince1970 - slot.since)),
                               action: slot.url.isEmpty ? nil : .open(slot.url)))
            }
            let first = active[0]
            bar = .running(s.elapsedInBar ? Format.elapsed(s.now.timeIntervalSince1970 - first.since) : nil)
        } else if let failing = s.slots.first(where: { $0.state == "error" }) {
            e.append(.item(id: "ci-state", title: problem(failing.message), value: .error("")))
            bar = .error
        } else if let resting = s.slots.first(where: { $0.state == "backoff" }) {
            let left = max(0, resting.until - s.now.timeIntervalSince1970)
            e.append(.item(id: "ci-state", title: L.retryingSoon, value: .pending(Format.elapsed(left))))
            bar = .attention
        } else if !s.slots.isEmpty, s.slots.allSatisfy({ $0.state == "paused" }) {
            // Not taking jobs for now (no room, on battery, in use): another Mac on the account takes them.
            e.append(.item(id: "ci-state", title: L.paused, value: .pending(L.pauseReason(s.slots[0].message))))
        } else if !s.runnerAlive || s.slots.isEmpty {
            e.append(.item(id: "ci-state", title: L.startingRunner, value: .spinner("")))
        } else {
            let repos = s.slots.map(\.repos).max() ?? 0
            e.append(.item(id: "ci-state", title: L.waitingForJobs, value: .pending(repos > 0 ? L.repos(repos) : "")))
        }
        if lastFailure(s) != nil, bar == .idle || bar == .attention { bar = .error }
        e.append(.item(id: "ci-toggle", title: L.turnRunnerOff, action: .stopRunner))
        return (e, bar)
    }

    static func setupSection(_ setup: SetupState) -> ([MenuEntry], BarIcon) {
        var e: [MenuEntry] = [.header(L.setUpRunner)]
        var bar: BarIcon = .attention

        switch setup.image {
        case .ready: e.append(.item(id: "image", title: L.runnerImage, value: .check))
        case .missing: e.append(.item(id: "image", title: L.getRunnerImage, action: .buildImage))
        case .noSpace: e.append(.item(id: "image", title: L.getRunnerImage, value: .error(L.notEnoughSpace)))
        case .failed: e.append(.item(id: "image", title: L.getRunnerImage, value: .error(L.tryAgain), action: .buildImage))
        case .building:
            e.append(.item(id: "image", title: L.buildingRunnerImage, value: .spinner("")))
            bar = .running(nil)
        case .pulling(let f):
            if let f {
                e.append(.item(id: "image", title: L.getRunnerImage, value: .ring(f, Format.percent(f))))
                bar = .progress(f, Format.percent(f))
            } else {
                e.append(.item(id: "image", title: L.getRunnerImage, value: .spinner("")))
                bar = .running(nil)
            }
        }

        if setup.account.isEmpty {
            e.append(.item(id: "account", title: L.connectGitHub, action: .connectAccount, emphasized: true))
        } else {
            e.append(.item(id: "account", title: "GitHub: \(setup.account)", value: .check, action: .connectAccount))
            if setup.token {
                e.append(.item(id: "token", title: L.gitHubToken, value: .check))
            } else {
                e.append(.item(id: "token", title: L.pasteGitHubToken, action: .pasteToken, emphasized: true))
                e.append(.item(id: "token-page", title: L.openTokenPage, action: .openTokenPage))
            }
        }
        e.append(.item(id: "runner", title: L.turnRunnerOn, value: .pending(L.waiting)))
        return (e, bar)
    }

    /// A failed job in its own section: clicking it opens its run (the log) on GitHub, and "Try Again" under
    /// it starts its failed jobs again.
    static func failureSection(_ job: JobRecord) -> [MenuEntry] {
        let took = Format.duration(job.ended - job.started)
        var e: [MenuEntry] = [.header(L.failedJob),
                              .item(id: "failed", title: job.title, value: .error(took),
                                    action: job.url.isEmpty ? nil : .open(job.url))]
        if let run = job.runID {
            e.append(.item(id: "failed-retry", title: L.tryAgain, action: .rerun(repo: job.repo, runID: run, url: job.url)))
        }
        return e
    }

    /// The newest failed job of the last day that nothing has made up for: no later run of the same
    /// workflow succeeded, and it was not sent to run again. A job of another repo passing after it does
    /// not hide it.
    static func lastFailure(_ s: Snapshot) -> JobRecord? {
        for (i, job) in s.recent.enumerated() where job.failed {
            guard s.now.timeIntervalSince1970 - job.ended < 86_400 else { return nil }
            let fixed = s.recent[..<i].contains { $0.repo == job.repo && $0.workflow == job.workflow && $0.succeeded }
            if !fixed, !s.retried.contains(job.url) { return job }
        }
        return nil
    }

    /// The last three jobs, each opening its run on GitHub.
    static func recentSection(_ s: Snapshot) -> [MenuEntry] {
        [.header(L.recentJobs)] + s.recent.prefix(3).enumerated().map { i, r in
            let took = Format.duration(r.ended - r.started)
            return .item(id: "recent-\(i)", title: r.title, value: r.failed ? .error(took) : .text(took),
                         action: r.url.isEmpty ? nil : .open(r.url))
        }
    }

    static func providerSection(_ p: ProviderEntry) -> [MenuEntry] {
        let st = p.status
        var value: RowValue?
        if let f = st.progress { value = .ring(f, st.value ?? Format.percent(f)) }
        else if st.state == "running" { value = .spinner(st.value ?? "") }
        else if st.state == "warning" { value = .pending(st.value ?? "") }
        else if let v = st.value { value = .text(v) }
        var e: [MenuEntry] = [.header(st.title), .item(id: "\(p.id)-headline", title: st.headline, value: value)]
        for (i, a) in (st.actions ?? []).enumerated() {
            let action: MenuAction? = a.open.map { .open($0) } ?? a.signal.map { .signal(provider: p.id, signal: $0) }
            e.append(.item(id: "\(p.id)-action-\(i)", title: a.title, action: action))
        }
        return e
    }

    static func macSection(_ u: Usage, vms: Int, of slots: Int) -> [MenuEntry] {
        let mem = u.memoryTotal == 0 ? 0 : Double(u.memoryUsed) / Double(u.memoryTotal)
        let disk = u.diskTotal == 0 ? 0 : 1 - Double(u.diskFree) / Double(u.diskTotal)
        let power: String
        if let b = u.battery { power = u.charging ? L.charging(b) : "\(b)%" } else { power = L.pluggedIn }
        return [
            .header(L.thisMac),
            .item(id: "cpu", title: "CPU", value: .meter(u.cpu, Format.percent(u.cpu), warn: u.cpu > 0.85), action: .activityMonitor),
            .item(id: "memory", title: L.memory, value: .meter(mem, Format.memory(used: u.memoryUsed, total: u.memoryTotal), warn: mem > 0.8), action: .activityMonitor),
            .item(id: "disk", title: L.disk, value: .meter(disk, Format.diskFree(u.diskFree), warn: u.diskFree < 100_000_000_000), action: .activityMonitor),
            .item(id: "vm", title: "VM", value: .text("\(vms) / \(slots)"), action: .activityMonitor),
            .item(id: "network", title: L.network, value: .text(Format.network(down: u.down, up: u.up)), action: .activityMonitor),
            .item(id: "power", title: L.power, value: .text(power), action: .activityMonitor),
        ]
    }

    public static func problem(_ code: String) -> String { L.problem(code) }
}
