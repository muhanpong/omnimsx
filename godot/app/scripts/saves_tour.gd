extends "res://scripts/swap_tour.gd"
# Check of what each kind of saved state brings back (OMNIMSX_TOUR=saves):
# the ROM beside the game, the disk and the hard disk with their contents;
# after 불러오기, 되돌리기, the list, 이어 하기, and a state that does not
# load. The drives need system ROMs (NMS 8255, Sunrise IDE), so CI checks the
# cartridges and the packing only. Prints "saves ok/FAIL: ..." lines.

const MACHINE := "Philips_NMS_8255"

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("saves %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	place = Omni.user_dir.get_base_dir() + "/saves-test"
	DirAccess.make_dir_recursive_absolute(dir)
	var rom := FileAccess.get_file_as_bytes("res://content/hello.rom")
	var soft := Omni.user_dir + "/share/software/"
	file(soft + "roms/Swap.rom", rom)
	rom.resize(32768)
	file(soft + "roms/Second.rom", rom)
	Omni.scan_library()
	pack_test()
	await beside_test()
	await drive_test()
	print("saves done")
	root.get_tree().quit()

# the file as the drive has it, written through openMSX
func add(drive: String, name: String) -> void:
	var from := place + "/" + name
	file(from, ("contents of " + name).to_utf8_buffer())
	var r := gv.cmd("diskmanipulator import %s %s" % [drive, Media.tcl(from)])
	if not r.ok:
		check("import " + name, false, r.result)

# the names on a drive, as openMSX reads them
func names(drive: String) -> String:
	var out := []
	for line in str(gv.cmd("diskmanipulator dir " + drive).result).split("\n", false):
		out.append(line.get_slice(" ", 0))
	return " ".join(out)

func both() -> String:
	return names("diska") + " | " + names("hda")

func pack_test() -> void:
	var path := Omni.user_dir + "/share/software/my-media/pack.dsk"
	var a := PackedByteArray()
	a.resize(737280)
	a[600000] = 7
	var b := a.duplicate()
	b[5] = 9
	file(path, b)
	DirAccess.make_dir_recursive_absolute(StateMedia.store())
	var was := StateMedia.pack(a, StateMedia.store())
	check("empty pieces cost nothing", was.pieces.count("") == 2 and DirAccess.get_files_at(StateMedia.store()).size() == 1, was)
	var now := StateMedia.put_back(path, was)
	check("contents go back", FileAccess.get_file_as_bytes(path) == a and not now.is_empty())
	check("and what was there again", not StateMedia.put_back(path, now).is_empty() and FileAccess.get_file_as_bytes(path) == b)
	check("nothing to do", StateMedia.put_back(path, now).is_empty())
	check("a list of what was replaced", StateMedia.versions(path).size() == 2)
	StateMedia.put_back(path, was)
	DirAccess.remove_absolute(StateMedia.piece_path(now.pieces[0]))
	check("a piece is missing: the image is left alone", StateMedia.put_back(path, now).is_empty() and FileAccess.get_file_as_bytes(path) == a)
	DirAccess.remove_absolute(StateMedia.versions_path(path))
	StateMedia.sweep()
	check("unused pieces go", DirAccess.get_files_at(StateMedia.store()).is_empty())
	DirAccess.remove_absolute(path)

func beside_test() -> void:
	var g := game("Swap")
	var own: String = g.files[0]
	var second: String = game("Second").files[0]
	Omni.save_game_record(g.key, {"exts": []})
	await start(g)
	gv.media.insert("cartb", second)
	gv.set_mapper("cartb", "ASCII16")
	gv.cmd("savestate Swap_1")
	gv.media.eject("cartb")
	check("out", at("cartb") == "" and Omni.beside(g).is_empty())
	gv.load_named("Swap_1")
	check("a saved state brings the other slot's ROM", at("carta") == own and at("cartb") == second and gv.cart_in("cartb").mapper == "ASCII16", gv.media.places())
	gv.media.eject("cartb")
	gv.media.insert("cartb", second)
	await leave()
	await start(g, true)
	check("이어 하기 too", at("cartb") == second and gv.cart_in("cartb").mapper == "ASCII16", gv.media.places())
	await leave()
	root.launcher.pages.push(root.launcher.game_page(g))
	await shot("v1-game-page")
	root.launcher.pages.back()
	await start(g)
	check("from the beginning too, mapper and all", at("carta") == own and at("cartb") == second and gv.cart_in("cartb").mapper == "ASCII16", gv.media.places())
	gv.media.swap("carta", "cartb")
	await leave()
	await start(g)
	check("in its place", at("carta") == second and at("cartb") == own, gv.media.places())
	await leave()
	await start(game("Second"))
	check("the other game alone is as before", at("carta") == second and at("cartb") == "", gv.media.places())
	await leave()
	Omni.save_game_record(g.key, {"exts": [Y8960], "beside": [Media.to_record(second)]})
	await start(g)
	check("three cartridges: an expander", gv.media.places().size() == 3 and Omni.EXPANDER in [at("carta"), at("cartb")], gv.media.places())
	await leave()

func drive_test() -> void:
	if not Omni.machine_ready(Omni.machine_by_id(MACHINE)) or Omni.hdd_extension() == "":
		print("saves: no system ROMs, the drives are not checked")
		return
	var g := game("Swap")
	var floppy := Media.create_blank("d720", "One")
	var hard := Media.create_blank("hd32", "Hard")
	Omni.save_game_record(g.key, {"exts": [Omni.hdd_extension()], "machine": MACHINE, "media": {"diska": Media.to_record(floppy), "hda": Media.to_record(hard)}})
	await start(g)
	gv.set_paused(true)
	add("diska", "A.TXT")
	add("hda", "A.TXT")
	var t := Time.get_ticks_msec()
	gv.cmd("savestate Swap_1")
	var first := Time.get_ticks_msec() - t
	StateMedia.settle()
	for id in ["diska", "hda"]:
		add(id, "B.TXT")
	gv.do_save()
	t = Time.get_ticks_msec()
	gv.cmd("savestate Swap_2")
	print("saves: first save %d ms, a later one %d ms, pieces %d KB" % [first, Time.get_ticks_msec() - t, store_size() >> 10])
	for id in ["diska", "hda"]:
		add(id, "C.TXT")
	check("three files", both() == "a.txt b.txt c.txt | a.txt b.txt c.txt", both())
	gv.do_load()
	check("빠른 저장: two", both() == "a.txt b.txt | a.txt b.txt", "%s | %s" % [both(), said()])
	await shot("v2-loaded")
	check("both can be written", not "readonly" in gv.media.flags("diska") and not "readonly" in gv.media.flags("hda") and gv.media.hdd_locked() == "")
	await press("되돌리기")
	check("되돌리기: three again", both() == "a.txt b.txt c.txt | a.txt b.txt c.txt", both())
	gv.load_named("Swap_1", "저장 1")
	check("저장 목록: one", both() == "a.txt | a.txt" and FileAccess.get_file_as_bytes(floppy).size() == 737280, both())
	# written without a save since: the undo state goes over it
	add("diska", "D.TXT")
	gv.cmd("loadstate Swap_undo")
	check("nothing of the running machine gets in between", both() == "a.txt b.txt c.txt | a.txt b.txt c.txt", both())
	check("what was there is in the list", StateMedia.versions(floppy).size() == 3, StateMedia.versions(floppy).map(func(v): return v.time))
	gv.pages.reset(gv.root_page())
	gv.media.open_slot("diska")
	await shot("v3-drive-page")
	gv.cmd("proc omni_fdd_busy {} {return 0}")
	gv.media.put_version("diska", floppy, StateMedia.versions(floppy)[0].entry)
	check("and can be put back", names("diska") == "a.txt d.txt", names("diska") + " " + said())
	# a state that does not load leaves the disks alone
	var before := both()
	file(SavedStates.path("Swap_9"), "no state".to_utf8_buffer())
	DirAccess.copy_absolute(StateMedia.list_path("Swap_1"), StateMedia.list_path("Swap_9"))
	check("a broken state: as it was", not gv.cmd("loadstate Swap_9").ok and both() == before, both())
	gv.set_paused(false)
	await leave()
	# another game wrote on the disk meanwhile
	var bytes := FileAccess.get_file_as_bytes(floppy)
	bytes[700000] = 1
	file(floppy, bytes)
	await start(g, true)
	check("이어 하기: as it was left", both() == before and FileAccess.get_file_as_bytes(floppy)[700000] == 0 and "그때로" in gv.toast.text, gv.toast.text)
	check("the other game's is in the list", StateMedia.versions(floppy).size() == 3)
	check("the images are the game's still", at("diska") == floppy and at("hda") == hard)
	# saved by itself, and the picture of a crash: loaded without leaving
	gv.since_autosave = GameView.AUTOSAVE
	await pause(0.3)
	StateMedia.settle()
	add("hda", "E.TXT")
	gv.cmd("loadstate Swap_auto")
	check("자동 저장", both() == before, both())
	await leave()
	var pieces := store_size()
	Omni.delete_files(["1", "2", "9", "quick", "undo", "auto"].map(func(s): return StateMedia.list_path("Swap_" + s)))
	for f in [floppy, hard]:
		DirAccess.remove_absolute(StateMedia.versions_path(f))
	StateMedia.sweep()
	check("without states no pieces (but the empty second drive's)", store_size() < pieces, "%d KB -> %d KB" % [pieces >> 10, store_size() >> 10])

func store_size() -> int:
	var n := 0
	for f in DirAccess.get_files_at(StateMedia.store()):
		n += FileAccess.get_size(StateMedia.store() + "/" + f)
	return n
