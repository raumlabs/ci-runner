import Foundation

/// One runner slot's state, as runner-loop.sh writes it to `slot-<n>.state.json` in the log folder.
public struct SlotState: Codable, Equatable, Sendable {
    public var slot: String
    public var state: String          // watching, starting, running, backoff, error, stopped
    public var message: String        // for error and backoff: no-repos, no-registration, clone-failed, …
    public var pid: Int32
    public var since: TimeInterval    // when the state began (Unix seconds)
    public var until: TimeInterval    // when a backoff ends, else 0
    public var repos: Int
    public var interval: Int
    public var repo: String
    public var workflow: String
    public var job: String
    public var url: String
    public var vm: String

    public init(slot: String, state: String, message: String = "", pid: Int32, since: TimeInterval,
                until: TimeInterval = 0, repos: Int = 0, interval: Int = 20, repo: String = "",
                workflow: String = "", job: String = "", url: String = "", vm: String = "") {
        self.slot = slot; self.state = state; self.message = message; self.pid = pid; self.since = since
        self.until = until; self.repos = repos; self.interval = interval; self.repo = repo
        self.workflow = workflow; self.job = job; self.url = url; self.vm = vm
    }

    public static func decode(_ data: Data) -> SlotState? {
        try? JSONDecoder().decode(SlotState.self, from: data)
    }

    /// "typerail · iOS", or the repo alone when the run has no name.
    public var title: String {
        [repo, workflow].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// A VM is up for this slot: it is starting or running a job.
    public var holdsVM: Bool { state == "starting" || state == "running" }
}

/// One finished job, a line of `jobs.jsonl`.
public struct JobRecord: Codable, Equatable, Sendable {
    public var slot: String
    public var vm: String
    public var repo: String
    public var workflow: String
    public var job: String
    public var url: String
    public var started: TimeInterval
    public var ended: TimeInterval
    public var exit: Int
    /// How the job ended, from the runner's log: "succeeded", "failed" or "canceled". Older records
    /// have none, and go by the runner's exit status.
    public var result: String?

    public init(slot: String = "1", vm: String = "", repo: String, workflow: String, job: String = "",
                url: String = "", started: TimeInterval, ended: TimeInterval, exit: Int, result: String? = nil) {
        self.slot = slot; self.vm = vm; self.repo = repo; self.workflow = workflow; self.job = job
        self.url = url; self.started = started; self.ended = ended; self.exit = exit; self.result = result
    }

    public var title: String {
        let t = [repo, workflow].filter { !$0.isEmpty }.joined(separator: " · ")
        return t.isEmpty ? vm : t
    }
    public var succeeded: Bool { result.map { $0 == "succeeded" } ?? (exit == 0) }
    public var canceled: Bool { result == "canceled" }
    public var failed: Bool { !succeeded && !canceled }

    /// The workflow run's id, from its URL (…/actions/runs/50553833858).
    public var runID: Int? {
        guard let r = url.range(of: "/actions/runs/") else { return nil }
        return Int(url[r.upperBound...].prefix { $0.isNumber })
    }

    /// The newest `limit` records of a jobs.jsonl file, newest first; lines that don't parse are skipped.
    public static func recent(fromJSONLines text: String, limit: Int) -> [JobRecord] {
        let decoder = JSONDecoder()
        var out: [JobRecord] = []
        for line in text.split(separator: "\n").reversed() {
            guard let r = try? decoder.decode(JobRecord.self, from: Data(line.utf8)) else { continue }
            out.append(r)
            if out.count == limit { break }
        }
        return out
    }
}

/// A status file another program wrote into the status folder: one menu section.
///
/// ```json
/// {"title": "이미지 받기", "headline": "macos-golden-gate-xcode:27.3", "progress": 0.41,
///  "pid": 81442, "expires": "2026-12-20T11:30:00+09:00",
///  "actions": [{"title": "잠시 멈추기", "signal": "pause"}, {"title": "열기", "open": "https://…"}]}
/// ```
public struct ProviderStatus: Codable, Equatable, Sendable {
    public struct Action: Codable, Equatable, Sendable {
        public var title: String
        public var open: String?
        public var signal: String?
        public init(title: String, open: String? = nil, signal: String? = nil) {
            self.title = title; self.open = open; self.signal = signal
        }
    }

    public var title: String
    public var headline: String
    public var value: String?
    public var progress: Double?
    public var state: String?          // running, progress, warning, idle
    public var pid: Int32?
    public var expires: Date?
    public var actions: [Action]?

    public init(title: String, headline: String, value: String? = nil, progress: Double? = nil,
                state: String? = nil, pid: Int32? = nil, expires: Date? = nil, actions: [Action]? = nil) {
        self.title = title; self.headline = headline; self.value = value; self.progress = progress
        self.state = state; self.pid = pid; self.expires = expires; self.actions = actions
    }

    public static func decode(_ data: Data) -> ProviderStatus? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let seconds = try? c.decode(Double.self) { return Date(timeIntervalSince1970: seconds) }
            let text = try c.decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            if let date = f.date(from: text) { return date }
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an ISO 8601 date: \(text)")
        }
        guard let s = try? d.decode(ProviderStatus.self, from: data),
              !s.title.isEmpty, !s.headline.isEmpty else { return nil }
        return s
    }

    /// Shown only while it hasn't expired and the process it names still runs.
    public func isLive(now: Date, pidAlive: (Int32) -> Bool) -> Bool {
        if let expires, expires <= now { return false }
        if let pid, !pidAlive(pid) { return false }
        return true
    }
}
