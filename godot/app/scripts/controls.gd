class_name Controls
extends RefCounted
# Button assignment and turbo (Arthur 12-24): the one layer between
# everything the player presses and the core. A source is a button of the
# touch pad, a key on the screen, a gamepad button or a key of a real
# keyboard; it presses a target: a button of the pad in the MSX's joystick
# port, or an MSX key.
#
#   source  "t:8"  touch pad button (its RetroPad number), "p:0" gamepad
#           button (JOY_BUTTON_*), "p:LT" its trigger, "s:65" key on the
#           screen, "k:65" key of a keyboard (Godot keycodes); "t:dir" and
#           "p:dir" stand for the four directions
#   target  "j:8" joystick button (RetroPad number), "k:32" MSX key, "" none
#
# Several sources may hold one target: it is let go with the last of them,
# and turbo only runs while all of them have turbo.
#
# The assignment is shared by all games unless a game has its own. What sits
# in the joystick port and which buttons have turbo is always the game's.

signal changed

const JOYSTICK := "msx"
const MEGA3 := "mega3"
const MEGA6 := "mega6"
const MOUSE := "mouse"   # on a computer only (Desktop): the mouse is the MSX's
const TYPES := {JOYSTICK: "MSX 조이스틱", MEGA3: "메가드라이브 3버튼", MEGA6: "메가드라이브 6버튼", MOUSE: "MSX 마우스"}
# RETRO_DEVICE_JOYPAD, the core's subclass 1 of it for the JoyMega,
# RETRO_DEVICE_MOUSE
const PORT_DEVICE := {JOYSTICK: 1, MEGA3: 0x201, MEGA6: 0x201, MOUSE: 2}

const DIRS := [TouchPad.UP, TouchPad.DOWN, TouchPad.LEFT, TouchPad.RIGHT]
const CURSOR := {TouchPad.UP: KEY_UP, TouchPad.DOWN: KEY_DOWN, TouchPad.LEFT: KEY_LEFT, TouchPad.RIGHT: KEY_RIGHT}
const JOY_NAMES := {8: "A", 0: "B"}
# the core has the Mega Drive pad on the RetroPad this way
const MEGA_NAMES := {1: "A", 0: "B", 8: "C", 10: "X", 9: "Y", 11: "Z", 3: "START", 2: "MODE"}

const PAD_MSX := {JOY_BUTTON_A: 8, JOY_BUTTON_X: 8, JOY_BUTTON_B: 0, JOY_BUTTON_Y: 0}
const PAD_MEGA := {JOY_BUTTON_X: 1, JOY_BUTTON_A: 0, JOY_BUTTON_B: 8,
	JOY_BUTTON_LEFT_SHOULDER: 10, JOY_BUTTON_Y: 9, JOY_BUTTON_RIGHT_SHOULDER: 11, JOY_BUTTON_START: 3}
const PAD_NAMES := {"0": "A", "1": "B", "2": "X", "3": "Y", "9": "LB", "10": "RB", "LT": "LT", "RT": "RT",
	"4": "SELECT", "6": "START", "7": "L3", "8": "R3"}

const KEY_NAMES := {
	KEY_SPACE: "SPACE", KEY_ENTER: "RET", KEY_KP_ENTER: "RET", KEY_ESCAPE: "ESC", KEY_TAB: "TAB", KEY_BACKSPACE: "BS",
	KEY_SHIFT: "SHIFT", KEY_CTRL: "CTRL", KEY_ALT: "GRAPH", KEY_CAPSLOCK: "CAPS",
	KEY_HOME: "HOME", KEY_INSERT: "INS", KEY_DELETE: "DEL", KEY_F7: "SELECT", KEY_F8: "STOP",
	KEY_UP: "↑", KEY_DOWN: "↓", KEY_LEFT: "←", KEY_RIGHT: "→",
	KEY_MINUS: "-", KEY_EQUAL: "=", KEY_COMMA: ",", KEY_PERIOD: ".", KEY_SLASH: "/", KEY_SEMICOLON: ";",
	KEY_APOSTROPHE: "'", KEY_BRACKETLEFT: "[", KEY_BRACKETRIGHT: "]", KEY_BACKSLASH: "\\", KEY_QUOTELEFT: "`"}

# half a turbo period in MSX frames -> what it comes to at 60 Hz
const RATES := [6, 4, 3, 2, 1]
const RATE_NAMES := {6: "5", 4: "7.5", 3: "10", 2: "15", 1: "30"}
const RATE := 2

var core: MsxCore
var key := ""           # the game's record
var type := JOYSTICK
var turbo := {}         # source -> half period; minus: off, but remembered
var own := false        # this game has its own assignment
var map := {}           # source -> target, only what differs from the default
var held := {}          # source -> [target, half period or 0] as pressed
var active := {}        # target -> half period or 0 (steady), as told to the core

func _init(c: MsxCore, game_key: String) -> void:
	core = c
	key = game_key
	var rec := Omni.game_record(key)
	if rec.get("joyport", "") in types():
		type = rec.joyport
	var t: Variant = rec.get("turbo")
	if t is Dictionary:
		for src in t:   # JSON has only floats
			turbo[src] = int(t[src])
	own = rec.get("buttons") is Dictionary
	var m: Variant = rec.buttons if own else Omni.settings.get("buttons")
	if m is Dictionary:
		map = m.duplicate()

# after each start of the core: it keeps the last game's port
func start() -> void:
	core.set_port_device(0, PORT_DEVICE[type])

func mega() -> bool:
	return type in [MEGA3, MEGA6]

static func types() -> Array:
	return TYPES.keys().filter(func(t): return t != MOUSE or Desktop.on())

# --- pressing ----------------------------------------------------------------

func hold(src: String, down: bool) -> void:
	if down == held.has(src):
		return
	if down:
		held[src] = [target(src), turbo_of(src)]
		update(held[src][0])
	else:
		var t: String = held[src][0]
		held.erase(src)
		update(t)

func release_all() -> void:
	held.clear()
	for t in active.keys():
		update(t)

func update(t: String) -> void:
	if t == "":
		return
	var want := -1   # -1 not held, 0 steady, else turbo
	for h in held.values():
		if h[0] == t:
			want = h[1] if want == -1 else (0 if want == 0 or h[1] == 0 else mini(want, h[1]))
	var now: int = active.get(t, -1)
	if want == now:
		return
	if want == -1:
		active.erase(t)
	else:
		active[t] = want
	var code := int(t.substr(2))
	var is_key := t.begins_with("k:")
	if now == 0:
		send(code, is_key, false)
	elif now > 0 and want <= 0:
		core.set_turbo(code, is_key, 0)
	if want == 0:
		send(code, is_key, true)
	elif want > 0:
		core.set_turbo(code, is_key, want)

func send(code: int, is_key: bool, down: bool) -> void:
	if is_key:
		core.key_event(code, down)
	else:
		core.set_pad(code, down)

# --- assignment ----------------------------------------------------------------

# pads are assigned separately for the MSX joystick and the Mega Drive pad
func slot(src: String) -> String:
	return "m" + src if mega() and src.left(2) in ["t:", "p:"] else src

func target(src: String) -> String:
	var t: Variant = map.get(slot(src))
	return t if t is String else default_target(src)

func default_target(src: String) -> String:
	var what := src.substr(2)
	match src.left(2):
		"t:":
			return direction(src, int(what)) if what.is_valid_int() and int(what) in DIRS else "j:" + what
		"p:":
			if what.begins_with("d"):   # "p:d4": the pad's direction
				return direction(src, int(what.substr(1)))
			var pads: Dictionary = PAD_MEGA if mega() else PAD_MSX
			return "j:%d" % pads[int(what)] if what.is_valid_int() and pads.has(int(what)) else ""
	return "k:" + what

func direction(src: String, dir: int) -> String:
	return "k:%d" % CURSOR[dir] if cursor_keys(src.left(2)) else "j:%d" % dir

func cursor_keys(pad: String) -> bool:
	return map.get(slot(pad + "dir"), "") == "cursor"

func set_cursor_keys(pad: String, on: bool) -> void:
	release_all()
	if on:
		map[slot(pad + "dir")] = "cursor"
	else:
		map.erase(slot(pad + "dir"))
	save_map()

func assign(src: String, t: String) -> void:
	release_all()
	if t == default_target(src):
		map.erase(slot(src))
	else:
		map[slot(src)] = t
	save_map()

func assigned(src: String) -> bool:
	return map.has(slot(src))

func reset_map() -> void:
	release_all()
	map.clear()
	save_map()

# on: this game goes on with a copy; off: back to the shared assignment
func set_own(on: bool) -> void:
	release_all()
	var rec := Omni.game_record(key)
	own = on
	if on:
		rec["buttons"] = map.duplicate()
	else:
		rec.erase("buttons")
		var shared: Variant = Omni.settings.get("buttons")
		map = shared.duplicate() if shared is Dictionary else {}
	Omni.save_game_record(key, rec)
	changed.emit()

func save_map() -> void:
	if own:
		var rec := Omni.game_record(key)
		rec["buttons"] = map.duplicate()
		Omni.save_game_record(key, rec)
	else:
		Omni.settings["buttons"] = map.duplicate()
		Omni.save_settings()
	changed.emit()

func set_type(t: String) -> void:
	release_all()
	type = t
	var rec := Omni.game_record(key)
	rec["joyport"] = t
	Omni.save_game_record(key, rec)
	start()
	changed.emit()

# --- turbo -----------------------------------------------------------------------

func turbo_of(src: String) -> int:
	return maxi(0, turbo.get(slot(src), 0))

func rate_of(src: String) -> int:
	return absi(turbo.get(slot(src), RATE))

func set_turbo(src: String, on: bool, half := 0) -> void:
	var h := half if half > 0 else rate_of(src)
	turbo[slot(src)] = h if on else -h
	if held.has(src):
		held[src][1] = turbo_of(src)
		update(held[src][0])
	var rec := Omni.game_record(key)
	rec["turbo"] = turbo.duplicate()
	Omni.save_game_record(key, rec)
	changed.emit()

# the rate `steps` further: right = faster
static func faster(half: int, steps: int) -> int:
	return RATES[clampi(RATES.find(half) + steps, 0, RATES.size() - 1)]

static func rate_text(half: int) -> String:
	return "초당 %s번" % RATE_NAMES[half]

# --- names -------------------------------------------------------------------------

func target_name(t: String) -> String:
	if t == "":
		return "없음"
	var code := int(t.substr(2))
	if t.begins_with("k:"):
		return key_name(code)
	return MEGA_NAMES.get(code, "") if mega() else JOY_NAMES.get(code, "")

static func key_name(code: int) -> String:
	return KEY_NAMES.get(code, OS.get_keycode_string(code))

func source_name(src: String) -> String:
	var what := src.substr(2)
	match src.left(2):
		"t:": return "화면 " + target_name("j:" + what)
		"p:": return "게임패드 " + str(PAD_NAMES.get(what, what))
		"s:": return "화면 키 " + key_name(int(what))
	return "키보드 " + key_name(int(what))
