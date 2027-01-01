extends "res://scripts/tour.gd"
# Check of 녹화 (OMNIMSX_TOUR=record): records the test cartridge while the
# border flashes and beeps at the same moment, with the menu open in between
# and the scene loaded anew, ends it in several ways, and looks at the pages.
# Prints "record ok/FAIL: ..." lines; scripts/check-recording.py looks into
# the videos.

var gv: GameView

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("record %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func pause(seconds: float) -> void:
	await root.get_tree().create_timer(seconds).timeout

# until so much more is recorded (a slow machine plays slowly)
func record_for(seconds: float) -> void:
	var goal := gv.recording.seconds() + seconds
	for i in 6000:
		if not gv.recording.on or gv.recording.seconds() >= goal:
			return
		await root.get_tree().process_frame

func marks(times: int) -> void:
	for i in times:
		await record_for(0.5)
		# in one command: white border and a beep, from the same moment on
		gv.cmd("debug write {VDP regs} 7 0xFF; debug write {PSG regs} 0 100; debug write {PSG regs} 1 0; debug write {PSG regs} 7 0xBE; debug write {PSG regs} 8 15")
		await record_for(0.25)
		gv.cmd("debug write {VDP regs} 7 0xF4; debug write {PSG regs} 8 0")

func mine() -> Array:
	return Recording.list().filter(func(v): return v.name.begins_with("hello_"))

func tile(text: String) -> Button:
	for l in gv.pages.body.find_children("*", "Label", true, false):
		if l.text.begins_with(text):
			var n: Node = l
			while not n is Button:
				n = n.get_parent()
			if not n.is_queued_for_deletion() and not n.has_meta("place"):
				return n
	return null

func click(at: Vector2) -> void:
	at = root.get_viewport().get_screen_transform() * at
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = down
		Input.parse_input_event(e)
		await root.get_tree().process_frame

# --- the stop key among the others --------------------------------------------------

func keys_of(n: Node) -> Array:
	return n.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree()) if n != null else []

# what the key would lie on, or too near to; "" = free
func in_the_way() -> String:
	var b := gv.recording.shown()
	if b == null:
		return "no key"
	var r := b.get_global_rect()
	var out := []
	if not root.get_viewport().get_visible_rect().encloses(r):
		out.append("off the screen")
	if r.size.x < UI.HIT or r.size.y < UI.HIT:
		out.append("too small %s" % r.size)
	if gv.touch_shown() and gv.touch.reaches(r):
		out.append("the pad's zone")
	for other in keys_of(gv.console) + [gv.menu_button, gv.rotate_button, gv.disks.corner] + keys_of(gv.disks.corner_picks):
		if other != null and other != b and other.is_visible_in_tree() and r.intersects(other.get_global_rect()):
			out.append("on " + (other.text if other.text != "" else "a corner key"))
	if gv.jog != null and gv.jog.visible and r.intersects(gv.jog.rect):
		out.append("the jog shuttle")
	if gv.bezel.visible and not Picture.fit_height() and gv.bezel.position.x > 100.0 and r.intersects(gv.screen.get_global_rect()):
		out.append("the picture")
	if gv.console != null and gv.console.is_visible_in_tree():
		var row: Control = gv.console.toggles
		if row.get_combined_minimum_size().x > gv.size.x - 36.0 + 0.5:
			out.append("row too wide %d of %d" % [row.get_combined_minimum_size().x, gv.size.x - 36])
	return ", ".join(out)

# phones and tablets both ways up, the pads and buttons there are, with a
# game of several disks, the picture at full height, a gamepad in use
func layouts() -> void:
	var win := root.get_window()
	var was := win.size
	var scale := root.get_viewport().get_screen_transform().get_scale().x
	var kept: Dictionary = Omni.settings.duplicate(true)
	var type := gv.controls.type
	var disks: Array = gv.disks.disks
	var drive: bool = gv.disks.drive
	var bad := {}
	var count := 0
	var sizes := [Vector2(320, 640), Vector2(360, 640), Vector2(360, 780), Vector2(412, 915), Vector2(600, 940),
			Vector2(640, 360), Vector2(780, 360), Vector2(915, 412), Vector2(940, 600), Vector2(700, 760)]
	if OS.has_feature("mobile"):
		sizes = [gv.size]   # a phone's window is as large as it is
	for s: Vector2 in sizes:
		if not OS.has_feature("mobile"):
			win.size = Vector2i(s * scale)
		await pause(0.15)
		for t in [Controls.JOYSTICK, Controls.MEGA3, Controls.MEGA6]:
			gv.controls.type = t
			for style in ["dpad", "float"]:
				Omni.settings["pad"] = style
				for more in ["", "disks", "full height", "gamepad", "keyboard"]:
					Omni.settings["landscape"] = "fit" if more == "full height" else ""
					Omni.settings["portrait_panel"] = "keys" if more == "keyboard" else ""
					Omni.settings["gamepad_view"] = "hide"
					gv.pad_in_use = more == "gamepad"
					gv.disks.disks = [{"path": "a", "name": "1"}, {"path": "b", "name": "2"}, {"path": "c", "name": "3"}] if more == "disks" else disks
					gv.disks.drive = drive or more == "disks"
					if gv.console != null:
						gv.console.show_panel(Omni.settings["portrait_panel"])
					gv.touch.layout()
					gv.update_controls()
					gv.disks.update()
					await root.get_tree().process_frame
					await root.get_tree().process_frame
					count += 1
					var what := in_the_way()
					if what != "":
						bad["%dx%d %s %s %s" % [s.x, s.y, t, style, more]] = what
					if t == Controls.MEGA6 and style == "dpad" and more in ["", "disks"]:
						await shot("k-%dx%d%s" % [s.x, s.y, "-disks" if more != "" else ""])
	for b in bad:
		print("record in the way: %s: %s" % [b, bad[b]])
	check("stop key clear of everything", bad.is_empty(), "%d of %d layouts" % [bad.size(), count])
	Omni.settings = kept
	gv.controls.type = type
	gv.disks.disks = disks
	gv.disks.drive = drive
	gv.pad_in_use = false
	if not OS.has_feature("mobile"):
		win.size = was
	await pause(0.3)
	if gv.console != null:
		gv.console.show_panel(kept.get("portrait_panel", ""))
	gv.touch.layout()
	gv.update_controls()
	gv.disks.update()

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	DirAccess.make_dir_recursive_absolute(Recording.dir())
	FileAccess.open(Recording.dir() + "/old.mp4.part", FileAccess.WRITE).store_string("cut off")
	# a tour before this one may have been cut off with the GFX9000 plugged in
	# and its (empty) output chosen: this film is of the MSX's own picture
	var rec := Omni.game_record("hello")
	for k in ["exts", "videosource", "state_sources"]:
		rec.erase(k)
	Omni.save_game_record("hello", rec)
	root.start_game({"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}, false)
	gv = root.game_view
	await started(gv)
	check("can record", gv.recording.possible())
	for i in 60:   # past C-BIOS's logo: the cartridge sets the border's colour
		await pause(0.25)
		if str(gv.cmd("debug read {VDP regs} 7").result) == "244":
			break

	# from the menu, by its tile
	gv.set_paused(true)
	await shot("r1-menu")
	check("a tile in the menu", tile("녹화") != null)
	tile("녹화").pressed.emit()
	check("goes back to the game", gv.recording.on and not gv.paused)
	check("cut-off file swept away", not FileAccess.file_exists(Recording.dir() + "/old.mp4.part"))
	await marks(2)
	await shot("r2-recording")
	if gv.touch != null:
		var b := gv.recording.shown()
		check("key on the screen", b != null and b.text.contains(":") and root.get_viewport().get_visible_rect().encloses(b.get_global_rect()), b.get_global_rect())
		await layouts()
	else:
		check("key in the row", gv.strip.record.is_visible_in_tree() and gv.strip.record.text.contains(":"), gv.strip.record.text)

	# the menu leaves no gap and nothing of itself
	gv.set_paused(true)
	var before := gv.recording.seconds()
	await pause(1.5)
	check("stands still with the menu open", is_equal_approx(gv.recording.seconds(), before), before)
	await shot("r3-menu-recording")
	check("save and load while recording", gv.save_quick().ok and gv.has_state(gv.quick_name()) and gv.cmd("loadstate " + gv.quick_name()).ok)
	gv.set_paused(false)
	await marks(2)
	await record_for(0.5)

	# ended where the player finds it: the key, or the row
	var dropped: int = gv.core.get_recording().dropped
	if gv.touch != null:
		await click(gv.recording.shown().get_global_rect().get_center())
	else:
		await click(gv.strip.record.get_global_rect().get_center())
	await root.get_tree().process_frame
	check("ended by its key", not gv.recording.on and mine().size() == 1, mine())
	print("record dropped: %d pictures" % dropped)
	await shot("r4-saved")

	# a short one, ended from the menu
	await pause(1.1)   # another second, another name
	gv.set_paused(true)
	tile("녹화").pressed.emit()
	await record_for(0.6)
	gv.set_paused(true)
	tile("끝 ").pressed.emit()
	await root.get_tree().process_frame
	check("ended from the menu", not gv.recording.on and mine().size() == 2, [gv.recording.on, mine()])
	await shot("r5-menu-saved")

	# begun and ended with the menu open all the time: nothing to keep
	gv.recording.start()
	gv.recording.finish()
	check("nothing recorded, nothing kept", mine().size() == 2 and not Array(DirAccess.get_files_at(Recording.dir())).any(func(f): return f.ends_with(".part")))

	# leaving the game ends it too
	await pause(1.1)
	gv.set_paused(false)
	gv.recording.start()
	await record_for(0.5)
	gv.exit_game()
	await pause(0.5)
	check("ended by leaving", mine().size() == 3)

	var ps: PageStack = root.launcher.pages
	ps.push(root.launcher.menu().page("videos"))
	await shot("r6-list")
	ps.push(Recording.video_page(ps, mine()[0]))
	await shot("r7-video")
	Recording.remove(mine()[0].name)
	check("deleted", mine().size() == 2)
	print("record done")
	root.get_tree().quit()
