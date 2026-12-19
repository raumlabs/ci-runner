# ci-runner

raumlabs GitHub Actions의 macOS 작업을 이 Mac 안의 VM에서 돌리는 self-hosted 러너예요. 작업마다 새 VM을 띄우고, 작업이 끝나면 지워요. 그래서 작업은 앞선 작업이 남긴 것도, 이 Mac의 파일도 보지 못해요.

## 돌아가는 방식

- launchd가 슬롯마다 `runner-loop.sh`를 띄워 두고, 멈추면 다시 띄워요.
- 슬롯은 한 바퀴마다 이렇게 해요.
  1. raumlabs 레포에서 `raum-mac` 러너를 기다리는 작업이 있는지 GitHub에 물어봐요. 기본은 20초마다예요.
  2. 있으면 작업 하나만 받는 러너 등록(JIT)을 받아요.
  3. `raum-runner` 이미지에서 VM을 복제해 켜요. 켜지는 데 15초쯤 걸려요.
  4. VM 안의 러너가 작업 하나를 받아 끝낼 때까지 기다려요. 10분이 지나도 작업을 못 받으면(취소됐거나 다른 러너가 가져감) 그만둬요.
  5. VM을 지우고 처음으로 돌아가요.
- 켜진 VM은 할 일이 없어도 메모리 16GB를 다 잡아요. 그래서 기다리는 작업이 있을 때만 VM을 켜요.
- 워크플로는 `runs-on: [self-hosted, raum-mac]`으로 이 러너를 골라요. 다른 워크플로는 지금처럼 GitHub 러너에서 돌아요.
- 물어보는 레포는 raumlabs의 비공개 레포 중 워크플로가 있는 것이에요. 10분마다 목록을 새로 찾아서, 새 레포도 따로 할 일이 없어요. 특정 레포만 보려면 `settings.sh`의 `REPOS`에 적어요.
- GitHub는 토큰 하나에 한 시간 5,000번까지만 답해요. 한 번 둘러볼 때 레포마다 두 번 물으니, 레포가 많아지면 한 시간 2,500번(`API_CALLS_PER_HOUR`)을 넘지 않게 간격을 스스로 늘려요. 레포가 18개를 넘으면 20초보다 길어져요.
- VM 하나는 코어 8개와 메모리 16GB를 써요. 설정은 `settings.sh`에 있어요.

## 처음 설치

1. [Tart](https://github.com/openai/tart)를 설치해요. GitHub 릴리스의 `tart.tar.gz`를 받아 체크섬과 서명을 확인하고, 안의 `tart.app`을 `~/Applications`에 둬요. Homebrew(`openai/tools/tart`)로 깔려면 그 탭을 먼저 신뢰로 설정해야 해요.
2. GitHub 토큰을 로그인 키체인에 넣어요.
   - github.com › Settings › Developer settings › Fine-grained tokens에서 만들어요. Resource owner는 raumlabs예요.
   - Repository access는 All repositories예요. 권한은 Repository permissions › Actions: Read-only, Organization permissions › Self-hosted runners: Read and write 두 가지예요. 코드를 읽거나 푸시할 수는 없어요.
   - 터미널에서 `security add-generic-password -s raumlabs-ci-runner -a github -w`를 실행하면 토큰을 물어요. 거기에 붙여넣어요.
3. `./prepare-image.sh`로 러너 이미지를 만들어요. Cirrus 이미지가 이 Mac에 없으면 먼저 받아요(약 77GB).
4. `./install.sh`로 슬롯을 띄워요.

## 운영

- 로그: `~/Library/Logs/raumlabs-ci-runner/slot-1.log`
- 멈추기: `./uninstall.sh`. 슬롯과 남은 VM을 지우고, 이미지는 남겨요.
- 러너나 Xcode 올리기: `settings.sh`의 `RUNNER_VERSION`과 `RUNNER_SHA256`, 또는 `BASE_IMAGE`를 바꾸고 `./prepare-image.sh`를 다시 돌려요. 슬롯은 다음 작업부터 새 이미지를 써요.
- 다른 Mac으로 옮기기: `gh repo clone raumlabs/ci-runner`로 받아 처음 설치 1~4를 다시 해요. 토큰은 새 Mac 키체인에 다시 넣고, 옛 Mac에서는 `./uninstall.sh`로 멈춰요.
- 늘 켜 두는 Mac(Mac mini 등)이면 VM을 미리 켜 두는 방식이 더 맞아요. 지금은 이 MacBook의 메모리를 아끼려고 작업이 보일 때만 VM을 켜요.
- 슬롯이 도는 동안 전원에 연결된 Mac은 잠들지 않아요(`caffeinate -s`). 배터리일 때와 덮개를 닫았을 때는 잠들어요.
- Mac이 꺼져 있거나 잠들어 있으면 작업은 기다리고, 24시간이 지나면 실패해요.

## 지킬 것

- 공개 레포에는 쓰지 않아요. org Settings › Actions › Runner groups › Default는 Repository access가 All repositories이고, 공개 레포 허용은 꺼 둬요.
- 토큰은 키체인에만 둬요. 파일, 커밋, 채팅에 넣지 않아요. VM에는 들어가지 않고, VM에는 작업 하나에만 쓰이는 러너 등록만 들어가요.
- 이 Mac을 잃어버리거나 토큰이 샌 것 같으면 바로 raumlabs › Settings › Personal access tokens › Active tokens에서 `raumlabs-ci-runner (MacBook)`을 Revoke해요. 새면 누군가 가짜 러너를 등록해 `raum-mac` 작업과 그 작업의 시크릿을 가져갈 수 있어요. 러너가 없는 동안 워크플로의 `runs-on`을 `xcode-27`로 바꾸면 GitHub 러너에서 돌아요.
- 토큰은 2027-12-18에 만료돼요. 그 전에 새로 만들어 키체인에서 바꿔요(`security add-generic-password -U ...`).
