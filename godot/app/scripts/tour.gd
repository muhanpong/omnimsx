extends Node
# Screenshot tour for checks without a person (CI, cloud): walks the
# launcher, starts the first game (or the test cartridge), types, opens the
# in-game sheet and its pages, saves and loads a state, exits, and saves a
# PNG at each step into the given folder. Prints lines CI greps for.

var root: Node
var dir: String

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])
	print("shot ", name)

func frames(game_view: GameView, n: int) -> void:
	for i in n:
		game_view.core.run_frame()   # by hand: the game does not run by itself then
	if game_view.screen.texture == null:
		game_view.screen.texture = game_view.core.get_texture()

# a touch swipe up on a long list, then a touch that stops the fling
func swipe_test(ps: PageStack) -> void:
	var r := ps.scroll.get_global_rect()
	var x := r.position.x + r.size.x / 2.0
	var y0 := r.position.y + r.size.y * 0.8
	var t := InputEventScreenTouch.new()
	t.index = 0; t.position = Vector2(x, y0); t.pressed = true
	Input.parse_input_event(t)
	for i in 8:
		await root.get_tree().process_frame
		var d := InputEventScreenDrag.new()
		d.index = 0; d.position = Vector2(x, y0 - 40.0 * (i + 1))
		Input.parse_input_event(d)
	var u := InputEventScreenTouch.new()
	u.index = 0; u.position = Vector2(x, y0 - 320.0); u.pressed = false
	Input.parse_input_event(u)
	await root.get_tree().process_frame
	var after_drag := ps.scroll.scroll_vertical
	for i in 20:
		await root.get_tree().process_frame
	var mid := ps.scroll.scroll_vertical
	var t2 := InputEventScreenTouch.new()
	t2.index = 0; t2.position = Vector2(x, y0); t2.pressed = true
	Input.parse_input_event(t2)
	await root.get_tree().process_frame
	var stopped := ps.scroll.scroll_vertical
	for i in 10:
		await root.get_tree().process_frame
	t2.pressed = false
	Input.parse_input_event(t2)
	print("swipe: after drag %d, fling %d, stop %d -> %d, fling left %.0f" % [after_drag, mid, stopped, ps.scroll.scroll_vertical, ps.fling])
	ps.scroll.scroll_vertical = 0

# a made-up gamepad (device 5): what the MSX reads on joystick port 1 while
# buttons and the stick are held, the touch pad stepping aside, Start = menu
func joy(button: int, down: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.device = 5; e.button_index = button; e.pressed = down
	Input.parse_input_event(e)

func stick(x: float, y: float) -> void:
	for a in [[JOY_AXIS_LEFT_X, x], [JOY_AXIS_LEFT_Y, y]]:
		var e := InputEventJoypadMotion.new()
		e.device = 5; e.axis = a[0]; e.axis_value = a[1]
		Input.parse_input_event(e)

func thumb(gv: GameView, at: Vector2, how: String) -> void:
	var e: InputEvent
	if how == "drag":
		e = InputEventScreenDrag.new()
	else:
		e = InputEventScreenTouch.new()
		e.pressed = how == "down"
	e.index = 3
	e.position = gv.touch.pad_center + at
	gv.touch._input(e)

# the touch stick: the picture must follow every move of the thumb, and a
# thumb trembling on the border of two directions must not switch them
func touch_stick_test(gv: GameView) -> void:
	Omni.settings.pad = "stick"
	var t := gv.touch
	var r := t.pad_radius * 0.45
	var draws := [0]
	var count := func(): draws[0] += 1
	t.draw.connect(count)
	await RenderingServer.frame_post_draw
	thumb(gv, Vector2(r, 0), "down")
	var landed := (t.knob + t.slip).length() / r
	for i in 30:
		await root.get_tree().process_frame
	draws[0] = 0
	for i in 20:   # 20 degrees, all of them "right"
		thumb(gv, Vector2.RIGHT.rotated(deg_to_rad(i + 1.0)) * r, "drag")
		await root.get_tree().process_frame
	await RenderingServer.frame_post_draw
	var followed: int = draws[0]
	var changes := 0
	var was := t.pad_dir
	for i in 20:
		thumb(gv, Vector2.RIGHT.rotated(deg_to_rad(19.5 if i % 2 == 0 else 25.5)) * r, "drag")
		if t.pad_dir != was:
			changes += 1
			was = t.pad_dir
	var around := []
	for i in 8:
		thumb(gv, Vector2.RIGHT.rotated(i * PI / 4.0) * r, "drag")
		around.append(t.pad_dir == TouchPad.directions(Vector2.RIGHT.rotated(i * PI / 4.0)))
	thumb(gv, Vector2.ZERO, "up")
	var left := (t.knob + t.slip).length() / r
	var held := t.held.size()
	for i in 60:
		await root.get_tree().process_frame
	print("touch stick: lands from %.1f, redrawn %s, border changes %d, 8 directions %s, let go from %.1f to %.1f, held %d" % [
		landed, followed >= 18, changes, not false in around, left, (t.knob + t.slip).length() / r, held])
	# the smallest push that counts, and the dead zone setting
	var starts := []
	for dead in [0.15, 0.4]:
		Omni.settings.stick_dead = dead
		thumb(gv, Vector2.ZERO, "down")
		for i in 100:
			thumb(gv, Vector2(t.pad_radius * (i + 0.5) / 100.0, 0), "drag")
			if not t.pad_dir.is_empty():
				starts.append(i)
				break
		thumb(gv, Vector2.ZERO, "up")
	Omni.settings.erase("stick_dead")
	print("dead zone: starts at %s" % [starts])
	# floating: no direction on landing, off-centre landing does not matter,
	# and after a far push a short way back already turns round
	Omni.settings.pad = "float"
	var zone := t.float_zone()
	var land := zone.get_center() - t.pad_center + Vector2(-20, 25)
	thumb(gv, land, "down")
	var quiet := t.pad_dir.is_empty()
	thumb(gv, land + Vector2(-t.pad_radius * 0.17, 0), "drag")
	var first := t.pad_dir.duplicate()
	thumb(gv, land + Vector2(t.pad_radius * 1.5, 0), "drag")
	var far := t.pad_dir.duplicate()
	thumb(gv, land + Vector2(t.pad_radius * 0.9, 0), "drag")
	var back := t.pad_dir.duplicate()
	await shot("06j-float")
	thumb(gv, land, "up")
	Omni.settings.stick_dead = 0.5
	thumb(gv, land, "down")
	thumb(gv, land + Vector2(t.pad_radius * 0.65, 0), "drag")
	var wide := t.pad_dir == [TouchPad.RIGHT]
	thumb(gv, land, "up")
	Omni.settings.erase("stick_dead")
	for i in 60:
		await root.get_tree().process_frame
	print("floating stick: quiet %s, left %s, right %s, back %s, home %s, held %d, clear of B %s, dead zone 50 %s" % [
		quiet, first == [TouchPad.LEFT], far == [TouchPad.RIGHT], back == [TouchPad.LEFT],
		t.center == t.pad_center and t.base_slip == Vector2.ZERO, t.held.size(),
		t.hit(t.center_of(TouchPad.A)) == TouchPad.A and t.hit(t.center_of(TouchPad.B)) == TouchPad.B and not zone.has_point(t.center_of(TouchPad.B)), wide])
	Omni.settings.pad = "round"
	var parts := []
	for i in 8:
		var dir := Vector2.RIGHT.rotated(i * PI / 4.0)
		thumb(gv, dir * t.pad_radius * 0.7, "down")
		parts.append(t.pad_dir == TouchPad.directions(dir))
		if i == 7:
			await shot("06k-round")
		thumb(gv, dir * t.pad_radius * 0.7, "up")
	# the pillar in the middle: nothing on landing, a push off it counts, and
	# sliding back onto it lets go
	thumb(gv, Vector2(t.pad_radius * 0.27, 0), "down")
	var on_pillar := t.pad_dir.is_empty()
	thumb(gv, Vector2(t.pad_radius * 0.33, 0), "drag")
	var off_pillar := t.pad_dir == [TouchPad.RIGHT]
	thumb(gv, Vector2(t.pad_radius * 0.25, 0), "drag")
	var back_on := t.pad_dir.is_empty()
	await shot("06m-round-neutral")
	thumb(gv, Vector2.ZERO, "up")
	print("round pad: 8 directions %s, pillar neutral %s, off it %s, back on it %s, held %d" % [not false in parts, on_pillar, off_pillar, back_on, t.held.size()])
	t.draw.disconnect(count)
	Omni.settings.pad = "float"
	gv.set_paused(true)
	gv.pages.push(gv.controls_page())
	await shot("06l-controls")
	gv.pages.back()
	gv.set_paused(false)
	Omni.settings.pad = "dpad"

# PSG register 14, bits 0-5 (0 = pressed): up, down, left, right, A, B
func msx_stick(gv: GameView) -> String:
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	gv.gamepad.poll()
	frames(gv, 2)
	var v := int(gv.cmd("debug write {PSG regs} 15 [expr {[debug read {PSG regs} 15] & ~64}]; debug read {PSG regs} 14").result) & 63
	var out := ""
	for i in 6:
		if not v & (1 << i):
			out += "UDLRAB"[i]
	return out if out != "" else "-"

func gamepad_test(gv: GameView) -> void:
	var got := []
	for b in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_B, JOY_BUTTON_Y]:
		joy(b, true)
		got.append(await msx_stick(gv))
		joy(b, false)
	got.append(await msx_stick(gv))
	for v in [Vector2(1, 0), Vector2(0.7, -0.7), Vector2(0.2, 0.1)]:
		stick(v.x, v.y)
		got.append(await msx_stick(gv))
	stick(0, 0)
	print("gamepad: ", " ".join(got))
	if gv.touch != null:
		# default: lit up in portrait, out of the way sideways
		print("touch pad with gamepad: portrait %s, shown %s" % [gv.is_portrait(), gv.touch.visible])
		await shot("06h-gamepad")
		for style in ["dpad", "round", "stick", "float"]:
			Omni.settings.pad = style
			gv.set_gamepad_view("show")
			stick(0.7, -0.7)
			joy(JOY_BUTTON_A, true)
			await msx_stick(gv)
			await shot("06i-gamepad-lit-" + style)
		# the finger lets go of A, the gamepad still holds it
		gv.touch.press(TouchPad.A, true)
		gv.touch.press(TouchPad.A, false)
		var kept := await msx_stick(gv)
		gv.touch.press(TouchPad.B, true)
		stick(0, 0)
		joy(JOY_BUTTON_A, false)
		var finger := await msx_stick(gv)
		gv.touch.press(TouchPad.B, false)
		print("shared: gamepad %s, finger %s, none %s, lit %d" % [kept, finger, await msx_stick(gv), gv.touch.mirror.size()])
		Omni.settings.pad = "dpad"
		gv.set_gamepad_view("hide")
		var hidden := not gv.touch.visible
		var t := InputEventScreenTouch.new()
		t.index = 0; t.position = gv.screen.get_global_rect().get_center(); t.pressed = true
		Input.parse_input_event(t)
		await root.get_tree().process_frame
		await root.get_tree().process_frame
		print("touch pad: hidden by gamepad %s, back on touch %s" % [hidden, gv.touch.visible])
		t = t.duplicate()
		t.pressed = false
		Input.parse_input_event(t)
		gv.set_gamepad_view("auto")
	# Start with A still held: the menu opens and nothing stays pressed
	joy(JOY_BUTTON_A, true)
	await msx_stick(gv)
	joy(JOY_BUTTON_START, true)
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	var opened := gv.paused
	var left := gv.gamepad.held.size()
	joy(JOY_BUTTON_START, false)
	gv.pages.push(gv.controls_page())
	await shot("07b-controls")
	joy(JOY_BUTTON_A, false)
	joy(JOY_BUTTON_START, true)
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	joy(JOY_BUTTON_START, false)
	print("start: menu %s, held in menu %d, closed %s" % [opened, left, not gv.paused])
	await sheet_pad_test(gv)
	# unplugged while a direction is held: it is let go
	joy(JOY_BUTTON_DPAD_LEFT, true)
	var before: String = await msx_stick(gv)
	gv.gamepad.on_connection(5, false)
	frames(gv, 2)
	print("unplugged: held %s -> %d, touch pad back %s" % [before, gv.gamepad.held.size(), gv.touch == null or gv.touch.visible])
	joy(JOY_BUTTON_DPAD_LEFT, false)
	await root.get_tree().process_frame
	gv.use_gamepad(false)

# turning the phone: the picture, controls and menu lay themselves out for
# the new direction, nothing stays pressed, and the choice is remembered
func rotate_test(gv: GameView) -> void:
	if gv.rotate_button == null or gv.touch == null:
		return
	var view := Rect2()
	for i in 2:
		gv.touch.press(TouchPad.A, true)
		gv.touch.set_pad_dirs([TouchPad.RIGHT])
		gv.rotate_button.pressed.emit()
		for f in 6:
			await root.get_tree().process_frame
		view = Rect2(Vector2.ZERO, gv.size)
		var fits := true
		for c in [gv.screen, gv.rotate_button, gv.menu_button]:
			fits = fits and view.encloses(c.get_global_rect())
		var clear := true   # buttons on no other control
		for b in [gv.rotate_button, gv.menu_button]:
			var r: Rect2 = b.get_global_rect()
			for c in [[gv.touch.center_of(TouchPad.A), gv.touch.button_radius], [gv.touch.center_of(TouchPad.B), gv.touch.button_radius], [gv.touch.pad_center, gv.touch.pad_radius]]:
				var near: Vector2 = c[0].clamp(r.position, r.end)
				clear = clear and near.distance_to(c[0]) >= c[1]
			clear = clear and not gv.screen.get_global_rect().intersects(r)
		clear = clear and not gv.rotate_button.get_global_rect().intersects(gv.menu_button.get_global_rect())
		print("rotate: %s %dx%d, fits %s, clear %s, held %d, msx %s" % [Omni.orientation(), gv.size.x, gv.size.y, fits, clear, gv.touch.held.size(), await msx_stick(gv)])
		await shot("06r-rotate-%d-%s" % [i + 1, Omni.orientation()])
	# with the menu open: it stays open and fits, on the page it was on
	gv.set_paused(true)
	gv.pages.push(gv.screen_page())
	gv.turn_screen()
	for f in 6:
		await root.get_tree().process_frame
	print("rotate in menu: open %s, page %s, fits %s" % [gv.paused, gv.pages.title_label.text, Rect2(Vector2.ZERO, gv.size).encloses(gv.sheet.get_global_rect())])
	await shot("07r-menu-" + Omni.orientation())
	gv.pages.back()
	await shot("07s-menu-" + Omni.orientation())
	gv.turn_screen()
	gv.set_paused(false)
	for f in 6:
		await root.get_tree().process_frame
	gv.pick_orientation("auto")
	var saved: Dictionary = Omni.load_json(Omni.ui_path("settings.json"), {})
	print("rotate saved: ", saved.get("orientation"))

# --- jog shuttle ---------------------------------------------------------------

# the core starts on its own thread; the first time it unpacks its files
func started(gv: GameView) -> void:
	var t0 := Time.get_ticks_msec()
	var until := t0 + 300000   # an iOS Simulator without a GPU is slow
	while not gv.running and not gv.diag_shown and Time.get_ticks_msec() < until:
		await root.get_tree().process_frame
	print("core started: %s after %d ms" % [gv.running, Time.get_ticks_msec() - t0])

# the app held up for 0.3 seconds: the game and its sound go on; paused it stops
func own_thread_test(gv: GameView) -> void:
	gv.set_process(true)
	await wait(5)
	var n: int = gv.core.get_frame_count()
	OS.delay_msec(300)
	var on: int = gv.core.get_frame_count() - n
	gv.set_process(false)
	gv.core.halt()
	await wait(1)
	n = gv.core.get_frame_count()
	OS.delay_msec(300)
	print("own thread: goes on %s (%d frames), halts %s" % [on >= 8 and on <= 22, on, gv.core.get_frame_count() == n])

# the jog shuttle's jumps are done on the core's thread: until it is there
func arrived(jog: JogShuttle) -> void:
	var until := Time.get_ticks_msec() + 5000
	while (jog.moving or jog.waiting != "") and Time.get_ticks_msec() < until:
		await root.get_tree().process_frame

# events come in window pixels, the UI may be scaled up
func on_window(p: Vector2) -> Vector2:
	return root.get_viewport().get_screen_transform() * p

func finger(at: Vector2, down: bool, index := 3) -> void:
	var t := InputEventScreenTouch.new()
	t.index = index; t.position = on_window(at); t.pressed = down
	Input.parse_input_event(t)

func wait(n: int) -> void:
	for i in n:
		await root.get_tree().process_frame

# pushes the handle by so many pixels, finger still on it
func roll(gv: GameView, px: float, steps := 6) -> void:
	var at := gv.jog.track().get_center()
	finger(at, true)
	await wait(1)
	for i in steps:
		var d := InputEventScreenDrag.new()
		d.index = 3; d.position = on_window(at + Vector2(px * (i + 1) / steps, 0))
		Input.parse_input_event(d)
		await wait(2)

func lift(gv: GameView, px: float) -> void:
	finger(gv.jog.track().get_center() + Vector2(px, 0), false)
	await wait(2)

func msx_time(gv: GameView) -> float:
	return float(gv.cmd("machine_info time").result)

# what the MSX reads on joystick port 1, also while a recording plays
func port_a(gv: GameView) -> int:
	return int(gv.cmd("debug read joystickports 0").result) & 63

func note(what: String, ok: bool, detail := "") -> void:
	print("jog %s: %s %s" % ["ok" if ok else "FAIL", what, detail])

# back, forward, the recording playing again, taking over, ahead of now
func jog_test(gv: GameView) -> void:
	if gv.jog == null or gv.touch == null:
		return
	var jog := gv.jog
	gv.set_process(false)
	frames(gv, 60)
	gv.touch.press(TouchPad.A, true)
	frames(gv, 30)
	var held_at := msx_time(gv)   # the middle of that second
	frames(gv, 30)
	gv.touch.press(TouchPad.A, false)
	frames(gv, 240)
	gv.set_process(true)
	await wait(3)
	var t0 := msx_time(gv)
	var px := 1.0 / jog.per_px()  # pixels for a second
	# into the second A was held; a slow machine took longer to get here
	var far_back := t0 - held_at
	await roll(gv, -far_back * px)
	await arrived(jog)
	var t1 := msx_time(gv)
	note("back", absf(t0 - t1 - far_back) < 0.3, "%.2f -> %.2f" % [t0, t1])
	note("recorded button is back", port_a(gv) == 47, str(port_a(gv)))
	await wait(10)
	note("held still while touched", absf(msx_time(gv) - t1) < 0.03, "%.2f" % msx_time(gv))
	await shot("06j-jog-back-" + ("portrait" if gv.is_portrait() else "landscape"))
	await lift(gv, -4.5 * px)
	await wait(20)
	note("plays again after letting go", jog.past and msx_time(gv) > t1 and jog.end >= t0, "%.2f of %.2f" % [msx_time(gv), jog.end])
	await shot("06k-jog-replay-" + ("portrait" if gv.is_portrait() else "landscape"))
	# previews while held, the full jump once let go
	note("springs back", jog.x == 0.0, "%.1f" % jog.x)
	await roll(gv, -2.6 * px)
	note("handle follows the finger", absf(jog.x + 2.6 * px) < 1.0, "%.1f" % jog.x)
	await root.get_tree().create_timer(0.3).timeout
	note("held: a preview of that moment", absf(jog.current - jog.target) < 0.001 and not jog.moving and jog.rough, "%.2f of %.2f" % [jog.current, jog.target])
	await lift(gv, -2.6 * px)
	await arrived(jog)
	note("let go: exact", not jog.rough)
	await wait(30)
	# held while the game cannot go back: it moves, and says why
	jog.collecting = false
	await wait(1)
	var t3 := msx_time(gv)
	await roll(gv, 40)
	note("refused: moves and says why", absf(jog.x - 40) < 1.0 and jog.refused != "" and msx_time(gv) > t3, jog.refused)
	await shot("06m-jog-refused")
	await lift(gv, 40)
	jog.collecting = true
	# with a mouse
	await wait(30)
	for e in [[true, 0], [null, -30], [false, -30]]:
		var m: InputEvent = InputEventMouseMotion.new() if e[0] == null else InputEventMouseButton.new()
		if e[0] != null:
			m.button_index = MOUSE_BUTTON_LEFT
			m.pressed = e[0]
		m.position = on_window(jog.track().get_center() + Vector2(e[1], 0))
		Input.parse_input_event(m)
		await wait(2)
	note("mouse moves it too", jog.finger == -1 and jog.past, "%.2f" % jog.target)
	# the shuttle: to the end of its way, it winds until the history ends
	await wait(30)
	await roll(gv, -jog.reach())
	var gear := jog.gear
	await shot("06n-shuttle-back-" + ("portrait" if gv.is_portrait() else "landscape"))
	var until := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < until and jog.target > maxf(jog.begin, jog.end - JogShuttle.WINDOW):
		await wait(1)
	note("shuttle back, 8 times, to the start", gear == -8 and jog.target == maxf(jog.begin, jog.end - JogShuttle.WINDOW), "%.2f" % jog.target)
	await lift(gv, -jog.reach())
	await wait(40)
	var slow := jog.reach() * 0.6
	await roll(gv, slow)
	var at0 := jog.target
	var ms0 := Time.get_ticks_msec()
	await root.get_tree().create_timer(0.8).timeout
	var rate := (jog.target - at0) * 1000.0 / (Time.get_ticks_msec() - ms0)
	note("shuttle forward, 2 times", jog.gear == 2 and absf(rate - 2.0) < 0.3, "%.2f" % rate)
	await lift(gv, slow)
	await wait(40)
	await roll(gv, jog.reach())   # further than now: to now, then ahead
	# by the clock of the machine, not ours: a CI runner draws few frames a second
	until = Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < until and (jog.past or msx_time(gv) <= t0 + 0.5):
		await wait(1)
	var from := msx_time(gv)
	until = Time.get_ticks_msec()
	await root.get_tree().create_timer(1.0).timeout
	var pace := (msx_time(gv) - from) * 1000.0 / (Time.get_ticks_msec() - until)
	# how close it gets to 8 depends on this computer; more would be wrong
	note("runs ahead, not over its speed", pace > 0.0 and pace < 9.0, "%.1f times" % pace)
	await shot("06o-shuttle-ahead")
	note("forward past now", not jog.past and msx_time(gv) > t0 + 0.5, "%.2f" % msx_time(gv))
	await lift(gv, jog.reach())
	await arrived(jog)
	note("stops winding at once", not jog.busy() and jog.gear == 0)
	print("jog timing: ", jog.summary())
	await wait(20)
	var t2 := msx_time(gv)
	if jog.small:
		jog.jump(-1)   # has no end keys
	else:
		finger(jog.end_rect(-1).get_center(), true)
		await wait(2)
		finger(jog.end_rect(-1).get_center(), false)
	await wait(2)
	await arrived(jog)
	note("end key: 5 seconds back", absf(t2 - msx_time(gv) - 5.0) < 0.6, "%.2f" % msx_time(gv))
	gv.touch.press(TouchPad.UP, true)
	await wait(8)
	var held := port_a(gv)
	var ends := jog.read_times() and jog.end < t2 - 3.0
	note("a press takes over", not jog.past and held == 62 and ends, "port %d, end %.2f" % [held, jog.end])
	await shot("06l-jog-taken-over")
	gv.touch.press(TouchPad.UP, false)
	await wait(8)
	note("and lets go", port_a(gv) == 63)
	await roll(gv, -40)
	await lift(gv, -40)
	gv.set_paused(true)
	note("menu opens at that moment", not jog.past and gv.cmd("dict get [reverse status] status").result == "enabled")
	gv.pages.push(gv.controls_page())
	await shot("07j-controls")
	var small := gv.screen.size
	gv.set_jog(false)
	note("hidden", not jog.visible and gv.cmd("dict get [reverse status] status").result == "disabled" and (gv.is_portrait() or Picture.fit_height() or gv.screen.size.y >= small.y))
	gv.set_jog(true)
	gv.set_paused(false)
	gv.cmd("savestate " + gv.game.key + "_jog")
	note("history again after loading", gv.cmd("loadstate " + gv.game.key + "_jog").ok and jog.collecting and gv.cmd("dict get [reverse status] status").result == "enabled")
	DirAccess.remove_absolute(Omni.user_dir + "/savestates/" + gv.game.key + "_jog.oms")
	if gv.is_portrait():
		var free := true
		for which in ["keys", "menu", ""]:
			gv.console.show_panel(which)
			await wait(4)
			if jog.visible:
				free = free and not jog.rect.intersects(gv.console.strip.get_global_rect()) and not jog.rect.intersects(gv.bezel.get_global_rect())
			print("jog with panel '%s': shown %s, panel ends %.0f, pad starts %.0f" % [which, jog.visible, gv.console.panel.get_global_rect().end.y if which != "" else 0.0, gv.touch.top_y()])
		note("clear of its neighbours", free)
	gv.set_process(false)

func tap(button: int) -> void:
	joy(button, true)
	await root.get_tree().process_frame
	joy(button, false)
	for i in 4:
		await root.get_tree().process_frame

func trigger(axis: int) -> void:
	for v in [1.0, 0.0]:
		var e := InputEventJoypadMotion.new()
		e.device = 5; e.axis = axis; e.axis_value = v
		Input.parse_input_event(e)
		for i in 4:
			await root.get_tree().process_frame

func on_text() -> String:
	var t: Control = root.pad_nav.target
	if not is_instance_valid(t) or not root.pad_nav.ring.visible:
		return "-"
	if t is Button and t.text != "":
		return t.text
	var labels := t.find_children("*", "Label", true, false)
	return labels[0].text if not labels.is_empty() else t.get_class()

func ring_in_view(ps: PageStack) -> bool:
	return ps.scroll.get_global_rect().grow(2).encloses(root.pad_nav.target.get_global_rect())

# the launcher by gamepad: ring, related row, long list, back to its place
func launcher_pad_test(launcher: Launcher) -> void:
	var ps := launcher.pages
	var log := []
	await tap(JOY_BUTTON_DPAD_DOWN)      # only shows the ring
	log.append(on_text())
	await tap(JOY_BUTTON_DPAD_DOWN)
	log.append(on_text())
	await shot("01b-pad-library")
	await tap(JOY_BUTTON_RIGHT_SHOULDER)
	await tap(JOY_BUTTON_RIGHT_SHOULDER)
	var related := on_text()
	log.append(related)
	await tap(JOY_BUTTON_A)
	log.append("page " + ps.title_label.text)
	await tap(JOY_BUTTON_LEFT_SHOULDER)
	log.append("back at " + on_text() + (" (same)" if on_text() == related else " (moved)"))
	print("pad launcher: ", " | ".join(log))
	launcher.ext_group = "all"
	ps.push(launcher.extension_page(launcher.defaults_game()))
	for i in 4:
		await root.get_tree().process_frame
	var seen := ring_in_view(ps)
	for i in 12:
		await tap(JOY_BUTTON_DPAD_DOWN)
		seen = seen and ring_in_view(ps)
	var s0 := ps.scroll.scroll_vertical
	await trigger(JOY_AXIS_TRIGGER_RIGHT)
	seen = seen and ring_in_view(ps)
	var s1 := ps.scroll.scroll_vertical
	await shot("04c-pad-list")
	await trigger(JOY_AXIS_TRIGGER_LEFT)
	seen = seen and ring_in_view(ps)
	print("pad list: steps scrolled %s, RT on %s, LT back %s, ring in view %s" % [s0 > 0, s1 > s0, ps.scroll.scroll_vertical < s1, seen])
	await tap(JOY_BUTTON_B)
	if not Omni.library.is_empty():
		ps.reset(launcher.library_page())
		await tap(JOY_BUTTON_X)
		await tap(JOY_BUTTON_DPAD_RIGHT)
		await shot("01c-pad-hold")
		var opened := Hold.active
		await tap(JOY_BUTTON_B)
		print("pad hold row: opened %s, closed %s, still on library %s" % [opened, not Hold.active, ps.depth() == 1])
	root.pad_nav.on = false
	ps.reset(launcher.library_page())

# the game page of a file with a long name: the title flows by with the whole
# file name, a short or renamed one behaves as a title
func long_title_test() -> void:
	var long := "Tour Long Title - The Second Quest of the Knight in the Castle of Ten Thousand Doors and Many More Rooms (1987) (Some Company) (Japan) [English translation].rom"
	var path := Omni.user_dir + "/share/software/roms/" + long
	FileAccess.open(path, FileAccess.WRITE).store_buffer(FileAccess.get_file_as_bytes("res://content/hello.rom"))
	Omni.scan_library()
	var g: Dictionary = Omni.library.filter(func(x): return x.file_title == long.get_basename())[0]
	var ps: PageStack = root.launcher.pages
	var m := ps.title_label
	ps.reset(root.launcher.library_page())
	await shot("18-long-title-library")
	var still := not m.flowing
	ps.push(root.launcher.game_page(g))
	await shot("18-long-title-start")
	var whole := m.flowing and m.first.text == long and m.first.position.x == 0.0
	# to the end of the name
	m.time = Marquee.REST + (m.first.size.x - m.size.x) / Marquee.SPEED
	await shot("18-long-title-end")
	var moved := m.first.position.x < 0.0
	# at the end of the round the second copy is where the first one starts
	m.time = Marquee.REST + m.stride() / Marquee.SPEED
	m.place()
	var joins := absf(m.second.position.x) < 0.5
	g.title = "짧은 이름"
	ps.refresh()
	await shot("18-long-title-renamed")
	print("long title: library still %s, whole name %s, moves %s, joins %s, renamed still %s" % [still, whole, moved, joins, not m.flowing and m.first.text == "짧은 이름"])
	ps.reset(root.launcher.library_page())
	Omni.delete_game(g)

# the game sheet by gamepad: Start, move, a page and back, 계속하기 with A,
# which must not reach the MSX as trigger A
func sheet_pad_test(gv: GameView) -> void:
	await tap(JOY_BUTTON_START)
	var log := [on_text()]
	await tap(JOY_BUTTON_DPAD_RIGHT)
	log.append(on_text())
	await shot("07c-pad-sheet")
	for i in 4:
		await tap(JOY_BUTTON_RIGHT_SHOULDER)
	log.append(on_text().get_slice(" ·", 0))
	await tap(JOY_BUTTON_A)
	log.append("page " + gv.pages.title_label.text)
	await tap(JOY_BUTTON_B)
	log.append(on_text().get_slice(" ·", 0))
	for i in 6:
		await tap(JOY_BUTTON_DPAD_UP)
	for i in 6:   # the row is longer sideways
		if on_text() != "계속하기":
			await tap(JOY_BUTTON_DPAD_LEFT)
	log.append(on_text())
	joy(JOY_BUTTON_A, true)
	log.append("playing" if not (await playing_after(gv)) else "still paused")
	log.append("msx " + await msx_stick(gv))
	joy(JOY_BUTTON_A, false)
	await msx_stick(gv)
	joy(JOY_BUTTON_A, true)
	log.append("msx " + await msx_stick(gv))
	joy(JOY_BUTTON_A, false)
	await msx_stick(gv)
	print("pad sheet: ", " | ".join(log))

func playing_after(gv: GameView) -> bool:
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	return gv.paused

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(dir)
	var launcher: Launcher = root.launcher
	var drop := OS.get_environment("OMNIMSX_TOUR_DROP")
	if drop != "":
		var t0 := Time.get_ticks_msec()
		root.on_drop(PackedStringArray(drop.split("|")))
		await Omni.files_received
		print("drop: ", launcher.notice.text, " (%d ms)" % (Time.get_ticks_msec() - t0))
		launcher.pages.reset(launcher.library_page())
	await shot("01-library")
	await launcher_pad_test(launcher)
	var g: Dictionary = {"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}
	if not Omni.library.is_empty():
		g = Omni.library[0]
		var machine := OS.get_environment("OMNIMSX_TOUR_MACHINE")
		if machine == "" and Omni.android != null:
			machine = Omni.android.startExtra("omnimsx_machine")
		if machine != "":
			var rec := Omni.game_record(g.key)
			rec["machine"] = machine
			Omni.save_game_record(g.key, rec)
		launcher.pages.push(launcher.game_page(g))
		await shot("02-game-page")
		launcher.pages.push(launcher.machine_page(g))
		await shot("03-machines")
		await swipe_test(launcher.pages)
		launcher.pages.back()
		launcher.pages.push(launcher.extension_page(g))
		await shot("04-extensions")
		await swipe_test(launcher.pages)
		launcher.pages.reset(launcher.library_page())
		# defaults: a game without its own machine follows the default
		var dg := launcher.defaults_game()
		Omni.save_game_record(dg.key, {"exts": ["ESE_SCC"]})
		print("defaults: exts of a fresh game ", Omni.exts_of({}), ", own [] ", Omni.exts_of({"exts": []}))
		launcher.pages.push(launcher.defaults_page())
		await shot("04b-defaults")
		Omni.save_game_record(dg.key, {})
		launcher.pages.reset(launcher.library_page())
	launcher.pages.push(launcher.sysrom_page())
	await shot("05-sysroms")
	launcher.pages.reset(launcher.library_page())

	root.start_game(g, false)
	var gv: GameView = root.game_view
	# the core starts on its own thread; the game view shows "preparing" meanwhile
	await started(gv)
	gv.set_process(false)
	if not gv.running:
		print("tour: core did not start")
		root.get_tree().quit(1)
		return
	var t0 := Time.get_ticks_usec()
	frames(gv, 300)
	print("avg retro_run: %.2f ms/frame" % ((Time.get_ticks_usec() - t0) / 300.0 / 1000.0))
	for ch in OS.get_environment("OMNIMSX_TYPE"):
		var k := OS.find_keycode_from_string(ch.to_upper()) if ch != " " else KEY_SPACE
		gv.core.key_event(k, true)
		frames(gv, 3)
		gv.core.key_event(k, false)
		frames(gv, 3)
	frames(gv, 600 if not g.files.is_empty() else 30)
	await shot("06-game")
	print("audio stats: ", gv.core.get_audio_stats())
	# a PSG tone on channel A: the peak must rise above 0
	print("psg: ", gv.cmd("debug write {PSG regs} 0 100; debug write {PSG regs} 7 0xBE; debug write {PSG regs} 8 15").ok)
	frames(gv, 30)
	print("audio stats tone: ", gv.core.get_audio_stats())
	gv.cmd("debug write {PSG regs} 8 0")
	for c in ["sound_driver", "mute", "master_volume", "frequency"]:
		print("audio %s = %s" % [c, gv.cmd("set " + c).result])
	if gv.touch:
		gv.touch.press(TouchPad.A, true)
		gv.touch.set_pad_dirs([TouchPad.RIGHT])
		await shot("06b-play-pressed")
		gv.touch.release_all()
		if gv.console != null:
			gv.console.show_panel("menu")
			await shot("06e-body-menu")
			gv.console.show_panel("keys")
			await shot("06f-body-keys")
			gv.console.show_panel("")
		Omni.settings.pad = "stick"
		gv.touch.set_pad(gv.touch.pad_center + Vector2(60, -60))
		await shot("06g-stick")
		gv.touch.release_all()
		await touch_stick_test(gv)
	await own_thread_test(gv)
	await jog_test(gv)
	await rotate_test(gv)
	await gamepad_test(gv)
	for h in gv.menu_button.get_children():
		if h is Hold:
			h.press_pos = gv.menu_button.get_global_rect().get_center()
			h.open()
			await shot("06c-hold-bar")
			if h.bar:
				h.highlight(h.bar.get_child(0).get_global_rect().get_center())
			await shot("06d-hold-pick")
			h.close()
	for c in ["openmsx_info version", "machine_info config_name", "list_extensions"]:
		var res: Dictionary = gv.cmd(c)
		print("cmd %s -> ok=%s %s" % [c, res.ok, str(res.result).substr(0, 120).replace("\n", " | ")])
	gv.set_paused(true)
	gv.do_save()
	print("save: ", gv.status_label.text)
	await shot("07-menu")
	gv.pages.push(gv.media_page())
	await shot("08-media")
	gv.pages.push(gv.media.slot_page(Media.slot("cartb")))
	await shot("08c-slot-b")
	gv.pages.back()
	if not gv.game_cart().is_empty():
		gv.set_mapper(gv.game_cart().slot, "ASCII8")
		print("mapper set: ", gv.game_cart().mapper, " remembered ", Omni.game_record(gv.game.key).get("romtype"))
		gv.pages.push(gv.mapper_page(gv.game_cart().slot))
		await shot("08b-mapper")
		gv.set_mapper(gv.game_cart().slot, "")
		print("mapper auto: ", gv.game_cart().mapper)
		gv.pages.reset(gv.root_page())
		gv.pages.push(gv.media_page())
	gv.pages.back()
	gv.pages.push(gv.screen_page())
	Omni.settings.screen = "scanline"
	gv.apply_screen_mode()
	gv.pages.refresh()
	await shot("09-screen")
	gv.set_paused(false)
	await shot("10-scanline")
	Omni.settings.screen = "sharp"
	gv.apply_screen_mode()
	var loaded: Dictionary = gv.cmd("loadstate " + gv.quick_name())
	print("load ok: ", loaded.ok, ", state on disk: ", gv.has_state(gv.quick_name()))
	# extensions live: plug one in and out from the menu
	gv.set_paused(true)
	gv.pages.push(gv.machine_page())
	gv.set_extension("ESE_SCC", true)
	print("live ext on: ", "ESE_SCC" in gv.running_extensions())
	gv.pages.push(gv.machine_page())
	await shot("12-ingame-machine")
	gv.set_extension("ESE_SCC", false)
	print("live ext off: ", not "ESE_SCC" in gv.running_extensions())
	gv.pages.push(gv.add_extension_page())
	await shot("13-add-extension")
	gv.pages.back()
	gv.pages.push(gv.audio_page())
	await shot("14-audio")
	gv.pages.push(gv.perf_page())
	print("perf: ", gv.perf_summary())
	# the sound on its own thread, stays on for the rest of the tour
	for on in [false, true]:
		gv.set_sound_thread(on)
		gv.set_paused(false)
		gv.set_process(true)
		await root.get_tree().create_timer(1.0).timeout
		gv.set_process(false)
		gv.set_paused(true)
		gv.perf_by_sound[on] = gv.perf_summary()
		print("sound thread: ", gv.cmd("set sound_thread").result, " ", gv.perf_by_sound[on])
	gv.pages.reset(gv.root_page())
	gv.pages.push(gv.perf_page())
	await shot("18-perf")
	# a second video chip: VDP output switch (V99x8 / V9990)
	gv.set_extension("gfx9000", true)
	gv.set_source("GFX9000")
	print("vdp switch: ", gv.video_sources(), " now ", gv.current_source())
	gv.pages.reset(gv.root_page())
	gv.pages.push(gv.screen_page())
	await shot("17-vdp-output")
	gv.set_source("MSX")
	gv.set_extension("gfx9000", false)
	gv.set_paused(false)
	gv.exit_game()
	await root.get_tree().process_frame
	await shot("11-library-after")
	print("autosave exists: ", Omni.has_autosave(g.key))
	# a second game in the same process, with more cartridges than slots:
	# the app adds a slot expander
	var rec := Omni.game_record(g.key)
	rec["exts"] = ["ESE_SCC", "megaram"]
	Omni.save_game_record(g.key, rec)
	launcher.pages.push(launcher.extension_page(g))
	await shot("15-extensions-in-use")
	launcher.pages.reset(launcher.library_page())
	root.start_game(g, false)
	gv = root.game_view
	await started(gv)
	print("second start: ", gv.running)
	if gv.running:
		frames(gv, 30)
		print("second start extensions: ", " ".join(gv.running_extensions()))
		gv.exit_game()
	rec.erase("exts")
	Omni.save_game_record(g.key, rec)
	await root.get_tree().process_frame
	# library editing: rename, hide and bring back, delete
	var dummy := Omni.user_dir + "/share/software/roms/Tour Delete.rom"
	DirAccess.make_dir_recursive_absolute(dummy.get_base_dir())
	FileAccess.open(dummy, FileAccess.WRITE).store_buffer(FileAccess.get_file_as_bytes("res://content/hello.rom"))
	Omni.scan_library()
	var dg: Dictionary = Omni.library.filter(func(x): return x.file_title == "Tour Delete")[0]
	var drec := Omni.game_record(dg.key)
	drec["title"] = "다른 이름"
	Omni.save_game_record(dg.key, drec)
	Omni.scan_library()
	print("rename: ", Omni.library.any(func(x): return x.title == "다른 이름"))
	drec["hidden"] = true
	Omni.save_game_record(dg.key, drec)
	Omni.scan_library()
	print("hide: ", Omni.hidden_games.size() == 1 and not Omni.library.any(func(x): return x.key == dg.key))
	launcher.pages.reset(launcher.library_page())
	await shot("16-library-hidden")
	dg = Omni.hidden_games[0]
	Omni.delete_game(dg)
	print("delete: ", not FileAccess.file_exists(dummy) and Omni.hidden_games.is_empty())
	await long_title_test()
	# blank media (saving on them needs a real machine's ROMs: media_tour.gd)
	var kinds := []
	for b in Media.BLANKS:
		var blank := Media.create_blank(b[0], "시험")
		kinds.append("%s %s %d" % [b[0], Omni.kind_of(blank), FileAccess.get_size(blank) if blank != "" else 0])
		if blank != "":
			Omni.delete_files([blank])
	print("blank media: ", ", ".join(kinds))
	print("tour done")
	root.get_tree().quit()
