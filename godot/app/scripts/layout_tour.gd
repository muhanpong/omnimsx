extends Node
# The screens on tablets, foldables and large phones (OMNIMSX_TOUR=layout,
# OMNIMSX_TOUCH=1, OMNIMSX_UI_SCALE=1): one game goes on while the window takes
# every size in turn, as when a phone is unfolded or an iPad window is dragged.
# LAYOUT_ONLY=<name>,... keeps to some of them, LAYOUT_PAD=mega6 plugs in that pad.

# In the app's units: dp on Android, points on an iPad or iPhone. The pixels
# are the makers'; the dp of the Fold8 Ultra, the Fold7 and the Tab S Ultra are
# worked out from them at 420 or 320 dpi, not read from a device.
const SIZES := [
	["s26ultra", 412, 891],
	["fold8-cover", 416, 657], ["fold8", 816, 616],
	["fold8ultra-cover", 411, 960], ["fold8ultra", 954, 859],
	["fold7", 750, 832], ["duo-cover", 466, 678], ["duo", 951, 669],
	["ipad-mini", 744, 1133], ["ipad", 820, 1180], ["ipad-pro13", 1032, 1376],
	["tab-16x10", 800, 1280], ["tab-ultra", 924, 1480], ["tab-small", 600, 960],
	["half-tablet", 590, 820], ["square", 800, 800]]

var root: Control
var dir := ""
var gv: GameView
var failed := 0

func wait(n := 1) -> void:
	for i in n:
		await get_tree().process_frame

func snap(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])

func resize(w: int, h: int) -> void:
	get_window().size = Vector2i(w, h)
	for i in 60:
		await wait()
		if get_window().size == Vector2i(w, h) and root.size.round() == Vector2(w, h):
			break
	await wait(6)

func check(where: String, what: String, ok: bool, more = "") -> void:
	if not ok:
		failed += 1
		print("layout FAIL: ", where, ": ", what, " ", more)

# keys that leave the screen
func outside(from: Node) -> Array:
	var out := []
	for c in from.find_children("*", "Button", true, false):
		if c.is_visible_in_tree() and not c.is_queued_for_deletion():
			var r: Rect2 = c.get_global_rect()
			if r.size.x > 0 and (r.position.x < -1 or r.end.x > root.size.x + 1):
				out.append([c.text, r])
	return out

# nothing over anything else, all of it on the screen, clear of the edges taken
func check_play(name: String) -> void:
	var safe := Omni.safe()
	var all := Rect2(safe.x, 0, gv.size.x - safe.x - safe.z, gv.size.y - safe.w).grow(1)
	var pic := gv.screen.picture_rect()
	check(name, "picture on the screen", all.encloses(pic) and pic.position.y >= safe.y, pic)
	check(name, "picture of a good size", pic.size.x > minf(gv.size.x, gv.size.y) * (0.4 if gv.panel_open() else 0.65), pic.size)
	check(name, "the jog shuttle is there", gv.panel_open() or gv.jog.visible or OS.get_environment("LAYOUT_PAD") != "" or safe != Vector4.ZERO)
	var controls := []
	if gv.touch.visible:
		var t := gv.touch
		controls.append(["pad", Rect2(t.pad_center - Vector2.ONE * t.pad_radius, Vector2.ONE * t.pad_radius * 2)])
		for b in t.buttons:
			controls.append([b.name, Rect2(b.at - Vector2.ONE * b.r, Vector2.ONE * b.r * 2)])
	var keys := []
	if gv.console != null and gv.console.visible:
		for b in gv.console.find_children("*", "Button", true, false):
			if b.is_visible_in_tree():
				keys.append(["key " + b.text, b.get_global_rect()])
	if gv.jog.visible:
		keys.append(["jog", gv.jog.rect])
	var corners := []
	for b in [gv.menu_button, gv.rotate_button]:
		if b.visible:
			corners.append(["corner", b.get_global_rect()])
	check(name, "a way to the menu", gv.menu_button.visible or gv.panel_open())
	for c in controls + keys + corners:
		check(name, c[0] + " on the screen", all.encloses(c[1]), c[1])
	for c in controls:
		# A and B are round: their boxes may touch the frame's corner
		check(name, c[0] + " beside the picture", not c[1].grow(-8).intersects(pic), [c[1], pic])
		for o in corners:
			check(name, c[0] + " clear of the corner keys", not c[1].grow(-8).intersects(o[1]), [c[1], o[1]])
	for k in keys:
		check(name, k[0] + " clear of the pad", not gv.touch.visible or not gv.touch.reaches(k[1]), k[1])
		for o in corners:
			check(name, k[0] + " clear of the corner keys", not k[1].intersects(o[1]), [k[1], o[1]])
	for i in keys.size():
		for j in i:
			check(name, keys[i][0] + " clear of " + keys[j][0], not keys[i][1].grow(-1).intersects(keys[j][1].grow(-1)), [keys[i][1], keys[j][1]])

func run(main: Control, shot_dir: String) -> void:
	root = main
	dir = shot_dir
	DirAccess.make_dir_recursive_absolute(dir)
	Omni.settings["portrait_panel"] = ""
	Omni.scan_library()
	var only := OS.get_environment("LAYOUT_ONLY").split(",", false)
	var sizes := []
	for s in SIZES:
		if only.is_empty() or s[0] in only:
			sizes.append([s[0] + "-p", mini(s[1], s[2]), maxi(s[1], s[2])])
			if s[1] != s[2]:
				sizes.append([s[0] + "-l", maxi(s[1], s[2]), mini(s[1], s[2])])
	# a camera at the side: only held sideways, at the top: only upright
	if Omni.safe().x > 0:
		sizes = sizes.filter(func(s): return s[1] > s[2])
	elif Omni.safe().y > 30:
		sizes = sizes.filter(func(s): return s[1] < s[2])
	var L: PageStack = root.launcher.pages
	for s in sizes:
		await resize(s[1], s[2])
		L.reset(root.launcher.library_page())
		await wait(4)
		check(s[0], "library inside", outside(root.launcher).is_empty(), outside(root.launcher))
		await snap(s[0] + "-1-library")
		L.push(root.launcher.game_page(Omni.library[0]))
		await wait(4)
		check(s[0], "game page inside", outside(root.launcher).is_empty(), outside(root.launcher))
		await snap(s[0] + "-2-game-page")
	L.reset(root.launcher.library_page())
	root.start_game(Omni.library[0], false)
	gv = root.game_view
	while not gv.running or gv.gamepad == null:
		await wait()
	await get_tree().create_timer(1.0).timeout
	gv.toast.visible = false
	if OS.get_environment("LAYOUT_PAD") != "":
		gv.controls.set_type(OS.get_environment("LAYOUT_PAD"))
	for s in sizes:
		# a key held while the screen changes under the finger is let go
		gv.touch.press(TouchPad.A, true)
		await resize(s[1], s[2])
		check(s[0], "keys let go", gv.touch.held.is_empty(), gv.touch.held)
		check_play(s[0])
		await snap(s[0] + "-3-play")
		if gv.is_portrait():
			for which in ["keys", "menu"]:
				gv.console.show_panel(which)
				await wait(6)
				check_play(s[0] + " " + which)
				await snap(s[0] + ("-4-keys" if which == "keys" else "-4b-quick"))
			gv.console.show_panel("")
			await wait(4)
			check_play(s[0] + " closed again")
		gv.set_paused(true)
		await wait(6)
		check(s[0], "menu inside", outside(gv.menu_layer).is_empty(), outside(gv.menu_layer))
		if gv.size.y >= 600:
			var high: float = gv.pages.scroll.size.y - gv.pages.scroll.get_theme_stylebox("panel").get_minimum_size().y
			check(s[0], "the first page fits", absf(gv.pages.body.size.y - high) < 2.0, [gv.pages.body.size.y, high])
		await snap(s[0] + "-5-menu")
		gv.pages.push(gv.screen_page())
		await wait(6)
		check(s[0], "screen page inside", outside(gv.menu_layer).is_empty(), outside(gv.menu_layer))
		await snap(s[0] + "-6-screen-page")
		gv.set_paused(false)
		await wait(2)
	print("layout done, %d sizes, %d failed" % [sizes.size(), failed])
	get_tree().quit()
