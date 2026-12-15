class_name TouchPad
extends Control
# On-screen MSX joystick for touch screens: a direction pad on the left
# (8 directions from where the thumb is) and triggers A and B on the right.
# Feeds the core's RetroPad port 1, which the core gives the MSX as
# joystick port 1 (A = trigger A, B = trigger B). Quiet: thin outlines,
# filled only while pressed. Multi-touch: each finger is tracked by index.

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
var pad_center := Vector2.ZERO
var pad_radius := 90.0
var a_center := Vector2.ZERO
var b_center := Vector2.ZERO
var button_radius := 46.0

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
				set_pad(event.position)
			else:
				press(what, true)
			get_viewport().set_input_as_handled()
		elif touches.has(event.index):
			var what = touches[event.index]
			touches.erase(event.index)
			if what is String:
				set_pad_dirs([])
			else:
				press(what, false)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and touches.has(event.index):
		if touches[event.index] is String:
			set_pad(event.position)
		get_viewport().set_input_as_handled()

func hit(p: Vector2) -> Variant:
	if p.distance_to(pad_center) <= pad_radius * 1.25:
		return "pad"
	if p.distance_to(a_center) <= button_radius * 1.2:
		return A
	if p.distance_to(b_center) <= button_radius * 1.2:
		return B
	return null

func set_pad(p: Vector2) -> void:
	var d := p - pad_center
	if d.length() < pad_radius * 0.25:
		set_pad_dirs([])
		return
	# 8 directions, 45 degrees each
	var sector := int(round(d.angle() / (PI / 4.0))) % 8
	if sector < 0:
		sector += 8
	var dirs := [[RIGHT], [RIGHT, DOWN], [DOWN], [DOWN, LEFT], [LEFT], [LEFT, UP], [UP], [UP, RIGHT]]
	set_pad_dirs(dirs[sector])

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
		held[button] = true
	else:
		held.erase(button)
	core.set_pad(button, down)
	queue_redraw()

func release_all() -> void:
	for b in held.keys():
		core.set_pad(b, false)
	held.clear()
	pad_dir = []
	touches.clear()
	queue_redraw()

func _draw() -> void:
	var line := Color(1, 1, 1, 0.28)
	var fill := Color(UI.ACCENT, 0.45)
	draw_arc(pad_center, pad_radius, 0, TAU, 64, line, 2.0, true)
	for i in 4:
		var dir := Vector2.RIGHT.rotated(i * PI / 2.0)
		var b: int = [RIGHT, DOWN, LEFT, UP][i]
		var tip := pad_center + dir * pad_radius * 0.82
		var side := dir.orthogonal() * pad_radius * 0.16
		var base := pad_center + dir * pad_radius * 0.55
		var tri := PackedVector2Array([tip, base + side, base - side])
		draw_colored_polygon(tri, fill if held.has(b) else Color(1, 1, 1, 0.22))
	for item in [[a_center, A, "A"], [b_center, B, "B"]]:
		var c: Vector2 = item[0]
		if held.has(item[1]):
			draw_circle(c, button_radius, fill)
		draw_arc(c, button_radius, 0, TAU, 48, line, 2.0, true)
		var font := get_theme_default_font()
		var fs := int(button_radius * 0.6)
		var w := font.get_string_size(item[2], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, c + Vector2(-w / 2.0, fs * 0.35), item[2], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.55))
