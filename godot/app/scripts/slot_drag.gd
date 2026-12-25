class_name SlotDrag
extends Node
# A row that can be picked up and put onto another one: what is in the two
# slots changes places. The dots at the row's left are the grip; with a
# mouse the whole row is one. A finger beside the grip scrolls the list, as
# everywhere. While a row is held up its place is dim, and the row it would
# change with is outlined in white. Let go anywhere else, or Esc: nothing.

const GROUP := "slot_drag"
const START := 8.0      # dp the pointer moves before the row comes along

static var active := false   # a row is held up

var row: Button
var slot: String
var held: String        # the name of what is in it; an empty slot ("") only takes
var swap: Callable      # (from slot, to slot)
var grip: Control
var armed := false
var on_dots := false
var lifting := false
var from := Vector2.ZERO
var layer: CanvasLayer  # the row in the air
var ghost: Control
var target: SlotDrag

static func attach(b: Button, slot_id: String, content: String, cb: Callable) -> void:
	var d := SlotDrag.new()
	d.row = b
	d.slot = slot_id
	d.held = content
	d.swap = cb
	if content != "":
		d.grip = UI.icon("grip", 22, UI.MUTE)
		d.grip.custom_minimum_size.x = 30
		var line := b.get_children().filter(func(c): return c is HBoxContainer)[0] as HBoxContainer
		line.offset_left = 8
		line.add_child(d.grip)
		line.move_child(d.grip, 0)
	b.add_child(d)
	d.add_to_group(GROUP)

static func on_grip(tree: SceneTree, at: Vector2) -> bool:
	return tree.get_nodes_in_group(GROUP).any(func(d): return d.grip_rect().has_point(at))

# the left end of the row, as high as the row: a finger needs that much
func grip_rect() -> Rect2:
	if grip == null or not row.is_visible_in_tree():
		return Rect2()
	return Rect2(row.global_position, Vector2(UI.HIT, row.size.y))

func _input(event: InputEvent) -> void:
	if ghost == null:
		watch(event)
		return
	if lifting:
		return   # lift() letting go of the row's press
	if event is InputEventMouseMotion:
		move(event.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		var onto := target
		drop()
		get_viewport().set_input_as_handled()
		if onto != null:
			swap.call_deferred(slot, onto.slot)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		drop()
		get_viewport().set_input_as_handled()

# a press that may become a drag; until then it is the row's own
func watch(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		armed = false
		if not event.pressed or held == "" or active or not row.is_visible_in_tree():
			return
		on_dots = grip_rect().has_point(event.position)
		var finger: bool = event.device == InputEvent.DEVICE_ID_EMULATION
		armed = (on_dots or not finger) and row.get_global_rect().has_point(event.position) and view().has_point(event.position)
		from = event.position
	elif armed and Hold.active:
		armed = false   # held still for a moment: its keys are out
	elif armed and event is InputEventMouseMotion and event.position.distance_to(from) > START:
		armed = false
		lift()
		move(event.position)
		get_viewport().set_input_as_handled()

# the part of the list that is on screen
func view() -> Rect2:
	var c := row.get_parent()
	while c != null and not c is ScrollContainer:
		c = c.get_parent()
	return (c as Control).get_global_rect() if c != null else row.get_global_rect()

func lift() -> void:
	active = true
	Input.vibrate_handheld(20)
	layer = CanvasLayer.new()
	layer.layer = 100
	get_tree().root.add_child(layer)
	# what is in the slot, small: the row it goes to stays in sight
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UI.key(UI.SURFACE2, 12, UI.CHIP_LIP, 14, 3))
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name := UI.label(held, 15, UI.FG)
	name.autowrap_mode = TextServer.AUTOWRAP_OFF
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.custom_minimum_size.x = minf(name.get_theme_font("font").get_string_size(held, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x + 2.0, 280.0)
	card.add_child(name)
	ghost = card
	layer.add_child(ghost)
	row.modulate.a = 0.35
	# the row must not also open when the pointer lets go
	var away := InputEventMouseMotion.new()
	away.position = Vector2(-10000, -10000)
	away.global_position = away.position
	away.button_mask = MOUSE_BUTTON_MASK_LEFT
	lifting = true
	get_viewport().push_input(away)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.position = away.position
	up.global_position = away.position
	get_viewport().push_input(up)
	lifting = false

func move(at: Vector2) -> void:
	# above the finger, inside the screen
	var s := ghost.get_combined_minimum_size()
	ghost.position = (at + Vector2(-20.0, -s.y - 14.0)).clamp(Vector2(8, 8), get_viewport().get_visible_rect().size - s - Vector2(8, 8))
	var onto: SlotDrag = null
	for d: SlotDrag in get_tree().get_nodes_in_group(GROUP):
		if d != self and d.row.is_visible_in_tree() and Media.slot(d.slot)[2] == Media.slot(slot)[2] and d.row.get_global_rect().has_point(at):
			onto = d
	if onto == target:
		return
	if target != null:
		target.outline(false)
	target = onto
	if target != null:
		target.outline(true)
		Input.vibrate_handheld(10)

func outline(on: bool) -> void:
	var old := row.get_node_or_null("outline")
	if old != null:
		old.free()
	if not on:
		return
	var p := Panel.new()
	p.name = "outline"
	var s := UI.box(Color(UI.FG, 0.08), 12, UI.FG)
	s.set_border_width_all(2)
	p.add_theme_stylebox_override("panel", s)
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(p)

func drop() -> void:
	active = false
	if target != null:
		target.outline(false)
	target = null
	if layer != null:
		layer.queue_free()
	layer = null
	ghost = null
	row.modulate.a = 1.0

# the page was closed meanwhile
func _exit_tree() -> void:
	if ghost != null:
		active = false
		layer.queue_free()
		ghost = null
