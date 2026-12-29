extends Node
# OMNIMSX_TOUR=menu: the menu stays inside the screen whatever a file is
# called, nothing the player did gets lost by one press, and the menu works by
# keys. Needs no system ROMs. At a phone's sizes (OMNIMSX_TOUCH) and on a
# computer; what does not apply there is left out.

var root: Control
var dir := ""
var gv: GameView
const LONG := "The Adventures of a Very Long File Name (1988) (Example Soft) (Disk %d of 4).dsk"

func wait(n := 3) -> void:
	for i in n:
		await get_tree().process_frame

func sec(s: float) -> void:
	await get_tree().create_timer(s).timeout

func check(what: String, ok: bool, more: Variant = "") -> void:
	print("menu ", "ok: " if ok else "FAIL: ", what, "" if str(more) == "" else " (%s)" % str(more))

func snap(name: String) -> void:
	await wait(4)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])

func press_key(code: int, shift := false) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		e.shift_pressed = shift
		Input.parse_input_event(e)
		await wait(2)

func run(main: Control, shot_dir: String) -> void:
	root = main
	dir = shot_dir
	DirAccess.make_dir_recursive_absolute(dir)
	make_files()
	Omni.scan_library()
	root.launcher.pages.reset(root.launcher.library_page())
	if Omni.machine_ready(Omni.machine_by_id("Philips_NMS_8250")):
		await start("disk", "Philips_NMS_8250")
		await disk_chip()
		gv.exit_game()
		await wait(5)
	else:
		print("menu skipped: a game on disks (no system ROMs)")
	await start("rom", "C-BIOS_MSX2+")
	await widths()
	await holds()
	await panels()
	await undo()
	await failures()
	await confirms()
	await machines()
	await by_keys()
	gv.exit_game()
	await wait(5)
	print("menu done")
	get_tree().quit()

func disk_chip() -> void:
	gv.set_paused(true)
	await wait(4)
	var b := chip(gv.pages.related_row, "미디어")
	check("the chip says which disk", b != null and b.text == "미디어 · 디스크 1/4", b.text if b != null else "")
	check("menu of a disk game inside the screen", outside(gv.menu_layer).is_empty(), outside(gv.menu_layer))
	await snap("0-disk-menu")
	gv.set_paused(false)

func make_files() -> void:
	DirAccess.make_dir_recursive_absolute(Omni.user_dir + "/share/software/roms")
	var rom := FileAccess.open(Omni.user_dir + "/share/software/roms/Scene.rom", FileAccess.WRITE)
	rom.store_buffer(FileAccess.get_file_as_bytes("res://content/hello.rom"))
	rom.close()
	var to := Omni.user_dir + "/share/software/disks"
	DirAccess.make_dir_recursive_absolute(to)
	for i in range(1, 5):
		var f := FileAccess.open(to + "/" + LONG % i, FileAccess.WRITE)
		var bytes := PackedByteArray()
		bytes.resize(737280)
		bytes[0] = i
		f.store_buffer(bytes)

func start(kind: String, machine: String) -> void:
	var g: Dictionary = Omni.library.filter(func(x): return x.kind == kind)[0]
	var rec := Omni.game_record(g.key)
	rec["machine"] = machine
	rec["exts"] = []
	Omni.save_game_record(g.key, rec)
	root.start_game(g, false)
	await started()

func started() -> void:
	gv = root.game_view
	while not gv.running or gv.gamepad == null:
		await wait()
	await sec(1.0)

func outside(from: Node) -> Array:
	var out := []
	for c in from.find_children("*", "Control", true, false):
		if c.is_visible_in_tree() and (c is BaseButton or c is Label) and not c.get_parent() is Marquee and not c.is_queued_for_deletion():
			var r: Rect2 = c.get_global_rect()
			if r.size.x > 0 and (r.position.x < -1 or r.end.x > gv.size.x + 1):
				out.append("%s %d..%d" % [c.text if c.text != "" else c.get_class(), r.position.x, r.end.x])
	return out

func chips(row: Node) -> Array:
	return row.get_children().filter(func(c): return c is Button and not c.is_queued_for_deletion())

func chip(row: Node, text: String) -> Button:
	for c in chips(row):
		if c.text.begins_with(text):
			return c
	return null

func body_row(text: String) -> Button:
	for l in gv.pages.body.find_children("*", "Label", true, false):
		if l.text == text and not l.is_queued_for_deletion():
			var p: Node = l
			while not p is Button:
				p = p.get_parent()
			return p if not p.is_queued_for_deletion() else null
	return null

func widths() -> void:
	gv.set_paused(true)
	await wait(4)
	check("menu inside the screen", outside(gv.menu_layer).is_empty(), outside(gv.menu_layer))
	await snap("1-menu")
	# whatever name comes along
	gv.pages.push({"title": "시험", "build": func(body): body.add_child(UI.chips([UI.chip(LONG, false, Callable()), UI.chip(LONG, true, Callable())])),
		"related": [["미디어", Callable(), LONG]]})
	gv.pages.result("넣었습니다: " + LONG, [["되돌리기", Callable()], ["계속하기", Callable()]])
	await wait(4)
	check("long names inside the screen", outside(gv.menu_layer).is_empty(), outside(gv.menu_layer))
	await snap("2-long")
	gv.pages.result("짧은 말")
	await wait(4)
	var l: Label = gv.pages.result_row.get_children().filter(func(c): return not c.is_queued_for_deletion())[0]
	check("a short result on one line", l.get_line_count() == 1, l.get_line_count())
	gv.set_paused(false)
	await wait()

func holds() -> void:
	var b := Button.new()
	gv.add_child(b)
	b.size = Vector2(48, 48)
	Hold.attach(b, func(): return [["디스크 드라이브 A", Callable()], ["디스크 드라이브 B", Callable()], ["빼기", Callable()], [LONG, Callable()], ["새 디스크", Callable()]])
	var bad := []
	for at in [Vector2(4, 4), Vector2(gv.size.x - 52, 4), Vector2(4, gv.size.y - 52), gv.size - Vector2(52, 52), gv.size / 2]:
		b.position = at
		await wait(2)
		var h: Hold = b.get_child(0)
		h.press_pos = b.get_global_rect().get_center()
		h.open()
		await wait(2)
		var screen := Rect2(Vector2.ZERO, gv.size)
		var list := h.bar.get_children()
		for i in list.size():
			var r: Rect2 = list[i].get_global_rect()
			if not screen.encloses(r) or r.intersects(b.get_global_rect()) or list.slice(i + 1).any(func(o): return o.get_global_rect().intersects(r)):
				bad.append([at, i, r])
			h.highlight(r.get_center())
			if h.chosen != i:
				bad.append([at, "slide", i, h.chosen])
		if at == gv.size / 2:
			await snap("3-hold")
		h.close()
	check("held rows inside the screen, each can be reached", bad.is_empty(), bad)
	b.queue_free()

func panels() -> void:
	if gv.touch == null or not gv.is_portrait():
		return
	for which in ["keys", "menu", ""]:
		gv.console.show_panel(which)
		await wait(5)
		var bad := []
		for k in (gv.console.panel.find_children("*", "Button", true, false) if which != "" else []):
			var r: Rect2 = k.get_global_rect()
			if not Rect2(Vector2.ZERO, gv.size).encloses(r):
				bad.append([k.text, "outside", r])
			if gv.touch.visible and gv.touch.reaches(r):
				bad.append([k.text, "under the pad"])
			for o in [gv.menu_button, gv.rotate_button]:
				if o != null and o.visible and o.get_global_rect().intersects(r):
					bad.append([k.text, "under a corner key"])
		check("panel '%s' clear of the pad" % which, bad.is_empty(), bad.slice(0, 4))
		print("menu note: '%s' pad %s, corner keys %s" % [which, gv.touch.visible, gv.menu_button.visible])
		await snap("4-panel-" + which)
		if which != "":
			gv.set_paused(true)
			await wait()
			gv.set_paused(false)
			await wait(4)
			check("the same after the menu", not gv.touch.visible == gv.pad_away and not gv.menu_button.visible == gv.corners_away)
	check("closed: the pad is back", gv.touch.visible and gv.menu_button.visible)

func poke(n: int) -> void:
	gv.cmd("debug write memory 0xE000 %d" % n)

func peek() -> int:
	return int(gv.cmd("debug read memory 0xE000").result)

func undo() -> void:
	for way in [["held menu button", func(): gv.quick_items()[1][1].call()], ["quick key", gv.load_now]]:
		poke(10)
		gv.save_quick()
		await sec(0.3)
		poke(20)
		way[1].call()
		await wait(2)
		var loaded := peek()
		gv.set_paused(true)
		await wait(3)
		var b := chip(gv.pages.result_row, "되돌리기")
		if b == null:
			check("%s: the menu offers the way back" % way[0], false)
			gv.set_paused(false)
			continue
		await snap("5-undo")
		b.pressed.emit()
		await wait(2)
		check("%s: the menu gives the scene back" % way[0], loaded == 10 and peek() == 20, "%d %d" % [loaded, peek()])
		gv.set_paused(false)
		gv.set_paused(true)
		await wait(2)
		check("offered once", chip(gv.pages.result_row, "되돌리기") == null)
		gv.set_paused(false)
		await wait(2)

func failures() -> void:
	gv.set_paused(true)
	# a folder where the file should go: cannot be written
	var path := SavedStates.path(gv.quick_name())
	DirAccess.remove_absolute(path)
	DirAccess.make_dir_absolute(path)
	gv.do_save()
	await sec(1.5)
	DirAccess.remove_absolute(path)
	var l: Label = gv.pages.result_row.get_children().filter(func(c): return not c.is_queued_for_deletion())[0]
	check("a failed save is told in the menu", l.text.begins_with("저장하지 못했습니다") and l.is_visible_in_tree(), l.text)
	await snap("6-failed")
	gv.show_toast("알림", 1.0)
	check("a notice lies over the menu", gv.toast.get_index() > gv.menu_layer.get_index())
	gv.set_paused(false)

func confirms() -> void:
	var state := SavedStates.free_state(gv.game.key)
	poke(30)
	gv.cmd("savestate " + state)
	gv.has_state(state)
	poke(40)
	gv.set_paused(true)
	var s: Dictionary = SavedStates.of(gv.game.key).filter(func(x): return x.state == state)[0]
	var kept := FileAccess.get_md5(SavedStates.path(state))
	gv.pages.push(SavedStates.state_page(gv, s))
	await wait()
	for text in ["여기에 덮어쓰기", "지우기"]:
		var b := body_row(text)
		b.pressed.emit()
		b.pressed.emit()   # a double tap
		gv.has_state(state)
		check("%s: not by a double tap" % text, FileAccess.get_md5(SavedStates.path(state)) == kept and gv.pages.depth() == 2)
		if text == "지우기":
			await snap("7-confirm")
	await sec(4.3)
	check("the question goes away", body_row("여기에 덮어쓰기") != null and body_row("지우기") != null)
	var b := body_row("여기에 덮어쓰기")
	b.pressed.emit()
	await sec(0.7)
	b.pressed.emit()
	gv.has_state(state)
	check("the second press acts", FileAccess.get_md5(SavedStates.path(state)) != kept)
	gv.set_paused(false)
	await wait()

func machines() -> void:
	var key: String = gv.game.key
	var kept := func(): return SavedStates.of(key).filter(func(s): return s.name == SavedStates.MACHINE_NAME)
	poke(77)
	gv.set_paused(true)
	gv.change_machine("C-BIOS_MSX1")
	await wait()
	await started()
	check("another machine", gv.cmd("machine_info config_name").result == "C-BIOS_MSX1")
	await snap("8-machine")
	gv.change_machine("C-BIOS_MSX2")   # only looked at
	await wait()
	await started()
	check("one state for the scene", kept.call().size() == 1, kept.call())
	# leaving writes the automatic state over
	gv.exit_game()
	await wait(5)
	root.start_game(Omni.library.filter(func(x): return x.key == key)[0], false)
	await started()
	gv.set_paused(true)
	gv.load_named(kept.call()[0].state)
	await wait()
	check("the scene is back, on its machine", peek() == 77 and gv.cmd("machine_info config_name").result == "C-BIOS_MSX2+", peek())
	gv.set_paused(false)
	await wait()

func by_keys() -> void:
	var nav: PadNav = root.pad_nav
	await press_key(KEY_UP)
	check("a key of the game's in the game", not nav.on)
	gv.set_paused(true)
	await wait(3)
	await press_key(KEY_DOWN)
	check("the ring shows", nav.ring.visible and nav.target != null)
	await snap("9-keys")
	await press_key(KEY_TAB)
	check("Tab: a related menu", nav.target in chips(gv.pages.related_row))
	var name: String = nav.target.text
	await press_key(KEY_ENTER)
	await wait(3)
	check("Enter opens it", gv.pages.depth() == 2 and name.begins_with(gv.pages.title_label.text), gv.pages.title_label.text)
	var seen := {}
	for i in 12:
		await press_key(KEY_DOWN)
		seen[nav.target] = true
	check("arrows walk", seen.size() >= 2, seen.size())
	if root.desktop != null:
		await press_key(KEY_ESCAPE)
		check("Esc goes back", gv.pages.depth() == 1)
	gv.set_paused(false)
	await wait()
	# the first page: Enter on 계속하기
	gv.set_paused(true)
	await wait(3)
	await press_key(KEY_HOME)
	await press_key(KEY_ENTER)
	check("Enter on 계속하기 plays on", not gv.paused)
	# the search field keeps its letters
	gv.set_paused(true)
	var edit := LineEdit.new()
	gv.pages.body.add_child(edit)
	edit.grab_focus()
	await press_key(KEY_SPACE)
	check("typing is left alone", edit.has_focus())
	await press_key(KEY_DOWN)
	check("the arrow leaves the field", not edit.has_focus())
	gv.set_paused(false)
	await wait()
