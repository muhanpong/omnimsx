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
var core: MsxCore
var screen: TextureRect
var body: Control
var bezel: Panel
var console: ConsoleBody
var menu_button: Button
var rotate_button: Button   # phones only
var was_portrait := false
var menu_layer: Control
var sheet: PanelContainer
var pages: PageStack
var status_label: Label
var toast: Label
var playback: AudioStreamGeneratorPlayback
var paused := false
var acc := 0.0
var running := false
var touch: TouchPad
var gamepad: Gamepad
var pad_in_use := false   # a real gamepad plays; the touch pad steps aside
var frames_run := 0
var diag_shown := false

func _init(g: Dictionary) -> void:
	game = g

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
	screen = TextureRect.new()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/screen.gdshader")
	screen.material = mat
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
	Hold.attach(menu_button, func(): return [
		["빠른 저장", func():
			var r := cmd("savestate " + quick_name())
			show_toast("저장했습니다" if r.ok else "저장 실패")],
		["빠른 불러오기", func():
			if not FileAccess.file_exists(Omni.user_dir + "/savestates/" + quick_name() + ".oms"):
				show_toast("저장된 상태가 없습니다")
				return
			cmd("savestate " + game.key + "_undo")
			var r := cmd("loadstate " + quick_name())
			show_toast("불러왔습니다 (메뉴에서 되돌리기)" if r.ok else "불러오지 못했습니다")],
		["리셋", do_reset],
		["나가기", exit_game]])
	add_child(menu_button)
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
	toast.autowrap_mode = TextServer.AUTOWRAP_OFF   # one line; wrapping at width 0 stood it on end
	add_child(toast)

	build_sheet()
	get_window().files_dropped.connect(on_drop)
	# the first start unpacks openMSX's files (seconds on a phone): show
	# that something is happening before the core holds the main thread
	show_toast("준비 중…")
	await get_tree().process_frame
	await get_tree().process_frame
	if is_inside_tree():
		start_core()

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
	if get_window().files_dropped.is_connected(on_drop):
		get_window().files_dropped.disconnect(on_drop)
	if running:
		# window closed or app quit with the game on: keep it like "나가기"
		cmd("savestate " + Omni.autosave_name(game.key))
		core.stop()
		running = false
	Omni.game_running = false

func _notification(what: int) -> void:
	if not running:
		return
	if what == NOTIFICATION_APPLICATION_PAUSED:
		# Android may end a background app without a word: save the game
		# now, write it back to the folder, and mark the record so a
		# process ended out there is not shown as a crash
		if not paused:
			set_paused(true)
		cmd("savestate " + Omni.autosave_name(game.key))
		core.note("*** backgrounded")
		Omni.sync_up()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		core.note("*** foreground")

var started_at := 0

func start_core() -> void:
	started_at = Time.get_ticks_msec()
	core = MsxCore.new()
	add_child(core)
	Omni.core_env()
	var rec: Dictionary = Omni.game_record(game.key)
	core.clear_options()
	core.set_option("openmsx_machine", Omni.machine_of(rec))
	var machine: String = Omni.machine_of(rec)
	var exts: Array = Omni.start_extensions(game.kind, machine, Omni.exts_of(rec))
	for i in exts.size():
		core.set_option("openmsx_ext%d" % (i + 1), exts[i])
	var content := ""
	if game.files.is_empty():
		content = copy_out("res://content/hello.rom", Omni.data_dir + "/content/hello.rom")
	else:
		content = game.files[0]
	DirAccess.make_dir_recursive_absolute(Omni.user_dir + "/logs")
	core.set_crash_file(Omni.crash_log_path())
	var ok := core.start(core_path(), content, Omni.data_dir + "/system", Omni.data_dir + "/saves")
	if not ok:
		show_diagnostics("게임을 시작하지 못했습니다")
		return
	running = true
	Omni.game_running = true
	if Omni.game_record(game.key).get("romtype", "") != "":
		set_mapper(Omni.game_record(game.key).romtype, true)
	toast.visible = false   # "준비 중"
	if DisplayServer.is_touchscreen_available() or OS.get_environment("OMNIMSX_TOUCH") != "":
		touch = TouchPad.new(core)
		add_child(touch)
		move_child(touch, screen.get_index() + 1)
	gamepad = Gamepad.new(core)
	gamepad.touch = touch
	add_child(gamepad)
	gamepad.connected.connect(func(pad_name): use_gamepad(true, "게임패드 연결: " + pad_name))
	gamepad.disconnected.connect(func(): use_gamepad(false, "게임패드 연결이 끊겼습니다"))
	gamepad.used.connect(func(): use_gamepad(true))
	gamepad.menu_pressed.connect(func(): set_paused(not paused))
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
	var missing := exts.filter(func(id): return not id in running_exts)
	var cfg := cmd("machine_info config_name")
	if cfg.ok and cfg.result != machine:
		show_toast("기종을 켜지 못해 C-BIOS로 시작했습니다 (기계 > 진단 기록)")
	elif not missing.is_empty():
		show_toast("확장 %d개를 켜지 못했습니다: %s" % [missing.size(), ", ".join(missing.map(func(id): return Omni.extension_name(id)))])
	# the VDP output last chosen for this game, if the chips are there
	var source: String = rec.get("videosource", "")
	if source != "" and source in video_sources():
		cmd("set videosource " + source)
	if game.get("resume", false):
		var r: Dictionary = core.command("loadstate " + Omni.autosave_name(game.key))
		show_toast("이어서 합니다" if r.ok else "이어 하기 파일을 읽지 못했습니다")

func core_path() -> String:
	if OS.get_environment("OMNIMSX_CORE") != "":
		return OS.get_environment("OMNIMSX_CORE")
	if OS.get_name() == "Android":
		return "libopenmsx_libretro.so"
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

func cmd(tcl: String) -> Dictionary:
	return core.command(tcl) if running else {"ok": false, "result": ""}

# --- frames and input ------------------------------------------------------

var shader_size := Vector2.ZERO

func _process(delta: float) -> void:
	if not running or paused:
		return
	acc += delta
	var step := 1.0 / core.get_fps()
	var n := 0
	gamepad.poll()
	while acc >= step and n < 4:
		var t := Time.get_ticks_usec()
		core.run_frame()
		perf_note(Time.get_ticks_usec() - t)
		frames_run += 1
		acc -= step
		n += 1
	if acc > step:
		acc = 0.0
	if screen.texture == null and core.get_texture():
		screen.texture = core.get_texture()
	if screen.texture != null:
		# the picture size changes (resolution, PAL/NTSC, machine info)
		var size := Vector2(core.get_frame_size())
		if size != shader_size:
			shader_size = size
			(screen.material as ShaderMaterial).set_shader_parameter("src_size", size)
	if screen.texture == null and frames_run >= 180 and not diag_shown:
		show_diagnostics("3초가 지나도 화면이 오지 않습니다")
	elif frames_run == 0 and not diag_shown and Time.get_ticks_msec() - started_at > 3000:
		show_diagnostics("코어가 프레임을 돌리지 않습니다")

# --- performance -----------------------------------------------------------
# How long the core takes per MSX frame (retro_run), measured on this device:
# the budget is one frame, 16.7 ms at 60 Hz (20 ms PAL).

var perf_sum := 0
var perf_count := 0
var perf_worst := 0
var perf_slow := 0       # frames over the budget
var perf_started := 0

func perf_note(us: int) -> void:
	perf_sum += us
	perf_count += 1
	perf_worst = max(perf_worst, us)
	if us > 1000000.0 / core.get_fps():
		perf_slow += 1

func perf_reset() -> void:
	perf_sum = 0
	perf_count = 0
	perf_worst = 0
	perf_slow = 0
	perf_started = Time.get_ticks_msec()

func perf_summary() -> String:
	if perf_count == 0:
		return "아직 잰 프레임이 없습니다"
	var budget := 1000.0 / core.get_fps()
	var avg := perf_sum / float(perf_count) / 1000.0
	return "프레임당 평균 %.2f ms · 가장 느린 %.2f ms · 한 프레임 시간(%.1f ms)의 %d%% · 넘친 프레임 %d/%d · 화면 %d fps" % [
		avg, perf_worst / 1000.0, budget, int(avg / budget * 100.0), perf_slow, perf_count, Engine.get_frames_per_second()]

func perf_page() -> Dictionary:
	return {"title": "성능", "build": func(body: VBoxContainer):
		var name := cmd("machine_info config_name")
		body.add_child(UI.caption("기종 %s · 확장 %s" % [Omni.machine_name(name.result) if name.ok else "-", ", ".join(running_extensions().map(func(id): return Omni.extension_name(id))) if not running_extensions().is_empty() else "없음"]))
		var l := UI.label(perf_summary(), 15, UI.FG)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(l)
		body.add_child(UI.caption("코어가 MSX 한 프레임을 만드는 데 걸린 시간입니다. 100%를 넘으면 느려지거나 소리가 끊깁니다."))
		body.add_child(UI.chips([UI.chip("게임하며 10초 재기", false, perf_run)])),
		"related": [["소리", func(): pages.push(audio_page())], ["진단 기록", func(): show_diagnostics("진단 기록")]]}

func perf_run() -> void:
	set_paused(false)
	perf_reset()
	show_toast("10초 동안 재는 중", 2.0)
	get_tree().create_timer(10.0).timeout.connect(func():
		if not running:
			return
		set_paused(true)
		pages.push(perf_page())
		pages.result("10초 측정 끝", []))

# --- diagnostics -----------------------------------------------------------
# What the core said, on screen and in the user folder (logs/), so a tester
# can send it without logcat.

func diagnostics_text() -> String:
	var lines := PackedStringArray()
	lines.append("OmniMSX %s, %s" % [ProjectSettings.get_setting("application/config/version", ""), OS.get_name()])
	lines.append("core: " + core_path())
	lines.append("running: %s, frames: %d, fps: %.2f, frame: %s" % [running, frames_run, core.get_fps() if core else 0.0, str(core.get_frame_size()) if core else "-"])
	lines.append("machine: " + str(Omni.machine_of(Omni.game_record(game.key))))
	lines.append("audio: " + audio_summary())
	lines.append("perf: " + perf_summary())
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
			WorkerThreadPool.add_task(func(): android.syncUpFolder(dir, "logs"))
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

# Android back: opens the menu; in the menu it goes back a page, and from
# the first page back to the game.
func go_back() -> void:
	if not paused:
		set_paused(true)
	else:
		pages.back()

func _unhandled_input(event: InputEvent) -> void:
	if not running:
		return
	if event is InputEventKey and not event.echo:
		if event.keycode == KEY_F10 and event.pressed:
			set_paused(not paused)
			get_viewport().set_input_as_handled()
			return
		if not paused:
			core.key_event(event.keycode, event.pressed)
			get_viewport().set_input_as_handled()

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
	return mode == "show" or (mode == "auto" and is_portrait())

func is_portrait() -> bool:
	return touch != null and size.y > size.x * 1.2

# --- turning the screen ----------------------------------------------------

func turn_screen() -> void:
	pick_orientation("landscape" if size.y > size.x else "portrait")

func pick_orientation(mode: String) -> void:
	Omni.set_orientation(mode)
	show_toast({"landscape": "가로로 고정했습니다", "portrait": "세로로 고정했습니다"}.get(mode, "휴대폰을 돌리는 대로 따라갑니다"))

# portrait: beside the menu button, under A/B; sideways: the top right
# corner, clear of the thumb
func place_rotate_button() -> void:
	if rotate_button == null:
		return
	var up := size.y > size.x
	var x := -124.0 if up else -64.0
	var y := -64.0 if up else 16.0
	rotate_button.anchor_left = 1; rotate_button.anchor_right = 1
	rotate_button.anchor_top = 1 if up else 0
	rotate_button.anchor_bottom = rotate_button.anchor_top
	rotate_button.offset_left = x; rotate_button.offset_right = x + 48
	rotate_button.offset_top = y; rotate_button.offset_bottom = y + 48

func on_resized() -> void:
	var up := size.y > size.x
	if up != was_portrait:
		was_portrait = up
		# the controls move away from under the fingers: let go of all keys
		if touch != null:
			touch.release_all()
		if console != null:
			console.release_sticky()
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
		touch.visible = touch_shown() and not paused
	handheld()

func _input(event: InputEvent) -> void:
	if not running or paused or touch == null or touch_shown():
		return
	if event is InputEventScreenTouch and event.pressed:
		if menu_button.get_global_rect().has_point(event.position):
			return
		if rotate_button != null and rotate_button.get_global_rect().has_point(event.position):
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
	handheld.call_deferred()
	pages = PageStack.new()
	pages.allow_back_on_root = true
	pages.emptied.connect(func(): set_paused(false))
	status_label = UI.caption("")
	status_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	status_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pages.header_extra(status_label)
	sheet.add_child(pages)

func root_page() -> Dictionary:
	return {"title": game.title, "build": build_root,
		"related": func():
			var exts := running_extensions().filter(func(id): return id != Omni.EXPANDER)
			var disk := cmd("diska")
			return [["미디어", func(): pages.push(media_page()), ("디스크 " + current_of(disk.result)) if disk.ok else ""],
				["화면", func(): pages.push(screen_page()), screen_mode_name()],
				["기계", func(): pages.push(machine_page()), ("확장 %d개" % exts.size()) if not exts.is_empty() else ""],
				["조작", func(): pages.push(controls_page()), PAD_STYLES.get(Omni.settings.get("pad", "dpad"), "")]]}

const PAD_STYLES := {"dpad": "십자키", "stick": "아날로그 스틱"}

# Touch controls: the left pad as a D-pad or an analog-style stick (both
# give the MSX joystick its 8 directions)
func controls_page() -> Dictionary:
	return {"title": "조작", "build": func(body: VBoxContainer):
		body.add_child(UI.section("왼쪽 패드"))
		var items := []
		for id in PAD_STYLES:
			items.append(UI.chip(PAD_STYLES[id], Omni.settings.get("pad", "dpad") == id, func():
				Omni.settings.pad = id
				Omni.save_settings()
				if touch != null:
					touch.queue_redraw()
				pages.refresh()))
		body.add_child(UI.chips(items))
		body.add_child(UI.caption("어느 쪽이든 MSX 조이스틱의 8방향으로 들어갑니다. 스틱은 엄지를 따라 움직입니다."))
		if touch == null:
			body.add_child(UI.caption("터치 화면에서만 보입니다."))
		body.add_child(UI.section("게임패드 (블루투스 · USB)"))
		var pads := gamepad.summary() if gamepad != null else ""
		body.add_child(UI.caption(("연결됨: " + pads) if pads != "" else "연결된 게임패드가 없습니다. 휴대폰이나 PC의 블루투스 설정에서 먼저 연결해 주세요."))
		body.add_child(UI.caption("방향키나 왼쪽 스틱 = 방향, A·X = 트리거 A, B·Y = 트리거 B, START = 메뉴. MSX 조이스틱 1번으로 들어갑니다."))
		body.add_child(UI.caption("메뉴에서: " + PadNav.HINT))
		if touch != null:
			var view: String = Omni.settings.get("gamepad_view", "auto")
			body.add_child(UI.section("게임패드를 쓸 때 화면 패드"))
			body.add_child(UI.chips([
				UI.chip("세로만 표시", view == "auto", func(): set_gamepad_view("auto")),
				UI.chip("항상 표시", view == "show", func(): set_gamepad_view("show")),
				UI.chip("숨기기", view == "hide", func(): set_gamepad_view("hide"))]))
			body.add_child(UI.caption("표시하면 게임패드로 누른 방향과 버튼에 불이 들어옵니다. 숨겨도 게임 화면을 누르면 다시 나옵니다."))
		body.add_child(UI.section("세로 화면 몸체"))
		var panel_now: String = Omni.settings.get("portrait_panel", "")
		body.add_child(UI.chips([
			UI.chip("접어 두기", panel_now == "", func(): set_portrait_panel("")),
			UI.chip("빠른 메뉴 펼침", panel_now == "menu", func(): set_portrait_panel("menu")),
			UI.chip("키보드 펼침", panel_now == "keys", func(): set_portrait_panel("keys"))])),
		"related": [["화면", func(): pages.push(screen_page())], ["소리", func(): pages.push(audio_page())]]}

func set_gamepad_view(mode: String) -> void:
	Omni.settings.gamepad_view = mode
	Omni.save_settings()
	update_controls()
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
	# wraps on narrow (portrait) screens
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 10)
	row.add_theme_constant_override("v_separation", 10)
	row.add_child(UI.tile("play", "계속하기", true, func(): set_paused(false)))
	row.add_child(UI.tile("save", "상태 저장", false, do_save))
	row.add_child(UI.tile("load", "불러오기", false, do_load))
	# a dot while something waits for a reset (an extension plugged in)
	row.add_child(UI.tile("reset", "리셋 •" if reset_pending else "리셋", false, do_reset))
	var sources := video_sources()
	if sources.size() > 1:
		# GFX9000 / Video9000 plugged in: one tap goes to the next output
		row.add_child(UI.tile("monitor", "VDP: " + source_label(current_source(), true), false, func():
			var i := sources.find(current_source())
			set_source(sources[(i + 1) % sources.size()])
			set_paused(false)))
	if Omni.can_rotate():
		var up := size.y > size.x
		row.add_child(UI.tile("rotate", "가로로" if up else "세로로", false, func():
			turn_screen()
			set_paused(false)))
	row.add_child(UI.tile("exit", "나가기", false, exit_game))
	body.add_child(row)

func set_paused(p: bool) -> void:
	paused = p
	menu_layer.visible = p
	menu_button.visible = not p
	if rotate_button != null:
		rotate_button.visible = not p
	if touch != null:
		touch.release_all()
		touch.visible = touch_shown() and not p
	if gamepad != null:
		gamepad.release_all()
	if console != null:
		console.release_sticky()
		console.visible = not p and is_portrait()
	if p:
		status_label.text = ""
		pages.reset(root_page())

func quick_name() -> String:
	return game.key + "_quick"

var reset_pending := false

func do_reset() -> void:
	cmd("reset")
	reset_pending = false
	set_paused(false)

func do_save() -> void:
	var r := cmd("savestate " + quick_name())
	pages.result("저장했습니다" if r.ok else "저장 실패", [["불러오기", do_load]] if r.ok else [])

# Loading replaces the running machine: what was on screen goes to
# <game>_undo first, and the result line offers to go back to it.
func do_load() -> void:
	if not FileAccess.file_exists(Omni.user_dir + "/savestates/" + quick_name() + ".oms"):
		pages.result("저장된 상태가 없습니다", [["지금 저장", do_save]])
		return
	cmd("savestate " + game.key + "_undo")
	var r := cmd("loadstate " + quick_name())
	if r.ok:
		reset_pending = false
		pages.result("불러왔습니다", [["되돌리기", func():
			var u := cmd("loadstate " + game.key + "_undo")
			pages.result("불러오기 전으로 되돌렸습니다" if u.ok else u.result)], ["계속하기", func(): set_paused(false)]])
	else:
		pages.result("불러오지 못했습니다: " + str(r.result))

func exit_game() -> void:
	if running:
		cmd("savestate " + Omni.autosave_name(game.key))
		core.stop()
		running = false
	Omni.game_running = false
	exited.emit()

var toast_serial := 0

func show_toast(text: String, seconds := 3.0) -> void:
	toast_serial += 1
	var mine := toast_serial
	toast.text = text
	toast.visible = true
	await get_tree().create_timer(seconds).timeout
	if is_instance_valid(toast) and mine == toast_serial:   # a newer toast keeps its time
		toast.visible = false

# --- media -----------------------------------------------------------------

# The game's own cartridge: which slot command holds it and its mapper
func game_cart() -> Dictionary:
	if game.kind != "rom" or game.files.is_empty():
		return {}
	var path: String = game.files[0]
	for slot in ["carta", "cartb", "cartc", "cartd"]:
		var r := cmd(slot)
		if r.ok and path in str(r.result):
			var info := cmd("foreach d [machine_info device] { if {[string first {%s} $d] == 0} { return [dict get [machine_info device $d] mappertype] } }" % path)
			return {"slot": slot, "path": path, "mapper": str(info.result) if info.ok else ""}
	return {}

func mapper_page() -> Dictionary:
	return {"title": "매퍼", "build": func(body: VBoxContainer):
		var gc := game_cart()
		Omni.build_mapper_body(body, gc.get("mapper", ""), Omni.game_record(game.key).get("romtype", ""), set_mapper),
		"related": [["미디어", func(): pages.back()]]}

# put the game's cartridge back in with another mapper and reset; the
# result line can undo it
func set_mapper(id: String, quiet := false) -> void:
	var gc := game_cart()
	if gc.is_empty():
		return
	var rec := Omni.game_record(game.key)
	var before: String = rec.get("romtype", "")
	var r := cmd("%s {%s}%s" % [gc.slot, gc.path, (" -romtype " + id) if id != "" else ""])
	if not r.ok:
		if not quiet:
			pages.result("매퍼를 바꾸지 못했습니다: " + str(r.result))
		return
	cmd("reset")
	reset_pending = false
	rec["romtype"] = id
	Omni.save_game_record(game.key, rec)
	if quiet:
		return
	if not paused:
		show_toast("매퍼: " + Omni.mapper_name(id) + " · 리셋했습니다")
		return
	pages.reset(root_page())
	pages.result("매퍼: %s · 리셋했습니다" % Omni.mapper_name(game_cart().get("mapper", id)), [
		["되돌리기", func(): set_mapper(before)], ["계속하기", func(): set_paused(false)]])

func media_page() -> Dictionary:
	return {"title": "미디어", "build": build_media,
		"related": [["기계", func(): pages.push(machine_page())]]}

static func current_of(result: String) -> String:
	# "diska: /path/game.dsk" (or "diska:" with "empty" flags)
	var line := result.split("\n")[0]
	var i := line.find(": ")
	if i < 0:
		return "비어 있음"
	# value is a Tcl list: first element is the file ("{}" when empty, braced
	# when it has spaces), then flags such as "empty" or the tape's "stop"
	var rest := line.substr(i + 2).strip_edges()
	var v := ""
	if rest.begins_with("{"):
		var j := rest.find("}")
		v = rest.substr(1, j - 1) if j > 0 else rest.substr(1)
	else:
		v = rest.split(" ")[0]
	return "비어 있음" if v == "" or v == "empty" else v.get_file()

# Media slots as this machine has them (Arthur 12-17): every cartridge slot
# (carta..cartd), disk drive (diska, diskb) and the tape the running machine
# answers for gets a row; each opens a page to put a file in or take it out.
const MEDIA_SLOTS := [
	["carta", "카트리지 A", "rom"], ["cartb", "카트리지 B", "rom"], ["cartc", "카트리지 C", "rom"], ["cartd", "카트리지 D", "rom"],
	["diska", "디스크 드라이브 A", "disk"], ["diskb", "디스크 드라이브 B", "disk"],
	["cassetteplayer", "테이프", "tape"]]

func build_media(body: VBoxContainer) -> void:
	var have_disk := false
	var gc := game_cart()
	for m in MEDIA_SLOTS:
		var r := cmd(m[0])
		if not r.ok:
			continue
		if m[2] == "disk":
			have_disk = true
		var now := current_of(r.result)
		var sub := "넣거나 바꾸기"
		if m[2] == "rom":
			if now == "비어 있음":
				sub = "비어 있음 · 넣으면 리셋됩니다"
			elif not gc.is_empty() and gc.slot == m[0]:
				sub = "이 게임 · 매퍼 " + Omni.mapper_name(gc.mapper).split(" (")[0]
			elif not Omni.extension_by_id(now).is_empty():
				sub = "확장"
		body.add_child(UI.row(m[1] + ": " + now, sub, "", func(): pages.push(slot_page(m))))
	if not have_disk:
		body.add_child(UI.reason("이 기종엔 디스크 드라이브가 없습니다.", [
			["디스크 드라이브 확장 켜기", func(): pages.push(add_extension_page("fdd"))],
			["디스크 있는 기종으로 다시 켜기", func(): pages.push(game_machine_page("fdc"))]]))
	if not gc.is_empty():
		var row := UI.row("매퍼", Omni.mapper_name(gc.mapper) + ("" if Omni.game_record(game.key).get("romtype", "") != "" else " · 자동"), "바꾸기", func(): pages.push(mapper_page()))
		body.add_child(row)
		# hold: the common mappers right beside the row (Tauri 0.12)
		Hold.attach(row, func():
			var items := [["자동", func(): set_mapper("")]]
			for id in ["ASCII8", "ASCII16", "Konami", "KonamiSCC"]:
				items.append([id, func(): set_mapper(id)])
			return items)
	body.add_child(UI.caption("디스크나 테이프 파일을 게임 창에 끌어다 놓아도 바로 넣습니다."))

# the files of one kind: this game's first, then the rest of the library
func media_files(kind: String) -> Array:
	var out: Array = []
	for f in game.files:
		if Omni.kind_of(f) == kind:
			out.append(f)
	for g in Omni.library:
		for f in g.files:
			if Omni.kind_of(f) == kind and not f in out:
				out.append(f)
	return out

func slot_page(m: Array) -> Dictionary:
	return {"title": m[1], "build": func(body: VBoxContainer):
		var r := cmd(m[0])
		var now := current_of(r.result) if r.ok else "-"
		body.add_child(UI.caption("지금: " + now))
		var is_cart: bool = m[2] == "rom"
		if is_cart:
			body.add_child(UI.caption("카트리지를 넣거나 빼면 기계를 리셋합니다."))
		var files := media_files(m[2])
		if files.is_empty():
			body.add_child(UI.caption("라이브러리에 넣을 파일이 없습니다."))
		for f in files:
			body.add_child(UI.row(f.get_file(), "지금 들어 있음" if f.get_file() == now else "넣기", "", func():
				var cmdline: String = ("%s insert {%s}" if m[0] == "cassetteplayer" else "%s {%s}") % [m[0], f]
				var res := cmd(cmdline)
				if res.ok and is_cart:
					cmd("reset")
				show_toast(("넣었습니다: %s → %s" % [f.get_file(), m[1]]) if res.ok else str(res.result))
				if res.ok:
					set_paused(false)
				else:
					pages.result("넣지 못했습니다: " + str(res.result))))
		if now != "비어 있음":
			body.add_child(UI.row("꺼내기", "", "", func():
				cmd(m[0] + " eject")
				if is_cart:
					cmd("reset")
				pages.back()
				pages.result(m[1] + "을(를) 비웠습니다", []))),
		"related": [["미디어", func(): pages.back()]]}

func on_drop(paths: PackedStringArray) -> void:
	if not running or not is_visible_in_tree():
		return
	var p := paths[0]
	match Omni.kind_of(p):
		"disk":
			var r := cmd("diska {%s}" % p)
			show_toast(("디스크를 넣었습니다: " + p.get_file()) if r.ok else "이 기종엔 디스크 드라이브가 없습니다")
		"tape":
			var r := cmd("cassetteplayer insert {%s}" % p)
			show_toast(("테이프를 넣었습니다: " + p.get_file()) if r.ok else r.result)
		"rom":
			show_toast("카트리지는 런처에서 새 게임으로 시작하세요")
	Omni.receive(paths)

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
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if mode == "sharp" else CanvasItem.TEXTURE_FILTER_LINEAR
	(screen.material as ShaderMaterial).set_shader_parameter("scanline", 0.6 if mode == "scanline" else 0.0)

# --- machine ---------------------------------------------------------------

# Plugs an extension in or out while the game runs (openMSX "ext" and
# "remove_extension"), and keeps the choice for the next start.
func set_extension(id: String, on: bool) -> void:
	var r := cmd(("ext " + id) if on else ("remove_extension " + id))
	if not r.ok:
		var text: String = r.result
		if text.contains("free cartridge slots"):
			text = "카트리지 슬롯이 모자랍니다. 다른 확장을 끄거나, 런처의 확장 설정에서 고르면 슬롯 확장기가 함께 들어갑니다."
		var fixes := [["확장 빼기", func(): pages.reset(root_page()); pages.push(machine_page())]] if text.contains("슬롯") else []
		pages.refresh()
		pages.result(text, fixes)
		return
	var rec := Omni.game_record(game.key)
	var exts: Array = Omni.exts_of(rec)
	if on and not id in exts:
		exts.append(id)
		var uses: Dictionary = rec.get("ext_uses", {})
		uses[id] = int(uses.get(id, 0)) + 1
		rec["ext_uses"] = uses
	elif not on:
		exts.erase(id)
	rec["exts"] = exts
	Omni.save_game_record(game.key, rec)
	if on:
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
		if e.get("cat", "") == "fdd":
			next.append(["디스크", func(): pages.push(media_page())])
	pages.result(("켰습니다: " if on else "뺐습니다: ") + Omni.extension_name(id) + (" · 리셋해야 알아보는 게임이 많습니다" if on else ""), next)

func add_extension_page(cat := "") -> Dictionary:
	return {"title": "확장 켜기" if cat == "" else Omni.EXT_GROUPS.get(cat, "확장 켜기") + " 켜기",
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
	for e in Omni.extensions:
		if e.id in running_exts or e.id == Omni.EXPANDER or not Omni.extension_ready(e):
			continue
		if cat != "" and e.get("cat", "") != cat:
			continue
		body.add_child(UI.row(e.get("name", e.code), "%s · %s%s" % [e.mf, e.type, " · 카트리지 슬롯" if int(e.get("slot", 0)) == 1 else ""], "", func(): set_extension(e.id, true)))

# changing the machine means a new start (a saved state is for one machine)
func game_machine_page(need := "") -> Dictionary:
	return {"title": "디스크 있는 기종" if need == "fdc" else "기종 바꾸기", "build": func(body): build_game_machine(body, need), "related": []}

func build_game_machine(body: VBoxContainer, need := "") -> void:
	var rec := Omni.game_record(game.key)
	var current: String = Omni.machine_of(rec)
	body.add_child(UI.caption("고르면 게임을 그 기종으로 처음부터 다시 켭니다 (지금 상태는 이어 하기로 저장)."))
	for m in Omni.machines:
		if not Omni.machine_ready(m):
			continue
		if need == "fdc" and not "fdc" in m.get("has", []):
			continue
		var sub: String = ("%s · %s" % [m.type, m.year]) if m.has("year") else str(m.type)
		body.add_child(UI.row(Omni.machine_name(m.id), sub, "지금" if m.id == current else "", func():
			if m.id == current:
				pages.back()
				return
			rec["machine"] = m.id
			Omni.save_game_record(game.key, rec)
			cmd("savestate " + Omni.autosave_name(game.key))
			core.stop()
			running = false
			Omni.game_running = false
			restart_requested.emit()))

# Sound: what reaches the app from the core, two test tones (one through
# the core, one straight from the app) to tell where sound stops, and
# where it goes (speaker, headphones, Bluetooth, USB), switched live
func audio_page() -> Dictionary:
	return {"title": "소리", "build": build_audio, "related": [["진단 기록", func(): show_diagnostics("진단 기록")]]}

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

func build_audio(body: VBoxContainer) -> void:
	body.add_child(UI.section("지금 상태"))
	var stat := UI.label(audio_summary(), 14, UI.FG2)
	stat.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(stat)
	body.add_child(UI.section("시험음 (메뉴를 닫지 않고 1초)"))
	body.add_child(UI.chips([
		UI.chip("게임기 소리 칩", false, func():
			set_paused(false)
			core_tone()
			get_tree().create_timer(1.2).timeout.connect(func():
				set_paused(true)
				pages.push(audio_page())
				pages.result("게임기 소리 칩 시험: 들렸으면 소리는 정상이고 게임이 조용한 것입니다", []))),
		UI.chip("앱 직접", false, func():
			app_tone()
			pages.result("앱 직접 시험: 이것만 들리면 코어에서 소리가 오지 않는 것입니다", []))]))
	body.add_child(UI.caption("둘 다 안 들리면 기기 음량(미디어)이나 출력 장치를 확인해 주세요. 진단 기록에도 이 상태가 들어갑니다."))
	body.add_child(UI.section("출력 장치"))
	var devices := AudioServer.get_output_device_list()
	if devices.size() <= 1:
		body.add_child(UI.caption("이 기기에서는 고를 수 있는 출력 장치가 없습니다. 시스템이 고른 장치(Default)로 나갑니다."))
	for d in devices:
		body.add_child(UI.row("기본 (시스템이 고름)" if d == "Default" else d, "", "지금" if d == AudioServer.output_device else "", func():
			AudioServer.output_device = d
			Omni.settings["audio_device"] = d
			Omni.save_settings()
			pages.refresh()))

func machine_page() -> Dictionary:
	return {"title": "기계", "build": build_machine, "related": func():
		return [["미디어", func(): pages.push(media_page())],
			["화면", func(): pages.push(screen_page()), "VDP " + source_label(current_source(), true)] if video_sources().size() > 1 else null]}

# extensions running now (ids; the game's own media are left out)
func running_extensions() -> Array:
	var r := cmd("list_extensions")
	if not r.ok:
		return []
	var out := []
	for name in r.result.split(" ", false):
		if not Omni.extension_by_id(name).is_empty() or name == Omni.EXPANDER:
			out.append(name)
	return out

func build_machine(body: VBoxContainer) -> void:
	var name := cmd("machine_info config_name")
	body.add_child(UI.row("기종", Omni.machine_name(name.result) if name.ok else "-", "바꾸기", func(): pages.push(game_machine_page())))
	body.add_child(UI.section("확장 (지금 바로 켜고 끔)"))
	var running_exts := running_extensions()
	if running_exts.is_empty():
		body.add_child(UI.caption("켜진 확장이 없습니다."))
	for id in running_exts:
		if id == Omni.EXPANDER:
			body.add_child(UI.row(Omni.extension_name(id), "카트리지 슬롯을 늘리려고 앱이 끼운 것"))
			continue
		body.add_child(UI.row(Omni.extension_name(id), "누르면 뺍니다", "끄기", func(): set_extension(id, false)))
	body.add_child(UI.row("확장 켜기", "자주 쓰는 확장, 모든 확장", "", func(): pages.push(add_extension_page())))
	body.add_child(UI.row("소리", "상태, 시험음, 출력 장치 (" + AudioServer.output_device + ")", "", func(): pages.push(audio_page())))
	body.add_child(UI.row("성능", perf_summary(), "", func(): pages.push(perf_page())))
	body.add_child(UI.row("진단 기록", "코어가 남긴 기록 보기, logs 폴더에 저장", "", func(): show_diagnostics("진단 기록")))
	var slots := cmd("slotmap")
	if slots.ok:
		body.add_child(UI.section("슬롯"))
		var l := UI.label(slots.result, 13, UI.FG2)
		body.add_child(l)

func handheld() -> void:
	# a short screen (phone held sideways) gets the menu at full height,
	# else the tiles would be cut off under the picture
	if sheet != null:
		var top := 0.42 if size.y >= 600 else 0.03
		sheet.anchor_top = top
		for c in menu_layer.get_children():
			if c is Panel and c.anchor_top == c.anchor_bottom:
				c.anchor_top = top
				c.anchor_bottom = top
	var portrait := is_portrait()
	# held sideways with a gamepad: nothing but the picture
	var full := touch == null or (not portrait and not touch_shown())
	body.visible = not full
	bezel.visible = not full
	if console != null:
		console.visible = portrait and not paused
	var m := 18.0
	var frame := 14.0
	if full:
		screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		return
	if not portrait:
		# landscape (theme 4, wide): picture in a bezel in the middle,
		# the pad on the left and A/B on the right side of the body
		var lh := size.y - m
		var lw := (lh - frame * 2) * 4.0 / 3.0 + frame * 2
		bezel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		bezel.position = Vector2((size.x - lw) / 2.0, m / 2.0)
		bezel.size = Vector2(lw, lh)
		screen.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		screen.position = bezel.position + Vector2(frame, frame)
		screen.size = Vector2(lw - frame * 2, lh - frame * 2)
		return
	var w := size.x - m * 2
	var h := (w - frame * 2) * 0.75 + frame * 2
	bezel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	bezel.position = Vector2(m, m)
	bezel.size = Vector2(w, h)
	screen.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	screen.position = Vector2(m + frame, m + frame)
	screen.size = Vector2(w - frame * 2, h - frame * 2)
	if console == null:
		console = ConsoleBody.new(self)
		console.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(console)
		move_child(console, touch.get_index())
	console.visible = not paused
	touch.layout()
	# without the touch pad the body reaches down to the menu button
	console.place.call_deferred(m + h, touch.top_y() if touch_shown() else size.y - 72.0)
