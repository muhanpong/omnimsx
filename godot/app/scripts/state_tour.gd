extends "res://scripts/tour.gd"
# Check of what comes back with a saved state (OMNIMSX_TOUR=state): the VDP
# output and the sound chips' settings, which openMSX leaves out of a state,
# after 불러오기, 되돌리기, 이어 하기 and a new start. Prints
# "state ok/FAIL: ..." lines.

var gv: GameView

func check(what: String, ok: bool, detail := "") -> void:
	print("state %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func chips() -> String:
	return "%s %s" % [gv.cmd("set PSG_volume").result, gv.cmd("set PSG_ch2_mute").result]

func start(g: Dictionary, resume: bool) -> void:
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
	var g: Dictionary = {"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}
	await start(g, false)
	gv.set_extension("HRA_V9968", true)
	check("two outputs", "V9968" in gv.video_sources() and "MSX" in gv.video_sources(), str(gv.video_sources()))
	gv.set_source("V9968")
	var a := Advanced.new(gv.pages, gv)
	a.change(a.find("PSG_volume"), "40")
	a.change(a.find("PSG_ch2_mute"), "on")
	# the settings of the machine itself: a loaded state starts them anew
	print("machine settings: ", gv.cmd("lmap s [lsearch -all -inline [openmsx_info setting] ::[machine]::*] {string range $s [string length ::[machine]::] end}").result)

	gv.set_paused(true)
	gv.do_save()
	gv.do_load()
	check("불러오기", gv.current_source() == "V9968" and chips() == "40 true", gv.current_source() + " " + chips())
	gv.set_source("MSX")
	gv.do_load()
	check("불러오기, saved on another output", gv.current_source() == "V9968", gv.current_source())
	gv.cmd("loadstate " + g.key + "_undo")
	check("되돌리기", gv.current_source() == "MSX", gv.current_source())
	gv.set_source("V9968")
	gv.set_paused(false)
	await leave()

	await start(g, true)
	check("이어 하기", gv.current_source() == "V9968" and chips() == "40 true", gv.current_source() + " " + chips())
	check("이어 하기: rewind history", gv.jog == null or gv.jog.collecting)
	frames(gv, 30)
	await leave()

	# a state saved before 0.4.26
	var rec := Omni.game_record(g.key)
	rec.erase("state_sources")
	Omni.save_game_record(g.key, rec)
	await start(g, true)
	check("older state", gv.current_source() == "V9968", gv.current_source())
	await leave()
	await start(g, false)
	check("new start", gv.current_source() == "V9968" and chips() == "40 true", gv.current_source() + " " + chips())
	# one output only: nothing to choose, nothing kept
	gv.set_extension("HRA_V9968", false)
	gv.set_paused(true)
	gv.do_save()
	gv.do_load()
	check("cartridge out", gv.current_source() == "MSX", gv.current_source())
	gv.set_paused(false)
	await leave()
	root.get_tree().quit()
