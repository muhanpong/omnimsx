extends Control
# OmniMSX (Godot): launcher and game view in one window.
# Env for tests: OMNIMSX_HOME (user folder), OMNIMSX_CORE (core path),
# OMNIMSX_SHOT=<dir> runs the screenshot tour in scripts/tour.gd and quits.

var launcher: Launcher
var game_view: GameView

func _ready() -> void:
	theme = UI.make_theme()
	launcher = Launcher.new()
	add_child(launcher)
	launcher.play.connect(start_game)
	get_window().files_dropped.connect(on_drop)
	if OS.get_environment("OMNIMSX_SHOT") != "":
		var tour := preload("res://scripts/tour.gd").new()
		add_child(tour)
		tour.run(self, OS.get_environment("OMNIMSX_SHOT"))

func on_drop(paths: PackedStringArray) -> void:
	if game_view != null:
		return   # the game view inserts media itself
	var r: Dictionary = Omni.receive(paths)
	var parts := []
	if r.games > 0: parts.append("게임 파일 %d개" % r.games)
	if r.sysroms > 0: parts.append("시스템 ROM %d개" % r.sysroms)
	if r.same > 0: parts.append("이미 있는 파일 %d개" % r.same)
	if r.skipped > 0: parts.append("모르는 파일 %d개 건너뜀" % r.skipped)
	launcher.show_notice("받음: " + ", ".join(parts) if not parts.is_empty() else "")

func start_game(g: Dictionary, resume: bool) -> void:
	var gg := g.duplicate()
	gg["resume"] = resume
	launcher.visible = false
	game_view = GameView.new(gg)
	game_view.exited.connect(end_game)
	add_child(game_view)

func end_game() -> void:
	game_view.queue_free()
	game_view = null
	launcher.visible = true
	Omni.scan_library()
	launcher.pages.reset(launcher.library_page())
