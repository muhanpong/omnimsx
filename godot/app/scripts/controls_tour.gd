extends "res://scripts/tour.gd"
# Check of button assignment, turbo, the drags on buttons and the Mega Drive
# pad (OMNIMSX_TOUR=controls, with OMNIMSX_TOUCH=1). Everything is read back
# from the MSX's side: joystick port 1 and the keyboard matrix. Prints
# "controls ok/FAIL: ..." lines.

var gv: GameView

func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("controls %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

func start(g: Dictionary) -> void:
	root.start_game(g, false)
	gv = root.game_view
	await started(gv)
	gv.set_process(false)
	gv.core.halt()
	frames(gv, 120)

# joystick port 1 now, bits 0-5 (0 = pressed), without waiting
func port() -> int:
	return int(gv.cmd("debug read joystickports 0").result) & 63

# is the MSX key at this place of the matrix down?
func key_down(row: int, bit: int) -> bool:
	return int(gv.cmd("debug read keymatrix %d" % row).result) & (1 << bit) == 0

# one letter per MSX frame: # = down
func pattern(n: int, down: Callable) -> String:
	var out := ""
	for i in n:
		frames(gv, 1)
		out += "#" if down.call() else "."
	return out

func touch_at(index: int, p: Vector2, how: String) -> void:
	var e: InputEvent = InputEventScreenDrag.new() if how == "drag" else InputEventScreenTouch.new()
	if how != "drag":
		e.pressed = how == "down"
	e.index = index
	e.position = p
	gv.touch._input(e)

# a drag of `by` on a button, taking `ms`; optionally back before letting go
func drag(id: int, by: Vector2, ms := 60, back := false, wait_first := true) -> void:
	if wait_first:
		await root.get_tree().create_timer(0.35).timeout   # no hammering
	var at := gv.touch.center_of(id)
	touch_at(1, at, "down")
	await root.get_tree().create_timer(ms / 1000.0).timeout
	touch_at(1, at + by * 0.5, "drag")
	touch_at(1, at + by, "drag")
	if back:
		touch_at(1, at, "drag")
	touch_at(1, at if back else at + by, "up")

# the Mega Drive pad as a game reads it: the port after each turn of pin 8
func mega_read() -> Array:
	frames(gv, 1)
	var out := []
	var tcl := "set o {}; debug write {PSG regs} 15 [expr {[debug read {PSG regs} 15] & ~0x50}]; lappend o [expr {[debug read joystickports 0] & 63}]"
	for i in 7:
		tcl += "; debug write {PSG regs} 15 [expr {[debug read {PSG regs} 15] ^ 0x10}]; lappend o [expr {[debug read joystickports 0] & 63}]"
	for v in str(gv.cmd(tcl).result).split(" "):
		out.append(int(v))
	return out

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	var g: Dictionary = {"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}
	await start(g)
	var c := gv.controls
	var t := gv.touch
	var a_down := func() -> bool: return port() & 16 == 0
	var space_down := func() -> bool: return key_down(8, 0)

	# --- turbo
	t.press(TouchPad.A, true)
	check("no turbo", pattern(8, a_down) == "########")
	t.press(TouchPad.A, false)
	frames(gv, 1)
	for half in Controls.RATES:
		c.set_turbo("t:8", true, half)
		t.press(TouchPad.A, true)
		var got := pattern(half * 4, a_down)
		var want := ("#".repeat(half) + ".".repeat(half)).repeat(2)
		check("turbo %d" % half, got == want, got)
		t.press(TouchPad.A, false)
		frames(gv, 1)
		check("let go %d" % half, not a_down.call())
	c.set_turbo("t:8", false)

	# --- drags
	var up := Vector2(0, -90)
	var down := Vector2(0, 90)
	await drag(TouchPad.A, down)
	check("down: turbo on", c.turbo_of("t:8") > 0 and c.turbo_of("t:0") == 0)
	await shot("01-turbo-on")
	await drag(TouchPad.A, Vector2(90, 0))
	check("right: faster", c.turbo_of("t:8") < c.rate_of("t:0") or c.turbo_of("t:8") == 1, c.turbo_of("t:8"))
	var fast := c.turbo_of("t:8")
	await drag(TouchPad.A, Vector2(-120, 0))
	check("left: slower", c.turbo_of("t:8") > fast, c.turbo_of("t:8"))
	var kept := c.turbo_of("t:8")
	await drag(TouchPad.A, down)
	check("down again: turbo off, rate kept", c.turbo_of("t:8") == 0 and c.rate_of("t:8") == kept)
	await drag(TouchPad.A, Vector2(90, 0))
	check("sideways without turbo: nothing", c.turbo_of("t:8") == 0 and c.rate_of("t:8") == kept)
	await drag(TouchPad.A, down, 60, true)
	check("taken back", c.turbo_of("t:8") == 0)
	await drag(TouchPad.A, down * 0.4)
	check("short: nothing", c.turbo_of("t:8") == 0)
	await drag(TouchPad.A, down, 450)
	check("slow: nothing", c.turbo_of("t:8") == 0)
	await drag(TouchPad.A, Vector2(80, 80))
	check("slanted: nothing", c.turbo_of("t:8") == 0)
	touch_at(1, t.center_of(TouchPad.A), "down")
	touch_at(1, t.center_of(TouchPad.A), "up")
	await drag(TouchPad.A, down, 60, false, false)
	check("while hammering: nothing", c.turbo_of("t:8") == 0)
	touch_at(2, t.pad_center + Vector2(t.pad_radius * 0.7, 0), "down")
	await drag(TouchPad.A, Vector2(0, 75))
	check("while steering: longer", c.turbo_of("t:8") == 0)
	touch_at(2, t.pad_center, "up")
	Omni.settings.flick = "off"
	await drag(TouchPad.A, down)
	check("switched off", c.turbo_of("t:8") == 0)
	Omni.settings.erase("flick")
	# in the game the button is let go as soon as it is a drag
	await root.get_tree().create_timer(0.35).timeout
	var at := t.center_of(TouchPad.A)
	touch_at(1, at, "down")
	frames(gv, 2)
	var pressed: bool = a_down.call()
	touch_at(1, at + down, "drag")
	frames(gv, 2)
	check("a drag lets go in the game", pressed and not a_down.call())
	await shot("02-drag-hint")
	touch_at(1, at, "drag")
	touch_at(1, at, "up")
	check("nothing held after", t.held.is_empty() and c.held.is_empty() and c.active.is_empty())

	# --- assignment
	await drag(TouchPad.A, up)
	check("up: assignment page", gv.paused and gv.pages.depth() == 2, gv.pages.title_label.text)
	await shot("03-assign")
	gv.set_paused(false)
	gv.core.halt()
	c.assign("t:8", "k:%d" % KEY_SPACE)
	t.press(TouchPad.A, true)
	frames(gv, 2)
	check("A = SPACE", space_down.call() and not a_down.call())
	await shot("04-a-is-space")
	# two sources on one key: it stays down until the last lets go
	c.hold("k:%d" % KEY_SPACE, true)
	t.press(TouchPad.A, false)
	frames(gv, 2)
	var still: bool = space_down.call()
	c.hold("k:%d" % KEY_SPACE, false)
	frames(gv, 2)
	check("shared key", still and not space_down.call())
	c.set_turbo("t:8", true, 3)
	t.press(TouchPad.A, true)
	var keys := pattern(12, space_down)
	check("turbo on a key", keys.count("#") == 6 and "###..." in keys, keys)
	t.press(TouchPad.A, false)
	frames(gv, 2)
	check("turbo key let go", not space_down.call())
	c.set_turbo("t:8", false)
	c.set_cursor_keys("t:", true)
	t.set_pad_dirs([TouchPad.RIGHT])
	frames(gv, 2)
	check("directions = cursor keys", key_down(8, 7) and port() == 63)
	t.set_pad_dirs([])
	c.set_cursor_keys("t:", false)
	joy(JOY_BUTTON_LEFT_SHOULDER, true)
	c.assign("p:9", "k:%d" % KEY_F1)
	await msx_stick(gv)
	check("gamepad LB = F1", key_down(6, 5))
	joy(JOY_BUTTON_LEFT_SHOULDER, false)
	await msx_stick(gv)
	check("gamepad LB let go", not key_down(6, 5) and c.active.is_empty())
	c.assign("k:%d" % KEY_Q, "j:8")
	c.hold("k:%d" % KEY_Q, true)
	frames(gv, 2)
	check("keyboard Q = trigger A", a_down.call())
	c.hold("k:%d" % KEY_Q, false)

	# a key of the screen keyboard
	gv.use_gamepad(false)
	if gv.is_portrait():
		gv.console.show_panel("keys")
		await wait(3)
		c.set_turbo("s:%d" % KEY_SPACE, true, 2)
		c.assign("s:%d" % KEY_W, "k:%d" % KEY_UP)
		await shot("05-keyboard")
		var key: Button = gv.console.keys.filter(func(k): return k[1] == KEY_M)[0][0]
		await mouse_drag(key.get_global_rect().get_center(), down)
		check("key dragged down: turbo", c.turbo_of("s:%d" % KEY_M) > 0 and c.active.is_empty())
		await mouse_drag(key.get_global_rect().get_center(), up)
		check("key dragged up: page", gv.paused and gv.pages.depth() == 2, gv.pages.title_label.text)
		gv.set_paused(false)
		gv.core.halt()
		gv.console.show_panel("")
	else:
		print("controls: no body keyboard sideways")

	# --- this game only
	c.set_own(true)
	c.assign("t:0", "k:%d" % KEY_M)
	check("own: not shared", not (Omni.settings.get("buttons", {}) as Dictionary).has("t:0"))
	c.set_own(false)
	check("shared again", c.target("t:0") == "j:0" and c.target("t:8") == "k:%d" % KEY_SPACE)
	gv.set_paused(true)
	gv.pages.push(gv.controls_page())
	await shot("06-controls")
	gv.pages.push(ButtonPages.list_page(gv))
	await shot("07-list")
	gv.set_paused(false)
	gv.core.halt()
	c.reset_map()

	# --- Mega Drive pad
	c.set_type(Controls.MEGA6)
	frames(gv, 3)
	check("plugged", "joymega1" in gv.cmd("plug joyporta").result, gv.cmd("plug joyporta").result)
	check("idle", mega_read()[0] == 63, mega_read())
	await wait(3)
	await shot("08-mega6")
	var seen := {}
	for id in Controls.MEGA_NAMES:
		t.press(id, true)
		seen[Controls.MEGA_NAMES[id]] = str(mega_read())
		t.press(id, false)
	frames(gv, 1)
	var idle := str(mega_read())
	var different := {}
	for s in seen.values():
		different[s] = true
	check("8 buttons told apart", different.size() == 8 and not different.has(idle), seen)
	check_layout("layout")
	if not gv.is_portrait():
		var was: Variant = Omni.settings.get("landscape")
		Omni.settings["landscape"] = "fit"
		gv.handheld()
		await wait(3)
		await shot("08b-mega6-fit")
		check_layout("layout, full height picture")
		if was == null:
			Omni.settings.erase("landscape")
		else:
			Omni.settings["landscape"] = was
		gv.handheld()
	# a rewind and a loaded state keep the pad in and nothing stays down
	t.press(1, true)
	frames(gv, 2)
	gv.cmd("savestate controls_test")
	t.press(1, false)
	frames(gv, 2)
	gv.cmd("loadstate controls_test")
	frames(gv, 3)
	check("state: pad in, nothing held", "joymega1" in gv.cmd("plug joyporta").result and str(mega_read()) == idle, mega_read())
	# the recording holds the button again, with the pad staying in (B is on
	# trigger A's pin without turning pin 8, which a replay does not let us do)
	gv.cmd("debug write {PSG regs} 15 15")
	frames(gv, 2)
	var t0 := msx_time(gv)
	t.press(0, true)
	frames(gv, 60)
	t.press(0, false)
	frames(gv, 60)
	var off: bool = not a_down.call()
	gv.cmd("reverse goto %f" % (t0 + 0.5))
	frames(gv, 2)
	check("rewind: the recorded B is down", off and a_down.call(), port())
	gv.cmd("reverse truncatereplay")
	frames(gv, 2)
	check("taking over lets it go", not a_down.call() and str(mega_read()) == idle, mega_read())
	joy(JOY_BUTTON_START, true)
	await msx_stick(gv)
	check("gamepad START is the pad's", not gv.paused and c.active.has("j:3"))
	joy(JOY_BUTTON_START, false)
	await msx_stick(gv)
	joy(JOY_BUTTON_BACK, true)
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	check("gamepad SELECT opens the menu", gv.paused)
	joy(JOY_BUTTON_BACK, false)
	await root.get_tree().process_frame
	gv.set_paused(false)
	gv.core.halt()
	gv.use_gamepad(false)
	c.set_type(Controls.MEGA3)
	await wait(3)
	await shot("09-mega3")
	gv.exit_game()
	await wait(3)

	await start(g)
	check("remembered", gv.controls.type == Controls.MEGA3 and "joymega1" in gv.cmd("plug joyporta").result)
	gv.controls.set_type(Controls.JOYSTICK)
	frames(gv, 3)
	check("MSX joystick again", "msxjoystick1" in gv.cmd("plug joyporta").result)
	gv.exit_game()
	await wait(3)
	root.get_tree().quit()

# every button on the screen, apart from the others and the round keys
func check_layout(what: String) -> void:
	var t := gv.touch
	var fine := true
	for b in t.buttons:
		fine = fine and Rect2(Vector2.ZERO, t.size).encloses(Rect2(b.at - Vector2.ONE * b.r, Vector2.ONE * b.r * 2)) and t.hit(b.at) == b.id
		for o in t.buttons:
			fine = fine and (o == b or o.at.distance_to(b.at) >= (o.r + b.r) * 0.98)
		for other in [gv.menu_button, gv.rotate_button]:
			if other != null:
				var r: Rect2 = other.get_global_rect()
				fine = fine and b.at.distance_to(b.at.clamp(r.position, r.end)) >= b.r
	check(what, fine, t.buttons.map(func(b): return [b.name, b.at.round(), roundi(b.r)]))

func mouse_drag(at: Vector2, by: Vector2) -> void:
	await root.get_tree().create_timer(0.35).timeout
	for step in [[0.0, true], [0.5, null], [1.0, null], [1.0, false]]:
		var e: InputEventMouse = InputEventMouseMotion.new() if step[1] == null else InputEventMouseButton.new()
		if step[1] != null:
			e.button_index = MOUSE_BUTTON_LEFT
			e.pressed = step[1]
		e.button_mask = 0 if step[1] == false else MOUSE_BUTTON_MASK_LEFT
		e.position = gv.get_viewport().get_final_transform() * (at + by * step[0])
		e.global_position = e.position
		Input.parse_input_event(e)
		Input.flush_buffered_events()   # at once: the drawing here is slow, a drag must be quick
