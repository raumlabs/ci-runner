# raumlabs에서 쓰는 방식

README는 누구나 쓰는 방법만 적어요. raumlabs가 이 러너를 어떻게 돌리는지는 여기에 적어요.

## 라벨

raumlabs 조직의 라벨은 `raum-mac`이에요(기본값 `ci-runner`가 아니에요). 워크플로에서는 이렇게 써요.

```yaml
runs-on: [self-hosted, raum-mac]
```

Linux 작업의 라벨은 `raum-linux`예요(설정 › Linux › 워크플로 라벨). Linux 작업은 라벨을 직접 쓰지 않고 레포 변수 `LINUX_RUNNER`를 봐요. 변수가 없으면 GitHub 러너(`ubuntu-latest`)로 돌아요.

```yaml
runs-on: ${{ fromJSON(vars.LINUX_RUNNER || '"ubuntu-latest"') }}
```

변수 값은 `["self-hosted","raum-linux"]`예요. Mac이 한동안 꺼져 있을 거면 변수를 지워서 GitHub 러너로 돌려요. 다시 켜면 다시 설정해요.

```sh
for r in pensiv interviewmind talely typerail castie pensiv2; do gh variable delete LINUX_RUNNER -R raumlabs/$r; done
for r in pensiv interviewmind talely typerail castie pensiv2; do gh variable set LINUX_RUNNER -R raumlabs/$r --body '["self-hosted","raum-linux"]'; done
```

## 이 러너를 쓰는 작업

2026-12-20, 각 레포의 develop 기준이에요.

| 레포 | 파일 | 작업 |
| --- | --- | --- |
| typerail | `.github/workflows/ios.yml` | iOS 테스트·시뮬레이터 빌드 |
| talely | `.github/workflows/release-ios.yml` | iPhone 빌드·서명·TestFlight 업로드 |
| interviewmind | `.github/workflows/release-ios.yml` | iPhone 빌드·서명·업로드 |
| interviewmind | `.github/workflows/release-desktop-dev.yml` | Mac 데스크톱 dev 빌드·서명·공증 (`desktop-v*-dev` 태그) |
| interviewmind | `.github/workflows/release-desktop-mac.yml` | Mac 데스크톱 배포 |
| pensiv | `.github/workflows/app-publish-mac@dev.yml`, `app-publish-mac@prod.yml` | Mac 데스크톱 빌드·서명·공증·배포 |

Linux 작업은 2026-12-22부터예요(RAUM-111). 위 레포들과 castie, pensiv2의 `ubuntu-latest` 작업 전부(CI, 테스트, dev·prod 배포, 릴리스의 Linux 단계)가 `LINUX_RUNNER`를 봐요. 자체 러너에서는 Actions 캐시를 건너뛰어요. 이 Mac에서 받으면 0.5MB/s로 느리다가 멈췄고, 레지스트리에서 바로 설치하는 게 더 빨랐어요. talely `server-tests.yml`도 옮겼어요. VM에 Docker가 있어서 Postgres 서비스 컨테이너와 testcontainers가 돌아요. prod 배포 워크플로는 main의 파일을 쓰니까 develop이 main에 머지될 때부터 Mac에서 돌아요.

러너 그룹은 조직 › Settings › Actions › Runner groups › Default예요. Repository access는 All repositories이고, 공개 레포는 막혀 있어요.

## 토큰

- 이름 `raumlabs-ci-runner (MacBook)`, raumlabs 소유 fine-grained 토큰이에요. 2027-12-18에 만료돼요. 그 전에 새로 만들어 키체인 값을 바꿔요(RAUM-98).
- Eric의 MacBook에서는 키체인 항목 이름이 `raumlabs-ci-runner`예요(계정 `github`). 앱에서 계정을 고를 수 있기 전에 만든 항목이라, 앱이 그 이름(과 `raumlabs`, `raum-mac`)을 그대로 이어 써요(`Prefs.carryOverEarlierSetup`). 새로 설치한 Mac은 `ci-runner`를 써요.
- Mac을 잃어버리거나 토큰이 샌 것 같으면 조직 › Settings › Personal access tokens › Active tokens에서 바로 Revoke해요.
- 토큰 값은 키체인에만 둬요. 파일, 커밋, Linear, Slack, 채팅에 넣지 않아요.

## 배포 서명

- 서명: `Developer ID Application: Raum Labs Inc (29G58K327S)`. 키체인에 개인 Developer ID도 있어서 `SIGN_IDENTITY`를 꼭 줘요.

  ```sh
  cd app
  SIGN_IDENTITY="Developer ID Application: Raum Labs Inc (29G58K327S)" ./build.sh --release
  ```

- 공증: notarytool 키체인 프로필 `ci-runner-notary`. Raum Labs 팀의 공증용 App Store Connect API 키로 만들어요. 2026-12-22에 이 MacBook의 프로필이 사라져 있어서 다시 만들었어요. 키가 어디 있는지는 RAUM-111에 적어 뒀어요. 다른 Mac에서는 README의 Releasing 방법대로 한 번 만들어요.
- 코드와 배포 파일 모두 공개 레포 [raumlabs/ci-runner](https://github.com/raumlabs/ci-runner)에 있어요(MIT). 1.1.0까지 쓰던 릴리스 전용 레포 raumlabs/ci-runner-releases는 1.1.0을 1.1.1로 넘기는 데까지만 쓰고 지워요(RAUM-110).

## 러너 확인

이미지를 다시 만들었거나 스크립트를 바꿨으면 실제 작업 하나로 확인해요. ci-runner 레포는 공개 레포라 러너가 그 작업을 받지 않아요. `.github/workflows/runner-check.yml`을 raumlabs의 비공개 레포에 복사해 그 레포에서 돌려요.

```sh
gh workflow run runner-check.yml -R raumlabs/<비공개 레포>
```
