# 정한 것과 실측

2026-12-18~19에 정했어요. 티켓은 Linear RAUM-93(상위 RAUM-92), 방식 비교 문서는 [Self-hosted Mac 러너: 방식별 차이](https://claude.ai/artifact/JuYYxUYNDNnSAhEDSGWzpc)예요.

## 왜 만들었나

2026년 11월 raumlabs GitHub Actions 요금이 $339.89였고, 거의 다 macOS 러너 시간이었어요. 12월 1~18일 기록을 한 달로 환산하면 macOS 작업이 월 약 $95였어요(분당 $0.062). self-hosted 러너는 지금 GitHub 요금이 없어요.

## 방식

| 방식 | 빌드가 볼 수 있는 것 | 결정 |
| --- | --- | --- |
| A. 이 MacBook, 쓰는 계정 그대로 | 그 계정의 모든 것(SSH 키, gcloud prod 권한, 키체인) | 안 씀 |
| B. 이 MacBook, 러너 전용 macOS 계정 | 키체인·gcloud는 못 보지만, 홈 폴더 권한(755) 때문에 소스 코드와 `.env.production`이 보임 | 안 씀 |
| **C. 이 MacBook 안 VM, 작업마다 새 VM** | **VM 안의 것만** | **씀** |
| D. 전용 Mac mini에 C | C와 같고, 기계도 분리 | 나중에 옮길 곳 |

C는 Mac mini로 옮겨도 같은 이미지와 스크립트를 그대로 써요. 기계만 바뀌어요.

## VM 속도 실측 (2026-12-18)

typerail의 TypeRailKit 빌드와 CI 테스트를 같은 커밋(69a3d5d), CI의 skip 목록 그대로 돌렸어요. VM은 바로 돌릴 때보다 약 26% 느리고, GitHub 러너보다 약 2.4배 빨라요.

| 단계 | 이 Mac에서 바로 (Xcode 27.3) | VM (8코어, 16GB, Xcode 27.2) | GitHub 러너 (12-09 기록) |
| --- | --- | --- | --- |
| 처음부터 빌드 | 33초 | 52초 (모듈 캐시가 있으면 42초) | 239초 |
| CI 테스트 1,977개 | 160초 | 192초 | 약 339초 |
| 합계 | 193초 | 244초 | 약 578초 |

- 이 Mac: M5 Pro(성능 코어 6 + 효율 코어 12), 메모리 64GB, macOS 27.2.1.
- 테스트는 코어 하나로 돌아서(`--no-parallel`) VM이 20% 느렸어요.
- GitHub 러너 테스트 시간은 12-09 기록(1,784초)에서 TR-383로 skip한 9개(1,445초)를 뺀 값이에요.
- 2026-12-19 실제 작업에서도 빌드는 53초로 같았어요.

## 옮긴 작업과 남긴 작업

| 레포 | 작업 | 월 비용 (12월) | 결정 |
| --- | --- | --- | --- |
| talely | iPhone 빌드·서명·TestFlight 업로드 | $40 | 옮김 |
| typerail | iOS 테스트·시뮬레이터 빌드 | $16 | 옮김 |
| interviewmind | iPhone 빌드·업로드 | $4 | 옮김 |
| interviewmind | 데스크톱 macOS 빌드·서명·공증 | $26 | 남김 (`macos-15`) |
| pensiv | 데스크톱 macOS 빌드·배포 | $9 | 남김 (`macos-15`) |

- 데스크톱 Electron 빌드는 macOS 26 이상에서 electron-builder가 서명용 임시 키체인을 열지 못해 `macos-15`에 고정돼 있어요. VM은 macOS 27이라 옮기지 않았어요(RAUM-97).
- Linux 작업(변경 감지, TestFlight 그룹 추가, 배포)은 GitHub 러너가 싸서 그대로 둬요.
- 2026-12-21에 다시 봤어요. 12월 Linux는 21일 동안 6,686분, $40였어요(한 달 약 $59, 무료분 약 $12를 빼면 $47). 절반 이상이 pensiv `app · test`(3,232분)예요. 옮기려면 civm이 Linux VM을 띄울 수 있어야 하고(지금은 macOS만), arm64에서 도는지도 확인해야 해요. MacBook이 꺼지면 push마다 도는 CI와 배포가 멈춰요. 그래서 Mac mini로 옮긴 뒤에 pensiv `app · test`부터 옮기고, 배포는 GitHub에 남기기로 했어요.
- 2026-12-22에 바꿨어요. Linux 지원은 지금 만들고 Eric의 MacBook에서 확인해요(RAUM-111). civm이 Linux VM(Cirrus Labs `ubuntu:24.04`, arm64)을 띄우고, 앱에서 "Linux 작업도 받기"를 켜면 `linux-1` 같은 슬롯이 따로 돌아요. 같은 날 Eric이 배포까지 전부 옮기고, GitHub 러너는 fallback으로 남기기로 했어요. 그래서 6개 레포의 Linux 작업이 레포 변수 `LINUX_RUNNER`를 보고, 변수를 지우면 GitHub 러너로 돌아가요. pensiv `app · test`는 MacBook VM(4코어·8GB)에서 static 280초, vitest 샤드 672~757초로 통과했어요(GitHub 러너에서는 5.1분, 14.2분). MacBook에서는 Linux 슬롯을 2개로 둬요. Linux VM 하나가 실제로 6~8GB를 써서(디스크 캐시로 채워져요) 셋부터는 메모리가 모자라요. Linux VM이 돌 때는 macOS 작업이 쉬어요(빈 메모리가 macOS VM 16GB+2GB보다 적어서). Mac mini로 옮기면 슬롯을 늘려요.
- 같은 날 Linux VM이 작업 중에 깨지는 일이 두 번 있었어요(프로그램이 SIGILL로 죽고 ext4가 읽기 전용이 됨, 한 번은 두 VM이 같은 순간에). Apple 가상화 프레임워크의 Linux 디스크 손상 버그로, Lima·UTM·vfkit처럼 Linux VM 디스크를 `cached` 캐시 모드와 `fsync`로 바꿨어요. 이미지에는 GitHub 러너처럼 4GB 스왑과 Docker를 넣었어요(스왑이 없어서 typerail의 동시 typecheck가 메모리 부족으로 죽었어요).

## 그 밖에 정한 것

| 정한 것 | 결정 |
| --- | --- |
| 쓸 수 있는 레포 | raumlabs의 모든 비공개 레포. 공개 레포는 러너 그룹에서 막음 |
| Xcode | Cirrus 이미지의 27.2. 올릴 때는 `BASE_IMAGE`를 바꿔 이미지를 다시 만듦 |
| VM을 켜는 때 | 기다리는 작업이 보일 때만 (이 MacBook의 메모리를 아끼려고). Mac mini로 가면 늘 켜 두는 방식으로 |
| Mac이 꺼졌을 때 | 작업이 기다림. 급하면 그때만 `runs-on: xcode-27`로 GitHub 러너에서 돌림 |
| 토큰 | fine-grained, raumlabs 소유, 2027-12-18 만료. 만료 전에 새로 만듦(RAUM-98) |

## VM 도구: Tart 대신 civm (2026-12-19)

- 처음에는 [Tart](https://github.com/openai/tart)로 VM을 다뤘어요. 지금은 앱 안의 `civm`(`app/Sources/VMKit`, `app/Sources/civm`)이 Apple 가상화 기능으로 직접 해요. 따로 설치하고 업데이트할 프로그램이 없어져요.
- 이미지 형식은 Cirrus Labs 것을 그대로 써요. VM 폴더에 `config.json`, `disk.img`, `nvram.bin`이 있고, ghcr.io의 이미지는 설정, 512MiB씩 LZ4로 압축한 디스크 조각, NVRAM으로 나뉘어 있어요. civm은 조각마다 압축을 푼 내용의 digest를 확인해요.
- VM 안 명령은 SSH로 실행해요. 이미지에는 이 Mac의 ci-runner 키(`~/Library/Application Support/ci-runner/ssh`)가 들어가고, 키가 없는 새 Cirrus 이미지에는 Cirrus 기본 계정(admin)으로 들어가요. VM 주소는 `/var/db/dhcpd_leases`에서 MAC 주소로 찾아요.
- 복제는 APFS 복제라 즉시 끝나고, 디스크 공간도 VM이 쓴 만큼만 들어요. 다른 VM과 MAC 주소가 겹치면 새로 만들어요.
- 확인: 같은 이미지에서 부팅해 SSH가 열리기까지 15~19초(Tart와 같음). ghcr.io에서 받은 조각이 Tart가 받은 디스크와 바이트 단위로 같아요.
- macOS는 한 Mac에서 macOS VM을 동시에 둘까지만 허용해요.

## 업데이트: 릴리스에서 스스로 (2026-12-20)

- 앱이 6시간마다 새 버전을 보고, 서명과 공증을 확인한 뒤 도는 작업이 없을 때 스스로 바꿔요. Sparkle 같은 프레임워크 없이 GitHub 릴리스 API와 macOS의 코드 서명 검사(Security 프레임워크, spctl)로 해요. 서명 키를 따로 두지 않고, Apple이 공증한 Raum Labs Inc Developer ID 서명을 믿어요.
- 앱은 토큰 없이 릴리스를 받아야 해서 릴리스가 공개 레포에 있어야 해요. 1.1.0까지는 코드 레포를 비공개로 두고 배포 파일만 공개 레포 raumlabs/ci-runner-releases에 올렸어요(RAUM-104).
- 같은 날 코드 레포를 MIT 라이선스로 공개하면서 릴리스도 이 레포로 옮겼어요(RAUM-110). 공개 전에 git 기록 전체에서 토큰·키·비밀번호를 찾아보고 없는 걸 확인했어요. 1.1.1은 두 레포에 다 올려서, ci-runner-releases만 보는 1.1.0이 1.1.1로 넘어온 뒤 이 레포를 보게 하고, 그 뒤 ci-runner-releases는 지워요.
