# 릴리스 만들기

1. 버전을 올립니다: `godot/app/project.godot`의 `config/version`, `godot/app/export_presets.cfg`의 Android `version/name`·`version/code`, Windows `file_version`·`product_version`, iOS `short_version`·`version`.
2. 릴리스 노트를 씁니다: `docs/releases/<버전>.md`와 `docs/releases/<버전>-ios.md`. `@CORE@`, `@CORE12@`(openMSX 커밋)와 `@SUMS@`(SHA-256)는 워크플로가 채웁니다.
3. `main`에 합친 뒤 GitHub의 **Actions › Release › Run workflow**를 누릅니다. [release.yml](../.github/workflows/release.yml)이 한 시간쯤 걸려 모두 빌드하고, 확인한 다음 바로 **게시**합니다.
   - `v<버전>`: Android APK, Linux AppImage, Windows zip
   - `v<버전>-ios`: 서명 없는 IPA, pre-release
   - 둘 다 빌드에 쓴 openMSX 소스를 함께 담습니다 (GPL).

## 서명 키 (처음 한 번)

저장소의 **Settings › Secrets and variables › Actions**에 `OMNIMSX_DEBUG_KEYSTORE_B64`라는 이름으로 공용 키 파일(`omnimsx-debug.keystore`)의 base64를 넣습니다. 없거나 다른 키면 워크플로가 시작하자마자 멈춥니다. 키가 다르면 쓰던 앱 위에 업데이트되지 않기 때문입니다. 키 파일은 저장소에 올리지 않습니다.

시스템 ROM이나 게임은 릴리스에 넣지 않습니다. 앱에는 C-BIOS만 들어 있습니다.
