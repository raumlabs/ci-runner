# 문제 해결

## 어디를 보나

| 보고 싶은 것 | 볼 곳 |
| --- | --- |
| 서비스가 도는지 | `launchctl print gui/$(id -u)/com.raumlabs.ci-runner.1 \| grep state` |
| 서비스가 무엇을 했는지 | `~/Library/Logs/raumlabs-ci-runner/slot-1.log` |
| VM 안 러너가 무엇을 했는지 | `~/Library/Logs/raumlabs-ci-runner/raum-mac-1-<시각>.log` |
| 지금 있는 VM | `~/Applications/tart.app/Contents/MacOS/tart list` |
| GitHub에 등록된 러너 | raumlabs › Settings › Actions › Runners |
| 도는 VM 안 | `tart exec <vm> /bin/bash -c '…'`. VM 이름 뒤에 `--`를 붙이면 exit 125로 실패해요 |
| 작업의 실시간 로그 (VM 안) | `~/actions-runner/_diag/pages/*.log` |

## 작업이 시작하지 않아요

1. 서비스 로그 마지막 줄을 봐요.
   - `no token in the keychain`: 토큰이 키체인에 없어요. README 처음 설치 3번.
   - `could not list the repos of raumlabs`: 토큰이 만료됐거나 Revoke됐거나, 네트워크가 끊겼어요.
   - `looking in N repos`가 있고 그 뒤로 아무것도 없으면: 기다리는 작업을 못 본 거예요. 작업의 `runs-on`이 `[self-hosted, raum-mac]`인지, 레포가 비공개인지 봐요.
2. Mac이 잠들었거나 서비스가 멈췄으면 `./install.sh`로 다시 띄워요.

## 겪은 문제

### 이미지에 러너가 저장되지 않았어요 (2026-12-19)

- **증상:** VM이 뜨자마자 러너가 exit 126으로 끝나고, VM 로그에 `run.sh: No such file or directory`가 남았어요. 서비스는 같은 작업을 위해 VM을 38번 띄웠다 지웠어요.
- **원인:** `prepare-image.sh`가 VM을 `tart stop`으로 껐어요. macOS는 이 종료 요청에 바로 응하지 않아서 30초 뒤 강제로 꺼졌고, VM 안에서 아직 디스크에 쓰지 않은 내용(풀어 놓은 러너, git 설정)이 사라졌어요. 이미지에는 받다 만 `runner.tar.gz`만 남았어요.
- **고친 것:**
  - VM 안에서 `sync`와 `sudo /sbin/shutdown -h now`로 직접 끄고, 꺼질 때까지 기다려요(8초쯤). `tart exec`의 PATH에는 `/sbin`이 없어서 `shutdown`만 쓰면 찾지 못해요.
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
- `tart pull --concurrency 32`로 다시 시작하면 다 받은 앞부분은 이어 받아요(`~/.tart/tmp`).
- 다른 Mac으로 옮길 때는 시간을 넉넉히 잡아요.

## 다 지우고 다시 시작하기

```bash
./uninstall.sh                     # 서비스와 작업 VM을 지움 (이미지는 남김)
./prepare-image.sh                 # 이미지를 다시 만듦
./install.sh                       # 서비스를 다시 띄움
```

이미지까지 지우려면 `tart delete raum-runner`, 받은 Cirrus 이미지까지 지우려면 `tart prune --entries=caches --older-than=0`이에요.
