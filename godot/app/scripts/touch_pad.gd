class_name TouchPad
extends Control
# On-screen MSX joystick for touch screens: a direction pad on the left
# (8 directions from where the thumb is) and triggers A and B on the right.
# Feeds the core's RetroPad port 1, which the core gives the MSX as
# joystick port 1 (A = trigger A, B = trigger B). Quiet: thin outlines,
# filled only while pressed. Multi-touch: each finger is tracked by index.

signal pressing   # just before a button goes down

const UP := 4
const DOWN := 5
const LEFT := 6
const RIGHT := 7
const A := 8
const B := 0

var core: MsxCore
var touches := {}        # finger index -> "pad" | A | B
var pad_dir := []        # buttons the pad holds now
var held := {}           # button -> true
var mirror := {}       # button -> true: what a real gamepad holds, shown like a press
var mirror_knob := Vector2.ZERO  # its direction, -1..1
var pad_center := Vector2.ZERO
var pad_radius := 90.0
var a_center := Vector2.ZERO
var b_center := Vector2.ZERO
var button_radius := 46.0
var knob := Vector2.ZERO  # where the thumb holds the stick, from pad_center
var slip := Vector2.ZERO  # how far the drawn knob still is from there (it glides when the thumb lands or lets go)

var center := Vector2.ZERO  # of the pad now: pad_center, or where the thumb landed (floating stick)
var base_slip := Vector2.ZERO  # the same glide for the floating stick's base
var tight := false  # the picture takes the full height: keep to the sides
var side_width := 0.0  # held sideways: how much room there is left of the picture

const GLIDE := 45.0  # per second: the knob arrives in about 0.06 s
const STICKY := deg_to_rad(4.0)  # how far past the border a held direction stays
const LET_GO := 0.72  # a direction ends this much nearer the centre than it starts
const DEAD_ZONE := 0.15  # of pad_radius (Omni.settings.stick_dead)
const ROUND_DEAD_ZONE := 0.18  # the round pad's hub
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
	var right := minf(size.x * 0.5, b_center.x - button_radius * 1.2)
	var top := top_y()
	if side_width > 0.0:
		right = minf(right, maxf(side_width, pad_center.x + pad_radius))
		top = size.y * 0.15
	return Rect2(0, top, right, size.y - top)

# the top of the controls, so the portrait console body ends above them
func top_y() -> float:
	return min(pad_center.y - pad_radius, a_center.y - button_radius) - 16.0

func _init(c: MsxCore) -> void:
	core = c
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(layout)
	layout()

func layout() -> void:
	var s := size
	var unit: float = clamp(min(s.x, s.y) / 8.0, 40.0, 110.0)
	pad_radius = unit * 1.6
	button_radius = unit * 0.75
	var margin := unit * 0.5
	pad_center = Vector2(margin + pad_radius, s.y - margin - pad_radius)
	a_center = Vector2(s.x - margin - button_radius, s.y - margin - pad_radius - button_radius * 0.2)
	b_center = a_center + Vector2(-button_radius * 2.4, button_radius * 0.9)
	# leave room above A for the menu button (bottom right corner)
	a_center.y -= unit * 0.9
	b_center.y -= unit * 0.9
	if tight:
		# close to the edges, B more under A than beside it
		pad_center.x = clampf(side_width - pad_radius - 4.0, pad_radius, pad_center.x)
		a_center.x = s.x - 6.0 - button_radius
		b_center = a_center + Vector2(-minf(button_radius * 2.4, maxf(button_radius * 1.6, side_width - 12.0 - button_radius * 2.0)), button_radius * 1.6)
	if not "pad" in touches.values():
		center = pad_center
		base_slip = Vector2.ZERO
	queue_redraw()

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
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and touches.has(event.index):
		if touches[event.index] is String:
			set_pad(event.position)
		get_viewport().set_input_as_handled()

func hit(p: Vector2) -> Variant:
	if style() == "float":
		# one thumb steers; the buttons on the right come first
		if float_zone().has_point(p) and not "pad" in touches.values():
			return "pad"
	elif p.distance_to(pad_center) <= pad_radius * 1.25:
		return "pad"
	if p.distance_to(a_center) <= button_radius * 1.2:
		return A
	if p.distance_to(b_center) <= button_radius * 1.2:
		return B
	return null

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
		set_pad_dirs(sticky_directions(d, ROUND_DEAD_ZONE))
		return
	if d.length() < pad_radius * 0.25:
		set_pad_dirs([])
		return
	set_pad_dirs(directions(d))

# The direction of a stick or the round pad, with some give at the borders: a thumb resting on
# one must not make the direction flicker between its two sides.
func sticky_directions(d: Vector2, dead: float) -> Array:
	if d.length() < pad_radius * dead * (1.0 if pad_dir.is_empty() else LET_GO):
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
	# a button a real gamepad also holds stays down
	if down or not mirror.has(button):
		core.set_pad(button, down)
	queue_redraw()

func release_all() -> void:
	for b in held.keys():
		if not mirror.has(b):
			core.set_pad(b, false)
	held.clear()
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
	var font := get_theme_default_font()
	for item in [[a_center, A, "A"], [b_center, B, "B"]]:
		var c: Vector2 = item[0]
		var down: bool = is_down(item[1])
		var r := button_radius
		draw_circle(c + Vector2(0, depth * 1.6), r * 1.02, Color(0, 0, 0, 0.30))
		draw_circle(c + Vector2(0, depth), r, Color(UI.KEY_LIP, 0.72))
		var face := c + (Vector2(0, depth * 0.8) if down else Vector2.ZERO)
		draw_circle(face, r, Color(UI.ACCENT, 0.70) if down else Color(UI.KEY_TOP, 0.62))
		draw_arc(face, r - 1.5, PI * 1.15, PI * 1.85, 32, Color(1, 1, 1, 0.22), 2.0, true)
		draw_arc(face, r, 0, TAU, 48, Color(1, 1, 1, 0.10), 1.0, true)
		var fs := int(r * 0.6)
		var w := font.get_string_size(item[2], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var ink := UI.ON_ACCENT if down else Color(1, 1, 1, 0.70)
		draw_string(font, face + Vector2(-w / 2.0, fs * 0.35), item[2], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)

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

# a round key of eight equal parts; the one pressed sinks and lights up
func draw_round(depth: float) -> void:
	var c := pad_center
	var r := pad_radius * 0.98
	var hub := pad_radius * ROUND_DEAD_ZONE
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
	draw_circle(c, hub, Color(UI.KEY_LIP, 0.9))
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
