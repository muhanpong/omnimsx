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
	Omni.files_received.connect(func(r): launcher.show_notice(Omni.describe_received(r)))
	if OS.get_environment("OMNIMSX_SHOT") != "":
		var tour := preload("res://scripts/tour.gd").new()
		add_child(tour)
		tour.run(self, OS.get_environment("OMNIMSX_SHOT"))

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if game_view != null:
			game_view.go_back()
		elif launcher.pages.depth() > 1:
			launcher.pages.back()
		else:
			get_tree().quit()

func on_drop(paths: PackedStringArray) -> void:
	if game_view != null:
		return   # the game view inserts media itself
	launcher.show_notice(Omni.describe_received(Omni.receive(paths)))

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
	Omni.sync_up()   # Android: savestates, SRAM back to Documents/OmniMSX
	Omni.scan_library()
	launcher.pages.reset(launcher.library_page())
