extends "res://scripts/tour.gd"
# Check of games on several disks (OMNIMSX_TOUR=disks): which files are one
# game, the key that changes the disk, its lock while the drive works, and
# disks written since a loaded state. The names are checked everywhere; the
# rest needs the system ROMs of MACHINE in the user folder (not in CI).
# Prints "disks ok/FAIL: ..." lines.

const MACHINE := "Philips_NMS_8250"
var gv: GameView

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("disks %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func names(list: Array) -> Array:
	var t := DiskNames.titles(list)
	return list.map(func(f): return t[f])

func check_names() -> void:
	var d := "/x/software/disks/"
	for c in [
		["No-Intro", ["Ys (Japan) (Disk 1 of 2).dsk", "Ys (Japan) (Disk 2 of 2).dsk"], ["Ys (Japan)", "Ys (Japan)"]],
		["tags after the disk", ["Ys (1989)(ja)(Disk 1 of 2)(Program).dsk", "Ys (1989)(ja)(Disk 2 of 2)[a].dsk"], ["Ys (1989)(ja)", "Ys (1989)(ja)"]],
		["two dumps", ["Ys (Disk 1 of 2).dsk", "Ys (Disk 2 of 2).dsk", "Ys (Disk 1 of 2)[a].dsk", "Ys (Disk 2 of 2)[a].dsk"], ["Ys", "Ys", "Ys [a]", "Ys [a]"]],
		["sides", ["Xak (Disk 1 Side A).dsk", "Xak (Disk 1 Side B).dsk"], ["Xak", "Xak"]],
		["letters and bare", ["Fray Disk A.dsk", "Fray Disk B.dsk", "Snatcher Disk1.dsk"], ["Fray", "Fray", "Snatcher"]],
		["Korean", ["이스 디스크 1.dsk", "이스 (디스크 2).dsk"], ["이스", "이스"]],
		["with a dash", ["Xak-1.dsk", "Xak-2.dsk", "Xak-3.dsk"], ["Xak", "Xak", "Xak"]],
		["a gap in the numbers", ["Xak-1.dsk", "Xak-3.dsk"], ["Xak-1", "Xak-3"]],
		["sequels", ["Ys 1.dsk", "Ys 2.dsk", "Hydlide disk edition.dsk", "Aleste 2.dsk"], ["Ys 1", "Ys 2", "Hydlide disk edition", "Aleste 2"]],
		["cartridges", ["Zanac-1.rom", "Zanac-2.rom"], ["Zanac-1", "Zanac-2"]]]:
		var got := names(c[1].map(func(n): return d + n))
		check("names, " + c[0], got == c[2], got)
	var own := names(["/x/software/ys2/ys2d1.dsk", "/x/software/ys2/ys2d2.dsk"])
	check("names, a folder of their own", own == ["ys2d", "ys2d"], own)

func put_on(gv_frames: int) -> void:
	for i in gv_frames:
		gv.core.run_frame()
		if i % 6 == 0:
			gv.disks.tick(0.1)

func type(text: String, wait := 400) -> void:
	gv.cmd("type " + Media.tcl(text).replace("\r", "\\r"))
	frames(gv, wait)

func tap_on(c: Control) -> void:
	finger(c.get_global_rect().get_center(), true, 0)
	await wait(3)
	finger(c.get_global_rect().get_center() if is_instance_valid(c) else Vector2.ZERO, false, 0)
	await wait(3)

# the same with a finger: tap the key and a disk, hold the key and slide
func finger_test(g: Dictionary) -> void:
	var dc := gv.disks
	var key: Button = dc.keys.filter(func(k): return k[0].is_visible_in_tree())[0][0]
	var box: Container = gv.console.picks if gv.is_portrait() else dc.corner_picks
	await tap_on(key)
	var opened := box.is_visible_in_tree()
	await tap_on(box.get_child(2))
	var third: bool = gv.media.path_in("diska") == g.files[2] and not box.is_visible_in_tree()
	check("finger: opens, disk 3", opened and third, "%s %s" % [opened, dc.label()])
	var at := key.get_global_rect().get_center()
	finger(at, true, 0)
	await root.get_tree().create_timer(0.6).timeout
	var bar: Control = key.get_children().filter(func(c): return c is Hold)[0].bar
	var held := bar != null and not box.is_visible_in_tree()
	if held:
		await shot("d2-hold")
		var to: Vector2 = bar.get_child(0).get_global_rect().get_center()
		var m := InputEventScreenDrag.new()
		m.index = 0
		m.position = on_window(to)
		m.relative = m.position - on_window(at)
		Input.parse_input_event(m)
		await wait(3)
		finger(to, false, 0)
	else:
		finger(at, false, 0)
	await wait(4)
	check("finger: hold and slide to disk 1", held and gv.media.path_in("diska") == g.files[0], "%s %s" % [held, dc.label()])
	check("no direction pressed", gv.touch == null or gv.touch.pad_dir.is_empty())

func dir_a() -> String:
	return str(gv.cmd("diskmanipulator dir diska").result)

func start(g: Dictionary, resume := false) -> void:
	root.start_game(g, resume)
	gv = root.game_view
	await started(gv)
	gv.set_process(false)
	gv.core.halt()

func leave() -> void:
	gv.exit_game()
	await wait(3)

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	check_names()
	if not Omni.machine_ready(Omni.machine_by_id(MACHINE)):
		print("disks done (names only: no system ROMs)")
		root.get_tree().quit()
		return
	var src := Omni.user_dir + "/share/software/disks"
	for i in [1, 2, 3]:
		DirAccess.rename_absolute(Media.create_blank("d720", "x"), "%s/Quest (Disk %d of 3)[a].dsk" % [src, i])
	# played before 0.4.33, when these were three games
	Omni.save_game_record(Omni.game_key("Quest (Disk 1 of 3)[a]"), {"machine": MACHINE, "played": 5.0})
	Omni.scan_library()
	var g: Dictionary = Omni.library.filter(func(x): return x.title == "Quest")[0]
	check("one game with the old record", g.files.size() == 3 and Omni.game_record(g.key).get("machine", "") == MACHINE, g)
	await start(g)
	put_on(1000)   # the drive's lamp goes out after 13 s
	var dc := gv.disks
	check("key there, disk 1 of 3", dc.choice() and dc.label() == "1/3" and not dc.busy, "%s busy %s" % [dc.label(), dc.busy])
	await wait(3)
	await shot("d1-key")
	await finger_test(g)
	dc.press()
	await wait(2)
	await shot("d2-picks")
	dc.choose(g.files[1])
	check("quiet drive: at once", gv.media.path_in("diska") == g.files[1] and dc.label() == "2/3" and dc.open_for < 0.0, dc.label())

	# in the middle of a save
	type("10 PRINT 1\rSAVE\"KEEP.BAS\"\r", 500)
	put_on(120)
	dc.choose(g.files[2])
	type("SAVE\"KEEP3.BAS\"\r", 500)
	put_on(120)
	dc.choose(g.files[1])
	gv.cmd("type " + Media.tcl("OPEN\"BIG.DAT\"FOR OUTPUT AS#1:FORI=1TO99:PRINT#1,STRING$(99,65):NEXT:CLOSE\r").replace("\r", "\\r"))
	var n := 0
	while gv.cmd("set led_FDD").result != "on" and n < 900:
		put_on(6)
		n += 6
	put_on(90)
	dc.choose(g.files[2])
	check("saving: locked, waits", dc.busy and dc.wanted == g.files[2] and gv.media.path_in("diska") == g.files[1], dc.label())
	await wait(3)
	await shot("d3-locked")
	dc.press()
	check("pressed again: not after all", dc.wanted == "")
	# from the menu it waits too
	gv.set_paused(true)
	gv.media.insert("diska", g.files[2])
	check("menu: waits, game goes on", dc.wanted == g.files[2] and not gv.paused)
	n = 0
	while dc.wanted != "" and n < 6000:
		put_on(6)
		n += 6
	check("changed when the drive was done", gv.media.path_in("diska") == g.files[2], "after %d frames" % n)
	check("disk 3 whole", dir_a().contains("keep3.bas") and not dir_a().contains("big.dat"), dir_a())
	put_on(120)
	dc.choose(g.files[1])
	check("disk 2 whole", dir_a().contains("keep.bas") and dir_a().contains("10000"), dir_a())

	# a drive that never stops: forced by hand
	gv.cmd("trace remove variable ::led_FDD write omni_fdd; proc omni_fdd_busy {} {return 1}")
	put_on(12)
	dc.choose(g.files[0])
	for i in 110:
		dc.tick(0.1)
	check("still waiting", dc.wanted == g.files[0] and gv.media.path_in("diska") == g.files[1])
	dc.press()
	check("forced", gv.media.path_in("diska") == g.files[0])
	dc.start()
	put_on(120)

	# the player's own disk joins the set and leads back to it
	gv.media.create("diska", "d720")
	var own := gv.media.path_in("diska")
	check("own disk in, disk 1 still there", dc.disks.size() == 4 and dc.label() == "유저", dc.label())
	type("SAVE\"MINE.BAS\"\r", 500)
	put_on(120)
	gv.do_save()
	type("SAVE\"MINE2.BAS\"\r", 500)
	gv.do_load()
	check("written since the state: not protected", not "readonly" in gv.media.flags("diska"), gv.media.flags("diska"))
	type("SAVE\"MINE3.BAS\"\r", 500)
	check("saves after loading", dir_a().contains("mine3.bas"), dir_a())
	put_on(120)
	dc.press()
	await wait(2)
	await shot("d4-own")
	dc.choose(g.files[0])
	gv.set_paused(true)
	gv.pages.push(gv.media_page())
	await wait(2)
	await shot("d5-menu")
	gv.set_paused(false)
	await leave()
	await start(g)
	put_on(200)
	check("next start: disk 1, own disk kept", dc != gv.disks and gv.disks.label() == "1/3" and gv.disks.disks[-1].path == own)
	await leave()
	Omni.delete_files([own])

	# two disks: a press goes to the other
	var two := g.duplicate()
	two.files = g.files.slice(0, 2)
	await start(two)
	put_on(1000)
	gv.disks.press()
	var other: bool = gv.media.path_in("diska") == g.files[1]
	put_on(30)
	gv.disks.press()
	check("two disks: there and back", other and gv.media.path_in("diska") == g.files[0])
	await wait(2)
	await shot("d6-two")
	await leave()
	print("disks done")
	root.get_tree().quit()
