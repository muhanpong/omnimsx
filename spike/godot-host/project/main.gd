extends Control
# OmniMSX Godot host spike: game picture + in-game menu drawn by Godot on top.
# Env: OMNIMSX_CORE (core .so), OMNIMSX_CONTENT (rom/disk, optional),
#      OMNIMSX_SHOT (dir: take screenshots, then quit), OMNIMSX_TYPE (keys to type).

const BG := Color("#101217")
const SURFACE := Color("#171A21")
const SURFACE2 := Color("#1F232C")
const LINE := Color("#2A2E3A")
const FG := Color("#E8EAF0")
const MUTE := Color("#9AA0AE")
const ACCENT := Color("#F2A93B")
const ON_ACCENT := Color("#101217")

var core: MsxCore
var screen: TextureRect
var menu_layer: Control
var menu_button: Button
var status_label: Label
var playback: AudioStreamGeneratorPlayback
var paused := false
var acc := 0.0
var slot: PackedByteArray
var font: SystemFont

func _ready() -> void:
	font = SystemFont.new()
	font.font_names = PackedStringArray(["Noto Sans CJK KR", "Noto Sans KR", "sans-serif"])
	var theme := Theme.new()
	theme.default_font = font
	theme.default_font_size = 18
	self.theme = theme

	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	screen = TextureRect.new()
	screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(screen)

	# quiet corner button (bottom right), like the openMSX ☰ OSD button
	menu_button = Button.new()
	menu_button.text = "☰"
	menu_button.focus_mode = Control.FOCUS_NONE
	menu_button.custom_minimum_size = Vector2(48, 48)
	menu_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	menu_button.position = Vector2(-64, -64)
	menu_button.add_theme_stylebox_override("normal", box(Color(SURFACE, 0.6), 24))
	menu_button.add_theme_stylebox_override("hover", box(Color(SURFACE2, 0.8), 24))
	menu_button.add_theme_color_override("font_color", FG)
	menu_button.pressed.connect(func(): set_paused(true))
	add_child(menu_button)

	build_menu()

	core = MsxCore.new()
	add_child(core)
	var root := OS.get_environment("OMNIMSX_HOME")
	if root == "":
		root = OS.get_user_data_dir()
	DirAccess.make_dir_recursive_absolute(root + "/system")
	DirAccess.make_dir_recursive_absolute(root + "/saves")
	var ok := core.start(OS.get_environment("OMNIMSX_CORE"), OS.get_environment("OMNIMSX_CONTENT"),
		root + "/system", root + "/saves")
	if not ok:
		push_error("core failed to start")
		return

	var player := AudioStreamPlayer.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = core.get_sample_rate()
	gen.buffer_length = 0.1
	player.stream = gen
	add_child(player)
	player.play()
	playback = player.get_stream_playback()
	core.set_audio_playback(playback)
	print("core fps=", core.get_fps(), " rate=", core.get_sample_rate())

	if OS.get_environment("OMNIMSX_SHOT") != "":
		shot_script()

func box(c: Color, r: int, border := Color.TRANSPARENT) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.set_corner_radius_all(r)
	if border.a > 0:
		s.set_border_width_all(1)
		s.border_color = border
	s.content_margin_left = 12; s.content_margin_right = 12
	s.content_margin_top = 8; s.content_margin_bottom = 8
	return s

# In-game menu: full-width bottom sheet over a dimmed, paused picture.
# No dropdowns, no floating windows.
func build_menu() -> void:
	menu_layer = Control.new()
	menu_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu_layer.visible = false
	add_child(menu_layer)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed: set_paused(false))
	menu_layer.add_child(dim)

	var sheet := PanelContainer.new()
	sheet.add_theme_stylebox_override("panel", box(BG, 18, LINE))
	sheet.anchor_left = 0; sheet.anchor_right = 1; sheet.anchor_top = 1; sheet.anchor_bottom = 1
	sheet.offset_left = 0; sheet.offset_right = 0; sheet.offset_top = -250; sheet.offset_bottom = 18
	menu_layer.add_child(sheet)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	sheet.add_child(v)

	var head := HBoxContainer.new()
	var title := Label.new()
	title.text = "일시정지됨"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", FG)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	status_label = Label.new()
	status_label.add_theme_color_override("font_color", MUTE)
	head.add_child(status_label)
	v.add_child(head)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	row.add_child(tile("▶", "계속하기", true, func(): set_paused(false)))
	row.add_child(tile("⤓", "상태 저장", false, do_save))
	row.add_child(tile("⤒", "불러오기", false, do_load))
	row.add_child(tile("↻", "리셋", false, func(): core.reset(); set_paused(false)))

	# related menus row (page bottom), per OmniMSX related-menu rule
	var rel := HBoxContainer.new()
	rel.add_theme_constant_override("separation", 8)
	var rl := Label.new()
	rl.text = "관련:"
	rl.add_theme_color_override("font_color", MUTE)
	rel.add_child(rl)
	for t in ["미디어", "기계", "화면", "입력"]:
		var b := Button.new()
		b.text = t
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_stylebox_override("normal", box(SURFACE, 999, LINE))
		b.add_theme_color_override("font_color", FG)
		rel.add_child(b)
	v.add_child(rel)

func tile(icon: String, label: String, primary: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.text = icon + "\n" + label
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 96)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 20)
	if primary:
		b.add_theme_stylebox_override("normal", box(ACCENT, 14))
		b.add_theme_stylebox_override("hover", box(ACCENT.lightened(0.1), 14))
		b.add_theme_color_override("font_color", ON_ACCENT)
		b.add_theme_color_override("font_hover_color", ON_ACCENT)
	else:
		b.add_theme_stylebox_override("normal", box(SURFACE, 14, LINE))
		b.add_theme_stylebox_override("hover", box(SURFACE2, 14, LINE))
		b.add_theme_color_override("font_color", FG)
	b.pressed.connect(cb)
	return b

func set_paused(p: bool) -> void:
	paused = p
	menu_layer.visible = p
	menu_button.visible = not p

func do_save() -> void:
	slot = core.save_state()
	status_label.text = "상태 저장됨 (%d KB)" % (slot.size() / 1024)

func do_load() -> void:
	status_label.text = "불러옴" if core.load_state(slot) else "저장된 상태 없음"

func _process(delta: float) -> void:
	if core == null or paused:
		return
	acc += delta
	var step := 1.0 / core.get_fps()
	var n := 0
	while acc >= step and n < 4:
		core.run_frame()
		acc -= step
		n += 1
	if acc > step: acc = 0.0
	if screen.texture == null and core.get_texture():
		screen.texture = core.get_texture()

func _unhandled_input(event: InputEvent) -> void:
	if core == null:
		return
	if event is InputEventKey and not event.echo:
		if event.keycode == KEY_F10 and event.pressed:
			set_paused(not paused)
			return
		if not paused:
			core.key_event(event.keycode, event.pressed)

# headless check: boot, type, screenshot, open menu, save state, screenshot, quit
func shot_script() -> void:
	var dir := OS.get_environment("OMNIMSX_SHOT")
	set_process(false)
	var t0 := Time.get_ticks_usec()
	for i in 300:
		core.run_frame()
	var us := (Time.get_ticks_usec() - t0) / 300.0
	print("avg retro_run: %.2f ms/frame" % (us / 1000.0))
	screen.texture = core.get_texture()
	for ch in OS.get_environment("OMNIMSX_TYPE"):
		var k := OS.find_keycode_from_string(ch.to_upper()) if ch != " " else KEY_SPACE
		core.key_event(k, true)
		for i in 3: core.run_frame()
		core.key_event(k, false)
		for i in 3: core.run_frame()
	for i in 30: core.run_frame()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dir + "/game.png")
	set_paused(true)
	do_save()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dir + "/menu.png")
	print("state bytes: ", slot.size(), " load ok: ", core.load_state(slot))
	core.stop()
	get_tree().quit()
