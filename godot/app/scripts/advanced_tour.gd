extends "res://scripts/tour.gd"
# Check of the 고급 설정 pages (OMNIMSX_TOUR=advanced): openMSX's settings
# are listed, changed, kept over loaded states and starts, put back, and the
# game speed really changes. Prints "advanced ok/FAIL: ..." lines; writes
# openmsx-settings.json for scripts/mk_settings_data.py.

func check(what: String, ok: bool, detail := "") -> void:
	print("advanced %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func now(gv: GameView, name: String) -> String:
	return str(gv.cmd("set " + Advanced.word(name)).result)

func kept(name: String) -> String:
	var s: Dictionary = Omni.load_json(Omni.ui_path("settings.json"), {}).get("openmsx", {})
	return str(s[name]) if s.has(name) else "-"

# a finger drawn over the slider, down and sideways
func drag_slider(ps: PageStack) -> void:
	var bar: HSlider = ps.body.find_children("*", "HSlider", true, false)[0]
	var r := bar.get_global_rect()
	var at := r.position + Vector2(r.size.x * 0.5, r.size.y * 0.5)
	finger(at, true, 0)
	for i in 10:
		await wait(1)
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = on_window(at + Vector2(r.size.x * 0.03, 3.0) * (i + 1))
		Input.parse_input_event(d)
	await wait(2)
	finger(at + Vector2(r.size.x * 0.3, 30.0), false, 0)
	await wait(3)

func msx_seconds(gv: GameView, seconds: float) -> Array:
	gv.set_paused(false)
	gv.set_process(true)
	await wait(10)
	var t0 := msx_time(gv)
	var a0: int = gv.core.get_audio_stats().frames_in
	var c0 := Time.get_ticks_usec()
	await root.get_tree().create_timer(seconds).timeout
	var real := (Time.get_ticks_usec() - c0) / 1e6
	var out := [(msx_time(gv) - t0) / real, (gv.core.get_audio_stats().frames_in - a0) / real / gv.core.get_sample_rate()]
	gv.set_process(false)
	gv.set_paused(true)
	return out

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	var launcher: Launcher = root.launcher
	var g: Dictionary = {"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}
	# without a core: from the data file
	Omni.settings["openmsx"] = {}
	var a := Advanced.new(launcher.pages)
	var list := a.all()
	check("launcher list", list.size() >= 30, str(list.size()))
	launcher.pages.push(launcher.defaults_page())
	await shot("a01-defaults")
	launcher.pages.push(launcher.menu().page("advanced"))
	await shot("a02-launcher")
	launcher.pages.push(launcher.menu().page("set-picture"))
	a.change(a.find("contrast"), "25")
	check("chosen before a game", kept("contrast") == "25", kept("contrast"))
	launcher.pages.reset(launcher.library_page())

	root.start_game(g, false)
	var gv: GameView = root.game_view
	await started(gv)
	gv.set_process(false)
	frames(gv, 200)
	check("given to the core", float(now(gv, "contrast")) == 25.0, now(gv, "contrast"))
	gv.set_paused(true)
	var ps := gv.pages
	a = Advanced.new(ps, gv)
	var f := FileAccess.open(dir + "/openmsx-settings.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(a.dump(), "\t"))
	f.close()
	list = a.all()
	var unnamed := list.filter(func(s): return not Advanced.hidden(s) and Advanced.chip_part(s.name).is_empty() and not Advanced.data.settings.has(s.name)).map(func(s): return s.name)
	var chips := list.filter(func(s): return not Advanced.chip_part(s.name).is_empty())
	check("list", list.size() > 100 and not chips.is_empty() and unnamed.is_empty(), "%d settings, %d of chips, unnamed %s" % [list.size(), chips.size(), unnamed])
	await shot("a03-menu")
	ps.push(gv.machine_page())
	ps.push(gv.advanced_page())
	await wait(2)
	await shot("a04-advanced")
	for g2 in ["picture", "speed", "sound", "input", "media", "replay", "machine"]:
		ps.push(gv.menu.page("set-" + g2))
		await wait(2)
		await shot("a05-" + g2)
		ps.back()

	# numbers, a choice, a switch; undo; what the core refuses
	ps.push(gv.menu.page("set-picture"))
	ps.push(a.setting_page(a.find("gamma")))
	await wait(3)
	await drag_slider(ps)
	check("slider", float(now(gv, "gamma")) > 2.8 and kept("gamma") != "-" and ps.scroll.scroll_vertical == 0, "gamma %s, kept %s, scrolled %d" % [now(gv, "gamma"), kept("gamma"), ps.scroll.scroll_vertical])
	await shot("a06-gamma")
	ps.result_row.get_children().filter(func(c): return c is Button and not c.is_queued_for_deletion())[0].pressed.emit()
	check("undo", float(now(gv, "gamma")) == 1.1 and kept("gamma") == "-", now(gv, "gamma"))
	ps.back()
	var before := gv.core.get_texture().get_image()
	a.change(a.find("monitor_type"), "monochrome_green")
	await wait(3)
	check("picture shows it", before.get_data() != gv.core.get_texture().get_image().get_data())
	ps.push(a.setting_page(a.find("monitor_type")))
	await wait(3)
	await shot("a07-monitor")
	a.change(a.find("monitor_type"), "normal")
	check("same as the default is not kept", kept("monitor_type") == "-")
	a.change(a.find("limitsprites"), "off")
	check("switch", now(gv, "limitsprites") == "false" and kept("limitsprites") == "off")
	check("refused", a.put(a.find("gamma"), "[exit] $x") != "" and kept("gamma") == "-" and float(now(gv, "gamma")) == 1.1)
	ps.reset(gv.root_page())
	ps.push(gv.advanced_page())
	a.query = "psg"
	ps.refresh()
	await wait(3)
	await shot("a08-search")
	a.query = ""
	ps.back()

	# sound chips; a loaded state is another machine with its own chips
	ps.push(gv.menu.page("sound-chips"))
	await wait(3)
	await shot("a09-chips")
	ps.push(a.chip_page("PSG"))
	a.change(a.find("PSG_volume"), "40")
	a.change(a.find("PSG_ch2_mute"), "on")
	await wait(3)
	await shot("a10-psg")
	gv.cmd("savestate advanced_tour")
	gv.cmd("loadstate advanced_tour")
	check("after a loaded state", now(gv, "PSG_volume") == "40" and now(gv, "PSG_ch2_mute") == "true", now(gv, "PSG_volume") + " " + now(gv, "PSG_ch2_mute"))
	# a chip whose name has a space, of an extension plugged in later
	gv.set_extension("ESE_SCC", true)
	a.change(a.find("ESE SCC_volume"), "20")
	gv.set_extension("ESE_SCC", false)
	Advanced.apply(gv.core)
	check("chip taken out", not gv.cmd("info exists {ESE SCC_volume}").result == "1")
	gv.set_extension("ESE_SCC", true)
	check("chip back in", now(gv, "ESE SCC_volume") == "20", now(gv, "ESE SCC_volume"))
	gv.set_extension("ESE_SCC", false)

	# the CPU clock and its lock
	ps.reset(gv.root_page())
	ps.push(a.setting_page(a.find("z80_freq")))
	await wait(3)
	await shot("a11-z80")
	a.change(a.find("z80_freq_locked"), "off")
	a.change(a.find("z80_freq"), "7159090")
	check("cpu clock", now(gv, "z80_freq") == "7159090" and str(gv.cmd("machine_info z80_freq").result) == "7159090")

	# game speed: MSX time and the amount of sound per real second
	for s in ["100", "200", "50"]:
		a.change(a.find("speed"), s)
		var m := await msx_seconds(gv, 2.0)
		var want := float(s) / 100.0
		check("speed " + s, absf(m[0] - want) < want * 0.25 and absf(m[1] - m[0] / want) < 0.1, "msx %.2f, sound %.2f" % m)
	ps.push(gv.advanced_page())
	await wait(3)
	await shot("a12-changed")
	ps.push(gv.menu.page("managed"))
	await wait(3)
	await shot("a13-managed")
	ps.back()
	gv.set_paused(false)
	gv.exit_game()
	await wait(2)

	# back to the default from the launcher, then the next game
	a = Advanced.new(launcher.pages)
	launcher.pages.push(launcher.menu().page("advanced"))
	a.change(a.find("contrast"), "0")
	check("launcher default waits for a game", kept("contrast") == "<null>", kept("contrast"))
	launcher.pages.reset(launcher.library_page())
	root.start_game(g, false)
	gv = root.game_view
	await started(gv)
	gv.set_process(false)
	check("second start", now(gv, "PSG_volume") == "40" and now(gv, "PSG_ch2_mute") == "true" and now(gv, "z80_freq") == "7159090" and gv.speed == 0.5
		and float(now(gv, "contrast")) == 0.0 and kept("contrast") == "-", "%s %s %s speed %s contrast %s" % [now(gv, "PSG_volume"), now(gv, "PSG_ch2_mute"), now(gv, "z80_freq"), gv.speed, now(gv, "contrast")])
	gv.set_paused(true)
	a = Advanced.new(gv.pages, gv)
	gv.pages.push(gv.advanced_page())
	a.reset_all(a.all().filter(func(s): return not Advanced.hidden(s) and Advanced.is_changed(s)))
	check("all back to default", now(gv, "PSG_volume") == "75" and now(gv, "z80_freq_locked") == "true" and gv.speed == 1.0 and Advanced.store().values().all(func(v): return v == null), str(Advanced.store()))
	await wait(3)
	await shot("a14-reset")
	gv.set_extension("ESE_SCC", true)
	check("absent chip back to default later", now(gv, "ESE SCC_volume") == "75" and Advanced.store().is_empty(), now(gv, "ESE SCC_volume"))
	gv.set_extension("ESE_SCC", false)
	gv.set_paused(false)
	gv.exit_game()
	await wait(2)
	root.get_tree().quit()
