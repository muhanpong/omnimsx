class_name Gamepad
extends Node
# A real gamepad (Bluetooth or USB): D-pad or left stick = the 8 directions;
# what the buttons press is up to Controls (at first A and X = trigger A, B
# and Y = trigger B). Start = the game menu; with a Mega Drive pad, which has
# its own Start, Select. Every connected pad plays port 1. The state is
# read before each step instead of following events, so a pad that drops
# out or a menu opened mid-press never leaves a direction held.

signal connected(pad_name: String)
signal disconnected
signal pressing        # just before a button goes down in the game
signal used            # a button or the stick moved
signal menu_pressed    # Start

const DEAD_ZONE := 0.5  # Omni.settings.gamepad_dead
const DPAD := {JOY_BUTTON_DPAD_UP: TouchPad.UP, JOY_BUTTON_DPAD_DOWN: TouchPad.DOWN,
	JOY_BUTTON_DPAD_LEFT: TouchPad.LEFT, JOY_BUTTON_DPAD_RIGHT: TouchPad.RIGHT}
const TRIGGERS := {"LT": JOY_AXIS_TRIGGER_LEFT, "RT": JOY_AXIS_TRIGGER_RIGHT}

var controls: Controls
var in_menu := false  # the game menu is open: Start closes it, whatever it is in the game
var touch: TouchPad  # shows this pad's input, and may hold the same buttons; or null
var devices := {}   # device id -> name
var muted := {}     # [device, button] pressed in a menu: not the game's until let go
var tilted := {}    # device id -> true: its stick is past the dead zone
var held := {}      # source ("p:0", "p:d4") -> true, as last told to Controls

func _init(c: Controls) -> void:
	controls = c

func _ready() -> void:
	for id in Input.get_connected_joypads():
		devices[id] = name_of(id)
	mute()
	Input.joy_connection_changed.connect(on_connection)

static func dead_zone() -> float:
	return clampf(float(Omni.settings.get("gamepad_dead", DEAD_ZONE)), 0.1, 0.8)

# some pads give no name
static func name_of(id: int) -> String:
	var n := Input.get_joy_name(id).strip_edges()
	return n if n != "" else "이름 없는 게임패드"

func on_connection(id: int, on: bool) -> void:
	if on:
		devices[id] = name_of(id)
		connected.emit(devices[id])
	elif devices.erase(id):
		tilted.erase(id)
		poll()
		if devices.is_empty():
			disconnected.emit()

func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and event.pressed:
		if event.button_index == menu_button() or (in_menu and event.button_index == JOY_BUTTON_START):
			menu_pressed.emit()
	elif not (event is InputEventJoypadMotion and absf(event.axis_value) > maxf(dead_zone(), 0.3)):
		return
	if not devices.has(event.device):
		devices[event.device] = name_of(event.device)
	used.emit()

func menu_button() -> int:
	return JOY_BUTTON_BACK if controls.mega() else JOY_BUTTON_START

# what of the buttons and triggers a pad holds, by the names in Controls
static func pressed_on(id: int) -> Array:
	var out := []
	for name in Controls.PAD_NAMES:
		if Input.get_joy_axis(id, TRIGGERS[name]) > 0.5 if TRIGGERS.has(name) else Input.is_joy_button_pressed(id, int(name)):
			out.append(name)
	return out

# what the pads hold now, told to the core as changes
func poll() -> void:
	var now := {}
	var dirs := {}
	var dir := Vector2.ZERO  # for the picture of the stick
	for id in devices:
		var down := pressed_on(id)
		for b in Controls.PAD_NAMES:
			if not b in down:
				muted.erase([id, b])
			elif not muted.has([id, b]) and b != str(menu_button()):
				now["p:" + b] = true
		for b in DPAD:
			if Input.is_joy_button_pressed(id, b):
				dirs[DPAD[b]] = true
		var stick := Vector2(Input.get_joy_axis(id, JOY_AXIS_LEFT_X), Input.get_joy_axis(id, JOY_AXIS_LEFT_Y))
		if stick.length() <= dead_zone() * (0.85 if tilted.has(id) else 1.0):
			tilted.erase(id)
		else:
			tilted[id] = true
			dir = stick.limit_length(1.0)
			for b in TouchPad.directions(stick):
				dirs[b] = true
	# the MSX stick cannot point both ways at once
	for pair in [[TouchPad.LEFT, TouchPad.RIGHT], [TouchPad.UP, TouchPad.DOWN]]:
		if dirs.has(pair[0]) and dirs.has(pair[1]):
			dirs.erase(pair[0])
			dirs.erase(pair[1])
	for d in dirs:
		now["p:d%d" % d] = true
	apply(now)
	if touch != null:
		if dir == Vector2.ZERO:
			dir = Vector2(TouchPad.direction_of(dirs.keys())).limit_length(1.0)
		# a button of the touch pad lights up if it would do the same
		var does := now.keys().map(controls.target)
		var lit := dirs.duplicate()
		for b in touch.buttons:
			var t := controls.target("t:%d" % b.id)
			if t != "" and t in does:
				lit[b.id] = true
		touch.show_gamepad(lit, dir)

# the A that chose "계속하기" must not also fire in the game
func mute() -> void:
	for id in devices:
		for b in pressed_on(id):
			muted[[id, b]] = true

func release_all() -> void:
	mute()
	apply({})
	if touch != null:
		touch.show_gamepad({}, Vector2.ZERO)

func apply(now: Dictionary) -> void:
	for src in held:
		if not now.has(src):
			controls.hold(src, false)
	for src in now:
		if not held.has(src):
			pressing.emit()
			controls.hold(src, true)
	held = now

func summary() -> String:
	return ", ".join(devices.values())
