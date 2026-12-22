# 문제 해결

## 어디를 보나

| 보고 싶은 것 | 볼 곳 |
| --- | --- |
| 러너가 도는지 | 메뉴의 CI 러너 칸. 슬롯 상태는 `~/Library/Logs/ci-runner/slot-1.state.json` |
| 러너가 무엇을 했는지 | `~/Library/Logs/ci-runner/slot-1.log` (Linux 슬롯은 `slot-linux-1.log`) |
| Linux 이미지 만들기 | `~/Library/Logs/ci-runner/prepare-image-linux.log` |
| VM 안 러너가 무엇을 했는지 | `~/Library/Logs/ci-runner/ci-<Mac 이름>-1-<시각>.log` |
| 지금 있는 VM | `~/Applications/ci-runner.app/Contents/MacOS/civm list` (아래 `civm`은 이 경로예요) |
| GitHub에 등록된 러너 | raumlabs › Settings › Actions › Runners |
| 도는 VM 안 | `civm exec <vm> /bin/bash -c '…'`(admin 계정, SSH). VM 주소는 `civm ip <vm>` |
| 작업의 실시간 로그 (VM 안) | `~/actions-runner/_diag/pages/*.log` |

## 작업이 시작하지 않아요

1. 메뉴의 CI 러너 칸과 슬롯 로그 마지막 줄을 봐요.
   - `no token in the keychain`: 토큰이 키체인에 없어요. 메뉴의 "GitHub 토큰 붙여넣기"(README의 [Connect to GitHub](../README.md#connect-to-github) 3번).
   - `could not list the repos of raumlabs`: 토큰이 만료됐거나 Revoke됐거나, 네트워크가 끊겼어요.
   - `looking in N repos`가 있고 그 뒤로 아무것도 없으면: 기다리는 작업을 못 본 거예요. 작업의 `runs-on`이 `[self-hosted, raum-mac]`인지, 레포가 비공개인지 봐요.
2. Mac이 잠들었거나 앱이 꺼져 있으면 `~/Applications/ci-runner.app`을 열어요. 로그인할 때 열기가 켜져 있으면 로그인하면서 열려요.

## 겪은 문제

### 작업의 PATH에 Homebrew가 없었어요 (2026-12-19)

- **증상:** Runner check의 도구 단계에서 brew, node, gh가 없고 Python이 시스템 3.9였어요.
- **원인:** Tart는 VM 안 명령을 Homebrew가 든 PATH로 실행했는데, civm은 SSH로 실행해서 러너가 시스템 기본 PATH로 떴어요. 작업은 러너의 PATH를 물려받아요.
- **고친 것:** 러너를 띄우기 전에 이미지의 `.path`(로그인 PATH)와 `.env`를 읽어요(`runner-loop.sh`).

### DMG 창 꾸미기가 2분 뒤 실패했어요 (2026-12-19, RAUM-102)

- **증상:** interviewmind 데스크톱 빌드에서 Finder를 다루는 `osascript`가 `AppleEvent timed out (-1712)`로 끝났어요.
- **원인:** VM 화면에 "sshd-keygen-wrapper wants access to control Finder" 허락 창이 떠 있었어요. 러너는 SSH 세션에서 돌고, 그 세션이 Finder를 처음 다룰 때 macOS가 물어보는데 누를 사람이 없어요. 시스템이나 사용자 TCC.db에 줄을 직접 넣어도 이 Mac의 macOS 27에서는 다시 물어봤어요.
- **고친 것:** 이미지를 만들 때(`prepare-image.sh`) Finder에 한 번 요청을 보내고, 뜬 허락 창의 "Allow"를 System Events로 눌러요. 그 답이 이미지에 남아서 작업에서는 묻지 않아요. 이미지를 다시 켠 뒤 Finder가 20초 안에 답하는지 확인해요.
- VM 화면은 `civm exec <vm> /bin/bash -c 'sudo launchctl asuser $(id -u) sudo -u admin screencapture -x /tmp/s.png'`로 찍어 볼 수 있어요.


### 이미지에 러너가 저장되지 않았어요 (2026-12-19)

- **증상:** VM이 뜨자마자 러너가 exit 126으로 끝나고, VM 로그에 `run.sh: No such file or directory`가 남았어요. 서비스는 같은 작업을 위해 VM을 38번 띄웠다 지웠어요.
- **원인:** `prepare-image.sh`가 VM을 밖에서(당시 `tart stop`) 껐어요. macOS는 이 종료 요청에 바로 응하지 않아서 30초 뒤 강제로 꺼졌고, VM 안에서 아직 디스크에 쓰지 않은 내용(풀어 놓은 러너, git 설정)이 사라졌어요. 이미지에는 받다 만 `runner.tar.gz`만 남았어요.
- **고친 것:**
  - VM 안에서 `sync`와 `sudo /sbin/shutdown -h now`로 직접 끄고, 꺼질 때까지 기다려요(8초쯤). 원격 명령의 PATH에는 `/sbin`이 없을 수 있어서 경로를 다 써요.
  - 만든 이미지를 다시 켜서 `run.sh`와 git 설정이 있는지 확인한 뒤에만 바꿔 넣어요.
  - 러너가 1분 안에 실패로 끝나면 다음 VM까지 5분 기다려요.
  - 서비스가 다시 켜질 때 꺼진 채 남은 러너 등록을 지워요.

### checkout이 10분 동안 멈췄어요 (2026-12-19)

- **증상:** typerail `ios.yml`의 `actions/checkout`이 11분 걸렸어요. 첫 `git fetch`가 19MB를 받다 멎었고, 다시 시도한 두 번째는 33MB를 다 받았어요.
- **원인:** 그때 이 Mac의 네트워크가 느렸고(GitHub에서 초당 1.7MB), git은 연결이 멎어도 기본으로는 끊지 않아요.
- **고친 것:** 이미지의 `~/.gitconfig`에 `http.lowSpeedLimit 1000`, `http.lowSpeedTime 60`을 넣었어요. 60초 동안 초당 1KB도 못 받으면 끊고, checkout이 다시 시도해요.
- VM은 비어서 시작하기 때문에 작업마다 코드와 도구를 받아요. 네트워크가 느리면 그만큼 느려지지만, 실패하지는 않아요.

### Cirrus 이미지 받기가 3시간 반 걸렸어요 (2026-12-18)

- 77GB를 ghcr.io에서 받는 동안, 1시간 넘게 ghcr.io가 연결당 초당 200KB대로 속도를 묶었어요.
- civm은 끊긴 곳에서 이어 받아요(다 받은 조각은 `Images/…/.<태그>.partial/done.json`에 남아요). `civm pull --concurrency 16 <이미지>`로 한 번에 받는 조각 수를 늘릴 수 있어요. 2026-12-19에는 연결 여러 개를 합쳐도 초당 3MB 안팎이었어요.
- 다른 Mac으로 옮길 때는 시간을 넉넉히 잡아요.

## 다 지우고 다시 시작하기

메뉴에서 "러너 끄기", 설정 › macOS › 러너 이미지 › 다시 만들기로(Linux는 설정 › Linux) 이미지를 새로 만들고, "러너 켜기"로 다시 켜요.

이미지까지 지우려면 `civm delete ci-runner`, 받은 Cirrus 이미지까지 지우려면 `~/Library/Application Support/ci-runner/Images`를 지워요.

## 메뉴에 "쉬는 중"이 떠요

이 Mac이 지금 작업을 받지 않는다는 뜻이에요. 다른 Mac이 같은 계정으로 켜져 있으면 그쪽이 받아요. 옆에 이유가 떠요.

- 메모리가 모자라요: 남은 메모리가 VM 크기 + 2GB보다 적어요. 다른 앱을 닫거나, 설정에서 VM 크기를 줄이세요.
- Mac이 바빠요: 1분 평균 부하가 코어 수의 70%를 넘어요.
- 배터리로 쓰는 중, Mac을 쓰는 중: 설정의 "작업 받기"에서 고른 조건이에요.

혼자 쓰는데 계속 쉬면 설정에서 "Mac에 여유가 있을 때만"을 끄세요. 그러면 예전처럼 늘 받아요.
