#!/usr/bin/env python3
"""openMSX's settings for the Godot app's 고급 설정 pages (scripts/advanced.gd).

  mk_settings_data.py <dump>

writes app/data/openmsx_settings.json: the settings of the core as dumped by
the screenshot tour (<OMNIMSX_SHOT>/openmsx-settings.json; types, defaults,
ranges and openMSX's own help, for the launcher, where no core runs) with the
Korean names, notes and groups below. A setting that is missing below is
still shown, in the group "그 밖" under its own name; the script lists those.
Run it again after an openMSX update that adds or changes settings.
"""
import json
import pathlib
import sys

GROUPS = [
    ["picture", "화면", "감마, 밝기, 모니터 색, 스프라이트"],
    ["sound", "소리", "전체 음량, 음소거, PSG 떨림"],
    ["chips", "소리 칩", "칩마다 음량, 좌우, 채널 끄기"],
    ["speed", "속도", "게임 속도, CPU 클럭"],
    ["input", "입력", "입력 지연, 키보드 방식, 연사"],
    ["media", "디스크 · 테이프 · 기록", "테이프 자동 실행, 리플레이 저장"],
    ["machine", "기계 호환성", "VDP 타이밍, 시계, 내장 펌웨어"],
    ["dev", "개발자용", "이상 동작을 알리는 Tcl 콜백"],
    ["other", "그 밖", "이름을 아직 옮기지 않은 설정"],
]

ON_RESET = {"reset": True}

# name: (group, title, note, more)
SETTINGS = {
    # picture
    "gamma": ("picture", "감마", "낮으면 어둡고 높으면 밝습니다. 어두운 곳이 안 보일 때 올려 보세요.", {}),
    "brightness": ("picture", "밝기", "0이 원래 밝기입니다.", {}),
    "contrast": ("picture", "대비", "0이 원래 대비입니다.", {}),
    "monitor_type": ("picture", "모니터 색", "컬러 대신 녹색·호박색·흑백 모니터처럼 보여 줍니다.", {"labels": {
        "normal": "컬러", "red": "빨강만", "green": "초록만", "blue": "파랑만",
        "monochrome_amber": "호박색", "monochrome_amber_bright": "호박색 (밝게)",
        "monochrome_green": "녹색", "monochrome_green_bright": "녹색 (밝게)",
        "monochrome_white": "흑백", "monochrome_white_bright": "흑백 (밝게)"}}),
    "horizontal_stretch": ("picture", "가로 폭", "화면에 담는 가로 점 수입니다. 320은 테두리까지 모두, 272는 실제 TV와 비슷하게, 256은 테두리 없이. 작을수록 그림이 넓어집니다.",
        {"app_default": "320.0", "presets": [["320", "테두리 모두"], ["284", "284"], ["272", "TV처럼"], ["256", "테두리 없이"]]}),
    "limitsprites": ("picture", "스프라이트 줄 제한", "실제 기기처럼 한 줄에 나오는 스프라이트 수를 제한합니다. 끄면 깜박임이 줄지만, 일부러 가린 스프라이트가 보일 수 있습니다.", {}),
    "disablesprites": ("picture", "스프라이트 숨기기", "배경만 봅니다. 충돌 판정은 그대로입니다.", {}),
    "deinterlace": ("picture", "인터레이스 합치기", "두 장으로 나뉜 고해상도 화면을 한 장으로 합쳐 떨림을 없앱니다.", {}),
    "deflicker": ("picture", "깜박임 줄이기", "매 프레임 번갈아 나오는 그림을 섞어 깜박임을 줄입니다.", {}),
    "accuracy": ("picture", "그리기 정확도", "점 단위가 정확합니다. 줄이나 화면 단위는 가볍지만 화면 효과가 깨지는 게임이 있습니다.",
        {"labels": {"pixel": "점 단위", "line": "줄 단위", "screen": "화면 단위"}}),
    "v9990_palette_snow": ("picture", "V9990 팔레트 노이즈", "V9990 팔레트를 바꿀 때 실제 기기처럼 화면에 점이 튀게 합니다.", {}),
    # sound
    "master_volume": ("sound", "전체 음량", "모든 소리의 크기입니다.", {"unit": "%"}),
    "mute": ("sound", "음소거", "소리를 모두 끕니다.", {}),
    "resampler": ("sound", "소리 변환 방식", "hq는 음질이 좋고, blip은 계산이 가볍습니다.", {"labels": {"hq": "고음질 (hq)", "blip": "가볍게 (blip)"}}),
    "PSG_vibrato_percent": ("sound", "PSG 비브라토 세기", "PSG 소리를 떨리게 합니다. 0이면 원래 소리입니다.", {"unit": "%"}),
    "PSG_vibrato_frequency": ("sound", "PSG 비브라토 빠르기", "비브라토 세기가 0보다 클 때 들립니다.", {"unit": " Hz"}),
    "PSG_detune_percent": ("sound", "PSG 디튠 세기", "PSG 음정을 조금씩 어긋나게 해 두껍게 들리게 합니다. 0이면 원래 소리입니다.", {"unit": "%"}),
    "PSG_detune_frequency": ("sound", "PSG 디튠 빠르기", "디튠 세기가 0보다 클 때 들립니다.", {"unit": " Hz"}),
    # speed
    "speed": ("speed", "게임 속도", "100%가 원래 속도입니다. 소리 높이는 그대로입니다. 휴대폰이 느리면 고른 만큼 빨라지지 않을 수 있습니다.",
        {"unit": "%", "app_min": 10, "app_max": 400, "presets": [["50", "50%"], ["75", "75%"], ["100", "100%"], ["150", "150%"], ["200", "200%"], ["300", "300%"]]}),
    "z80_freq_locked": ("speed", "Z80 원래 속도로", "끄면 아래 Z80 클럭 값으로 돌립니다. 게임 속도는 그대로이고, 느려지는 장면이 부드러워집니다.", {}),
    "z80_freq": ("speed", "Z80 클럭", "원래는 3.58MHz입니다. 너무 올리면 오작동하는 게임이 있습니다.",
        {"unit": " Hz", "app_max": 57272720, "presets": [["3579545", "3.58MHz"], ["5369318", "5.37MHz"], ["7159090", "7.16MHz"], ["10738635", "10.7MHz"], ["14318180", "14.3MHz"]],
         "needs": ["z80_freq_locked", "off", "지금은 원래 속도로 고정되어 있어 이 값을 쓰지 않습니다.", "고정 풀기"]}),
    "r800_freq_locked": ("speed", "R800 원래 속도로", "turbo R의 CPU입니다. 끄면 아래 R800 클럭 값으로 돌립니다.", {}),
    "r800_freq": ("speed", "R800 클럭", "원래는 7.16MHz입니다.",
        {"unit": " Hz", "app_max": 57272720, "presets": [["7159090", "7.16MHz"], ["14318180", "14.3MHz"], ["28636360", "28.6MHz"]],
         "needs": ["r800_freq_locked", "off", "지금은 원래 속도로 고정되어 있어 이 값을 쓰지 않습니다.", "고정 풀기"]}),
    # input
    "inputdelay": ("input", "입력 지연", "키가 너무 짧게 눌려 게임이 놓칠 때만 조금 올리세요 (0.03 정도). 올린 만큼 반응이 늦어집니다.", {"unit": "초", "app_max": 1}),
    "kbd_mapping_mode": ("input", "키보드 방식", "연결한 키보드의 키를 MSX에 넣는 방법입니다. 게임에는 위치대로가 편할 때가 많습니다.",
        {"labels": {"CHARACTER": "글자대로", "KEY": "키 이름대로", "POSITIONAL": "위치대로"}}),
    "renshaturbo": ("input", "연사 (기종 내장)", "기종에 붙어 있는 연사 스위치입니다. 0이면 끕니다.", {}),
    # media
    "autoruncassettes": ("media", "테이프 자동 실행", "테이프를 넣고 켜면 읽기 명령을 스스로 입력합니다.", {}),
    "fast_cas_load_hack_enabled": ("media", "CAS 빨리 읽기", "CAS 테이프를 순식간에 읽습니다. 녹음과 되감기, 위치 표시는 되지 않으니 필요할 때만 켜세요.", {}),
    "auto_save_replay": ("media", "플레이 자동 기록", "플레이를 replays 폴더에 openMSX 리플레이(.omr)로 계속 저장합니다. 조그 셔틀을 켜 둔 동안에만 됩니다.", {}),
    "auto_save_replay_filename": ("media", "기록 파일 이름", "같은 이름에 덮어씁니다.", {}),
    "auto_save_replay_interval": ("media", "기록 간격", "이 시간마다 저장합니다. 짧으면 배터리를 더 씁니다.", {"unit": "초", "app_min": 5, "app_max": 600,
        "presets": [["10", "10초"], ["30", "30초"], ["60", "1분"], ["300", "5분"]]}),
    "autorunlaserdisc": ("media", "레이저디스크 자동 실행", "Palcom 레이저디스크를 넣으면 스스로 실행합니다.", {}),
    # machine
    "cmdtiming": ("machine", "VDP 명령 속도", "순식간에는 그림 그리기를 바로 끝냅니다. 빨라지지만 깨지는 게임이 있습니다.", {"labels": {"real": "실제처럼", "broken": "순식간에"}}),
    "force_hs": ("machine", "VDP 고속 명령 (V9968)", "V9968의 고속 모드를 항상 켭니다.", {}),
    "too_fast_vram_access": ("machine", "너무 빠른 VRAM 접근", "실제 기기에서는 너무 빨리 쓴 데이터가 사라집니다. 화면이 깨지는 자작 게임은 무시로 바꿔 보세요.",
        {"labels": {"real": "실제처럼 (사라짐)", "ignore": "무시 (모두 씀)"}}),
    "rtcmode": ("machine", "MSX 시계", "게임 시간은 빨리 감거나 멈추면 함께 달라집니다.", {"labels": {"EmuTime": "게임 시간으로", "RealTime": "실제 시간으로"}}),
    "firmwareswitch": ("machine", "내장 소프트웨어 스위치", "기종에 든 소프트웨어를 켜고 끄는 뒷면 스위치입니다.", ON_RESET),
    "turborpause": ("machine", "turbo R 일시정지", "turbo R의 PAUSE 키 상태입니다.", {}),
    "copy_button_pressed": ("machine", "COPY 버튼 누름", "Toshiba 기종의 COPY 버튼입니다.", {}),
    # dev
    "umr_callback": ("dev", "초기화 안 된 메모리 읽기", "불릴 Tcl 프로시저 이름", {}),
    "di_halt_callback": ("dev", "DI 상태의 HALT", "불릴 Tcl 프로시저 이름", {}),
    "invalid_ppi_mode_callback": ("dev", "잘못된 PPI 모드", "불릴 Tcl 프로시저 이름", {}),
    "invalid_psg_directions_callback": ("dev", "잘못된 PSG 포트 방향", "불릴 Tcl 프로시저 이름", {}),
    "too_fast_opll_access_callback": ("dev", "너무 빠른 OPLL 쓰기", "불릴 Tcl 프로시저 이름", {}),
    "vdpcmdinprogress_callback": ("dev", "VDP 명령 겹침", "불릴 Tcl 프로시저 이름", {}),
    "VDP.too_fast_vram_access_callback": ("dev", "너무 빠른 VRAM 접근 알림", "불릴 Tcl 프로시저 이름", {}),
    "VDP.dot_clock_direction_callback": ("dev", "VDP 클럭 방향", "불릴 Tcl 프로시저 이름", {}),
    "message_callback": ("dev", "openMSX 메시지", "불릴 Tcl 프로시저 이름", {}),
}

# Not changed here: why -> settings. Checked with the libretro core: setting
# these did not change its picture, sound or timing, or would break the app.
MANAGED = {
    "앱이 화면을 직접 그려서 효과가 없습니다 (화면 메뉴의 화면 효과를 쓰세요)":
        "blur scanline glow noise scale_algorithm scale_factor display_deform full_stretch interleave_black_frame "
        "fullscreen vsync renderer pointer_hide_delay",
    "앱이 게임의 박자를 맞춰서 효과가 없습니다 (속도는 게임 속도로 바꾸세요)":
        "throttle fastforward fastforwardspeed fullspeedwhenloading maxframeskip minframeskip pause pause_on_lost_focus power",
    "앱이 소리를 내보내서 효과가 없습니다":
        "sound_driver frequency samples",
    "다른 메뉴에서 바꿉니다 (화면, 성능, 조작, 기본 설정)":
        "videosource sound_thread auto_enable_reverse default_machine default_setup",
    "모니터 색 설정이 함께 바꿉니다":
        "color_matrix",
    "앱이 저장과 시스템 ROM 폴더를 맡습니다":
        "__filepool save_settings_on_exit enable_session_management save_setup_at_exit_depth save_setup_at_exit_name",
    "조이스틱과 마우스는 앱이 연결합니다":
        "msxjoystick1_config msxjoystick2_config joymega1_config joymega2_config joyhandle1_config joyhandle2_config "
        "auto_mouse_capture touchpad_transform_matrix",
    "앱이 아직 이 키들을 게임에 보내지 않습니다":
        "kbd_code_kana_host_key kbd_auto_toggle_code_kana_lock kbd_deadkey1_host_key kbd_deadkey2_host_key kbd_deadkey3_host_key "
        "kbd_numkeypad_always_enabled kbd_numkeypad_enter_key",
    "프린터, RS232, MIDI를 연결하는 메뉴가 아직 없습니다":
        "printerlogfilename print-resolution plotter-charset plotter-dipswitch4 plotter-pen-thickness midi-in-readfilename "
        "midi-out-logfilename rs232-inputfilename rs232-outputfilename rs232-net-address rs232-net-ip232 rs232-raw-port audio-inputfilename",
    "폴더를 디스크로 넣는 기능이 아직 없습니다":
        "DirAsDSKmode bootsector",
    "openMSX의 콘솔과 창에서만 씁니다":
        "console mode default_type_proc current_replay_slot suppressmessages cputrace vdpcmdtrace v9990cmdtrace kbd_trace_key_presses "
        "gui_font_default_filename gui_font_default_index gui_font_default_size gui_font_mono_filename gui_font_mono_index gui_font_mono_size",
}

CHIPS = {
    "PSG": "PSG",
    "keyclick": "키 누르는 소리",
    "cassetteplayer": "카세트 소리",
}


def main():
    dump = {d["name"]: d for d in json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))}
    managed = {name: why for why, names in MANAGED.items() for name in names.split()}
    both = managed.keys() & SETTINGS.keys()
    assert not both, both
    settings = {}
    for name, (group, title, note, more) in SETTINGS.items():
        d = {"group": group, "title": title, "note": note, **more}
        # what the launcher shows without a core: only what every machine has
        for k in ("type", "default", "min", "max", "values", "help"):
            if name in dump and k in dump[name]:
                d[k] = dump[name][k]
        settings[name] = d
    path = pathlib.Path(__file__).resolve().parent.parent / "app/data/openmsx_settings.json"
    out = {"groups": GROUPS, "chips": CHIPS, "managed": managed, "settings": settings}
    path.write_text(json.dumps(out, ensure_ascii=False, indent="\t") + "\n", encoding="utf-8")
    print("%d settings, %d left to the app, %d only on some machines" % (
        len(settings), len(managed), sum("type" not in d for d in settings.values())))
    new = [n for n in dump if n not in settings and n not in managed]
    print("not named yet:", ", ".join(new) if new else "none")


if __name__ == "__main__":
    main()
