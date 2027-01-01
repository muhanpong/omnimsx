class_name GameView
extends Control
# A running game: the picture (Godot texture from the libretro core), sound,
# keys, and the in-game menu as a bottom sheet over the paused picture.
# The sheet has the main actions in one row and drills into pages (media,
# screen, machine) on a page stack; no dropdowns, no floating windows.

signal exited
signal restart_requested   # machine changed in the menu: start the game again

const SCREEN_MODES := [["sharp", "선명"], ["smooth", "부드럽게"], ["scanline", "스캔라인"]]

var game: Dictionary
var media: GameMedia
var disks: DiskChange
var recording: Recording
var core: MsxCore
var screen: Picture
var body: Control
var bezel: Panel
var console: ConsoleBody
var menu_button: Button
var rotate_button: Button   # phones only
var was_portrait := false
var sheet_grip: Panel   # on the menu's top edge
var menu_layer: Control
var sheet: PanelContainer
var pages: PageStack
var status_label: Label
var toast: Label
var playback: AudioStreamGeneratorPlayback
var paused := false
var running := false
var touch: TouchPad
var jog: JogShuttle   # phones only
var gamepad: Gamepad
var controls: Controls   # what every button and key presses
var flick_label: Label   # says what the drag on a button is about to do
var pad_in_use := false   # a real gamepad plays; the touch pad steps aside
var diag_shown := false
var speed := 1.0          # openMSX's "speed" (고급 설정)
var fast := false         # 빨리감기 (F9), on a computer
var frozen := false       # 일시정지 (Pause), on a computer: no menu over the picture
static var muted := false # 음소거 (F12), until the app closes
var desktop: Desktop      # null on a phone
var strip: ControlStrip   # under the picture, on a computer
var docked := false       # and where it is now: below the picture, or over it
var since_autosave := 0.0
const FAST := 4.0
const AUTOSAVE := 120.0

func _init(g: Dictionary) -> void:
	game = g
	media = GameMedia.new(self)
	disks = DiskChange.new(self)
	recording = Recording.new(self)

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	# portrait with the touch pad: the phone becomes a handheld console,
	# picture in a bezel at the top, controls on the body below (handheld())
	body = UI.body()
	body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	body.visible = false
	add_child(body)
	bezel = Panel.new()
	bezel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bezel.add_theme_stylebox_override("panel", UI.screen_box(18, 0, Color.BLACK))
	bezel.visible = false
	add_child(bezel)
	was_portrait = size.y > size.x
	resized.connect(on_resized)
	Picture.adopt_stretch()
	screen = Picture.new()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(screen)
	apply_screen_mode()

	# quiet corner button, bottom right (like openMSX's OSD menu button)
	menu_button = corner_button("panel")
	menu_button.anchor_left = 1; menu_button.anchor_top = 1
	menu_button.anchor_right = 1; menu_button.anchor_bottom = 1
	menu_button.offset_left = -64; menu_button.offset_top = -64
	menu_button.offset_right = -16; menu_button.offset_bottom = -16
	menu_button.pressed.connect(func(): set_paused(true))
	# hold the menu button: the common moves without opening the menu
	Hold.attach(menu_button, quick_items)
	add_child(menu_button)
	disks.build_corner()
	if Omni.can_rotate():
		# 회전: the other way round, and stay there; held: pick one
		rotate_button = corner_button("rotate")
		rotate_button.pressed.connect(turn_screen)
		Hold.attach(rotate_button, func(): return [
			["가로 고정", func(): pick_orientation("landscape")],
			["세로 고정", func(): pick_orientation("portrait")],
			["자동 회전", func(): pick_orientation("auto")]])
		add_child(rotate_button)
		place_rotate_button()
	recording.build_button()

	toast = UI.label("", 15, UI.FG)
	var ts := UI.box(Color(UI.SURFACE2, 0.94), 12, UI.LINE_STRONG, 16)
	ts.shadow_color = UI.KEY_SHADOW
	ts.shadow_size = 8
	ts.shadow_offset = Vector2(0, 3)
	toast.add_theme_stylebox_override("normal", ts)
	toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast.anchor_left = 0.5; toast.anchor_right = 0.5
	toast.offset_top = 16
	toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast.visible = false
	toast.autowrap_mode = TextServer.AUTOWRAP_OFF   # show_toast wraps a long one
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(toast)

	if desktop != null and not DisplayServer.is_touchscreen_available():
		strip = ControlStrip.new(self)
		strip.visible = false   # until the game runs
		add_child(strip)
	build_sheet()
	get_window().files_dropped.connect(on_drop)
	Omni.files_received.connect(on_files_received)
	# the first start unpacks openMSX's files (seconds on a phone)
	show_toast("준비 중…", 60.0)
	start_core()

func quick_items() -> Array:
	return [
		["빠른 저장", func():
			var r := save_quick()
			show_toast("저장했습니다" if r.ok else "저장 실패")],
		["빠른 불러오기", func():
			load_quick("저장된 상태가 없습니다")],
		["리셋", do_reset],
		["나가기", exit_game]]

func corner_button(icon_name: String) -> Button:
	var b := Button.new()
	b.icon = UI.tex(icon_name)
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(UI.HIT, UI.HIT)
	b.add_theme_constant_override("icon_max_width", 24)
	# a round, quiet key over the picture
	b.add_theme_stylebox_override("normal", UI.key(Color(UI.KEY_TOP, 0.6), 999, Color(UI.KEY_LIP, 0.6), 12, 3))
	b.add_theme_stylebox_override("hover", UI.key(Color(UI.KEY_HOVER, 0.85), 999, Color(UI.KEY_LIP, 0.85), 12, 3))
	b.add_theme_stylebox_override("pressed", UI.key(Color(UI.PRESS, 0.9), 999, Color(UI.KEY_LIP, 0.9), 12, 3, true))
	return b

func _exit_tree() -> void:
	if Omni.files_received.is_connected(on_files_received):
		Omni.files_received.disconnect(on_files_received)
	if get_window().files_dropped.is_connected(on_drop):
		get_window().files_dropped.disconnect(on_drop)
	if running:
		# window closed or app quit with the game on: keep it like "나가기"
		recording.stop()
		cmd("savestate " + Omni.autosave_name(game.key))
		core.stop()
		running = false
		StateMedia.sweep()
	Omni.game_running = false

func _notification(what: int) -> void:
	if not running:
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and desktop != null:
		# the keys come up in another window, unseen from here
		release_input()
	elif what == NOTIFICATION_APPLICATION_PAUSED:
		# Android may end a background app without a word: save the game
		# now, write it back to the folder, and mark the record so a
		# process ended out there is not shown as a crash
		if not paused:
			set_paused(true)
		if recording.on:
			recording.finish()   # the phone may take the encoder away
		cmd("savestate " + Omni.autosave_name(game.key))
		cmd("store_machine_status -wait")   # on disk before the copy
		StateMedia.settle()
		core.note("*** backgrounded")
		Omni.sync_up()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		core.note("*** foreground")

var started_at := 0

# The core starts on its own thread (msx_core.h); the app stays alive
# meanwhile, and leaving the game before it runs is fine
func start_core() -> void:
	core = MsxCore.new()
	add_child(core)
	Omni.core_env()
	var rec: Dictionary = Omni.game_record(game.key)
	core.clear_options()
	var machine: String = Omni.machine_for(game)
	core.set_option("openmsx_machine", machine)
	var exts: Array = Omni.start_extensions(game.kind, machine, Omni.exts_for(game), Omni.beside(game).size())
	for i in exts.size():
		core.set_option("openmsx_ext%d" % (i + 1), exts[i])
	var content := ""
	if game.files.is_empty():
		content = copy_out("res://content/hello.rom", Omni.data_dir + "/content/hello.rom")
	elif game.kind != "hdd":   # openMSX takes a hard disk after the start (media.start)
		content = Media.live(game.files[0])   # a disk may run from a copy
	DirAccess.make_dir_recursive_absolute(Omni.user_dir + "/logs")
	core.set_crash_file(Omni.crash_log_path())
	core.start_async(core_path(), content, Omni.data_dir + "/system", Omni.data_dir + "/saves")
	while core.is_starting():
		await get_tree().process_frame
	started_at = Time.get_ticks_msec()
	if not core.is_running():
		show_diagnostics("게임을 시작하지 못했습니다")
		return
	running = true
	Omni.game_running = true
	apply_sound_thread()
	Advanced.apply(core)
	if muted:
		core.command("set mute on")
	speed = Advanced.speed()
	if Omni.game_record(game.key).get("romtype", "") != "":
		set_mapper(game_cart().get("slot", "carta"), Omni.game_record(game.key).romtype, true)
	var media_failed: String = media.start()
	disks.start()
	toast.visible = false   # "준비 중"
	if media_failed != "":
		show_toast(media_failed, 5.0)
	controls = Controls.new(core, game.key)
	controls.start()
	controls.changed.connect(func(): handheld.call_deferred())
	if DisplayServer.is_touchscreen_available() or OS.get_environment("OMNIMSX_TOUCH") != "":
		touch = TouchPad.new(controls)
		touch.keep_clear = func(p): return disks.covers(p) or recording.covers(p)
		touch.flicking.connect(show_flick)
		touch.flicked.connect(flicked)
		add_child(touch)
		move_child(touch, screen.get_index() + 1)
		jog = JogShuttle.new(self)
		add_child(jog)
		move_child(jog, touch.get_index() + 1)
		touch.pressing.connect(jog.take_over)
	elif desktop != null:
		# no strip to push, but the history: PageUp, PageDown and the menu
		jog = JogShuttle.new(self)
		add_child(jog)
		move_child(jog, screen.get_index() + 1)
	gamepad = Gamepad.new(controls)
	gamepad.touch = touch
	add_child(gamepad)
	gamepad.connected.connect(func(pad_name): use_gamepad(true, "게임패드 연결: " + pad_name))
	gamepad.disconnected.connect(func(): use_gamepad(false, "게임패드 연결이 끊겼습니다"))
	gamepad.used.connect(func(): use_gamepad(true))
	gamepad.menu_pressed.connect(func(): set_paused(not paused))
	if jog != null:
		gamepad.pressing.connect(jog.take_over)
	pad_in_use = not gamepad.devices.is_empty()
	update_controls()
	var player := AudioStreamPlayer.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = core.get_sample_rate()
	gen.buffer_length = 0.1
	player.stream = gen
	add_child(player)
	player.play()
	playback = player.get_stream_playback()
	core.set_audio_playback(playback)
	rec["played"] = Time.get_unix_time_from_system()
	Omni.save_game_record(game.key, rec)
	# an extension or the machine that would not start: the core then runs
	# C-BIOS without extensions; say so instead of leaving it unnoticed
	var running_exts := running_extensions()
	var missing := exts.duplicate()   # one of them may be in there twice
	for id in running_exts:
		missing.erase(id)
	var cfg := cmd("machine_info config_name")
	if cfg.ok and cfg.result != machine:
		show_toast("기종을 켜지 못해 C-BIOS로 시작했습니다 (고급 › 진단 기록)")
	elif not missing.is_empty():
		show_toast("확장 %d개를 켜지 못했습니다: %s" % [missing.size(), ", ".join(missing.map(func(id): return Omni.extension_name(id)))])
	elif game.get("kept_scene", false):
		show_toast("하던 장면은 메뉴 › 저장 목록 › %s" % SavedStates.MACHINE_NAME, 5.0)
	game.erase("kept_scene")
	# the VDP output last chosen for this game, if the chips are there
	show_source(rec.get("videosource", ""))
	var resumed := false
	if game.get("resume", false):
		resumed = cmd("loadstate " + Omni.autosave_name(game.key)).ok
		show_toast(loaded("이어서 합니다") if resumed else "이어 하기 파일을 읽지 못했습니다")
	if jog != null and not resumed:   # cmd() starts it after a loaded state
		jog.start()

func core_path() -> String:
	if OS.get_environment("OMNIMSX_CORE") != "":
		return OS.get_environment("OMNIMSX_CORE")
	if OS.get_name() == "Android":
		return "libopenmsx_libretro.so"
	if OS.get_name() == "iOS":   # Godot's export makes a framework of each library
		return OS.get_executable_path().get_base_dir() + "/Frameworks/openmsx_libretro.framework/openmsx_libretro"
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://bin/linux/openmsx_libretro.so")
	var lib := "openmsx_libretro.dll" if OS.get_name() == "Windows" else ("openmsx_libretro.dylib" if OS.get_name() == "macOS" else "openmsx_libretro.so")
	return OS.get_executable_path().get_base_dir() + "/" + lib

static func copy_out(res: String, dest: String) -> String:
	if not FileAccess.file_exists(dest):
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var f := FileAccess.open(dest, FileAccess.WRITE)
		f.store_buffer(FileAccess.get_file_as_bytes(res))
		f.close()
	return dest

var disks_went_back := false   # the state just loaded changed what is on a disk

# what to say after a load: the text, unless a hard disk is only for reading now
func loaded(text: String) -> String:
	if media.hdd_locked() != "":
		return HDD_LOCKED
	return text + (" · 디스크 내용도 그때로" if disks_went_back else "")

func cmd(tcl: String) -> Dictionary:
	if not running:
		return {"ok": false, "result": ""}
	var saves := tcl.begins_with("savestate ")
	var loads := tcl.begins_with("loadstate ")
	var replaced := {}
	if saves or loads:
		core.halt()   # nothing goes onto a disk meanwhile; the next frame goes on
	if loads:
		replaced = StateMedia.restore(self, tcl.trim_prefix("loadstate "))
	var r: Dictionary = core.command(tcl)
	if loads and not r.ok:
		for path in replaced:
			StateMedia.put_back(path, replaced[path])
	if loads:
		disks_went_back = r.ok and not replaced.is_empty()
	if r.ok and saves:
		StateMedia.capture(self, tcl.trim_prefix("savestate "))
		keep_source(tcl.trim_prefix("savestate "))
	elif r.ok and loads:
		# another machine: all its own settings start at openMSX's values
		Advanced.apply(core)
		restore_source(tcl.trim_prefix("loadstate "))
		media.free_disks()   # else the game could not save on them any more
		disks.start()
		if jog != null:
			jog.start()   # a loaded state has no history
	return r

# --- frames and input ------------------------------------------------------

# The core plays on its own thread, in step with the screen: advance() tells
# it how much time went by. Here only its newest picture is fetched.
func _process(delta: float) -> void:
	if not running or paused or frozen:
		return
	if jog != null and jog.busy():
		core.halt()
		jog.step()
	else:
		gamepad.poll()
		core.advance(delta * speed * (FAST if fast else 1.0))
	disks.tick(delta)
	recording.tick(delta)
	autosave(delta)
	core.update_texture()
	if screen.texture == null and core.get_texture():
		screen.texture = core.get_texture()
	if screen.texture != null:
		screen.source = Vector2(core.get_frame_size())
	if diag_shown:
		return
	if screen.texture == null and core.get_frame_count() >= 180:
		show_diagnostics("3초가 지나도 화면이 오지 않습니다")
	elif core.get_frame_count() == 0 and Time.get_ticks_msec() - started_at > 3000:
		show_diagnostics("코어가 프레임을 돌리지 않습니다")

# --- performance -----------------------------------------------------------
# How long the core takes per MSX frame (retro_run), measured on this device:
# the budget is one frame, 16.7 ms at 60 Hz (20 ms PAL).

func perf_summary() -> String:
	var p: Dictionary = core.get_perf() if core != null else {"count": 0}
	if p.count == 0:
		return "아직 잰 프레임이 없습니다"
	var budget := 1000.0 / core.get_fps()
	var avg: float = p.sum_us / float(p.count) / 1000.0
	return "프레임당 평균 %.2f ms · 가장 느린 %.2f ms · 한 프레임 시간(%.1f ms)의 %d%% · 넘친 프레임 %d/%d · 화면 %d fps" % [
		avg, p.worst_us / 1000.0, budget, int(avg / budget * 100.0), p.slow, p.count, Engine.get_frames_per_second()]

func perf_page() -> Dictionary:
	return {"title": "성능", "build": func(body: VBoxContainer):
		var name := cmd("machine_info config_name")
		body.add_child(UI.caption("기종 %s · 확장 %s" % [Omni.machine_name(name.result) if name.ok else "-", ", ".join(running_extensions().map(func(id): return Omni.extension_name(id))) if not running_extensions().is_empty() else "없음"]))
		var l := UI.label(perf_summary(), 15, UI.FG)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(l)
		body.add_child(UI.caption("코어가 MSX 한 프레임을 만드는 데 걸린 시간입니다. 100%를 넘으면 게임이 느려지거나 소리가 끊깁니다. 터치와 메뉴는 따로 돌아서 그대로입니다."))
		body.add_child(UI.chips([UI.chip("게임하며 10초 재기", false, perf_run)]))
		body.add_child(UI.section("소리 계산 (시험)"))
		body.add_child(UI.chips([
			UI.chip("화면과 함께", not sound_thread(), func(): set_sound_thread(false)),
			UI.chip("따로 (스레드)", sound_thread(), func(): set_sound_thread(true))]))
		body.add_child(UI.caption("따로 계산하면 한 프레임이 빨리 끝나지만 배터리를 더 쓸 수 있습니다. 소리는 같습니다. 바꿔 가며 같은 장면을 재 보세요."))
		for on in [false, true]:
			if perf_by_sound.has(on):
				var m := UI.label("%s: %s" % ["따로" if on else "화면과 함께", perf_by_sound[on]], 14, UI.FG2)
				m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				body.add_child(m),
		"related": [["소리", func(): pages.push(audio_page())], ["진단 기록", func(): show_diagnostics("진단 기록")]]}

# last measurement of each way to calculate the sound, to compare them
var perf_by_sound := {}

func sound_thread() -> bool:
	return Omni.settings.get("sound_thread", false)

func apply_sound_thread() -> void:
	var r := cmd("set sound_thread " + ("on" if sound_thread() else "off"))
	core.note("sound thread: " + str(r.result))

func set_sound_thread(on: bool) -> void:
	Omni.settings["sound_thread"] = on
	Omni.save_settings()
	apply_sound_thread()
	core.reset_perf()   # don't mix both in one number
	pages.refresh()

func perf_run() -> void:
	set_paused(false)
	core.reset_perf()
	show_toast("10초 동안 재는 중", 2.0)
	get_tree().create_timer(10.0).timeout.connect(func():
		if not running:
			return
		set_paused(true)
		perf_by_sound[sound_thread()] = perf_summary()
		core.note("perf, sound thread %s: %s" % ["on" if sound_thread() else "off", perf_summary()])
		pages.push(perf_page())
		pages.result("10초 측정 끝", []))

# --- diagnostics -----------------------------------------------------------
# What the core said, on screen and in the user folder (logs/), so a tester
# can send it without logcat.

func diagnostics_text() -> String:
	var lines := PackedStringArray()
	lines.append("OmniMSX %s, %s" % [ProjectSettings.get_setting("application/config/version", ""), OS.get_name()])
	lines.append("core: " + core_path())
	lines.append("running: %s, frames: %d, fps: %.2f, frame: %s" % [running, core.get_frame_count() if core else 0, core.get_fps() if core else 0.0, str(core.get_frame_size()) if core else "-"])
	lines.append("machine: " + Omni.machine_for(game))
	lines.append("picture: %s, window %s" % [screen.summary(), get_window().size])
	lines.append("audio: " + audio_summary())
	lines.append("perf: " + perf_summary())
	lines.append("sound thread: %s %s" % [sound_thread(), str(perf_by_sound)])
	if jog != null:
		lines.append("jog shuttle: " + jog.summary())
	lines.append("user folder: " + Omni.folder_label() + (" (mirror " + Omni.user_dir + ")" if Omni.android != null else ""))
	lines.append("--- core log ---")
	if core:
		lines.append_array(core.get_log())
	return "\n".join(lines)

func show_diagnostics(title: String) -> void:
	diag_shown = true
	var text := diagnostics_text()
	var dir := Omni.user_dir + "/logs"
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir + "/omnimsx-last.txt", FileAccess.WRITE)
	if f:
		f.store_string(title + "\n" + text + "\n")
		f.close()
	var where := Omni.user_dir + "/logs/omnimsx-last.txt"
	if Omni.android != null:
		if Omni.android.hasFolder():
			# copied in a worker: the folder lock may be held by a sync
			var android: Object = Omni.android
			Omni.work(func(): android.syncUpFolder(dir, "logs"))
			where = Omni.folder_label() + "/logs/omnimsx-last.txt"
		else:
			where = "앱 내부에만 (폴더가 연결되지 않아 Documents에 쓰지 못함)"
	var layer := PanelContainer.new()
	layer.add_theme_stylebox_override("panel", UI.box(Color(UI.BG, 0.96), 0, Color.TRANSPARENT, 16))
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	layer.add_child(v)
	v.add_child(UI.label(title, 18))
	v.add_child(UI.caption("저장한 곳: " + where + "\n복사나 공유로 보내 주세요."))
	var box := TextEdit.new()
	box.text = text
	box.editable = false
	box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_font_size_override("font_size", 12)
	v.add_child(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var copied := UI.caption("")
	row.add_child(UI.primary("복사", func():
		DisplayServer.clipboard_set(title + "\n" + text)
		copied.text = "복사했습니다"))
	if Omni.android != null:
		row.add_child(UI.button("공유", func(): Omni.android.shareText("OmniMSX 진단 기록", title + "\n" + text)))
	row.add_child(UI.button("나가기", exit_game))
	row.add_child(UI.button("닫기", func(): layer.queue_free()))
	copied.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	copied.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(copied)
	v.add_child(row)
	layer.add_to_group("pad_modal")
	add_child(layer)

# the log lies over everything: it goes first, not what is behind it
func close_notice() -> bool:
	for c in get_tree().get_nodes_in_group("pad_modal"):
		if not c.is_queued_for_deletion() and is_ancestor_of(c):
			c.queue_free()
			return true
	return false

# Android back: opens the menu; in the menu it goes back a page, and from
# the first page back to the game.
func go_back() -> void:
	if close_notice():
		return
	if not paused:
		set_paused(true)
	else:
		pages.back()

func _unhandled_input(event: InputEvent) -> void:
	if not running:
		return
	if not paused and event is InputEventMouse and mouse_input(event):
		get_viewport().set_input_as_handled()
		return
	if desktop != null and not paused and event is InputEventKey and event.echo and event.keycode in [KEY_PAGEUP, KEY_PAGEDOWN]:
		if desktop_key(event):   # held: on and on
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and not event.echo:
		if desktop != null and event.keycode == KEY_F10 and event.shift_pressed and event.pressed:
			release_input()   # Shift was the MSX's until now
			recording.toggle()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_F10 and event.pressed:
			if not close_notice():
				set_paused(not paused)
			get_viewport().set_input_as_handled()
			return
		if desktop != null and not paused and event.pressed and (desktop_key(event) or frozen):
			get_viewport().set_input_as_handled()
			return
		if not paused:
			if event.pressed and jog != null:
				jog.take_over()
			controls.hold("k:%d" % event.keycode, event.pressed)
			get_viewport().set_input_as_handled()

# --- on a computer --------------------------------------------------------------

# openMSX's own keys for these (listed in Desktop.KEYS), all of them keys the
# MSX has no use for, unless the player gave the key to the MSX. F6 is the
# app's own: some desktops keep Alt+F7 and Alt+F8 for their windows. So are
# Shift+F9 and Shift+F12, for keyboards without Pause and PrtSc.
func desktop_key(event: InputEventKey) -> bool:
	var code := event.keycode
	if event.alt_pressed and code in [KEY_F7, KEY_F8]:
		release_input()   # Alt was GRAPH until now
		if code == KEY_F8: save_now()
		else: load_now()
		return true
	if controls.map.has("k:%d" % code):
		return false
	match code:
		KEY_PAUSE: set_frozen(not frozen)
		KEY_F6:
			if event.shift_pressed: load_now()
			else: save_now()
		KEY_F9:
			if event.shift_pressed: set_frozen(not frozen)
			else: set_fast(not fast)
		KEY_F12:
			if event.shift_pressed: screenshot()
			else: set_muted(not is_muted())
		KEY_PRINT: screenshot()
		KEY_PAGEUP: jump(-1.0)
		KEY_PAGEDOWN: jump(1.0)
		_: return false
	return true

const FROZEN := "일시정지 · 같은 키로 계속"

# Said in the row under the picture when that is there, else over the picture
func say(text: String, seconds := 2.0) -> void:
	if strip_on() and not strip_floats():
		strip.say(text, seconds)
	else:
		show_toast(text, seconds)

func strip_on() -> bool:
	return strip != null and touch == null and running and ControlStrip.enabled()

# over the picture's lower edge: the full screen, but for the open menu
func strip_floats() -> bool:
	return desktop != null and desktop.is_full() and not paused

func place_strip() -> void:
	if strip == null:
		return
	strip.visible = strip_on() and strip.modulate.a > 0.0
	menu_button.visible = not paused and not strip_on() and not corners_away
	docked = strip_on() and not strip_floats()
	var bottom := -ControlStrip.HEIGHT if docked else 0.0
	if touch == null:
		screen.offset_bottom = bottom
	menu_layer.offset_bottom = bottom
	strip.queue_redraw()

func set_frozen(on: bool) -> void:
	if on == frozen:
		return
	frozen = on
	if on:
		if jog != null:
			jog.take_over()
		core.halt()
		release_input()
		if not docked:   # else the row says it
			show_toast(FROZEN, 3600.0)
	else:
		say("계속합니다", 1.0)

# openMSX's own setting, so that 고급 설정 shows the same
func is_muted() -> bool:
	return str(cmd("set mute").result) in ["on", "true", "1", "yes"]

func set_muted(on: bool) -> void:
	muted = on
	cmd("set mute " + ("on" if on else "off"))
	if not paused:
		say("음소거 · F12로 소리 켜기" if on else "소리 켬")

# the quick state without the menu
func save_now() -> void:
	if jog != null:
		jog.take_over()
	var r := save_quick()
	show_toast("저장했습니다 · Shift+F6으로 불러오기" if r.ok else "저장 실패: " + str(r.result), 2.0)

func load_now() -> void:
	load_quick("저장된 상태가 없습니다 · F6으로 저장")

# the quick state without the menu; the menu then offers the way back
func load_quick(none: String) -> void:
	if not has_state(quick_name()):
		show_toast(none, 2.0)
		return
	set_frozen(false)
	release_input()
	if jog != null:
		jog.take_over()   # in a replay openMSX would not listen
	var kept: bool = cmd("savestate %s_undo" % game.key).ok
	var r := cmd("loadstate " + quick_name())
	if r.ok:
		reset_pending = false
		undo_until = Time.get_ticks_msec() + UNDO_OFFERED if kept else 0
		game.erase("tried")
	show_toast("불러오지 못했습니다: " + str(r.result) if not r.ok
		else loaded("불러왔습니다 · 메뉴에서 되돌리기" if kept else "불러왔습니다"))

const UNDO_OFFERED := 180000   # ms: after that it would cost more than it gives back
var undo_until := 0

# the menu was opened soon after a quick load
func offer_undo() -> void:
	if Time.get_ticks_msec() < undo_until:
		pages.result("불러오기 전 장면이 남아 있습니다", [["되돌리기", func(): load_named(game.key + "_undo")]])

func set_fast(on: bool) -> void:
	set_frozen(false)
	fast = on
	say("빨리감기 %d배 · F9로 끄기" % int(FAST) if on else "보통 빠르기")

func jump(seconds: float) -> void:
	if jog == null or not JogShuttle.enabled():
		show_toast("되감기가 꺼져 있습니다 (메뉴 › 조작)")
		return
	set_frozen(false)
	release_input()
	jog.jump(signi(int(seconds)), absf(seconds))

# the MSX's whole picture as it is sent, without the screen effect
func screenshot() -> void:
	if screen.texture == null:
		return
	var image := (screen.texture as Texture2D).get_image()
	var n := 1
	var path := ""
	while path == "" or FileAccess.file_exists(path):
		path = "%s/screenshots/%s_%04d.png" % [Omni.user_dir, game.key, n]
		n += 1
	var ok := image != null and image.save_png(path) == OK
	if paused:
		pages.result("스크린샷: " + path.get_file() if ok else "스크린샷을 저장하지 못했습니다",
			[["폴더 열기", func(): OS.shell_open(path.get_base_dir())]] if ok else [])
	else:
		show_toast("스크린샷: " + path.get_file() if ok else "스크린샷을 저장하지 못했습니다")

# every two minutes, as the earlier app for computers did: a crash or a power
# cut costs no more than that. Not while the picture is of another moment.
func autosave(delta: float) -> void:
	if desktop == null or (jog != null and (jog.busy() or jog.past)):
		return
	since_autosave += delta
	if since_autosave >= AUTOSAVE:
		since_autosave = 0.0
		if cmd("savestate " + Omni.autosave_name(game.key)).ok:
			watch_save(Omni.autosave_name(game.key))

# The core moves the MSX mouse two dots for each step it is given
# (LibretroVideoSystem::getMsxPixelSize is 0.5 at its 640x480 picture).
const MOUSE_PER_DOT := 0.5

# The MSX mouse: a click on the picture takes the pointer, the menu or
# leaving the window gives it back
func mouse_input(event: InputEvent) -> bool:
	if desktop == null or frozen or controls == null or controls.type != Controls.MOUSE:
		return false
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			show_toast("마우스를 MSX에 연결했습니다 · F10으로 풀기", 2.0)
			return true
		return false
	if event is InputEventMouseMotion:
		# from screen pixels to MSX dots: the pointer goes as far as the hand
		var size_px := Vector2(screen.drawn_px.size)
		if size_px.x > 0 and size_px.y > 0:
			var moved: Vector2 = event.screen_relative * Vector2(screen.plan_now.get("dots", Picture.DOTS)) / size_px
			core.move_mouse(moved.x * MOUSE_PER_DOT, moved.y * MOUSE_PER_DOT)
	elif event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if event.pressed and jog != null:
			jog.take_over()
		core.set_mouse_button(0 if event.button_index == MOUSE_BUTTON_LEFT else 1, event.pressed)
	return true

func free_mouse() -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if desktop != null and core != null:
		core.set_mouse_button(0, false)
		core.set_mouse_button(1, false)

# --- gamepad and touch pad -------------------------------------------------
# While a real gamepad plays, the touch pad shows what it presses (Arthur
# 12-22) or steps aside: by default shown in portrait, where its place is
# free, and hidden sideways, where the picture gets the room. Touching the game brings it back (also the way out when a phone
# lists something that is no gamepad as one); the gamepad's next press puts
# it away again.

func touch_shown() -> bool:
	if touch == null or not pad_in_use:
		return touch != null
	var mode: String = Omni.settings.get("gamepad_view", "auto")
	return mode == "show" or (mode == "auto" and is_upright())

func is_upright() -> bool:
	return size.y > size.x * 1.2

# the console body with its keys is on the screen (stack and wide, see handheld())
func is_portrait() -> bool:
	return touch != null and shape in ["stack", "wide"]

# --- turning the screen ----------------------------------------------------

func turn_screen() -> void:
	pick_orientation("landscape" if size.y > size.x else "portrait")

func pick_orientation(mode: String) -> void:
	Omni.set_orientation(mode)
	show_toast({"landscape": "가로로 고정했습니다", "portrait": "세로로 고정했습니다"}.get(mode, "휴대폰을 돌리는 대로 따라갑니다"))

# portrait: beside the menu button, under A/B; sideways: the top right
# corner, clear of the thumb
func place_rotate_button() -> void:
	# out of the way of the rounded corners and the home bar
	var safe := Omni.safe()
	menu_button.offset_left = -64 - safe.z; menu_button.offset_right = -16 - safe.z
	menu_button.offset_top = -64 - safe.w; menu_button.offset_bottom = -16 - safe.w
	if rotate_button == null:
		return
	var up := size.y > size.x or shape in ["stack", "wide"]
	var x := (-124.0 if up else -64.0) - safe.z
	var y := -64.0 - safe.w if up else 16.0 + safe.y
	rotate_button.anchor_left = 1; rotate_button.anchor_right = 1
	rotate_button.anchor_top = 1 if up else 0
	rotate_button.anchor_bottom = rotate_button.anchor_top
	rotate_button.offset_left = x; rotate_button.offset_right = x + 48
	rotate_button.offset_top = y; rotate_button.offset_bottom = y + 48

func on_resized() -> void:
	# turned, folded or unfolded: the controls move away from under the
	# fingers, so let go of all keys
	if touch != null:
		touch.release_all()
	if console != null:
		console.release_sticky()
	var up := size.y > size.x
	if up != was_portrait:
		was_portrait = up
		if paused and pages.depth() == 1:
			pages.refresh()   # the 가로로/세로로 tile
	place_rotate_button()
	update_controls()

func use_gamepad(on: bool, message := "") -> void:
	if message != "":
		show_toast(message)
	if pad_in_use != on:
		pad_in_use = on
		update_controls()

func update_controls() -> void:
	if touch != null:
		if touch.visible and not touch_shown():
			touch.release_all()
		touch.visible = touch_shown() and not paused and not pad_away
	handheld()

# On a short phone the open keyboard or quick menu needs the pad's place: one
# touch would press a key and a direction. The pad comes back when it closes.
# The keyboard may need the corner keys' place too (전체 메뉴 is in 빠른 메뉴).
var pad_away := false
var corners_away := false

func make_way(pad: bool, corners: bool) -> void:
	if pad and not pad_away and touch != null:
		touch.release_all()
	pad_away = pad
	corners_away = corners
	if touch != null:
		touch.visible = touch_shown() and not paused and not pad
	menu_button.visible = not paused and not strip_on() and not corners
	if rotate_button != null:
		rotate_button.visible = not paused and not corners

func _input(event: InputEvent) -> void:
	if not running or paused or touch == null or touch_shown():
		return
	if event is InputEventScreenTouch and event.pressed:
		if menu_button.get_global_rect().has_point(event.position):
			return
		if rotate_button != null and rotate_button.get_global_rect().has_point(event.position):
			return
		if disks.covers(event.position) or recording.covers(event.position):
			return
		if console != null and console.visible and console.covers(event.position):
			return
		use_gamepad(false)

# --- in-game sheet ---------------------------------------------------------

func build_sheet() -> void:
	menu_layer = Control.new()
	menu_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu_layer.visible = false
	add_child(menu_layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:
			set_paused(false))
	menu_layer.add_child(dim)
	sheet = PanelContainer.new()
	# the console's lower half: molded body with a lit top edge
	var st := UI.box(UI.BODY_HI, 22, Color.TRANSPARENT, 16)
	st.corner_radius_bottom_left = 0
	st.corner_radius_bottom_right = 0
	st.border_color = UI.LINE_STRONG
	st.border_width_top = 2
	st.border_blend = true
	st.shadow_color = Color(0, 0, 0, 0.6)
	st.shadow_size = 18
	st.content_margin_top = 16
	st.content_margin_bottom = 16
	sheet.add_theme_stylebox_override("panel", st)
	sheet.anchor_left = 0; sheet.anchor_right = 1; sheet.anchor_top = 0.42; sheet.anchor_bottom = 1
	menu_layer.add_child(sheet)
	# a moulded grip slot on the top edge (decoration only)
	var grip := Panel.new()
	var gs := UI.screen_box(3, 0, UI.BODY_LO)
	gs.border_width_top = 2
	gs.border_width_left = 1
	gs.border_width_right = 1
	grip.add_theme_stylebox_override("panel", gs)
	grip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grip.anchor_left = 0.5; grip.anchor_right = 0.5; grip.anchor_top = 0.42; grip.anchor_bottom = 0.42
	grip.offset_left = -24; grip.offset_right = 24; grip.offset_top = 6; grip.offset_bottom = 11
	menu_layer.add_child(grip)
	sheet_grip = grip
	handheld.call_deferred()
	pages = PageStack.new()
	pages.allow_back_on_root = true
	pages.emptied.connect(func(): set_paused(false))
	pages.shown.connect(func(): place_sheet.call_deferred())
	pages.body.minimum_size_changed.connect(func(): place_sheet.call_deferred())
	status_label = UI.caption("")
	status_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	status_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pages.header_extra(status_label)
	sheet.add_child(pages)

func root_page() -> Dictionary:
	return {"title": game.title, "build": build_root}

func disk_now() -> String:
	if not media.has_slot("diska"):
		return ""
	var list := Media.changing_disks(game, media.path_in("diska"))
	for i in list.size():
		if list.size() > 1 and list[i].path == media.path_in("diska") and (list[i].name as String).is_valid_int():
			return "디스크 %s/%d" % [list[i].name, list.filter(func(d): return d.name.is_valid_int()).size()]
	return "디스크 " + media.name_in("diska")

# --- openMSX's own settings (advanced.gd) ------------------------------------

func advanced_page() -> Dictionary:
	return Advanced.new(pages, self).page()

func setting_changed(d: Dictionary) -> void:
	if d.name == "speed":
		speed = Advanced.speed()

# The game stands still while the menu is open: two frames show what a
# picture setting did (upright, the picture stays visible over the menu).
func preview() -> void:
	if running and paused:
		core.run_frames(2)

const HDD_LOCKED := "하드디스크 내용이 저장 뒤에 바뀌어 읽기만 됩니다 (미디어 › 하드디스크)"
const PAD_STYLES := {"dpad": "십자키", "round": "원형 8방향", "stick": "아날로그 스틱", "float": "플로팅 스틱"}
const PAD_NOTES := {
	"dpad": "십자 모양 방향키입니다. 두 방향 사이를 누르면 대각선입니다.",
	"round": "여덟 방향이 같은 크기로 나뉜 둥근 방향키입니다. 대각선도 바로 누를 수 있고, 가운데 기둥은 중립입니다.",
	"stick": "스틱이 제자리에 있고 손잡이가 엄지를 따라 움직입니다.",
	"float": "왼쪽 아래 빈 곳 어디든 엄지를 대면 거기가 스틱의 가운데가 됩니다. 멀리 밀면 스틱이 따라와서 방향을 되돌릴 때 바로 반응합니다."}

# a dead zone in percent, taken over while the thumb moves the slider
func dead_zone_slider(body: VBoxContainer, title: String, key: String, now: float, lo: int, hi: int) -> void:
	body.add_child(UI.section("%s · %d%%" % [title, roundi(now * 100)]))
	var head: Label = body.get_child(-1)
	var bar := UI.slider(lo, hi, 1, roundi(now * 100))
	bar.value_changed.connect(func(v):
		Omni.settings[key] = v / 100.0
		head.text = "%s · %d%%" % [title, int(v)])
	bar.drag_ended.connect(func(_changed): Omni.save_settings())
	body.add_child(bar)

# Touch controls: the left pad as a D-pad (cross or round) or a stick (fixed
# or floating); all give the MSX joystick its 8 directions
func controls_page() -> Dictionary:
	return {"title": "조작", "build": func(body: VBoxContainer):
		if touch != null:
			build_touch_pad(body)
		ButtonPages.port_section(self, body)
		body.add_child(UI.section("버튼 배정과 터보"))
		body.add_child(UI.row("버튼 배정", "화면 버튼, 게임패드, 키보드" if touch != null else "게임패드, 키보드", "", func(): pages.push(ButtonPages.list_page(self))))
		ButtonPages.flick_section(self, body)
		if jog != null:
			body.add_child(UI.section("조그 셔틀 (되돌리기 · 앞으로)" if touch != null else "되감기"))
			body.add_child(UI.chips([
				UI.chip("표시" if touch != null else "켜기", JogShuttle.enabled(), func(): set_jog(true)),
				UI.chip("숨기기" if touch != null else "끄기", not JogShuttle.enabled(), func(): set_jog(false))]))
			body.add_child(UI.caption("PageUp을 누를 때마다 1초씩, 최근 1분 안에서 되돌립니다. PageDown은 앞으로. 되돌린 뒤 아무것도 누르지 않으면 아까의 플레이가 다시 나오고, 누르면 거기서부터 새로 플레이합니다." if touch == null else "화면 아래 휠을 왼쪽으로 굴리면 최근 1분 안에서 되돌립니다. 되돌린 뒤 아무것도 누르지 않으면 아까의 플레이가 다시 나오고, 누르면 거기서부터 새로 플레이합니다. 숨기면 가로 화면이 조금 커집니다."))
			if Advanced.replay_idle():
				body.add_child(UI.caption("되감기가 꺼진 동안에는 플레이 자동 기록(저장 목록 › 플레이 기록)도 저장하지 않습니다."))
		body.add_child(UI.section("게임패드 (블루투스 · USB)"))
		var pads := gamepad.summary() if gamepad != null else ""
		body.add_child(UI.caption(("연결됨: " + pads) if pads != "" else "연결된 게임패드가 없습니다. 휴대폰이나 PC의 블루투스 설정에서 먼저 연결해 주세요."))
		body.add_child(UI.caption("방향키나 왼쪽 스틱 = 방향, %s = 메뉴. 나머지 버튼은 버튼 배정에서 봅니다." % ("SELECT" if controls.mega() else "START")))
		body.add_child(UI.caption("메뉴에서: " + PadNav.HINT))
		dead_zone_slider(body, "게임패드 스틱 데드존", "gamepad_dead", Gamepad.dead_zone(), 10, 80)
		body.add_child(UI.caption("손을 뗐는데도 저절로 움직이면 크게, 더 빨리 반응하게 하려면 작게 해 주세요. 처음 값은 50%입니다."))
		if touch != null:
			var view: String = Omni.settings.get("gamepad_view", "auto")
			body.add_child(UI.section("게임패드를 쓸 때 화면 패드"))
			body.add_child(UI.chips([
				UI.chip("세로만 표시", view == "auto", func(): set_gamepad_view("auto")),
				UI.chip("항상 표시", view == "show", func(): set_gamepad_view("show")),
				UI.chip("숨기기", view == "hide", func(): set_gamepad_view("hide"))]))
			body.add_child(UI.caption("표시하면 게임패드로 누른 방향과 버튼에 불이 들어옵니다. 숨겨도 게임 화면을 누르면 다시 나옵니다."))
		if touch != null:
			body.add_child(UI.section("세로 화면 몸체"))
			var panel_now: String = Omni.settings.get("portrait_panel", "")
			body.add_child(UI.chips([
				UI.chip("접어 두기", panel_now == "", func(): set_portrait_panel("")),
				UI.chip("빠른 메뉴 펼침", panel_now == "menu", func(): set_portrait_panel("menu")),
				UI.chip("키보드 펼침", panel_now == "keys", func(): set_portrait_panel("keys"))])),
		"related": [["화면", func(): pages.push(screen_page())], ["소리", func(): pages.push(audio_page())]] + ([["단축키", func(): pages.push(Desktop.keys_page())]] if desktop != null else [])}

func build_touch_pad(body: VBoxContainer) -> void:
	body.add_child(UI.section("왼쪽 패드"))
	var items := []
	for id in PAD_STYLES:
		items.append(UI.chip(PAD_STYLES[id], Omni.settings.get("pad", "dpad") == id, func():
			Omni.settings.pad = id
			Omni.save_settings()
			if touch != null:
				touch.release_all()
			pages.refresh()))
	body.add_child(UI.chips(items))
	var pad: String = Omni.settings.get("pad", "dpad")
	body.add_child(UI.caption(PAD_NOTES.get(pad, "") + " 어느 것이든 MSX 조이스틱의 8방향으로 들어갑니다."))
	if pad in ["stick", "float"]:
		dead_zone_slider(body, "스틱 데드존", "stick_dead", TouchPad.dead_zone(), 5, 50)
		body.add_child(UI.caption("가운데에서 이만큼 밀어야 방향이 들어갑니다. 작으면 살짝만 밀어도 반응하고, 크면 엄지를 얹어 둬도 움직이지 않습니다. 처음 값은 15%입니다."))

func set_gamepad_view(mode: String) -> void:
	Omni.settings.gamepad_view = mode
	Omni.save_settings()
	update_controls()
	pages.refresh()

func set_jog(on: bool) -> void:
	Omni.settings.jog = on
	Omni.save_settings()
	if on:
		jog.start()
	else:
		jog.stop()
	handheld()
	pages.refresh()

func set_portrait_panel(which: String) -> void:
	if console != null:
		console.show_panel(which)
	else:
		Omni.settings.portrait_panel = which
		Omni.save_settings()
	pages.refresh()

static func screen_mode_name() -> String:
	for m in SCREEN_MODES:
		if m[0] == Omni.settings.get("screen", "sharp"):
			return m[1]
	return ""

func build_root(body: VBoxContainer) -> void:
	# all of it without scrolling on a phone of the usual size
	var high := 68.0 if size.x < 390 and size.y >= size.x else 76.0
	var keys := Cells.actions()
	var tile := func(icon: String, text: String, cb: Callable, main := false): keys.add_child(UI.tile(icon, text, main, cb, high))
	tile.call("play", "계속하기", func(): set_paused(false), true)
	tile.call("bookmark-save", "빠른 저장", do_save)
	tile.call("bookmark-load", "불러오기", do_load)
	# a dot while something waits for a reset (an extension plugged in)
	tile.call("reset", "리셋 •" if reset_pending else "리셋", do_reset)
	var sources := video_sources()
	if sources.size() > 1:
		# GFX9000 / Video9000 plugged in: one tap goes to the next output
		tile.call("monitor", source_label(current_source(), true), func():
			var i := sources.find(current_source())
			set_source(sources[(i + 1) % sources.size()])
			set_paused(false))
	if Omni.can_rotate():
		var up := size.y > size.x
		tile.call("rotate", "가로로" if up else "세로로", func():
			turn_screen()
			set_paused(false))
	if desktop != null:
		tile.call("rewind", "5초 전으로", func():
			set_paused(false)
			jump(-5.0))
		tile.call("ff", "빨리감기", func():
			set_paused(false)
			set_fast(true))
		tile.call("camera", "스크린샷", screenshot)
	if recording.possible():
		tile.call("stop" if recording.on else "record", "끝 " + Recording.clock(recording.seconds()) if recording.on else "녹화", recording.toggle)
	tile.call("exit", "나가기", exit_game)
	body.add_child(keys)
	# where else to go, each with what is chosen there now
	var places := Cells.even()
	var go := func(icon: String, text: String, now: String, page: Callable): places.add_child(UI.place(icon, text, now, func(): pages.push(page.call())))
	var exts := running_extensions().filter(func(id): return id != Omni.EXPANDER).size()
	var states := SavedStates.of(game.key).size()
	var disk := disk_now()
	go.call("floppy", "미디어", disk.trim_prefix("디스크 ") if high < 70.0 else disk, media_page)
	go.call("bookmark-save", "저장 목록", "%d개" % states if states > 0 else "", func(): return SavedStates.page(self))
	go.call("monitor", "화면", screen_mode_name(), screen_page)
	go.call("sound", "소리", sound_now(), audio_page)
	go.call("gamepad", "조작", PAD_STYLES.get(Omni.settings.get("pad", "dpad"), "") if touch != null else "", controls_page)
	go.call("chip", "기계", "확장 %d개" % exts if exts > 0 else "", machine_page)
	if recording.possible():
		var videos := Recording.list().size()
		go.call("film", "녹화 영상", "%d개" % videos if videos > 0 else "", func(): return Recording.list_page(pages))
	go.call("sliders", "고급", "", advanced_page)
	if desktop != null:
		go.call("keyboard", "단축키", "", Desktop.keys_page)
	body.add_child(places)

# every key and button up, however it was pressed
func release_input() -> void:
	if touch != null:
		touch.release_all()
	if gamepad != null:
		gamepad.release_all()
	if console != null:
		console.release_sticky()
	if controls != null:
		controls.release_all()
	free_mouse()

# --- drags on buttons and keys (flick.gd) -------------------------------------
# up = assign, down = turbo on or off, sideways = its rate

func show_flick(src: String, flick: Flick, at: Vector2, p: Vector2) -> void:
	var text := "취소"
	match flick.pick(p):
		"up": text = "놓으면 버튼 배정"
		"down": text = "놓으면 터보 끄기" if controls.turbo_of(src) > 0 else "놓으면 터보 켜기"
		"side": text = "◀  %s  ▶" % Controls.rate_text(Controls.faster(controls.rate_of(src), flick.steps))
	say_flick(text, at, 0.0)

func flicked(src: String, what: String, steps: int, at: Vector2) -> void:
	match what:
		"up":
			flick_label.visible = false
			set_paused(true)
			pages.push(ButtonPages.target_page(self, src, true))
		"down":
			var on := controls.turbo_of(src) == 0
			controls.set_turbo(src, on)
			say_flick("터보 켬 · " + Controls.rate_text(controls.rate_of(src)) if on else "터보 끔", at, 1.0)
		"side":
			controls.set_turbo(src, true, Controls.faster(controls.rate_of(src), steps))
			say_flick("터보 " + Controls.rate_text(controls.rate_of(src)), at, 1.0)
		_:
			if flick_label != null:
				flick_label.visible = false

# beside the button, above the finger; seconds: how long it stays, 0 = until told
func say_flick(text: String, at: Vector2, seconds: float) -> void:
	if flick_label == null:
		flick_label = UI.label("", 16, UI.FG)
		flick_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		flick_label.add_theme_stylebox_override("normal", UI.box(Color(UI.SURFACE2, 0.95), 999, UI.LINE_STRONG, 16))
		flick_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(flick_label)
	if flick_label.text != text or not flick_label.visible:
		Input.vibrate_handheld(12)
	flick_label.text = text
	flick_label.visible = true
	flick_label.move_to_front()
	flick_label.reset_size()
	var s := flick_label.get_combined_minimum_size()
	flick_label.position = Vector2(clampf(at.x - s.x / 2.0, 8.0, size.x - s.x - 8.0), maxf(8.0, at.y - s.y - 96.0))
	if seconds > 0.0:
		var mine := text
		get_tree().create_timer(seconds).timeout.connect(func():
			if is_instance_valid(flick_label) and flick_label.text == mine:
				flick_label.visible = false)

func set_paused(p: bool) -> void:
	if p and jog != null:
		# what the menu does happens at the moment on the screen
		jog.take_over()
	paused = p
	if p and frozen:
		frozen = false
		toast.visible = false
	if p and core != null:
		core.halt()
	menu_layer.visible = p
	place_strip()
	menu_button.visible = not p and not strip_on() and not corners_away
	if rotate_button != null:
		rotate_button.visible = not p and not corners_away
	release_input()
	if p:
		fast = false
	if gamepad != null:
		gamepad.in_menu = p
	if touch != null:
		touch.visible = touch_shown() and not p and not pad_away
	if jog != null:
		jog.visible = not p and (touch == null or bezel.visible and jog_fits)
	if console != null:
		console.visible = not p and is_portrait()
	disks.close()
	disks.update()
	recording.update()
	if p:
		status_label.text = ""
		pages.reset(root_page())
		offer_undo()

func quick_name() -> String:
	return game.key + "_quick"

var reset_pending := false

# The core copies a state in a moment and writes it to disk behind the game,
# so a failing disk shows up only later.
func save_quick() -> Dictionary:
	var r := cmd("savestate " + quick_name())
	if r.ok:
		watch_save(quick_name())
	return r

func watch_save(state: String) -> void:
	while true:
		await get_tree().create_timer(0.5).timeout
		if not running:
			return
		var r := cmd("savestate_status " + state)
		if not r.ok:
			core.note("save failed: " + str(r.result))
			var text := "저장하지 못했습니다. 저장 공간을 확인해 주세요"
			if paused:
				pages.result(text)   # in place of "저장했습니다", and it stays
			else:
				show_toast(text, 6.0)
		if r.result != "writing":
			return

func has_state(state: String) -> bool:
	cmd("savestate_status " + state + " -wait")
	return FileAccess.file_exists(Omni.user_dir + "/savestates/" + state + ".oms")

func do_reset() -> void:
	if jog != null:
		jog.take_over()
	cmd("reset")
	reset_pending = false
	set_paused(false)

func do_save() -> void:
	var r := save_quick()
	pages.result("저장했습니다" if r.ok else "저장 실패", [["불러오기", do_load]] if r.ok else [])

# Loading replaces the running machine: what was on screen goes to
# <game>_undo first, and the result line offers to go back to it.
func do_load() -> void:
	if not has_state(quick_name()):
		pages.result("저장된 상태가 없습니다", [["지금 저장", do_save]])
		return
	load_named(quick_name())

func load_named(state: String, called := "") -> void:
	# going back to the undo state itself: it must not be written over
	var undo: String = game.key + "_undo"
	if state != undo:
		cmd("savestate " + undo)
	undo_until = 0
	var r := cmd("loadstate " + state)
	if r.ok:
		game.erase("tried")
	if r.ok and state == undo:
		reset_pending = false
		pages.result("불러오기 전으로 되돌렸습니다", [["계속하기", func(): set_paused(false)]])
	elif r.ok:
		reset_pending = false
		pages.result(loaded("불러왔습니다" + (": " + called if called != "" else "")), [["되돌리기", func():
			var u := cmd("loadstate " + game.key + "_undo")
			pages.result("불러오기 전으로 되돌렸습니다" if u.ok else u.result)], ["계속하기", func(): set_paused(false)]])
	else:
		pages.result("불러오지 못했습니다: " + str(r.result))

func exit_game() -> void:
	if running:
		recording.stop()
		cmd("savestate " + Omni.autosave_name(game.key))
		core.stop()
		running = false
		StateMedia.sweep()
	Omni.game_running = false
	exited.emit()

var toast_serial := 0

func show_toast(text: String, seconds := 3.0) -> void:
	toast_serial += 1
	var mine := toast_serial
	toast.text = text
	# one line, or the screen's width when it is longer than that (a width
	# of its own: wrapping at width 0 stands the text on end)
	toast.autowrap_mode = TextServer.AUTOWRAP_OFF
	toast.custom_minimum_size.x = 0
	var room := size.x - 32
	if room > 0 and toast.get_minimum_size().x > room:
		toast.custom_minimum_size.x = room
		toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# back to the smallest size around the middle of the top edge
	toast.offset_left = 0; toast.offset_right = 0
	toast.offset_top = 16; toast.offset_bottom = 16
	toast.move_to_front()   # over the open menu too
	toast.visible = true
	await get_tree().create_timer(seconds).timeout
	if is_instance_valid(toast) and mine == toast_serial:   # a newer toast keeps its time
		toast.visible = false
		if frozen and not docked:
			show_toast(FROZEN, 3600.0)

# --- media -----------------------------------------------------------------

# The ROM in a cartridge slot and the mapper it runs with; {} when there is
# none (empty, or an extension)
func cart_in(slot: String) -> Dictionary:
	var r := cmd("set i [machine_info media %s]; if {[dict exists $i mappertype]} {list [dict get $i mappertype] [dict get $i target]}" % slot)
	if not r.ok or r.result == "":
		return {}
	return {"slot": slot, "path": media.path_in(slot), "mapper": str(r.result).get_slice(" ", 0)}

# The file the game starts with, when that is a cartridge. Only this one is
# the game's own: any other ROM is one beside it, even of the same item.
func own_cart() -> String:
	return game.files[0] if game.kind == "rom" and not game.files.is_empty() else ""

# The game's own cartridge, wherever it is plugged in
func game_cart() -> Dictionary:
	var own := own_cart()
	if own == "":
		return {}
	for slot in Media.CARTS:
		var c := cart_in(slot)
		if not c.is_empty() and c.path == own:
			return c
	return {}

# The mapper chosen for a ROM while this game runs, "" = automatic. The
# game's own is "romtype" in its record (the launcher has it too), those of
# ROMs plugged in beside it are in "romtypes", by file.
func chosen_mapper(path: String) -> String:
	var rec := Omni.game_record(game.key)
	if path == own_cart():
		return rec.get("romtype", "")
	return rec.get("romtypes", {}).get(Media.to_record(path), "")

func keep_mapper(path: String, id: String) -> void:
	var rec := Omni.game_record(game.key)
	if path == own_cart():
		rec["romtype"] = id
	else:
		var others: Dictionary = rec.get("romtypes", {})
		if id == "":
			others.erase(Media.to_record(path))
		else:
			others[Media.to_record(path)] = id
		rec["romtypes"] = others
	Omni.save_game_record(game.key, rec)

func mapper_page(slot: String) -> Dictionary:
	return {"title": "%s 매퍼" % Media.slot(slot)[1], "build": func(body: VBoxContainer):
		var c := cart_in(slot)
		if c.is_empty():
			return
		body.add_child(UI.caption(c.path.get_file()))
		Omni.build_mapper_body(body, c.mapper, chosen_mapper(c.path), func(id): set_mapper(slot, id)),
		"related": [["미디어", func():
			pages.reset(root_page())
			pages.push(media_page())]]}

# Put the cartridge in this slot back in with another mapper and reset; the
# other slots stay as they are. The result line can undo it.
func set_mapper(slot: String, id: String, quiet := false) -> void:
	var c := cart_in(slot)
	if c.is_empty():
		return
	var before := chosen_mapper(c.path)
	var r := cmd("%s insert %s%s" % [slot, Media.tcl(c.path), (" -romtype " + id) if id != "" else ""])
	if not r.ok:
		if not quiet:
			pages.result("매퍼를 바꾸지 못했습니다: " + str(r.result))
		return
	cmd("reset")
	reset_pending = false
	keep_mapper(c.path, id)
	if quiet:
		return
	var text := "%s 매퍼: %s · 리셋했습니다" % [Media.slot(slot)[1], Omni.mapper_name(cart_in(slot).get("mapper", id))]
	if not paused:
		show_toast(text)
		return
	pages.reset(root_page())
	pages.push(media_page())
	pages.push(media.slot_page(Media.slot(slot)))
	pages.result(text, [
		["되돌리기", func(): set_mapper(slot, before)], ["계속하기", func(): set_paused(false)]])

# the pages and the work are in game_media.gd
func media_page() -> Dictionary:
	return media.page()

func on_drop(paths: PackedStringArray) -> void:
	if running and is_visible_in_tree():
		media.dropped(paths)

func on_files_received(result: Dictionary) -> void:
	if running:
		media.received(result)

# --- screen ----------------------------------------------------------------

func screen_page() -> Dictionary:
	return {"title": "화면", "build": build_screen, "related": func():
		return [["기계", func(): pages.push(machine_page())],
			["GFX9000 켜기", func(): set_extension("gfx9000", true)] if video_sources().size() <= 1 and not Omni.extension_by_id("gfx9000").is_empty() else null]}

# --- VDP output (V99x8 / V9990) --------------------------------------------
# With a GFX9000 or Video9000 the machine has two video chips; openMSX's
# "videosource" picks which one is on screen (Video9000: as its software
# sets it, V99x8, V9990 or both superimposed).

func video_sources() -> PackedStringArray:
	var r := cmd("openmsx_info setting videosource")
	if not r.ok:
		return PackedStringArray()
	# "enumeration <default> {MSX GFX9000}"
	var at: int = r.result.find("{")
	if at < 0:
		return PackedStringArray()
	return r.result.substr(at + 1).trim_suffix("}").split(" ", false)

func current_source() -> String:
	var r := cmd("set videosource")
	return r.result if r.ok else ""

static func source_label(source: String, short := false) -> String:
	match source:
		"MSX": return "V99x8" if short else "MSX VDP (V99x8)"
		"GFX9000": return "V9990" if short else "GFX9000 (V9990)"
		"Video9000": return "자동" if short else "Video9000 (게임이 고름, 겹쳐 보기)"
	return source

func set_source(source: String) -> void:
	var r := cmd("set videosource " + source)
	if r.ok:
		var rec := Omni.game_record(game.key)
		rec["videosource"] = source
		Omni.save_game_record(game.key, rec)
		show_toast("화면: " + source_label(source))

func show_source(source: String) -> void:
	if source != "" and source in video_sources():
		cmd("set videosource " + source)

# openMSX leaves the output out of a saved state. The game's record keeps
# which one each state was saved with ("state_sources", by state name).
func keep_source(state: String) -> void:
	var source := current_source()
	var rec := Omni.game_record(game.key)
	var kept: Dictionary = rec.get("state_sources", {})
	if source == "" or kept.get(state, "") == source or (video_sources().size() < 2 and not kept.has(state)):
		return
	kept[state] = source
	rec["state_sources"] = kept
	Omni.save_game_record(game.key, rec)

# a state from before 0.4.26 has none kept: the one last chosen for the game
func restore_source(state: String) -> void:
	var rec := Omni.game_record(game.key)
	show_source(rec.get("state_sources", {}).get(state, rec.get("videosource", "")))

func build_screen(body: VBoxContainer) -> void:
	var sources := video_sources()
	if sources.size() > 1:
		body.add_child(UI.section("VDP 출력"))
		var now := current_source()
		var list := []
		for src in sources:
			list.append(UI.chip(source_label(src), src == now, func():
				set_source(src)
				pages.refresh()))
		body.add_child(UI.chips(list))
		body.add_child(UI.caption("두 비디오 칩 중 화면에 낼 것을 고릅니다. 이 게임에 기억해 두고 다음에도 씁니다."))
	if desktop != null:
		desktop.build_window(body, func(): if paused: pages.refresh())
	build_picture_size(body)
	body.add_child(UI.section("화면 효과"))
	var list := []
	for m in SCREEN_MODES:
		list.append(UI.chip(m[1], Omni.settings.screen == m[0], func():
			Omni.settings.screen = m[0]
			Omni.save_settings()
			apply_screen_mode()
			pages.refresh()))
	body.add_child(UI.chips(list))
	body.add_child(UI.caption("선명: 픽셀을 그대로 · 부드럽게: 확대할 때 매끄럽게 · 스캔라인: 브라운관 줄무늬"))
	Omni.build_orientation(body, pages.refresh)

func apply_screen_mode() -> void:
	var mode: String = Omni.settings.get("screen", "sharp")
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	(screen.material as ShaderMaterial).set_shader_parameter("sharp", mode == "sharp")
	(screen.material as ShaderMaterial).set_shader_parameter("scanline", 0.6 if mode == "scanline" else 0.0)

# 화면 크기 and 테두리: two choices that go together in any way (picture.gd)
func build_picture_size(body: VBoxContainer) -> void:
	var mode := Picture.mode()
	var border := Picture.border()
	if size.x > size.y:
		build_landscape(body)
	body.add_child(UI.section("화면 크기"))
	body.add_child(UI.chips(Picture.MODES.map(func(m): return UI.chip(m[1], m[0] == mode, func(): set_picture("picture_size", m[0])))))
	if mode == "tv":
		body.add_child(UI.caption("TV처럼 가로세로 4:3으로, 들어가는 만큼 크게 보여 줍니다."))
	else:
		body.add_child(UI.caption("모든 점을 같은 크기의 정사각형으로 보여 줍니다. TV보다 조금 홀쭉하고, 남는 자리는 검게 둡니다."))
	body.add_child(UI.section("테두리"))
	var list := []
	if mode == "integer":
		list.append(UI.chip("배율에 맞춰", border == "fit", func(): set_picture("picture_border", "fit")))
	for b in Picture.BORDERS:
		list.append(UI.chip(b[1], border == b[0], func(): set_picture("picture_border", b[0])))
	body.add_child(UI.chips(list))
	var area := screen.area_px().size
	if shape == "stack" and full_width:
		area.y = 1 << 16   # the bezel grows with the picture (handheld())
	var plan := Picture.plan(mode, border, area)
	var text := "지금 %d×%d 픽셀에 MSX %d×%d점" % [plan.size.x, plan.size.y, plan.dots.x, plan.dots.y]
	if mode == "integer":
		text = ("지금 %d배, MSX %d×%d점" % [plan.times, plan.dots.x, plan.dots.y]) if plan.times > 0 else "화면이 작아 정수배가 되지 않아서 4:3으로 보여 줍니다"
		var fit := Picture.plan(mode, "fit", area)
		if fit.times > plan.times:
			text += ". '배율에 맞춰'를 고르면 테두리를 줄여 %d배로 커집니다" % fit.times
	body.add_child(UI.caption(text + ". 게임 화면은 256×212점까지이고 그 바깥이 테두리입니다."))
	if size.x <= size.y:
		build_landscape(body)

# first while the phone is held that way
func build_landscape(body: VBoxContainer) -> void:
	if touch == null:
		return
	body.add_child(UI.section("가로 화면"))
	body.add_child(UI.chips([
		UI.chip("액자 안에", not Picture.fit_height(), func(): set_picture("landscape", "frame")),
		UI.chip("세로에 꽉 차게", Picture.fit_height(), func(): set_picture("landscape", "fit"))]))
	body.add_child(UI.caption("세로에 꽉 차게: 액자를 없애고 그림을 화면 높이까지 키웁니다. 조그는 왼쪽 위에 작게 둡니다. 옆으로 긴 화면이 아니면 버튼이 그림 가장자리에 겹칩니다."))

func set_picture(key: String, value: String) -> void:
	if touch != null:
		touch.release_all()   # the controls may move
	Omni.settings[key] = value
	Omni.save_settings()
	handheld()
	screen.queue_redraw()
	pages.refresh()

# --- machine ---------------------------------------------------------------

# Plugs an extension in or out while the game runs (openMSX "ext" and
# "remove_extension"), and keeps the choice for the next start.
# instance: which one goes out, when there are two alike.
func set_extension(id: String, on: bool, instance := "") -> bool:
	if not on and instance == "":
		for e in extension_instances():
			if e[0] == id:
				instance = e[1]
	var r := cmd(("ext " + id) if on else ("remove_extension " + Media.tcl(instance if instance != "" else id)))
	if not r.ok:
		var text: String = r.result
		if text.contains("free cartridge slots"):
			text = "카트리지 슬롯이 모자랍니다. 다른 확장을 빼거나, 런처의 확장 설정에서 고르면 슬롯 확장기가 함께 들어갑니다."
		var fixes := [["확장 빼기", func(): pages.reset(root_page()); pages.push(machine_page())]] if text.contains("슬롯") else []
		pages.refresh()
		pages.result(text, fixes)
		return false
	var rec := Omni.game_record(game.key)
	var exts: Array = Omni.exts_of(rec)
	if on and not id in exts:
		exts.append(id)
		var uses: Dictionary = rec.get("ext_uses", {})
		uses[id] = int(uses.get(id, 0)) + 1
		rec["ext_uses"] = uses
	elif not on:
		exts.erase(id)
		if Omni.is_hdd_extension(id):
			# its hard disk goes with it, else the next start would plug
			# the cartridge back in for it
			Media.forget_hard_disks(rec)
	rec["exts"] = exts
	media.plugged = media.extensions_in()
	Omni.save_game_record(game.key, rec)
	if on:
		Advanced.apply(core)   # what was chosen for its chips
		pages.back()
	else:
		pages.refresh()
	# what the change brings with it (Tauri-era map: "생김", "위험")
	var e := Omni.extension_by_id(id)
	var next := []
	if on:
		reset_pending = true
		next.append(["지금 리셋", do_reset])
		if e.get("cat", "") == "gfx" or id in ["gfx9000", "video9000"]:
			next.append(["VDP 출력", func(): pages.push(screen_page())])
		if Omni.is_hdd_extension(id):
			next.append(["하드디스크", func(): media.open_slot("hda")])
		if e.get("cat", "") == "fdd":
			next.append(["디스크", func(): pages.push(media_page())])
	pages.result(("끼웠습니다: " if on else "뺐습니다: ") + Omni.extension_name(id) + (" · 리셋해야 알아보는 게임이 많습니다" if on else ""), next)
	return true

func add_extension_page(cat := "") -> Dictionary:
	return {"title": "확장 끼우기" if cat == "" else Omni.EXT_GROUPS.get(cat, "확장") + " 끼우기",
		"build": func(body): build_add_extension(body, cat), "related": []}

func build_add_extension(body: VBoxContainer, cat := "") -> void:
	var running_exts := running_extensions()
	body.add_child(UI.caption("누르면 바로 끼웁니다. 다음 시작 때도 켜져 있습니다. 게임에 따라 리셋해야 알아보기도 합니다."))
	var frequent := Omni.frequent_extensions().filter(func(id): return not id in running_exts)
	if not frequent.is_empty():
		body.add_child(UI.section("자주 쓰는 확장"))
		var quick := []
		for id in frequent:
			quick.append(UI.chip(Omni.extension_name(id), false, func(): set_extension(id, true)))
		body.add_child(UI.chips(quick))
	body.add_child(UI.section("모든 확장"))
	var list := []
	for e in Omni.extensions:
		if e.id in running_exts or e.id == Omni.EXPANDER or not Omni.extension_ready(e):
			continue
		if cat != "" and e.get("cat", "") != cat:
			continue
		list.append(e)
	AzIndex.fill(body, list, func(e): return e.get("name", e.code), func(e):
		return UI.row(e.get("name", e.code), "%s · %s%s" % [e.mf, e.type, " · 카트리지 슬롯" if int(e.get("slot", 0)) == 1 else ""], "", func(): set_extension(e.id, true)))

# changing the machine means a new start (a saved state is for one machine)
func game_machine_page(need := "") -> Dictionary:
	var state := {}
	return {"title": {"fdc": "디스크 있는 기종", "mapper": "메모리 넉넉한 기종"}.get(need, "기종 바꾸기"), "build": func(body): build_game_machine(body, need, state), "related": []}

func build_game_machine(body: VBoxContainer, need: String, state: Dictionary) -> void:
	var current: String = cmd("machine_info config_name").result
	var list := Omni.machines.filter(func(m): return Omni.machine_ready(m) and (need == "" or need in m.get("has", [])))
	MachineList.fill(body, pages, state, list, current, "지금",
		"바꾸면 그 기종으로 처음부터 켭니다. 하던 장면은 저장 목록에 \"%s\"으로 남습니다." % SavedStates.MACHINE_NAME, change_machine)

const TRIED := 30000   # ms: a machine only looked at leaves no state

# Leaving the game writes the automatic state again, now of the new machine:
# the scene so far needs a state of its own. Not when the player goes through
# several machines in a row: those starts are worth nothing.
func change_machine(id: String) -> void:
	if id == cmd("machine_info config_name").result:
		pages.back()
		return
	var tried: bool = game.get("tried", false) and Time.get_ticks_msec() - started_at < TRIED
	if not tried:
		var state := SavedStates.free_state(game.key, SavedStates.MACHINE)
		if not cmd("savestate " + state).ok or not has_state(state):
			pages.result("하던 장면을 저장하지 못해 기종을 바꾸지 않았습니다. 저장 공간을 확인해 주세요")
			return
	var rec := Omni.game_record(game.key)
	rec["machine"] = id
	Omni.save_game_record(game.key, rec)
	game["tried"] = true
	game["kept_scene"] = not tried
	restart()

func restart() -> void:
	recording.stop()
	core.stop()
	running = false
	Omni.game_running = false
	restart_requested.emit()

# Sound: how loud, and where it goes (speaker, headphones, Bluetooth, USB)
func audio_page() -> Dictionary:
	var a := Advanced.new(pages, self)
	return {"title": "소리", "build": func(body): build_audio(body, a), "related": func():
		return [["소리 칩별 음량", func(): pages.push(a.chips_page())], ["고급", func(): pages.push(advanced_page())]]}

func sound_now() -> String:
	return "음소거" if is_muted() else str(cmd("set master_volume").result) + "%"

func device_name(d: String) -> String:
	return "기본 (시스템이 고름)" if d == "Default" else d

func build_audio(body: VBoxContainer, a: Advanced) -> void:
	var d := a.find("master_volume")
	var line := HBoxContainer.new()
	var what := UI.label("음량", 16)
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(what)
	var now := UI.label(Advanced.value_text(d), 22)
	now.autowrap_mode = TextServer.AUTOWRAP_OFF
	line.add_child(now)
	body.add_child(line)
	var bar := UI.slider(d.get("min", 0.0), d.get("max", 100.0), 1.0, float(d.value))
	bar.value_changed.connect(func(v):
		a.put(d, str(int(v)))
		now.text = Advanced.value_text(d))
	body.add_child(bar)
	var off := is_muted()
	body.add_child(UI.row("음소거", "", "", func():
		set_muted(not off)
		pages.refresh(), UI.toggle(off)))
	body.add_child(UI.row("출력 장치", device_name(AudioServer.output_device), "", func(): pages.push(device_page())))
	body.add_child(UI.row("소리가 안 날 때", "시험음으로 어디서 끊기는지 찾기", "", func(): pages.push(sound_check_page())))

func device_page() -> Dictionary:
	return {"title": "출력 장치", "build": func(body: VBoxContainer):
		var devices := AudioServer.get_output_device_list()
		if devices.size() <= 1:
			body.add_child(UI.caption("이 기기에서는 고를 수 있는 출력 장치가 없습니다. 시스템이 고른 장치(Default)로 나갑니다."))
		for d in devices:
			body.add_child(UI.row(device_name(d), "", "지금" if d == AudioServer.output_device else "", func():
				AudioServer.output_device = d
				Omni.settings["audio_device"] = d
				Omni.save_settings()
				pages.refresh()))}

func audio_summary() -> String:
	if core == null:
		return "코어 없음"
	var a: Dictionary = core.get_audio_stats()
	var rate: float = max(1.0, a.sample_rate)
	return "코어가 보낸 소리 %.1f초 · 가장 큰 소리 %d%% · 앱으로 넘김 %.1f초 · 넘치거나 버림 %.1f초 · 코어 %d Hz · 앱 출력 %d Hz · 장치 %s · 음량 %s" % [
		a.frames_in / rate, int(a.peak * 100 / 32768), a.frames_pushed / rate, a.frames_dropped / rate,
		int(a.sample_rate), int(AudioServer.get_mix_rate()), AudioServer.output_device,
		cmd("set master_volume").result if running else "-"]

func core_tone() -> void:
	# PSG channel A, 1 second (the core's own sound chip)
	cmd("debug write {PSG regs} 0 100; debug write {PSG regs} 1 0; debug write {PSG regs} 7 0xBE; debug write {PSG regs} 8 15")
	get_tree().create_timer(1.0).timeout.connect(func(): if running: cmd("debug write {PSG regs} 8 0"))

func app_tone() -> void:
	# 440 Hz for a second, made by the app alone (no core)
	var p := AudioStreamPlayer.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = 44100
	gen.buffer_length = 1.2
	p.stream = gen
	add_child(p)
	p.play()
	var pb := p.get_stream_playback() as AudioStreamGeneratorPlayback
	var buf := PackedVector2Array()
	buf.resize(44100)
	for i in 44100:
		var v := sin(TAU * 440.0 * i / 44100.0) * 0.3
		buf[i] = Vector2(v, v)
	pb.push_buffer(buf)
	get_tree().create_timer(1.3).timeout.connect(p.queue_free)

# what reaches the app from the core, and two test tones (one through the
# core, one straight from the app) to tell where sound stops
func sound_check_page() -> Dictionary:
	return {"title": "소리가 안 날 때", "build": build_sound_check, "related": [["출력 장치", func(): pages.push(device_page())], ["진단 기록", func(): show_diagnostics("진단 기록")]]}

func build_sound_check(body: VBoxContainer) -> void:
	if is_muted():
		body.add_child(UI.reason("음소거되어 있습니다.", [["소리 켜기", func():
			set_muted(false)
			pages.refresh()]]))
	body.add_child(UI.section("시험음 (1초)"))
	body.add_child(UI.chips([
		UI.chip("게임기 소리 칩", false, func():
			var here := pages.stack.duplicate()
			set_paused(false)
			core_tone()
			get_tree().create_timer(1.2).timeout.connect(func():
				set_paused(true)
				pages.stack = here
				pages.refresh()
				pages.result("게임기 소리 칩 시험: 들렸으면 소리는 정상이고 게임이 조용한 것입니다", []))),
		UI.chip("앱 직접", false, func():
			app_tone()
			pages.result("앱 직접 시험: 이것만 들리면 코어에서 소리가 오지 않는 것입니다", []))]))
	body.add_child(UI.caption("둘 다 안 들리면 기기 음량(미디어)이나 출력 장치를 확인해 주세요. 진단 기록에도 이 상태가 들어갑니다."))
	body.add_child(UI.section("지금 상태"))
	body.add_child(UI.label(audio_summary(), 14, UI.FG2))

func machine_page() -> Dictionary:
	return {"title": "기계", "build": build_machine, "related": func():
		return [["미디어", func(): pages.push(media_page())],
			["화면", func(): pages.push(screen_page()), "VDP " + source_label(current_source(), true)] if video_sources().size() > 1 else null,
			["소리", func(): pages.push(audio_page())],
			["고급", func(): pages.push(advanced_page())]]}

# extensions running now (ids; the game's own media are left out)
func running_extensions() -> Array:
	return extension_instances().map(func(e): return e[0])

# [id, openMSX's name for this one]: the second of two alike is "scc+ (1)"
func extension_instances() -> Array:
	var r := cmd("join [list_extensions] \\n")
	if not r.ok:
		return []
	var number := RegEx.create_from_string(" \\(\\d+\\)$")
	var out := []
	for name in r.result.split("\n", false):
		var id := number.sub(name, "")
		if not Omni.extension_by_id(id).is_empty() or id == Omni.EXPANDER:
			out.append([id, name])
	return out

func build_machine(body: VBoxContainer) -> void:
	var name := cmd("machine_info config_name")
	body.add_child(UI.row("기종", Omni.machine_name(name.result) if name.ok else "-", "바꾸기", func(): pages.push(game_machine_page())))
	body.add_child(UI.section("끼운 확장"))
	var running_exts := extension_instances()
	if running_exts.is_empty():
		body.add_child(UI.caption("끼운 확장이 없습니다."))
	var doubles := running_exts.map(func(e): return e[0])
	for e in running_exts:
		var id: String = e[0]
		if id == Omni.EXPANDER:
			body.add_child(UI.row(Omni.extension_name(id), "카트리지 슬롯을 늘리려고 앱이 끼운 것"))
			continue
		var out := UI.label("빼기", 14, UI.FG2)
		out.autowrap_mode = TextServer.AUTOWRAP_OFF
		out.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		out.mouse_filter = Control.MOUSE_FILTER_IGNORE
		body.add_child(UI.row(Omni.extension_name(id), media.slot_of(e[1]) if doubles.count(id) > 1 else "", "", func(): set_extension(id, false, e[1]), out))
	body.add_child(UI.row("확장 끼우기", "자주 쓰는 확장, 모든 확장", "", func(): pages.push(add_extension_page())))

func slots_page() -> Dictionary:
	return {"title": "슬롯 보기", "build": func(body: VBoxContainer):
		var slots := cmd("slotmap")
		body.add_child(UI.label(slots.result if slots.ok else "슬롯을 읽지 못했습니다.", 13, UI.FG2)),
		"related": [["미디어", func(): pages.push(media_page())], ["기계", func(): pages.push(machine_page())]]}

var jog_fits := false   # the slider has its place in this layout

# held sideways, 세로에 꽉 차게: the picture takes the whole height of the
# screen, the pad and the buttons move out to the sides, and the jog shuttle
# shrinks to a strip above the pad. On a screen not wide enough for all that
# the (translucent) controls lie over the picture's edges.
func fit_height() -> void:
	# a little wider than 4:3, so that rounding does not cost the height a pixel
	var w := minf(size.x, ceilf(size.y * 4.0 / 3.0) + 2.0)
	var side := floorf((size.x - w) / 2.0)
	for c: Control in [bezel, screen]:
		c.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		c.position = Vector2(side, 0)
		c.size = Vector2(size.x - side * 2, size.y)
	touch.side_width = maxf(1.0, side)
	touch.tight = true
	touch.layout()
	if jog_fits:
		jog.small = true
		jog.place(Rect2(8 + Omni.safe().x, 8, clampf(side - 16, JogShuttle.SMALL_MIN, JogShuttle.SMALL_MAX), JogShuttle.HEIGHT - 8))
	disks.place(false, side, JogShuttle.HEIGHT + 12.0 if jog_fits else 16.0)

# --- where everything goes --------------------------------------------------
# By the room there is, not by the device: a phone, a tablet, a foldable open
# or closed, half a screen. The controls keep a thumb's size (TouchPad.unit_for)
# and never lie over the picture, except in 세로에 꽉 차게 where that was chosen.
#
#   full   nothing but the picture (a computer, or a gamepad held sideways)
#   fit    세로에 꽉 차게
#   side   the picture in the middle, the controls left and right of it
#   stack  the picture on top, then the console body, then the controls
#   wide   the picture on top, below it the console body between the pad and
#          the buttons (an iPad held sideways, a foldable opened)

const EDGE := 18.0         # from the edge of the screen to the bezel
const FRAME := 14.0        # of the bezel around the picture
const BODY_LEAST := 284.0  # the console body needs this width (a phone 320 wide)
var shape := "side"
var full_width := true     # stack: the picture is as wide as the screen allows

# the bezel starts here: the picture itself clear of the camera
func edge_top() -> float:
	return maxf(EDGE, Omni.safe().y - FRAME + 2.0)

func panel_open() -> bool:
	return Omni.settings.get("portrait_panel", "") != ""

func pick_shape() -> String:
	if touch == null or (not is_upright() and not touch_shown()):
		return "full"
	if size.x > size.y and Picture.fit_height():
		return "fit"
	if is_upright():
		return "stack"
	var side: Dictionary = plan_side()
	var wide := plan_wide()
	# the console body's keys are worth a slightly smaller picture
	if wide.is_empty() or (size.x > size.y and wide.width < side.width * (0.9 if size.y >= 600 else 1.0)):
		return "side"
	return "stack" if panel_open() else "wide"

# the sizes of the controls to try, the largest first
func units() -> Array:
	var most := TouchPad.unit_for(size)
	var out := [most]
	for x in [0.95, 0.9, 0.85, 0.8]:
		out.append(maxf(TouchPad.UNIT_LEAST, most * x))
	return out

func plan_side() -> Dictionary:
	var safe := Omni.safe()
	var edge := maxf(safe.x, safe.z)
	var top := 10.0 if jog_fits else FRAME
	var under := JogShuttle.HEIGHT if jog_fits else FRAME
	var high := size.y - maxf(EDGE, safe.y + safe.w) - top - under
	var best := {}
	for u: float in units():
		var w := minf(high * 4.0 / 3.0, size.x - 2.0 * (edge + u * 3.2 + 16.0) - FRAME * 2)
		if best.is_empty() or w > best.width + 0.5:
			best = {"width": w, "unit": u, "top": top, "under": under}
	return best

func place_side(p: Dictionary) -> void:
	# landscape (theme 4, wide): picture in a bezel in the middle,
	# the pad on the left and A/B on the right side of the body; the jog
	# shuttle sits in the bezel's lower edge
	var ph: float = p.width * 0.75
	var box := Vector2(p.width + FRAME * 2, ph + p.top + p.under)
	bezel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	var safe := Omni.safe()
	bezel.position = Vector2((size.x - box.x) / 2.0, safe.y + (size.y - safe.y - safe.w - box.y) / 2.0)
	bezel.size = box
	touch.most = p.unit
	touch.lift = clampf((size.y - 480.0) * 0.15, 0.0, 110.0)
	touch.side_width = maxf(1.0, bezel.position.x)
	touch.tight = bezel.position.x - maxf(touch.inset.x, touch.inset.z) < p.unit * 3.9
	touch.layout()
	screen.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	screen.position = bezel.position + Vector2(FRAME, p.top)
	screen.size = Vector2(p.width, ph)
	if jog_fits:
		jog.place(Rect2(screen.position.x, screen.position.y + ph + 4, p.width, JogShuttle.HEIGHT - 8))
	disks.place(false, bezel.position.x, 16.0)

# where the controls are with this unit when they stand below the picture
func try_below(unit: float, wide: bool) -> void:
	touch.most = unit
	touch.lift = 0.0
	touch.side_width = 0.0
	touch.tight = false
	touch.room = unit * 4.6 if wide else 0.0
	touch.layout()

func plan_wide() -> Dictionary:
	ensure_console()
	var out := {}
	for u: float in units():
		try_below(u, true)
		var room := touch.buttons_left() - touch.pad_right() - 16.0
		if room < BODY_LEAST:
			continue
		var body_high := console.strip.get_combined_minimum_size().y + 24.0 + (JogShuttle.HEIGHT if jog_fits else 0.0)
		var under := maxf(size.y - touch.top_y(), body_high + 8.0 + Omni.safe().w)
		var high := size.y - under - edge_top() - FRAME * 2 - 8.0
		var w := minf(high * 4.0 / 3.0, size.x - EDGE * 2 - FRAME * 2)
		if out.is_empty() or w > out.width + 0.5:
			out = {"width": w, "unit": u, "body": body_high}
	return out

func place_wide(p: Dictionary) -> void:
	try_below(p.unit, true)
	frame_top(p.width, p.width * 0.75)
	console.left = touch.pad_right() + 8.0
	console.right = size.x - touch.buttons_left() + 8.0
	var end := bezel.position.y + bezel.size.y
	# in the middle of the height that is left
	var y: float = end + maxf(0.0, (size.y - Omni.safe().w - end - p.body) / 2.0)
	if jog_fits:
		jog.place(Rect2(console.left, y + 6, size.x - console.left - console.right, JogShuttle.HEIGHT))
		y += JogShuttle.HEIGHT
	make_way(false, false)
	console.place.call_deferred(y, size.y)

# the bezel at the top with the picture in it
func frame_top(w: float, h: float) -> void:
	bezel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	bezel.size = Vector2(w, h) + Vector2(FRAME, FRAME) * 2
	bezel.position = Vector2(roundf((size.x - bezel.size.x) / 2.0), edge_top())
	screen.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	screen.position = bezel.position + Vector2(FRAME, FRAME)
	screen.size = Vector2(w, h)

# The first way that has room, from the best to the least: with everything;
# smaller controls; a slightly smaller picture. The jog shuttle goes before
# much of the picture does, and an open keyboard takes the place of the pad,
# then of the corner keys. {unit, picture, jog, pad, corners, key}
func plan_stack(full_high: float) -> Dictionary:
	var from := edge_top() + FRAME * 2
	var floor_y := size.y - Omni.safe().w
	var ways := []   # [pad, corners, jog, how small the picture may get, height of the keys]
	var jogs := [true, false] if jog_fits else [false]
	if not panel_open():
		for j in jogs:
			ways.append([touch_shown(), true, j, 0.85, ConsoleBody.KEY_H])
		ways.append([touch_shown(), true, false, 0.4, ConsoleBody.KEY_H])
	else:
		if touch_shown():
			for j in jogs:
				ways.append([true, true, j, 1.0, ConsoleBody.KEY_H])
			ways.append([true, true, false, 0.9, ConsoleBody.KEY_H])
		for corners in [true, false]:
			for j in jogs:
				ways.append([false, corners, j, 1.0, ConsoleBody.KEY_H])
		ways.append([false, false, false, 1.0, ConsoleBody.KEY_H_LEAST])
		ways.append([false, true, false, 0.7, ConsoleBody.KEY_H])
		ways.append([false, true, false, 0.55, 32.0])
		ways.append([false, false, false, 0.4, ConsoleBody.KEY_H_LEAST])
	var last := {}
	for w in ways:
		var part := 1.0
		while part >= w[3] - 0.001:
			for u: float in (units() if w[0] else [TouchPad.unit_for(size)]):
				try_below(u, false)
				var bottom := touch.top_y() if w[0] else (floor_y - 72.0 if w[1] else floor_y)
				var top: float = from + full_high * part + (10 + JogShuttle.HEIGHT if w[2] else 0.0)
				last = {"unit": u, "part": part, "jog": w[2], "pad": w[0], "corners": w[1], "bottom": bottom, "top": top}
				if console.fits(top, bottom, w[4]):
					return last
			part -= 0.05
	return last

func place_stack() -> void:
	ensure_console()
	var w := size.x - (EDGE + FRAME) * 2
	# as high as the picture gets at this width
	var high := ceilf(screen.height_for(EDGE + FRAME, w))
	var p := plan_stack(high)
	full_width = p.part > 0.999
	try_below(p.unit, false)
	if p.pad and size.x >= 600:
		# a tall tablet: not in the very corners, but where the thumbs are
		touch.lift = clampf((p.bottom - p.top - 12.0 - console.strip.get_combined_minimum_size().y - (console.panel_height() + 18.0 if panel_open() else 0.0)) * 0.3, 0.0, 110.0)
		touch.layout()
		p.bottom = touch.top_y()
	frame_top(w if full_width else minf(w, ceilf(high * p.part * 4.0 / 3.0)), high * p.part)
	console.left = maxf(EDGE, Omni.safe().x + 8.0)
	console.right = maxf(EDGE, Omni.safe().z + 8.0)
	make_way(touch_shown() and not p.pad, not p.corners)
	jog_fits = p.jog
	if jog != null:
		jog.visible = jog_fits and not paused
		if jog_fits:
			jog.place(Rect2(console.left, bezel.position.y + bezel.size.y + 10, size.x - console.left - console.right, JogShuttle.HEIGHT))
	console.place.call_deferred(p.top, p.bottom)

func ensure_console() -> void:
	if console != null:
		return
	console = ConsoleBody.new(self)
	console.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(console)
	move_child(console, touch.get_index())
	console.visible = false

func handheld() -> void:
	recording.settle.call_deferred()   # when all else has its place
	place_sheet()
	jog_fits = jog != null and JogShuttle.enabled()
	if touch != null:
		touch.inset = Omni.safe()
		touch.most = 0.0
		touch.lift = 0.0
		touch.room = 0.0
	shape = pick_shape()
	var full := shape == "full"
	jog_fits = jog_fits and not full
	body.visible = not full
	bezel.visible = not full
	if jog != null:
		jog.small = false
		jog.visible = (jog_fits or touch == null) and not paused
	if console != null:
		console.visible = is_portrait() and not paused
	if not is_portrait():
		make_way(false, false)
	place_rotate_button()
	disks.update()   # its key: in the corner or on the body
	match shape:
		"full":
			screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			disks.place(true, 0.0, 0.0)
			place_strip()
		"fit":
			fit_height()
		"side":
			place_side(plan_side())
		"wide":
			place_wide(plan_wide())
		"stack":
			place_stack()

# The menu: as wide as is good to read, and on the first page as high as what
# is on it, so that nothing is cut off and no empty half is left. The other
# pages get the full height of a short screen (phone held sideways).
const SHEET_MOST := 760.0

func place_sheet() -> void:
	if sheet == null or size.y <= 0.0:
		return
	var safe := Omni.safe()
	var st := sheet.get_theme_stylebox("panel") as StyleBoxFlat
	if st.content_margin_bottom != 16 + safe.w:
		st.content_margin_bottom = 16 + safe.w
	var high := size.y * 0.97 - safe.y
	if pages.depth() <= 1:
		high = minf(high, pages.full_height() + sheet.get_theme_stylebox("panel").get_minimum_size().y)
	elif size.y >= 600:
		# another page's list scrolls anyway: the same height for all of them
		high = minf(high, maxf(size.y * 0.58, 520.0))
	var wide := size.x if size.x < 900.0 or size.y < 600.0 else SHEET_MOST
	sheet.anchor_left = 0.5; sheet.anchor_right = 0.5
	sheet.offset_left = -wide / 2.0; sheet.offset_right = wide / 2.0
	sheet.anchor_top = 1; sheet.anchor_bottom = 1
	sheet.offset_top = -high; sheet.offset_bottom = 0
	sheet_grip.anchor_top = 1; sheet_grip.anchor_bottom = 1
	sheet_grip.offset_top = 6 - high; sheet_grip.offset_bottom = 11 - high
