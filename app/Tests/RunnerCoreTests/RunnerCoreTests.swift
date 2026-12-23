import XCTest
@testable import RunnerCore

final class FormatTests: XCTestCase {
    func testElapsed() {
        XCTAssertEqual(Format.elapsed(45), "45초")
        XCTAssertEqual(Format.elapsed(6 * 60 + 59), "6분")
        XCTAssertEqual(Format.elapsed(72 * 60), "1시간 12분")
        XCTAssertEqual(Format.elapsed(2 * 3600), "2시간")
        XCTAssertEqual(Format.elapsed(-5), "0초")
    }

    func testDuration() {
        XCTAssertEqual(Format.duration(452), "7분 32초")
        XCTAssertEqual(Format.duration(420), "7분")
        XCTAssertEqual(Format.duration(3780), "1시간 3분")
    }

    func testSizesAndRates() {
        XCTAssertEqual(Format.memory(used: 52 * 1_073_741_824, total: 64 * 1_073_741_824), "52 / 64 GB")
        XCTAssertEqual(Format.memory(used: 7_516_192_768, total: 16 * 1_073_741_824), "7.0 / 16 GB")
        XCTAssertEqual(Format.diskFree(1_102_000_000_000), "1.1 TB 남음")
        XCTAssertEqual(Format.diskFree(512_000_000_000), "512 GB 남음")
        XCTAssertEqual(Format.network(down: 11_000_000, up: 20_000), "↓ 11 · ↑ 0.02 MB/s")
        XCTAssertEqual(Format.network(down: 0, up: 0), "↓ 0.0 · ↑ 0.0 MB/s")
        XCTAssertEqual(Format.percent(0.414), "41%")
        XCTAssertEqual(Format.percent(1.4), "100%")
    }
}

final class RecordTests: XCTestCase {
    // As runner-loop.sh's write_state writes it.
    let stateJSON = #"{"slot":"1","state":"running","message":"","pid":4242,"since":1797722940,"until":0,"repos":6,"interval":20,"repo":"typerail","workflow":"iOS","job":"iOS (TypeRailKit tests, app build)","url":"https://github.com/raumlabs/typerail/actions/runs/1","vm":"raum-mac-1-20261219-152902"}"#

    func testSlotState() throws {
        let s = try XCTUnwrap(SlotState.decode(Data(stateJSON.utf8)))
        XCTAssertEqual(s.title, "typerail · iOS")
        XCTAssertTrue(s.holdsVM)
        XCTAssertNil(SlotState.decode(Data("{}".utf8)))
    }

    func testRecentJobsNewestFirstSkippingBadLines() {
        let text = """
        {"slot":"1","vm":"a","repo":"typerail","workflow":"iOS","job":"","url":"u1","started":100,"ended":552,"exit":0}
        not json
        {"slot":"1","vm":"b","repo":"talely","workflow":"Release iOS","job":"","url":"u2","started":600,"ended":700,"exit":1}
        """
        let r = JobRecord.recent(fromJSONLines: text, limit: 5)
        XCTAssertEqual(r.map(\.repo), ["talely", "typerail"])
        XCTAssertFalse(r[0].succeeded)
        XCTAssertEqual(JobRecord.recent(fromJSONLines: text, limit: 1).count, 1)
    }

    func testProviderStatus() throws {
        let json = #"{"title":"이미지 받기","headline":"macos-golden-gate-xcode:27.3","progress":0.41,"pid":12,"expires":"2026-12-20T11:30:00+09:00","actions":[{"title":"잠시 멈추기","signal":"pause"}]}"#
        let p = try XCTUnwrap(ProviderStatus.decode(Data(json.utf8)))
        XCTAssertEqual(p.progress, 0.41)
        let before = ISO8601DateFormatter().date(from: "2026-12-20T02:00:00Z")!
        let after = ISO8601DateFormatter().date(from: "2026-12-20T03:00:00Z")!
        XCTAssertTrue(p.isLive(now: before, pidAlive: { _ in true }))
        XCTAssertFalse(p.isLive(now: after, pidAlive: { _ in true }), "expired")
        XCTAssertFalse(p.isLive(now: before, pidAlive: { _ in false }), "its process ended")
        XCTAssertNotNil(ProviderStatus.decode(Data(#"{"title":"t","headline":"h","expires":1797724000}"#.utf8)))
        XCTAssertNil(ProviderStatus.decode(Data(#"{"title":"","headline":"h"}"#.utf8)))
        XCTAssertNil(ProviderStatus.decode(Data("[]".utf8)))
    }
}

final class MenuModelTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_797_723_300)
    let ready = SetupState(account: "raumlabs", image: .ready, token: true)

    func titles(_ entries: [MenuEntry]) -> [String] {
        entries.compactMap {
            switch $0 {
            case .header(let t): return "# \(t)"
            case .item(_, let t, _, _, _, _, _): return t
            case .separator: return nil
            }
        }
    }
    func value(_ entries: [MenuEntry], _ id: String) -> RowValue? {
        for case let .item(i, _, v, _, _, _, _) in entries where i == id { return v }
        return nil
    }
    func action(_ entries: [MenuEntry], _ id: String) -> MenuAction? {
        for case let .item(i, _, _, a, _, _, _) in entries where i == id { return a }
        return nil
    }

    func testSetupNeedsTheToken() {
        let s = Snapshot(setup: SetupState(account: "raumlabs", image: .ready, token: false),
                         runnerEnabled: true, runnerAlive: false, now: now)
        let (bar, e) = MenuModel.build(s)
        XCTAssertEqual(bar, .attention)
        XCTAssertEqual(titles(e), ["# CI 러너 준비", "러너 이미지", "GitHub: raumlabs", "GitHub 토큰 붙여넣기",
                                   "토큰 만드는 곳 열기", "러너 켜기", "설정…", "ci-runner 종료"])
    }

    func testSetupStartsWithTheGitHubAccount() {
        let s = Snapshot(setup: SetupState(account: "", image: .ready, token: false), runnerEnabled: true, runnerAlive: false, now: now)
        let t = titles(MenuModel.build(s).entries)
        XCTAssertTrue(t.contains("GitHub 계정 연결…"))
        XCTAssertFalse(t.contains("GitHub 토큰 붙여넣기"))
        XCTAssertFalse(SetupState(account: "", image: .ready, token: true).ready)
        XCTAssertTrue(SetupState(account: "octocat", image: .ready, token: true).ready)
    }

    func testImagePullShowsTheRingInTheBar() {
        let s = Snapshot(setup: SetupState(account: "raumlabs", image: .pulling(0.41), token: false),
                         runnerEnabled: true, runnerAlive: false, now: now)
        let (bar, e) = MenuModel.build(s)
        XCTAssertEqual(bar, .progress(0.41, "41%"))
        XCTAssertEqual(value(e, "image"), .ring(0.41, "41%"))
    }

    func testRunningJob() {
        let slot = SlotState(slot: "1", state: "running", pid: 1, since: now.timeIntervalSince1970 - 6 * 60 - 5,
                             repos: 6, repo: "typerail", workflow: "iOS", url: "https://github.com/x")
        let s = Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], now: now)
        let (bar, e) = MenuModel.build(s)
        XCTAssertEqual(bar, .running("6분"))
        XCTAssertEqual(value(e, "job-1"), .spinner("6분"))
        XCTAssertFalse(titles(e).contains("GitHub에서 보기"))
        XCTAssertTrue(titles(e).contains("러너 끄기"))
        var noTime = s; noTime.elapsedInBar = false
        XCTAssertEqual(MenuModel.build(noTime).bar, .running(nil))
    }

    func testWatchingAndOff() {
        let slot = SlotState(slot: "1", state: "watching", pid: 1, since: 0, repos: 6)
        let on = Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], now: now)
        let (bar, e) = MenuModel.build(on)
        XCTAssertEqual(bar, .idle)
        XCTAssertEqual(value(e, "ci-state"), .pending("레포 6개"))
        let off = Snapshot(setup: ready, runnerEnabled: false, runnerAlive: false, now: now)
        let (offBar, offEntries) = MenuModel.build(off)
        XCTAssertEqual(offBar, .off)
        XCTAssertTrue(titles(offEntries).contains("러너 켜기"))
    }

    func testNoShortcutsOrSubmenusSoValuesShareTheRightEdge() {
        let slot = SlotState(slot: "1", state: "watching", pid: 1, since: 0, repos: 6)
        let recent = (0..<5).map { JobRecord(repo: "typerail", workflow: "iOS", url: "u\($0)", started: 0, ended: 452, exit: $0 == 0 ? 1 : 0) }
        let (_, e) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], recent: recent, now: now))
        for case let .item(id, _, _, _, key, submenu, _) in e {
            XCTAssertNil(key, id); XCTAssertNil(submenu, id)
        }
        XCTAssertEqual(titles(e).filter { $0 == "typerail · iOS" }.count, 3)
        XCTAssertTrue(titles(e).contains("# 최근 작업"))
        XCTAssertEqual(value(e, "recent-0"), .error("7분 32초"))
        XCTAssertEqual(value(e, "recent-1"), .text("7분 32초"))
    }

    func testAFailedJobShowsWithTryAgain() {
        let slot = SlotState(slot: "1", state: "watching", pid: 1, since: 0, repos: 6)
        let url = "https://github.com/raumlabs/interviewmind/actions/runs/50553833858"
        let t = now.timeIntervalSince1970
        let failed = JobRecord(repo: "interviewmind", workflow: "Release desktop (dev)", url: url, started: t - 2217, ended: t - 100, exit: 0, result: "failed")
        let s = Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], recent: [failed], now: now)
        let (bar, e) = MenuModel.build(s)
        XCTAssertEqual(bar, .error)
        XCTAssertEqual(value(e, "failed"), .error("35분 17초"))
        // Its own section: the header, the job, then what can be done about it, apart from the runner's rows.
        let t0 = titles(e)
        let at = t0.firstIndex(of: "# 실패한 작업")!
        XCTAssertEqual(Array(t0[at...(at + 2)]), ["# 실패한 작업", "interviewmind · Release desktop (dev)", "다시 시도"])
        XCTAssertFalse(t0.contains("로그 보기"))
        XCTAssertLessThan(t0.firstIndex(of: "러너 끄기")!, at)
        let retry = e.compactMap { entry -> MenuAction? in
            if case let .item(id, _, _, action, _, _, _) = entry, id == "failed-retry" { return action }
            return nil
        }.first
        XCTAssertEqual(retry, .rerun(repo: "interviewmind", runID: 50553833858, url: url))
        XCTAssertEqual(value(e, "recent-0"), .error("35분 17초"))

        var retried = s; retried.retried = [url]
        XCTAssertNil(value(MenuModel.build(retried).entries, "failed"))
        // Another repo passing afterwards leaves it shown; the same workflow passing clears it.
        let other = JobRecord(repo: "ci-runner", workflow: "Runner check", started: t - 80, ended: t - 50, exit: 0, result: "succeeded")
        XCTAssertEqual(value(MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot],
                                                      recent: [other, failed], now: now)).entries, "failed"), .error("35분 17초"))
        let passed = JobRecord(repo: "interviewmind", workflow: "Release desktop (dev)", url: url, started: t - 40, ended: t - 10, exit: 0, result: "succeeded")
        XCTAssertNil(value(MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot],
                                                    recent: [passed, other, failed], now: now)).entries, "failed"))
        // A day later it is no longer shown.
        let dayLater = Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], recent: [failed],
                                now: Date(timeIntervalSince1970: t - 100 + 86_400))
        XCTAssertNil(value(MenuModel.build(dayLater).entries, "failed"))
        // Older records have no result and go by the exit status.
        XCTAssertTrue(JobRecord(repo: "r", workflow: "w", started: 0, ended: 1, exit: 1).failed)
    }

    func testVersionsCompareByNumber() {
        XCTAssertEqual(Version("v1.1.0"), Version("1.1"))
        XCTAssertTrue(Version("1.0.9")! < Version("1.1.0")!)
        XCTAssertTrue(Version("1.10.0")! > Version("1.9.3")!)
        XCTAssertNil(Version("1.1.0-beta"))
        XCTAssertNil(Version(""))
        XCTAssertEqual(Version("v2.0.1")?.description, "2.0.1")
    }

    func testReleaseTakesTheZipOfItsVersion() throws {
        let json = """
        {"tag_name": "v1.2.0", "html_url": "https://github.com/raumlabs/ci-runner/releases/tag/v1.2.0",
         "draft": false, "prerelease": false,
         "assets": [
           {"name": "notes.txt", "browser_download_url": "https://example.com/notes.txt", "size": 3},
           {"name": "ci-runner-1.2.0.zip", "size": 19000000,
            "browser_download_url": "https://github.com/raumlabs/ci-runner/releases/download/v1.2.0/ci-runner-1.2.0.zip",
            "digest": "sha256:ABCDEF0123"}]}
        """
        let r = try XCTUnwrap(Release.parse(Data(json.utf8)))
        XCTAssertEqual(r.version, Version("1.2.0"))
        XCTAssertEqual(r.zip.lastPathComponent, "ci-runner-1.2.0.zip")
        XCTAssertEqual(r.sha256, "abcdef0123")
        XCTAssertEqual(r.size, 19_000_000)
        // No zip of its own version, a draft, a prerelease or a plain-http link: no release.
        XCTAssertNil(Release.parse(Data(json.replacingOccurrences(of: "ci-runner-1.2.0.zip\", \"size", with: "other.zip\", \"size").utf8)))
        XCTAssertNil(Release.parse(Data(json.replacingOccurrences(of: "\"draft\": false", with: "\"draft\": true").utf8)))
        XCTAssertNil(Release.parse(Data(json.replacingOccurrences(of: "\"prerelease\": false", with: "\"prerelease\": true").utf8)))
        XCTAssertNil(Release.parse(Data(json.replacingOccurrences(of: "https://github.com/raumlabs/ci-runner/releases/download", with: "http://github.com/x").utf8)))
    }

    func testTheMenuOffersAReadyUpdate() {
        let offer = UpdateOffer(version: "1.2.0", installsItself: true, page: "https://example.com/r")
        let idle = SlotState(slot: "1", state: "watching", pid: 1, since: 0, repos: 6)
        let (_, e) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [idle],
                                              update: offer, now: now))
        XCTAssertTrue(titles(e).contains("업데이트 설치 (1.2.0)"))
        XCTAssertNil(value(e, "update"))
        XCTAssertEqual(action(e, "update"), .installUpdate)
        // While a job runs it says it waits for the job.
        let busy = SlotState(slot: "1", state: "running", pid: 1, since: 0, repos: 6)
        let (_, during) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [busy],
                                                   update: offer, now: now))
        XCTAssertEqual(value(during, "update"), .pending("작업이 끝나면"))
        // An app that can't replace itself links to the release instead.
        let manual = UpdateOffer(version: "1.2.0", installsItself: false, page: "https://example.com/r")
        let (_, m) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [idle],
                                              update: manual, now: now))
        XCTAssertEqual(action(m, "update"), .open("https://example.com/r"))
        // Nothing to offer: no row.
        let (_, none) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [idle], now: now))
        XCTAssertFalse(none.contains { if case .item(let id, _, _, _, _, _, _) = $0 { return id == "update" }; return false })
    }

    func testAMacWithoutRoomSaysWhy() {
        let slot = SlotState(slot: "1", state: "paused", message: "busy-memory", pid: 1, since: 0, repos: 6)
        let (bar, e) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], now: now))
        XCTAssertEqual(bar, .idle)
        XCTAssertEqual(value(e, "ci-state"), .pending("메모리가 모자라요"))
        XCTAssertTrue(titles(e).contains("쉬는 중"))
        // One slot still taking jobs: the Mac is waiting for jobs, not resting.
        let other = SlotState(slot: "2", state: "watching", pid: 2, since: 0, repos: 6)
        let (_, both) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot, other], now: now))
        XCTAssertEqual(value(both, "ci-state"), .pending("레포 6개"))
    }

    func testRunnerProblem() {
        let slot = SlotState(slot: "1", state: "error", message: "no-repos", pid: 1, since: 0)
        let (bar, e) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [slot], now: now))
        XCTAssertEqual(bar, .error)
        XCTAssertEqual(value(e, "ci-state"), .error(""))
        XCTAssertTrue(titles(e).contains("GitHub에 닿지 않아요"))
    }

    func testProvidersAndMacSection() {
        let p = ProviderEntry(id: "pull", status: ProviderStatus(title: "이미지 받기", headline: "macos 27.3", progress: 0.5))
        let usage = Usage(cpu: 0.1, memoryUsed: 52 * 1_073_741_824, memoryTotal: 64 * 1_073_741_824,
                          diskFree: 1_102_000_000_000, diskTotal: 1_995_000_000_000, down: 0, up: 20_000,
                          battery: 82, charging: true)
        let busy = SlotState(slot: "1", state: "starting", pid: 1, since: now.timeIntervalSince1970)
        let s = Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [busy], providers: [p],
                         usage: usage, now: now)
        let (_, e) = MenuModel.build(s)
        XCTAssertTrue(titles(e).contains("# 이미지 받기"))
        XCTAssertEqual(value(e, "pull-headline"), .ring(0.5, "50%"))
        XCTAssertEqual(value(e, "vm"), .text("1 / 1"))
        // Counted against the slots that run, macOS and Linux together.
        let linux = SlotState(slot: "linux-1", state: "running", pid: 2, since: now.timeIntervalSince1970)
        let mac = SlotState(slot: "1", state: "watching", pid: 3, since: now.timeIntervalSince1970)
        let (_, both) = MenuModel.build(Snapshot(setup: ready, runnerEnabled: true, runnerAlive: true, slots: [mac, linux, busy],
                                                 usage: usage, now: now))
        XCTAssertEqual(value(both, "vm"), .text("2 / 3"))
        XCTAssertEqual(value(e, "power"), .text("82% 충전 중"))
        if case .meter(_, let text, let warn) = value(e, "memory") {
            XCTAssertEqual(text, "52 / 64 GB"); XCTAssertTrue(warn)
        } else { XCTFail("memory meter") }

        var hidden = s; hidden.hidden = ["ci", "mac", "pull"]
        XCTAssertEqual(titles(MenuModel.build(hidden).entries), ["설정…", "ci-runner 종료"])
    }
}

final class LanguageTests: XCTestCase {
    override func tearDown() { L.current = { .ko } }

    func testSettingPicksTheLanguage() {
        XCTAssertEqual(Lang.resolve("ja"), .ja)
        XCTAssertEqual(Lang.resolve("system", preferred: ["ko-KR", "en-US"]), .ko)
        XCTAssertEqual(Lang.resolve("system", preferred: ["fr-FR", "ja-JP"]), .ja)
        XCTAssertEqual(Lang.resolve("system", preferred: ["de-DE"]), .en)
    }

    func testEnglish() {
        L.current = { .en }
        XCTAssertEqual(Format.elapsed(72 * 60), "1h 12m")
        XCTAssertEqual(Format.duration(452), "7m 32s")
        XCTAssertEqual(Format.diskFree(512_000_000_000), "512 GB free")
        let s = Snapshot(setup: SetupState(account: "raumlabs", image: .ready, token: false),
                         runnerEnabled: true, runnerAlive: false, now: Date())
        let titles = MenuModel.build(s).entries.compactMap { e -> String? in
            if case let .item(_, t, _, _, _, _, _) = e { return t }
            if case let .header(t) = e { return "# " + t }
            return nil
        }
        XCTAssertEqual(titles, ["# Set Up CI Runner", "Runner image", "GitHub: raumlabs", "Paste GitHub Token",
                                "Open Token Page", "Turn Runner On", "Settings…", "Quit ci-runner"])
    }

    func testJapanese() {
        L.current = { .ja }
        XCTAssertEqual(Format.elapsed(72 * 60), "1時間12分")
        XCTAssertEqual(Format.duration(452), "7分32秒")
        XCTAssertEqual(L.repos(6), "リポジトリ 6 件")
    }
}
