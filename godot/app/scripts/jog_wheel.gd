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
const RIB := 12.0         # distance between ribs on the wheel's rim
const AHEAD := 8          # frames a step when running ahead of now

var gv: GameView
var rect := Rect2()       # the whole strip, set by GameView.handheld()
var finger := -1          # touch index rolling the wheel
var key_finger := -1      # touch index on an end key
var key_down := 0         # -1, 1: which end key it holds
var last_x := 0.0
var turned := 0.0         # pixels rolled so far: the ribs' position
var direction := 0
var collecting := false   # openMSX is keeping the history
var past := false         # behind "now": moving there, or playing it again
var begin := 0.0          # of the history, seconds of machine time
var end := 0.0            # "now"
var current := 0.0
var target := 0.0
var moving := false       # target not reached yet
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
		say(why)
		return false
	# let go of everything first and let the machine see it, so that a held
	# button does not count as new input further back
	gv.release_input()
	gv.core.run_frame()
	if not read_times():
		collecting = false
		return false
	target = current
	message = ""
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
	queue_redraw()

# the wheel is held or still on its way: the game does not run on by itself
func busy() -> bool:
	return finger != -1 or moving or ahead > 0

# One screen frame while busy. However far the wheel was rolled since the
# last one, it is one jump, so a slow phone shows fewer moments, not late ones.
func step() -> void:
	if moving:
		moving = false
		if absf(target - current) > 0.001:
			var r := gv.cmd("reverse goto %f" % target)
			if not r.ok:
				say("되돌리지 못했습니다")
				let_go()
				return
			gv.core.run_frame()   # draws the moment
			current = target
			past = current < end - 0.001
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

func _process(_delta: float) -> void:
	if not gv.running or gv.paused:
		return
	ticks += 1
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
				if finger == -1 and grab():
					finger = event.index
					last_x = event.position.x
			elif end_rect(-1).has_point(event.position) or end_rect(1).has_point(event.position):
				key_finger = event.index
				key_down = -1 if end_rect(-1).has_point(event.position) else 1
			else:
				return
		elif event.index == finger:
			finger = -1
			if not busy():
				settle()
		elif event.index == key_finger:
			var side := key_down
			key_finger = -1
			key_down = 0
			if end_rect(side).grow(12).has_point(event.position):
				jump(side)
		else:
			return
	elif event is InputEventScreenDrag and event.index == finger:
		var d: float = event.position.x - last_x
		last_x = event.position.x
		turned += d
		roll(d * PER_PX)
	else:
		return
	queue_redraw()
	get_viewport().set_input_as_handled()

func jump(side: int) -> void:
	if finger != -1 or (not busy() and not grab()):
		return
	roll(side * JUMP)

# --- picture ----------------------------------------------------------------

func _draw() -> void:
	if rect.size == Vector2.ZERO:
		return
	var w := wheel_rect()
	draw_style_box(UI.screen_box(12, 0), w)
	# ribs of a cylinder seen from the side: close together at the ends
	var inner := w.grow(-4)
	var face := StyleBoxFlat.new()
	face.bg_color = UI.KEY_HOVER
	face.set_corner_radius_all(9)
	draw_style_box(face, inner)
	var r := inner.size.x / 2.0
	var mid := inner.get_center().x
	var step_angle := RIB / r
	var first := fposmod(turned / r, step_angle) - PI / 2.0
	var a := first
	while a < PI / 2.0:
		var x := mid + sin(a) * r
		if x > inner.position.x + 3 and x < inner.end.x - 3:
			var light := cos(a)
			draw_line(Vector2(x, inner.position.y + 2), Vector2(x, inner.end.y - 2), Color(0, 0, 0, 0.75), 2.0)
			draw_line(Vector2(x + 1.5, inner.position.y + 2), Vector2(x + 1.5, inner.end.y - 2), Color(1, 1, 1, 0.22 * light), 1.0)
		a += step_angle
	# the rim turns away from the light towards both ends
	var h := inner.size.x * 0.32
	for side in [[inner.position.x, h], [inner.end.x, -h]]:
		var x0: float = side[0]
		var x1: float = side[0] + side[1]
		draw_polygon(PackedVector2Array([Vector2(x0, inner.position.y), Vector2(x1, inner.position.y), Vector2(x1, inner.end.y), Vector2(x0, inner.end.y)]),
			PackedColorArray([Color(UI.SCREEN, 0.9), Color(UI.SCREEN, 0), Color(UI.SCREEN, 0), Color(UI.SCREEN, 0.9)]))
	# the mark in the middle, lit while a finger is on the wheel
	draw_line(Vector2(mid, inner.position.y + 5), Vector2(mid, inner.end.y - 5), UI.ACCENT if finger != -1 else UI.MUTE, 2.0)
	for side in [-1, 1]:
		var c := end_rect(side).get_center()
		draw_texture_rect(icons[side], Rect2(c - Vector2(11, 11), Vector2(22, 22)), false, UI.ACCENT if key_down == side else UI.MUTE)
	draw_status()

# on the picture: where we are in the last minute, only while it matters
func draw_status() -> void:
	var on := busy() or past
	if not on and message == "":
		return
	var pic := gv.screen.get_rect()
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(UI.BG, 0.9)
	plate.set_corner_radius_all(10)
	var font := get_theme_default_font()
	var text := message
	if busy():
		text = "−%.1f초" % (end - current) if past else "지금"
	elif past and message == "":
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
	var part := clampf((current - from) / maxf(end - from, 0.1), 0.0, 1.0)
	draw_line(Vector2(x0, y), Vector2(x1, y), UI.LINE_STRONG, 4.0)
	draw_line(Vector2(x0, y), Vector2(lerpf(x0, x1, part), y), UI.ACCENT, 4.0)
	draw_rect(Rect2(lerpf(x0, x1, part) - 2, y - 7, 4, 14), UI.FG)
	draw_string(font, Vector2(x1 + 11, y + 5), "지금", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UI.FG2)
