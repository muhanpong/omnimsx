class_name UI
extends RefCounted
# OmniMSX visual tokens (dist/tokens.css, design v1) and small widget
# builders shared by the launcher and the in-game sheet. Rules: one solid
# amber button per region (the main action), rows and chips, no dropdowns,
# no floating windows, touch targets at least 48 px.

const BG := Color("#101217")
const SURFACE := Color("#171A21")
const SURFACE2 := Color("#1F232C")
const PRESS := Color("#262A35")
const LINE := Color("#2A2E3A")
const LINE_STRONG := Color("#3A3F4D")
const FG := Color("#E8EAF0")
const FG2 := Color("#C4C8D4")
const MUTE := Color("#9AA0AE")
const ACCENT := Color("#F2A93B")
const ON_ACCENT := Color("#101217")
const ACCENT_TINT := Color("#2A2416")
const DANGER := Color("#E5604D")
const OK := Color("#8FD18A")
const HIT := 48

static func make_theme() -> Theme:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Noto Sans CJK KR", "Noto Sans KR", "Malgun Gothic", "Apple SD Gothic Neo", "sans-serif"])
	var t := Theme.new()
	t.default_font = font
	t.default_font_size = 16
	t.set_color("font_color", "Label", FG)
	t.set_color("font_color", "Button", FG)
	t.set_color("font_hover_color", "Button", FG)
	t.set_color("font_pressed_color", "Button", FG)
	t.set_color("font_focus_color", "Button", FG)
	t.set_stylebox("normal", "Button", box(SURFACE, 10, LINE))
	t.set_stylebox("hover", "Button", box(SURFACE2, 10, LINE))
	t.set_stylebox("pressed", "Button", box(PRESS, 10, LINE_STRONG))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_stylebox("panel", "PanelContainer", box(SURFACE, 14, LINE))
	var sb := StyleBoxFlat.new()
	sb.bg_color = LINE_STRONG
	sb.set_corner_radius_all(4)
	t.set_stylebox("grabber", "VScrollBar", sb)
	t.set_stylebox("grabber_highlight", "VScrollBar", sb)
	t.set_stylebox("scroll", "VScrollBar", StyleBoxEmpty.new())
	return t

static func box(c: Color, r: int, border := Color.TRANSPARENT, pad := 12) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.set_corner_radius_all(r)
	if border.a > 0:
		s.set_border_width_all(1)
		s.border_color = border
	s.content_margin_left = pad
	s.content_margin_right = pad
	s.content_margin_top = 8
	s.content_margin_bottom = 8
	return s

static func label(text: String, size := 16, color := FG) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l

static func title(text: String) -> Label:
	return label(text, 22, FG)

static func caption(text: String) -> Label:
	return label(text, 14, MUTE)

# the one main action of a region (solid amber)
static func primary(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 56)
	b.add_theme_font_size_override("font_size", 18)
	b.add_theme_stylebox_override("normal", box(ACCENT, 12))
	b.add_theme_stylebox_override("hover", box(ACCENT.lightened(0.08), 12))
	b.add_theme_stylebox_override("pressed", box(ACCENT.darkened(0.1), 12))
	for k in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(k, ON_ACCENT)
	b.pressed.connect(cb)
	return b

static func button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, HIT)
	b.pressed.connect(cb)
	return b

# a full-width row: title, optional sub line, optional value on the right
static func row(main: String, sub := "", value := "", cb := Callable()) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 64 if sub != "" else 52)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_stylebox_override("normal", box(SURFACE, 12, LINE, 16))
	b.add_theme_stylebox_override("hover", box(SURFACE2, 12, LINE, 16))
	b.add_theme_stylebox_override("pressed", box(PRESS, 12, LINE_STRONG, 16))
	b.add_theme_stylebox_override("disabled", box(SURFACE, 12, LINE, 16))
	var h := HBoxContainer.new()
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 16
	h.offset_right = -16
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 2)
	var l := label(main, 16, FG)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(l)
	if sub != "":
		var s := label(sub, 13, MUTE)
		s.autowrap_mode = TextServer.AUTOWRAP_OFF
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(s)
	h.add_child(v)
	if value != "":
		var r := label(value, 14, FG2)
		r.autowrap_mode = TextServer.AUTOWRAP_OFF
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(r)
	if cb.is_valid():
		var arrow := icon("chev", 20, MUTE)
		h.add_child(arrow)
		b.pressed.connect(cb)
	else:
		b.disabled = true
	b.add_child(h)
	return b

# a choice chip; selected = white chip (design v1)
static func chip(text: String, selected: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40)
	if selected:
		b.add_theme_stylebox_override("normal", box(FG, 999))
		b.add_theme_stylebox_override("hover", box(FG, 999))
		b.add_theme_stylebox_override("pressed", box(FG, 999))
		for k in ["font_color", "font_hover_color", "font_pressed_color"]:
			b.add_theme_color_override(k, BG)
	else:
		b.add_theme_stylebox_override("normal", box(SURFACE, 999, LINE))
		b.add_theme_stylebox_override("hover", box(SURFACE2, 999, LINE))
	b.pressed.connect(cb)
	return b

static func chips(items: Array) -> HFlowContainer:
	var f := HFlowContainer.new()
	f.add_theme_constant_override("h_separation", 8)
	f.add_theme_constant_override("v_separation", 8)
	for c in items:
		f.add_child(c)
	return f

static func tex(name: String) -> Texture2D:
	return load("res://icons/%s.svg" % name)

static func icon(name: String, size := 24, color := FG) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex(name)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.custom_minimum_size = Vector2(size, size)
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.modulate = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

# a tile: icon over a label (in-game sheet actions)
static func tile(icon_name: String, text: String, main: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(88, 84)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bg := ACCENT if main else SURFACE
	b.add_theme_stylebox_override("normal", box(bg, 14, Color.TRANSPARENT if main else LINE))
	b.add_theme_stylebox_override("hover", box(bg.lightened(0.06), 14, Color.TRANSPARENT if main else LINE))
	b.add_theme_stylebox_override("pressed", box(bg.darkened(0.1), 14, Color.TRANSPARENT if main else LINE_STRONG))
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := icon(icon_name, 26, ON_ACCENT if main else FG)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	var l := label(text, 15, ON_ACCENT if main else FG)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(l)
	b.add_child(v)
	b.pressed.connect(cb)
	return b

# Where something cannot work as chosen: the reason in its place and chips
# that fix it (no hidden option, no dead end).
static func reason(text: String, fixes: Array) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", box(ACCENT_TINT, 12, LINE_STRONG, 12))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	panel.add_child(v)
	v.add_child(label(text, 15, FG))
	var list := []
	for f in fixes:
		list.append(chip(f[0], false, f[1]))
	v.add_child(chips(list))
	return panel

static func section(text: String) -> Label:
	var l := label(text, 13, MUTE)
	l.add_theme_constant_override("line_spacing", 0)
	return l
