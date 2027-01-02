# OmniMSX (Godot)

지금의 OmniMSX 앱입니다. Godot 4.5 안에서 openMSX 코어를 돌리며, Android, Linux, Windows에서 같은 앱을 씁니다. 처음 계획: [OmniMSX Godot 전환 계획](https://claude.ai/artifact/Sah8t8Bbm9Cu8Vp9pdtcUy). 새 기능은 모두 여기에 만듭니다. 예전 Tauri 앱(저장소 루트의 `src-tauri/`, `dist/`)은 2026-12-15부터 버그 수정만 합니다.

## 구조

| 폴더 | 내용 |
| --- | --- |
| `app/` | Godot 프로젝트 (GDScript UI, 시험용 카트리지 `content/hello.rom`) |
| `extension/` | MsxCore GDExtension (C++): openMSX libretro 코어를 불러 화면, 소리, 입력, 상태 저장, 명령 통로를 Godot에 연결 |
| `scripts/` | 코어, 확장 빌드 스크립트와 시험 카트리지 생성기 |
| `android/plugin/` | Godot Android 플러그인 (Java): Documents/OmniMSX 폴더 연결(SAF), 앱 내부 사본과 동기화, "열기"/공유로 받은 파일. `OmniStorage.java`는 Tauri 앱 것을 그대로 가져옴 |
| `docs/` | 2026-12-14 스파이크 기록과 스크린샷 |

openMSX 코어는 포크 [`master`](https://github.com/muhanpong/openMSX-maxiwamoto/tree/master) 브랜치입니다. openMSX에 [WizzardSK/openmsx-libretro](https://github.com/WizzardSK/openmsx-libretro)의 `libretro` 브랜치를 합치고, `retro_omnimsx_command(command, ok)`를 더했습니다. 이 함수는 openMSX 안에서 Tcl 명령을 실행합니다 (Tauri 앱의 제어 소켓이 하던 일). GDScript에서는 `core.command("machine_info config_name")`이 `{ok, result}`를 돌려줍니다.

### 스레드

코어는 전용 스레드 하나(`extension/src/emu_thread.h`)에서만 돕니다. 화면, 터치, 메뉴는 Godot 메인 스레드라서 한 프레임 계산이 늦어도 끊기지 않습니다.

- 게임 중에는 `core.advance(delta)`가 지난 시간만 넘기고, `core.update_texture()`가 가장 새 그림을 가져옵니다. 프레임이 5ms 안에 끝나는 기기에서는 최대 6ms 기다려 같은 화면에 바로 보여 줍니다.
- 앱이 50ms 넘게 멈추면 코어가 스스로 시계를 보고 최대 1초까지 이어 돌아 소리가 끊기지 않습니다. `core.halt()`가 멈춥니다.
- `command`, 상태 저장처럼 답이 필요한 호출은 지금 프레임이 끝나기를 기다립니다. 키와 패드 입력은 기다리지 않습니다. 조그 셔틀의 이동은 `start_job`/`take_job`으로 기다리지 않고 합니다.
- openMSX는 늘 같은 스레드에서 불러야 하므로 이 스레드는 앱이 끝날 때까지 삽니다. 화면·소리·기록 콜백도 여기서 옵니다.

### 그림 아래 버튼 줄 (컴퓨터)

`scripts/control_strip.gd`. 왼쪽은 디스크·카트리지·테이프, 가운데는 되감기·일시정지·빨리감기, 오른쪽은 음소거·화면·메뉴입니다. 설명과 단축키는 말풍선 없이 줄 안에 씁니다.

- 창에서는 그림 아래에 자리를 따로 잡습니다(높이 40, 창 크기는 `Desktop.strip_px()`만큼 큼). 전체 화면에서는 그림 위에 겹치고 마우스와 함께 나왔다 사라집니다.
- 끄기는 메뉴 › 화면 › 그림 아래 버튼 줄(`settings.json`의 `strip`). 끄면 예전처럼 오른쪽 아래 메뉴 버튼이 나옵니다.

### 녹화

게임의 그림과 소리를 MP4(H.264, AAC, 1280×960)로 만듭니다. 화면을 찍는 것이 아니라 코어가 만든 프레임과 소리를 그대로 받으므로 버튼, 메뉴, 화면 효과는 들어가지 않습니다.

- `extension/src/recorder.h`: 코어 스레드가 `do_play_frame`에서 프레임과 소리를 줄에 넣고, 인코더가 자기 스레드에서 꺼내 씁니다. 시각은 MSX의 시계(프레임 수)라서 메뉴를 열거나 멈춘 동안은 영상에 없고, 휴대폰이 느려도 영상은 제 빠르기입니다. 조그로 되감는 중의 장면도 들어가지 않습니다. 인코더가 60장 넘게 밀리면 그림만 버리고 소리는 버리지 않습니다.
- 컴퓨터: `recorder_ffmpeg.cpp`. x264와 FFmpeg의 필요한 부분만 `scripts/build-ffmpeg.sh`가 정적으로 만들어 확장에 넣습니다 (`build-extension.sh`가 부름, nasm 필요). 둘 다 GPL로 씁니다.
- Android: `OmniRecorder.java`가 휴대폰의 인코더(MediaCodec)를 쓰고, `recorder_android.cpp`에서 프레임을 가져갑니다. 1280×960이 안 되면 640×480.
- 앱: `app/scripts/recording.gd`. 파일은 사용자 폴더의 `videos/<게임>_<날짜>.mp4`이고, 만드는 동안은 `.part`입니다. Android는 앱 내부에서 만들어 끝나면 폴더로 옮깁니다.
- 시험: `OMNIMSX_TOUR=record` (`scripts/record_tour.gd`)가 테두리를 번쩍이며 같은 순간에 소리를 내고, `scripts/check-recording.py <videos 폴더>`가 영상에서 둘의 시각을 비교합니다 (ffmpeg 필요). Android 인코더는 CI의 에뮬레이터에서 `scripts/record-on-emulator.sh`가 같은 시험을 합니다.

### 화면 크기와 배치

기기 이름이 아니라 남는 자리로 정합니다 (`scripts/game.gd`의 `pick_shape`). 폴더블을 접고 펴거나 화면을 나누면 게임 중에도 바로 다시 정합니다.

- `side`: 그림이 가운데, 패드와 버튼이 양옆 (가로로 든 휴대폰, 16:10 태블릿). `stack`: 그림, 키, 패드가 위에서 아래로 (세로). `wide`: 그림 아래 양 끝에 패드와 버튼, 그 사이에 F1~F5와 키보드 버튼 (아이패드 가로, 펼친 폴더블). `fit`: "세로에 꽉 차게"를 고른 가로 화면. `full`: 컴퓨터, 또는 게임패드로 할 때.
- `fit` 말고는 버튼이 그림이나 키를 덮지 않습니다. 버튼은 큰 화면에서도 엄지 크기(`TouchPad.UNIT_MOST`)까지만 커지고, 자리가 모자라면 버튼을 조금, 그다음 그림을 조금 줄입니다.
- 게임 메뉴는 폭 760까지, 첫 화면은 내용 높이만큼입니다. 런처는 860보다 넓은 터치 화면에서 긴 목록을 두 줄로 놓습니다.
- 카메라 구멍과 홈 막대 자리는 `Omni.safe()`. `OMNIMSX_SAFE=<왼쪽,위,오른쪽,아래>`로 흉내 냅니다.
- 시험: `OMNIMSX_TOUR=layout OMNIMSX_TOUCH=1 OMNIMSX_UI_SCALE=1` (`scripts/layout_tour.gd`). 기기별 크기 목록도 거기 있습니다.

### 긴 목록의 글자 색인

`scripts/az_index.gd`. 이름순 목록이 20줄 이상이면 목록 왼쪽에 `#` `0` `A`~`Z` `ㄱ`~`ㅎ` `あ` 중 목록에 있는 글자만 세로로 놓습니다. 누르면 그 글자로 가고, 누른 채 밀면 훑습니다. 맨 위 화살표는 페이지 처음입니다.

- 페이지의 `build`에서 `AzIndex.fill(body, 항목들, 이름, 줄)`을 부르면 정렬, 글자 줄, 색인까지 됩니다. 20줄보다 짧으면 원래 순서 그대로이고 색인도 없습니다.
- 쓰는 곳: 라이브러리(최근에 한 게임 5개는 맨 위에도), 숨긴 게임, 기종, 확장, 매퍼, 미디어 파일. 게임 중 메뉴도 같습니다.
- 자리가 좁으면 글자 몇 개를 점으로 줄이지만 모든 글자를 고를 수 있습니다. 게임패드는 좌우로 글자를 건너뜁니다.

### 버튼 배정과 터보

누르는 것(화면 버튼 `t:`, 화면 키 `s:`, 게임패드 `p:`, 키보드 `k:`)은 모두 `scripts/controls.gd`를 거쳐 MSX 조이스틱 버튼(`j:`)이나 MSX 키(`k:`)가 됩니다. 코어에 직접 `set_pad`나 `key_event`를 부르지 않습니다.

- 배정은 `settings.json`의 `buttons`, 게임이 따로 쓰면 게임 기록의 `buttons`. 터보(`turbo`)와 포트 1에 꽂은 것(`joyport`)은 늘 게임 기록에 있습니다.
- 터보는 확장(`MsxCore.set_turbo`)이 MSX 프레임을 세어 누르고 뗍니다. 화면이 끊겨도 주기가 같습니다.
- 버튼을 끄는 동작과 오인식 기준은 `scripts/flick.gd`에 있습니다: 위 = 배정, 아래 = 터보 켜기·끄기, 좌우 = 터보 주기.
- 메가드라이브 패드는 코어의 포트 장치 0x201(JoyMega)입니다.

## 빌드

```
# 1. 코어 (포크 master 체크아웃 경로를 넘김; android는 ANDROID_NDK_ROOT 필요)
godot/scripts/build-core.sh linux ../openMSX-maxiwamoto
godot/scripts/build-core.sh windows ../openMSX-maxiwamoto   # Linux에서 MinGW-w64(posix)로 교차 빌드
godot/scripts/build-core.sh android ../openMSX-maxiwamoto
# 2. 확장 (scons, godot-cpp 4.5; android는 ANDROID_HOME + NDK 27.2.12479018)
godot/scripts/build-extension.sh linux template_debug
godot/scripts/build-extension.sh windows template_release
godot/scripts/build-extension.sh android template_release
# 3. 실행 (Linux)
godot --path godot/app
# 4. 데스크톱 패키지 (export 템플릿 필요): 실행 파일 옆에 코어가 함께 놓임
godot --headless --path godot/app --export-release Linux ../build/linux/omnimsx.x86_64
godot --headless --path godot/app --export-release Windows ../build/windows/OmniMSX.exe
godot/scripts/build-appimage.sh   # build/linux를 파일 하나로: build/OmniMSX-<버전>-x86_64.AppImage (squashfs-tools 필요)
# 5. Android APK: 플러그인 AAR과 Gradle 빌드 템플릿 준비 후 내보내기
godot/scripts/prepare-android-build.sh (공용 디버그 키: GODOT_ANDROID_KEYSTORE_RELEASE_PATH/_USER/_PASSWORD)
godot --headless --path godot/app --export-release Android ../build/omnimsx-godot.apk
```

### iOS

Mac과 Xcode 16.4가 필요합니다. Mac이 없으면 `.github/workflows/godot-ios.yml`이 GitHub의 Mac에서 다 합니다: 시뮬레이터에서 앱을 돌려 스크린샷을 남기고(`godot-ios-simulator-run`), 서명 없는 IPA(`omnimsx-godot-…-ios-unsigned`)를 만듭니다. Apple 계정은 쓰지 않습니다.

```
godot/scripts/build-core.sh ios-simulator ../openMSX-maxiwamoto        # 실기는 ios
godot/scripts/build-extension.sh ios-simulator template_release        # 실기는 ios
godot --headless --path godot/app --export-release iOS ../build/ios/OmniMSX.ipa   # Xcode 프로젝트
# 그다음 xcodebuild(명령은 워크플로에), 시뮬레이터에서는:
godot/scripts/run-ios-simulator.sh <OmniMSX.app> shots
```

- 시뮬레이터용은 x86_64입니다. Godot 4.5의 시뮬레이터 라이브러리가 그것뿐입니다. 두 종류 모두 `app/bin/ios/`에 놓이므로 한 번에 하나만 빌드합니다.
- 코어와 확장은 앱 안에 프레임워크로 들어갑니다. iOS 16.3 이상이 필요합니다.
- 사용자 폴더는 앱의 Documents이고 파일 앱에 "OmniMSX"로 보입니다. 앱 기록은 보이지 않는 Library/Application Support/OmniMSX에 있습니다.
- 아직 없는 것: 서명, 앱 안의 파일 고르기, "열기"와 공유로 받기.

APK 패키지 이름은 `io.github.muhanpong.omnimsx.godot`라서 예전 Tauri 앱 옆에 따로 설치됩니다.

CI: `.github/workflows/godot.yml`이 세 코어(Linux, Windows, Android)를 빌드하고, Linux에서 부팅, 키 입력, 명령 통로, 상태 저장을 확인한 뒤 스크린샷을 남기고, Linux AppImage, Linux·Windows 묶음과 APK를 만듭니다. 저장소 secret `OMNIMSX_DEBUG_KEYSTORE_B64`(공용 디버그 키의 base64)가 있으면 그 키로 서명하고, 없으면 일회용 키로 서명합니다.

## 폴더

Tauri 앱과 같은 나눔입니다.

| 무엇 | 어디 |
| --- | --- |
| 사용자 폴더 (`OPENMSX_HOME`) | 데스크톱 `Documents/OmniMSX`, Android 앱 폴더 `home/` (시험: `OMNIMSX_HOME`) |
| openMSX 설정 (`OPENMSX_USER_DATA`) | 앱 데이터 `openmsx/` (`settings.xml`의 `__filepool`이 사용자 폴더의 `share/systemroms`, `share/software`를 가리킴) |
| OmniMSX 기록 | 앱 데이터 `ui/` (게임별 `ui/game/<게임>.json`, `settings.json`, `sysrom-cache.json`, 불러온 메뉴 구성 `menu.json`) |
| 코어의 share | 앱 데이터 `system/openmsx/share` (코어가 스스로 씀) |

코어는 `OMNIMSX_OPENMSX_HOME`, `OMNIMSX_OPENMSX_USER_DATA` 환경 변수로 두 폴더를 받습니다. 빠른 저장은 `OPENMSX_HOME/savestates/<게임>_quick`, 나갈 때 자동 저장은 `<게임>_auto`입니다.

## 화면

- 런처: 라이브러리 → 게임 (이어 하기/시작, 기종, 확장, 파일) → 기종, 확장 고르기. 관련 메뉴는 페이지 아래 한 줄, 뒤로 가기는 페이지 스택.
- Android 첫 시작: "폴더 만들고 연결"이 `Documents/OmniMSX`를 만들고 (Android 10부터 권한 없이 됨) 폴더 선택 창을 그 안에서 엽니다. 남는 것은 "이 폴더 사용"과 "허용"뿐입니다. 시험: 에뮬레이터에서 `godot/scripts/link-on-emulator.py`.
- 시스템 ROM이 하나도 없으면 라이브러리 맨 위에 "시스템 ROM 압축 파일 열기" 카드가 나옵니다 ("나중에"로 치울 수 있음). 시스템 ROM 페이지에도 여는 버튼이 있습니다. 정리는 작업 스레드에서 합니다 (`Omni.receive_later`). 스레드 작업은 꼭 `Omni.work`로 (회수하지 않으면 앱을 닫을 때 죽음). 시험: `OMNIMSX_TOUR=sysrom` (`scripts/sysrom_tour.gd`, 실제 zip은 `OMNIMSX_SYSROM_ZIP`).
- 창에 파일을 끌어다 놓으면 분류됩니다: 아는 시스템 ROM과 BIOS 묶음 zip → `share/systemroms`, 게임 → `share/software/roms|disks|tapes`, 게임 zip → `share/software/<zip 이름>/`. 같은 내용은 건너뛰고, 같은 이름은 `이름-2.ext`.
- 게임 중: 오른쪽 아래 버튼이나 F10 → 하단 시트. 위는 할 일(계속하기, 빠른 저장, 불러오기, 리셋, 화면 돌리기, 녹화, 나가기), 아래는 갈 곳과 그 지금 값(미디어, 저장 목록, 화면, 소리, 조작, 기계, 녹화 영상, 고급). 같은 폭의 칸(`scripts/cells.gd`)이라 보통 크기의 폰에서는 스크롤 없이 다 보입니다. 소리는 음량과 음소거, 기계는 기종과 확장, 고급은 openMSX 설정과 성능·슬롯·진단 기록입니다. 기종 목록(`scripts/machine_list.gd`)은 자주 쓰는 기종과 세대별로 나뉘고 런처와 같이 씁니다. 화면 효과는 선명, 부드럽게, 스캔라인.
- 디스크·테이프·하드디스크 (`scripts/media.gd`, `game_media.gd`): 게임 페이지와 게임 중 미디어 메뉴에서 넣고, 게임마다 기억합니다. 빈 디스크(720KB, 360KB)와 하드디스크(32MB, 96MB)는 포맷된 채로 `share/software/my-media`에 만듭니다. 테이프는 게임 중에 녹음을 시작하면 만들어집니다. 3MB 이상의 `.dsk`/`.img`와 `.hdd`, `.sdc`는 하드디스크로 보고 `share/software/harddisks`에 둡니다.
- 하드디스크는 IDE 카트리지(Sunrise IDE Nextor, 없으면 Sunrise IDE)를 자동으로 끼워 연결하고, 바꿀 때 기계를 껐다 켭니다. 하드디스크보다 오래된 저장 상태를 불러오면 코어가 하드디스크를 읽기만 되게 잠그고, 게임을 처음부터 켜야 풀립니다. C-BIOS는 카트리지만 켜므로 디스크·테이프·하드디스크에는 실제 기종 ROM이 필요합니다.
- 저장 상태: openMSX는 상태를 불러올 때 기계를 새로 만들고, VDP 출력(`videosource`)과 소리 칩 설정은 파일에 넣지 않습니다. 그래서 `game.gd`의 `cmd()`가 `savestate` 때 VDP 출력을 게임 기록의 `state_sources`에 적고, `loadstate` 때 VDP 출력과 고급 설정을 다시 줍니다. 상태를 저장하거나 불러올 때는 `core.command()`가 아니라 `cmd()`를 씁니다.
- 메뉴 구성 (`data/menu.json`, `scripts/menu.gd`, `scripts/menu_items.gd`, `scripts/menu_layout.gd`): 메뉴의 자리, 순서, 이름, 묶음은 모두 `data/menu.json`에 있고 앱이 그대로 그립니다. 사용자는 정보 › 메뉴 구성에서 이것만 파일(`menu/`)로 저장하고 불러옵니다. 바꾸기 전에 [docs/MENU.md](docs/MENU.md)와 지도 [docs/menu-map.md](docs/menu-map.md)를 보세요. 시험: `OMNIMSX_TOUR=map` (`scripts/map_tour.gd`).
- 고급 설정 (`scripts/advanced.gd`): 게임 중 메뉴의 "고급"과 라이브러리 › 기본 설정에서 openMSX 자체 설정을 바꿉니다. 목록, 종류, 범위는 도는 코어에서 그대로 읽고(소리 칩과 확장의 설정 포함), 한글 이름·설명과 런처용 사본은 `data/openmsx_settings.json`, 어느 화면에 있는지는 `data/menu.json`에 있습니다. 이 파일은 `scripts/mk_settings_data.py`가 `OMNIMSX_TOUR=advanced`의 `openmsx-settings.json`으로 만들며, openMSX를 올린 뒤 다시 돌리면 이름이 없는 새 설정을 알려 줍니다. 바꾼 값은 `settings.json`의 `openmsx`에 두고 게임 시작, 상태 불러오기, 확장 끼우기 때마다 코어에 다시 줍니다. 이 앱에서 효과가 없거나 다른 메뉴가 맡은 설정은 "앱이 맡은 설정"에 이유와 함께 보입니다. `speed`는 앱이 프레임을 그만큼 더 돌려서 적용합니다 (10~400%).
- 슬롯 맞바꾸기 (`scripts/slot_drag.gd`, `GameMedia.swap`): 메뉴 › 미디어에서 줄 왼쪽의 점 손잡이를 끌어 다른 줄에 놓으면 두 카트리지 슬롯(확장 포함)이나 두 디스크 드라이브의 내용이 서로 바뀝니다. 마우스는 줄 어디를 잡아도 되고, 길게 누르면 나오는 버튼으로도 됩니다. 카트리지는 기계를 리셋하며, 바꾸기 전 상태를 `<게임>_undo`에 저장해 되돌릴 수 있습니다. 자리는 게임 기록의 `slots`에 남아 다음 시작 때 그대로 맞춥니다. 디스크는 리셋하지 않고, 드라이브가 도는 중이면 끝난 뒤에 바꿉니다.
- 슬롯에 확장 바로 끼우기 (`GameMedia.plug`): 메뉴 › 미디어의 카트리지 줄을 길게 누르거나 오른쪽 버튼으로 누르면 "SCC+", "다른 확장"이 나옵니다. 데스크톱의 그림 아래 카트리지 버튼도 같습니다. 그 슬롯에 있던 것을 빼고 끼운 뒤 리셋하며, 되돌릴 수 있습니다. 같은 확장을 여러 슬롯에 끼울 수 있습니다 (openMSX는 두 번째를 `scc+ (1)`이라 부르고, 게임 기록의 `slots`에는 `scc+#2`로 남습니다). 슬롯에서 넣고 뺀 확장은 기록의 `exts`에도 반영됩니다. 오른쪽 버튼으로 나온 줄(`Hold`)은 다음 클릭까지 남습니다.
- 매퍼는 슬롯마다 (메뉴 › 미디어 › 카트리지 A, B …): 게임의 롬은 기록의 `romtype`, 옆 슬롯에 꽂은 다른 롬은 `romtypes`에 파일별로 남습니다.
- 옆 슬롯에 꽂은 롬: 게임을 켠 파일의 기록에 남아(`beside`) 처음부터 시작할 때도 꽂힙니다. 슬롯이 모자라면 확장기를 함께 끼웁니다. 게임 자신의 카트리지를 뺀 동안에는 기록하지 않습니다.
- 저장 상태의 디스크 (`scripts/state_media.gd`): openMSX의 상태에는 이미지 이름만 있어서, 앱이 디스크와 하드디스크의 내용을 `<상태>.media.json`과 `savestates/media/`(256KB 조각, 압축, 같은 조각은 한 번만)에 함께 저장하고 불러오기 직전에 이미지에 되돌려 씁니다. 바뀌지 않은 이미지는 다시 읽지 않습니다. 되돌리며 덮은 내용은 이미지마다 3개까지 남고, 드라이브 화면에서 되살립니다. 128MB보다 큰 이미지는 담지 않습니다(예전처럼 상태보다 새것이면 쓰기 금지). 시험: `OMNIMSX_TOUR=saves` (`scripts/saves_tour.gd`), 드라이브 부분은 시스템 ROM이 있을 때만.
- 라이브러리의 항목 (`DiskNames.games`, `Omni.give_keys`): 카트리지와 하드디스크는 이름이 아무리 비슷해도 파일마다 한 항목이고, 여러 장짜리 디스크와 테이프만 묶습니다. 기록과 저장 상태의 이름(키)은 40자라 여러 파일이 같은 키를 원할 수 있어, 어느 파일의 키인지 `ui/keys.json`에 적고 나중 파일은 해시가 붙은 키를 씁니다. 0.4.40까지 한 항목이던 것은 처음 읽을 때 나누며, 저장 상태는 안에 적힌 ROM의 sha1을 보고 제 항목으로 옮깁니다. 묶인 것은 게임 페이지의 "파일 나누기"와 "다시 묶기"로 바꿉니다 (`settings.json`의 `apart`). 시험: `OMNIMSX_TOUR=group` (`scripts/group_tour.gd`).
- 시험: `OMNIMSX_TOUR=swap` (`scripts/swap_tour.gd`). 디스크와 하드디스크 부분은 NMS 8255와 Sunrise IDE의 시스템 ROM이 있을 때만 돕니다.
- 화면 크기 (`scripts/picture.gd`, 메뉴 › 화면): 코어는 테두리까지 320×240점을 모두 보내고, 앱이 보여 줄 부분과 크기를 정합니다. **화면 크기**는 TV 비율(보여 주는 부분과 상관없이 늘 4:3 상자, 기본) 또는 정수배(모든 점이 같은 픽셀 수의 정사각형). **테두리**는 모두 320×240, 보통 284×240(기본, openMSX의 기본 폭), 없이 256×212, 배율에 맞춰(정수배에서만: 256×212가 다 보이는 가장 큰 배율에 남는 만큼 테두리). `settings.json`의 `picture_size`, `picture_border`. 배율은 앱 단위가 아니라 화면의 실제 픽셀로 계산합니다. openMSX의 `horizontal_stretch`는 두 번 잘리지 않게 앱이 320으로 두고, 0.4.25에서 고른 값은 테두리로 옮깁니다. 512점 화면은 짝수 배에서만 점이 고르고, V9990 그림은 openMSX가 한 점 왼쪽 위에 그려서 "없이"에서 왼쪽과 위 한 점이 잘립니다. 스캔라인은 MSX의 240줄에 맞춥니다.
- 가로 화면 (메뉴 › 화면, 터치 화면에서만): "액자 안에"(기본) 또는 "세로에 꽉 차게". 꽉 차게는 그림이 화면 높이를 모두 쓰고, 패드와 버튼은 양옆으로 붙고, 조그는 왼쪽 위의 작은 띠가 됩니다 (양 끝 5초 버튼 없음). 화면이 2:1보다 짧으면 반투명한 버튼이 그림 가장자리에 겹칩니다. `settings.json`의 `landscape`: frame, fit.
- 시험: `OMNIMSX_SHOT=<폴더>`를 주고 실행하면 `scripts/tour.gd`가 화면을 돌며 스크린샷을 남기고 끝납니다 (`OMNIMSX_TOUR_DROP`, `OMNIMSX_TOUR_MACHINE`, `OMNIMSX_TYPE`). `OMNIMSX_TOUR=media`는 `scripts/media_tour.gd`로 디스크·테이프·하드디스크 저장과 읽기를 확인합니다 (시스템 ROM 필요, CI에서는 안 돎). `OMNIMSX_TOUR=advanced`는 `scripts/advanced_tour.gd`로 고급 설정을 확인합니다. `OMNIMSX_TOUR=state`는 `scripts/state_tour.gd`로 저장 상태와 함께 돌아와야 하는 선택(VDP 출력, 소리 칩 설정)을 확인합니다. `OMNIMSX_TOUR=picture`는 `scripts/picture_tour.gd`로 화면 크기를 여러 해상도에서 재고, 화면을 코어 그림과 점마다 비교합니다. `data/machines.json`의 단자 정보와 `content/blank.json`은 `scripts/mk_media_data.py`가 만듭니다.


## 데스크톱

0.4.34부터 데스크톱도 이 앱입니다 (예전 Tauri 앱은 openMSX를 다른 창으로 띄웠습니다). 데스크톱에만 있는 것은 `Desktop.on()`일 때만 켜집니다.

- 창 (`scripts/desktop.gd`): 크기와 자리를 기억하고, 게임 중에는 제목줄을 숨깁니다 (Alt+끌기로 옮기고, 가장자리로 크기를 바꿈: 끌 수 있는 폭은 `EDGE`, 마우스를 움직이는 동안 창 테두리를 얇게 그림. 버튼 줄의 빈 곳을 두 번 누르면 화면을 가득 채우거나 되돌림. Windows에서는 최대화한 창에서 게임을 켜도 같은 크기의 보통 창이 되어 끌 수 있음: `fill()`). 메뉴 › 화면에서 1.5~4배와 전체 화면을 고릅니다. 가만히 두면 포인터와 메뉴 버튼이 사라집니다. `settings.json`의 `window`, `titlebar`, `ui_size`.
- 키 (목록은 `Desktop.KEYS`, 앱에서는 정보와 게임 메뉴의 "단축키"): openMSX의 기본 키를 따릅니다. Pause 일시정지, F9 빨리감기(4배), PageUp·PageDown 1초씩 되감기·앞으로, F12 음소거, PrtSc 스크린샷, Shift+F10 녹화, F11·Alt+Enter 전체 화면, Alt+F8·Alt+F7 저장·불러오기. 앱이 더한 것은 F6·Shift+F6 저장·불러오기, Shift+F9 일시정지, Shift+F12 스크린샷, F10 메뉴(openMSX는 콘솔), Esc 메뉴 안에서 뒤로. 모두 MSX가 쓰지 않는 키입니다.
- 저장: 2분마다 자동 저장, 메뉴의 "저장 목록"(`scripts/saved_states.gd`)에 여러 개 (`<게임>_1`, `_2`, …). 불러오기 직전 상태는 `_undo`.
- MSX 마우스: 메뉴 › 조작에서 포트 1에 꽂습니다. 게임 화면을 누르면 포인터가 MSX로 들어가고 F10으로 나옵니다. 코어에 한 단계를 주면 MSX에서는 두 점을 움직입니다 (`MOUSE_PER_DOT`).
- 기존 openMSX 폴더 (`scripts/openmsx_home.gd`, 정보 › 기존 openMSX 폴더): 시스템 ROM과 게임을 있는 자리에서 읽거나 복사합니다. 그 폴더에는 쓰지 않습니다.
- 디스크의 사본: 사용자 폴더 밖의 디스크는 `persistent/disks/`의 사본으로 켭니다. 예전 앱이 사용자 폴더의 디스크를 사본으로 돌리며 저장한 것도 그대로 이어 씁니다 (`Media.live`, `Media.origin`).
- 예전 앱의 기록: 처음 켤 때 한 번, 게임별 확장·롬 종류·기종과 openMSX 폴더 연결을 읽어 옵니다. 이미 있는 값은 바꾸지 않습니다.
- 시험: `OMNIMSX_TOUR=desktop` (`scripts/desktop_tour.gd`). 창 관리자(openbox 등)가 있는 화면에서 돌립니다. `OMNIMSX_TOUR=index` (`scripts/index_tour.gd`)는 긴 목록의 글자 색인.

## Android

- 처음 켜면 "폴더 연결" 화면이 나옵니다. 시스템 폴더 고르기 화면이 Documents/OmniMSX에서 열리고, 고른 폴더 권한을 계속 씁니다. 앱은 이 폴더만 봅니다.
- openMSX는 파일 경로가 필요해서 앱 내부 사본(`home/`)에서 돕니다. 앱을 켤 때 폴더 → 사본으로 새 파일·바뀐 파일만 받고, 게임에서 나오면 저장 상태, SRAM 등을 폴더로 올립니다 (Tauri 앱과 같은 방식).
- 파일 앱에서 게임이나 BIOS 파일을 OmniMSX로 "열기"/공유하면 데스크톱의 끌어다 놓기와 같은 규칙으로 분류해 폴더에 넣습니다.
- 게임 중: 왼쪽 방향 패드, 오른쪽 A/B 버튼 (MSX 조이스틱 1번, 트리거 A/B). 뒤로 가기 = 메뉴, 메뉴 안에서는 한 페이지 뒤로.
- 게임패드(블루투스·USB, 데스크톱도 같음): `scripts/gamepad.gd`. 방향키나 왼쪽 스틱 = 방향, A·X = 트리거 A, B·Y = 트리거 B, START = 메뉴. 모든 패드가 MSX 조이스틱 1번입니다. 패드를 쓰는 동안 화면 패드는 세로에서는 누른 방향과 버튼에 불을 켜 보여 주고, 가로에서는 숨습니다 (메뉴 › 조작: 세로만 표시, 항상 표시, 숨기기). 숨은 화면 패드는 게임 화면을 누르거나 패드 연결이 끊기면 다시 나옵니다.
- 조그 셔틀 (`scripts/jog_shuttle.gd`, 터치 화면): 게임 화면 아래 손잡이를 왼쪽으로 밀면 최근 1분 안에서 되돌리고, 오른쪽으로 밀면 앞으로 갑니다. 가운데 밝은 구간은 조그로, 손을 따라 양쪽 5초까지 움직입니다. 그 바깥은 셔틀로, 잡고 있는 동안 2, 4, 8배로 감깁니다. 지금보다 앞으로 밀면 게임을 빨리 돌립니다. 양 끝 버튼은 5초씩. 되돌릴 수 없을 때도 손잡이는 움직이고 그 이유를 화면에 보여 줍니다. 미는 동안은 `reverse goto -preview`(소리 칩 계산을 건너뛰는 빠른 이동, 화면과 게임 상태는 같음)로 장면을 보여 주고, 손을 떼면 소리까지 정확한 `reverse goto`로 맞춥니다. 지금을 지나 빨리 돌릴 때는 `start_job`이 보이지 않는 프레임을 그리지 않습니다. 실행 기록의 `jog shuttle` 줄에 걸린 시간이 남습니다. 손을 떼면 그 장면에서 이어지고, 아무것도 누르지 않으면 기록된 입력이 다시 나오며, 누르거나 메뉴를 열면 거기서부터 새로 플레이합니다. openMSX의 `reverse`를 `viewonlymode`로 씁니다 (코어가 되돌릴 때마다 조이스틱을 다시 꽂아서, 그러지 않으면 뒤의 기록이 잘립니다). 하드디스크를 연결했거나 테이프에 녹음하는 동안에는 막습니다. 되돌린 시점보다 나중에 쓴 디스크는 openMSX가 읽기 전용으로 잠그므로 다시 넣어 풀고, 디스크 내용은 되돌아가지 않습니다. 메뉴 › 조작에서 숨길 수 있습니다 (`settings.json`의 `jog`). 세로에서 키보드를 펼쳐 자리가 모자라면 막대가 잠시 숨습니다.
- 화면 방향: 회전 버튼(그림 아래에 키가 있으면 메뉴 버튼 옆, 그림 양옆에 버튼이 있으면 오른쪽 위)을 누르면 반대 방향으로 바꾸고 고정합니다. 길게 누르면 가로 고정, 세로 고정, 자동 회전. 메뉴 › 화면과 라이브러리 › 기본 설정에도 있습니다 (`settings.json`의 `orientation`: auto, landscape, portrait). 고정은 게임 중에만 걸리고, 런처는 휴대폰을 따라갑니다.
- 메뉴도 게임패드로 (`scripts/pad_nav.gd`, 런처와 게임 중 메뉴): 방향 = 항목 이동 (글자 색인이 있는 목록에서 좌우 = 앞뒤 글자), A = 선택, B·LB = 뒤로, RB = 관련 메뉴, X = 누른 채 밀기 줄, LT/RT = 긴 목록 넘기기. 테두리는 게임패드를 쓸 때만 보이고, 화면을 누르면 사라집니다.
- 내보내기는 Gradle 빌드(`gradle_build/use_gradle_build`)입니다. `app/android/`와 플러그인 AAR은 저장소에 넣지 않고 `scripts/prepare-android-build.sh`가 만듭니다.
