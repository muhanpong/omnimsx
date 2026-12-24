extends "res://scripts/tour.gd"
# Check of 화면 크기 and 테두리 (OMNIMSX_TOUR=picture, a window that can be
# resized, OMNIMSX_UI_SCALE and OMNIMSX_TOUCH for a phone): the 4:3 box is
# 4:3 and whole multiples are whole at many sizes, and what is on the screen
# is that part of the core's picture, dot for dot. Prints "picture ok/FAIL".

func check(what: String, ok: bool, detail := "") -> void:
	print("picture %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

# the arithmetic alone, over all phone and window sizes there may be
func plan_test() -> void:
	var bad := []
	var n := 0
	for w in range(200, 3300, 37):
		for h in range(180, 2200, 41):
			var area := Vector2i(w, h)
			for b in ["all", "tv", "none", "fit"]:
				var t := Picture.plan("tv", b, area)
				n += 1
				if absf(t.size.x - t.size.y * 4 / 3.0) > 1.0 or t.size.x > w or t.size.y > h or (t.size.x < w - 2 and t.size.y < h - 2):
					bad.append(["tv", b, area, t])
				var i := Picture.plan("integer", b, area)
				if i.times == 0:
					if w >= 320 and h >= 240 or absf(i.size.x - i.size.y * 4 / 3.0) > 1.0:
						bad.append(["integer small", b, area, i])
				elif i.size != i.dots * i.times or i.size.x > w or i.size.y > h or i.dots.x < 256 or i.dots.y < 212 \
						or i.dots.x > 320 or i.dots.y > 240 or i.dots.x % 2 or i.dots.y % 2:
					bad.append(["integer", b, area, i])
				elif i.times < Picture.plan("integer", "all", area).times or i.times > Picture.plan("integer", "fit", area).times:
					bad.append(["multiple", b, area, i])
	check("sizes", bad.is_empty(), "%d areas x borders, %d wrong %s" % [n, bad.size(), str(bad.slice(0, 3))])

func grab() -> Image:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_viewport().get_texture().get_image()

func far(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))

# the screen against the core's own picture. Integer sizes: every pixel,
# except one that lies over the seam of two different texels (half dots at an
# odd multiple). 4:3: the middle of every dot.
func compare(gv: GameView, img: Image) -> Array:
	var src: Image = gv.core.get_texture().get_image()
	var per := src.get_width() / 320
	var at := gv.screen.drawn_px
	var dots: Vector2i = gv.screen.plan_now.dots
	var times: int = gv.screen.plan_now.times
	var from := (Vector2i(320, 240) - dots) / 2 * per
	var wrong := 0
	var looked := 0
	for y in range(0, dots.y, 3):
		for x in dots.x:
			var spots := []
			if times > 0:
				for k in times:
					spots.append(Vector2i(x * times + k, y * times + (x + k) % times))
			else:
				spots.append(Vector2i(int((x + 0.5) * at.size.x / dots.x), int((y + 0.5) * at.size.y / dots.y)))
			for s in spots:
				var to_texel := Vector2(dots * per) / Vector2(at.size)
				var a := Vector2i((Vector2(s) * to_texel + Vector2(0.001, 0.001)).floor())
				var b := Vector2i((Vector2(s + Vector2i.ONE) * to_texel - Vector2(0.001, 0.001)).floor())
				var want := src.get_pixelv(from + a)
				if far(want, src.get_pixelv(from + b)) > 0.0 or far(want, src.get_pixel(from.x + b.x, from.y + a.y)) > 0.0:
					continue
				looked += 1
				if far(img.get_pixelv(at.position + s), want) > 0.02:
					wrong += 1
	return [wrong, looked]

# colored noise with a border of its own: SCREEN 8, 212 lines
func pattern(gv: GameView, hz50: bool, lines: int) -> void:
	gv.cmd("""
foreach {r v} {0 0x0e 1 0x40 2 0x1f 7 0xe3 8 0x0a 9 %d 18 0 23 0} { debug write {VDP regs} $r $v }
set s 7; set d {}
for {set i 0} {$i < 54272} {incr i} { set s [expr {($s * 1103515245 + 12345) & 0x7fffffff}]; append d [format %%c [expr {($s >> 16) & 255}]] }
debug write_block {physical VRAM} 0 [encoding convertto iso8859-1 $d]""" % [(0x80 if lines == 212 else 0) | (2 if hz50 else 0)])
	frames(gv, 4)
	gv.core.update_texture()

# the display area within the 320x240 dots: what differs from the corner
func display_box(gv: GameView) -> Rect2i:
	var src: Image = gv.core.get_texture().get_image()
	var edge := src.get_pixel(0, 0)
	var from := Vector2i(320, 240)
	var to := Vector2i.ZERO
	for y in 240:
		for x in 320:
			if far(src.get_pixel(x * 2, y * 2), edge) > 0.02:
				from = from.min(Vector2i(x, y))
				to = to.max(Vector2i(x + 1, y + 1))
	return Rect2i(from, to - from)

func look(gv: GameView, name: String) -> void:
	# nothing on top of the picture
	gv.toast.visible = false
	gv.menu_button.visible = false
	for c: Control in [gv.touch, gv.jog]:
		if c != null:
			c.modulate.a = 0.0
	gv.handheld()
	gv.screen.queue_redraw()
	var img: Image = await grab()
	var p: Dictionary = gv.screen.plan_now
	for c: Control in [gv.touch, gv.jog]:
		if c != null:
			c.modulate.a = 1.0
	var r := compare(gv, img)
	var area := gv.screen.area_px()
	var ok: bool = r[0] == 0 and r[1] > 5000 and area.encloses(gv.screen.drawn_px)
	if p.times == 0:
		ok = ok and absf(p.size.x - p.size.y * 4 / 3.0) <= 1.0
	check(name, ok, "%s, %d of %d dots wrong" % [gv.screen.summary(), r[0], r[1]])

# 가로 화면, 세로에 꽉 차게: nothing above or below the picture, and beside it
# the pad, the buttons and the small jog shuttle, clear of it and each other
# on a long phone
func landscape_test(gv: GameView) -> void:
	Omni.settings["picture_border"] = "tv"
	for size in [Vector2i(2340, 1080), Vector2i(2400, 1080), Vector2i(3088, 1440), Vector2i(1920, 1080)]:
		root.get_window().size = size
		await wait(6)
		for mode in ["tv", "integer"]:
			Omni.settings["picture_size"] = mode
			Omni.settings["landscape"] = "frame"
			gv.handheld()
			await grab()
			var before: Vector2i = gv.screen.drawn_px.size
			Omni.settings["landscape"] = "fit"
			var name := "%dx%d fit %s" % [size.x, size.y, mode]
			await look(gv, name)
			var now := gv.screen.drawn_px
			check(name + " height", now.size.y == size.y if mode == "tv" else now.size.y > size.y - 240 and now.size.y >= before.y, "%s -> %s" % [before, now.size])
			var t := gv.touch
			var pic := gv.screen.picture_rect()
			var round_ := [[t.pad_center, t.pad_radius], [t.center_of(TouchPad.A), t.button_radius], [t.center_of(TouchPad.B), t.button_radius]]
			var inside := true
			var clear := t.center_of(TouchPad.A).distance_to(t.center_of(TouchPad.B)) > t.button_radius * 2.0
			for c in round_:
				inside = inside and Rect2(Vector2.ZERO, gv.size).grow(-c[1]).has_point(c[0])
				if size.x > size.y * 2:
					clear = clear and c[0].distance_to(c[0].clamp(pic.position, pic.end)) >= c[1]
				for r in [gv.rotate_button.get_global_rect(), Rect2(gv.size - Vector2(64, 64), Vector2(48, 48)), gv.jog.rect]:
					clear = clear and c[0].distance_to(c[0].clamp(r.position, r.end)) >= c[1]
			if size.x > size.y * 2:
				clear = clear and not gv.jog.rect.intersects(pic)
			check(name + " controls", inside and clear and gv.jog.visible, "inside %s, clear %s, jog %s" % [inside, clear, gv.jog.rect])
			if mode == "tv":
				await shot("p-fit-%dx%d" % [size.x, size.y])
	gv.set_paused(true)
	gv.pages.push(gv.screen_page())
	await shot("p-menu-landscape")
	gv.set_picture("landscape", "frame")
	check("back in the bezel", not gv.jog.small and gv.screen.position.y > 0.0)
	gv.set_paused(false)

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	plan_test()
	# an earlier choice of openMSX's own setting moves to 테두리, once
	Omni.settings["openmsx"] = {"horizontal_stretch": "256.0"}
	var g: Dictionary = {"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}
	root.start_game(g, false)
	var gv: GameView = root.game_view
	await started(gv)
	gv.set_process(false)
	frames(gv, 200)
	check("old width moved", Picture.border() == "none" and not Omni.settings.openmsx.has("horizontal_stretch"))
	check("core sends everything", float(gv.cmd("set horizontal_stretch").result) == 320.0)
	check("frame", gv.core.get_frame_size().x * 3 == gv.core.get_frame_size().y * 4, str(gv.core.get_frame_size()))
	var win := root.get_window()
	pattern(gv, false, 212)
	for size in ([Vector2i(1080, 2340), Vector2i(2340, 1080), Vector2i(1440, 3088)] if gv.touch != null else [Vector2i(1280, 800), Vector2i(1111, 777)]):
		win.size = size
		await wait(6)
		for mode in ["tv", "integer"]:
			for border in ["all", "tv", "none", "fit"]:
				if mode == "tv" and border == "fit":
					continue
				Omni.settings["picture_size"] = mode
				Omni.settings["picture_border"] = border
				await look(gv, "%dx%d %s %s" % [size.x, size.y, mode, border])
				if gv.is_portrait():
					check("in the bezel", gv.bezel.get_rect().encloses(gv.screen.picture_rect()) and gv.screen.size.y - gv.screen.picture_rect().size.y < 2.0, "times %d" % gv.screen.plan_now.times)
				if border == "tv" or border == "fit":
					await shot("p-%dx%d-%s-%s" % [size.x, size.y, mode, border])
	if gv.touch != null:
		await landscape_test(gv)
		win.size = Vector2i(1440, 3088)
		await wait(6)
	# 50 Hz, 192 lines, and where the display area lies in the picture
	for hz50 in [false, true]:
		for lines in [212, 192]:
			pattern(gv, hz50, lines)
			var box := display_box(gv)
			check("display %d lines %s" % [lines, "50 Hz" if hz50 else "60 Hz"], Rect2i(32, 14, 256, 212).encloses(box) and box.size == Vector2i(256, lines), str(box))
			await look(gv, "shown")
	Omni.settings["picture_size"] = "integer"
	Omni.settings["picture_border"] = "none"
	await look(gv, "192 lines without border")
	# the V9990, which draws its own borders
	gv.set_extension("gfx9000", true)
	gv.set_source("GFX9000")
	# {R6: 4 bits a dot and the clock}: B1 (256 dots), B2 (384), B3 (512)
	for mode_b in [[0x81, "B1"], [0x95, "B2"], [0xa5, "B3"]]:
		gv.cmd("""
set s 7; set d {}
for {set i 0} {$i < 131072} {incr i} { set s [expr {($s * 1103515245 + 12345) & 0x7fffffff}]; append d [format %%c [expr {(($s >> 16) & 255) | 0x11}]] }
debug write_block {Sunrise GFX9000 VRAM} 0 [encoding convertto iso8859-1 $d]
debug write_block {Sunrise GFX9000 VRAM} 262144 [encoding convertto iso8859-1 $d]
for {set i 0} {$i < 16} {incr i} { foreach c {0 1 2} m {5 9 13} { debug write {Sunrise GFX9000 palette} [expr {$i * 4 + $c}] [expr {($i * $m + 3) & 31}] } }
foreach {r v} {6 %d 7 0 8 0x82 13 0 15 0 17 0 18 0 19 0 20 0} { debug write {Sunrise GFX9000 regs} $r $v }""" % mode_b[0])
		frames(gv, 5)
		gv.core.update_texture()
		var box := display_box(gv)
		check("V9990 %s frame" % mode_b[1], gv.core.get_frame_size() == Vector2i(640, 480) and box.size.x >= 200, "display area " + str(box))
		await look(gv, "V9990 " + mode_b[1])
		await shot("p-v9990-" + mode_b[1])
	gv.set_source("MSX")
	gv.set_extension("gfx9000", false)
	pattern(gv, false, 212)
	# the menu page, and a choice made there
	gv.set_paused(true)
	gv.pages.push(gv.screen_page())
	gv.set_picture("picture_border", "tv")
	await shot("p-menu-integer")
	gv.set_picture("picture_size", "tv")
	await shot("p-menu-tv")
	var saved: Dictionary = Omni.load_json(Omni.ui_path("settings.json"), {})
	check("remembered", saved.get("picture_size") == "tv" and saved.get("picture_border") == "tv")
	gv.set_paused(false)
	for size_mode in ["tv", "integer"]:
		Omni.settings["picture_size"] = size_mode
		Omni.settings.screen = "scanline"
		gv.apply_screen_mode()
		gv.handheld()
		gv.screen.queue_redraw()
		await shot("p-scanline-" + size_mode)
	print("picture done")
	root.get_tree().quit()
