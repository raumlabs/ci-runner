import Foundation

/// The languages the app speaks.
public enum Lang: String, CaseIterable, Sendable {
    case ko, en, ja

    /// The language for a setting: "ko", "en", "ja", or "system" for the Mac's first preferred language
    /// (English when that is none of the three).
    public static func resolve(_ setting: String, preferred: [String] = Locale.preferredLanguages) -> Lang {
        if let lang = Lang(rawValue: setting) { return lang }
        for code in preferred {
            if code.hasPrefix("ko") { return .ko }
            if code.hasPrefix("ja") { return .ja }
            if code.hasPrefix("en") { return .en }
        }
        return .en
    }

    /// The language's own name, as the language picker lists it.
    public var name: String {
        switch self {
        case .ko: return "한국어"
        case .en: return "English"
        case .ja: return "日本語"
        }
    }
}

/// Every word the app shows, in each language. `L.lang` asks the app which one is chosen each time it is
/// read, so a change in the settings shows at once.
public enum L {
    nonisolated(unsafe) public static var current: () -> Lang = { .ko }
    public static var lang: Lang { current() }

    static func pick(_ ko: String, _ en: String, _ ja: String) -> String {
        switch lang {
        case .ko: return ko
        case .en: return en
        case .ja: return ja
        }
    }

    // MARK: Menu

    public static var settings: String { pick("설정…", "Settings…", "設定…") }
    public static var quit: String { pick("ci-runner 종료", "Quit ci-runner", "ci-runner を終了") }
    public static var ciRunner: String { pick("CI 러너", "CI Runner", "CI ランナー") }
    public static var runnerIsOff: String { pick("러너 꺼짐", "Runner is off", "ランナー停止中") }
    public static var turnRunnerOn: String { pick("러너 켜기", "Turn Runner On", "ランナーをオン") }
    public static var turnRunnerOff: String { pick("러너 끄기", "Turn Runner Off", "ランナーをオフ") }
    public static var jobStarting: String { pick("작업 준비 중", "Preparing job", "ジョブを準備中") }
    public static var viewOnGitHub: String { pick("GitHub에서 보기", "View on GitHub", "GitHub で表示") }
    public static var retryingSoon: String { pick("잠시 쉬는 중", "Retrying soon", "少し待って再試行") }
    public static var paused: String { pick("쉬는 중", "Not taking jobs", "休止中") }
    public static func pauseReason(_ code: String) -> String {
        switch code {
        case "busy-memory": return pick("메모리가 모자라요", "Not enough free memory", "メモリが足りません")
        case "busy-cpu": return pick("Mac이 바빠요", "This Mac is busy", "この Mac は混んでいます")
        case "on-battery": return pick("배터리로 쓰는 중", "On battery", "バッテリー駆動中")
        case "in-use": return pick("Mac을 쓰는 중", "In use", "使用中")
        default: return ""
        }
    }
    public static var takeJobs: String { pick("작업 받기", "Take Jobs", "ジョブを受ける") }
    public static var onlyWithRoom: String {
        pick("메모리와 CPU에 여유가 있을 때만", "Only when this Mac has free memory and CPU", "メモリと CPU に余裕があるときだけ")
    }
    public static var onlyOnPower: String { pick("전원에 연결돼 있을 때만", "Only when plugged in", "電源に接続しているときだけ") }
    public static var onlyWhenIdle: String {
        pick("Mac을 5분 넘게 쓰지 않을 때만", "Only when this Mac has been idle for 5 minutes", "この Mac を 5 分以上使っていないときだけ")
    }
    public static var startingRunner: String { pick("러너 켜는 중", "Starting runner", "ランナーを起動中") }
    public static var waitingForJobs: String { pick("대기 중", "Waiting for jobs", "ジョブ待ち") }
    public static func repos(_ n: Int) -> String { pick("레포 \(n)개", n == 1 ? "1 repo" : "\(n) repos", "リポジトリ \(n) 件") }

    public static var setUpRunner: String { pick("CI 러너 준비", "Set Up CI Runner", "CI ランナーの準備") }
    public static var tryAgain: String { pick("다시 시도", "Try again", "再試行") }
    public static var runnerImage: String { pick("러너 이미지", "Runner image", "ランナーイメージ") }
    public static var getRunnerImage: String { pick("러너 이미지 받기", "Download runner image", "ランナーイメージを取得") }
    public static var buildingRunnerImage: String { pick("러너 이미지 만들기", "Building runner image", "ランナーイメージを作成中") }
    public static var notEnoughSpace: String { pick("공간 부족", "Not enough space", "空き容量不足") }
    public static var gitHubToken: String { pick("GitHub 토큰", "GitHub token", "GitHub トークン") }
    public static var pasteGitHubToken: String { pick("GitHub 토큰 붙여넣기", "Paste GitHub Token", "GitHub トークンを貼り付け") }
    public static var openTokenPage: String { pick("토큰 만드는 곳 열기", "Open Token Page", "トークン作成ページを開く") }
    public static var waiting: String { pick("기다리는 중", "Waiting", "待機中") }
    public static var connectGitHub: String { pick("GitHub 계정 연결…", "Connect GitHub Account…", "GitHub アカウントを接続…") }
    public static var failedJob: String { pick("실패한 작업", "Failed Job", "失敗したジョブ") }

    public static var recentJobs: String { pick("최근 작업", "Recent Jobs", "最近のジョブ") }
    public static var thisMac: String { pick("이 Mac", "This Mac", "この Mac") }
    public static var memory: String { pick("메모리", "Memory", "メモリ") }
    public static var disk: String { pick("디스크", "Disk", "ディスク") }
    public static var network: String { pick("네트워크", "Network", "ネットワーク") }
    public static var power: String { pick("전원", "Power", "電源") }
    public static func charging(_ percent: Int) -> String { pick("\(percent)% 충전 중", "\(percent)% charging", "\(percent)% 充電中") }
    public static var pluggedIn: String { pick("전원 연결됨", "Plugged in", "電源に接続") }

    public static func problem(_ code: String) -> String {
        switch code {
        case "no-owner": return pick("GitHub 계정이 연결되지 않았어요", "No GitHub account is connected", "GitHub アカウントが接続されていません")
        case "no-repos", "no-network": return pick("GitHub에 닿지 않아요", "Can't reach GitHub", "GitHub に接続できません")
        case "no-registration": return pick("러너를 등록하지 못했어요", "Couldn't register the runner", "ランナーを登録できませんでした")
        case "clone-failed": return pick("VM을 만들지 못했어요", "Couldn't create the VM", "VM を作成できませんでした")
        case "vm-did-not-start": return pick("VM이 켜지지 않았어요", "The VM didn't start", "VM が起動しませんでした")
        default: return pick("러너에 문제가 있어요", "Something is wrong with the runner", "ランナーに問題があります")
        }
    }

    // MARK: Times and sizes

    static func seconds(_ n: Int) -> String { pick("\(n)초", "\(n)s", "\(n)秒") }
    static func minutes(_ n: Int) -> String { pick("\(n)분", "\(n)m", "\(n)分") }
    static func hours(_ n: Int) -> String { pick("\(n)시간", "\(n)h", "\(n)時間") }
    static var unitGap: String { lang == .ja ? "" : " " }
    static func free(_ size: String) -> String { pick("\(size) 남음", "\(size) free", "空き \(size)") }

    // MARK: Alerts and notifications

    public static var pasteTokenToStart: String {
        pick("GitHub 토큰을 붙여 넣으면 CI 러너가 켜져요", "Paste a GitHub token to turn on the CI runner",
             "GitHub トークンを貼り付けると CI ランナーがオンになります")
    }
    public static var noTokenOnClipboard: String { pick("클립보드에 GitHub 토큰이 없어요", "There's no GitHub token on the clipboard", "クリップボードに GitHub トークンがありません") }
    public static var tokenRejected: String { pick("GitHub가 이 토큰을 받지 않았어요", "GitHub didn't accept this token", "GitHub がこのトークンを受け付けませんでした") }
    public static var tokenNotSaved: String { pick("토큰을 저장하지 못했어요", "Couldn't save the token", "トークンを保存できませんでした") }
    public static var ok: String { pick("확인", "OK", "OK") }
    public static func finishedIn(_ took: String) -> String { pick("\(took) 만에 끝났어요", "Finished in \(took)", "\(took)で完了しました") }
    public static var failed: String { pick("실패했어요", "Failed", "失敗しました") }
    public static var rerunNeedsPermission: String {
        pick("다시 시도하려면 GitHub 토큰에 Actions 쓰기 권한이 있어야 해요",
             "To try again, the GitHub token needs write access to Actions",
             "再試行するには GitHub トークンに Actions の書き込み権限が必要です")
    }
    public static var rerunFailed: String { pick("다시 시도하지 못했어요", "Couldn't start the job again", "ジョブを再実行できませんでした") }
    public static var editToken: String { pick("토큰 권한 바꾸기", "Edit Token Permissions", "トークンの権限を変更") }

    // MARK: The GitHub account

    public static var accountPrompt: String { pick("GitHub 계정이나 조직", "GitHub Account or Organization", "GitHub アカウントまたは Organization") }
    public static var accountPromptDetail: String {
        pick("이 Mac이 작업을 받을 레포들의 주인이에요.", "The owner of the repos whose jobs this Mac runs.",
             "この Mac がジョブを受け取るリポジトリの所有者です。")
    }
    public static var connect: String { pick("연결", "Connect", "接続") }
    public static var cancel: String { pick("취소", "Cancel", "キャンセル") }
    public static func accountNotFound(_ name: String) -> String {
        pick("GitHub에서 \(name)을(를) 찾지 못했어요", "Couldn't find \(name) on GitHub", "GitHub で \(name) が見つかりませんでした")
    }
    public static var organizationKind: String { pick("조직", "Organization", "Organization") }
    public static var personalKind: String { pick("개인 계정", "Personal account", "個人アカウント") }
    public static var account: String { pick("계정", "Account", "アカウント") }
    public static var workflowLabel: String { pick("워크플로 라벨", "Workflow Label", "ワークフローのラベル") }
    public static func createToken(for owner: String) -> String {
        pick("\(owner)용 토큰 만들기", "Create a Token for \(owner)", "\(owner) 用のトークンを作成")
    }
    /// What to choose on GitHub's new fine-grained token page. GitHub's own words stay in English.
    public static func tokenSettings(owner: String, organization: Bool) -> String {
        let permissions = organization
            ? "Repository permissions › Actions: Read and write\nOrganization permissions › Self-hosted runners: Read and write"
            : "Repository permissions › Actions: Read and write\nRepository permissions › Administration: Read and write"
        let intro = pick("GitHub에서 이렇게 고르고 만든 토큰을 복사한 뒤, 메뉴에서 \"GitHub 토큰 붙여넣기\"를 눌러요.",
                         "Choose these on GitHub, copy the token, then choose \"Paste GitHub Token\" in the menu.",
                         "GitHub でこう選んで作ったトークンをコピーし、メニューの「GitHub トークンを貼り付け」を選びます。")
        return "\(intro)\n\nResource owner: \(owner)\nRepository access: All repositories\n\(permissions)"
    }
    public static var openGitHub: String { pick("GitHub 열기", "Open GitHub", "GitHub を開く") }
    public static func tokenDoesNotFit(_ owner: String) -> String {
        pick("이 토큰으로는 \(owner)의 러너를 다룰 수 없어요", "This token can't manage runners for \(owner)",
             "このトークンでは \(owner) のランナーを管理できません")
    }
    public static var needsAttention: String { pick("ci-runner, 확인 필요", "ci-runner, needs attention", "ci-runner、要確認") }
    public static var done: String { pick("끝남", "Done", "完了") }

    // MARK: Settings

    public static var general: String { pick("일반", "General", "一般") }
    public static var items: String { pick("항목", "Items", "項目") }
    public static var language: String { pick("언어", "Language", "言語") }
    public static var systemLanguage: String { pick("시스템 설정", "System", "システム設定") }
    public static var openAtLogin: String { pick("로그인할 때 열기", "Open at Login", "ログイン時に開く") }
    public static var showTimeInBar: String { pick("메뉴 막대에 시간 보이기", "Show Time in Menu Bar", "メニューバーに時間を表示") }
    public static var notifications: String { pick("알림", "Notifications", "通知") }
    public static var jobFinished: String { pick("작업 종료", "Job finished", "ジョブ終了") }
    public static var jobFailed: String { pick("작업 실패", "Job failed", "ジョブ失敗") }
    public static var attention: String { pick("확인 필요", "Needs attention", "要確認") }
    public static var refreshUsage: String { pick("사용량 새로 읽기", "Refresh Usage", "使用状況の更新") }
    public static func every(_ seconds: Int) -> String {
        switch lang {
        case .ko: return "\(seconds)초마다"
        case .en: return seconds == 1 ? "Every second" : "Every \(seconds) seconds"
        case .ja: return "\(seconds)秒ごと"
        }
    }
    public static var runner: String { pick("러너", "Runner", "ランナー") }
    public static var runnerEnabled: String { pick("러너 켜기", "Run the Runner", "ランナーを動かす") }
    public static var jobsAtOnce: String { pick("동시에 돌릴 작업", "Jobs at Once", "同時に実行するジョブ") }
    public static func count(_ n: Int) -> String { pick("\(n)개", "\(n)", "\(n)件") }
    public static var vmSize: String { pick("VM 하나의 크기", "VM Size", "VM のサイズ") }
    public static func cores(_ n: Int, gigabytes: Int) -> String { pick("\(n)코어 · \(gigabytes) GB", "\(n) cores · \(gigabytes) GB", "\(n)コア · \(gigabytes) GB") }
    public static var token: String { pick("토큰", "Token", "トークン") }
    public static var inKeychain: String { pick("키체인에 있음", "In Keychain", "キーチェーンに保存済み") }
    public static var none: String { pick("없음", "None", "なし") }
    public static var replace: String { pick("바꾸기", "Replace", "置き換え") }
    public static var paste: String { pick("붙여넣기", "Paste", "貼り付け") }
    public static var image: String { pick("이미지", "Image", "イメージ") }
    public static var rebuildEllipsis: String { pick("다시 만들기…", "Rebuild…", "再作成…") }
    public static var rebuild: String { pick("다시 만들기", "Rebuild", "再作成") }
    public static var rebuildQuestion: String { pick("러너 이미지를 다시 만들까요?", "Rebuild the runner image?", "ランナーイメージを再作成しますか?") }
    public static var runnerVersion: String { pick("러너 버전", "Runner Version", "ランナーのバージョン") }
    public static var macOS: String { pick("macOS", "macOS", "macOS") }
    public static var linux: String { pick("Linux", "Linux", "Linux") }
    public static var takeLinuxJobs: String { pick("Linux 작업도 받기", "Also Take Linux Jobs", "Linux ジョブも受ける") }
    public static var linuxJobsNote: String {
        pick("arm64 Ubuntu VM에서 돌려요. 처음 켜면 이미지(약 5 GB)를 받아요.",
             "Runs them in arm64 Ubuntu VMs. Turning this on downloads an image of about 5 GB.",
             "arm64 の Ubuntu VM で実行します。初めてオンにすると約 5 GB のイメージをダウンロードします。")
    }
    public static func imageState(_ state: ImageState, ready: String) -> String {
        switch state {
        case .ready: return ready
        case .missing: return pick("없음", "None", "なし")
        case .pulling(let f): return pick("받는 중", "Downloading", "ダウンロード中") + (f.map { " \(Int($0 * 100))%" } ?? "")
        case .building: return pick("만드는 중", "Building", "作成中")
        case .failed: return pick("만들지 못했어요", "Couldn't build it", "作成できませんでした")
        case .noSpace: return pick("디스크 공간이 모자라요", "Not enough disk space", "ディスクの空き容量が足りません")
        }
    }
    public static var rebuildLinuxQuestion: String { pick("Linux 이미지를 다시 만들까요?", "Rebuild the Linux image?", "Linux イメージを再作成しますか?") }
    public static var preventSleep: String { pick("전원에 연결돼 있으면 잠자기 막기", "Prevent Sleep While Plugged In", "電源接続中はスリープしない") }
    public static var version: String { pick("버전", "Version", "バージョン") }

    // Updates
    public static var updates: String { pick("업데이트", "Updates", "アップデート") }
    public static var installUpdatesAutomatically: String {
        pick("새 버전을 자동으로 설치", "Install new versions automatically", "新しいバージョンを自動でインストール")
    }
    public static var checkNow: String { pick("지금 확인", "Check Now", "今すぐ確認") }
    public static var checkingForUpdates: String { pick("확인하는 중…", "Checking…", "確認中…") }
    public static var upToDate: String { pick("최신 버전이에요", "ci-runner is up to date", "最新バージョンです") }
    public static func downloadingUpdate(_ v: String) -> String { pick("\(v) 받는 중…", "Downloading \(v)…", "\(v) をダウンロード中…") }
    public static func updateReady(_ v: String, automatic: Bool) -> String {
        automatic
            ? pick("\(v) 준비됨 · 도는 작업이 없을 때 설치해요", "\(v) is ready · installs when no job is running",
                   "\(v) の準備ができました · ジョブがないときにインストールします")
            : pick("\(v) 준비됨 · 메뉴에서 설치하세요", "\(v) is ready · install it from the menu",
                   "\(v) の準備ができました · メニューからインストールできます")
    }
    public static func installingUpdate(_ v: String) -> String { pick("\(v) 설치하는 중…", "Installing \(v)…", "\(v) をインストール中…") }
    public static var cannotReplaceHere: String {
        pick("이 위치에서는 앱을 바꿀 수 없어요. 응용 프로그램 폴더로 옮겨 주세요",
             "ci-runner can't replace itself here. Move it to the Applications folder",
             "この場所ではアプリを置き換えられません。アプリケーションフォルダに移動してください")
    }
    public static func updateProblem(_ code: String) -> String {
        switch code {
        case "download": return pick("새 버전을 받지 못했어요", "Couldn't download the new version", "新しいバージョンをダウンロードできませんでした")
        case "signature":
            return pick("받은 파일의 서명을 확인하지 못해 설치하지 않았어요", "The download didn't pass the signature check, so it wasn't installed",
                        "署名を確認できなかったため、インストールしませんでした")
        case "install": return pick("새 버전을 설치하지 못했어요", "Couldn't install the new version", "新しいバージョンをインストールできませんでした")
        default: return pick("업데이트를 확인하지 못했어요", "Couldn't check for updates", "アップデートを確認できませんでした")
        }
    }
    public static func installUpdate(_ v: String) -> String { pick("업데이트 설치 (\(v))", "Install Update (\(v))", "アップデートをインストール(\(v))") }
    public static func getVersion(_ v: String) -> String { pick("새 버전 받기 (\(v))", "Get the New Version (\(v))", "新しいバージョンを入手(\(v))") }
    public static var afterTheJob: String { pick("작업이 끝나면", "After the job", "ジョブ終了後") }
    public static func updatedTo(_ v: String) -> String { pick("\(v) 버전으로 업데이트했어요", "Updated to \(v)", "\(v) にアップデートしました") }
    public static var showInMenu: String { pick("메뉴에 보일 항목", "Show in Menu", "メニューに表示する項目") }
    public static var openStatusFolder: String { pick("상태 폴더 열기", "Open Status Folder", "ステータスフォルダを開く") }
}
