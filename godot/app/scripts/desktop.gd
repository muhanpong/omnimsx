class_name Desktop
extends Node
# What only a computer has: a window of its own. Its size and place are kept,
# F11 or Alt+Enter fills the screen, 화면 › 게임 창 sets it to a multiple of
# the MSX picture (halves too), and the system's title bar goes away while a
# game is on (Alt+drag moves the window then, its edges size it). The mouse
# pointer and the menu button hide while the mouse rests.
#
# Nothing of this on a phone, nor when one is tried out on a computer
# (OMNIMSX_TOUCH, OMNIMSX_UI_SCALE).

const LINES := Vector2i(320, 240)   # the window at 1배
const LEAST := Vector2i(480, 360)
const EDGE := 12.0                  # of a window without a title bar, app units
const ROW_EDGE := 8.0               # and beside the row's keys, up to them
const CORNER := 28.0                # so long at a corner
const NOWHERE := Vector2i(-99999, -99999)
const REST := 2.5                   # seconds until the pointer hides
const UI_SIZES := [[0, "자동"], [100, "100%"], [125, "125%"], [150, "150%"], [200, "200%"]]

var app: Control            # main.gd
var remember := true        # not in the test runs: they set their own size
var still := 0.0            # seconds since the mouse moved
var dirty := 0.0            # the window changed: seconds until it is written
var windowed := Rect2i()    # its place while neither maximized nor full screen
var before_full := Window.MODE_WINDOWED
var frame: Control          # shows where the bare window ends (draw_frame)
var hot := -1               # the edge the mouse is on
var pulled := -1            # the edge that pull() moves
var pulled_from := Vector2i()   # the mouse and the window when that began
var pulled_rect := Rect2i()
var shown := Rect2i()       # the window as the player sees it while an edge is pulled
var canvas := Rect2i()      # and the real one behind that, which keeps its size
var gaps: Array = []        # ms between its pictures
var last_drawn := 0
var hurry := 0.0            # seconds without waiting for the screen (see _process)
var hurried := false
var last_pull := ""         # how the last one went, for the performance page
var lifted := NOWHERE       # where the mouse took hold of a window that fills the screen

static func on() -> bool:
	return not OS.has_feature("mobile") and OS.get_environment("OMNIMSX_TOUCH") == "" and OS.get_environment("OMNIMSX_UI_SCALE") == ""

func _init(main: Control) -> void:
	app = main
	process_mode = Node.PROCESS_MODE_ALWAYS

func _ready() -> void:
	remember = OS.get_environment("OMNIMSX_SHOT") == "" and OS.get_environment("OMNIMSX_NO_WINDOW") == ""
	var win := get_window()
	win.min_size = least()
	if remember:
		restore()
	windowed = Rect2i(win.position, win.size)
	win.size_changed.connect(resized)
	var layer := CanvasLayer.new()
	layer.layer = 80
	add_child(layer)
	frame = Control.new()
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.visible = false
	frame.draw.connect(draw_frame)
	layer.add_child(frame)

# dragged by an edge: the row says how large the picture is now
func resized() -> void:
	dirty = 1.0
	if not canvas.has_area():
		tell_size()
	if fills() and pulled == -1 and not get_window().borderless:
		hurry = 0.4

func tell_size() -> void:
	var gv: GameView = app.game_view
	if hot == -1 or gv == null or not gv.running or not gv.strip_on():
		return
	await get_tree().process_frame   # the picture takes its place first
	if is_instance_valid(gv) and gv.strip_on():
		gv.strip.say("그림 %.1f배" % (gv.screen.drawn_px.size.y / float(maxi(1, gv.screen.plan_now.get("dots", Picture.DOTS).y))))

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT and pulled == -1:
		set_hot(-1)

# --- place and size ----------------------------------------------------------

func restore() -> void:
	var win := get_window()
	var kept: Variant = Omni.settings.get("window")
	var area := DisplayServer.screen_get_usable_rect()
	if not kept is Dictionary:
		# the first start: a smaller screen than the window was made for
		if area.has_area() and (win.size.x > area.size.x or win.size.y > area.size.y):
			set_window_size(area.size * 9 / 10)
		return
	var size := Vector2i(int(kept.get("w", 1280)), int(kept.get("h", 800))).max(LEAST)
	# kept without the row under the picture, or with it: as large a picture
	size.y += strip_px() - int(kept.get("strip", 0))
	size = size.max(least())
	var at := Vector2i(int(kept.get("x", 0)), int(kept.get("y", 0)))
	# a monitor that is gone: into the one that is there
	var seen := false
	for i in DisplayServer.get_screen_count():
		if DisplayServer.screen_get_usable_rect(i).grow(-40).intersects(Rect2i(at, size)):
			seen = true
	win.size = size
	if seen:
		win.position = at
	else:
		win.move_to_center()
	match kept.get("mode", ""):
		"full": win.mode = Window.MODE_FULLSCREEN
		"max": win.mode = Window.MODE_MAXIMIZED

func keep() -> void:
	dirty = 0.0
	if not remember:
		return
	var mode := get_window().mode
	Omni.settings["window"] = {"x": windowed.position.x, "y": windowed.position.y, "w": windowed.size.x, "h": windowed.size.y, "strip": strip_px(),
		"mode": "full" if is_full() else ("max" if mode == Window.MODE_MAXIMIZED or filled() else "")}
	Omni.save_settings()

func _process(delta: float) -> void:
	var win := get_window()
	if pulled != -1:
		pull()
	if lifted != NOWHERE:
		lift()
	if fills() and win.borderless and win.mode == Window.MODE_MAXIMIZED:
		fill()   # by Windows itself (Win+Up) during a game, or back from the full screen
	if pulled == -1 and win.mode == Window.MODE_WINDOWED and not filled() and Rect2i(win.position, win.size) != windowed:
		windowed = Rect2i(win.position, win.size)
		dirty = 1.0
	if dirty > 0.0:
		dirty -= delta
		if dirty <= 0.0:
			keep()
	if hurry > 0.0 or hurried:
		# The library's window is pulled by Windows, which waits for each of our
		# pictures: none of them waits for the screen then.
		hurry -= delta
		if hurried != (hurry > 0.0):
			hurried = hurry > 0.0
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if hurried else DisplayServer.VSYNC_ENABLED)
	rest(delta)

func _exit_tree() -> void:
	if dirty > 0.0:
		keep()

# around its middle, and inside the screen
func set_window_size(size: Vector2i) -> void:
	var win := get_window()
	ordinary()
	var area := DisplayServer.screen_get_usable_rect(win.current_screen)
	var middle := win.position + win.size / 2
	win.size = size.max(least())
	var at := middle - win.size / 2
	win.position = at.clamp(area.position, (area.end - win.size).max(area.position))

func is_full() -> bool:
	return get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]

func toggle_full() -> void:
	var win := get_window()
	if is_full():
		win.mode = before_full
	else:
		before_full = win.mode
		win.mode = Window.MODE_FULLSCREEN
	dirty = 1.0

# the row under a game's picture (ControlStrip), in the window's pixels: the
# window is that much higher than the picture
func strip_px() -> int:
	return roundi(ControlStrip.HEIGHT * app.ui_scale) if ControlStrip.enabled() and not DisplayServer.is_touchscreen_available() else 0

func least() -> Vector2i:
	return LEAST + Vector2i(0, strip_px())

func show_strip(on: bool) -> void:
	var before := strip_px()
	Omni.settings["strip"] = "show" if on else "hide"
	Omni.save_settings()
	var win := get_window()
	win.min_size = least()
	if win.mode == Window.MODE_WINDOWED:
		set_window_size(win.size + Vector2i(0, strip_px() - before))
	if app.game_view != null:
		app.game_view.handheld()
		app.game_view.disks.update()
	dirty = 1.0

# --- the title bar -------------------------------------------------------------

static func hides_title() -> bool:
	return Omni.settings.get("titlebar", "hide") == "hide"

func apply_title() -> void:
	var win := get_window()
	var bare := Omni.game_open and hides_title()
	if win.borderless != bare:
		var large := fills() and (win.mode == Window.MODE_MAXIMIZED if bare else filled())
		if large and not bare:
			unfill()
		elif large:
			ordinary()
		win.borderless = bare
		if large:
			if bare:
				fill()
			else:
				win.mode = Window.MODE_MAXIMIZED
	if not bare:
		set_hot(-1)
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)

# A maximized window without a title bar is stuck on Windows: it can be
# neither moved nor sized, and its lower end is cut off. There the bare
# window is an ordinary one as large as the screen without the task bar, and
# a pixel more, behind that bar: of exactly that size Godot takes it for a
# maximized one.
static func fills() -> bool:
	return OS.get_name() == "Windows"

func fill_area() -> Rect2i:
	return DisplayServer.screen_get_usable_rect(get_window().current_screen).grow_side(SIDE_BOTTOM, 1)

# Neither maximized nor full screen. On Windows a maximized window without a
# title bar keeps its size in spite of this (Godot sees that it is as large as
# the screen and has it maximized again), so it gets the title bar for a moment.
func ordinary() -> void:
	var win := get_window()
	if win.mode == Window.MODE_WINDOWED:
		return
	var bare := win.borderless
	if fills() and bare and win.mode == Window.MODE_MAXIMIZED:
		win.borderless = false
	win.mode = Window.MODE_WINDOWED
	win.borderless = bare

func filled() -> bool:
	var win := get_window()
	return fills() and win.borderless and win.mode == Window.MODE_WINDOWED \
		and Rect2i(win.position, win.size) == fill_area()

func fill() -> void:
	var win := get_window()
	var area := fill_area()
	ordinary()
	# the size first: at that place with the screen's size it would be maximized again
	win.size = area.size
	win.position = area.position

func unfill() -> void:
	var win := get_window()
	win.size = windowed.size
	win.position = windowed.position

# the row pressed twice, as a title bar
func toggle_large() -> void:
	var win := get_window()
	if is_full():
		return
	if not fills():
		win.mode = Window.MODE_WINDOWED if win.mode == Window.MODE_MAXIMIZED else Window.MODE_MAXIMIZED
	elif filled():
		unfill()
	else:
		fill()
	dirty = 1.0

# moved by the mouse
func start_move() -> void:
	if is_full():
		return
	if filled():
		lifted = DisplayServer.mouse_get_position()
	else:
		DisplayServer.window_start_drag()

# One that fills the screen gets its own size back, under the mouse, but not
# before the mouse moves: this may be the first press of two.
func lift() -> void:
	var at := DisplayServer.mouse_get_position()
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or not filled():
		lifted = NOWHERE
	elif (at - lifted).length() >= 4.0:
		var win := get_window()
		var part := Vector2(lifted - win.position) / Vector2(win.size)
		lifted = NOWHERE
		win.size = windowed.size
		win.position = at - Vector2i(part * Vector2(windowed.size))
		DisplayServer.window_start_drag()

# which edge of the bare window the mouse is on, or -1
func edge_at(p: Vector2) -> int:
	var win := get_window()
	if not win.borderless or win.mode != Window.MODE_WINDOWED:
		return -1
	var row := strip_px()
	var near: float = (ROW_EDGE if row > 0 and p.y >= win.size.y - row else EDGE) * app.ui_scale
	var top := p.y < near
	var low := p.y >= win.size.y - near
	var l := p.x < near
	var r := p.x >= win.size.x - near
	# a corner is easier to hit than its few pixels: along both of its edges
	var far: float = CORNER * app.ui_scale
	if top or low:
		l = p.x < far
		r = p.x >= win.size.x - far
	elif l or r:
		top = p.y < far
		low = p.y >= win.size.y - far
	if top:
		return DisplayServer.WINDOW_EDGE_TOP_LEFT if l else (DisplayServer.WINDOW_EDGE_TOP_RIGHT if r else DisplayServer.WINDOW_EDGE_TOP)
	if low:
		return DisplayServer.WINDOW_EDGE_BOTTOM_LEFT if l else (DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT if r else DisplayServer.WINDOW_EDGE_BOTTOM)
	return DisplayServer.WINDOW_EDGE_LEFT if l else (DisplayServer.WINDOW_EDGE_RIGHT if r else -1)

func set_hot(edge: int) -> void:
	if hot != edge:
		hot = edge
		if frame != null:
			frame.queue_redraw()

# A window without a title bar has nothing around it, and beside the picture
# it is black: a thin line shows where it ends while the mouse moves, and the
# edge or corner that a drag would take is bright.
func draw_frame() -> void:
	var s := frame.size
	frame.draw_rect(Rect2(Vector2.ZERO, s).grow(-0.5), Color(UI.FG, 0.35), false, 1.0)
	var thick := 3.0
	var left := Rect2(0, 0, thick, s.y)
	var right := Rect2(s.x - thick, 0, thick, s.y)
	var top := Rect2(0, 0, s.x, thick)
	var low := Rect2(0, s.y - thick, s.x, thick)
	var short := Vector2(CORNER, CORNER)
	var parts := []
	match hot:
		DisplayServer.WINDOW_EDGE_LEFT: parts = [left]
		DisplayServer.WINDOW_EDGE_RIGHT: parts = [right]
		DisplayServer.WINDOW_EDGE_TOP: parts = [top]
		DisplayServer.WINDOW_EDGE_BOTTOM: parts = [low]
		DisplayServer.WINDOW_EDGE_TOP_LEFT: parts = [left, top].map(func(r): return r.intersection(Rect2(Vector2.ZERO, short)))
		DisplayServer.WINDOW_EDGE_TOP_RIGHT: parts = [right, top].map(func(r): return r.intersection(Rect2(Vector2(s.x - short.x, 0), short)))
		DisplayServer.WINDOW_EDGE_BOTTOM_LEFT: parts = [left, low].map(func(r): return r.intersection(Rect2(Vector2(0, s.y - short.y), short)))
		DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT: parts = [right, low].map(func(r): return r.intersection(Rect2(s - short, short)))
	for r in parts:
		frame.draw_rect(r, UI.FG)

# Windows sizes a window in a loop of its own, in which the app gets to draw
# only now and then. And a new size means new buffers from the graphics driver,
# which can take longer than a picture lasts. So while an edge is pulled the
# real window keeps one size: it is made as large as the edge can go, once, and
# only the part that the player has pulled it to is shown (the window's region)
# and drawn in (`app` gets that place). Letting go gives the window that size.
# Elsewhere the window manager does it (on Wayland only it can).
func start_resize(edge: int) -> void:
	if OS.get_name() != "Windows":
		DisplayServer.window_start_resize(edge)
		return
	begin_pull(edge)

func begin_pull(edge: int, once := true) -> void:
	var win := get_window()
	pulled = edge
	pulled_from = mouse_at()
	pulled_rect = Rect2i(win.position, win.size)
	shown = pulled_rect
	canvas = Rect2i()
	gaps = []
	last_drawn = 0
	if not once:
		return   # each step a new size of the window: only to compare (WindowCheck)
	var room := pulled_rect
	var area := DisplayServer.screen_get_usable_rect(win.current_screen).merge(pulled_rect)
	if edge in [DisplayServer.WINDOW_EDGE_LEFT, DisplayServer.WINDOW_EDGE_TOP_LEFT, DisplayServer.WINDOW_EDGE_BOTTOM_LEFT]:
		room = room.grow_side(SIDE_LEFT, room.position.x - area.position.x)
	elif edge in [DisplayServer.WINDOW_EDGE_RIGHT, DisplayServer.WINDOW_EDGE_TOP_RIGHT, DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT]:
		room = room.grow_side(SIDE_RIGHT, area.end.x - room.end.x)
	if edge in [DisplayServer.WINDOW_EDGE_TOP, DisplayServer.WINDOW_EDGE_TOP_LEFT, DisplayServer.WINDOW_EDGE_TOP_RIGHT]:
		room = room.grow_side(SIDE_TOP, room.position.y - area.position.y)
	elif edge in [DisplayServer.WINDOW_EDGE_BOTTOM, DisplayServer.WINDOW_EDGE_BOTTOM_LEFT, DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT]:
		room = room.grow_side(SIDE_BOTTOM, area.end.y - room.end.y)
	# of exactly the screen's size Godot takes a bare window for a maximized one
	if room.size in [DisplayServer.screen_get_usable_rect(win.current_screen).size, DisplayServer.screen_get_size(win.current_screen)]:
		room = room.grow_side(SIDE_BOTTOM, 1)
	canvas = room
	place_app()
	show_part()   # first, so that the larger window is never seen whole
	if win.position != canvas.position:
		win.position = canvas.position
	win.size = canvas.size

# the app in its part of the large window, or in all of the window again
func place_app() -> void:
	for c: Control in [app, frame]:
		if canvas.has_area():
			c.set_anchors_preset(Control.PRESET_TOP_LEFT)
			c.position = Vector2(shown.position - canvas.position) / app.ui_scale
			c.size = Vector2(shown.size) / app.ui_scale
		else:
			c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func show_part() -> void:
	var part := PackedVector2Array()
	if canvas.has_area():
		var r := Rect2(shown.position - canvas.position, shown.size)
		part = PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	get_window().mouse_passthrough_polygon = part

# the mouse, or what WindowCheck pretends
var pretend: Callable

func mouse_at() -> Vector2i:
	return pretend.call() if pretend.is_valid() else DisplayServer.mouse_get_position()

func pull() -> void:
	var win := get_window()
	if win.mode != Window.MODE_WINDOWED or not win.borderless:
		end_pull(false)
		return
	still = 0.0
	if not pretend.is_valid() and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		end_pull()
		return
	var now := Time.get_ticks_usec()
	if last_drawn > 0:
		gaps.append((now - last_drawn) / 1000.0)
	last_drawn = now
	var to := pulled_to(pulled_rect, pulled, mouse_at() - pulled_from, least())
	if canvas.has_area():
		to = to.intersection(canvas)
		if to == shown:
			return
		shown = to
		place_app()
		tell_size()
		await RenderingServer.frame_post_draw   # the picture of that size first, then its outline
		if pulled != -1 and canvas.has_area():
			show_part()
	else:
		shown = to
		if win.size != to.size:
			win.size = to.size
		if win.position != to.position:
			win.position = to.position

func end_pull(keep_size := true) -> void:
	var win := get_window()
	var was := canvas.has_area()
	pulled = -1
	canvas = Rect2i()
	if was:
		place_app()
		if keep_size:
			if win.size != shown.size:
				win.size = shown.size
			if win.position != shown.position:
				win.position = shown.position
		show_part()
	if not pretend.is_valid() and gaps.size() > 10:
		last_pull = gaps_text(gaps)
	dirty = 1.0

static func gaps_text(list: Array) -> String:
	if list.is_empty():
		return "-"
	var s := list.duplicate()
	s.sort()
	return "그림 %d장, 간격 보통 %.0f ms, 느린 10%% %.0f ms, 가장 오래 %.0f ms" % [s.size(), s[s.size() / 2], s[s.size() * 9 / 10], s[-1]]

# the window with one edge or corner moved, the others where they were
static func pulled_to(from: Rect2i, edge: int, by: Vector2i, smallest: Vector2i) -> Rect2i:
	var to := from
	if edge in [DisplayServer.WINDOW_EDGE_LEFT, DisplayServer.WINDOW_EDGE_TOP_LEFT, DisplayServer.WINDOW_EDGE_BOTTOM_LEFT]:
		to.size.x = maxi(from.size.x - by.x, smallest.x)
		to.position.x = from.end.x - to.size.x
	elif edge in [DisplayServer.WINDOW_EDGE_RIGHT, DisplayServer.WINDOW_EDGE_TOP_RIGHT, DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT]:
		to.size.x = maxi(from.size.x + by.x, smallest.x)
	if edge in [DisplayServer.WINDOW_EDGE_TOP, DisplayServer.WINDOW_EDGE_TOP_LEFT, DisplayServer.WINDOW_EDGE_TOP_RIGHT]:
		to.size.y = maxi(from.size.y - by.y, smallest.y)
		to.position.y = from.end.y - to.size.y
	elif edge in [DisplayServer.WINDOW_EDGE_BOTTOM, DisplayServer.WINDOW_EDGE_BOTTOM_LEFT, DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT]:
		to.size.y = maxi(from.size.y + by.y, smallest.y)
	return to

static func edge_cursor(edge: int) -> Input.CursorShape:
	match edge:
		DisplayServer.WINDOW_EDGE_LEFT, DisplayServer.WINDOW_EDGE_RIGHT: return Input.CURSOR_HSIZE
		DisplayServer.WINDOW_EDGE_TOP, DisplayServer.WINDOW_EDGE_BOTTOM: return Input.CURSOR_VSIZE
		DisplayServer.WINDOW_EDGE_TOP_LEFT, DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT: return Input.CURSOR_FDIAGSIZE
		DisplayServer.WINDOW_EDGE_TOP_RIGHT, DisplayServer.WINDOW_EDGE_BOTTOM_LEFT: return Input.CURSOR_BDIAGSIZE
	return Input.CURSOR_ARROW

# --- keys and mouse ------------------------------------------------------------

# What the page shows; the keys themselves are in GameView.desktop_key and
# _input below. MSX names as openMSX's Keyboard.cc maps them.
const KEYS := [
	["게임", [
		["Pause", "일시정지, 다시 누르면 계속 (Shift+F9도)"],
		["F9", "빨리감기 4배, 다시 누르면 보통"],
		["PageUp", "1초 되감기 (누르고 있으면 계속)"],
		["PageDown", "되감은 뒤 1초 앞으로"],
		["F6", "빠른 저장 (Alt+F8도)"],
		["Shift+F6", "불러오기 (Alt+F7도)"]]],
	["소리와 화면", [
		["F12", "음소거"],
		["PrtSc", "스크린샷 (Shift+F12도)"],
		["Shift+F10", "녹화 시작, 끝내기"],
		["F11", "전체 화면 (Alt+Enter도)"],
		["Alt+끌기", "게임 창 옮기기"],
		["창 가장자리 끌기", "게임 창을 아무 크기로나"]]],
	["메뉴", [
		["F10", "메뉴 열기, 닫기"],
		["화살표, Enter", "메뉴에서 고르기, 누르기"],
		["Esc", "메뉴에서 뒤로"],
		["Tab", "아래 관련 메뉴로"],
		["Shift+Enter", "길게 누르면 나오는 것 (메뉴 키도)"]]],
	["MSX 키", [
		["F1~F5", "F1~F5 (F6~F10은 Shift와 함께)"],
		["F7", "SELECT"],
		["F8", "STOP (Ctrl+F8은 BASIC 중단)"],
		["Alt", "GRAPH"],
		["Home", "HOME, Shift와 함께 CLS"],
		["Insert, Delete", "INS, DEL"]]]]

static func build_keys(body: VBoxContainer) -> void:
	for part in KEYS:
		body.add_child(UI.section(part[0]))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 16)
		grid.add_theme_constant_override("v_separation", 6)
		for k in part[1]:
			var name := UI.label(k[0], 15)
			name.custom_minimum_size.x = 120
			grid.add_child(name)
			var what := UI.label(k[1], 15, UI.FG2)
			what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(what)
		body.add_child(grid)
	body.add_child(UI.caption("PrtSc나 Alt 조합은 데스크톱 환경이 먼저 가져갈 수 있습니다. 그때는 Shift+F12, F6, Shift+F6을 쓰세요. 단축키를 MSX 버튼으로 배정하면 (메뉴 › 조작 › 버튼 배정) 그 키는 게임이 받습니다."))

func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var enter: bool = event.keycode in [KEY_ENTER, KEY_KP_ENTER] and event.alt_pressed
		if event.pressed and not event.echo and (event.keycode == KEY_F11 or enter):
			if app.game_view != null:
				app.game_view.release_input()   # Alt was GRAPH until now
			toggle_full()
			get_viewport().set_input_as_handled()
		return
	if not event is InputEventMouse or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return
	if event is InputEventMouseMotion and event.relative != Vector2.ZERO:
		still = 0.0
	if pulled != -1:
		get_viewport().set_input_as_handled()
		return
	# window pixels: the event is in the app's units
	var p := get_viewport().get_final_transform() * (event as InputEventMouse).position
	var edge := edge_at(p)
	if event is InputEventMouseMotion:
		set_hot(edge)
	if get_window().borderless and event is InputEventMouseMotion:
		Input.set_default_cursor_shape(edge_cursor(edge))
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and get_window().borderless:
		if edge != -1:
			start_resize(edge)
		elif event.alt_pressed and not is_full():
			if app.game_view != null:
				app.game_view.release_input()
			start_move()
		else:
			return
		get_viewport().set_input_as_handled()

# Esc goes back a page, as the arrow at the top does; in a game it is the
# MSX's key until the menu is open
func _unhandled_key_input(event: InputEvent) -> void:
	if not event.pressed or event.echo or event.keycode != KEY_ESCAPE:
		return
	if app.game_view != null:
		if not app.game_view.paused:
			return
		app.game_view.go_back()
	elif app.launcher.pages.depth() > 1:
		app.launcher.pages.back()
	else:
		return
	get_viewport().set_input_as_handled()

# the pointer and the menu button go away while the game is played
func rest(delta: float) -> void:
	still += delta
	var gv: GameView = app.game_view
	var bare := get_window().borderless and get_window().mode == Window.MODE_WINDOWED
	var line := 1.0 if bare and still < REST and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE else 0.0
	frame.modulate.a = move_toward(frame.modulate.a, line, delta * 5.0)
	frame.visible = bare and frame.modulate.a > 0.0
	if gv != null and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		gv.menu_button.modulate.a = 0.0
		show_row(gv, 0.0 if gv.strip_floats() else 1.0)
		return
	var hide := gv != null and gv.running and not gv.paused and not gv.diag_shown and still > REST
	if gv != null:
		gv.menu_button.modulate.a = move_toward(gv.menu_button.modulate.a, 0.0 if hide else 1.0, delta * 5.0)
		if gv.strip != null:
			show_row(gv, move_toward(gv.strip.modulate.a, 0.0, delta * 5.0) if hide and gv.strip_floats() else 1.0)
	var mode := Input.MOUSE_MODE_HIDDEN if hide else Input.MOUSE_MODE_VISIBLE
	if Input.mouse_mode != mode:
		Input.mouse_mode = mode

func show_row(gv: GameView, a: float) -> void:
	if gv.strip == null:
		return
	var moved := gv.docked != (gv.strip_on() and not gv.strip_floats())   # into the full screen, or out of it
	gv.strip.modulate.a = a
	if moved or gv.strip.visible != (gv.strip_on() and a > 0.0):
		gv.place_strip()

# --- pages -----------------------------------------------------------------------

# multiples of 320x240 that fit the screen: halves up to 4, then whole ones
func times() -> Array:
	var area := DisplayServer.screen_get_usable_rect(get_window().current_screen).size
	var out := []
	var t := 1.5
	while LINES.x * t <= area.x and LINES.y * t + strip_px() <= area.y:
		out.append(t)
		t += 0.5 if t < 4.0 else 1.0
	return out

static func times_text(t: float) -> String:
	return ("%d배" % int(t)) if t == floorf(t) else "%.1f배" % t

# 게임 창, for the in-game screen page
# The chip lights up with the next picture; again a moment later where the
# window manager made something else of the window by then.
func tell_later(changed: Callable) -> void:
	await get_tree().process_frame
	var win := get_window()
	var was := [win.size, win.mode]
	if changed.is_valid():
		changed.call()
	await get_tree().create_timer(0.25).timeout
	if was != [win.size, win.mode] and changed.is_valid():
		changed.call()

func build_window(body: VBoxContainer, title: String, changed: Callable) -> void:
	var win := get_window()
	body.add_child(UI.section(title))
	var list := []
	for t in times():
		var size := Vector2i(Vector2(LINES) * t) + Vector2i(0, strip_px())
		list.append(UI.chip(times_text(t), win.mode == Window.MODE_WINDOWED and win.size == size, func():
			set_window_size(size)
			tell_later(changed)))
	list.append(UI.chip("전체 화면", is_full(), func():
		toggle_full()
		tell_later(changed)))
	body.add_child(UI.chips(list))
	body.add_child(UI.caption("창 가장자리를 끌면 아무 크기로나 바뀌고, 그림도 그만큼 커집니다. 그림 아래 버튼 줄의 빈 곳을 두 번 누르면 화면을 가득 채우거나 원래 크기로 돌아옵니다. 전체 화면은 F11이나 Alt+Enter로도 켜고 끕니다."))

func build_strip(body: VBoxContainer, title: String, changed: Callable) -> void:
	if DisplayServer.is_touchscreen_available():
		return
	var set_strip := func(on: bool):
		show_strip(on)
		tell_later(changed)
	body.add_child(UI.section(title))
	body.add_child(UI.chips([
		UI.chip("보이기", ControlStrip.enabled(), func(): set_strip.call(true)),
		UI.chip("숨기기", not ControlStrip.enabled(), func(): set_strip.call(false))]))
	body.add_child(UI.caption("전체 화면에서는 마우스를 움직일 때만 나옵니다."))

func build_titlebar(body: VBoxContainer, title: String, changed: Callable) -> void:
	body.add_child(UI.section(title))
	var set_title := func(value: String):
		Omni.settings["titlebar"] = value
		Omni.save_settings()
		apply_title()
		tell_later(changed)
	body.add_child(UI.chips([
		UI.chip("숨기기", hides_title(), func(): set_title.call("hide")),
		UI.chip("보이기", not hides_title(), func(): set_title.call("show"))]))
	if hides_title():
		body.add_child(UI.caption("Alt를 누른 채 끌거나 버튼 줄의 빈 곳을 끌면 창이 움직이고, 가장자리를 끌면 크기가 바뀝니다."))

# 글자와 버튼 크기, for the launcher's defaults
func build_ui_size(body: VBoxContainer, changed: Callable, title: String) -> void:
	body.add_child(UI.section(title))
	var now := int(Omni.settings.get("ui_size", 0))
	body.add_child(UI.chips(UI_SIZES.map(func(s): return UI.chip(s[1], now == s[0], func():
		Omni.settings["ui_size"] = s[0]
		Omni.save_settings()
		app.setup_ui_scale()
		changed.call()))))

# How large the app's units are: as chosen, else by the screen, like
# Godot's own editor does it (X11 has no scale to ask for)
static func ui_scale() -> float:
	var chosen := int(Omni.settings.get("ui_size", 0))
	if chosen > 0:
		return chosen / 100.0
	var least := mini(DisplayServer.screen_get_size().x, DisplayServer.screen_get_size().y)
	if DisplayServer.screen_get_dpi() >= 192 and least >= 1400:
		return 2.0
	return 1.5 if least >= 1700 else 1.0
