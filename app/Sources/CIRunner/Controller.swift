import AppKit
import RunnerCore
import ServiceManagement

/// Ties it together: every few seconds it reads the runner, the setup, this Mac and the status folder,
/// moves setup along by itself, keeps the runner as the settings ask, and redraws the menu.
@MainActor
final class Controller: ObservableObject {
    let runner = Runner()
    let setup = Setup()
    let updater = Updater()
    private let usage = UsageSampler()
    private let notifier = Notifier()
    private var menu: StatusMenu?
    private let settingsWindow = SettingsWindow()
    private var timer: Timer?
    private var interval: Double = 0
    private var lastSetupCheck = Date.distantPast
    private var tookOver = false
    private var runnerConfig = ""
    private var restarting = false
    /// Run URLs whose failed jobs were sent to run again from the menu or a notification.
    private var retried: Set<String> = []

    @Published private(set) var tokenPresent = false
    @Published private(set) var providers: [ProviderEntry] = []
    @Published private(set) var imageReady = false
    @Published private(set) var linuxImage: ImageState = .missing

    var owner: String { Prefs.ownerName }
    var xcode: String { (setup.settings["MACOS_BASE_IMAGE"] ?? "").split(separator: ":").last.map { "Xcode \($0)" } ?? "" }
    /// "Ubuntu 24.04", from the Linux base image's name and tag.
    var linuxSystem: String {
        let ref = setup.settings["LINUX_BASE_IMAGE"] ?? ""
        guard let colon = ref.lastIndex(of: ":") else { return "" }
        let name = ref[..<colon].split(separator: "/").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
        return "\(name) \(ref[ref.index(after: colon)...])"
    }
    var runnerVersion: String { setup.settings["RUNNER_VERSION"] ?? "" }

    func start() {
        Prefs.register()
        Prefs.carryOverEarlierSetup()
        L.current = { Lang.resolve(Prefs.d.string(forKey: Prefs.language) ?? "system") }
        applyLoginItem()
        let menu = StatusMenu()
        menu.onAction = { [weak self] in self?.perform($0) }
        menu.onOpen = { [weak self] in self?.tick() }
        notifier.onAction = { [weak self] in self?.perform($0) }
        self.menu = menu
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        updater.launched { [weak self] in self?.notifier.note($0) }
        setup.refresh(force: true)
        lastSetupCheck = Date()
        tick()
        schedule()
    }

    private func schedule() {
        let wanted = max(1, Prefs.d.double(forKey: Prefs.usageInterval))
        guard wanted != interval else { return }
        interval = wanted
        timer?.invalidate()
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func settingsChanged() {
        notifier.registerCategories()
        schedule()
        applyLoginItem()
        tick()
    }

    func tick() {
        let now = Date()
        if now.timeIntervalSince(lastSetupCheck) > 30 { setup.refresh(); lastSetupCheck = now }
        let sample = usage.sample()
        advanceSetup(freeSpace: sample.diskFree)
        keepRunner()
        runner.tick(now: now)

        let slots = runner.states(now: now)
        let recent = runner.recent(limit: 8)
        notifier.jobs(recent)
        let found = StatusFolder.read(now: now)
        if found != providers { providers = found }
        if tokenPresent != setup.token { tokenPresent = setup.token }
        if imageReady != (setup.image == .ready) { imageReady = setup.image == .ready }
        if linuxImage != setup.linuxImage { linuxImage = setup.linuxImage }

        // An update waits for the running job and for a runner image being made.
        var makingImage = false
        for state in [setup.image, setup.linuxImage] {
            switch state {
            case .building, .pulling: makingImage = true
            default: break
            }
        }
        if !quitting { updater.tick(now: now, busy: makingImage || slots.contains(where: \.holdsVM)) }

        let snapshot = Snapshot(setup: setup.state, runnerEnabled: Prefs.d.bool(forKey: Prefs.runnerEnabled),
                                runnerAlive: runner.alive || !tookOver, slots: slots, recent: recent,
                                providers: found, usage: sample, elapsedInBar: Prefs.d.bool(forKey: Prefs.elapsedInBar),
                                hidden: Prefs.hidden, retried: retried, update: updater.offer, now: now)
        let (bar, entries) = MenuModel.build(snapshot)
        menu?.update(bar: bar, entries: entries)
        settingsWindow.relabel()
        notifier.attention(!setup.token && setup.image != .missing, L.pasteTokenToStart)
    }

    // MARK: Setup and the runner

    /// The runner images come by themselves, the macOS one first and the Linux one once Linux jobs are
    /// turned on; a failure waits for the person to try again.
    private func advanceSetup(freeSpace: UInt64) {
        if setup.image == .missing {
            setup.buildImage(env: Shell.scriptEnvironment(), freeSpace: freeSpace) { [weak self] in self?.tick() }
        } else if setup.image == .ready, Prefs.d.bool(forKey: Prefs.linuxEnabled), setup.linuxImage == .missing {
            setup.buildImage(linux: true, env: Shell.scriptEnvironment(), freeSpace: freeSpace) { [weak self] in self?.tick() }
        }
    }

    /// Linux slots run once Linux jobs are turned on and their image is here.
    private var linuxSlots: Int {
        guard Prefs.d.bool(forKey: Prefs.linuxEnabled), setup.linuxImage == .ready else { return 0 }
        return min(4, max(1, Prefs.d.integer(forKey: Prefs.linuxSlots)))
    }

    private var wantedConfig: String {
        let vm = Prefs.vm, linuxVM = Prefs.linuxVM
        return "\(Prefs.d.integer(forKey: Prefs.slots)),\(vm.cpu),\(vm.memoryMB),\(Prefs.d.bool(forKey: Prefs.keepAwake)),"
            + "\(Prefs.ownerName),\(Prefs.isOrganization),\(Prefs.labelName),"
            + "\(Prefs.d.bool(forKey: Prefs.resourceCheck)),\(Prefs.d.bool(forKey: Prefs.onlyOnPower)),\(Prefs.d.bool(forKey: Prefs.onlyWhenIdle)),"
            + "\(linuxSlots),\(linuxVM.cpu),\(linuxVM.memoryMB),\(Prefs.linuxLabelName)"
    }

    private func keepRunner() {
        guard setup.ready, !restarting, !quitting else { return }
        if !tookOver {
            tookOver = runner.takeOverLaunchAgents(image: setup.imageName)
            if !tookOver { return }
        }
        let enabled = Prefs.d.bool(forKey: Prefs.runnerEnabled)
        if enabled, !runner.wanted {
            launch()
        } else if !enabled, runner.wanted {
            restarting = true
            runner.stop { [weak self] in self?.restarting = false; self?.tick() }
        } else if enabled, runnerConfig != wantedConfig,
                  !runner.states(now: Date()).contains(where: \.holdsVM) {
            // Size or slot changes wait for the running job; then the loops restart with them.
            restarting = true
            runner.stop { [weak self] in
                guard let self else { return }
                self.restarting = false
                self.launch()
            }
        }
    }

    private func launch() {
        let vm = Prefs.vm, linuxVM = Prefs.linuxVM
        let slots = min(2, max(1, Prefs.d.integer(forKey: Prefs.slots)))
        let names = Runner.slotNames(macOS: slots, linux: linuxSlots)
        let common = [
            "LOOPS": "\(names.macOS.count + names.linux.count)",
            "KEEP_AWAKE": Prefs.d.bool(forKey: Prefs.keepAwake) ? "1" : "0",
            "RESOURCE_CHECK": Prefs.d.bool(forKey: Prefs.resourceCheck) ? "1" : "0",
            "ONLY_ON_POWER": Prefs.d.bool(forKey: Prefs.onlyOnPower) ? "1" : "0",
            "ONLY_WHEN_IDLE": Prefs.d.bool(forKey: Prefs.onlyWhenIdle) ? "1" : "0",
        ]
        let macEnv = Shell.scriptEnvironment(extra: common.merging([
            "GUEST": "macos", "SLOTS": "\(slots)", "CPU": "\(vm.cpu)", "MEMORY_MB": "\(vm.memoryMB)",
        ]) { $1 })
        let linuxEnv = Shell.scriptEnvironment(extra: common.merging([
            "GUEST": "linux", "SLOTS": "\(names.linux.count)", "CPU": "\(linuxVM.cpu)", "MEMORY_MB": "\(linuxVM.memoryMB)",
            "LABEL": Prefs.linuxLabelName,
        ]) { $1 })
        var all: [String: [String: String]] = [:]
        for name in names.macOS { all[name] = macEnv }
        for name in names.linux { all[name] = linuxEnv }
        runner.start(all)
        runnerConfig = wantedConfig
    }

    func rebuildImage() {
        setup.buildImage(env: Shell.scriptEnvironment(), freeSpace: usage.freeDisk) { [weak self] in self?.tick() }
        tick()
    }

    #if DEBUG
    /// The menu as it is now (this Mac's slots and recent jobs), then three made-up states that show a
    /// running job, waiting and a failure side by side, for SettingsWindow.snapshot.
    func menuSnapshots() -> [[MenuEntry]] {
        let now = Date(), t = now.timeIntervalSince1970
        func entries(_ slots: [SlotState], _ recent: [JobRecord]) -> [MenuEntry] {
            MenuModel.build(Snapshot(setup: setup.state, runnerEnabled: true, runnerAlive: true, slots: slots, recent: recent,
                                     usage: usage.sample(), elapsedInBar: true, hidden: [], now: now)).entries
        }
        let failed = JobRecord(repo: "example-app", workflow: "CI", url: "https://example.com/1", started: t - 412, ended: t - 60, exit: 0, result: "failed")
        let passed = JobRecord(repo: "example-app", workflow: "Deploy (dev)", started: t - 900, ended: t - 640, exit: 0, result: "succeeded")
        return [
            entries(runner.states(now: now), runner.recent(limit: 8)),
            entries([SlotState(slot: "linux-1", state: "running", pid: 1, since: t - 312, repo: "example-app", workflow: "CI", job: "Typecheck")],
                    [failed, passed]),
            entries([SlotState(slot: "1", state: "watching", pid: 1, since: t, repos: 6)], [passed]),
            entries([SlotState(slot: "1", state: "error", message: "no-repos", pid: 1, since: t)], [failed, passed]),
        ]
    }

    /// What the settings window shows, read once, for SettingsWindow.snapshot (no runner, no menu).
    func prepareForSnapshot() {
        Prefs.register()
        L.current = { Lang.resolve(Prefs.d.string(forKey: Prefs.language) ?? "system") }
        setup.refresh(force: true)
        tokenPresent = setup.token
        imageReady = setup.image == .ready
        linuxImage = setup.linuxImage
    }
    #endif

    func rebuildLinuxImage() {
        setup.buildImage(linux: true, env: Shell.scriptEnvironment(), freeSpace: usage.freeDisk) { [weak self] in self?.tick() }
        tick()
    }

    // MARK: Menu actions

    func perform(_ action: MenuAction) {
        switch action {
        case .open(let link): if let url = URL(string: link) { NSWorkspace.shared.open(url) }
        case let .rerun(repo, runID, url): rerun(repo: repo, runID: runID, url: url)
        case .connectAccount: connectAccount()
        case .pasteToken: pasteToken()
        case .openTokenPage: openTokenPage()
        case .buildImage: rebuildImage()
        case .startRunner: Prefs.d.set(true, forKey: Prefs.runnerEnabled)
        case .stopRunner: Prefs.d.set(false, forKey: Prefs.runnerEnabled)
        case .activityMonitor:
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                               configuration: NSWorkspace.OpenConfiguration())
        case let .signal(provider, signal): StatusFolder.signal(provider: provider, signal)
        case .installUpdate: updater.installWhenIdle()
        case .settings: openSettings()
        case .quit: NSApp.terminate(nil)
        }
        tick()
    }

    func pasteToken() {
        setup.pasteToken { [weak self] result in
            self?.tick()
            let text: String
            switch result {
            case .saved: return
            case .noToken: text = L.noTokenOnClipboard
            case .rejected: text = L.tokenRejected
            case .doesNotFit: text = L.tokenDoesNotFit(self?.owner ?? "")
            case .failed: text = L.tokenNotSaved
            }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = text
            alert.addButton(withTitle: L.ok)
            alert.addButton(withTitle: L.openTokenPage)
            if alert.runModal() == .alertSecondButtonReturn { self?.openTokenPage() }
        }
    }

    /// Starts the run's failed jobs again through GitHub, with the runner's token. A token that may
    /// only read Actions is refused; the person is told so and can re-run from GitHub's page instead.
    func rerun(repo: String, runID: Int, url: String) {
        let org = self.owner, service = setup.keychainService, account = setup.keychainAccount
        Task.detached {
            let token = Shell.run("/usr/bin/security", ["find-generic-password", "-s", service, "-a", account, "-w"])
                .out.trimmingCharacters(in: .whitespacesAndNewlines)
            var status: Int?
            if !token.isEmpty {
                var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(org)/\(repo)/actions/runs/\(runID)/rerun-failed-jobs")!)
                request.httpMethod = "POST"
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                status = (try? await URLSession.shared.data(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
            }
            let status_ = status
            await MainActor.run {
                let status = status_
                if status == 201 {
                    self.retried.insert(url)
                    self.tick()
                    return
                }
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                let denied = status == 403 || status == 404
                alert.messageText = denied ? L.rerunNeedsPermission : L.rerunFailed
                alert.addButton(withTitle: L.viewOnGitHub)
                if denied { alert.addButton(withTitle: L.editToken) }
                alert.addButton(withTitle: L.ok)
                switch alert.runModal() {
                case .alertFirstButtonReturn: if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                case .alertSecondButtonReturn where denied: NSWorkspace.shared.open(Paths.tokenList)
                default: break
                }
            }
        }
    }

    /// Asks for the GitHub account or organization, and learns from GitHub which of the two it is.
    func connectAccount() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L.accountPrompt
        alert.informativeText = L.accountPromptDetail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = owner
        field.placeholderString = "octocat"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L.connect)
        alert.addButton(withTitle: L.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), let url = Paths.gitHubUser(name) else {
            showMessage(L.accountNotFound(name)); return
        }
        Task.detached {
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let reply = try? await URLSession.shared.data(for: request)
            let json = reply.flatMap { (try? JSONSerialization.jsonObject(with: $0.0)) as? [String: Any] }
            let found = (reply?.1 as? HTTPURLResponse)?.statusCode == 200
            await MainActor.run {
                guard found, let login = json?["login"] as? String, let type = json?["type"] as? String else {
                    self.showMessage(L.accountNotFound(name)); return
                }
                Prefs.d.set(login, forKey: Prefs.owner)
                Prefs.d.set(type == "Organization" ? "org" : "user", forKey: Prefs.ownerKind)
                self.setup.refresh()
                self.tick()
                if !self.setup.token { self.openTokenPage() }
            }
        }
    }

    /// Says what to choose for the token, then opens GitHub's page for a new one.
    func openTokenPage() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L.createToken(for: owner)
        alert.informativeText = L.tokenSettings(owner: owner, organization: Prefs.isOrganization)
        alert.addButton(withTitle: L.openGitHub)
        alert.addButton(withTitle: L.cancel)
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Paths.tokenPage) }
    }

    private func showMessage(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = text
        alert.addButton(withTitle: L.ok)
        alert.runModal()
    }

    func openSettings() {
        settingsWindow.show(self)
    }

    func openStatusFolder() {
        try? FileManager.default.createDirectory(at: Paths.status, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Paths.status)
    }

    private func applyLoginItem() {
        let want = Prefs.d.bool(forKey: Prefs.openAtLogin)
        let service = SMAppService.mainApp
        if want, service.status != .enabled { try? service.register() }
        if !want, service.status == .enabled { try? service.unregister() }
    }

    /// Quitting stops the runner loops; each removes its VM first.
    /// Set once the app is quitting, so the next tick does not start the runner it is stopping.
    private var quitting = false

    func stopForQuit(_ done: @escaping @MainActor () -> Void) {
        quitting = true
        timer?.invalidate()
        guard runner.alive else { done(); return }
        runner.stop(then: done)
    }
}
