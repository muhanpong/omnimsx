extends "res://scripts/saves_tour.gd"
# Check of what is one item of the library (OMNIMSX_TOUR=group): cartridges
# with long, similar names stay apart, items that shared a key before 0.4.41
# get their own records and saved states, files taken apart by hand and put
# back. Prints "group ok/FAIL: ..." lines.

const A := "rtype-msx_2026-12-25_2058_5bf8469_stage3_godmode_272872"
const B := "rtype-msx_2026-12-25_2058_5bf8469_stage3_godmode_3f01aa"
const C := "rtype-msx_2026-12-25_2058_5bf8469_stage3_normal_11c0de"
const OLD := "rtype-msx_2026-12-25_2058_5bf8469_stage3"

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("group %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func with(name: String) -> Dictionary:
	for g in Omni.library + Omni.hidden_games:
		if g.files.any(func(f): return f.get_file() == name):
			return g
	return {}

func keys(names: Array) -> Array:
	return names.map(func(n): return with(n).get("key", "?"))

# each file name with those it shares an item with
func check_sets() -> void:
	var d := "/x/software/"
	for c in [
		["cartridges", ["roms/%s.rom" % A, "roms/%s.rom" % B, "roms/Ys (Disk 1).rom", "roms/Ys (Disk 2).rom"], [1, 1, 1, 1]],
		["a cartridge and a disk", ["roms/Ys.rom", "disks/Ys.dsk"], [1, 1]],
		["one name in two folders", ["a/Ys.dsk", "b/Ys.dsk", "a/Xak.rom", "b/Xak.rom"], [1, 1, 1, 1]],
		["a set in each folder", ["a/Ys (Disk 1).dsk", "a/Ys (Disk 2).dsk", "b/Ys (Disk 1).dsk", "b/Ys (Disk 2).dsk"], [2, 2]],
		["one disk as two types", ["a/Ys.dsk", "a/Ys.xsa"], [1, 1]],
		["a set in two folders", ["a/Ys (Disk 1).dsk", "b/Ys (Disk 2).dsk"], [2]],
		["di1 and di2", ["a/Ys.di1", "a/Ys.di2"], [2]],
		["sides of a tape", ["a/Ys (Side A).cas", "a/Ys (Side B).cas"], [2]]]:
		var got: Array = DiskNames.games(c[1].map(func(n): return d + n)).map(func(g): return g.files.size())
		check("sets, " + c[0], got == c[2], got)

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	check_sets()
	var soft := Omni.user_dir + "/share/software/"
	var rom := FileAccess.get_file_as_bytes("res://content/hello.rom")
	file(soft + "roms/%s.rom" % A, rom)
	rom.resize(32768)
	file(soft + "roms/%s.rom" % B, rom)
	# as 0.4.40 left it: one item, a record, states of either cartridge
	for x in [["1", A], ["auto", A], ["quick", B]]:
		await start({"key": OLD, "title": OLD, "files": [soft + "roms/%s.rom" % x[1]], "kind": "rom", "record": {}})
		gv.cmd("savestate %s_%s" % [OLD, x[0]])
		gv.cmd("savestate_status %s_%s -wait" % [OLD, x[0]])
		await leave()
		if x[0] == "auto":
			DirAccess.copy_absolute(SavedStates.path(OLD + "_auto"), SavedStates.path("keep"))
	DirAccess.rename_absolute(SavedStates.path("keep"), SavedStates.path(OLD + "_auto"))
	Omni.save_game_record(OLD, {"machine": "C-BIOS_MSX2", "exts": [], "title": "", "played": 5.0, "state_sources": {OLD + "_quick": "X"}})
	DirAccess.remove_absolute(Omni.ui_path("keys.json"))
	Omni.scan_library()
	var a := with(A + ".rom")
	var b := with(B + ".rom")
	check("two items", a.files.size() == 1 and b.files.size() == 1 and a.key == OLD and b.key != OLD, [a.key, b.key])
	check("both have the machine", a.record.get("machine") == "C-BIOS_MSX2" and b.record.get("machine") == "C-BIOS_MSX2")
	var states := func(g): return SavedStates.of(g.key).map(func(s): return s.state.trim_prefix(g.key)).filter(func(s): return s != "_undo")
	var sa: Array = states.call(a)
	sa.sort()
	check("each has its states", sa == ["_1", "_auto"] and states.call(b) == ["_quick"], [sa, states.call(b)])
	check("and what they say", b.record.get("state_sources", {}) == {b.key + "_quick": "X"}, b.record)
	await start(b)
	check("its state loads", gv.cmd("loadstate %s_quick" % b.key).ok and str(gv.cmd("machine_info media").result) != "" and gv.media.path_in("carta") == b.files[0], gv.media.path_in("carta"))
	await leave()

	# the one that sorts first came later and was never played
	DirAccess.remove_absolute(Omni.ui_path("keys.json"))
	DirAccess.remove_absolute(Omni.ui_path("game/%s.json" % b.key))
	for st in SavedStates.of(b.key):
		DirAccess.remove_absolute(SavedStates.path(st.state))
	Omni.save_game_record(OLD, {"machine": "C-BIOS_MSX2", "romtype": "ASCII16"})
	OS.execute("touch", ["-d", "2026-01-01", a.files[0]])
	Omni.scan_library()
	b = with(B + ".rom")
	check("the older file keeps the record", with(A + ".rom").key == OLD and with(A + ".rom").record.get("romtype") == "ASCII16" and b.key != OLD and not b.record.has("romtype"), b.record)

	# more of them, one gone, one moved: everyone keeps the key
	var was := keys([A + ".rom", B + ".rom"])
	file(soft + "roms/%s.rom" % C, rom)
	Omni.scan_library()
	check("a third one starts anew", keys([A + ".rom", B + ".rom"]) == was and not with(C + ".rom").key in was and with(C + ".rom").record.is_empty())
	DirAccess.make_dir_recursive_absolute(soft + "builds")
	DirAccess.rename_absolute(soft + "roms/%s.rom" % B, soft + "builds/%s.rom" % B)
	Omni.scan_library()
	check("moved", keys([A + ".rom", B + ".rom"]) == was)
	root.launcher.pages.reset(root.launcher.library_page())
	await wait(3)
	await shot("g1-library")
	Omni.delete_game(with(A + ".rom"))
	check("deleted with its states", keys([B + ".rom"]) == [was[1]] and SavedStates.of(OLD).is_empty())

	# one file added, played, then one with a similar name (Arthur 12-25), and
	# another build of the very same name
	var inbox := Omni.user_dir.get_base_dir() + "/inbox/"
	var one := "space-manbow-homebrew_2026-12-25_1814_37bedf4_godmode_2dc07d.rom"
	var two := "space-manbow-homebrew_2026-12-25_1814_37bedf4_godmode_2dc07e.rom"
	file(inbox + one, rom)
	Omni.receive(PackedStringArray([inbox + one]))
	var first: String = with(one).key
	Omni.save_game_record(first, {"machine": "C-BIOS_MSX1", "played": 7.0})
	rom[-1] = 1
	file(inbox + two, rom)
	Omni.receive(PackedStringArray([inbox + two]))
	rom[-1] = 2
	file(inbox + one, rom)
	Omni.receive(PackedStringArray([inbox + one]))
	var third := with(one.replace(".rom", "-2.rom"))
	check("added one after the other", with(one).key == first and with(one).record.get("machine") == "C-BIOS_MSX1" \
		and [with(one), with(two), third].all(func(g): return g.files.size() == 1) and with(two).record.is_empty() and third.key != with(two).key, [first, with(two).key, third.key])

	# taken apart by hand
	for i in [1, 2, 3]:
		file(soft + "disks/Quest (Disk %d of 3).dsk" % i, rom)
	Omni.scan_library()
	var q := with("Quest (Disk 1 of 3).dsk")
	var names := [1, 2, 3].map(func(i): return "Quest (Disk %d of 3).dsk" % i)
	check("a set", q.files.size() == 3)
	Omni.save_game_record(q.key, {"machine": "C-BIOS_MSX1", "exts": []})
	file(SavedStates.path(q.key + "_quick"), rom)
	var l: Launcher = root.launcher
	l.pages.push(l.game_page(q))
	await wait(3)
	await shot("g2-game")
	l.pages.push(l.split_page(q))
	await wait(3)
	await shot("g3-split")
	Omni.set_apart(q, [q.files[1]])
	check("one taken out", with(names[1]).files.size() == 1 and with(names[0]).files.size() == 2 and with(names[0]).key == q.key and with(names[1]).record.get("machine") == "C-BIOS_MSX1")
	Omni.set_apart(q, q.files)
	var three := keys(names)
	check("all apart", three[0] == q.key and three[1] != three[2] and not q.key in three.slice(1) and with(names[2]).record.get("machine") == "C-BIOS_MSX1", three)
	check("the state stays with the first", SavedStates.of(three[0]).size() == 1)
	Omni.scan_library()
	check("still so after another look", keys(names) == three)
	l.pages.reset(l.library_page())
	l.pages.push(l.game_page(with(names[1])))
	await wait(3)
	await shot("g4-apart")
	var joint := Omni.joint_files(with(names[1]))
	Omni.set_apart(with(names[1]), joint, false)
	check("one again", joint.size() == 3 and with(names[1]).files.size() == 3 and with(names[1]).key == q.key, with(names[1]))
	print("group done")
	root.get_tree().quit()
