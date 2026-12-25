extends Node
# Checks of disks, tapes and hard disks on real machines, without a person:
# blank media are made, BASIC saves on them, they come back at the next
# start. Needs system ROMs in the user folder, so it is not run in CI.
# Prints "media ok: ..." or "media FAIL: ..." per check, and saves shots.

const MACHINE := "Philips_NMS_8250"

var root: Node
var dir: String
var gv: GameView
var failures := 0

func check(what: String, ok: bool, detail := "") -> void:
	if not ok:
		failures += 1
	print("media %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func shot(name: String) -> void:
	for i in 2:
		await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])

func frames(n: int) -> void:
	for i in n:
		gv.core.run_frame()
	if gv.screen.texture == null:
		gv.screen.texture = gv.core.get_texture()

func type(text: String, wait := 400) -> void:
	gv.cmd("type " + Media.tcl(text).replace("\r", "\\r"))
	frames(wait)

func jog_back(seconds: float) -> void:
	if gv.jog.grab():
		gv.jog.roll(-seconds)
		while gv.jog.busy():
			gv.jog.step()

func dir_of(drive: String) -> String:
	return str(gv.cmd("diskmanipulator dir " + drive).result)

func start(g: Dictionary, resume := false) -> void:
	root.start_game(g, resume)
	await running()

func running() -> void:
	gv = root.game_view
	var until := Time.get_ticks_msec() + 60000   # the core starts on its own thread
	while not gv.running and not gv.diag_shown and Time.get_ticks_msec() < until:
		await root.get_tree().process_frame
	gv.set_process(false)
	gv.core.halt()

func quit_game() -> void:
	gv.exit_game()
	for i in 3:
		await root.get_tree().process_frame

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	var launcher: Launcher = root.launcher
	for m in [MACHINE, "Panasonic_FS-A1WSX"]:
		check("system ROMs of " + m, Omni.machine_ready(Omni.machine_by_id(m)))
	check("hard disk cartridge", Omni.hdd_extension() == "SunriseIDE_Nextor", Omni.hdd_extension())

	# --- files: kinds, receiving, names
	var src := dir + "/in"
	DirAccess.make_dir_recursive_absolute(src)
	for n in ["Quest (Disk 1 of 2)", "Quest (Disk 2 of 2)"]:
		DirAccess.rename_absolute(Media.create_blank("d720", "x"), "%s/%s.dsk" % [src, n])
	DirAccess.rename_absolute(Media.create_blank("hd32", "x"), src + "/Quest.dsk")
	var got := Omni.receive(PackedStringArray([src]))
	check("received", got.games == 3 and got.paths.size() == 3, str(got))
	check("hard disk by size", FileAccess.file_exists(Omni.user_dir + "/share/software/harddisks/Quest.dsk"))
	check("received again: same", Omni.receive(PackedStringArray([src])).same == 3)
	var quest: Dictionary = Omni.library.filter(func(g): return g.kind == "disk")[0]
	var drive: Dictionary = Omni.library.filter(func(g): return g.kind == "hdd")[0]
	check("disk set is one game, the hard disk another", quest.files.size() == 2 and drive.files.size() == 1)
	check("real machine for a disk game", Omni.machine_for(quest) == "Panasonic_FS-A1WSX", Omni.machine_for(quest))
	check("machine with memory for a hard disk", "mapper" in Omni.machine_by_id(Omni.machine_for(drive)).has, Omni.machine_for(drive))
	check("cartridge added for a hard disk", Omni.exts_for(drive) == ["SunriseIDE_Nextor"])
	check("cartridge game keeps C-BIOS", Omni.machine_for({"key": "none", "kind": "rom"}).begins_with("C-BIOS"))
	launcher.pages.reset(launcher.library_page())
	await shot("m01-library")
	launcher.pages.push(launcher.game_page(quest))
	await shot("m02-game")
	launcher.pages.push(launcher.game_media_page(quest))
	await shot("m03-game-media")
	launcher.pages.push(launcher.start_slot_page(quest, Media.slot("hda")))
	await shot("m04-start-hdd")
	launcher.pages.reset(launcher.library_page())
	launcher.pages.push(launcher.my_media_page())
	await shot("m05-my-media")

	# --- disk game: set, blank disk, remembered media
	var rec := {"machine": MACHINE}
	Omni.save_game_record(quest.key, rec)
	await start(quest)
	frames(1000)   # until the drive is quiet: before that a disk waits
	check("disk 1 in A", gv.media.path_in("diska") == quest.files[0])
	gv.set_paused(true)
	gv.pages.push(gv.media_page())
	await shot("m10-media")
	gv.media.open_slot("diska")
	await shot("m11-disk")
	gv.media.insert("diska", quest.files[1])
	check("disk 2 in A", gv.media.path_in("diska") == quest.files[1] and not gv.paused)
	check("the game's own drive is not remembered", not Omni.game_record(quest.key).has("media"))
	gv.set_paused(true)
	gv.media.create("diska", "d720")
	var blank := gv.media.path_in("diska")
	check("blank disk in A", blank.begins_with(Media.my_dir()) and FileAccess.get_size(blank) == 737280, blank)
	frames(900)   # long enough that the jog shuttle below starts from a moment with this disk in
	type("10 PRINT 1\rSAVE\"A:T.BAS\"\r")
	check("BASIC saved on the blank disk", dir_of("diska").contains("t.bas"), dir_of("diska"))
	await shot("m12-saved")
	# back before the save with the jog shuttle: openMSX protects the newer
	# disk, playing on from there makes it writable again
	if gv.jog != null:
		jog_back(10.0)
		check("jog: back before the save, disk protected", gv.jog.past and "readonly" in gv.media.flags("diska"), "past %s %s %s" % [gv.jog.past, gv.media.path_in("diska").get_file(), gv.media.flags("diska")])
		gv.jog.take_over()
		await shot("m12b-jog-back")
		type("10 PRINT 1\rSAVE\"A:T2.BAS\"\r")
		check("jog: playing on, disk writable", dir_of("diska").contains("t2.bas"), dir_of("diska") + str(gv.media.flags("diska")) + str(gv.cmd("get_screen").result).strip_edges())

	# --- tape: record, rewind, load
	gv.set_paused(true)
	gv.media.record()
	type("CSAVE\"T\"\r", 1300)
	check("jog: not while a tape records", gv.jog == null or not gv.jog.grab())
	check("recording", gv.media.tape_text().begins_with("녹음 중"), gv.media.tape_text())
	gv.set_paused(true)
	gv.pages.push(gv.media_page())
	gv.media.open_slot("cassetteplayer")
	await shot("m13-tape-recording")
	gv.media.rewind()
	await shot("m14-tape-rewound")
	gv.set_paused(false)
	type("NEW\rCLOAD\r", 1500)
	type("LIST\r", 60)
	await shot("m15-tape-loaded")
	check("program came back from the tape", str(gv.cmd("get_screen").result).contains("10 PRINT 1"), str(gv.cmd("get_screen").result).strip_edges())
	var tape := gv.media.path_in("cassetteplayer")
	# an empty recording goes away again
	gv.media.record()
	var unused := gv.media.path_in("cassetteplayer")
	gv.media.rewind()
	check("empty tape removed", not FileAccess.file_exists(unused) and gv.media.path_in("cassetteplayer") == "")
	gv.media.insert("cassetteplayer", tape)

	# --- hard disk while playing
	gv.set_paused(true)
	gv.pages.push(gv.media_page())
	gv.pages.push(gv.media.add_hdd_page())
	await shot("m16-add-hdd")
	var hd := Media.create_blank("hd32", quest.title)
	gv.media.attach(hd)
	check("jog: not with a hard disk", gv.jog == null or not gv.jog.grab())
	check("hard disk connected", gv.media.path_in("hda") == hd, gv.media.path_in("hda"))
	frames(1300)
	type("10 PRINT 1\rSAVE\"A:H.BAS\"\rFILES\r")
	check("BASIC saved on the hard disk", dir_of("hda").contains("h.bas"), dir_of("hda"))
	await shot("m17-hdd-saved")
	gv.cmd("savestate " + gv.quick_name())
	type("SAVE\"A:H2.BAS\"\r")
	gv.set_paused(true)
	gv.do_load()
	check("older state: the hard disk is as it was", gv.media.hdd_locked() == "" and dir_of("hda").contains("h.bas") and not dir_of("hda").contains("h2.bas"), dir_of("hda"))
	# a state from before 0.4.39 does not have its contents
	type("SAVE\"A:H2.BAS\"\r")
	check("BASIC saves on it again", dir_of("hda").contains("h2.bas"), dir_of("hda"))
	DirAccess.remove_absolute(StateMedia.list_path(gv.quick_name()))
	gv.do_load()
	check("a state without them: hard disk locked", gv.media.hdd_locked() == "hda")
	gv.pages.push(gv.media_page())
	gv.media.open_slot("hda")
	await shot("m18-hdd-locked")
	gv.media.insert("hda", hd)   # starts the game again
	await running()
	check("started again: writable", gv.media.path_in("hda") == hd and gv.media.hdd_locked() == "")
	var kept: Dictionary = Omni.game_record(quest.key).media
	check("remembered", kept.keys().size() == 2 and kept.hda.begins_with(Media.MY_DIR), str(kept))
	frames(100)
	await quit_game()
	launcher.pages.reset(launcher.library_page())
	launcher.pages.push(launcher.game_page(quest))
	await shot("m20-game-after")

	# --- next start: all of it back, the game's first disk in A
	await start(quest)
	frames(60)
	check("next start: disk 1, tape and hard disk", gv.media.path_in("diska") == quest.files[0]
		and gv.media.path_in("cassetteplayer") == tape and gv.media.path_in("hda") == hd)
	await quit_game()
	await start(quest, true)
	check("resume: hard disk writable", gv.media.path_in("hda") == hd and gv.media.hdd_locked() == "")
	gv.set_extension("SunriseIDE_Nextor", false)
	check("cartridge out: hard disk forgotten", not Omni.game_record(quest.key).get("media", {}).has("hda"))
	await quit_game()

	# --- hard disk image from the library, on the machine the app picks
	for size in ["hd32", "hd96"]:
		var path := Media.create_blank(size, "시험 " + size)
		var g := {"key": "tour_" + size, "title": "HD " + size, "files": [path], "kind": "hdd", "record": {}}
		await start(g)
		frames(2200)
		check("%s attached on %s" % [size, gv.cmd("machine_info config_name").result], gv.media.path_in("hda") == path)
		type("10 PRINT 1\rSAVE\"A:B.BAS\"\rFILES\r", 600)
		await shot("m30-" + size)
		var drv := "hda1" if size == "hd96" else "hda"
		check(size + " saved", dir_of(drv).contains("b.bas"), dir_of(drv))
		await quit_game()

	# --- a cartridge game on C-BIOS with a disk to save on
	var hello := {"key": "tour_rom", "title": "시험", "files": [Omni.data_dir + "/content/hello.rom"], "kind": "rom", "record": {}}
	GameView.copy_out("res://content/hello.rom", hello.files[0])
	Media.remember(hello, "diska", blank)
	await start(hello)
	check("cartridge with a disk: real machine", gv.media.path_in("diska") == blank, gv.cmd("machine_info config_name").result)
	# picked while the menu waits for it
	gv.media.picking = "diskb" if gv.media.has_slot("diskb") else "diska"
	var slot := gv.media.picking
	Omni.files_received.emit({"paths": [quest.files[1]], "games": 1, "sysroms": 0, "same": 0, "skipped": 0, "zips": 0})
	for i in 200:   # just started, so it waits for the drive
		if gv.disks.wanted != "":
			frames(6)
			gv.disks.tick(0.1)
	check("picked file goes in", gv.media.path_in(slot) == quest.files[1])
	await quit_game()
	launcher.pages.reset(launcher.library_page())
	launcher.pages.push(launcher.my_media_page())
	await shot("m40-my-media-after")
	Omni.delete_files([hd])
	check("deleted file is not put in", not Media.remembered(Omni.game_record(quest.key)).has("hda"))
	print("media tour: %d failed" % failures)
	root.get_tree().quit(1 if failures else 0)
