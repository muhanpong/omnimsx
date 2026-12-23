class_name JogWheel
extends Control
# Jog wheel under the game picture (Arthur 12-23, "조그 휠만"): roll it left
# to go back through the last minute, right to come forward again; past
# "now" it runs the game ahead. The keys at both ends jump 5 seconds.
#
# openMSX keeps the history itself ("reverse"): a snapshot about every
# second plus all input, so any moment is a snapshot run up to that time.
# After going back the recorded input plays again on its own. The history is
# kept in view-only mode, because the core plugs the joysticks into the
# machine anew after every jump, which would otherwise count as input and
# cut the rest off. So the app says when the player takes over: take_over(),
# called before any press reaches the core.

const PER_PX := 0.05      # seconds a pixel of rolling moves
const WINDOW := 60.0      # how far back it goes, seconds
const JUMP := 5.0         # the end keys
const HEIGHT := 48.0
const END := 44.0         # width of an end key
const RIB := 10.0         # distance between ribs on the wheel's rim
const MARK := 5           # every so many ribs a bright one: equal ribs alone
                          # look as if they stood still when they go by fast
const MOUSE := -2         # "touch index" of a mouse (DeX, Chromebook, desktop)
const REST := 100         # ms without rolling: time to show the exact moment
const SLOW := 16.0        # ms a jump may take before previews get coarser
const AHEAD := 8          # frames a step when running ahead of now

var gv: GameView
var rect := Rect2()       # the whole strip, set by GameView.handheld()
var finger := -1          # touch index rolling the wheel
var refused := ""         # why it turns without effect while held, or ""
var key_finger := -1      # touch index on an end key
var key_down := 0         # -1, 1: which end key it holds
var last_x := 0.0
var turned := 0.0         # pixels rolled so far: the ribs' position
var spin := 0.0           # pixels still to turn by itself (the end keys)
var ticked := 0           # half seconds rolled, for the ticks in the hand
var direction := 0
var collecting := false   # openMSX is keeping the history
var past := false         # behind "now": moving there, or playing it again
var begin := 0.0          # of the history, seconds of machine time
var end := 0.0            # "now"
var current := 0.0
var target := 0.0
var moving := false       # target not reached yet
var rolled_at := 0        # when it was last rolled, ms
var next_at := 0          # no jump before this, so that drawing keeps up
var exact_ms := 0.0       # what a jump to any moment takes on this device
var jumps := 0
var worst_ms := 0.0
var snapshots := PackedFloat64Array()   # moments that are quick to reach
var ahead := 0            # frames still to run past "now"
var message := ""
var message_until := 0
var ticks := 0
var icons := {-1: UI.tex("rewind"), 1: UI.tex("ff")}   # kept: a drawn texture must stay loaded

func _init(game_view: GameView) -> void:
	gv = game_view
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func place(r: Rect2) -> void:
	rect = r
	queue_redraw()

static func enabled() -> bool:
	return Omni.settings.get("jog", true)

# --- the history ------------------------------------------------------------

# Start keeping it: at the start of a game, and again after a state was
# loaded (that is a new machine, without a history)
func start() -> void:
	let_go()
	past = false
	collecting = enabled() and gv.cmd("reverse start").ok
	if collecting:
		gv.cmd("reverse viewonlymode true")
	queue_redraw()

func stop() -> void:
	take_over()
	gv.cmd("reverse stop")
	collecting = false

func read_times() -> bool:
	var r := gv.cmd("set d [reverse status]; list [dict get $d status] [dict get $d begin] [dict get $d end] [dict get $d current]")
	var v: PackedStringArray = str(r.result).split(" ")
	if not r.ok or v.size() != 4 or v[0] == "disabled":
		return false
	begin = float(v[1])
	end = float(v[2])
	current = float(v[3])
	past = v[0] == "replaying"
	return true

# Why this game cannot go back now, or ""
func blocked() -> String:
	for s in gv.media.slots():
		# openMSX write-protects a hard disk newer than the moment it goes
		# back to, and only a new start of the game lifts that
		if s[2] == "hdd" and gv.media.path_in(s[0]) != "":
			return "하드디스크를 쓰는 동안에는 되돌릴 수 없습니다"
		if s[2] == "tape" and "record" in gv.media.flags(s[0]):
			return "테이프에 녹음하는 동안에는 되돌릴 수 없습니다"
	return ""

func grab() -> bool:
	var why := blocked()
	if why == "" and not collecting:
		why = "되감기 기록을 켜지 못했습니다"
	if why != "":
		refused = why
		return false
	# let go of everything first and let the machine see it, so that a held
	# button does not count as new input further back
	gv.release_input()
	gv.core.run_frame()
	if not read_times():
		collecting = false
		refused = "되감기 기록이 끊겼습니다"
		return false
	refused = ""
	target = current
	message = ""
	snapshots = PackedFloat64Array()
	for t in str(gv.cmd("dict get [reverse status] snapshots").result).split(" ", false):
		snapshots.append(float(t))
	gv.core.set_audio_playback(null)
	return true

func roll(seconds: float) -> void:
	if seconds == 0.0:
		return
	direction = 1 if seconds > 0 else -1
	if seconds < 0:
		ahead = 0
	target += seconds
	if target > end:
		ahead += int(round((target - end) * gv.core.get_fps()))
		target = end
	target = maxf(target, maxf(begin, end - WINDOW))
	moving = true
	rolled_at = Time.get_ticks_msec()
	queue_redraw()

# the wheel is held or still on its way: the game does not run on by itself
func busy() -> bool:
	return (finger != -1 and refused == "") or moving or ahead > 0

# the machine at this moment of the history, drawn
func go_to(t: float) -> bool:
	var t0 := Time.get_ticks_usec()
	var r := gv.cmd("reverse goto %f" % t)
	if not r.ok:
		say("되돌리지 못했습니다")
		let_go()
		return false
	gv.core.run_frame()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	jumps += 1
	worst_ms = maxf(worst_ms, ms)
	# as long again for drawing: the wheel must follow the finger even where
	# the machine is slow to go back
	next_at = Time.get_ticks_msec() + int(ms)
	current = t
	past = current < end - 0.001
	return true

# A jump runs the machine from the snapshot before it, up to a second of
# play. A little after a snapshot it takes a sixth of that.
func quick_moment(t: float) -> float:
	var best := -1.0
	for s in snapshots:
		var q := s + 0.1
		if q < end and (best < 0 or absf(q - t) < absf(best - t)):
			best = q
	return best

# One screen frame while busy. However far the wheel was rolled since the
# last one, it is one jump, so a slow phone shows fewer moments, not late ones.
func step() -> void:
	if moving:
		if Time.get_ticks_msec() < next_at:
			return
		if finger != -1 and exact_ms > SLOW and Time.get_ticks_msec() - rolled_at < REST:
			var q := quick_moment(target)
			if q >= 0 and absf(q - target) < 1.5:
				if absf(q - current) > 0.05:
					go_to(q)
				return   # the exact moment once the finger rests
		moving = false
		if absf(target - current) > 0.001:
			var t0 := Time.get_ticks_usec()
			if not go_to(target):
				return
			exact_ms = lerpf(exact_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.5)
	elif ahead > 0:
		if past:
			read_times()
		for i in mini(ahead, AHEAD):
			gv.core.run_frame()
			ahead -= 1
		read_times()
		target = current
	if not busy():
		settle()
	queue_redraw()

# off the wheel: the game goes on from here
func settle() -> void:
	gv.core.set_audio_playback(gv.playback)
	read_times()
	if not past:
		free_disks()

func let_go() -> void:
	finger = -1
	refused = ""
	key_finger = -1
	key_down = 0
	moving = false
	ahead = 0
	if gv.core != null:
		gv.core.set_audio_playback(gv.playback)

# The player presses something (or opens the menu): what comes after this
# moment is dropped and the game goes on from here.
func take_over() -> void:
	if finger != -1 or moving or ahead > 0:
		let_go()
	if not past:
		return
	past = false
	gv.cmd("reverse truncatereplay")
	free_disks()
	say("여기서부터 새로 플레이")

# A disk written since the moment we went back to is write-protected by
# openMSX; putting it in again lifts that (its contents stay the newer ones)
func free_disks() -> void:
	for id in ["diska", "diskb"]:
		if not gv.media.has_slot(id):
			continue
		var path := gv.media.path_in(id)
		if path != "" and "readonly" in gv.media.flags(id) and gv.cmd("file writable " + Media.tcl(path)).result == "1":
			gv.cmd(id + " eject")
			gv.media.put(id, path)

func say(text: String) -> void:
	message = text
	message_until = Time.get_ticks_msec() + 1600
	queue_redraw()

func summary() -> String:
	return "%s, %d jumps, %.1f ms, worst %.1f ms, %d snapshots%s" % ["on" if collecting else "off", jumps, exact_ms, worst_ms, snapshots.size(), ("" if refused == "" else ", refused: " + refused)]

func _process(delta: float) -> void:
	if not gv.running or gv.paused:
		return
	ticks += 1
	if spin != 0.0:
		# an end key: the wheel turns the distance by itself
		var d := spin * minf(1.0, delta * 9.0)
		if absf(spin) < 1.0:
			d = spin
		spin -= d
		turned += d
		queue_redraw()
	if past and finger == -1 and not busy():
		turned += delta / PER_PX   # the recording plays: the wheel turns along
		queue_redraw()
	if past and not busy() and ticks % 10 == 0:
		read_times()
		if not past:
			free_disks()   # the replay reached "now"
		queue_redraw()
	if message != "" and Time.get_ticks_msec() > message_until:
		message = ""
		queue_redraw()

# --- touch --------------------------------------------------------------------

func wheel_rect() -> Rect2:
	return Rect2(rect.position + Vector2(END + 4, 0), rect.size - Vector2((END + 4) * 2, 0))

func end_rect(side: int) -> Rect2:
	var x := rect.position.x if side < 0 else rect.end.x - END
	return Rect2(x, rect.position.y, END, rect.size.y)

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not gv.running or gv.paused:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if wheel_rect().has_point(event.position):
				if finger == -1:
					hold(event.index, event.position.x)
			elif end_rect(-1).has_point(event.position) or end_rect(1).has_point(event.position):
				key_finger = event.index
				key_down = -1 if end_rect(-1).has_point(event.position) else 1
			else:
				return
		elif event.index == finger:
			release()
		elif event.index == key_finger:
			var side := key_down
			key_finger = -1
			key_down = 0
			if end_rect(side).grow(12).has_point(event.position):
				jump(side)
		else:
			return
	elif event is InputEventScreenDrag and event.index == finger:
		drag(event.position.x)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
		# a real mouse, not the one Godot makes out of touches
		if event.pressed and finger == -1 and wheel_rect().has_point(event.position):
			hold(MOUSE, event.position.x)
		elif not event.pressed and finger == MOUSE:
			release()
		elif event.pressed and (end_rect(-1).has_point(event.position) or end_rect(1).has_point(event.position)):
			jump(-1 if end_rect(-1).has_point(event.position) else 1)
		else:
			return
	elif event is InputEventMouseMotion and finger == MOUSE:
		drag(event.position.x)
	else:
		return
	queue_redraw()
	get_viewport().set_input_as_handled()

# the wheel turns under the finger in any case; if the game cannot go back,
# it says why for as long as it is held
func hold(index: int, x: float) -> void:
	if not busy():
		grab()
	finger = index
	last_x = x
	direction = 0

func drag(x: float) -> void:
	var d := x - last_x
	last_x = x
	turned += d
	if refused != "":
		return
	roll(d * PER_PX)
	# a tick in the hand every half second
	var now := floori(turned / RIB)
	if now != ticked:
		ticked = now
		Input.vibrate_handheld(8)

func release() -> void:
	finger = -1
	if refused != "":
		say(refused)
		refused = ""
	elif not busy():
		settle()

func jump(side: int) -> void:
	if finger != -1:
		return
	if not busy() and not grab():
		say(refused)
		refused = ""
		return
	spin += side * JUMP / PER_PX
	roll(side * JUMP)

# --- picture ----------------------------------------------------------------

func _draw() -> void:
	if rect.size == Vector2.ZERO:
		return
	var w := wheel_rect()
	draw_style_box(UI.screen_box(12, 0), w)
	# ribs of a cylinder seen from the side: close together at the ends
	var inner := w.grow(-4)
	var on := finger != -1
	var works := refused == ""
	var face := StyleBoxFlat.new()
	face.bg_color = UI.PRESS if on else UI.KEY_HOVER
	face.set_corner_radius_all(9)
	draw_style_box(face, inner)
	var r := inner.size.x / 2.0
	var mid := inner.get_center().x
	var top := inner.position.y
	var bottom := inner.end.y
	for i in range(ceili((-r * PI / 2.0 - turned) / RIB), floori((r * PI / 2.0 - turned) / RIB) + 1):
		var a := (i * RIB + turned) / r
		var x := mid + sin(a) * r
		if x < inner.position.x + 3 or x > inner.end.x - 3:
			continue
		var light := cos(a)
		if posmod(i, MARK) == 0:
			var ink := UI.ACCENT if (on and works) or past or busy() else UI.FG2
			draw_line(Vector2(x, top + 3), Vector2(x, bottom - 3), Color(ink, 0.25 + 0.75 * light), 1.0 + 3.0 * light)
		else:
			draw_line(Vector2(x, top + 7), Vector2(x, bottom - 7), Color(0, 0, 0, 0.75), 2.0)
			draw_line(Vector2(x + 1.5, top + 7), Vector2(x + 1.5, bottom - 7), Color(1, 1, 1, 0.22 * light), 1.0)
	# the rim turns away from the light towards both ends
	var h := inner.size.x * 0.28
	for side in [[inner.position.x, h], [inner.end.x, -h]]:
		var x0: float = side[0]
		var x1: float = side[0] + side[1]
		draw_polygon(PackedVector2Array([Vector2(x0, top), Vector2(x1, top), Vector2(x1, bottom), Vector2(x0, bottom)]),
			PackedColorArray([Color(UI.SCREEN, 0.85), Color(UI.SCREEN, 0), Color(UI.SCREEN, 0), Color(UI.SCREEN, 0.85)]))
	if on:
		# lit edge: the finger is on it
		var edge := StyleBoxFlat.new()
		edge.draw_center = false
		edge.set_corner_radius_all(12)
		edge.set_border_width_all(2)
		edge.border_color = UI.ACCENT if works else UI.MUTE
		draw_style_box(edge, w)
	for side in [-1, 1]:
		var c := end_rect(side).get_center()
		var lit: bool = key_down == side or (busy() and direction == side)
		draw_texture_rect(icons[side], Rect2(c - Vector2(11, 11), Vector2(22, 22)), false, UI.ACCENT if lit else UI.MUTE)
	draw_status()

# on the picture: where we are in the last minute, only while it matters
func draw_status() -> void:
	var on := busy() or past
	if not on and message == "" and refused == "":
		return
	var pic := gv.screen.get_rect()
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(UI.BG, 0.9)
	plate.set_corner_radius_all(10)
	var font := get_theme_default_font()
	var text := message if refused == "" else refused
	# where the wheel points, the picture may still be on its way there
	var at := target if moving else current
	if busy():
		text = "−%.1f초" % (end - at) if at < end - 0.05 else ("빨리 감기" if ahead > 0 else "지금")
	elif past and text == "":
		text = "다시 보는 중 · 누르면 여기서 플레이"
	var size_px := 15
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	if tw > pic.size.x - 44:   # a small picture
		size_px = 12
		tw = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	var icon := 28.0 if busy() and direction != 0 else 0.0
	var pill := Rect2(pic.position + Vector2(10, 10), Vector2(tw + icon + 24, 32))
	draw_style_box(plate, pill)
	if icon > 0:
		draw_texture_rect(icons[direction], Rect2(pill.position + Vector2(12, 6), Vector2(20, 20)), false, UI.ACCENT)
	draw_string(font, pill.position + Vector2(12 + icon, 16 + size_px * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, UI.FG)
	if not on:
		return
	var bar := Rect2(pic.position.x + 10, pic.end.y - 34, pic.size.x - 20, 24)
	draw_style_box(plate, bar)
	var x0 := bar.position.x + 10
	var x1 := bar.end.x - 48
	var y := bar.get_center().y
	# the bar is a minute, or what there is of it
	var from := maxf(begin, end - WINDOW)
	var part := clampf((at - from) / maxf(end - from, 0.1), 0.0, 1.0)
	draw_line(Vector2(x0, y), Vector2(x1, y), UI.LINE_STRONG, 4.0)
	draw_line(Vector2(x0, y), Vector2(lerpf(x0, x1, part), y), UI.ACCENT, 4.0)
	draw_rect(Rect2(lerpf(x0, x1, part) - 2, y - 7, 4, 14), UI.FG)
	draw_string(font, Vector2(x1 + 11, y + 5), "지금", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UI.FG2)
