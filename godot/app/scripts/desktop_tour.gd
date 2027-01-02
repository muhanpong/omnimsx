extends "res://scripts/tour.gd"
# Check of what only a computer has (OMNIMSX_TOUR=desktop): the window, the
# keys for rewinding and fast forward, screenshots, the list of saved
# states, the MSX mouse, an openMSX folder that is there already and the
# records of the earlier app. It lays out its own files under OMNIMSX_HOME's
# parent. Prints "desktop ok/FAIL: ..." lines. Run it with a window manager
# (openbox): without one a window has no title bar to hide.

var gv: GameView
var place: String    # the test's folders

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("desktop %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func pause(seconds: float) -> void:
	await root.get_tree().create_timer(seconds).timeout

func key(code: int, alt := false, shift := false) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.alt_pressed = alt
		e.shift_pressed = shift
		e.pressed = down
		Input.parse_input_event(e)
		await root.get_tree().process_frame

func file(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()

# 720 KB, told apart by its last byte
func disk(mark: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(737280)
	b[-1] = mark
	return b

func game(title: String) -> Dictionary:
	for g in Omni.library:
		if g.title == title:
			return g
	return {}

func start(g: Dictionary, resume := false) -> void:
	root.start_game(g, resume)
	gv = root.game_view
	await started(gv)

func leave() -> void:
	gv.exit_game()
	await pause(0.3)

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	place = Omni.user_dir.get_base_dir() + "/desktop-test"
	DirAccess.make_dir_recursive_absolute(dir)
	await window_test()
	files_test()
	await game_test()
	await disk_row_test()
	print("desktop done")
	root.get_tree().quit()

# --- the window -------------------------------------------------------------------

func window_test() -> void:
	var w: Desktop = root.desktop
	var win := root.get_window()
	check("is on", w != null)
	w.set_window_size(Vector2i(800, 600))
	await pause(0.5)
	check("2.5배", win.size == Vector2i(800, 600) and 2.5 in w.times(), "%s %s" % [win.size, w.times()])
	check("text as large in a small window", is_equal_approx(root.get_viewport().get_visible_rect().size.x * root.ui_scale, 800.0), root.get_viewport().get_visible_rect().size)
	await shot("d1-library-small")
	await key(KEY_F11)
	await pause(0.7)
	check("F11 fills the screen", w.is_full() and win.size == DisplayServer.screen_get_size(), win.size)
	await key(KEY_ENTER, true)
	await pause(0.7)
	check("Alt+Enter goes back", not w.is_full() and win.size == Vector2i(800, 600), win.size)

# --- files from elsewhere -----------------------------------------------------------

func files_test() -> void:
	var rom := FileAccess.get_file_as_bytes("res://content/hello.rom")
	var other := place + "/openMSX"
	# an openMSX folder: a cartridge, a disk, a state
	file(other + "/share/software/Linked.rom", rom)
	file(other + "/share/software/Linked Disk.dsk", disk(1))
	file(other + "/share/systemroms/some.rom", "some system ROM".to_utf8_buffer())
	file(other + "/savestates/theirs.oms", "state".to_utf8_buffer())
	OS.set_environment("OMNIMSX_OPENMSX", other)
	Omni.settings.erase("openmsx_link")
	Omni.settings.erase("outside")
	var seen := OpenMsxHome.look()
	check("openMSX folder found", seen.found and seen.software == 2 and seen.systemroms == 1 and seen.saves == 1, seen)
	OpenMsxHome.apply(other, "link", "link", "copy")
	check("games linked", not game("Linked").is_empty() and not game("Linked Disk").is_empty(), Omni.library.map(func(g): return g.title))
	check("system ROMs linked", Omni.sysrom_sha1.values().has(other + "/share/systemroms/some.rom"))
	check("search list", FileAccess.get_file_as_string(Omni.data_dir + "/openmsx/settings.xml").contains(other + "/share/systemroms"))
	check("state copied", FileAccess.file_exists(Omni.user_dir + "/savestates/theirs.oms"))
	var linked: String = game("Linked Disk").files[0]
	var copy := Media.live(linked)
	check("linked disk runs from a copy", copy != linked and copy.begins_with(Omni.user_dir) and FileAccess.get_file_as_bytes(copy) == disk(1) and Media.origin(copy) == linked, copy)
	Omni.delete_game(game("Linked Disk"))
	check("linked files are never deleted", FileAccess.file_exists(linked))

	# the earlier app: a disk with something saved on its copy, a cartridge
	# with extensions and a mapper, a disk set whose states had other names
	var soft := Omni.user_dir + "/share/software/"
	file(soft + "disks/Old Disk (1987).dsk", disk(2))
	file(Omni.user_dir + "/persistent/disks/Old_Disk__1987_/Old Disk (1987).dsk", disk(3))
	file(soft + "roms/Old Cart.rom", rom)
	file(soft + "disks/Set (Disk 1 of 2).dsk", disk(4))
	file(soft + "disks/Set (Disk 2 of 2).dsk", disk(5))
	file(Omni.user_dir + "/savestates/Set__Disk_1_of_2__auto.oms", ("x".repeat(40)).to_utf8_buffer())
	var ui := place + "/old/ui"
	file(ui + "/game/Old_Cart.json", '{"settings":{"scanline":"20"},"exts":["gfx9000","no-such"]}'.to_utf8_buffer())
	file(ui + "/romtype/Old_Cart", "ASCII8\n".to_utf8_buffer())
	file(place + "/elsewhere/Once.rom", rom)
	file(ui + "/refs.json", JSON.stringify([{"path": place + "/elsewhere/Once.rom", "name": "Once.rom"}]).to_utf8_buffer())
	for k in ["Old_Cart", "Set", "Old_Disk__1987_"]:
		DirAccess.remove_absolute(Omni.ui_path("game/%s.json" % k))
	OS.set_environment("OMNIMSX_OLD_APP", place + "/old")
	OpenMsxHome.take_over_settings()
	Omni.scan_library()
	OpenMsxHome.take_over_games()
	Omni.scan_library()
	var cart := Omni.game_record("Old_Cart")
	check("extensions and mapper of the earlier app", cart.get("exts") == ["gfx9000"] and cart.get("romtype") == "ASCII8", cart)
	check("files used in place", not game("Once").is_empty())
	check("states of a disk set", Omni.has_autosave("Set"), game("Set").get("files", []).size())
	var old: String = soft + "disks/Old Disk (1987).dsk"
	check("what was saved on a disk", FileAccess.get_file_as_bytes(Media.live(old)) == disk(3) and Media.origin(Media.live(old)) == old, Media.live(old))
	check("a disk without a copy", Media.live(soft + "disks/Set (Disk 1 of 2).dsk") == soft + "disks/Set (Disk 1 of 2).dsk")

# --- in a game ------------------------------------------------------------------------

func seconds_now() -> float:
	return float(gv.cmd("machine_info time").result)

# what a program reads from the mouse in port 1: (dx, dy)
func mouse_read() -> Vector2i:
	var tcl := "set o {}; debug write {PSG regs} 15 [expr {[debug read {PSG regs} 15] & ~0x50}]"
	for i in 4:
		tcl += "; debug write {PSG regs} 15 [expr {[debug read {PSG regs} 15] ^ 0x10}]; lappend o [expr {[debug read joystickports 0] & 15}]"
	var v: PackedStringArray = str(gv.cmd(tcl).result).split(" ")
	var signed_byte := func(hi: String, lo: String) -> int:
		var n := int(hi) * 16 + int(lo)
		return n - 256 if n > 127 else n
	return Vector2i(signed_byte.call(v[0], v[1]), signed_byte.call(v[2], v[3]))

# the mouse on a key of the row under the picture
func point(b: Control, press := false) -> void:
	var at := root.get_viewport().get_final_transform() * b.get_global_rect().get_center()
	var m := InputEventMouseMotion.new()
	m.position = at
	m.global_position = at
	m.relative = Vector2(1, 0)
	Input.parse_input_event(m)
	await root.get_tree().process_frame
	if not press:
		return
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		Input.parse_input_event(e)
		await root.get_tree().process_frame
	await root.get_tree().process_frame

func strip_test() -> void:
	var w: Desktop = root.desktop
	var win := root.get_window()
	var s := gv.strip
	var row_px := w.strip_px()
	w.set_window_size(Vector2i(800, 600 + row_px))
	await pause(0.6)
	s.since_slots = 9.0
	await pause(0.1)
	check("row below the whole picture", s.visible and gv.docked and gv.screen.drawn_px == Rect2i(0, 0, 800, 600) and not gv.menu_button.visible, "%s %s" % [gv.screen.drawn_px, s.get_global_rect()])
	check("the cartridge is lit", s.carts == [["카트리지 A", "Linked.rom"]] and s.cart.visible, s.carts)
	# the edges of the window: where a drag takes them
	var far := Vector2(win.size)
	var at := func(x: float, y: float) -> int: return w.edge_at(Vector2(x, y))
	check("edges to drag", at.call(11, 300) == DisplayServer.WINDOW_EDGE_LEFT and at.call(far.x - 7, 300) == DisplayServer.WINDOW_EDGE_RIGHT
		and at.call(400, 11) == DisplayServer.WINDOW_EDGE_TOP and at.call(400, far.y - 7) == DisplayServer.WINDOW_EDGE_BOTTOM
		and at.call(far.x - 25, far.y - 3) == DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT and at.call(far.x - 3, far.y - 25) == DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT
		and at.call(20, 2) == DisplayServer.WINDOW_EDGE_TOP_LEFT and at.call(20, 20) == -1 and at.call(far.x - 9, far.y - 20) == -1)
	w.still = 0.0
	w.set_hot(DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT)
	win.size = Vector2i(917, 633 + row_px)
	await pause(0.4)
	check("any size, the picture with it", win.size == Vector2i(917, 633 + row_px) and gv.screen.drawn_px.size == Vector2i(844, 633) and w.frame.visible, "%s %s %s" % [win.size, gv.screen.drawn_px, s.hint_text.text])
	await shot("s0-edge")
	w.set_hot(-1)
	# the row pressed twice: as large as the screen, and back
	w.toggle_large()
	await pause(1.0)
	var large := win.size
	w.toggle_large()
	await pause(1.0)
	check("as large as the screen and back", large.x > 917 and large.y > 633 + row_px and win.size == Vector2i(917, 633 + row_px) and win.borderless, "%s %s" % [large, win.size])
	w.set_window_size(Vector2i(800, 600 + row_px))
	await pause(2.0)
	await point(s.cart)
	check("its name in the row", s.hint.visible and s.hint_text.text == "카트리지 A · Linked.rom", s.hint_text.text)
	await shot("s1-row-cart")
	await point(s.pause)
	check("a key's words and shortcut", s.hint_text.text == "일시정지" and s.hint_key.text == "Pause")
	await point(s.pause, true)
	check("pause by the mouse", gv.frozen and not gv.paused)
	await shot("s2-row-paused")
	await point(s.pause, true)
	check("and on", not gv.frozen)
	await point(s.ff, true)
	check("fast by the mouse", gv.fast)
	await point(s.mute, true)
	check("mute by the mouse", gv.is_muted() and gv.muted)
	await shot("s3-row-on")
	await point(s.ff, true)
	await point(s.mute, true)
	check("both off again", not gv.fast and not gv.is_muted())
	await pause(1.5)
	var before := seconds_now()
	await point(s.rewind, true)
	await pause(0.1)
	check("back a second by the mouse", seconds_now() < before - 0.5, "%.2f -> %.2f" % [before, seconds_now()])
	await key(KEY_SPACE)
	await point(s.monitor, true)
	check("the screen page", gv.paused and s.page() == "screen" and gv.sheet.get_global_rect().end.y <= s.get_global_rect().position.y + 0.5)
	await shot("s4-row-screen")
	await point(s.cart, true)
	check("the media page", gv.paused and s.page() == "media")
	await point(s.cart, true)
	check("once more: the game", not gv.paused)
	await point(s.menu, true)
	check("the menu", gv.paused and gv.pages.depth() == 1)
	await point(s.pause, true)
	check("play on from the menu", not gv.paused and not gv.frozen)
	# small
	w.set_window_size(Vector2i(480, 360 + row_px))
	await pause(0.6)
	await point(s.rewind)
	check("small: no empty slots, words fit", not s.tape.visible and s.cart.visible and s.hint.visible and s.hint.position.x > s.middle.position.x + s.middle.size.x and s.hint.get_rect().end.x <= s.right.position.x,
		"%s %s %s" % [s.middle.get_rect(), s.hint.get_rect(), s.right.get_rect()])
	await shot("s5-row-small")
	# the full screen
	await key(KEY_F11)
	await pause(0.7)
	await point(s.cart)
	await pause(0.1)
	check("full screen: over the picture", s.visible and not gv.docked and gv.screen.drawn_px.size.y == win.size.y, gv.screen.drawn_px)
	await shot("s6-row-full")
	await pause(3.2)
	check("and gone with the pointer", not s.visible)
	await key(KEY_F10)
	await pause(0.3)
	check("there while the menu is open", s.visible and gv.sheet.get_global_rect().end.y <= s.get_global_rect().position.y + 0.5)
	await key(KEY_F10)
	await key(KEY_F11)
	await pause(0.7)
	check("below again", s.visible and gv.docked and win.size == Vector2i(480, 360 + row_px), win.size)
	# without it
	w.set_window_size(Vector2i(800, 600 + row_px))
	await pause(0.5)
	w.show_strip(false)
	await pause(0.5)
	check("hidden: as before", not s.visible and gv.menu_button.visible and win.size == Vector2i(800, 600) and gv.screen.drawn_px == Rect2i(0, 0, 800, 600), "%s %s" % [win.size, gv.screen.drawn_px])
	w.show_strip(true)
	await pause(0.5)
	check("shown again", s.visible and win.size == Vector2i(800, 600 + row_px), win.size)

# the disk key; needs the system ROMs of a machine with a drive (not in CI)
func disk_row_test() -> void:
	const MACHINE := "Philips_NMS_8250"
	if not Omni.machine_ready(Omni.machine_by_id(MACHINE)):
		print("desktop: no system ROMs, the disk key is not checked")
		return
	for i in [1, 2, 3]:
		file(Omni.user_dir + "/share/software/disks/Quest (Disk %d of 3).dsk" % i, FileAccess.get_file_as_bytes(Media.create_blank("d720", "x")))
	Omni.scan_library()
	var g := game("Quest")
	Omni.save_game_record(g.key, {"machine": MACHINE})
	await start(g)
	var win := root.get_window()
	root.desktop.set_window_size(Vector2i(800, 640))
	gv.set_fast(true)
	await pause(1.0)
	var s := gv.strip
	var lit := false
	for i in 60:   # it reads the disk to start from
		await pause(0.1)
		if gv.disks.busy and s.disk.get_meta("look")[0] == UI.ACCENT:
			lit = true
			break
	check("disk key: amber while it reads", lit)
	await shot("s7-row-disk-busy")
	for i in 80:
		await pause(0.1)
		if not gv.disks.busy:
			break
	gv.set_fast(false)
	await point(s.disk)
	check("disk key: its number and name", s.disk.text == "1" and s.hint_text.text.begins_with("디스크 1 · Quest"), "%s | %s" % [s.disk.text, s.hint_text.text])
	await point(s.disk, true)
	check("disk key: one key for each", s.picks.visible and not s.left.visible and s.picks.get_child_count() == 4)
	await point(s.picks.get_child(1))
	check("the disk's name", s.hint_text.text == "Quest (Disk 2 of 3).dsk", s.hint_text.text)
	await shot("s8-row-disk-picks")
	await point(s.picks.get_child(1), true)
	await pause(0.2)
	check("disk 2 in", gv.media.path_in("diska") == g.files[1] and s.disk.text == "2" and s.left.visible, s.disk.text)
	gv.cmd("proc omni_fdd_busy {} {return 1}")
	await pause(0.4)
	await point(s.disk, true)
	await point(s.picks.get_child(2), true)
	await pause(0.2)
	check("drive at work: waits", gv.disks.wanted == g.files[2] and s.disk.text == "→3", s.disk.text)
	await shot("s9-row-disk-waits")
	root.desktop.set_window_size(Vector2i(480, 400))
	await pause(0.5)
	await point(s.disk, true)   # not after all
	await point(s.disk, true)
	check("small: the disks fit", s.picks.visible and s.picks.get_rect().end.x < s.right.position.x and win.size.x == 480, "%s %s" % [s.picks.get_rect(), s.middle.visible])
	await shot("s10-row-disk-small")
	await leave()

func game_test() -> void:
	var win := root.get_window()
	await start(game("Linked"))
	await pause(0.8)
	check("no title bar in a game", win.borderless)
	check("linked cartridge runs", gv.cmd("lindex [carta] 1").result.contains("Linked.rom"), gv.cmd("carta").result)
	await shot("d2-game")
	await pause(2.5)
	check("pointer and menu button rest", Input.mouse_mode == Input.MOUSE_MODE_HIDDEN and gv.menu_button.modulate.a == 0.0, "%d %.1f" % [Input.mouse_mode, gv.menu_button.modulate.a])
	# rewinding by keys
	var before := seconds_now()
	for i in 3:
		await key(KEY_PAGEUP)
		await pause(0.15)
	var after := seconds_now()
	check("PageUp goes back", after < before - 1.5 and gv.jog.past, "%.2f -> %.2f" % [before, after])
	await shot("d3-rewound")
	await key(KEY_SPACE)
	check("a key plays on from there", not gv.jog.past)
	# fast forward
	var a := seconds_now()
	var clock := Time.get_ticks_msec()
	await key(KEY_F9)
	await pause(2.0)
	var rate := (seconds_now() - a) / ((Time.get_ticks_msec() - clock) / 1000.0)
	check("F9 is fast", rate > 2.0, "%.1f times" % rate)
	await key(KEY_F9)
	check("F9 again is not", not gv.fast)
	await strip_test()
	# standing still, without the menu
	await key(KEY_PAUSE)
	var stood := seconds_now()
	await pause(0.5)
	await key(KEY_SPACE)
	check("Pause stands still", gv.frozen and not gv.paused and seconds_now() == stood and gv.strip.hint_text.text == "일시정지" and gv.controls.held.is_empty())
	await shot("d3b-pause")
	await key(KEY_F12)
	check("F12 mutes", gv.is_muted() and gv.frozen)
	await key(KEY_F12)
	check("and back", not gv.is_muted())
	await key(KEY_PAUSE)
	await pause(0.5)
	check("Pause again goes on", not gv.frozen and seconds_now() > stood)
	await key(KEY_F9, false, true)
	check("Shift+F9 pauses too", gv.frozen and not gv.fast)
	await key(KEY_F10)
	check("the menu ends the pause", gv.paused and not gv.frozen)
	await key(KEY_F10)
	# the quick state by keys, F6 and openMSX's own
	await key(KEY_F6)
	var kept_at := seconds_now()
	await pause(1.0)
	await key(KEY_F7, true)
	check("saved and loaded by keys", Omni.game_running and seconds_now() < kept_at + 0.6 and gv.has_state("Linked_undo"), "%.2f %.2f" % [kept_at, seconds_now()])
	gv.set_paused(true)
	gv.pages.push(gv.menu.page("keys"))
	await shot("d3c-keys")
	gv.set_paused(false)
	# a picture of the game
	for f in DirAccess.get_files_at(Omni.user_dir + "/screenshots"):
		DirAccess.remove_absolute(Omni.user_dir + "/screenshots/" + f)
	await key(KEY_PRINT)
	check("PrtSc takes a picture", FileAccess.file_exists(Omni.user_dir + "/screenshots/Linked_0001.png"))
	# saving by itself
	gv.since_autosave = GameView.AUTOSAVE
	await pause(1.0)
	check("saves by itself", SavedStates.of("Linked").any(func(s): return s.state == "Linked_auto"), SavedStates.of("Linked"))

	# several states
	gv.set_paused(true)
	await shot("d4-menu")
	gv.pages.push(gv.menu.page("states"))
	for i in 2:
		gv.cmd("savestate " + SavedStates.free_state("Linked"))
		gv.cmd("savestate_status Linked_%d -wait" % (i + 1))
	gv.pages.refresh()
	await shot("d5-states")
	var names := SavedStates.of("Linked").map(func(s): return s.state)
	check("list of states", "Linked_1" in names and "Linked_2" in names, names)
	var saved_at := seconds_now()
	gv.set_paused(false)
	await pause(1.0)
	gv.set_paused(true)
	gv.load_named("Linked_1", "저장 1")
	check("one of them loaded", absf(seconds_now() - saved_at) < 0.3 and "Linked_undo" in SavedStates.of("Linked").map(func(s): return s.state), "%.2f %.2f" % [seconds_now(), saved_at])
	gv.pages.reset(gv.root_page())
	gv.pages.push(gv.screen_page())
	await pause(0.2)
	await shot("d6-screen")
	await key(KEY_ESCAPE)
	check("Esc goes back a page", gv.pages.depth() == 1 and gv.paused)
	await key(KEY_ESCAPE)
	check("and to the game", not gv.paused)

	# the MSX mouse
	gv.controls.set_type(Controls.MOUSE)
	await pause(0.3)
	check("mouse in the port", gv.cmd("plug joyporta").result.contains("mouse"), gv.cmd("plug joyporta").result)
	gv.set_process(false)
	gv.core.halt()
	frames(gv, 5)
	mouse_read()
	frames(gv, 1)
	mouse_read()
	# 40 dots right and 24 down on the picture as it is drawn
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var dot := Vector2(gv.screen.drawn_px.size) / Vector2(gv.screen.plan_now.dots)
	for i in 4:
		var e := InputEventMouseMotion.new()
		e.screen_relative = Vector2(10, 6) * dot
		gv.mouse_input(e)
	frames(gv, 2)
	var moved := mouse_read()
	check("mouse moves as far as the hand", (moved - Vector2i(-40, -24)).length() <= 2.0, moved)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	gv.mouse_input(press)
	frames(gv, 2)
	check("and its button", int(gv.cmd("debug read joystickports 0").result) & 16 == 0)
	gv.set_paused(true)
	check("the menu gives the pointer back", Input.mouse_mode != Input.MOUSE_MODE_CAPTURED)
	gv.pages.push(gv.controls_page())
	await shot("d7-controls")
	gv.set_process(true)
	gv.controls.set_type(Controls.JOYSTICK)
	await leave()
	await pause(0.5)
	check("title bar back in the library", not win.borderless)
	root.launcher.pages.reset(root.launcher.library_page())
	await shot("d8-library")
	root.launcher.pages.push(root.launcher.openmsx_page())
	await shot("d9-openmsx")
	OpenMsxHome.unlink()
	check("unlinked", game("Linked").is_empty())
