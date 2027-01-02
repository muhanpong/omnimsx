extends Control
# OmniMSX (Godot): launcher and game view in one window.
# Env for tests: OMNIMSX_HOME (user folder), OMNIMSX_CORE (core path),
# OMNIMSX_SHOT=<dir> runs the screenshot tour in scripts/tour.gd and quits;
# with OMNIMSX_TOUR=media the media checks in scripts/media_tour.gd instead
# (they need system ROMs: Philips NMS 8250 and Sunrise IDE Nextor),
# with OMNIMSX_TOUR=advanced those of 고급 설정 in scripts/advanced_tour.gd,
# with OMNIMSX_TOUR=state those of saved states in scripts/state_tour.gd,
# with OMNIMSX_TOUR=picture those of the picture size in scripts/picture_tour.gd,
# with OMNIMSX_TOUR=controls those of buttons and turbo in scripts/controls_tour.gd,
# with OMNIMSX_TOUR=disks those of games on several disks in scripts/disk_tour.gd,
# with OMNIMSX_TOUR=desktop those of the window and files of a computer in scripts/desktop_tour.gd,
# with OMNIMSX_TOUR=index those of the letters of long lists in scripts/index_tour.gd,
# with OMNIMSX_TOUR=swap those of slots changing places and their mappers in scripts/swap_tour.gd,
# with OMNIMSX_TOUR=saves those of what a saved state brings back in scripts/saves_tour.gd,
# with OMNIMSX_TOUR=group those of what is one item of the library in scripts/group_tour.gd,
# with OMNIMSX_TOUR=record those of 녹화 in scripts/record_tour.gd,
# with OMNIMSX_TOUR=menu those of the in-game menu on small screens and by keys in scripts/menu_tour.gd,
# with OMNIMSX_TOUR=layout those of tablets, foldables and other sizes in scripts/layout_tour.gd,
# with OMNIMSX_TOUR=sysrom those of the first start without system ROMs in scripts/sysrom_tour.gd,
# with OMNIMSX_TOUR=map those of the layout of the menus (data/menu.json) in scripts/map_tour.gd,
# with OMNIMSX_TOUR=link the real folder picker of an Android emulator (scripts/link-on-emulator.py answers it).

var launcher: Launcher
var game_view: GameView
var pad_nav: PadNav
var desktop: Desktop   # the window of a computer; null on a phone

func _ready() -> void:
	setup_ui_scale()
	theme = UI.make_theme()
	if Desktop.on():
		desktop = Desktop.new(self)
	launcher = Launcher.new()
	launcher.desktop = desktop
	add_child(launcher)
	launcher.play.connect(start_game)
	pad_nav = PadNav.new(self)
	add_child(pad_nav)
	if desktop != null:
		add_child(desktop)
	get_window().files_dropped.connect(on_drop)
	Omni.files_received.connect(func(r): launcher.received(r))
	Omni.receiving_started.connect(func(): launcher.show_notice("파일을 정리하는 중입니다…"))
	if desktop != null and WindowCheck.asked_for() != "":
		WindowCheck.second(self)
	var shot_dir := OS.get_environment("OMNIMSX_SHOT")
	if shot_dir == "" and Omni.android != null and Omni.android.startExtra("omnimsx_tour") != "":
		shot_dir = Omni.data_dir + "/tour"   # emulator test (adb pulls it)
	if shot_dir != "":
		var tour: Node = load("res://scripts/%s.gd" % {"media": "media_tour", "advanced": "advanced_tour", "state": "state_tour", "picture": "picture_tour", "controls": "controls_tour", "disks": "disk_tour", "desktop": "desktop_tour", "index": "index_tour", "swap": "swap_tour", "saves": "saves_tour", "group": "group_tour", "record": "record_tour", "menu": "menu_tour", "layout": "layout_tour", "sysrom": "sysrom_tour", "link": "link_tour", "map": "map_tour"}.get(tour_name(), "tour")).new()
		add_child(tour)
		tour.run(self, shot_dir)

func tour_name() -> String:
	var name := OS.get_environment("OMNIMSX_TOUR")
	if name == "" and Omni.android != null:
		name = Omni.android.startExtra("omnimsx_tour")
	return name

# Phones: lay the UI out in density-independent pixels (Android dp:
# 160 dpi = 1), in portrait and landscape, instead of stretching the
# 1280x800 desktop canvas (which left text tiny on a phone in portrait).
# OMNIMSX_UI_SCALE=<factor> tries it on a desktop.
var ui_scale := 0.0

func setup_ui_scale() -> void:
	var env := OS.get_environment("OMNIMSX_UI_SCALE")
	if env != "":
		ui_scale = env.to_float()
	elif OS.has_feature("ios"):
		# points: by the inch an iPad's would come out a fifth too small
		ui_scale = maxf(1.0, DisplayServer.screen_get_scale())
	elif OS.has_feature("mobile"):
		ui_scale = clamp(DisplayServer.screen_get_dpi() / 160.0, 1.0, 4.0)
	else:
		ui_scale = Desktop.ui_scale()   # as large in a small window as in a large one
	if ui_scale <= 0.0:
		return
	var win := get_window()
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	if not win.size_changed.is_connected(apply_ui_scale):
		win.size_changed.connect(apply_ui_scale)
	apply_ui_scale()

func apply_ui_scale() -> void:
	var win := get_window()
	if OS.has_feature("android") and OS.get_environment("OMNIMSX_UI_SCALE") == "":
		# the two screens of a foldable may differ
		ui_scale = clamp(DisplayServer.screen_get_dpi() / 160.0, 1.0, 4.0)
	win.content_scale_size = Vector2i((Vector2(win.size) / ui_scale).round())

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
	Omni.receive_later(paths)

func start_game(g: Dictionary, resume: bool) -> void:
	if Omni.syncing:
		# Android: files are still being copied between the folder and the
		# app's copy; a game started now could read half a file
		launcher.show_notice("폴더를 읽는 중입니다. 잠시 뒤에 다시 눌러 주세요.")
		return
	var gg := g.duplicate()
	gg["resume"] = resume
	launcher.rest(true)
	Omni.game_open = true
	Omni.apply_orientation(Omni.orientation())
	game_view = GameView.new(gg)
	game_view.desktop = desktop
	if desktop != null:
		desktop.apply_title()
	game_view.exited.connect(end_game)
	game_view.restart_requested.connect(func():
		var again: Dictionary = game_view.game
		game_view.queue_free()
		game_view = null
		start_game(again, false))
	add_child(game_view)

func end_game() -> void:
	game_view.queue_free()
	game_view = null
	Omni.game_open = false
	if desktop != null:
		desktop.apply_title()
	Omni.apply_orientation("auto")   # the launcher follows the phone
	Omni.sync_up()   # Android: savestates, SRAM back to Documents/OmniMSX
	Omni.scan_library()
	launcher.rest(false)
	launcher.pages.reset(launcher.library_page())
