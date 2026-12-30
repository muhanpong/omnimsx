class_name ConsoleBody
extends Control
# Portrait play screen as a handheld console (Arthur 12-16: themes 1+2+3):
# the picture sits in a bezel at the top (game.gd), and this body below it
# holds the home-computer keys F1-F5 and two fold-out panels:
#   빠른 메뉴: save, load, reset, disk, screen, full menu, without pausing
#              into the menu sheet (the clamshell's lower screen)
#   키보드:    an MSX keyboard (sticky SHIFT/CTRL/GRAPH)
# Only one panel is open at a time; which one stays open is remembered.
# The D-pad and A/B (TouchPad) stay at the bottom, below the panels.

var gv            # the running game (game.gd)
var top_y := 0.0  # where the body starts (under the bezel)
var bottom_y := 0.0  # where the touch controls start
var left := 18.0     # the sides: the whole width, or the room between the pad and the buttons
var right := 18.0
var strip: VBoxContainer
var panel: PanelContainer
var toggles: HBoxContainer
var picks: HBoxContainer    # one key per disk, in the place of the toggles (DiskChange)
var crowded := false        # all four of them
var menu_toggle: Button
var keys_toggle: Button
var sticky := {}  # modifier keycode -> Button, held until the next key
var keys := []    # [Button, keycode, text] of the keys that can be dragged (Flick)
var flick := Flick.new()
var flick_key: Button   # the key under the finger, or null
var flick_code := 0
var pointer := Vector2.ZERO   # from the events: the viewport's own is late with touches

const KEY_ROWS := [
	[["ESC", KEY_ESCAPE], ["1", KEY_1], ["2", KEY_2], ["3", KEY_3], ["4", KEY_4], ["5", KEY_5], ["6", KEY_6], ["7", KEY_7], ["8", KEY_8], ["9", KEY_9], ["0", KEY_0], ["BS", KEY_BACKSPACE]],
	[["TAB", KEY_TAB], ["Q", KEY_Q], ["W", KEY_W], ["E", KEY_E], ["R", KEY_R], ["T", KEY_T], ["Y", KEY_Y], ["U", KEY_U], ["I", KEY_I], ["O", KEY_O], ["P", KEY_P], ["-", KEY_MINUS]],
	[["CTRL", KEY_CTRL], ["A", KEY_A], ["S", KEY_S], ["D", KEY_D], ["F", KEY_F], ["G", KEY_G], ["H", KEY_H], ["J", KEY_J], ["K", KEY_K], ["L", KEY_L], [";", KEY_SEMICOLON], ["RET", KEY_ENTER]],
	[["SHIFT", KEY_SHIFT], ["Z", KEY_Z], ["X", KEY_X], ["C", KEY_C], ["V", KEY_V], ["B", KEY_B], ["N", KEY_N], ["M", KEY_M], [",", KEY_COMMA], [".", KEY_PERIOD], ["/", KEY_SLASH], ["DEL", KEY_DELETE]],
	[["GRAPH", KEY_ALT], ["HOME", KEY_HOME], ["INS", KEY_INSERT], ["SPACE", KEY_SPACE], ["←", KEY_LEFT], ["↑", KEY_UP], ["↓", KEY_DOWN], ["→", KEY_RIGHT]],
]
const KEY_H := 38.0
const KEY_H_MOST := 56.0   # with room to spare (a tablet)
const KEY_H_LEAST := 28.0
const MODIFIERS := [KEY_SHIFT, KEY_CTRL, KEY_ALT]

func _init(game_view) -> void:
	gv = game_view
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	strip = VBoxContainer.new()
	strip.add_theme_constant_override("separation", 10)
	add_child(strip)
	# F1-F5: function keys sit on the body like a home computer's
	var fkeys := HBoxContainer.new()
	fkeys.add_theme_constant_override("separation", 8)
	for i in 5:
		fkeys.add_child(key_button("F%d" % (i + 1), KEY_F1 + i, true))
	strip.add_child(fkeys)
	toggles = HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 8)
	menu_toggle = toggle_button("more", "빠른 메뉴", "menu")
	keys_toggle = toggle_button("keyboard", "키보드", "keys")
	toggles.add_child(menu_toggle)
	toggles.add_child(keys_toggle)
	var disk_key := toggle_look("floppy", "디스크")
	toggles.add_child(disk_key)
	var stop_key := toggle_look("stop", "")
	stop_key.visible = false
	toggles.add_child(stop_key)
	strip.add_child(toggles)
	picks = HBoxContainer.new()
	picks.add_theme_constant_override("separation", 8)
	picks.visible = false
	strip.add_child(picks)
	gv.disks.attach(disk_key, false)
	gv.recording.attach(stop_key)
	panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UI.screen_box(14, 10))
	add_child(panel)
	show_panel(Omni.settings.get("portrait_panel", ""))
	gv.controls.changed.connect(mark_keys)
	gv.disks.update()

# more than two keys in the row: the disk's and the recording's keep their
# picture, the others their words
func fit_toggles() -> void:
	var there := toggles.get_children().filter(func(b): return b.visible).size()
	menu_toggle.icon = null if there > 2 else UI.tex("more")
	keys_toggle.icon = null if there > 2 else UI.tex("keyboard")
	if there > 3 != crowded:
		crowded = there > 3
		for b: Button in toggles.get_children():
			UI.keycap(b, UI.KEY_TOP, 12, UI.KEY_LIP, 6 if crowded else 12)
			b.add_theme_font_size_override("font_size", 14 if crowded or b == gv.recording.key else 16)
		if gv.recording.key != null:
			gv.recording.key.custom_minimum_size.x = 74 if crowded else 86   # a phone 320 wide
		gv.disks.update.call_deferred()   # its words are shorter then

func place(top: float, bottom: float) -> void:
	top_y = top
	bottom_y = bottom
	strip.position = Vector2(left, top + 12)
	strip.size = Vector2(size.x - left - right, 0)
	strip.reset_size()
	strip.size.x = size.x - left - right
	layout_panel()

func layout_panel() -> void:
	var y := strip.position.y + strip.get_combined_minimum_size().y + 10
	if Omni.settings.get("portrait_panel", "") == "keys" and panel.get_child_count() > 0:
		# on a short phone the keys are as high as there is room for
		var rows := panel.get_child(0).get_children()
		var room := bottom_y - y - 8 - panel.get_theme_stylebox("panel").get_minimum_size().y - 6 * (rows.size() - 1)
		for row in rows:
			for b: Control in row.get_children():
				b.custom_minimum_size.y = clampf(floorf(room / rows.size()), KEY_H_LEAST, KEY_H_MOST if size.x >= 600 else KEY_H)
	panel.position = Vector2(left, y)
	# no higher than what is in it
	panel.size = Vector2(size.x - left - right, minf(maxf(0.0, bottom_y - y - 8), panel.get_combined_minimum_size().y))

func covers(p: Vector2) -> bool:
	return strip.get_global_rect().has_point(p) or (panel.visible and panel.get_global_rect().has_point(p))

func toggle_button(icon_name: String, text: String, which: String) -> Button:
	var b := toggle_look(icon_name, text)
	b.toggle_mode = true
	b.pressed.connect(func(): show_panel("" if Omni.settings.get("portrait_panel", "") == which else which))
	return b

func toggle_look(icon_name: String, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.icon = UI.tex(icon_name)
	b.add_theme_constant_override("icon_max_width", 20)
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, UI.HIT)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.keycap(b, UI.KEY_TOP, 12)
	# open: the key stays down and its words turn amber
	b.add_theme_color_override("font_pressed_color", UI.ACCENT)
	b.add_theme_color_override("font_hover_pressed_color", UI.ACCENT)
	b.add_theme_color_override("icon_pressed_color", UI.ACCENT)
	b.add_theme_color_override("icon_hover_pressed_color", UI.ACCENT)
	return b

func key_button(text: String, code: int, wide := false) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40 if wide else KEY_H)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 13 if text.length() <= 2 else 10)
	if text.length() >= 4 and text != "SPACE":
		b.size_flags_stretch_ratio = 1.6
	UI.keycap(b, UI.KEY_TOP, 6, UI.KEY_LIP, 2, 3)
	for st in ["normal", "hover", "pressed", "hover_pressed"]:   # room for low keys (KEY_H_LEAST)
		var s: StyleBox = b.get_theme_stylebox(st)
		s.content_margin_top -= 5
		s.content_margin_bottom -= 5
	if code in MODIFIERS:
		b.toggle_mode = true
		b.toggled.connect(func(on: bool):
			if on:
				gv.jog.take_over()
			gv.controls.hold("s:%d" % code, on)
			if on:
				sticky[code] = b
			else:
				sticky.erase(code))
	else:
		b.button_down.connect(func():
			flick_key = b
			flick_code = code
			flick.begin(b, pointer, gv.touch != null and not gv.touch.pad_dir.is_empty())
			gv.jog.take_over()
			gv.controls.hold("s:%d" % code, true))
		b.button_up.connect(func():
			gv.controls.hold("s:%d" % code, false)
			release_sticky()
			if flick_key == b:
				end_flick())
		keys.append([b, code, text])
		mark_key(b, code, text)
	return b

# what a key presses now, if it is not its own, and its turbo
func mark_key(b: Button, code: int, text: String) -> void:
	var src := "s:%d" % code
	b.text = gv.controls.target_name(gv.controls.target(src)) if gv.controls.assigned(src) else text
	var turbo: int = gv.controls.turbo_of(src)
	if turbo > 0:
		b.text += "\n" + Controls.RATE_NAMES[turbo]
	b.add_theme_font_size_override("font_size", 9 if turbo > 0 else (13 if b.text.length() <= 2 else 10))
	b.add_theme_constant_override("line_spacing", -4)
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		if turbo > 0:
			b.add_theme_color_override(c, UI.ACCENT)
		else:
			b.remove_theme_color_override(c)

func mark_keys() -> void:
	keys = keys.filter(func(k): return is_instance_valid(k[0]) and not k[0].is_queued_for_deletion())
	for k in keys:
		mark_key(k[0], k[1], k[2])

func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		pointer = event.position
	if flick_key == null or not event is InputEventMouseMotion:
		return
	if not is_instance_valid(flick_key):
		flick_key = null
		return
	var src := "s:%d" % flick_code
	if flick.move(event.position, gv.controls.turbo_of(src) > 0):
		gv.controls.hold(src, false)
	if flick.way != "":
		gv.show_flick(src, flick, flick_key.get_global_rect().get_center(), event.position)

func end_flick() -> void:
	var b := flick_key
	flick_key = null
	var dragged := flick.way != ""
	var steps := flick.steps
	var got := flick.end(b, pointer)
	if dragged:
		gv.flicked("s:%d" % flick_code, got, steps, b.get_global_rect().get_center())

func release_sticky() -> void:
	for code in sticky.keys():
		var b: Button = sticky[code]
		sticky.erase(code)
		b.set_pressed_no_signal(false)
		gv.controls.hold("s:%d" % code, false)

func show_panel(which: String) -> void:
	Omni.settings.portrait_panel = which
	Omni.save_settings()
	menu_toggle.set_pressed_no_signal(which == "menu")
	keys_toggle.set_pressed_no_signal(which == "keys")
	release_sticky()
	for c in panel.get_children():
		panel.remove_child(c)   # out of its size at once
		c.queue_free()
	panel.visible = which != ""
	if which == "menu":
		panel.add_child(quick_menu())
	elif which == "keys":
		panel.add_child(keyboard())
	if is_inside_tree():
		layout_panel()
		gv.handheld.call_deferred()   # the jog shuttle may have to make room

# would the keys, and the open keyboard, have room if the body started at this
# height? (a Mega Drive pad reaches higher than A and B)
func fits(top: float, bottom: float, key := KEY_H) -> bool:
	var y := top + 12 + strip.get_combined_minimum_size().y
	if Omni.settings.get("portrait_panel", "") == "":
		return y <= bottom
	y += 10
	return bottom - y - 8 >= panel_height(key)

# of the open panel, its keys as high as they like to be
func panel_height(key := KEY_H) -> float:
	var h := panel.get_combined_minimum_size().y
	if Omni.settings.get("portrait_panel", "") == "keys" and panel.get_child_count() > 0:
		var rows := panel.get_child(0).get_children()
		key = maxf(key, (rows[0].get_child(0) as Control).get_minimum_size().y)   # what is written on it
		h = panel.get_theme_stylebox("panel").get_minimum_size().y + rows.size() * key + (rows.size() - 1) * 6
	return h

func quick_menu() -> Control:
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	var items := [
		["bookmark-save", "빠른 저장", func():
			var r: Dictionary = gv.save_quick()
			gv.show_toast("저장했습니다" if r.ok else "저장 실패")],
		["bookmark-load", "불러오기", func():
			gv.load_quick("저장된 상태가 없습니다")],
		["reset", "리셋", func():
			gv.do_reset()
			gv.show_toast("리셋했습니다")],
		["floppy", "디스크", func():
			gv.set_paused(true)
			gv.pages.push(gv.media_page())],
		["monitor", "화면", func():
			gv.set_paused(true)
			gv.pages.push(gv.screen_page())],
		["panel", "전체 메뉴", func(): gv.set_paused(true)],
	]
	for it in items:
		var b := UI.tile(it[0], it[1], false, it[2])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 64)
		grid.add_child(b)
	return grid

func keyboard() -> Control:
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	for row in KEY_ROWS:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 4)
		for k in row:
			var b := key_button(k[0], k[1])
			if k[0] == "SPACE":
				b.size_flags_stretch_ratio = 3.0
			h.add_child(b)
		rows.add_child(h)
	return rows
