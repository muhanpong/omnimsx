# 메뉴 지도

`app/data/menu.json`에서 `scripts/mk_menu_map.py`로 만듭니다. 직접 고치지 마세요. 규칙은 [MENU.md](MENU.md)에 있습니다.

"원래 openMSX에서"는 openMSX 자체 메뉴의 자리입니다. `|` 뒤는 다르게 둔 이유입니다.

## 게임 메뉴 (`game`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 계속하기 | `game.resume` | 앱에만 있음: 메뉴를 여는 동안 게임이 멈춤 (openMSX는 Machine › Pause) |
|  | 빠른 저장 | `game.save` | Save state › Quick save state |
|  | 불러오기 | `game.load` | Save state › Quick load state |
|  | 리셋 | `game.reset` | Machine › Reset |
|  | VDP 출력 | `game.vdp` | Settings › Video › Video source \| 자주 바꾸는 것이라 첫 화면에도 둠 |
|  | 화면 돌리기 | `game.rotate` | 앱에만 있음: 휴대폰 화면 방향 |
|  | 5초 전으로 | `game.back5` | Save state › Reverse bar \| 떠 있는 막대 대신 버튼 |
|  | 빨리감기 | `game.fast` | Settings › Speed › Fast forward \| 자주 쓰는 것이라 첫 화면에 둠 |
|  | 스크린샷 | `game.screenshot` | Tools › Capture › Screenshot |
|  | 녹화 | `game.record` | Tools › Capture › Record audio/video |
|  | 나가기 | `game.exit` | 창 닫기 |
|  | 미디어 | `page:media` | Media |
|  | 저장 목록 | `page:states` | Save state |
|  | 화면 | `page:screen` | Settings › Video |
|  | 소리 | `page:sound` | Settings › Sound |
|  | 조작 | `page:controls` | Settings › Input |
|  | 기계 | `page:machine` | Machine |
|  | 녹화 영상 | `page:videos` | 앱에만 있음: 녹화한 파일 보기 |
|  | 고급 | `page:advanced` | Settings › Advanced |
|  | 단축키 | `page:keys` | Settings › Misc › Configure shortcuts |

## 미디어 (`media`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 디스크 바꾸기 (드라이브 A) | `media.disks` | 앱에만 있음: 여러 장짜리 게임의 다음 디스크 |
|  |  | `media.slots` | Media › Cartridge, Disk, Tape Deck, Hard disk |
|  |  | `media.no-drive` | 앱에만 있음: 막힌 이유와 해결 버튼 |
|  | 하드디스크: 없음 | `page:add-hdd` | Media › Hard disk |

## 저장 목록 (`states`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 새로 저장 | `states.new` | Save state › Save state |
|  | 플레이 기록 | `page:set-replay` | Save state › Save replay, Reverse/replay settings |
| 저장한 상태 |  | `states.list` | Save state › Load state |

## 플레이 기록 (`set-replay`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `advanced.replay-idle` | 앱에만 있음: 막힌 이유와 해결 버튼 |
|  | 플레이 자동 기록 | `setting:auto_save_replay` | Save state › Reverse/replay settings |
|  | 기록 파일 이름 | `setting:auto_save_replay_filename` | Save state › Reverse/replay settings |
|  | 기록 간격 | `setting:auto_save_replay_interval` | Save state › Reverse/replay settings |

## 화면 (`screen`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | VDP 출력 | `screen.source` | Settings › Video › Video source |
|  | 게임 창 | `screen.window` | Settings › Video › Scale factor, Fullscreen |
|  | 그림 아래 버튼 줄 | `screen.strip` | 앱에만 있음: 그림 아래 버튼 줄 |
|  | 게임 중 창 제목줄 | `screen.titlebar` | 앱에만 있음: 창 제목줄 |
|  | 가로 화면 | `screen.landscape` | 앱에만 있음: 휴대폰 가로 화면 |
|  | 화면 크기 | `screen.size` | Settings › Video › Horizontal stretch |
|  | 테두리 | `screen.border` | Settings › Video › Horizontal stretch |
|  | 가로 화면 | `screen.landscape` | 앱에만 있음: 휴대폰 가로 화면 |
|  | 화면 효과 | `screen.effect` | Settings › Video › Scaler, Scanline, Blur |
|  | 게임 화면 방향 | `orientation` | 앱에만 있음: 휴대폰 화면 방향 |

## 소리 (`sound`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 음량 | `sound.volume` | Settings › Sound › Master volume |
|  | 음소거 | `sound.mute` | Settings › Sound › Mute |
|  | 출력 장치 | `page:sound-device` | Settings › Sound › Sound driver |
|  | 소리가 안 날 때 | `page:sound-check` | 앱에만 있음: 휴대폰에서 소리가 안 날 때 |

## 출력 장치 (`sound-device`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `sound.devices` | Settings › Sound › Sound driver |

## 소리가 안 날 때 (`sound-check`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `sound.check` | 앱에만 있음: 휴대폰에서 소리가 안 날 때 |

## 소리 칩 (`sound-chips`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `chips.list` | Settings › Sound › Sound chip settings |

## 조작 (`controls`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 왼쪽 패드 | `controls.pad` | 앱에만 있음: 화면 패드 |
|  | 조이스틱 포트 1에 꽂을 것 | `controls.port` | Connectors |
| 버튼 배정과 터보 | 버튼 배정 | `page:buttons` | Settings › Input › Configure MSX joysticks |
| 버튼 배정과 터보 | 끌기로 치는 거리 | `controls.flick` | 앱에만 있음: 버튼 끌기 |
| 버튼 배정과 터보 | 조그 셔틀 (되돌리기 · 앞으로) | `controls.jog` | Save state › Reverse/replay settings \| 화면의 조그를 켜고 끄는 것이라 조작에 둠 |
| 버튼 배정과 터보 | 되감기 | `controls.jog` | Save state › Reverse/replay settings \| 화면의 조그를 켜고 끄는 것이라 조작에 둠 |
| 버튼 배정과 터보 | 게임패드 (블루투스 · USB) | `controls.gamepad` | Settings › Input |
| 버튼 배정과 터보 | 게임패드 스틱 데드존 | `controls.gamepad-dead` | Settings › Input › Joystick deadzone |
| 버튼 배정과 터보 | 게임패드를 쓸 때 화면 패드 | `controls.gamepad-view` | 앱에만 있음: 화면 패드 |
| 버튼 배정과 터보 | 세로 화면 몸체 | `controls.body` | 앱에만 있음: 세로 화면 몸체 |

## 버튼 배정 (`buttons`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 이 배정을 쓰는 게임 | `buttons.who` | 앱에만 있음: 게임마다 다른 배정 |
|  | 화면 버튼 | `buttons.screen` | 앱에만 있음: 화면 버튼 |
|  | 게임패드 | `buttons.gamepad` | Settings › Input › Configure MSX joysticks |
|  | 키보드 | `buttons.keyboard` | Settings › Input › Configure MSX joysticks |
|  | 키 바꾸기 | `page:button-press` | Settings › Input › Configure MSX joysticks |
|  | 모두 처음 배정으로 | `buttons.reset` | Settings › Input › Configure MSX joysticks |

## 기계 (`machine`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 기종 | `page:game-machine` | Machine › Select MSX machine |
| 끼운 확장 |  | `machine.extensions` | Media › Extensions \| 슬롯보다 기계 구성으로 찾는 사람이 많아 기계에 둠 |
| 끼운 확장 | 확장 끼우기 | `page:add-extension` | Media › Extensions \| 끼운 확장과 같은 자리 |

## 녹화 영상 (`videos`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `videos.list` | 앱에만 있음: 녹화한 파일 보기 |

## 단축키 (`keys`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `keys.list` | Settings › Misc › Configure shortcuts |

## 고급 (`advanced`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 설정 찾기 (감마, 속도, PSG …) | `advanced.search` | 앱에만 있음: 설정 찾기 |
|  | 바꾼 설정 | `advanced.changed` | 앱에만 있음: 바꾼 설정 모아 보기 |
| openMSX 설정 | 화면 설정 | `page:set-picture` | Settings › Video |
| openMSX 설정 | 소리 설정 | `page:set-sound` | Settings › Sound |
| openMSX 설정 | 소리 칩 | `page:sound-chips` | Settings › Sound › Sound chip settings |
| openMSX 설정 | 속도 | `page:set-speed` | Settings › Speed |
| openMSX 설정 | 입력 | `page:set-input` | Settings › Input |
| openMSX 설정 | 디스크·테이프 | `page:set-media` | Media |
| openMSX 설정 | 플레이 기록 | `page:set-replay` | Save state › Save replay, Reverse/replay settings |
| openMSX 설정 | 기계 호환성 | `page:set-machine` | Settings › Misc |
| openMSX 설정 | 개발자용 | `page:set-dev` | Settings › Advanced |
| openMSX 설정 | 그 밖 | `page:set-other` | Settings › Advanced |
| openMSX 설정 | 앱이 맡은 설정 | `page:managed` | 앱에만 있음: 효과가 없는 설정과 그 이유 |
| openMSX 설정 | 메뉴 구성 | `page:menu-layout` | 앱에만 있음: 이 파일 |
| 상태 보기 | 성능 | `page:performance` | Tools › Show frame rate |
| 상태 보기 | 슬롯 보기 | `page:slots` | Debugger › Slots |
| 상태 보기 | 진단 기록 | `diagnostics` | Tools › Show messages |

## 화면 설정 (`set-picture`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 감마 | `setting:gamma` | Settings › Video › Colors |
|  | 밝기 | `setting:brightness` | Settings › Video › Colors |
|  | 대비 | `setting:contrast` | Settings › Video › Colors |
|  | 모니터 색 | `setting:monitor_type` | Settings › Video › Colors |
|  | 스프라이트 줄 제한 | `setting:limitsprites` | Settings › Video › Advanced |
|  | 스프라이트 숨기기 | `setting:disablesprites` | Settings › Video › Advanced |
|  | 인터레이스 합치기 | `setting:deinterlace` | Settings › Video › Look and feel |
|  | 깜박임 줄이기 | `setting:deflicker` | Settings › Video › Look and feel |
|  | 그리기 정확도 | `setting:accuracy` | Settings › Video › Advanced |
|  | V9990 팔레트 노이즈 | `setting:v9990_palette_snow` | Settings › Advanced |

## 소리 설정 (`set-sound`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 전체 음량 | `setting:master_volume` | Settings › Sound |
|  | 음소거 | `setting:mute` | Settings › Sound |
|  | 소리 변환 방식 | `setting:resampler` | Settings › Sound |
|  | PSG 비브라토 세기 | `setting:PSG_vibrato_percent` | Settings › Advanced |
|  | PSG 비브라토 빠르기 | `setting:PSG_vibrato_frequency` | Settings › Advanced |
|  | PSG 디튠 세기 | `setting:PSG_detune_percent` | Settings › Advanced |
|  | PSG 디튠 빠르기 | `setting:PSG_detune_frequency` | Settings › Advanced |

## 속도 (`set-speed`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 게임 속도 | `setting:speed` | Settings › Speed › Emulation |
|  | Z80 원래 속도로 | `setting:z80_freq_locked` | Settings › Speed › MSX devices |
|  | Z80 클럭 | `setting:z80_freq` | Settings › Speed › MSX devices |
|  | R800 원래 속도로 | `setting:r800_freq_locked` | Settings › Speed › MSX devices |
|  | R800 클럭 | `setting:r800_freq` | Settings › Speed › MSX devices |

## 입력 (`set-input`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 입력 지연 | `setting:inputdelay` | Settings › Advanced |
|  | 키보드 방식 | `setting:kbd_mapping_mode` | Settings › Input |
|  | 연사 (기종 내장) | `setting:renshaturbo` | Settings › Input |

## 디스크·테이프 (`set-media`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 테이프 자동 실행 | `setting:autoruncassettes` | Media › Tape Deck |
|  | CAS 빨리 읽기 | `setting:fast_cas_load_hack_enabled` | Settings › Advanced |
|  | 레이저디스크 자동 실행 | `setting:autorunlaserdisc` | Settings › Advanced |

## 기계 호환성 (`set-machine`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | VDP 명령 속도 | `setting:cmdtiming` | Settings › Video › Advanced |
|  | VDP 고속 명령 (V9968) | `setting:force_hs` | Settings › Advanced |
|  | 너무 빠른 VRAM 접근 | `setting:too_fast_vram_access` | Settings › Video › Advanced |
|  | MSX 시계 | `setting:rtcmode` | Settings › Advanced |
|  | 내장 소프트웨어 스위치 | `setting:firmwareswitch` | Machine |
|  | turbo R 일시정지 | `setting:turborpause` | Settings › Advanced |
|  | COPY 버튼 누름 | `setting:copy_button_pressed` | Settings › Advanced |

## 개발자용 (`set-dev`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 초기화 안 된 메모리 읽기 | `setting:umr_callback` | Settings › Advanced |
|  | DI 상태의 HALT | `setting:di_halt_callback` | Settings › Advanced |
|  | 잘못된 PPI 모드 | `setting:invalid_ppi_mode_callback` | Settings › Advanced |
|  | 잘못된 PSG 포트 방향 | `setting:invalid_psg_directions_callback` | Settings › Advanced |
|  | 너무 빠른 OPLL 쓰기 | `setting:too_fast_opll_access_callback` | Settings › Advanced |
|  | VDP 명령 겹침 | `setting:vdpcmdinprogress_callback` | Settings › Advanced |
|  | 너무 빠른 VRAM 접근 알림 | `setting:VDP.too_fast_vram_access_callback` | Settings › Advanced |
|  | VDP 클럭 방향 | `setting:VDP.dot_clock_direction_callback` | Settings › Advanced |
|  | openMSX 메시지 | `setting:message_callback` | Settings › Advanced |
|  |  | `settings.callbacks` | Settings › Advanced |

## 그 밖 (`set-other`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `settings.rest` | Settings › Advanced |

## 앱이 맡은 설정 (`managed`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `managed.list` | 앱에만 있음: 효과가 없는 설정과 그 이유 |

## 성능 (`performance`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `performance.now` | Tools › Show frame rate |
|  | 소리 계산 (시험) | `performance.sound-thread` | 앱에만 있음: 휴대폰 성능 시험 |

## 슬롯 보기 (`slots`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `slots.map` | Debugger › Slots |

## 메뉴 구성 (`menu-layout`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `layout.now` | 앱에만 있음: 이 파일 |
|  | 기본 메뉴로 돌아가기 | `layout.built-in` | 앱에만 있음: 이 파일 |
|  | 지금 메뉴를 파일로 저장 | `layout.save` | 앱에만 있음: 이 파일 |
|  | 불러오기 | `layout.load` | 앱에만 있음: 이 파일 |

## 라이브러리 (`library`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `library.folder` | 앱에만 있음: Android 폴더 연결 |
|  | 지난번 게임이 비정상 종료됐습니다 | `page:crash` | 앱에만 있음: 비정상 종료 기록 |
|  |  | `library.reading` | 앱에만 있음: Android 폴더 읽기 |
|  |  | `library.first-steps` | 앱에만 있음: 첫 실행 안내 |
|  |  | `library.games` | Media › Cartridge, Disk, Tape Deck |
|  | 숨긴 게임 | `page:hidden` | 앱에만 있음: 숨긴 게임 |

## 기본 설정 (`defaults`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 기본 기종 | `defaults.machine` | Machine › Setup settings |
|  | 기본 확장 | `defaults.extensions` | Machine › Setup settings |
|  |  | `defaults.summary` | Machine › Current setup |
|  | 처음 값으로 | `defaults.reset` | 앱에만 있음: 처음 값으로 |
|  | 게임 화면 방향 | `orientation` | 앱에만 있음: 휴대폰 화면 방향 |
|  | 글자와 버튼 크기 | `defaults.ui-size` | Settings › GUI |
| openMSX | 고급 설정 | `page:advanced` | Settings › Advanced |

## 시스템 ROM (`sysrom`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  |  | `library.folder` | 앱에만 있음: Android 폴더 연결 |
|  | 압축 파일이나 ROM 열기 | `sysrom.open` | 앱에만 있음: 시스템 ROM 정리 |
|  | 시스템 ROM 폴더 열기 | `sysrom.folder` | Machine › Test MSX hardware |
|  | 다시 확인 | `sysrom.again` | Machine › Test MSX hardware |

## 내 미디어 (`my-media`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 새로 만들기 (포맷된 빈 것) | `my-media.new` | Media › Disk › New disk image |
|  | 가지고 있는 것 | `my-media.list` | 앱에만 있음: 만든 디스크와 테이프 |

## 정보 (`about`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | OmniMSX (Godot) | `about.version` | Help › About |
|  | 사용자 폴더 | `about.folder` | 앱에만 있음: 폴더 열기 |
|  | 기존 openMSX 폴더 | `page:openmsx-folder` | 앱에만 있음: 기존 openMSX 폴더 쓰기 |
|  | 단축키 | `page:keys` | Settings › Misc › Configure shortcuts |
|  | 메뉴 구성 | `page:menu-layout` | 앱에만 있음: 이 파일 |
|  | 앱 데이터 | `about.data` | 앱에만 있음: 폴더 열기 |

## 게임 (`title`)

| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |
| --- | --- | --- | --- |
|  | 시작 | `title.start` | 앱에만 있음: 게임마다 따로 켜기 |
| 설정 | 함께 꽂는 카트리지 | `title.beside` | Media › Cartridge |
| 설정 | 기종 | `page:title-machine` | Machine › Select MSX machine |
| 설정 | 확장 | `page:title-extensions` | Media › Extensions |
| 설정 | 매퍼 | `page:title-mapper` | Media › Cartridge › ROM mapper type |
| 설정 | 디스크 · 테이프 · 하드디스크 | `page:title-media` | Media |
| 설정 |  | `title.problems` | 앱에만 있음: 막힌 이유와 해결 버튼 |
| 설정 |  | `title.summary` | Machine › Current setup |
| 파일 |  | `title.files` | 앱에만 있음: 게임 파일 |
| 편집 | 이름 바꾸기 | `page:rename` | 앱에만 있음: 라이브러리 |
| 편집 | 파일 나누기 | `page:split` | 앱에만 있음: 라이브러리 |
| 편집 | 다시 묶기 | `title.join` | 앱에만 있음: 라이브러리 |
| 편집 | 목록에서 숨기기 | `title.hide` | 앱에만 있음: 라이브러리 |
| 편집 | 게임 지우기 | `title.delete` | 앱에만 있음: 라이브러리 |
