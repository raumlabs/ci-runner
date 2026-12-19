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

## 그 밖에 정한 것

| 정한 것 | 결정 |
| --- | --- |
| 쓸 수 있는 레포 | raumlabs의 모든 비공개 레포. 공개 레포는 러너 그룹에서 막음 |
| Xcode | Cirrus 이미지의 27.2. 올릴 때는 `BASE_IMAGE`를 바꿔 이미지를 다시 만듦 |
| VM을 켜는 때 | 기다리는 작업이 보일 때만 (이 MacBook의 메모리를 아끼려고). Mac mini로 가면 늘 켜 두는 방식으로 |
| Mac이 꺼졌을 때 | 작업이 기다림. 급하면 그때만 `runs-on: xcode-27`로 GitHub 러너에서 돌림 |
| 토큰 | fine-grained, raumlabs 소유, 2027-12-18 만료. 만료 전에 새로 만듦(RAUM-98) |

## Tart

- [Tart](https://github.com/openai/tart)는 Cirrus Labs가 만들었고 지금은 openai/tart에 있어요. 라이선스(FSL-1.1-ALv2)상 자기 CI에 쓰는 건 무료예요.
- Homebrew로 깔려면 탭 신뢰 설정이 필요해서, 공식 GitHub 릴리스 2.43.0(Cirrus Labs 서명, Apple 공증, 체크섬 확인)을 `~/Applications/tart.app`에 뒀어요.
- macOS는 한 Mac에서 macOS VM을 동시에 둘까지만 허용해요.
