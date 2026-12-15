class_name PageStack
extends VBoxContainer
# Page stack with back navigation (project rule): drilling in pushes a page,
# back pops it and restores its scroll position. A page is
#   {"title": String, "build": Callable(body: VBoxContainer), "related": [[text, Callable], ...]}
# Related menus sit in one row at the bottom of the page (no dropdowns).

signal emptied   # back on the first page

var stack: Array = []
var header: HBoxContainer
var back_button: Button
var title_label: Label
var scroll: ScrollContainer
var body: VBoxContainer
var related_row: HFlowContainer
var allow_back_on_root := false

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
	back_button.add_theme_stylebox_override("hover", UI.box(UI.SURFACE2, 10))
	back_button.add_theme_stylebox_override("pressed", UI.box(UI.PRESS, 10))
	back_button.pressed.connect(back)
	header.add_child(back_button)
	title_label = UI.title("")
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(title_label)
	add_child(header)

	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)

	related_row = HFlowContainer.new()
	related_row.add_theme_constant_override("h_separation", 8)
	related_row.add_theme_constant_override("v_separation", 8)
	add_child(related_row)

func header_extra(c: Control) -> void:
	header.add_child(c)

func reset(page: Dictionary) -> void:
	stack.clear()
	push(page)

func push(page: Dictionary) -> void:
	if not stack.is_empty():
		stack.back()["scroll"] = scroll.scroll_vertical
	stack.append(page.duplicate())
	_show(0)

func back() -> void:
	if stack.size() <= 1:
		emptied.emit()
		return
	stack.pop_back()
	_show(stack.back().get("scroll", 0))

func refresh() -> void:
	if not stack.is_empty():
		_show(scroll.scroll_vertical)

func depth() -> int:
	return stack.size()

func _show(scroll_to: int) -> void:
	var page: Dictionary = stack.back()
	title_label.text = page.get("title", "")
	back_button.visible = stack.size() > 1 or allow_back_on_root
	for c in body.get_children():
		c.queue_free()
	for c in related_row.get_children():
		c.queue_free()
	page.build.call(body)
	var related: Array = page.get("related", [])
	related_row.visible = not related.is_empty()
	if not related.is_empty():
		var cap := UI.caption("관련")
		cap.autowrap_mode = TextServer.AUTOWRAP_OFF
		cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		related_row.add_child(cap)
		for r in related:
			var b := UI.chip(r[0], false, r[1])
			related_row.add_child(b)
	await get_tree().process_frame
	scroll.scroll_vertical = scroll_to
