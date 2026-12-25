class_name Gamepad
extends Node
# A real gamepad (Bluetooth or USB) as MSX joystick port 1: D-pad or left
# stick = the 8 directions, A and X = trigger A, B and Y = trigger B,
# Start = the game menu. Every connected pad plays port 1. The state is
# read before each step instead of following events, so a pad that drops
# out or a menu opened mid-press never leaves a direction held.

signal connected(pad_name: String)
signal disconnected
signal pressing        # just before a button goes down in the game
signal used            # a button or the stick moved
signal menu_pressed    # Start

const DEAD_ZONE := 0.5  # Omni.settings.gamepad_dead
const BUTTONS := {
	JOY_BUTTON_DPAD_UP: TouchPad.UP, JOY_BUTTON_DPAD_DOWN: TouchPad.DOWN,
	JOY_BUTTON_DPAD_LEFT: TouchPad.LEFT, JOY_BUTTON_DPAD_RIGHT: TouchPad.RIGHT,
	JOY_BUTTON_A: TouchPad.A, JOY_BUTTON_X: TouchPad.A,
	JOY_BUTTON_B: TouchPad.B, JOY_BUTTON_Y: TouchPad.B,
}

var core: MsxCore
var touch: TouchPad  # shows this pad's input, and may hold the same buttons; or null
var devices := {}   # device id -> name
var muted := {}     # [device, button] pressed in a menu: not the game's until let go
var tilted := {}    # device id -> true: its stick is past the dead zone
var held := {}      # RetroPad button -> true, as last told to the core

func _init(c: MsxCore) -> void:
	core = c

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
		if event.button_index == JOY_BUTTON_START:
			menu_pressed.emit()
	elif not (event is InputEventJoypadMotion and absf(event.axis_value) > maxf(dead_zone(), 0.3)):
		return
	if not devices.has(event.device):
		devices[event.device] = name_of(event.device)
	used.emit()

# what the pads hold now, told to the core as changes
func poll() -> void:
	var now := {}
	var dir := Vector2.ZERO  # for the picture of the stick
	for id in devices:
		for b in BUTTONS:
			if not Input.is_joy_button_pressed(id, b):
				muted.erase([id, b])
			elif not muted.has([id, b]):
				now[BUTTONS[b]] = true
		var stick := Vector2(Input.get_joy_axis(id, JOY_AXIS_LEFT_X), Input.get_joy_axis(id, JOY_AXIS_LEFT_Y))
		if stick.length() <= dead_zone() * (0.85 if tilted.has(id) else 1.0):
			tilted.erase(id)
		else:
			tilted[id] = true
			dir = stick.limit_length(1.0)
			for b in TouchPad.directions(stick):
				now[b] = true
	# the MSX stick cannot point both ways at once
	for pair in [[TouchPad.LEFT, TouchPad.RIGHT], [TouchPad.UP, TouchPad.DOWN]]:
		if now.has(pair[0]) and now.has(pair[1]):
			now.erase(pair[0])
			now.erase(pair[1])
	apply(now)
	if touch != null:
		if dir == Vector2.ZERO:
			dir = Vector2(int(now.has(TouchPad.RIGHT)) - int(now.has(TouchPad.LEFT)),
				int(now.has(TouchPad.DOWN)) - int(now.has(TouchPad.UP))).limit_length(1.0)
		touch.show_gamepad(now, dir)

# the A that chose "계속하기" must not also fire in the game
func mute() -> void:
	for id in devices:
		for b in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y]:
			if Input.is_joy_button_pressed(id, b):
				muted[[id, b]] = true

func release_all() -> void:
	mute()
	apply({})
	if touch != null:
		touch.show_gamepad({}, Vector2.ZERO)

func apply(now: Dictionary) -> void:
	for b in held:
		if not now.has(b) and not (touch != null and touch.held.has(b)):
			core.set_pad(b, false)
	for b in now:
		if not held.has(b):
			pressing.emit()
			core.set_pad(b, true)
	held = now

func summary() -> String:
	return ", ".join(devices.values())
