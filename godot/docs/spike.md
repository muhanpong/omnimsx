# Godot 호스트 스파이크 (버리는 코드)

> 2026-12-14의 기록입니다. 이 실험 뒤에 앱을 Godot으로 옮겼고, 지금 앱의 구조와 빌드는 [../README.md](../README.md)에 있습니다. 아래의 경로와 명령은 그때의 것이라 지금과 다릅니다.

openMSX를 Tauri 대신 Godot 4.5 안에서 돌릴 수 있는지 확인한 실험입니다. 제품 코드가 아니며 앱 빌드에 쓰이지 않습니다.

## 구성

- 코어: [WizzardSK/openmsx-libretro](https://github.com/WizzardSK/openmsx-libretro) `libretro` 브랜치 (upstream openMSX + libretro 프런트엔드)의 `openmsx_libretro.so`, Video Output = Software.
- 호스트: GDExtension `MsxCore` 노드 (`src/msx_core.cpp`, 약 260줄). 코어를 dlopen하는 최소 libretro 프런트엔드입니다.
  - 화면: XRGB8888 프레임 → `ImageTexture` (매 프레임 갱신)
  - 소리: `AudioStreamGenerator`로 push (클라우드에 사운드 장치가 없어 귀로는 확인 못 함)
  - 키보드: Godot 키 → RETROK → 코어 키보드 콜백
  - 상태 저장/불러오기: `retro_serialize` / `retro_unserialize`
- 메뉴: `project/main.gd`. 게임 위에 Godot가 직접 그리는 하단 시트(일시정지, 상태 저장, 불러오기, 리셋, 관련 메뉴 줄). 드롭다운이나 떠 있는 창은 쓰지 않습니다.
- `mkrom.py`: 시험용 16KB 카트리지. 배너를 찍고 키 입력을 그대로 화면에 되돌려 줍니다 (C-BIOS로 부팅).

## 결과 (Linux x86_64, Xvfb + Mesa llvmpipe, 2026-12-14)

- 부팅, 화면, 키 입력, 상태 저장(768KB) 후 불러오기까지 모두 동작했습니다. 스크린샷은 `shots/`에 있습니다.
- `retro_run` 평균 0.91 ms/프레임 (소프트웨어 출력, 300프레임 평균).
- libretro 브랜치가 upstream openMSX 코어에서 건드리는 범위: `src/libretro` 바깥 28개 파일, +454/−94줄. 프런트엔드(`src/libretro`)는 약 2,100줄입니다.
- 우리 포크 master(4a7abd2)에 libretro 브랜치를 시험 병합하면 충돌은 3곳입니다: `README.md`, `build/libraries.py`, `src/utils/SerialPort.cc`.

## 빌드 (참고)

```
# 코어 (openmsx-libretro 체크아웃에서)
export LIBRETRO=true
make 3rdparty OPENMSX_TARGET_CPU=x86_64 OPENMSX_TARGET_OS=linux OPENMSX_FLAVOUR=opt
make OPENMSX_TARGET_CPU=x86_64 OPENMSX_TARGET_OS=linux OPENMSX_FLAVOUR=opt 3RDPARTY_FLAG=true
# 확장 (godot-cpp 4.5 브랜치가 ../godot-cpp 또는 $GODOT_CPP에 있어야 합니다)
scons platform=linux target=template_debug
# 실행
OMNIMSX_CORE=/path/openmsx_libretro.so OMNIMSX_CONTENT=hello.rom godot --path project
```

클라우드 환경 우회: pkg-config는 시스템 pkgconf 래퍼로 대체, 서드파티 tarball은 GitHub, SourceForge, Ubuntu 아카이브에서 받았습니다 (theora는 Debian dfsg 판이라 doc 폴더 빌드를 건너뜀).
