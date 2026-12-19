# ci-runner

raumlabs GitHub Actions의 macOS 작업을 raumlabs의 Mac 안 VM에서 돌리는 self-hosted 러너예요.

- 작업마다 새 macOS 27 VM(Xcode 27.2)을 띄우고, 작업이 끝나면 지워요.
- 작업은 앞선 작업이 남긴 것도, 이 Mac의 파일·키체인도 보지 못해요.
- GitHub macOS 러너 요금이 들지 않아요. self-hosted 러너는 지금 GitHub 요금이 없어요.

자세한 내용:

- [돌아가는 방식](docs/how-it-works.md): VM을 언제 켜는지, 왜 20초마다 GitHub에 묻는지, 다른 방식과의 차이
- [정한 것과 실측](docs/decisions.md): 방식 비교, 속도 실측, 옮긴 작업과 남긴 작업
- [문제 해결](docs/troubleshooting.md): 로그 보는 법, 겪은 문제와 고친 방법

## 워크플로에서 쓰기

작업의 `runs-on`을 이렇게 바꾸면 이 러너에서 돌아요.

```yaml
runs-on: [self-hosted, raum-mac]
```

- raumlabs의 비공개 레포면 어디서나 쓸 수 있어요. 새 레포도 따로 등록할 필요가 없어요.
- 공개 레포에서는 쓸 수 없어요. 외부 사람이 연 PR의 코드가 이 Mac에서 돌 수 있어서 러너 그룹에서 막아 뒀어요.
- 이 Mac이 꺼져 있으면 작업은 기다리고, 24시간이 지나면 실패해요. 급하면 `runs-on: xcode-27`로 바꿔 GitHub 러너에서 돌려요.
- VM에 있는 것: macOS 27.2, Xcode 27.2(`/Applications/Xcode_27.2.app`), iOS 27.2 시뮬레이터, Metal 툴체인, Homebrew, node, gh, jq. xcodegen 같은 도구는 작업에서 설치해요.

지금 이 러너를 쓰는 작업이에요(2026-12-19).

| 레포 | 파일 | 작업 |
| --- | --- | --- |
| typerail | `.github/workflows/ios.yml` | iOS 테스트·시뮬레이터 빌드 |
| talely | `.github/workflows/release-ios.yml` | iPhone 빌드·서명·TestFlight 업로드 |
| interviewmind | `.github/workflows/release-ios.yml` | iPhone 빌드·서명·업로드 |

## 처음 설치

다른 Mac으로 옮길 때도 같은 순서예요.

1. **레포 받기:** `gh repo clone raumlabs/ci-runner`
2. **Tart 설치:** [Tart](https://github.com/openai/tart) GitHub 릴리스의 `tart.tar.gz`를 받아 체크섬과 서명을 확인하고, 안의 `tart.app`을 `~/Applications`에 둬요. Homebrew(`openai/tools/tart`)로 깔려면 그 탭을 먼저 신뢰로 설정해야 해요.
3. **토큰을 키체인에 넣기:**
   - github.com › Settings › Developer settings › Fine-grained tokens에서 만들어요.
   - Resource owner: raumlabs
   - Repository access: All repositories
   - 권한: Repository permissions › Actions: Read-only, Organization permissions › Self-hosted runners: Read and write. 코드를 읽거나 푸시할 수는 없어요.
   - 터미널에서 `security add-generic-password -U -s raumlabs-ci-runner -a github -w`를 실행하면 토큰을 물어요. 거기에 붙여넣어요.
4. **러너 그룹 확인:** raumlabs › Settings › Actions › Runner groups › Default가 Repository access "All repositories", 공개 레포 허용 꺼짐인지 봐요.
5. **이미지 만들기:** `./prepare-image.sh`. Cirrus 이미지가 이 Mac에 없으면 먼저 받아요(약 77GB, 몇 시간 걸릴 수 있어요). 만든 이미지를 다시 켜서 러너가 들어갔는지 확인한 뒤에만 바꿔 넣어요.
6. **서비스 켜기:** `./install.sh`. 로그인한 동안 늘 돌고, 멈추면 launchd가 다시 띄워요.
7. **확인:** `tail -f ~/Library/Logs/raumlabs-ci-runner/slot-1.log`에 `looking in N repos every 20 s`가 나오면 돼요.

옛 Mac에서는 `./uninstall.sh`로 멈추고, 그 Mac의 키체인에서 토큰을 지워요(`security delete-generic-password -s raumlabs-ci-runner -a github`).

## 테스트

| 무엇 | 어떻게 | 언제 |
| --- | --- | --- |
| 스크립트 테스트 | `tests/run.sh` | 스크립트를 바꿀 때마다. push와 PR마다 GitHub Linux 러너에서도 돌아요(`.github/workflows/test.yml`) |
| 러너 확인 | `gh workflow run runner-check.yml -R raumlabs/ci-runner` | 이미지를 다시 만든 뒤, 서비스를 바꾼 뒤 |

`tests/run.sh`는 VM을 띄우지 않고 GitHub도 부르지 않아요. tart, GitHub API, 키체인(`security`), curl, launchctl을 대역으로 바꿔 두고, 스크립트가 무엇을 했는지 확인해요. macOS 기본 bash(3.2)와 Linux bash에서 모두 돌아요. `tests/run.sh job_waiting`처럼 이름 일부를 주면 그 테스트만 돌아요.

- 기다리는 작업 찾기: `raum-mac` 작업만 보고, 진행 중인 실행 안의 대기 작업도 보고, 이미 도는 작업이나 다른 러너용 작업은 무시해요.
- 레포 목록: 워크플로가 있는 비공개 레포만 고르고, 레포가 많으면 간격을 늘리고, GitHub가 안 될 때는 지난 목록을 써요.
- 작업 하나: 새 VM에서 러너를 돌리고 지우기, 복제 실패·VM이 안 켜짐·작업을 못 받음·바로 실패할 때 정리하고 기다리기.
- 남은 것 치우기: 이 슬롯의 VM과 꺼진 러너 등록만 지워요.
- 토큰: curl 인자가 아니라 표준 입력으로 넘어가요. 키체인에 없으면 그렇다고 말하고 멈춰요.
- install.sh, uninstall.sh: LaunchAgent를 쓰고 띄우고 지우고, 이미지는 남겨요.
- 문법 검사(`bash -n`)와 shellcheck.

러너 확인(`runner-check.yml`)은 이 러너에서 실제 작업 하나를 돌려, macOS 27과 Xcode 27.2, iOS 워크플로가 쓰는 도구, 이 Mac과 앞선 작업의 흔적이 없는지, GitHub에 닿는지 봐요.

## 운영

| 할 일 | 방법 |
| --- | --- |
| 로그 보기 | 서비스: `~/Library/Logs/raumlabs-ci-runner/slot-1.log`, VM마다: 같은 폴더의 `raum-mac-<slot>-<시각>.log` (14일 뒤 지워짐) |
| 멈추기 | `./uninstall.sh`. 서비스와 남은 VM을 지우고, 이미지는 남겨요 |
| 다시 켜기 | `./install.sh`. 설정을 바꾼 뒤에도 이걸로 다시 띄워요 |
| 러너·Xcode 올리기 | `settings.sh`의 `RUNNER_VERSION`과 `RUNNER_SHA256`, 또는 `BASE_IMAGE`를 바꾸고 `./prepare-image.sh`. 서비스는 다음 작업부터 새 이미지를 써요 |
| 동시에 두 작업 | `settings.sh`의 `SLOTS=2` 후 `./install.sh`. macOS는 VM을 동시에 둘까지 허용해요. 두 VM이 겹치면 메모리를 32GB 잡아요 |
| 특정 레포만 보기 | `settings.sh`의 `REPOS`에 레포 이름을 적어요. 비워 두면 워크플로가 있는 비공개 레포 전부예요 |

- 서비스가 도는 동안 전원에 연결된 Mac은 잠들지 않아요(`caffeinate -s`). 배터리일 때와 덮개를 닫았을 때는 잠들어요.
- 설정은 모두 `settings.sh`에 있어요. 바꾼 뒤에는 `./install.sh`로 서비스를 다시 띄워요.

## 지킬 것

- 토큰은 이 Mac의 키체인에만 둬요. 파일, 커밋, Linear, Slack, 채팅에 넣지 않아요. VM에는 토큰이 아니라 작업 하나에만 쓰이는 러너 등록만 들어가요.
- 이 Mac을 잃어버리거나 토큰이 샌 것 같으면 바로 raumlabs › Settings › Personal access tokens › Active tokens에서 `raumlabs-ci-runner (MacBook)`을 Revoke해요. 새면 누군가 가짜 러너를 등록해 `raum-mac` 작업과 그 작업의 시크릿(서명 키 등)을 가져갈 수 있어요.
- 토큰은 2027-12-18에 만료돼요. 그 전에 새로 만들어 키체인 값을 바꿔요(RAUM-98).
- 공개 레포에 이 러너를 열지 않아요.
