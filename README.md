# ci-runner

GitHub Actions의 macOS 작업을 내 Mac 안 VM에서 돌리는 self-hosted 러너예요. 메뉴 막대 앱 `ci-runner`가 설치부터 러너 관리까지 맡아요. GitHub 조직이나 개인 계정 어느 쪽에든 연결해 쓸 수 있어요.

- 작업마다 새 macOS 27 VM(Xcode 27.2)을 띄우고, 작업이 끝나면 지워요.
- 작업은 앞선 작업이 남긴 것도, 이 Mac의 파일·키체인도 보지 못해요.
- GitHub macOS 러너 요금이 들지 않아요. self-hosted 러너는 지금 GitHub 요금이 없어요.
- 받기: 공개 레포 [raumlabs/ci-runner-releases](https://github.com/raumlabs/ci-runner-releases/releases)의 `ci-runner-<버전>.zip`을 풀어 `ci-runner.app`을 응용 프로그램 폴더에 넣어요. Apple 공증을 받은 앱이에요. 코드는 이 비공개 레포에 있고, 공개 레포에는 배포 파일만 올려요.
- 업데이트: 앱이 6시간마다 새 버전을 보고, 받아서 서명을 확인한 뒤 도는 작업이 없을 때 스스로 바꿔요. 설정 › 일반 › 업데이트에서 끄거나 바로 확인할 수 있어요.

자세한 내용:

- [돌아가는 방식](docs/how-it-works.md): VM을 언제 켜는지, 왜 20초마다 GitHub에 묻는지, 다른 방식과의 차이
- [정한 것과 실측](docs/decisions.md): 방식 비교, 속도 실측, 옮긴 작업과 남긴 작업
- [문제 해결](docs/troubleshooting.md): 로그 보는 법, 겪은 문제와 고친 방법

## 워크플로에서 쓰기

작업의 `runs-on`을 이렇게 바꾸면 이 러너에서 돌아요. 라벨은 설정 › CI 러너 › 워크플로 라벨에서 정하고, 기본은 `ci-runner`예요(raumlabs는 `raum-mac`).

```yaml
runs-on: [self-hosted, ci-runner]
```

- 연결한 계정이나 조직의 비공개 레포면 어디서나 쓸 수 있어요. 새 레포도 따로 등록할 필요가 없어요.
- 공개 레포에서는 쓰지 않아요. 외부 사람이 연 PR의 코드가 이 Mac에서 돌 수 있어서예요. 조직이면 러너 그룹 설정에서도 막아 둬요.
- 이 Mac이 꺼져 있으면 작업은 기다리고, 24시간이 지나면 실패해요. 급하면 `runs-on`을 GitHub 러너(`macos-15` 등)로 바꿔요.
- VM에 있는 것: macOS 27.2, Xcode 27.2(`/Applications/Xcode_27.2.app`), iOS 27.2 시뮬레이터, Metal 툴체인, Homebrew, node, gh, jq, Python 3.15. xcodegen 같은 도구는 작업에서 설치해요. AppleScript로 Finder를 다루는 작업(DMG 창 꾸미기)도 돼요.

raumlabs에서 이 러너를 쓰는 작업이에요(2026-12-20, 각 레포의 develop 기준).

| 레포 | 파일 | 작업 |
| --- | --- | --- |
| typerail | `.github/workflows/ios.yml` | iOS 테스트·시뮬레이터 빌드 |
| talely | `.github/workflows/release-ios.yml` | iPhone 빌드·서명·TestFlight 업로드 |
| interviewmind | `.github/workflows/release-ios.yml` | iPhone 빌드·서명·업로드 |
| interviewmind | `.github/workflows/release-desktop-dev.yml` | Mac 데스크톱 dev 빌드·서명·공증 (`desktop-v*-dev` 태그) |
| interviewmind | `.github/workflows/release-desktop-mac.yml` | Mac 데스크톱 배포 |
| pensiv | `.github/workflows/app-publish-mac@dev.yml`, `app-publish-mac@prod.yml` | Mac 데스크톱 빌드·서명·공증·배포 |

## 처음 설치

다른 Mac으로 옮길 때도 같은 순서예요.

1. **앱 설치:** Releases의 zip을 받거나, `gh repo clone raumlabs/ci-runner` 후 `cd ci-runner/app && ./build.sh`로 빌드해 설치해요. 메뉴 막대에 고양이가 생겨요.
2. **앱이 알아서 하는 것:**
   - VM: 앱 안의 `civm`이 Apple 가상화 기능으로 VM을 복제하고 켜고 지워요. 따로 설치할 프로그램은 없어요.
   - 러너 이미지: Cirrus 이미지를 ghcr.io에서 받아(약 77GB, 몇 시간 걸릴 수 있어요. 끊기면 받은 데서 이어 받아요) 러너와 이 Mac의 SSH 키를 넣은 `ci-runner` 이미지를 만들어요. 메뉴에 진행률이 보여요. 디스크가 120GB보다 적게 남았으면 시작하지 않아요.
3. **GitHub 계정 연결:** 메뉴의 "GitHub 계정 연결…"에 조직이나 개인 계정 이름을 넣어요. 앱이 GitHub에 물어 어느 쪽인지 알아내요.
4. **토큰 붙여넣기:** 앱이 GitHub의 새 토큰 페이지를 열면서 고를 것을 알려 줘요(Fine-grained token).
   - Resource owner: 연결한 계정이나 조직
   - Repository access: All repositories
   - 조직: Repository permissions › Actions: Read and write, Organization permissions › Self-hosted runners: Read and write
   - 개인 계정: Repository permissions › Actions: Read and write, Administration: Read and write(레포마다 러너를 등록해서요)
   - Actions의 쓰기 권한은 메뉴의 "다시 시도"에만 쓰여요. 코드를 읽거나 푸시할 수는 없어요.
   - 토큰을 복사하고 메뉴에서 "GitHub 토큰 붙여넣기"를 눌러요. 앱이 GitHub에 그 계정의 러너를 다룰 수 있는 토큰인지 물어본 뒤 키체인에 넣고, 클립보드를 비워요.
5. **조직이면 러너 그룹 확인:** 조직 › Settings › Actions › Runner groups › Default가 Repository access "All repositories"(또는 쓸 레포), 공개 레포 허용 꺼짐인지 봐요.
6. **확인:** 메뉴에 "대기 중 · 레포 N개"가 보이면 돼요.

옛 Mac에서는 메뉴의 "ci-runner 종료"로 끄고(남은 VM을 지우고 꺼져요), 앱을 지우고, 키체인에서 토큰을 지워요(키체인 접근 › `ci-runner`).

앱 없이 스크립트만 쓸 수도 있어요. `settings.sh`에 `OWNER`(와 `OWNER_KIND`, `LABEL`)를 적고, `./prepare-image.sh`로 이미지를 만들고 `./install.sh`로 LaunchAgent를 띄워요. 앱을 켜면 앱이 이 LaunchAgent를 넘겨받아 지워요.

## 메뉴 막대 앱

- **다시 시도:** 실패한 작업을 GitHub에서 다시 돌려요. 토큰에 Actions 쓰기 권한(Read and write)이 있어야 해요. 읽기만 되는 토큰이면 앱이 그렇다고 알려 주고 GitHub 페이지를 열어 줘요.

- **메뉴:** CI 러너(대기 중, 도는 작업과 걸린 시간, 문제), 실패한 작업(하루 안의 마지막 실패와 다시 시도), 최근 작업 3개, 이 Mac(CPU, 메모리, 디스크, VM, 네트워크, 전원). 작업을 누르면 GitHub의 실행이 열려요.
- **설정:** 일반(언어: 시스템 설정, 한국어, English, 日本語, 로그인할 때 열기, 알림, 버전), CI 러너(러너 켜기, 동시에 돌릴 작업 1~2개, VM 크기, 잠자기 막기, GitHub 계정, 토큰, 워크플로 라벨, 이미지 다시 만들기), 항목(메뉴에 보일 항목).
- **설정 바꾸기:** 크기나 작업 수를 바꾸면 도는 작업이 끝난 뒤 러너를 그 값으로 다시 띄워요.
- **다른 프로그램의 상태:** `~/Library/Application Support/ci-runner/Status/<이름>.json`에 상태를 쓰면 메뉴에 칸이 생겨요. 형식은 `app/Sources/RunnerCore/Records.swift`의 `ProviderStatus`에 있어요.
- **코드:** `app/`. `RunnerCore`는 메뉴 내용과 문구(`Strings.swift`, 언어별), `CIRunner`는 AppKit 앱, `VMKit`과 `civm`은 VM 도구예요. 아이콘 원본은 `app/Icon/`에 있어요(`make-icns.sh`로 `AppIcon.icns`를 만들어요).

## 테스트

| 무엇 | 어떻게 | 언제 |
| --- | --- | --- |
| 스크립트 테스트 | `tests/run.sh` | 스크립트를 바꿀 때마다. push와 PR마다 GitHub Linux 러너에서도 돌아요(`.github/workflows/test.yml`) |
| 앱 테스트 | `cd app && swift test` | 앱을 바꿀 때마다. `./build.sh`도 먼저 돌려요. 메뉴 내용, 시간·크기 표기, 언어별 문구 |
| 러너 확인 | `gh workflow run runner-check.yml -R raumlabs/ci-runner` | 이미지를 다시 만든 뒤, 서비스를 바꾼 뒤 |

`tests/run.sh`는 VM을 띄우지 않고 GitHub도 부르지 않아요. civm, GitHub API, 키체인(`security`), curl, launchctl을 대역으로 바꿔 두고, 스크립트가 무엇을 했는지 확인해요. macOS 기본 bash(3.2)와 Linux bash에서 모두 돌아요. `tests/run.sh job_waiting`처럼 이름 일부를 주면 그 테스트만 돌아요.

- 기다리는 작업 찾기: `raum-mac` 작업만 보고, 진행 중인 실행 안의 대기 작업도 보고, 이미 도는 작업이나 다른 러너용 작업은 무시해요.
- 레포 목록: 워크플로가 있는 비공개 레포만 고르고, 레포가 많으면 간격을 늘리고, GitHub가 안 될 때는 지난 목록을 써요.
- 작업 하나: 새 VM에서 러너를 돌리고 지우기, 복제 실패·VM이 안 켜짐·작업을 못 받음·바로 실패할 때 정리하고 기다리기.
- 남은 것 치우기: 이 슬롯의 VM과 꺼진 러너 등록만 지워요.
- 토큰: curl 인자가 아니라 표준 입력으로 넘어가요. 키체인에 없으면 그렇다고 말하고 멈춰요.
- install.sh, uninstall.sh: LaunchAgent를 쓰고 띄우고 지우고, 이미지는 남겨요.
- 문법 검사(`bash -n`)와 shellcheck.

러너 확인(`runner-check.yml`)은 이 러너에서 실제 작업 하나를 돌려, macOS 27과 Xcode 27.2, iOS 워크플로가 쓰는 도구, 이 Mac과 앞선 작업의 흔적이 없는지, GitHub에 닿는지 봐요.

## 배포

1. `app/VERSION`의 버전을 올려요.
2. `cd app && SIGN_IDENTITY="Developer ID Application: Raum Labs Inc (29G58K327S)" ./build.sh --release`: 테스트, 빌드, Developer ID 서명, Apple 공증, 스테이플 후 `app/build/ci-runner-<버전>.zip`을 만들어요. 키체인에 Developer ID가 여럿이면 `SIGN_IDENTITY`가 있어야 해요. 공증에는 notarytool 키체인 프로필 `ci-runner-notary`가 있어야 해요. 이 Mac에는 App Store Connect API 키 "ci-runner notarize"(Developer 권한, Key ID 7X95KPPAVL)로 만들어 뒀고, 다른 Mac에서는 키를 새로 만들어 `xcrun notarytool store-credentials ci-runner-notary --key <p8> --key-id <ID> --issuer <Issuer ID>`로 한 번 넣어요.
3. 커밋하고 `git tag v<버전> && git push origin main v<버전>`.
4. `gh release create v<버전> app/build/ci-runner-<버전>.zip -R raumlabs/ci-runner-releases --title "ci-runner <버전>" --notes-file <노트>`로 공개 레포에 올려요. 깔린 앱들은 6시간 안에 이 릴리스를 보고 스스로 업데이트해요. 파일 이름은 꼭 `ci-runner-<버전>.zip`이어야 하고, 초안(draft)이나 사전 릴리스(prerelease)는 앱이 받지 않아요.

## 운영

| 할 일 | 방법 |
| --- | --- |
| 로그 보기 | 슬롯: `~/Library/Logs/ci-runner/slot-1.log`, VM마다: 같은 폴더의 `ci-<Mac 이름>-<slot>-<시각>.log` (14일 뒤 지워짐) |
| 멈추기·다시 켜기 | 메뉴의 "러너 끄기" / "러너 켜기" |
| 동시에 두 작업, VM 크기 | 설정 › CI 러너. macOS는 VM을 동시에 둘까지 허용해요. 두 VM이 겹치면 메모리를 32GB 잡아요 |
| 러너·Xcode 올리기 | `settings.sh`의 `RUNNER_VERSION`과 `RUNNER_SHA256`, 또는 `BASE_IMAGE`를 바꾸고 `app/build.sh`로 앱을 다시 설치한 뒤, 설정 › CI 러너 › 다시 만들기 |
| 특정 레포만 보기 | `settings.sh`의 `REPOS`에 레포 이름을 적고 `app/build.sh`. 비워 두면 워크플로가 있는 비공개 레포 전부예요 |
| 앱 고친 뒤 | `app/build.sh`. 도는 앱을 끄고(남은 VM을 지움) 새 앱을 설치해서 열어요 |

- 여러 사람이 같은 계정과 라벨로 켜 두면 작업을 나눠 받아요. 작업을 못 받은 Mac은 VM을 바로 지우고, 바쁜 Mac(메모리나 CPU가 모자랄 때, 설정에 따라 배터리일 때나 쓰는 중일 때)은 작업을 받지 않아요. 자세한 건 [돌아가는 방식](docs/how-it-works.md#여러-mac이-함께-쓸-때).
- 러너가 켜져 있는 동안 전원에 연결된 Mac은 잠들지 않아요(`caffeinate -s`, 설정에서 끌 수 있어요). 배터리일 때와 덮개를 닫았을 때는 잠들어요.

## 지킬 것

- 토큰은 이 Mac의 키체인에만 둬요. 파일, 커밋, Linear, Slack, 채팅에 넣지 않아요. VM에는 토큰이 아니라 작업 하나에만 쓰이는 러너 등록만 들어가요.
- 이 Mac을 잃어버리거나 토큰이 샌 것 같으면 바로 GitHub에서 그 토큰을 Revoke해요(조직이면 조직 › Settings › Personal access tokens › Active tokens, raumlabs는 `raumlabs-ci-runner (MacBook)`). 새면 누군가 가짜 러너를 등록해 그 라벨의 작업과 작업의 시크릿(서명 키 등)을 가져갈 수 있어요.
- 토큰은 2027-12-18에 만료돼요. 그 전에 새로 만들어 키체인 값을 바꿔요(RAUM-98).
- 공개 레포에 이 러너를 열지 않아요.
