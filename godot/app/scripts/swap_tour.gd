extends "res://scripts/desktop_tour.gd"
# Check of cartridges and disks changing places and of each slot's own
# mapper (OMNIMSX_TOUR=swap): the row dragged by the mouse and by a finger,
# back again, the next start, a second ROM beside the game. The disk part
# needs the system ROMs of a machine with two drives (not in CI). Also SCC+
# put into a slot by its held or right-clicked row, twice too. Prints
# "swap ok/FAIL: ..." lines.

const Y8960 := "HRA_Y8960"

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("swap %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func grips() -> Dictionary:
	var out := {}
	for d in root.get_tree().get_nodes_in_group(SlotDrag.GROUP):
		if not d.is_queued_for_deletion() and not d.row.is_queued_for_deletion():
			out[d.slot] = d
	return out

func mouse(at: Vector2, step := "") -> void:
	var e: InputEventMouse = InputEventMouseMotion.new() if step == "" else InputEventMouseButton.new()
	if step == "":
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
	else:
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = step == "down"
	e.position = root.get_viewport().get_final_transform() * at
	e.global_position = e.position
	Input.parse_input_event(e)
	await root.get_tree().process_frame

func touch(at: Vector2, step := "") -> void:
	var e: InputEvent = InputEventScreenDrag.new() if step == "" else InputEventScreenTouch.new()
	if step != "":
		e.pressed = step == "down"
	e.position = root.get_viewport().get_final_transform() * at
	Input.parse_input_event(e)
	await root.get_tree().process_frame

# from one row to another (or to a point), by "mouse" or "finger"
func drag(how: Callable, a: Vector2, b: Vector2, picture := "") -> void:
	await how.call(a, "down")
	for i in 6:
		await how.call(a.lerp(b, (i + 1) / 6.0))
	if picture != "":
		await shot(picture)
	await how.call(b, "up")
	await pause(0.3)

func middle(id: String) -> Vector2:
	return grips()[id].row.get_global_rect().get_center()

func dots(id: String) -> Vector2:
	return grips()[id].grip_rect().get_center()

func at(id: String) -> String:
	return gv.media.path_in(id)

func open_media() -> void:
	gv.set_paused(true)
	gv.pages.reset(gv.root_page())
	gv.pages.push(gv.media_page())
	await pause(0.2)

func said() -> String:
	var l := gv.pages.result_row.get_children().filter(func(c): return c is Label and not c.is_queued_for_deletion())
	return "" if l.is_empty() else l[0].text

func press(chip: String) -> void:
	for c in gv.pages.result_row.get_children():
		if c is Button and c.text == chip and not c.is_queued_for_deletion():
			c.pressed.emit()
	await pause(0.3)

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	var rom := FileAccess.get_file_as_bytes("res://content/hello.rom")
	var soft := Omni.user_dir + "/share/software/"
	file(soft + "roms/Swap.rom", rom)
	rom.append(0)
	rom.resize(32768)
	file(soft + "roms/Second.rom", rom)
	Omni.scan_library()
	await cart_test()
	await mapper_test()
	await scc_test()
	await disk_test()
	print("swap done")
	root.get_tree().quit()

func cart_test() -> void:
	var g := game("Swap")
	var own: String = g.files[0]
	Omni.save_game_record(g.key, {"exts": [Y8960], "romtype": "ASCII16-X"})
	await start(g)
	await pause(1.0)
	check("starts with the extension in A", at("carta") == Y8960 and at("cartb") == own)
	await open_media()
	check("both rows have a grip", grips().carta.grip != null and grips().cartb.grip != null, grips().keys())
	await shot("w1-media")
	# let go beside the rows, let go on itself, Esc
	await drag(mouse, middle("carta"), gv.pages.header.get_global_rect().get_center())
	check("let go elsewhere: nothing", at("carta") == Y8960 and not SlotDrag.active and gv.pages.depth() == 2)
	await drag(mouse, middle("carta"), middle("carta") + Vector2(60, 0))
	check("let go on itself: nothing, no page either", at("carta") == Y8960 and gv.pages.depth() == 2)
	# the exchange
	var before := seconds_now()
	await drag(mouse, middle("carta"), middle("cartb"), "w2-drag")
	check("changed places by the mouse", at("carta") == own and at("cartb") == Y8960, said())
	check("the mapper goes along", gv.game_cart().slot == "carta" and gv.game_cart().mapper == "ASCII16-X", gv.game_cart())
	check("in the machine too", gv.cmd("machine_info external_slot slotb").result.contains(Y8960), gv.cmd("slotmap").result.get_slice("slot 3", 0))
	check("still on the page", gv.paused and gv.pages.depth() == 2 and said().contains("맞바꿨습니다"), said())
	await shot("w3-swapped")
	await press("되돌리기")
	check("and back", at("carta") == Y8960 and at("cartb") == own and absf(seconds_now() - before) < 0.1 and Omni.game_record(g.key).slots == {"game": "cartb", Y8960: "carta"}, "%s %s %.3f %.3f %s" % [at("carta"), at("cartb"), before, seconds_now(), Omni.game_record(g.key)])
	# a finger: beside the dots it scrolls, on them it drags
	await drag(touch, middle("cartb"), middle("carta"))
	check("a finger beside the dots only scrolls", at("carta") == Y8960)
	gv.pages.scroll.scroll_vertical = 0
	gv.pages.fling = 0.0
	await pause(0.2)
	await drag(touch, dots("cartb"), dots("carta"), "w4-finger")
	check("a finger on the dots", at("carta") == own and at("cartb") == Y8960, said())
	gv.set_paused(false)
	await pause(1.0)
	check("it plays on", seconds_now() > 0.5 and Omni.game_running)
	# time goes back over the exchange
	if gv.jog != null:
		gv.jump(-1.0)
		await pause(0.3)
		await key(KEY_SPACE)
		check("rewinding after it", gv.running and at("carta") == own, at("carta"))
	await leave()
	# the next start
	await start(g)
	await pause(0.6)
	check("the next start has them so", at("carta") == own and at("cartb") == Y8960 and gv.game_cart().mapper == "ASCII16-X", gv.game_cart())
	# the extension out: the ROM may move to the empty slot
	gv.set_extension(Y8960, false)
	await open_media()
	check("an empty slot has no grip", grips().cartb.grip == null and grips().carta.grip != null)
	await drag(mouse, middle("carta"), middle("cartb"))
	check("moved to the empty slot", at("carta") == "" and at("cartb") == own, said())
	await leave()
	await start(g, true)
	check("continued: in B still", at("cartb") == own)
	await leave()
	await start(g)
	check("from the beginning: in B too", at("carta") == "" and at("cartb") == own, "%s | %s" % [at("carta"), at("cartb")])
	await leave()

func mapper_test() -> void:
	var g := game("Swap")
	var second: String = game("Second").files[0]
	Omni.save_game_record(g.key, {"exts": []})
	await start(g)
	await pause(0.5)
	gv.media.insert("cartb", second)
	check("a second ROM beside the game", at("cartb") == second)
	var was: String = gv.cart_in("carta").mapper
	await open_media()
	gv.media.open_slot("cartb")
	await shot("w5-slot-b")
	gv.pages.push(gv.mapper_page("cartb"))
	await shot("w6-mapper-b")
	gv.set_mapper("cartb", "ASCII16")
	await pause(0.2)
	check("only B's mapper changes", gv.cart_in("cartb").mapper == "ASCII16" and gv.cart_in("carta").mapper == was, "%s %s | %s" % [was, gv.cart_in("cartb"), said()])
	check("back on B's page", gv.pages.title_label.text == "카트리지 B")
	gv.set_mapper("carta", "KonamiSCC")
	check("only A's", gv.cart_in("cartb").mapper == "ASCII16" and gv.cart_in("carta").mapper == "KonamiSCC")
	await open_media()
	await drag(mouse, middle("carta"), middle("cartb"))
	check("each takes its own along", gv.cart_in("carta").mapper == "ASCII16" and gv.cart_in("cartb").mapper == "KonamiSCC" and at("carta") == second)
	await shot("w7-two-roms")
	gv.media.eject("carta")
	gv.media.insert("carta", second)
	check("remembered for the ROM", gv.cart_in("carta").mapper == "ASCII16", "%s %s" % [gv.cart_in("carta"), Omni.game_record(g.key)])
	gv.set_mapper("carta", "")
	check("automatic again", gv.chosen_mapper(second) == "" and gv.cart_in("cartb").mapper == "KonamiSCC", gv.cart_in("carta"))
	await leave()
	# an item of two ROMs: the second is a cartridge of its own too
	g = g.duplicate(true)
	g.files = [g.files[0], second]
	Omni.save_game_record(g.key, {"exts": []})
	await start(g)
	await pause(0.5)
	was = gv.cart_in("carta").mapper
	gv.media.insert("cartb", second)
	gv.set_mapper("cartb", "ASCII16")
	check("two ROMs of one item: only B's", gv.chosen_mapper(g.files[0]) == "" and gv.chosen_mapper(second) == "ASCII16")
	await leave()
	await start(g)
	await pause(0.5)
	check("and at the next start", gv.cart_in("carta").get("mapper") == was and gv.cart_in("cartb").get("mapper") == "ASCII16", "%s %s" % [gv.cart_in("carta"), gv.cart_in("cartb")])
	await leave()

# the right button, or a finger that stays
func call_row(b: Control, right: bool) -> void:
	var p := b.get_global_rect().get_center()
	if not right:
		await touch(p, "down")
		await pause(0.6)
		return
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_RIGHT
		e.pressed = down
		e.position = root.get_viewport().get_final_transform() * p
		e.global_position = e.position
		Input.parse_input_event(e)
		await root.get_tree().process_frame
	await pause(0.1)

func row_texts() -> Array:
	return Hold.shown.bar.get_children().map(func(b): return b.text) if Hold.shown != null else []

func pick(text: String, right: bool) -> void:
	var at_row := row_texts().find(text)
	if at_row == -1:
		check("the row has " + text, false, row_texts())
		return
	var p: Vector2 = Hold.shown.bar.get_child(at_row).get_global_rect().get_center()
	if right:
		await mouse(p)
		await mouse(p, "down")
		await mouse(p, "up")
	else:
		await touch(p)
		await touch(p, "up")
	await pause(0.4)

const SCC := "scc+"

func scc_test() -> void:
	var g := game("Swap")
	var own: String = g.files[0]
	Omni.save_game_record(g.key, {"exts": []})
	await start(g)
	await pause(0.5)
	await open_media()
	await shot("s1-media")
	# the right button: the row stays, a click elsewhere or Esc puts it away
	await call_row(grips().cartb.row, true)
	check("right button: the keys stay", row_texts() == ["SCC+", "다른 확장"] and gv.pages.depth() == 2, row_texts())
	await shot("s2-right")
	await mouse(gv.pages.header.get_global_rect().get_center(), "down")
	await mouse(gv.pages.header.get_global_rect().get_center(), "up")
	check("a click elsewhere: gone, nothing done", row_texts() == [] and not Hold.active and at("cartb") == "" and gv.pages.depth() == 2)
	await call_row(grips().cartb.row, true)
	await key(KEY_ESCAPE)
	check("Esc: gone, the page stays", row_texts() == [] and not Hold.active and gv.paused and gv.pages.depth() == 2)
	await call_row(grips().cartb.row, true)
	await pick("SCC+", true)
	check("SCC+ in B", at("cartb") == SCC and at("carta") == own and said().contains("리셋"), said())
	check("in the record", Omni.game_record(g.key).exts == [SCC] and Omni.game_record(g.key).slots == {"game": "carta", SCC: "cartb"}, Omni.game_record(g.key))
	await shot("s3-in-b")
	await press("되돌리기")
	check("and back", at("cartb") == "" and Omni.game_record(g.key).get("exts", []) == [], Omni.game_record(g.key))
	# held by a finger
	await open_media()
	await call_row(grips().cartb.row, false)
	check("held: the keys too", row_texts() == ["SCC+", "다른 확장"], row_texts())
	await shot("s4-held")
	await pick("SCC+", false)
	check("SCC+ in B by a finger", at("cartb") == SCC, said())
	# the same one in A as well: the game itself is out, which is not kept
	await call_row(grips().carta.row, true)
	check("A can change places too", row_texts() == ["SCC+", "다른 확장", "B와 맞바꾸기"], row_texts())
	var r: Rect2 = Hold.shown.bar.get_global_rect()
	check("all of it on the screen", r.position.x >= 0 and r.end.x <= root.get_viewport().get_visible_rect().size.x, r)
	await pick("SCC+", true)
	check("SCC+ in A and B", at("carta") == SCC and at("cartb") == SCC, said())
	check("two of them in the machine", gv.running_extensions() == [SCC, SCC], gv.cmd("list_extensions").result)
	check("the game is out: its record stays", Omni.game_record(g.key).slots == {"game": "carta", SCC: "cartb"}, Omni.game_record(g.key))
	await shot("s5-both")
	gv.pages.push(gv.machine_page())
	await pause(0.2)
	await shot("s6-machine")
	gv.pages.back()
	gv.media.swap("carta", "cartb")
	check("two alike change places", at("carta") == SCC and at("cartb") == SCC and said().contains("맞바꿨습니다"), said())
	gv.media.insert("carta", own)
	check("the game back in", at("carta") == own and at("cartb") == SCC and Omni.game_record(g.key).exts == [SCC], Omni.game_record(g.key))
	await leave()
	await start(g)
	check("the next start has it", at("carta") == own and at("cartb") == SCC, gv.media.places())
	await open_media()
	gv.media.open_slot("cartb")
	await pause(0.2)
	await shot("s7-slot-b")
	gv.pages.push(gv.media.plug_page("cartb"))
	await pause(0.2)
	await shot("s8-extensions")
	gv.media.plug("cartb", "HRA_Y8960")
	check("another one instead", at("cartb") == "HRA_Y8960" and Omni.game_record(g.key).exts == ["HRA_Y8960"], Omni.game_record(g.key))
	gv.media.open_slot("cartb")
	gv.media.eject("cartb")
	check("out, and out of the record", at("cartb") == "" and Omni.game_record(g.key).exts == [], Omni.game_record(g.key))
	await leave()
	# two and the game: a slot expander
	Omni.save_game_record(g.key, {"exts": [SCC, SCC]})
	await start(g)
	await pause(0.3)
	var where: Dictionary = gv.media.places()
	check("two from the start", where.size() == 3 and where.has(SCC + "#2") and not gv.toast.text.contains("못했습니다"), "%s %s" % [where, gv.toast.text])
	await open_media()
	gv.media.swap(where["game"], where[SCC])
	var then: Dictionary = gv.media.places()
	check("the game moved", then["game"] == where[SCC], then)
	await leave()
	await start(g)
	check("each where it was", gv.media.places() == then, "%s %s" % [then, gv.media.places()])
	gv.set_extension(SCC, false)
	check("one of them off", gv.running_extensions().count(SCC) == 1 and Omni.game_record(g.key).exts == [SCC], Omni.game_record(g.key))
	gv.set_extension(SCC, false)
	check("and the other", gv.running_extensions().count(SCC) == 0 and Omni.game_record(g.key).exts == [], gv.cmd("list_extensions").result)
	await leave()
	# the row of keys under the picture
	Omni.save_game_record(g.key, {"exts": []})
	await start(g)
	await pause(1.5)
	if gv.strip != null and gv.strip.is_visible_in_tree():
		await call_row(gv.strip.cart, true)
		check("the key under the picture", row_texts() == ["B에 SCC+"], row_texts())
		check("its row is beside it", absf(Hold.shown.bar.get_global_rect().position.x - gv.strip.cart.global_position.x) < 40.0, Hold.shown.bar.get_global_rect())
		await shot("s9-strip")
		await pick("B에 SCC+", true)
		check("SCC+ from there", at("cartb") == SCC and gv.paused and gv.pages.title_label.text == "미디어", said())
	await leave()

func disk_test() -> void:
	const MACHINE := "Philips_NMS_8255"
	if not Omni.machine_ready(Omni.machine_by_id(MACHINE)):
		print("swap: no system ROMs, the disks are not checked")
		return
	var one := Media.create_blank("d720", "One")
	var two := Media.create_blank("d720", "Two")
	var g := game("Swap")
	Omni.save_game_record(g.key, {"exts": [], "machine": MACHINE})
	await start(g)
	await pause(0.5)
	check("two drives", gv.media.has_slot("diskb"), gv.cmd("machine_info media").result)
	gv.media.put("diska", one)
	gv.cmd("proc omni_fdd_busy {} {return 0}")
	await open_media()
	await drag(mouse, middle("diska"), middle("diskb"))
	check("a disk moved to B", at("diska") == "" and at("diskb") == one, said())
	gv.media.put("diska", two)
	gv.pages.refresh()
	await pause(0.2)
	await drag(mouse, middle("diskb"), middle("carta"))
	check("not into a cartridge slot", at("diskb") == one and at("diska") == two)
	var clock := seconds_now()
	await drag(mouse, middle("diska"), middle("diskb"), "w8-disks")
	check("disks changed places, no reset", at("diska") == one and at("diskb") == two and seconds_now() == clock, said())
	gv.cmd("proc omni_fdd_busy {} {return 1}")
	await drag(mouse, middle("diska"), middle("diskb"))
	check("the drive at work: they wait", at("diska") == one and gv.disks.wanted != "" and not gv.paused, gv.toast.text)
	gv.cmd("proc omni_fdd_busy {} {return 0}")
	await pause(0.8)
	check("then they change", at("diska") == two and at("diskb") == one, gv.toast.text)
	await leave()
	await start(g)
	check("the next start has them so", at("diska") == two and at("diskb") == one)
	await leave()
	# no cartridge of its own: SCC+ in both, at the next start too
	var d := game("Two")
	if d.is_empty():
		d = {"key": "two-disk", "title": "Two", "kind": "disk", "files": [two]}
	Omni.save_game_record(d.key, {"exts": [], "machine": MACHINE})
	await start(d)
	await pause(0.3)
	gv.media.plug("carta", SCC)
	gv.media.plug("cartb", SCC)
	check("a disk with SCC+ twice", at("carta") == SCC and at("cartb") == SCC and Omni.game_record(d.key).exts == [SCC, SCC], Omni.game_record(d.key))
	await leave()
	await start(d)
	check("twice at the next start", at("carta") == SCC and at("cartb") == SCC and at("diska") == two, gv.media.places())
	await leave()
	# a hard disk hangs on its cartridge
	var ide := Omni.hdd_extension()
	if ide == "":
		print("swap: no hard disk cartridge, not checked")
		return
	var image := Media.create_blank("hd32", "Hard")
	Omni.save_game_record(g.key, {"exts": [ide, "ram512k"], "machine": "C-BIOS_MSX2+", "media": {"hda": Media.to_record(image)}})
	await start(g)
	await pause(0.3)
	check("hard disk in", at("hda") == image, gv.cmd("hda").result)
	var where: Dictionary = gv.media.places()
	var free: String = gv.media.partners(where[ide], gv.media.slots())[0][0]
	print("swap: slots ", where, " to ", free, " ", gv.cmd("machine_info media").result)
	await open_media()
	await drag(mouse, middle(where[ide]), middle(free))
	check("the hard disk comes along", at(free) == ide and at("hda") == image, "%s %s" % [gv.media.places(), said()])
	await leave()
	await start(g)
	check("and at the next start", at(free) == ide and at("hda") == image, gv.media.places())
	await leave()
