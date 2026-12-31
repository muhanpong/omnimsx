class_name TouchPad
extends Control
# On-screen MSX joystick for touch screens: a direction pad on the left
# (8 directions from where the thumb is) and triggers A and B on the right,
# or the buttons of a Mega Drive pad (JoyMega). What a button presses in the
# MSX is up to Controls. Quiet: thin outlines, filled only while pressed.
# Multi-touch: each finger is tracked by index. Dragging a button up or down
# or sideways assigns it or sets its turbo (Flick).

signal pressing   # just before a button goes down
signal flicking(src: String, flick: Flick, at: Vector2, p: Vector2)  # a drag on a button, still held
signal flicked(src: String, what: String, steps: int, at: Vector2)   # and let go ("" = taken back)

const UP := 4
const DOWN := 5
const LEFT := 6
const RIGHT := 7
const A := 8
const B := 0

var controls: Controls
var touches := {}        # finger index -> "pad" | button
var flicks := {}         # finger index -> Flick, for the buttons
var pad_dir := []        # buttons the pad holds now
var held := {}           # button -> true
var mirror := {}       # button -> true: what a real gamepad holds, shown like a press
var mirror_knob := Vector2.ZERO  # its direction, -1..1
var pad_center := Vector2.ZERO
var pad_radius := 90.0
var buttons := []        # {id, at, r, name}: the right side; id = RetroPad number
var button_radius := 46.0
var knob := Vector2.ZERO  # where the thumb holds the stick, from pad_center
var slip := Vector2.ZERO  # how far the drawn knob still is from there (it glides when the thumb lands or lets go)

var center := Vector2.ZERO  # of the pad now: pad_center, or where the thumb landed (floating stick)
var base_slip := Vector2.ZERO  # the same glide for the floating stick's base
var tight := false  # the picture takes the full height: keep to the sides
var keep_clear := Callable()  # (point) -> bool: a key of the app lies there
var most := 0.0      # the unit all sizes come from, when the layout wants them smaller (0: by the screen)
var lift := 0.0      # held sideways on a tablet: higher up, where the thumbs are
var room := 0.0      # for the buttons on the right, 0: all there is
var inset := Vector4.ZERO  # Omni.safe()
var side_width := 0.0  # held sideways: how much room there is left of the picture

const GLIDE := 45.0  # per second: the knob arrives in about 0.06 s
const STICKY := deg_to_rad(4.0)  # how far past the border a held direction stays
const LET_GO := 0.72  # a direction ends this much nearer the centre than it starts
const DEAD_ZONE := 0.15  # of pad_radius (Omni.settings.stick_dead)
const PILLAR := 0.30  # the round pad's centre pillar: no direction on it, of pad_radius (Arthur 12-25)
const PILLAR_LET_GO := 0.92  # a thumb sliding back onto it lets go near its edge
const REACH := 0.55  # how far the knob moves, of pad_radius
const FLOAT_REACH := 0.42  # beyond this the floating stick's base comes along

# "dpad": a raised cross; "stick": a round analog-style stick that still
# gives the MSX its 8 directions (Arthur 12-16, chosen in the menu);
# "float": that stick, centred where the thumb lands and coming along when
# the thumb goes far, so turning back answers at once; "round": a round
# D-pad of eight equal keys (both Arthur 12-24)
func style() -> String:
	return Omni.settings.get("pad", "dpad")

func is_stick() -> bool:
	return style() in ["stick", "float"]

static func dead_zone() -> float:
	return clampf(float(Omni.settings.get("stick_dead", DEAD_ZONE)), 0.05, 0.5)

# where a thumb may land for the floating stick: the free room on the left,
# clear of the console body, the picture and B
func float_zone() -> Rect2:
	var right := minf(size.x * 0.5, buttons_left())
	var top := top_y()
	if side_width > 0.0:
		right = minf(right, maxf(side_width, pad_center.x + pad_radius))
		top = size.y * 0.15
	return Rect2(0, top, right, size.y - top)

# the top of the controls, so the portrait console body ends above them
func top_y() -> float:
	return buttons.reduce(func(y, b): return minf(y, b.at.y - b.r * 1.2), pad_center.y - pad_radius * 1.25) - 2.0

# where the buttons' touch areas begin
func buttons_left() -> float:
	return buttons.reduce(func(x, b): return minf(x, b.at.x - b.r * 1.2), size.x)

func center_of(id: int) -> Vector2:
	for b in buttons:
		if b.id == id:
			return b.at
	return Vector2.ZERO

func _init(c: Controls) -> void:
	controls = c
	controls.changed.connect(func():
		layout())
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(layout)
	layout()

# a thumb is as large on a tablet as on a phone: above a phone's size the
# controls stop growing with the screen
const UNIT_MOST := 64.0
const UNIT_LEAST := 40.0

static func unit_for(s: Vector2) -> float:
	return clampf(minf(s.x, s.y) / 8.0, UNIT_LEAST, UNIT_MOST)

# where the pad's touch area ends
func pad_right() -> float:
	return pad_center.x + pad_radius * 1.25

func layout() -> void:
	var s := size
	var unit := most if most > 0.0 else unit_for(s)
	# all of it above the lower edge and between the sides that are free
	s -= Vector2(inset.z, inset.w + lift)
	pad_radius = unit * 1.6
	button_radius = unit * 0.75
	var margin := unit * 0.5
	pad_center = Vector2(inset.x + margin + pad_radius, s.y - margin - pad_radius)
	if tight:   # close to the edges
		pad_center.x = clampf(side_width - pad_radius - 8.0, inset.x + pad_radius, pad_center.x)
	if controls.mega():
		mega_buttons(s, unit, 0.0 if tight else margin)
	else:
		# room under A for the menu button (bottom right corner)
		var a := Vector2(s.x - margin - button_radius, s.y - margin - pad_radius - button_radius * 0.2 - unit * 0.9)
		var to_b := Vector2(-button_radius * 2.4, button_radius * 0.9)
		if tight:
			# B more under A than beside it
			a.x = s.x - 6.0 - button_radius
			to_b = Vector2(-minf(button_radius * 2.4, maxf(button_radius * 1.6, side_width - inset.z - 12.0 - button_radius * 2.0)), button_radius * 1.6)
		buttons = [{"id": A, "at": a, "r": button_radius, "name": "A"}, {"id": B, "at": a + to_b, "r": button_radius, "name": "B"}]
	if not "pad" in touches.values():
		center = pad_center
		base_slip = Vector2.ZERO
	queue_redraw()

# A B C in a row rising to the right, X Y Z above them, START (and MODE)
# on top, in the room right of the pad or of the picture
func mega_buttons(s: Vector2, unit: float, margin: float) -> void:
	var six := controls.type == Controls.MEGA6
	var free := side_width - inset.z if side_width > 1.0 else s.x - pad_center.x - pad_radius * 1.25
	if room > 0.0:
		free = minf(free, room)
	var r: float = clampf((free - margin * 0.6) / 6.6, 24.0, unit * (0.62 if six else 0.7))
	button_radius = r
	var step := r * 2.2
	var c := Vector2(s.x - margin * 0.5 - r - 2.0, s.y - unit * 0.5 - pad_radius - unit * 0.9)
	if six:
		c.y += r * 0.9
		if side_width == 0.0:   # upright: as low as the menu button allows, the keys of the body are above
			c.y = maxf(c.y, s.y - 64.0 - 12.0 - r * 1.2)
	var low := [1, 0, 8]
	var high := [10, 9, 11]
	buttons = []
	for i in 3:
		var at := c + Vector2(-(2 - i) * step, (2 - i) * r * 0.3)
		buttons.append({"id": low[i], "at": at, "r": r, "name": Controls.MEGA_NAMES[low[i]]})
		if six:
			buttons.append({"id": high[i], "at": at - Vector2(0, step), "r": r * 0.9, "name": Controls.MEGA_NAMES[high[i]]})
	var top := c.y - (step if six else 0.0) - r * 2.0
	buttons.append({"id": 3, "at": Vector2(c.x - step * 0.2, top), "r": r * 0.72, "name": "START"})
	if six:
		buttons.append({"id": 2, "at": Vector2(c.x - step * 1.3, top), "r": r * 0.72, "name": "MODE"})

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			var what = hit(event.position)
			if what == null:
				return
			touches[event.index] = what
			if what is String:
				var from := knob + slip
				if style() == "float":
					base_slip += center - event.position
					center = event.position
				set_pad(event.position)
				slip = from - knob
			else:
				var f := Flick.new()
				f.begin(what, event.position, not pad_dir.is_empty())
				flicks[event.index] = f
				press(what, true)
			get_viewport().set_input_as_handled()
		elif touches.has(event.index):
			var what = touches[event.index]
			touches.erase(event.index)
			if what is String:
				slip += knob
				knob = Vector2.ZERO
				base_slip += center - pad_center
				center = pad_center
				set_pad_dirs([])
				queue_redraw()
			else:
				press(what, false)
				var f: Flick = flicks.get(event.index)
				flicks.erase(event.index)
				if f != null:
					var dragged := f.way != ""
					var steps := f.steps
					var got := f.end(what, event.position)
					if dragged:
						flicked.emit("t:%d" % what, got, steps, center_of(what))
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and touches.has(event.index):
		if touches[event.index] is String:
			set_pad(event.position)
		elif flicks.has(event.index):
			var what: int = touches[event.index]
			var f: Flick = flicks[event.index]
			if f.move(event.position, controls.turbo_of("t:%d" % what) > 0):
				press(what, false)   # no longer a press of the game's
			if f.way != "":
				flicking.emit("t:%d" % what, f, center_of(what), event.position)
		get_viewport().set_input_as_handled()

func hit(p: Vector2) -> Variant:
	if keep_clear.is_valid() and keep_clear.call(p):
		return null
	if style() == "float":
		# one thumb steers; the buttons on the right come first
		if float_zone().has_point(p) and not "pad" in touches.values():
			return "pad"
	elif p.distance_to(pad_center) <= pad_radius * 1.25:
		return "pad"
	var best: Variant = null
	var near := 1.2
	for b in buttons:
		var d: float = p.distance_to(b.at) / b.r
		if d <= near:
			near = d
			best = b.id
	return best

# does a touch in there reach the pad or a button?
func reaches(r: Rect2) -> bool:
	var far := func(c: Vector2) -> float: return c.distance_to(c.clamp(r.position, r.end))
	if style() == "float":
		if float_zone().intersects(r):
			return true
	elif far.call(pad_center) <= pad_radius * 1.25:
		return true
	return buttons.any(func(b): return far.call(b.at) <= b.r * 1.2)

func set_pad(p: Vector2) -> void:
	var d := p - center
	if style() == "float":
		# a large dead zone needs room beyond it
		d = d.limit_length(pad_radius * maxf(FLOAT_REACH, dead_zone() + 0.1))
		center = p - d
	knob = d.limit_length(pad_radius * REACH)
	if is_stick():
		# every move, not only a new direction: the knob follows the thumb
		queue_redraw()
		set_pad_dirs(sticky_directions(d, dead_zone()))
		return
	if style() == "round":
		set_pad_dirs(sticky_directions(d, PILLAR, PILLAR_LET_GO))
		return
	if d.length() < pad_radius * 0.25:
		set_pad_dirs([])
		return
	set_pad_dirs(directions(d))

# The direction of a stick or the round pad, with some give at the borders: a thumb resting on
# one must not make the direction flicker between its two sides.
func sticky_directions(d: Vector2, dead: float, let_go := LET_GO) -> Array:
	if d.length() < pad_radius * dead * (1.0 if pad_dir.is_empty() else let_go):
		return []
	if not pad_dir.is_empty() and absf(direction_of(pad_dir).angle_to(d)) < PI / 8.0 + STICKY:
		return pad_dir
	return directions(d)

static func direction_of(dirs: Array) -> Vector2:
	return Vector2(int(RIGHT in dirs) - int(LEFT in dirs), int(DOWN in dirs) - int(UP in dirs))

func _process(delta: float) -> void:
	if slip == Vector2.ZERO and base_slip == Vector2.ZERO:
		return
	slip *= exp(-GLIDE * delta)
	if slip.length() < 0.5:
		slip = Vector2.ZERO
	base_slip *= exp(-GLIDE * delta)
	if base_slip.length() < 0.5:
		base_slip = Vector2.ZERO
	queue_redraw()

# 8 directions, 45 degrees each
static func directions(d: Vector2) -> Array:
	var sector := int(round(d.angle() / (PI / 4.0))) % 8
	if sector < 0:
		sector += 8
	var dirs := [[RIGHT], [RIGHT, DOWN], [DOWN], [DOWN, LEFT], [LEFT], [LEFT, UP], [UP], [UP, RIGHT]]
	return dirs[sector]

func set_pad_dirs(dirs: Array) -> void:
	for b in pad_dir:
		if not b in dirs:
			press(b, false)
	for b in dirs:
		if not b in pad_dir:
			press(b, true)
	pad_dir = dirs

func press(button: int, down: bool) -> void:
	if down:
		pressing.emit()
		held[button] = true
	else:
		held.erase(button)
	controls.hold("t:%d" % button, down)
	queue_redraw()

func release_all() -> void:
	for b in held:
		controls.hold("t:%d" % b, false)
	held.clear()
	flicks.clear()
	pad_dir = []
	knob = Vector2.ZERO
	slip = Vector2.ZERO
	center = pad_center
	base_slip = Vector2.ZERO
	touches.clear()
	queue_redraw()

# A real gamepad's input, made visible on the pad
func show_gamepad(buttons: Dictionary, dir: Vector2) -> void:
	if buttons == mirror and dir.is_equal_approx(mirror_knob):
		return
	mirror = buttons
	mirror_knob = dir
	queue_redraw()

func is_down(button: int) -> bool:
	return held.has(button) or mirror.has(button)

func _draw() -> void:
	# Handheld-console controls: a raised cross D-pad and round face keys,
	# each with a darker lip under the face and a soft shadow. A pressed key
	# sinks onto its lip. Translucent so the game picture stays visible.
	var depth: float = max(3.0, button_radius * 0.12)
	if is_stick():
		draw_stick(depth)
	elif style() == "round":
		draw_round(depth)
	else:
		draw_dpad(depth)
	for b in buttons:
		draw_button(b, depth)

func draw_button(b: Dictionary, depth: float) -> void:
	var src := "t:%d" % b.id
	var c: Vector2 = b.at
	var r: float = b.r
	var down := is_down(b.id)
	draw_circle(c + Vector2(0, depth * 1.6), r * 1.02, Color(0, 0, 0, 0.30))
	draw_circle(c + Vector2(0, depth), r, Color(UI.KEY_LIP, 0.72))
	var face := c + (Vector2(0, depth * 0.8) if down else Vector2.ZERO)
	draw_circle(face, r, Color(UI.ACCENT, 0.70) if down else Color(UI.KEY_TOP, 0.62))
	draw_arc(face, r - 1.5, PI * 1.15, PI * 1.85, 32, Color(1, 1, 1, 0.22), 2.0, true)
	draw_arc(face, r, 0, TAU, 48, Color(1, 1, 1, 0.10), 1.0, true)
	# what it presses, if that is something else than its name says
	var text: String = controls.target_name(controls.target(src)) if controls.assigned(src) else b.name
	var ink := UI.ON_ACCENT if down else Color(1, 1, 1, 0.70)
	var turbo := controls.turbo_of(src)
	write(text, face - Vector2(0, r * 0.12 if turbo > 0 else 0.0), r * 0.6, r * 1.5, ink)
	if turbo > 0:
		# turbo: a broken ring, and the presses per second under the name
		for i in 8:
			draw_arc(face, r - 4.0, (i + 0.15) * TAU / 8.0, (i + 0.85) * TAU / 8.0, 8, ink if down else Color(UI.ACCENT, 0.85), 2.5, true)
		write(Controls.RATE_NAMES[turbo], face + Vector2(0, r * 0.46), r * 0.34, r * 1.2, ink if down else Color(UI.ACCENT, 0.95))

# centred, smaller if it is wider than that
func write(text: String, at: Vector2, font_size: float, width: float, ink: Color) -> void:
	var font := get_theme_default_font()
	var fs := int(font_size)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if w > width:
		fs = maxi(8, int(fs * width / w))
		w = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, at + Vector2(-w / 2.0, fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)

func dpad_rects(offset: Vector2) -> Array:
	var arm := pad_radius * 0.92
	var half := pad_radius * 0.33
	var c := pad_center + offset
	return [Rect2(c.x - half, c.y - arm, half * 2, arm * 2), Rect2(c.x - arm, c.y - half, arm * 2, half * 2)]

func draw_dpad(depth: float) -> void:
	var corner := pad_radius * 0.10
	for r in dpad_rects(Vector2(0, depth * 1.6)):
		draw_style_box(rounded(Color(0, 0, 0, 0.30), corner), r)
	for r in dpad_rects(Vector2(0, depth)):
		draw_style_box(rounded(Color(UI.KEY_LIP, 0.72), corner), r)
	for r in dpad_rects(Vector2.ZERO):
		draw_style_box(rounded(Color(UI.KEY_TOP, 0.62), corner), r)
	# centre dimple
	draw_circle(pad_center, pad_radius * 0.14, Color(0, 0, 0, 0.18))
	var half := pad_radius * 0.33
	for i in 4:
		var dir := Vector2.RIGHT.rotated(i * PI / 2.0)
		var b: int = [RIGHT, DOWN, LEFT, UP][i]
		var down := is_down(b)
		if down:
			# the pressed arm sinks: darken it and tint amber
			var a0 := pad_center + dir * half
			var a1 := pad_center + dir * pad_radius * 0.92
			var side := dir.orthogonal() * half
			draw_colored_polygon(PackedVector2Array([a0 + side, a1 + side, a1 - side, a0 - side]), Color(UI.ACCENT, 0.45))
		var tip := pad_center + dir * pad_radius * 0.80
		var sw := dir.orthogonal() * pad_radius * 0.13
		var base := pad_center + dir * pad_radius * 0.58
		draw_colored_polygon(PackedVector2Array([tip, base + sw, base - sw]), UI.ON_ACCENT if down else Color(1, 1, 1, 0.38))
	# top-light edge on the upper arm
	var top := dpad_rects(Vector2.ZERO)[0] as Rect2
	draw_line(top.position + Vector2(corner, 1.5), top.position + Vector2(top.size.x - corner, 1.5), Color(1, 1, 1, 0.22), 2.0, true)

func rounded(c: Color, r: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = c
	sb.set_corner_radius_all(int(r))
	sb.anti_aliasing = true
	return sb

# a round key of eight equal parts around a fixed pillar; the part pressed
# lights up, the pillar gives no direction
func draw_round(depth: float) -> void:
	var c := pad_center
	var r := pad_radius * 0.98
	var hub := pad_radius * PILLAR
	var sent := direction_of([UP, DOWN, LEFT, RIGHT].filter(is_down))
	draw_circle(c + Vector2(0, depth * 1.6), r * 1.01, Color(0, 0, 0, 0.30))
	draw_circle(c + Vector2(0, depth), r, Color(UI.KEY_LIP, 0.72))
	draw_circle(c, r, Color(UI.KEY_TOP, 0.62))
	for i in 8:
		var dir := Vector2.RIGHT.rotated(i * PI / 4.0)
		var down := sent != Vector2.ZERO and absf(sent.angle_to(dir)) < 0.1
		if down:
			var part := PackedVector2Array()
			for k in 9:
				part.append(c + dir.rotated((k / 8.0 - 0.5) * PI / 4.0) * r)
			for k in 9:
				part.append(c + dir.rotated((0.5 - k / 8.0) * PI / 4.0) * hub)
			draw_colored_polygon(part, Color(UI.ACCENT, 0.45))
		var edge := dir.rotated(PI / 8.0)
		draw_line(c + edge * hub, c + edge * r * 0.98, Color(0, 0, 0, 0.32), 2.0, true)
		# the diagonals' arrows are a little smaller, as they are on pads
		var big := 1.0 if i % 2 == 0 else 0.75
		var tip := c + dir * pad_radius * 0.82
		var base := c + dir * pad_radius * (0.82 - 0.20 * big)
		var sw := dir.orthogonal() * pad_radius * 0.12 * big
		draw_colored_polygon(PackedVector2Array([tip, base + sw, base - sw]), UI.ON_ACCENT if down else Color(1, 1, 1, 0.38 if i % 2 == 0 else 0.28))
	# the pillar stands in a gap in the key, higher than it, with a hollow top
	var top := c - Vector2(0, depth * 0.7)
	draw_circle(c, hub, Color(0, 0, 0, 0.55))
	draw_circle(c, hub * 0.88, Color(UI.KEY_LIP, 1.0))
	draw_circle(top, hub * 0.86, Color(UI.KEY_TOP, 1.0))
	draw_circle(top, hub * 0.56, Color(0, 0, 0, 0.22))
	draw_arc(top, hub * 0.86 - 1.0, PI * 1.15, PI * 1.85, 32, Color(1, 1, 1, 0.26), 2.0, true)
	draw_arc(top, hub * 0.56, PI * 0.15, PI * 0.85, 24, Color(1, 1, 1, 0.12), 1.5, true)
	draw_arc(c, r - 1.5, PI * 1.15, PI * 1.85, 48, Color(1, 1, 1, 0.22), 2.0, true)

func draw_stick(depth: float) -> void:
	# recessed well with 8 faint notches, and a raised knob that follows
	# the thumb; the notch of the direction the MSX gets lights up
	var at := (knob if knob != Vector2.ZERO else mirror_knob * pad_radius * REACH) + slip
	var well := center + base_slip
	var sent := direction_of([UP, DOWN, LEFT, RIGHT].filter(is_down))
	draw_circle(well, pad_radius * 0.95, Color(0, 0, 0, 0.35))
	draw_arc(well, pad_radius * 0.95, PI * 0.15, PI * 0.85, 32, Color(1, 1, 1, 0.08), 2.0, true)
	for i in 8:
		var dir := Vector2.RIGHT.rotated(i * PI / 4.0)
		var lit := sent != Vector2.ZERO and absf(sent.angle_to(dir)) < 0.1
		draw_circle(well + dir * pad_radius * 0.80, 4.0 if lit else 2.5, Color(UI.ACCENT, 0.9) if lit else Color(1, 1, 1, 0.25))
	var c := well + at
	var r := pad_radius * 0.48
	draw_circle(c + Vector2(0, depth * 1.6), r * 1.02, Color(0, 0, 0, 0.35))
	draw_circle(c + Vector2(0, depth), r, Color(UI.KEY_LIP, 0.8))
	draw_circle(c, r, Color(UI.KEY_TOP, 0.75))
	draw_circle(c, r * 0.62, Color(0, 0, 0, 0.18))
	draw_arc(c, r - 1.5, PI * 1.15, PI * 1.85, 32, Color(1, 1, 1, 0.22), 2.0, true)
	if sent != Vector2.ZERO and at.length() > pad_radius * 0.14:
		# the knob covers the lit notch at full tilt: its rim shows the push
		draw_arc(c, r * 0.8, at.angle() - PI / 5.0, at.angle() + PI / 5.0, 24, Color(UI.ACCENT, 0.9), 4.0, true)
