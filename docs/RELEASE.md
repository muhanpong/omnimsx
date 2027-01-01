# 릴리스 만들기

1. `godot/app/project.godot`의 `config/version`, `godot/app/export_presets.cfg`의 버전(Android `version/name`·`version/code`, Windows `file_version`·`product_version`, iOS `short_version`·`version`)을 올려 `main`에 합칩니다.
2. 그 커밋에 `vX.Y.Z` 태그를 올립니다. [release.yml](../.github/workflows/release.yml)이 포크 `master`의 한 커밋으로 모든 플랫폼을 빌드해 **초안** 릴리스 두 개를 만듭니다.
   - `vX.Y.Z`: Android APK, Linux AppImage, Windows zip
   - `vX.Y.Z-ios`: 서명 없는 IPA, pre-release
   - 둘 다 빌드에 쓴 openMSX 소스(`openMSX-source-<커밋>.tar.gz`)를 함께 담습니다 (GPL).
3. APK를 공용 키로 다시 서명해 초안의 파일을 바꿉니다. 저장소 secret `OMNIMSX_DEBUG_KEYSTORE_B64`가 있으면 CI가 그 키로 서명하므로 건너뜁니다. 키는 저장소에 넣지 않습니다. 키가 다르면 쓰던 앱 위에 업데이트되지 않습니다.
   ```
   apksigner sign --ks omnimsx-debug.keystore --ks-key-alias androiddebugkey --ks-pass pass:android OmniMSX-X.Y.Z-android-arm64.apk
   apksigner verify --print-certs OmniMSX-X.Y.Z-android-arm64.apk
   ```
4. 파일을 받아 실행해 보고, iOS 초안에서 `DELETE-simulator-shots.zip`(시뮬레이터 화면, 확인용)을 지웁니다.
5. 릴리스 노트를 쓰고, `vX.Y.Z-ios`, `vX.Y.Z` 순서로 게시합니다 (나중 것이 "Latest"가 됩니다).

시스템 ROM이나 게임은 릴리스에 넣지 않습니다. 앱에는 C-BIOS만 들어 있습니다.
