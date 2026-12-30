class_name Hold
extends Node
# Press, hold, slide, release (Arthur, Tauri era): holding a button for a
# moment shows a short row of related buttons right beside it (not under
# the finger); sliding onto one and lifting runs it, lifting anywhere else
# cancels. A plain tap still does what the button does. No dropdown, no
# window: the row is gone as soon as the finger lifts.
#
# With a mouse the right button shows the row at once: slide and let go as
# above, or just click it, then click a key of the row. A click anywhere
# else, or Esc, puts the row away.
#
#   Hold.attach(button, func(): return [["이어 하기", cb], ["처음부터", cb2]])

const DELAY := 0.35            # s before the row shows
const SLOP := 12.0             # dp the finger may move before it is no hold

static var active := false     # a row is open (PageStack stops scrolling)

var button: BaseButton
var items: Callable
var timer := 0.0
var waiting := false
var press_pos := Vector2.ZERO
var layer: CanvasLayer
var bar: Control               # the buttons, on as many lines as they need
var chosen := -1
var ignore_synthetic := false
var clicked := false           # shown by the right button: stays for a click

static var shown: Hold = null  # whose row that is

static func attach(b: BaseButton, item_list: Callable) -> void:
	var h := Hold.new()
	h.button = b
	h.items = item_list
	b.add_child(h)
	b.button_down.connect(h._on_down)
	b.gui_input.connect(h._on_gui)

func _on_gui(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT and not button.disabled and not active:
		waiting = false
		press_pos = button.get_global_transform() * event.position
		open(true)

func _on_down() -> void:
	waiting = true
	timer = 0.0
	press_pos = get_viewport().get_mouse_position()

func _process(delta: float) -> void:
	if not waiting:
		return
	if not button.is_pressed():
		waiting = false
		return
	timer += delta
	if timer >= DELAY:
		waiting = false
		open()

func _input(event: InputEvent) -> void:
	if waiting and event is InputEventMouseMotion and event.position.distance_to(press_pos) > SLOP:
		waiting = false   # a drag (scrolling), not a hold
	if waiting and event is InputEventMouseButton and not event.pressed:
		waiting = false
	if bar == null:
		return
	if clicked:
		click_input(event)
		return
	if event is InputEventMouseMotion:
		if ignore_synthetic and event.position.x < -5000:
			return
		highlight(event.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and not event.pressed:
		if ignore_synthetic and event.position.x < -5000:
			ignore_synthetic = false
			return
		highlight(event.position)
		var pick := chosen
		var list: Array = bar.get_meta("items")
		close()
		get_viewport().set_input_as_handled()
		if pick >= 0:
			(list[pick][1] as Callable).call_deferred()

# the row the right button brought: everything goes to it until it is gone
func click_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		highlight(event.position)
	elif event is InputEventMouseButton:
		highlight(event.position)
		if event.pressed:
			if chosen < 0:
				close()
		elif chosen >= 0 and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			var cb: Callable = bar.get_meta("items")[chosen][1]
			close()
			cb.call_deferred()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close()
	else:
		return
	get_viewport().set_input_as_handled()

func open(by_click := false) -> void:
	var list: Array = items.call()
	if list.is_empty():
		return
	active = true
	shown = self
	clicked = by_click
	Input.vibrate_handheld(20)
	if not by_click:
		cancel_press()
	show_row(list)

func cancel_press() -> void:
	# the button must not also fire its tap when the finger lifts: move the
	# pointer away and let go (the same trick as the list scrolling)
	ignore_synthetic = true
	var away := InputEventMouseMotion.new()
	away.position = Vector2(-10000, -10000)
	away.global_position = away.position
	away.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(away)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = away.position
	up.global_position = away.position
	get_viewport().push_input(up)

func show_row(list: Array) -> void:
	layer = CanvasLayer.new()
	layer.layer = 100
	get_tree().root.add_child(layer)
	bar = Control.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.set_meta("items", list)
	for it in list:
		var b := Button.new()
		b.text = it[0]
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.custom_minimum_size = Vector2(0, UI.HIT + 8)
		b.add_theme_font_size_override("font_size", 16)
		b.add_theme_stylebox_override("normal", UI.key(UI.SURFACE2, 999, UI.CHIP_LIP, 16, 3))
		bar.add_child(b)
	layer.add_child(bar)
	var vp := get_viewport().get_visible_rect().size
	var size := arrange(vp.x - 16.0)
	# beside the button: above it if there is room, else below; never under
	# the finger
	var r := button.get_global_rect()
	var xform := button.get_viewport().get_canvas_transform()
	var top_left := xform * r.position
	var x: float = clamp(press_pos.x - size.x / 2.0, 8.0, vp.x - size.x - 8.0)
	var y := top_left.y - size.y - 12.0
	var under := (xform * r.end).y + 12.0
	if y < 8.0 and (under + size.y <= vp.y - 8.0 or vp.y - under > top_left.y):
		y = under
	y = maxf(y, 8.0)
	bar.position = Vector2(x, y)
	chosen = -1

# side by side, on the next line where the screen ends
func arrange(room: float) -> Vector2:
	var gap := 8.0
	var lines := [[]]
	var wide := 0.0
	var x := 0.0
	for b: Button in bar.get_children():
		var w := b.get_combined_minimum_size().x
		if w > room:
			b.clip_text = true
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			w = room
		if x > 0.0 and x + w > room:
			lines.append([])
			x = 0.0
		b.size = Vector2(w, b.get_combined_minimum_size().y)
		lines[-1].append(b)
		x += w + gap
		wide = maxf(wide, x - gap)
	var y := 0.0
	for line in lines:
		var length: float = -gap
		for b in line:
			length += b.size.x + gap
		x = floorf((wide - length) / 2.0)
		for b in line:
			b.position = Vector2(x, y)
			x += b.size.x + gap
		y += line[0].size.y + gap
	bar.size = Vector2(wide, y - gap)
	return bar.size

func highlight(pos: Vector2) -> void:
	var i := 0
	var found := -1
	for b in bar.get_children():
		var hit: bool = (b as Control).get_global_rect().grow(6).has_point(pos)
		# the pill under the finger is pushed in and lit (white = selected)
		(b as Button).add_theme_stylebox_override("normal", UI.key(UI.FG, 999, UI.MUTE, 16, 3, true) if hit else UI.key(UI.SURFACE2, 999, UI.CHIP_LIP, 16, 3))
		(b as Button).add_theme_color_override("font_color", UI.BG if hit else UI.FG)
		if hit:
			found = i
		i += 1
	if found != chosen and found >= 0:
		Input.vibrate_handheld(10)
	chosen = found

func close() -> void:
	if shown == self:   # not the row of another button
		active = false
		shown = null
	clicked = false
	if layer != null:
		layer.queue_free()
	layer = null
	bar = null
	chosen = -1

func _exit_tree() -> void:
	close()
