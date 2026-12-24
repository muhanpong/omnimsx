class_name Picture
extends Control
# The MSX picture inside this control. The core always hands over openMSX's
# whole picture, 320x240 dots with the borders (at twice that or more in
# pixels); this decides which part of it is shown and how large:
#
#   크기  tv       a 4:3 box, the largest that fits, whatever part is shown
#         integer  every dot the same whole number of screen pixels
#   테두리 all 320x240 · tv 284x240 (openMSX's own default width) ·
#         none 256x212 (the largest display area) · fit (integer only): the
#         largest multiple that still shows 256x212, and as much border as
#         there is room for
#
# All sizes are worked out in the screen's real pixels, not in the app's
# units: a phone's units are 2 to 4 pixels, and rarely a whole number.

const DOTS := Vector2i(320, 240)
const MODES := [["tv", "TV 비율 (4:3)"], ["integer", "정수배"]]
const BORDERS := [["all", "모두", Vector2i(320, 240)], ["tv", "보통", Vector2i(284, 240)], ["none", "없이", Vector2i(256, 212)]]
const DISPLAY := Vector2i(256, 212)

var texture: Texture2D:
	set(t):
		texture = t
		queue_redraw()
# the texture's size in pixels; the picture changes it (machine info)
var source := Vector2(640, 480):
	set(s):
		if s != source:
			source = s
			queue_redraw()
var plan_now := {}            # what was drawn last (plan())
var drawn_px := Rect2i()      # and where, in screen pixels

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/screen.gdshader")
	material = mat
	resized.connect(queue_redraw)

# --- the choices ------------------------------------------------------------

static func mode() -> String:
	return "integer" if Omni.settings.get("picture_size") == "integer" else "tv"

# held sideways: the whole height of the screen, without the bezel
static func fit_height() -> bool:
	return Omni.settings.get("landscape") == "fit"

static func border() -> String:
	var b: String = str(Omni.settings.get("picture_border", "tv"))
	if b == "fit":
		return b if mode() == "integer" else "tv"
	return b if BORDERS.any(func(x): return x[0] == b) else "tv"

# 0.4.25 had openMSX's horizontal_stretch in 고급 설정: cutting there and
# here would cut twice, so an earlier choice becomes the border's
static func adopt_stretch() -> void:
	var kept: Variant = Omni.settings.get("openmsx")
	if not kept is Dictionary or not kept.has("horizontal_stretch"):
		return
	if kept.horizontal_stretch != null and not Omni.settings.has("picture_border"):
		var dots := float(str(kept.horizontal_stretch))
		Omni.settings["picture_border"] = "all" if dots > 302 else ("tv" if dots > 264 else "none")
	kept.erase("horizontal_stretch")
	Omni.save_settings()

# --- sizes ------------------------------------------------------------------

# In an area of so many pixels: {size: pixels, dots: what part of the
# picture, times: pixels per dot, 0 when not a whole number}
static func plan(size_mode: String, which: String, area: Vector2i) -> Dictionary:
	var dots := Vector2i(284, 240)
	for b in BORDERS:
		if b[0] == which:
			dots = b[2]
	if size_mode == "integer":
		var least := DISPLAY if which == "fit" else dots
		var times := mini(area.x / least.x, area.y / least.y)
		if times >= 1:
			if which == "fit":
				# even, so that both sides lose whole dots
				dots = Vector2i(mini(DOTS.x, area.x / times) & ~1, mini(DOTS.y, area.y / times) & ~1)
			return {"size": dots * times, "dots": dots, "times": times}
		# smaller than the MSX's own picture: no whole number fits
	var w := mini(area.x, int(area.y * 4 / 3.0))
	return {"size": Vector2i(w, roundi(w * 0.75)), "dots": dots, "times": 0}

# app units -> screen pixels
func pixels() -> Transform2D:
	return get_viewport().get_final_transform()

func area_px() -> Rect2i:
	var at := pixels() * Rect2(get_global_rect().position.round(), size)
	# whole pixels inside it (a hair of float error is not a pixel less)
	var from := Vector2i((at.position - Vector2(0.01, 0.01)).ceil())
	return Rect2i(from, Vector2i((at.end + Vector2(0.01, 0.01)).floor()) - from)

# how high the picture gets in a place this wide (app units), for a layout
# where the width is what is given; a pixel more, for a place that starts in
# the middle of one
func height_for(x: float, width: float) -> float:
	var px := pixels().get_scale()
	var from := ceili(x * px.x - 0.01)
	var area := Vector2i(floori((x + width) * px.x + 0.01) - from, 1 << 16)
	return (plan(mode(), border(), area).size.y + 1) / px.y

# where the picture is, in the parent's units
func picture_rect() -> Rect2:
	if plan_now.is_empty():
		return get_rect()
	return pixels().affine_inverse() * Rect2(drawn_px)

func _draw() -> void:
	if texture == null:
		return
	var area := area_px()
	if area.size.x <= 0 or area.size.y <= 0:
		return
	plan_now = plan(mode(), border(), area.size)
	drawn_px = Rect2i(area.position + (area.size - plan_now.size) / 2, plan_now.size)
	var part := Vector2(plan_now.dots) / Vector2(DOTS)
	var mat := material as ShaderMaterial
	mat.set_shader_parameter("part_at", (Vector2.ONE - part) / 2.0)
	mat.set_shader_parameter("part_size", part)
	mat.set_shader_parameter("src_size", source)
	var r := pixels().affine_inverse() * Rect2(drawn_px)
	r.position -= get_global_rect().position.round()
	draw_texture_rect(texture, r, false)

# "3배 · 852×720 픽셀 · 284×240점"
func summary() -> String:
	if plan_now.is_empty():
		return "-"
	var s: Vector2i = plan_now.size
	var d: Vector2i = plan_now.dots
	return "%s · %d×%d 픽셀 · MSX %d×%d점" % ["%d배" % plan_now.times if plan_now.times > 0 else "4:3", s.x, s.y, d.x, d.y]
