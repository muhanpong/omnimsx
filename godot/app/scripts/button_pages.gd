class_name ButtonPages
extends RefCounted
# The menu pages of button assignment and turbo (Controls): 조작 › 버튼 배정,
# and the page a button dragged up opens.

const COMMON_KEYS := [KEY_SPACE, KEY_ENTER, KEY_ESCAPE, KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_M, KEY_N, KEY_Z, KEY_X]
const OTHER_KEYS := [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_F7, KEY_F8, KEY_HOME, KEY_INSERT, KEY_DELETE, KEY_TAB, KEY_BACKSPACE, KEY_CAPSLOCK,
	KEY_MINUS, KEY_EQUAL, KEY_COMMA, KEY_PERIOD, KEY_SLASH, KEY_SEMICOLON, KEY_APOSTROPHE, KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_BACKSLASH, KEY_QUOTELEFT]
const FLICKS := {"off": "끄기", "short": "짧게", "normal": "보통", "long": "길게"}

static func port_section(gv: GameView, body: VBoxContainer, title: String) -> void:
	var c := gv.controls
	body.add_child(UI.section(title))
	body.add_child(UI.chips(Controls.types().map(func(t): return UI.chip(Controls.TYPES[t], c.type == t, func():
		c.set_type(t)
		gv.pages.refresh()))))
	body.add_child(UI.caption("메가드라이브 패드(JoyMega)를 지원하는 게임이면 버튼을 모두 쓸 수 있습니다. 지원하지 않는 게임에서는 B와 C가 트리거 A와 B로 들어갑니다. 이 게임에만 기억합니다."))
	if c.type == Controls.MOUSE:
		body.add_child(UI.caption("게임 화면을 누르면 마우스가 MSX로 들어가고, F10(메뉴)이나 창 밖으로 나가면 돌아옵니다. 마우스를 쓰는 프로그램에서만 움직입니다."))

static func flick_section(gv: GameView, body: VBoxContainer, title: String) -> void:
	if gv.touch == null:
		return
	body.add_child(UI.caption("게임 중에 화면 버튼이나 키를 위로 끌면 배정, 아래로 끌면 터보 켜기·끄기, 터보가 켜진 버튼을 좌우로 끌면 빠르기입니다. 되돌아와서 놓으면 취소됩니다."))
	body.add_child(UI.section(title))
	body.add_child(UI.chips(FLICKS.keys().map(func(id): return UI.chip(FLICKS[id], Omni.settings.get("flick", "normal") == id, func():
		Omni.settings.flick = id
		Omni.save_settings()
		gv.pages.refresh()))))
	body.add_child(UI.caption("게임하다가 잘못 걸리면 길게, 잘 안 걸리면 짧게 해 주세요. 빠르게 끌 때만 걸리고, 방향을 누르고 있거나 연타하는 중에는 더 어렵게 걸립니다."))

static func state(c: Controls, src: String) -> String:
	var t := c.target(src)
	var kind := "" if t == "" else ("키 " if t.begins_with("k:") else "조이스틱 ")
	return kind + c.target_name(t) + (" · 터보 " + Controls.RATE_NAMES[c.turbo_of(src)] if c.turbo_of(src) > 0 else "")

static func build_who(gv: GameView, body: VBoxContainer, title: String) -> void:
	var c := gv.controls
	body.add_child(UI.section(title))
	body.add_child(UI.chips([
		UI.chip("모든 게임에 같이", not c.own, func():
			c.set_own(false)
			gv.pages.refresh()),
		UI.chip("이 게임만 따로", c.own, func():
			c.set_own(true)
			gv.pages.refresh())]))
	body.add_child(UI.caption("터보는 언제나 게임마다 따로 기억합니다."))

static func build_screen(gv: GameView, body: VBoxContainer, title: String) -> void:
	if gv.touch == null:
		return
	body.add_child(UI.section(title))
	dir_chips(gv, body, "t:")
	for b in gv.touch.buttons.duplicate():
		source_row(gv, body, "t:%d" % b.id, b.name)

static func build_gamepad(gv: GameView, body: VBoxContainer, title: String) -> void:
	body.add_child(UI.section(title))
	dir_chips(gv, body, "p:")
	for b in Controls.PAD_NAMES:
		if gv.gamepad == null or b != str(gv.gamepad.menu_button()):
			source_row(gv, body, "p:" + b, Controls.PAD_NAMES[b])

static func build_keyboard(gv: GameView, body: VBoxContainer, title: String) -> void:
	var c := gv.controls
	var keys := c.map.keys().filter(func(s): return s.left(2) in ["k:", "s:"])
	for s in c.turbo:
		if c.turbo[s] > 0 and s.left(2) in ["k:", "s:"] and not s in keys:
			keys.append(s)
	body.add_child(UI.section(title))
	for s in keys:
		source_row(gv, body, s, c.source_name(s))

static func build_reset(gv: GameView, body: VBoxContainer, title: String) -> void:
	if not gv.controls.map.is_empty():
		body.add_child(UI.button(title, func():
			gv.controls.reset_map()
			gv.pages.refresh()))

static func source_row(gv: GameView, body: VBoxContainer, src: String, name: String) -> void:
	body.add_child(UI.row(name, "", state(gv.controls, src), func(): gv.pages.push(target_page(gv, src, false))))

static func dir_chips(gv: GameView, body: VBoxContainer, pad: String) -> void:
	var on := gv.controls.cursor_keys(pad)
	body.add_child(UI.chips([
		UI.chip("방향 = 조이스틱", not on, func():
			gv.controls.set_cursor_keys(pad, false)
			gv.pages.refresh()),
		UI.chip("방향 = 커서 키", on, func():
			gv.controls.set_cursor_keys(pad, true)
			gv.pages.refresh())]))

# What src presses. from_game: opened by dragging the button, so a choice
# goes straight back to the game.
static func target_page(gv: GameView, src: String, from_game: bool) -> Dictionary:
	var out := {"title": gv.controls.source_name(src) + " 배정", "build": func(body: VBoxContainer):
		var c := gv.controls
		var now := c.target(src)
		var chip := func(t: String, text: String) -> Control:
			return UI.chip(text, now == t, func():
				c.assign(src, t)
				if from_game:
					gv.set_paused(false)
					gv.show_toast("%s → %s" % [c.source_name(src), c.target_name(t)])
				else:
					gv.pages.refresh())
		body.add_child(UI.section("누르면 들어가는 것: " + state(c, src)))
		var joy: Array = (Controls.MEGA_NAMES if c.mega() else Controls.JOY_NAMES).keys()
		body.add_child(UI.section("메가드라이브 패드" if c.mega() else "MSX 조이스틱"))
		body.add_child(UI.chips(joy.map(func(b): return chip.call("j:%d" % b, c.target_name("j:%d" % b)))))
		body.add_child(UI.section("자주 쓰는 MSX 키"))
		body.add_child(UI.chips(COMMON_KEYS.map(func(k): return chip.call("k:%d" % k, Controls.key_name(k)))))
		body.add_child(UI.section("터보"))
		var rates := [UI.chip("끄기", c.turbo_of(src) == 0, func():
			c.set_turbo(src, false)
			gv.pages.refresh())]
		for h in Controls.RATES:
			rates.append(UI.chip(Controls.rate_text(h), c.turbo_of(src) == h, func():
				c.set_turbo(src, true, h)
				gv.pages.refresh()))
		body.add_child(UI.chips(rates))
		body.add_child(UI.section("다른 MSX 키"))
		var letters := range(KEY_A, KEY_Z + 1).filter(func(k): return not k in COMMON_KEYS)
		body.add_child(UI.chips((OTHER_KEYS + range(KEY_0, KEY_9 + 1) + letters).map(func(k): return chip.call("k:%d" % k, Controls.key_name(k)))))
		body.add_child(UI.section("그 밖"))
		body.add_child(UI.chips([chip.call("", "아무것도 안 누름"), UI.chip("처음 배정으로", false, func():
			c.assign(src, c.default_target(src))
			gv.pages.refresh())]))}
	if not from_game:
		out["related"] = []   # the list is right under this page
	return gv.menu.page("button", out)

static func press_page(gv: GameView) -> Dictionary:
	return gv.menu.page("button-press", {"build": func(body: VBoxContainer):
		body.add_child(UI.label("연결한 키보드에서 바꿀 키를 누르세요.", 18))
		body.add_child(UI.caption("화면 키보드의 키는 게임 중에 위로 끌어서 바꿉니다."))
		var ear := KeyEar.new()
		ear.pressed.connect(func(code):
			gv.pages.back()
			gv.pages.push(target_page(gv, "k:%d" % code, false)))
		body.add_child(ear)})

class KeyEar extends Control:
	signal pressed(code: int)
	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and not event.echo and not event.keycode in [KEY_F10, KEY_BACK, KEY_NONE]:
			get_viewport().set_input_as_handled()
			pressed.emit.call_deferred(event.keycode)
