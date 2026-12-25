class_name JogShuttle
extends Control
# Jog-shuttle slider under the game picture (Arthur 12-23, first "조그 휠만",
# then "조그 셔틀로"). In the middle the handle is a jog: the game follows the
# finger, 5 seconds to either side. Pushed further it is a shuttle: it winds
# at 2, 4 or 8 times the speed for as long as it is held there. Let go, it
# springs back to the middle and the game goes on from that moment. Right of
# "now" it runs the game ahead. The keys at both ends jump 5 seconds.
#
# openMSX keeps the history itself ("reverse"): a snapshot about every
# second plus all input, so any moment is a snapshot run up to that time.
# After going back the recorded input plays again on its own. The history is
# kept in view-only mode, because the core plugs the joysticks into the
# machine anew after every jump, which would otherwise count as input and
# cut the rest off. So the app says when the player takes over: take_over(),
# called before any press reaches the core.
#
# The jumps are done on the core's thread (MsxCore.start_job), one at a time,
# so the handle keeps following the finger however long one takes.
#
# While the handle is held a jump is a preview ("reverse goto -preview"): the
# same picture and game for less work, but without the state of the sound
# chips. be_exact() makes up for that before the game goes on.

const SPAN := 5.0         # seconds from the middle to the edge of the jog part
const JOG := 0.5          # the jog part, as a share of the way to the end
const GEARS := [[0.5, 2], [0.67, 4], [0.84, 8]]   # from that share on: speed
const HANDLE := 60.0      # width of the handle
const WINDOW := 60.0      # how far back it goes, seconds
const JUMP := 5.0         # the end keys
const HEIGHT := 48.0
const SMALL_MIN := 110.0  # width of the small strip: no end keys, a narrow handle
const SMALL_MAX := 220.0
const END := 44.0         # width of an end key
const MOUSE := -2         # "touch index" of a mouse (DeX, Chromebook, desktop)
const AHEAD := 48         # most frames the shuttle may owe past now
const BUDGET := 30000     # microseconds a job may run ahead: on a slow phone
                          # better fewer pictures than less speed

var gv: GameView
var small := false        # held sideways beside a picture of full height
var rect := Rect2()       # the whole strip, set by GameView.handheld()
var finger := -1          # touch index holding the handle
var refused := ""         # why it moves without effect while held, or ""
var key_finger := -1      # touch index on an end key
var key_down := 0         # -1, 1: which end key it holds
var grip := 0.0           # where the finger would hold the handle in the middle
var x := 0.0              # the handle, pixels from the middle
var gear := 0             # speed it winds at now: 0 (jog), 2, 4, 8, or minus
var ticked := 0           # half seconds moved, for the ticks in the hand
var direction := 0
var collecting := false   # openMSX is keeping the history
var past := false         # behind "now": moving there, or playing it again
var begin := 0.0          # of the history, seconds of machine time
var end := 0.0            # "now"
var current := 0.0
var target := 0.0
var moving := false       # target not reached yet
var rough := false        # the machine is at a preview
var waiting := ""         # what the core's thread is doing for us: "", "go", "ahead"
var go_time := 0.0        # where it is going
var go_preview := false
var preview_ms := 0.0     # what a jump takes on this device, while held
var exact_ms := 0.0       # and the one after it
var jumps := 0
var worst_ms := 0.0
var ahead := 0            # frames still to run past "now"
var over := 0.0           # and the part of a frame left over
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
	rough = false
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
	gv.core.set_audio_playback(null)
	return true

func roll(seconds: float) -> void:
	if seconds == 0.0:
		return
	direction = 1 if seconds > 0 else -1
	if seconds < 0:
		ahead = 0
		over = 0.0
	target += seconds
	if target > end:
		# parts of a frame add up: a step of the shuttle can be less than one
		over += (target - end) * gv.core.get_fps()
		ahead += int(over)
		over -= int(over)
		target = end
	target = maxf(target, maxf(begin, end - WINDOW))
	moving = true
	queue_redraw()

# the handle is held or the game still on its way: the game does not run on by itself
func busy() -> bool:
	return (finger != -1 and refused == "") or moving or ahead > 0 or waiting != ""

# the machine at this moment of the history, drawn; finish() has the outcome
func go_to(t: float, preview: bool) -> void:
	waiting = "go"
	go_time = t
	go_preview = preview
	gv.core.start_job("reverse goto %s%f" % ["-preview " if preview else "", t], 1, 0)

# what start_job() came to; false if the machine did not go there
func finish(r: Dictionary) -> bool:
	var what := waiting
	waiting = ""
	if what == "ahead":
		ahead = maxi(0, ahead - int(r.frames))
		var at_now := target >= end - 0.001   # not pulled back meanwhile
		read_times()
		if at_now:
			target = current
		return true
	rough = go_preview and r.ok
	if not r.ok:
		say("되돌리지 못했습니다")
		let_go()
		return false
	jumps += 1
	worst_ms = maxf(worst_ms, r.ms)
	if go_preview:
		preview_ms = r.ms if preview_ms == 0.0 else lerpf(preview_ms, r.ms, 0.2)
	else:
		exact_ms = r.ms if exact_ms == 0.0 else lerpf(exact_ms, r.ms, 0.5)
	current = go_time
	past = current < end - 0.001
	return true

# before the game goes on from a preview, when that cannot wait for step()
func be_exact() -> void:
	if rough:
		go_to(current, false)
		finish(gv.core.wait_job())

# One screen frame while busy. However far the handle went since the
# last jump, it is one jump, so a slow phone shows fewer moments, not late ones.
func step() -> void:
	queue_redraw()
	if waiting != "":
		var r: Dictionary = gv.core.take_job()
		if r.is_empty() or not finish(r):
			return
	if moving:
		moving = false
		if absf(target - current) > 0.001:
			go_to(target, finger != -1)
			return
	# in the same step: the shuttle moves the target again before the next one
	if rough and (ahead > 0 or finger == -1):
		go_to(current, false)
		return
	if ahead > 0:
		if past:
			read_times()
		waiting = "ahead"
		gv.core.start_job("", ahead, BUDGET)
		return
	if not busy():
		settle()

# off the handle: the game goes on from here
func settle() -> void:
	gv.core.set_audio_playback(gv.playback)
	read_times()
	if not past:
		free_disks()

func let_go() -> void:
	if waiting != "" and not finish(gv.core.wait_job()):
		return   # finish() let go
	finger = -1
	gear = 0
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
	if finger != -1 or moving or ahead > 0 or waiting != "":
		let_go()
	if not past:
		be_exact()
		return
	past = false
	rough = false   # truncatereplay sees to that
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
	return "%s, %d jumps, preview %.1f ms, exact %.1f ms, worst %.1f ms%s" % ["on" if collecting else "off", jumps, preview_ms, exact_ms, worst_ms, ("" if refused == "" else ", refused: " + refused)]

func _process(delta: float) -> void:
	if not gv.running or gv.paused:
		return
	ticks += 1
	if finger != -1:
		wind(delta)
	elif x != 0.0:
		x *= exp(-delta * 16.0)   # the spring
		if absf(x) < 0.5:
			x = 0.0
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

func handle() -> float:
	return 36.0 if small else HANDLE

func track() -> Rect2:
	if small:
		return rect
	return Rect2(rect.position + Vector2(END + 4, 0), rect.size - Vector2((END + 4) * 2, 0))

# how far the handle goes to either side, pixels
func reach() -> float:
	return maxf(1.0, (track().size.x - handle()) / 2.0 - 4.0)

# seconds of the game for a pixel in the jog part
func per_px() -> float:
	return SPAN / (reach() * JOG)

func end_rect(side: int) -> Rect2:
	if small:
		return Rect2()
	var x := rect.position.x if side < 0 else rect.end.x - END
	return Rect2(x, rect.position.y, END, rect.size.y)

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not gv.running or gv.paused:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if track().has_point(event.position):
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
		if event.pressed and finger == -1 and track().has_point(event.position):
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

# the handle follows the finger in any case; if the game cannot go back, it
# says why for as long as it is held
func hold(index: int, at: float) -> void:
	if not busy():
		grab()
	finger = index
	grip = at - x   # it may still be springing back
	direction = 0

func drag(at: float) -> void:
	var before := x
	x = clampf(at - grip, -reach(), reach())
	if refused != "":
		return
	var edge := reach() * JOG
	roll((clampf(x, -edge, edge) - clampf(before, -edge, edge)) * per_px())
	var was := gear
	gear = 0
	for g in GEARS:
		if absf(x) > reach() * g[0]:
			gear = g[1] * (1 if x > 0 else -1)
	if gear != was:
		Input.vibrate_handheld(18)   # a notch
		if was != 0 and signi(gear) != signi(was):
			ahead = 0
	# a tick in the hand every half second of the jog part
	var now := roundi(clampf(x, -edge, edge) * per_px() * 2.0)
	if now != ticked:
		ticked = now
		if gear == 0:
			Input.vibrate_handheld(8)

# the shuttle: held outside the jog part
func wind(delta: float) -> void:
	if gear == 0 or refused != "":
		return
	roll(gear * delta)
	# no debt of frames on a slow phone: letting go stops it at once
	ahead = mini(ahead, AHEAD)

func release() -> void:
	finger = -1
	if gear != 0:
		ahead = 0
		gear = 0
	if refused != "":
		say(refused)
		refused = ""
	elif not busy():
		moving = true   # step() makes a preview exact and goes on from there

func jump(side: int) -> void:
	if finger != -1:
		return
	if not busy() and not grab():
		say(refused)
		refused = ""
		return
	x = side * reach() * JOG   # the handle shows it, and springs back
	roll(side * JUMP)

# --- picture ----------------------------------------------------------------

func _draw() -> void:
	if rect.size == Vector2.ZERO:
		return
	var w := track()
	draw_style_box(UI.screen_box(12, 0), w)
	var inner := w.grow(-4)
	var on := finger != -1
	var works := refused == ""
	var mid := inner.get_center()
	var ink := UI.ACCENT if works else UI.MUTE
	var font := get_theme_default_font()
	# the jog part, a little lighter
	var zone := StyleBoxFlat.new()
	zone.bg_color = UI.PRESS if on and gear == 0 else UI.KEY_TOP
	zone.set_corner_radius_all(8)
	var edge_x := reach() * JOG + handle() / 2.0
	draw_style_box(zone, Rect2(mid.x - edge_x, inner.position.y, edge_x * 2, inner.size.y))
	# from the middle to the handle: how far it is pushed
	if absf(x) > 1.0:
		draw_line(mid, mid + Vector2(x, 0), Color(ink, 0.8), 4.0)
	draw_line(mid - Vector2(0, 8), mid + Vector2(0, 8), UI.MUTE, 2.0)
	# the speeds, at the edge the handle reaches there; not under or behind it
	for g in (GEARS if not small else []):
		for side in [-1, 1]:
			var off: float = reach() * (g[0] + 0.08) + HANDLE / 2.0
			if x * side > 0 and off < absf(x) + HANDLE / 2.0 + 8:
				continue
			draw_string(font, Vector2(mid.x + side * off - 10, mid.y + 4), str(g[1]), HORIZONTAL_ALIGNMENT_CENTER, 20, 12, UI.MUTE)
	# the handle
	var knob := UI.key(UI.PRESS if on else UI.KEY_HOVER, 10)
	var at := Rect2(mid.x + x - handle() / 2.0, inner.position.y + 1, handle(), inner.size.y - 4)
	draw_style_box(knob, at)
	for i in (range(-1, 2) if small else range(-2, 3)):
		var rx: float = at.get_center().x + i * 8.0
		if i == 0:
			draw_line(Vector2(rx, at.position.y + 6), Vector2(rx, at.end.y - 6), ink, 4.0 if on else 3.0)
		else:
			draw_line(Vector2(rx, at.position.y + 9), Vector2(rx, at.end.y - 9), Color(0, 0, 0, 0.7), 2.0)
	if on:
		# lit edge: the finger is on it
		var edge := StyleBoxFlat.new()
		edge.draw_center = false
		edge.set_corner_radius_all(12)
		edge.set_border_width_all(2)
		edge.border_color = UI.ACCENT if works else UI.MUTE
		draw_style_box(edge, w)
	for side in ([-1, 1] if not small else []):
		var c := end_rect(side).get_center()
		var lit: bool = key_down == side or (busy() and direction == side)
		draw_texture_rect(icons[side], Rect2(c - Vector2(11, 11), Vector2(22, 22)), false, UI.ACCENT if lit else UI.MUTE)
	draw_status()

# on the picture: where we are in the last minute, only while it matters
func draw_status() -> void:
	var on := busy() or past
	if not on and message == "" and refused == "":
		return
	var pic := gv.screen.picture_rect()
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(UI.BG, 0.9)
	plate.set_corner_radius_all(10)
	var font := get_theme_default_font()
	var text := message if refused == "" else refused
	# where the handle points, the picture may still be on its way there
	var at := target if moving else (go_time if waiting == "go" else current)
	if busy():
		text = "−%.1f초" % (end - at) if at < end - 0.05 else ("빨리 감기" if ahead > 0 else "지금")
		if gear != 0:
			text += " · %d배" % absi(gear)
		if gear < 0 and at <= maxf(begin, end - WINDOW) + 0.05:
			text = "−%.1f초 · 여기까지" % (end - at)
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
