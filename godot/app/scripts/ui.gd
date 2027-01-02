class_name UI
extends RefCounted
# OmniMSX visual tokens (dist/tokens.css, design v1) and small widget
# builders shared by the launcher and the in-game sheet. Rules: one solid
# amber button per region (the main action), blue for the way out of a game, rows and chips, no dropdowns,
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
# handheld-console motif (design v2): molded body, recessed screen bezel,
# raised keys with a lit top edge and a dark lip that sinks when pressed
const BODY_HI := Color("#1D212A")      # top of the body, catching the light
const BODY_LO := Color("#0C0E12")      # bottom of the body
const SCREEN := Color("#0B0D11")       # recessed screen glass
const BEZEL := Color(0, 0, 0, 0.75)    # inner shadow of the screen bezel
const RIM := Color(1, 1, 1, 0.07)      # light catching an edge
const KEY_TOP := Color("#1E222B")      # key cap face
const KEY_HOVER := Color("#252A35")
const KEY_LIP := Color("#121419")      # side of a key below its face
const KEY_SHADOW := Color(0, 0, 0, 0.45)
const SHEEN := Color(1, 1, 1, 0.13)    # top highlight of a key cap
# the way out of a game (Arthur 2027-01-02: easy to see, blue)
const LEAVE := Color("#2F6BD0")
const ON_LEAVE := Color("#FFFFFF")
const LEAVE_LIP := Color("#1B3F80")
const ACCENT_LIP := Color("#9C6218")
const CHIP_LIP := Color("#08090C")
const DEPTH := 4                       # key travel, px

static func make_theme() -> Theme:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Noto Sans CJK KR", "Noto Sans KR", "Malgun Gothic", "Apple SD Gothic Neo", "sans-serif"])
	var t := Theme.new()
	t.default_font = font
	t.default_font_size = 16
	# A label is measured once before it knows this theme. With the engine's own
	# font, which has no Hangul, each label then searched the system for one:
	# 1 ms apiece, most of the time a page took to open.
	ThemeDB.get_default_theme().default_font = font
	t.set_color("font_color", "Label", FG)
	t.set_color("font_color", "Button", FG)
	t.set_color("font_hover_color", "Button", FG)
	t.set_color("font_pressed_color", "Button", FG)
	t.set_color("font_focus_color", "Button", FG)
	t.set_stylebox("normal", "Button", key(KEY_TOP, 10, KEY_LIP))
	t.set_stylebox("hover", "Button", key(KEY_HOVER, 10, KEY_LIP))
	t.set_stylebox("pressed", "Button", key(PRESS, 10, KEY_LIP, 12, DEPTH, true))
	t.set_stylebox("disabled", "Button", key(SURFACE, 10, KEY_LIP))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_stylebox("panel", "PanelContainer", screen_box())
	var sb := StyleBoxFlat.new()
	sb.bg_color = LINE_STRONG
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 4
	sb.content_margin_right = 4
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

# A raised key: face colour, a dark lip under it (the key's side) and a
# soft drop shadow. Pressed, the face sinks onto the lip: the lip and the
# shadow shrink and the content moves down by the same travel.
static func key(face: Color, r: int, lip := KEY_LIP, pad := 12, depth := DEPTH, pressed := false) -> StyleBoxFlat:
	var s := box(face, r, Color.TRANSPARENT, pad)
	s.border_color = lip
	s.border_width_bottom = 1 if pressed else depth
	s.shadow_color = KEY_SHADOW
	s.shadow_size = 1 if pressed else 5
	s.shadow_offset = Vector2(0, 1 if pressed else 3)
	var travel := depth - 1 if pressed else 0
	s.expand_margin_top = -travel
	s.content_margin_top = 8 + travel
	s.content_margin_bottom = 8 + (1 if pressed else depth) - travel
	s.anti_aliasing_size = 0.8
	return s

# A recessed screen: dark glass with an inner shadow under the bezel's top
# edge and a faint lit rim below it.
static func screen_box(r := 14, pad := 10, glass := SCREEN) -> StyleBoxFlat:
	var s := box(glass, r, Color.TRANSPARENT, pad)
	s.border_color = BEZEL
	s.border_blend = true
	s.border_width_top = 6
	s.border_width_left = 3
	s.border_width_right = 3
	s.border_width_bottom = 1
	s.shadow_color = RIM
	s.shadow_size = 1
	s.shadow_offset = Vector2(0, 1)
	s.content_margin_top = pad
	s.content_margin_bottom = pad
	return s

# The lit top edge of a key cap: drawn over the button (no input), moved
# down with the face while the key is held.
static func sheen(b: Button, r: int, color := SHEEN) -> void:
	var p := Panel.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color.TRANSPARENT
	s.set_corner_radius_all(r)
	s.border_color = color
	s.border_width_top = 1
	s.border_blend = false
	p.add_theme_stylebox_override("panel", s)
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(p)
	b.button_down.connect(func(): p.offset_top = DEPTH - 1)
	b.button_up.connect(func(): p.offset_top = 0)

# key styles for normal / hover / pressed (and disabled) in one go
static func keycap(b: Button, face: Color, r: int, lip := KEY_LIP, pad := 12, depth := DEPTH) -> void:
	b.add_theme_stylebox_override("normal", key(face, r, lip, pad, depth))
	b.add_theme_stylebox_override("hover", key(face.lightened(0.06), r, lip, pad, depth))
	b.add_theme_stylebox_override("pressed", key(face.darkened(0.08), r, lip, pad, depth, true))
	b.add_theme_stylebox_override("hover_pressed", key(face.darkened(0.08), r, lip, pad, depth, true))

# The molded body behind everything: lit from above, darker at the bottom.
static func body() -> TextureRect:
	var g := Gradient.new()
	g.set_color(0, BODY_HI)
	g.set_color(1, BODY_LO)
	g.add_point(0.35, BG)
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 4
	t.height = 256
	t.fill_from = Vector2(0, 0)
	t.fill_to = Vector2(0, 1)
	var r := TextureRect.new()
	r.texture = t
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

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
	keycap(b, ACCENT, 14, ACCENT_LIP, 12, DEPTH + 1)
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(k, ON_ACCENT)
	sheen(b, 14, Color(1, 1, 1, 0.45))
	b.pressed.connect(cb)
	return b

static func button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, HIT)
	sheen(b, 10)
	b.pressed.connect(cb)
	return b

# text to read in full, not to press: like a row that does nothing, but it
# wraps instead of being cut
static func info(main: String, sub: String) -> Control:
	var p := PanelContainer.new()
	var b := box(Color(SURFACE, 0.5), 12, LINE, 16)
	b.content_margin_top = 10
	b.content_margin_bottom = 10
	p.add_theme_stylebox_override("panel", b)
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(label(main, 16, FG))
	v.add_child(label(sub, 13, MUTE))
	p.add_child(v)
	return p

# a full-width row: title, optional sub line, optional value on the right,
# and what the row does: goes on (chevron) or something else (tail: a toggle)
static func row(main: String, sub := "", value := "", cb := Callable(), tail: Control = null) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 64 if sub != "" else 52)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	keycap(b, KEY_TOP, 12, KEY_LIP, 16, 3)
	# not pressable: printed on the screen, not a key
	b.add_theme_stylebox_override("disabled", box(Color(SURFACE, 0.5), 12, LINE, 16))
	var h := HBoxContainer.new()
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 16
	h.offset_right = -16
	if cb.is_valid():
		sheen(b, 12)
		# the content rides the key: up off the lip, down with the face
		h.offset_bottom = -3
		b.button_down.connect(func(): h.offset_top = 2; h.offset_bottom = 0)
		b.button_up.connect(func(): h.offset_top = 0; h.offset_bottom = -3)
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
		h.add_child(tail if tail != null else icon("chev", 20, MUTE))
		b.pressed.connect(cb)
	else:
		b.disabled = true
	b.add_child(h)
	return b

# a choice chip; selected = white chip (design v1)
const CHIP_MOST := 280.0   # wide enough on a phone 320 wide

# cut with "…" instead of pushing the page wider than the screen
static func hold_width(b: Button, most := CHIP_MOST) -> void:
	b.ready.connect(func():
		if b.get_combined_minimum_size().x > most:
			b.custom_minimum_size.x = most
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.clip_text = true)

static func chip(text: String, selected: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40)
	if selected:
		# a lit, pressed-in white pill
		var on := key(FG, 999, MUTE, 12, 2, true)
		for st in ["normal", "hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(st, on)
		for k in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(k, BG)
	else:
		# a rubber pill that stands up from the body
		keycap(b, SURFACE2, 999, CHIP_LIP, 14, 3)
		sheen(b, 999, Color(1, 1, 1, 0.08))
	hold_width(b)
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
static func tile(icon_name: String, text: String, main: bool, cb: Callable, height := 84.0, leave := false) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, height)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# a big key cap; the main one is the amber face button, the way out blue
	var on := ON_ACCENT if main else (ON_LEAVE if leave else FG)
	var depth := DEPTH + 2
	keycap(b, ACCENT if main else (LEAVE if leave else KEY_TOP), 16, ACCENT_LIP if main else (LEAVE_LIP if leave else KEY_LIP), 12, depth)
	sheen(b, 16, Color(1, 1, 1, 0.45) if main else Color(1, 1, 1, 0.3 if leave else 0.12))
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_bottom = -depth
	b.button_down.connect(func(): v.offset_top = depth - 1; v.offset_bottom = -1)
	b.button_up.connect(func(): v.offset_top = 0; v.offset_bottom = -depth)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := icon(icon_name, 26, on)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	var l := label(text, 15, on)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(l)
	b.add_child(v)
	b.pressed.connect(cb)
	return b

# a key to another page: icon, name and what is chosen there now. The name
# is always whole; what is chosen gives way.
static func place(icon_name: String, text: String, now: String, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, HIT)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.set_meta("place", text)
	keycap(b, KEY_TOP, 12, KEY_LIP, 12, 3)
	sheen(b, 12)
	var h := HBoxContainer.new()
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 12
	h.offset_right = -12
	h.offset_bottom = -3
	b.button_down.connect(func(): h.offset_top = 2; h.offset_bottom = 0)
	b.button_up.connect(func(): h.offset_top = 0; h.offset_bottom = -3)
	h.add_theme_constant_override("separation", 8)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(icon(icon_name, 20, FG2))
	var l := label(text, 15, FG)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(l)
	var r := label(now, 13, MUTE)
	r.autowrap_mode = TextServer.AUTOWRAP_OFF
	r.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	r.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(r)
	b.add_child(h)
	b.pressed.connect(cb)
	return b

# Where something cannot work as chosen: the reason in its place and chips
# that fix it (no hidden option, no dead end).
static func reason(text: String, fixes: Array) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", screen_box(12, 12, ACCENT_TINT))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	panel.add_child(v)
	v.add_child(label(text, 15, FG))
	var list := []
	for f in fixes:
		list.append(chip(f[0], false, f[1]))
	v.add_child(chips(list))
	return panel

# on/off at the end of a row: the row is what is pressed, this shows it
static func toggle(on: bool) -> Control:
	var track := Panel.new()
	track.custom_minimum_size = Vector2(48, 28)
	track.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel", key(FG, 999, MUTE, 0, 2, true) if on else screen_box(999, 0))
	var knob := Panel.new()
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	knob.add_theme_stylebox_override("panel", box(BG if on else MUTE, 999, Color.TRANSPARENT, 0))
	knob.position = Vector2(24 if on else 4, 4)
	knob.size = Vector2(20, 20)
	track.add_child(knob)
	return track

# a slider with a knob a thumb can hold (PageStack leaves its touches alone)
static func slider(lo: float, hi: float, step: float, value: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.set_value_no_signal(value)
	s.focus_mode = Control.FOCUS_NONE
	s.scrollable = false
	s.custom_minimum_size = Vector2(0, 56)
	var groove := screen_box(6, 0)
	groove.content_margin_top = 6
	groove.content_margin_bottom = 6
	s.add_theme_stylebox_override("slider", groove)
	var done := box(FG2, 6, Color.TRANSPARENT, 0)
	done.content_margin_top = 6
	done.content_margin_bottom = 6
	s.add_theme_stylebox_override("grabber_area", done)
	s.add_theme_stylebox_override("grabber_area_highlight", done)
	for k in ["grabber", "grabber_highlight", "grabber_disabled"]:
		s.add_theme_icon_override(k, knob_texture())
	return s

static var _knob: ImageTexture

static func knob_texture() -> ImageTexture:
	if _knob == null:
		# drawn at 3x: sharp on a phone's pixels
		var n := 108
		var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
		for y in n:
			for x in n:
				var r := Vector2(x + 0.5 - n / 2.0, y + 0.5 - n / 2.0).length()
				var c := FG if r < 40.0 else CHIP_LIP
				c.a = clampf(n / 2.0 - r, 0.0, 1.0)
				img.set_pixel(x, y, c)
		_knob = ImageTexture.create_from_image(img)
		_knob.set_size_override(Vector2i(36, 36))
	return _knob

static func section(text: String) -> Label:
	var l := label(text, 13, MUTE)
	l.add_theme_constant_override("line_spacing", 0)
	return l

const CONFIRM_FROM := 600     # ms: a double tap is no answer
const CONFIRM_UNTIL := 4000   # ms: then the question is gone again

# a row that acts on the second press
static func confirm_row(text: String, sub: String, act: Callable, ask := "한 번 더 누르면 지웁니다") -> Button:
	var r := row(text, sub, "", Callable())
	r.disabled = false
	var words: Label = r.get_child(0).get_child(0).get_child(0)
	var asked := [-1]   # when, -1 = not
	var clock := Timer.new()
	clock.one_shot = true
	clock.wait_time = CONFIRM_UNTIL / 1000.0
	clock.timeout.connect(func():
		asked[0] = -1
		words.text = text)
	r.add_child(clock)
	r.pressed.connect(func():
		if asked[0] < 0:
			asked[0] = Time.get_ticks_msec()
			words.text = ask
			clock.start()
		elif Time.get_ticks_msec() - asked[0] >= CONFIRM_FROM:
			clock.stop()
			act.call())
	return r
