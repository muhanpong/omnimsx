extends "res://scripts/tour.gd"
# Check of the letters in front of long lists (OMNIMSX_TOUR=index): makes a
# library of small files, then touches, slides and scrolls. Prints
# "index ok/FAIL: ..." lines.

const NAMES := ["10-Yard Fight", "1942", "Aleste", "Aleste 2", "Antarctic Adventure", "Bubble Bobble", "Castle", "Dragon Slayer",
	"Eggerland Mystery", "F-1 Spirit", "Gradius", "Hydlide", "Illusion City", "Jagur", "King's Valley", "Knightmare", "Laydock",
	"Metal Gear", "Nemesis 2", "Out Run", "Penguin Adventure", "Quarth", "R-Type", "Salamander", "SD Snatcher", "Space Manbow",
	"Treasure of Usas", "Undeadline", "Vampire Killer", "Warroid", "Xevious", "Ys", "Zanac", "zoom 909", "[demo] Unknown Reality",
	"가면라이더", "꾀돌이", "대마성", "슈퍼보이", "요술나무", "ドラゴンクエスト", "魔城伝説"]

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("index %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func settle(n := 3) -> void:
	for i in n:
		await root.get_tree().process_frame

func letters(ps: PageStack) -> String:
	return "".join(ps.index.entries.map(func(e): return "^" if e[0] == AzIndex.TOP else e[0]))

# a finger on the letters (the viewport makes the mouse events of it)
func touch(ps: PageStack, letter: String, how: String) -> void:
	var z := ps.index
	var i := 0
	for k in z.entries.size():
		if z.entries[k][0] == letter:
			i = k
	var at := z.global_position + Vector2(z.size.x / 2.0, AzIndex.PAD + z.cell() * (i + 0.5))
	at = root.get_viewport().get_screen_transform() * at
	var e: InputEvent
	if how == "drag":
		e = InputEventScreenDrag.new()
	else:
		e = InputEventScreenTouch.new()
		e.pressed = how == "down"
	e.index = 0
	e.position = at
	Input.parse_input_event(e)
	await settle()

# the rows of the list, in two columns too (Cells)
func rows(ps: PageStack) -> Array:
	var out := []
	for c in ps.body.get_children():
		if not c.is_queued_for_deletion():
			out.append_array(c.shown() if c is Cells else [c])
	return out.filter(func(c): return c is Button)

# the first row wholly in view
func first_row(ps: PageStack) -> String:
	for c in rows(ps):
		if c.global_position.y - ps.body.global_position.y >= ps.scroll.scroll_vertical:
			return c.find_children("*", "Label", true, false)[0].text
	return ""

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	var ps: PageStack = root.launcher.pages
	var roms := Omni.user_dir + "/share/software/roms/"
	DirAccess.make_dir_recursive_absolute(roms)
	var made := func(names: Array):
		for n in names:
			var f := FileAccess.open(roms + n + ".rom", FileAccess.WRITE)
			f.store_buffer(FileAccess.get_file_as_bytes("res://content/hello.rom"))
			f.store_string(n)
			f.close()
	for want in [["Aleste", "A"], ["aleste", "A"], ["1942", "0"], ["[x]", "#"], ["", "#"], ["가", "ㄱ"], ["꾀", "ㄱ"], ["힣", "ㅎ"], ["ド", "あ"], ["魔", "あ"], ["Ｂ", "B"], ["가", "ㄱ"]]:
		if AzIndex.letter_of(want[0]) != want[1]:
			check("letter of " + want[0], false, AzIndex.letter_of(want[0]))
	made.call(NAMES.slice(0, AzIndex.LONG - 1))
	Omni.scan_library()
	await settle()
	check("a short list has none", not ps.index.visible)
	made.call(NAMES)
	Omni.scan_library()
	for g in Omni.library:   # the records of an earlier run are still there
		var rec := Omni.game_record(g.key)
		if rec.has("played"):
			rec.erase("played")
			Omni.save_game_record(g.key, rec)
	Omni.scan_library()
	await settle()
	check("letters", letters(ps) == "#0ABCDEFGHIJKLMNOPQRSTUVWXYZㄱㄷㅅㅇあ", letters(ps))
	var listed := rows(ps).size() + ps.index.late.size()   # the last ones are made when seen
	check("all games listed", listed == NAMES.size(), listed)
	# two games played: on top too, and an arrow back there
	for g in Omni.library:
		if g.title in ["Zanac", "Metal Gear"]:
			var rec := Omni.game_record(g.key)
			rec["played"] = Time.get_unix_time_from_system() - (100.0 if g.title == "Zanac" else 9000.0)
			Omni.save_game_record(g.key, rec)
	Omni.scan_library()
	await settle()
	check("played last on top", letters(ps).begins_with("^#0A") and first_row(ps) == "Zanac", first_row(ps))
	await shot("i1-library")
	await touch(ps, "M", "down")
	check("touch goes to M", first_row(ps) == "Metal Gear", first_row(ps))
	await shot("i2-touch")
	await touch(ps, "S", "drag")
	check("slide to S", first_row(ps) == "Salamander" and ps.depth() == 1, first_row(ps))
	await touch(ps, "あ", "drag")
	check("the last letter stays lit", ps.index.entries[ps.index.current][0] == "あ")
	await shot("i3-end")
	await touch(ps, "G", "drag")
	await touch(ps, "G", "up")
	check("let go", not ps.index.held and first_row(ps) == "Gradius" and ps.depth() == 1, first_row(ps))
	ps.scroll.scroll_vertical = int(ps.index.place_of(5)) + 30
	await settle()
	check("scrolling lights the letter", ps.index.current == 5, ps.index.current)
	# back from a game: the same place
	var was := ps.scroll.scroll_vertical
	ps.push(root.launcher.game_page(Omni.library[0]))
	await settle()
	check("no letters on a game's page", not ps.index.visible)
	ps.back()
	await settle()
	check("back to the same place", ps.scroll.scroll_vertical == was and ps.index.visible)
	# gamepad: right and left go by letters
	await touch(ps, "G", "down")
	await touch(ps, "G", "up")
	await tap(JOY_BUTTON_DPAD_DOWN)
	root.pad_nav.go_to(rows(ps).filter(func(c): return c.global_position.y > ps.index.entries[8][1].global_position.y)[0], root.pad_nav.regions())
	var seen := []
	for b in [JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_LEFT]:
		await tap(b)
		await settle()
		seen.append(root.pad_nav.target.find_children("*", "Label", true, false)[0].text)
	check("gamepad by letters", seen == ["Gradius", "Hydlide", "Gradius"], seen)
	await shot("i4-pad")
	root.pad_nav.on = false
	await touch(ps, AzIndex.TOP, "down")
	await touch(ps, AzIndex.TOP, "up")
	check("the arrow goes to the top", ps.scroll.scroll_vertical == 0)
	# the other long lists
	for p in [["i5-machines", root.launcher.machine_page(Omni.library[0])], ["i6-extensions", root.launcher.extension_page(Omni.library[0])], ["i7-mappers", root.launcher.mapper_page(Omni.library[0])]]:
		ps.push(p[1])
		await settle()
		print("index list %s: %s" % [p[0], letters(ps)])
		if ps.index.visible:
			await touch(ps, "S", "down")
		await shot(p[0])
		if ps.index.visible:
			await touch(ps, "S", "up")
		ps.back()
		await settle()
	root.start_game(Omni.library[0], false)
	var gv: GameView = root.game_view
	await started(gv)
	gv.set_paused(true)
	gv.pages.push(gv.add_extension_page())
	await settle()
	check("in the game too", gv.pages.index.visible, letters(gv.pages))
	await touch(gv.pages, "S", "down")
	await shot("i8-game-extensions")
	await touch(gv.pages, "S", "up")
	gv.exit_game()
	await settle(10)
	print("index done")
	root.get_tree().quit()
