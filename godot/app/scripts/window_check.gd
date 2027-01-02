class_name WindowCheck
extends Node
# 창 검사, on the performance page of a computer: pulls the window's corner by
# itself in each of the ways there are, changes its size, and tells how long
# the pictures took. A window that is slow on one computer only cannot be
# looked into anywhere else. On Windows a second copy of the app does the same
# with OpenGL instead of Direct3D (what the app uses there), or the other way
# round, in a user folder of its own.

const SECONDS := 2.0
const ASK := "--window-check="
static var result := ""

static func build(body: VBoxContainer, gv: GameView) -> void:
	body.add_child(UI.section("창이 느릴 때"))
	if gv.desktop.last_pull != "":
		body.add_child(UI.caption("마지막으로 창을 끌었을 때: " + gv.desktop.last_pull))
	body.add_child(UI.chips([
		UI.chip("창 검사 (30초)", false, func(): start(gv)),
		UI.chip("결과 복사", false, func():
			DisplayServer.clipboard_set(result)
			gv.pages.result("결과를 복사했습니다")) if result != "" else null].filter(func(c): return c != null)))
	body.add_child(UI.caption(result if result != "" else "창이 저절로 커졌다 작아집니다. 끝날 때까지 마우스를 놓아 두세요. 결과를 복사해서 보내 주시면 이 컴퓨터에서 느린 곳을 알 수 있습니다."))

# the file a second copy of the app writes to, "" in the first one
static func asked_for() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(ASK):
			return a.trim_prefix(ASK)
	return ""

static func start(gv: GameView) -> void:
	var c := WindowCheck.new()
	c.process_mode = Node.PROCESS_MODE_ALWAYS
	gv.add_child(c)
	var text: String = await c.measure(gv)
	if OS.get_name() == "Windows":
		gv.show_toast("%s로 한 번 더 재는 중" % ("OpenGL" if other_driver() == "opengl3" else "Direct3D"), 20.0)
		text += "\n" + await c.other()
	result = "OmniMSX %s\n%s" % [ProjectSettings.get_setting("application/config/version", ""), text]
	var f := FileAccess.open(Omni.user_dir + "/logs/window-check.txt", FileAccess.WRITE)
	if f != null:
		f.store_string(result)
		f.close()
	c.queue_free()
	gv.set_paused(true)
	gv.pages.push(gv.perf_page())
	gv.pages.result("창 검사를 마쳤습니다")

static func other_driver() -> String:
	return "opengl3" if RenderingServer.get_current_rendering_driver_name() == "opengl3_angle" else "opengl3_angle"

func other() -> String:
	var file := Omni.data_dir + "/window-check.txt"
	DirAccess.remove_absolute(file)
	var was := {}
	for e in [["OMNIMSX_HOME", Omni.data_dir + "/window-check"], ["OMNIMSX_NO_WINDOW", "1"]]:
		was[e[0]] = OS.get_environment(e[0])
		OS.set_environment(e[0], e[1])
	DirAccess.make_dir_recursive_absolute(Omni.data_dir + "/window-check")
	var args := ["--rendering-driver", other_driver()]
	if "--main-pack" in OS.get_cmdline_args():   # as the tests start it
		args = ["--main-pack", OS.get_cmdline_args()[OS.get_cmdline_args().find("--main-pack") + 1]] + args
	var id := OS.create_process(OS.get_executable_path(), args + ["--", ASK + file])
	for e in was:
		if was[e] == "":
			OS.unset_environment(e)
		else:
			OS.set_environment(e, was[e])
	for i in 80:
		await get_tree().create_timer(0.5).timeout
		if id <= 0 or not OS.is_process_running(id):
			break
	if id > 0 and OS.is_process_running(id):
		OS.kill(id)
	return FileAccess.get_file_as_string(file) if FileAccess.file_exists(file) else other_driver() + ": 재지 못했습니다"

# the second copy
static func second(app: Control) -> void:
	app.desktop.remember = false
	await app.get_tree().create_timer(0.5).timeout
	app.start_game({"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}, false)
	var gv: GameView = app.game_view
	for i in 600:
		await app.get_tree().process_frame
		if gv.core != null and gv.core.get_frame_count() > 60:
			break
	var c := WindowCheck.new()
	c.process_mode = Node.PROCESS_MODE_ALWAYS
	gv.add_child(c)
	var text: String = await c.measure(gv)
	var f := FileAccess.open(asked_for(), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	app.get_tree().quit()

func measure(gv: GameView) -> String:
	var d := gv.desktop
	var win := get_window()
	var s := win.current_screen
	var out := ["%s, 화면 %dx%d %.0f Hz %d%%" % [gv.graphics_text(), DisplayServer.screen_get_size(s).x, DisplayServer.screen_get_size(s).y, DisplayServer.screen_get_refresh_rate(s), roundi(DisplayServer.screen_get_dpi(s) / 0.96)]]
	if is_nan(DisplayServer.screen_get_refresh_rate(s)):
		out[0] = out[0].replace("nan Hz", "? Hz").replace("-?", "?")
	PageStack.took.clear()
	for i in 4:
		gv.set_paused(true)
		await rest(0.15)
		gv.pages.push(gv.menu.page("screen"))
		await rest(0.15)
	out.append("메뉴: " + PageStack.took_text())
	gv.set_paused(false)
	out.append("가만히: " + Desktop.gaps_text(await idle()))
	if not win.borderless or d.is_full():
		out.append("창 끌기: 제목줄이 있거나 전체 화면이라 재지 않음")
		return "\n".join(out)
	var before := Rect2i(win.position, win.size)
	d.set_window_size(DisplayServer.screen_get_usable_rect(s).size * 2 / 3)
	await rest(0.5)
	out.append("끌기, 새 방식: " + await drag(d, true))
	out.append("끌기, 예전 방식: " + await drag(d, false))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	out.append("끌기, 예전 방식 수직 동기 없이: " + await drag(d, false))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	var took := []
	for what in [func(): d.set_window_size(Vector2i(700, 560)), func(): d.set_window_size(Vector2i(900, 700)), d.toggle_full, d.toggle_full]:
		var t := Time.get_ticks_usec()
		what.call()
		var called := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		await get_tree().process_frame
		took.append("%d+%d" % [(called - t) / 1000, (Time.get_ticks_usec() - called) / 1000])
		await rest(0.5)
	out.append("크기 두 번, 전체 화면 켜고 끄기 (ms): " + ", ".join(took))
	win.size = before.size
	win.position = before.position
	return "\n".join(out)

func rest(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout

func idle() -> Array:
	var list := []
	var from := Time.get_ticks_usec()
	var last := from
	while last - from < 1000000:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		list.append((now - last) / 1000.0)
		last = now
	return list

func drag(d: Desktop, once: bool) -> String:
	var from := Time.get_ticks_usec()
	d.pretend = func() -> Vector2i:
		var t := (Time.get_ticks_usec() - from) / 1e6 / SECONDS * TAU
		return Vector2i(int(-180.0 * (1.0 - cos(t))), int(-120.0 * (1.0 - cos(t))))
	var t0 := Time.get_ticks_usec()
	d.begin_pull(DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT, once)
	var began := (Time.get_ticks_usec() - t0) / 1000.0
	while Time.get_ticks_usec() - from < SECONDS * 1e6:
		await get_tree().process_frame
	t0 = Time.get_ticks_usec()
	d.end_pull()
	var ended := (Time.get_ticks_usec() - t0) / 1000.0
	d.pretend = Callable()
	await rest(0.3)
	return "%s (시작 %.0f, 끝 %.0f ms)" % [Desktop.gaps_text(d.gaps), began, ended]
