# OmniMSX (Godot)

OmniMSX를 Godot 4.5로 옮기는 작업 폴더입니다. 계획: [OmniMSX Godot 전환 계획](https://claude.ai/artifact/Sah8t8Bbm9Cu8Vp9pdtcUy). 2026-12-15부터 Tauri 앱(저장소 루트)은 버그 수정만 하고, 새 기능은 여기에 만듭니다.

## 구조

| 폴더 | 내용 |
| --- | --- |
| `app/` | Godot 프로젝트 (GDScript UI, 시험용 카트리지 `content/hello.rom`) |
| `extension/` | MsxCore GDExtension (C++): openMSX libretro 코어를 불러 화면, 소리, 입력, 상태 저장, 명령 통로를 Godot에 연결 |
| `scripts/` | 코어, 확장 빌드 스크립트와 시험 카트리지 생성기 |
| `docs/` | 2026-12-14 스파이크 기록과 스크린샷 |

openMSX 코어는 포크 [`topic/libretro`](https://github.com/muhanpong/openMSX-maxiwamoto/tree/topic/libretro) 브랜치입니다. 포크 master에 [WizzardSK/openmsx-libretro](https://github.com/WizzardSK/openmsx-libretro)의 `libretro` 브랜치를 합치고, `retro_omnimsx_command(command, ok)`를 더했습니다. 이 함수는 openMSX 안에서 Tcl 명령을 실행합니다 (Tauri 앱의 제어 소켓이 하던 일). GDScript에서는 `core.command("machine_info config_name")`이 `{ok, result}`를 돌려줍니다.

## 빌드

```
# 1. 코어 (포크 topic/libretro 체크아웃 경로를 넘김; android는 ANDROID_NDK_ROOT 필요)
godot/scripts/build-core.sh linux ../openMSX-maxiwamoto
godot/scripts/build-core.sh android ../openMSX-maxiwamoto
# 2. 확장 (scons, godot-cpp 4.5; android는 ANDROID_HOME + NDK 27.2.12479018)
godot/scripts/build-extension.sh linux template_debug
godot/scripts/build-extension.sh android template_release
# 3. 실행 (Linux)
godot --path godot/app
# 4. Android APK (공용 디버그 키: GODOT_ANDROID_KEYSTORE_RELEASE_PATH/_USER/_PASSWORD)
godot --headless --path godot/app --export-release Android ../build/omnimsx-godot.apk
```

APK 패키지 이름은 `io.github.muhanpong.omnimsx.godot`라서 지금 Tauri 앱 옆에 따로 설치됩니다.

CI: `.github/workflows/godot.yml`이 두 코어를 빌드하고, Linux에서 부팅, 키 입력, 명령 통로, 상태 저장을 확인한 뒤 스크린샷을 남기고, APK를 만듭니다. 저장소 secret `OMNIMSX_DEBUG_KEYSTORE_B64`(공용 디버그 키의 base64)가 있으면 그 키로 서명하고, 없으면 일회용 키로 서명합니다.

## 조작 (0단계)

- F10 또는 오른쪽 아래 ☰: 일시정지 메뉴 (계속하기, 상태 저장, 불러오기, 리셋)
- 키보드는 MSX 키보드로 전달됩니다.
