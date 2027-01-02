class_name PageStack
extends VBoxContainer
# Page stack with back navigation (project rule): drilling in pushes a page,
# back pops it and restores its scroll position. A page is
#   {"title": String or Callable that returns it,
#    "full_title": the same, shown in its place when the title does not fit,
#    "build": Callable(body: VBoxContainer),
#    "related": [[text, Callable] or [text, Callable, now] or null, ...]}
# Related menus sit in one row at the bottom of the page (no dropdowns);
# "now" is the target's current value, shown on the chip so the user sees
# it without going there; null entries (condition not met) are left out.
# A long list of names gets its letters in front (AzIndex).
# A result line under the header says what just happened and offers the
# next step ("켰습니다 · 리셋해야 알아봅니다 [지금 리셋] [VDP 출력 ›]"); it
# stays until the next page change or result.

signal emptied   # back on the first page
signal shown     # another page, or this one built again

var stack: Array = []
var header: HBoxContainer
var back_button: Button
var title_label: Marquee   # a long title flows by
var scroll: ScrollContainer
var body: VBoxContainer
var index: AzIndex
var related_row: HFlowContainer
var result_row: HFlowContainer
var allow_back_on_root := false
var pad_hint: Label   # gamepad buttons, while one is in use (PadNav)

func _init() -> void:
	add_theme_constant_override("separation", 12)
	header = HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	back_button = Button.new()
	back_button.icon = UI.tex("back")
	back_button.expand_icon = false
	back_button.focus_mode = Control.FOCUS_NONE
	back_button.custom_minimum_size = Vector2(UI.HIT, UI.HIT)
	back_button.add_theme_constant_override("icon_max_width", 24)
	back_button.add_theme_stylebox_override("normal", UI.box(Color.TRANSPARENT, 10))
	back_button.add_theme_stylebox_override("hover", UI.key(UI.KEY_HOVER, 999, UI.KEY_LIP, 12, 3))
	back_button.add_theme_stylebox_override("pressed", UI.key(UI.PRESS, 999, UI.KEY_LIP, 12, 3, true))
	back_button.pressed.connect(back)
	header.add_child(back_button)
	title_label = Marquee.new(UI.title(""))
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_label)
	add_child(header)

	result_row = HFlowContainer.new()
	result_row.add_theme_constant_override("h_separation", 8)
	result_row.add_theme_constant_override("v_separation", 8)
	result_row.visible = false
	add_child(result_row)

	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# touch scrolling is ours (below); Godot's own fling ran far and could
	# not be stopped by a touch
	scroll.scroll_deadzone = 1000000
	# the list sits in a recessed screen, like the console's display
	scroll.add_theme_stylebox_override("panel", UI.screen_box())
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	index = AzIndex.new(self)
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 4)
	row.add_child(index)
	row.add_child(scroll)
	add_child(row)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)

	related_row = HFlowContainer.new()
	related_row.add_theme_constant_override("h_separation", 8)
	related_row.add_theme_constant_override("v_separation", 8)
	add_child(related_row)

	pad_hint = UI.label("", 12, UI.MUTE)
	pad_hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	pad_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	pad_hint.visible = false
	add_child(pad_hint)
	resized.connect(fit_result)

# not on a short screen (phone held sideways): the list needs the line
func show_pad_hint(text: String) -> void:
	pad_hint.text = text
	pad_hint.visible = text != "" and get_viewport_rect().size.y >= 600

# --- touch scrolling --------------------------------------------------------
# Like a phone list: the list follows the finger once it moved more than a
# few dp (before that it is a tap), lifting with speed flings it with
# friction, and a touch stops a fling. A row pressed when a drag starts is
# let go without firing.

const DRAG_START := 10.0       # dp before a touch becomes a drag
# Arthur 12-17: lists should glide on (the first values stopped too soon):
# a fling now runs speed/FRICTION dp, and a finger that slows or pauses for
# a moment before lifting still flings
const FRICTION := 1.8          # fling speed falls by e every 1/FRICTION s
const MAX_SPEED := 6000.0      # dp/s
const REST := 0.15             # s without movement before lifting = no fling
var touch_index := -1
var touch_start := Vector2.ZERO
var dragging := false
var drag_origin_scroll := 0.0
var samples: Array = []        # [time_s, y]
var fling := 0.0               # dp/s, + = content moves up
var fling_pos := 0.0

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or Hold.active:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if touch_index == -1 and scroll.get_global_rect().has_point(event.position) and not on_slider(event.position):
				touch_index = event.index
				touch_start = event.position
				dragging = false
				fling = 0.0
				drag_origin_scroll = scroll.scroll_vertical
				samples = [[Time.get_ticks_usec() / 1e6, event.position.y]]
		elif event.index == touch_index:
			touch_index = -1
			if dragging:
				dragging = false
				fling = clamp(release_speed(), -MAX_SPEED, MAX_SPEED)
				fling_pos = scroll.scroll_vertical
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and event.index == touch_index:
		if not dragging and event.position.distance_to(touch_start) > DRAG_START:
			dragging = true
			cancel_press()
			touch_start = event.position
			drag_origin_scroll = scroll.scroll_vertical
		if dragging:
			scroll.scroll_vertical = int(drag_origin_scroll - (event.position.y - touch_start.y))
			var now := Time.get_ticks_usec() / 1e6
			samples.append([now, event.position.y])
			while samples.size() > 2 and now - samples[0][0] > 0.12:
				samples.pop_front()
			get_viewport().set_input_as_handled()

# a slider, or the grip of a row, keeps the finger that starts on it
func on_slider(at: Vector2) -> bool:
	for s in body.find_children("*", "Slider", true, false):
		if s.is_visible_in_tree() and s.get_global_rect().has_point(at):
			return true
	return SlotDrag.on_grip(get_tree(), at)

# speed over the last 0.12 s of the drag (dp/s, + = finger moved up)
func release_speed() -> float:
	if samples.size() < 2:
		return 0.0
	var a: Array = samples[0]
	var b: Array = samples[-1]
	var dt: float = b[0] - a[0]
	if Time.get_ticks_usec() / 1e6 - b[0] > REST or dt <= 0.0:
		return 0.0   # the finger rested before lifting
	return (a[1] - b[1]) / dt

# The row under the finger got a (mouse) press; a release far outside lets
# it go without firing.
func cancel_press() -> void:
	# first move the pointer out, so the button no longer counts the press
	# as inside, then let go
	var away := InputEventMouseMotion.new()
	away.position = Vector2(-10000, -10000)
	away.global_position = away.position
	away.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(away)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = Vector2(-10000, -10000)
	up.global_position = up.position
	get_viewport().push_input(up)

func _process(delta: float) -> void:
	if fling == 0.0:
		return
	fling_pos += fling * delta
	var before := scroll.scroll_vertical
	scroll.scroll_vertical = int(fling_pos)
	fling *= exp(-FRICTION * delta)
	if abs(fling) < 12.0 or (scroll.scroll_vertical == before and abs(fling * delta) >= 1.0):
		fling = 0.0   # slow enough, or at an end

# what just happened, and the next steps as chips
func result(text: String, actions: Array = []) -> void:
	for c in result_row.get_children():
		c.queue_free()
	result_row.visible = text != ""
	if text == "":
		return
	var l := UI.label(text, 14, UI.FG2)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	result_row.add_child(l)
	fit_result()
	for a in actions:
		if a == null:
			continue
		result_row.add_child(UI.chip(a[0], false, a[1]))

# on one line, or on more when it is wider than the page
func fit_result() -> void:
	var l: Label = null
	for c in result_row.get_children():
		if c is Label and not c.is_queued_for_deletion():
			l = c
	if l == null:
		return
	var words := l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x + 2.0
	# the page itself may still be as wide as before the phone was turned
	var room := minf(size.x, get_viewport_rect().size.x - 32.0)
	l.custom_minimum_size.x = ceilf(minf(words, maxf(room, UI.CHIP_MOST)))

func _ready() -> void:
	get_viewport().size_changed.connect(fit_result)

func header_extra(c: Control) -> void:
	header.add_child(c)

func reset(page: Dictionary) -> void:
	stack.clear()
	push(page)

func push(page: Dictionary) -> void:
	if not stack.is_empty():
		stack.back()["scroll"] = scroll.scroll_vertical
	stack.append(page.duplicate())
	result("")
	_show(0)

func back() -> void:
	if stack.size() <= 1:
		emptied.emit()
		return
	stack.pop_back()
	result("")
	_show(stack.back().get("scroll", 0))

func refresh() -> void:
	if not stack.is_empty():
		_show(scroll.scroll_vertical)

func depth() -> int:
	return stack.size()

# how high all of it is without scrolling
func full_height() -> float:
	var gap := float(get_theme_constant("separation"))
	var h := scroll.get_theme_stylebox("panel").get_minimum_size().y + body.get_combined_minimum_size().y
	for c: Control in [header, result_row, related_row, pad_hint]:
		if c.visible:
			h += c.get_combined_minimum_size().y + gap
	return h

static func text_of(t) -> String:
	return t.call() if t is Callable else t

# ms from asking for a page to its picture being handed to the screen, of the
# last pages: what "the menu is slow" means on a computer we cannot see
static var took: Array = []

func measure() -> void:
	var from := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	await get_tree().process_frame   # after the picture went to the screen
	took.append((Time.get_ticks_usec() - from) / 1000.0)
	if took.size() > 50:
		took.pop_front()

static func took_text() -> String:
	if took.is_empty():
		return "-"
	var s := took.duplicate()
	s.sort()
	return "보통 %d ms, 가장 오래 %d ms (최근 %d번)" % [s[s.size() / 2], s[-1], s.size()]

func _show(scroll_to: int) -> void:
	if is_visible_in_tree():
		measure()
	fling = 0.0
	var page: Dictionary = stack.back()
	title_label.text = text_of(page.get("title", ""))
	title_label.full_text = text_of(page.get("full_title", ""))
	back_button.visible = stack.size() > 1 or allow_back_on_root
	for c in body.get_children():
		c.queue_free()
	for c in related_row.get_children():
		c.queue_free()
	body.set_meta("listed", false)
	page.build.call(body)
	index.read(body)
	var rel = page.get("related", [])
	if rel is Callable:   # worked out at each show, so values stay current
		rel = rel.call()
	var related: Array = rel.filter(func(r): return r != null)
	related_row.visible = not related.is_empty()
	if not related.is_empty():
		var cap := UI.caption("관련")
		cap.autowrap_mode = TextServer.AUTOWRAP_OFF
		cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		related_row.add_child(cap)
		for r in related:
			var text: String = r[0]
			if r.size() > 2 and str(r[2]) != "":
				text += " · " + str(r[2])
			var b := UI.chip(text, false, r[1])
			related_row.add_child(b)
	shown.emit()
	await get_tree().process_frame
	scroll.scroll_vertical = scroll_to
