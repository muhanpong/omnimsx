class_name ControlStrip
extends Control
# One thin row under the picture, on a computer (Arthur 12-25, after WebMSX's
# icons): what is in the machine on the left, time in the middle, sound,
# screen and menu on the right. The keys are lamps too: dim is empty, amber
# is a drive at work, white is switched on. No bubbles and no lists: what a
# key does is written in the row itself, and pages open in the menu.
#
# In a window the row has its own place below the picture. On the full screen
# it lies over the picture's lower edge and comes and goes with the pointer
# (Desktop.rest).

const HEIGHT := 40.0
const KEY := 32.0
const GAP := 4.0
const PAD := 8.0
const WIDE := 640.0       # from here on empty slots are shown too, and time is in the middle
const HINT_LEAST := 56.0  # less room than this: no words
const DRIVE_POLL := 0.25  # s between two looks at the drive's lamp
const SLOT_POLL := 1.0    # and at what is in the slots

var gv: GameView
var left := row()         # disk, cartridges, tape
var picks := row()        # in their place: one key per disk
var middle := row()
var right := row()
var hint := row()
var hint_text: Label
var hint_key: Label
var disk: Button
var cart: Button
var tape: Button
var rewind: Button
var pause: Button
var ff: Button
var mute: Button
var record: Button
var monitor: Button
var menu: Button
var over: Button          # under the pointer
var said := ""            # for a moment, instead of the hint
var said_for := 0.0
var since_drive := 0.0
var since_slots := SLOT_POLL
var carts := []           # [[slot name, what is in it], ...]
var tape_name := ""
var taping := false
var disk_name := ""
var has_disk := false
var has_tape := false
var was := []             # what is drawn now (state())
var again := -1.0         # s until the held rewind key goes on

static func enabled() -> bool:
	return Omni.settings.get("strip", "show") == "show"

static func row() -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", int(GAP))
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return h

func _init(game_view: GameView) -> void:
	gv = game_view
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	offset_top = -HEIGHT
	clip_contents = true
	for r in [left, picks, middle, right, hint]:
		add_child(r)
	disk = key(left, "floppy", press_disk)
	cart = key(left, "cart", func(): open("media"))
	Hold.attach(cart, gv.media.scc_items)
	tape = key(left, "tape", func(): open("media"))
	rewind = key(middle, "rewind", func(): pass)
	rewind.button_down.connect(func():
		go_on()
		gv.jump(-1.0)
		again = 0.45)
	pause = key(middle, "pause", func():
		if gv.paused: gv.set_paused(false)
		else: gv.set_frozen(not gv.frozen))
	ff = key(middle, "ff", func():
		var on := not gv.fast
		go_on()
		gv.set_fast(on))
	record = key(right, "record", func(): gv.recording.toggle())
	mute = key(right, "sound", func():
		gv.set_muted(not gv.muted)
		refresh())
	monitor = key(right, "monitor", func(): open("screen"))
	menu = key(right, "panel", func():
		gv.set_paused(not gv.paused))
	Hold.attach(menu, gv.quick_items)
	hint.add_theme_constant_override("separation", 7)
	hint_text = UI.label("", 13, UI.FG2)
	hint_text.autowrap_mode = TextServer.AUTOWRAP_OFF
	hint_text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hint_text.clip_text = true
	hint_key = UI.label("", 12, UI.FG)
	hint_key.autowrap_mode = TextServer.AUTOWRAP_OFF
	var cap := UI.box(Color.TRANSPARENT, 5, Color("#4A5060"), 6)
	cap.content_margin_top = 1
	cap.content_margin_bottom = 1
	hint_key.add_theme_stylebox_override("normal", cap)
	for l in [hint_text, hint_key]:
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hint.add_child(l)
	resized.connect(layout)

func _ready() -> void:
	refresh()

func _draw() -> void:
	var a := 0.93 if gv.strip_floats() else 1.0
	var top := Color(UI.BODY_HI, a)
	var low := Color(UI.BG, a)
	draw_polygon([Vector2.ZERO, Vector2(size.x, 0), size, Vector2(0, size.y)], [top, top, low, low])
	draw_line(Vector2(0, 0.5), Vector2(size.x, 0.5), UI.LINE)

# the row is a handle too: a game's window has no title bar
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if get_window().borderless and gv.desktop != null:
			gv.release_input()
			if event.double_click:
				gv.desktop.toggle_large()
			else:
				gv.desktop.start_move()

# --- keys -----------------------------------------------------------------------

func key(into: Container, icon: String, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(34, KEY)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_font_size_override("font_size", 13)
	b.add_theme_constant_override("h_separation", 4)
	if icon != "":
		b.icon = UI.tex(icon)
		b.add_theme_constant_override("icon_max_width", 20)
	b.pressed.connect(cb)
	b.mouse_entered.connect(func():
		over = b
		said = ""
		write())
	b.mouse_exited.connect(func():
		if over == b:
			over = null
			write())
	into.add_child(b)
	paint(b, UI.FG, false)
	return b

static func face(color: Color, lip: Color, down: bool) -> StyleBoxFlat:
	var s := UI.key(color, 8, lip, 7, 3, down)
	var travel := 2 if down else 0
	s.shadow_size = 1 if down else 3
	s.content_margin_top = 4 + travel
	s.content_margin_bottom = 7 - travel
	return s

# on: white and pressed in, as a chosen chip is
func paint(b: Button, ink: Color, on: bool) -> void:
	var look := [ink, on]
	if b.has_meta("look") and b.get_meta("look") == look:
		return
	b.set_meta("look", look)
	b.add_theme_stylebox_override("normal", face(UI.FG if on else UI.KEY_TOP, UI.MUTE if on else UI.KEY_LIP, on))
	b.add_theme_stylebox_override("hover", face(Color.WHITE if on else Color("#323949"), UI.MUTE if on else UI.KEY_LIP, on))
	b.add_theme_stylebox_override("pressed", face(UI.FG2 if on else UI.PRESS, UI.MUTE if on else UI.KEY_LIP, true))
	var c := UI.BG if on else ink
	for part in ["font", "icon"]:
		for st in ["normal", "hover", "pressed", "hover_pressed"]:
			var item := "%s_%scolor" % [part, "" if part == "font" and st == "normal" else st + "_"]
			b.add_theme_color_override(item, c)

# out of the menu, for a key that needs the game going
func go_on() -> void:
	if gv.paused:
		gv.set_paused(false)

# a page of the menu; once more: back to the game
func open(id: String) -> void:
	if gv.paused and page() == id:
		gv.set_paused(false)
		return
	if not gv.paused:
		gv.set_paused(true)
	else:
		gv.pages.reset(gv.root_page())
	gv.pages.push(gv.menu.page(id))

func page() -> String:
	return gv.pages.stack.back().get("id", "") if gv.paused else ""

# several disks: chosen right here (DiskChange), else in the menu
func press_disk() -> void:
	if gv.disks.choice() and not gv.paused:
		gv.disks.press()
		refresh()
	else:
		open("media")

# --- what is going on ------------------------------------------------------------

func _process(delta: float) -> void:
	if again >= 0.0:
		again -= delta
		if not rewind.button_pressed and not rewind.is_pressed():
			again = -1.0
		elif again < 0.0:
			gv.jump(-1.0)
			again = 0.12
	if said != "":
		said_for -= delta
		if said_for <= 0.0:
			said = ""
			write()
	if gv.running and is_visible_in_tree() and not (gv.jog != null and gv.jog.busy()):
		look(delta)
	refresh()

func look(delta: float) -> void:
	since_drive += delta
	since_slots += delta
	if since_slots >= SLOT_POLL:
		since_slots = 0.0
		read_slots()
	# with a choice of disks, DiskChange looks by itself
	if since_drive >= DRIVE_POLL and has_disk and not gv.paused:
		since_drive = 0.0
		if not gv.disks.choice():
			gv.disks.look()

func read_slots() -> void:
	# one command for all of them: the core is asked once
	var r := gv.cmd("set o [list [set mute]]; foreach s {carta cartb cartc cartd carte cartf diska cassetteplayer} {if {$s in [machine_info media]} {set w [lindex [$s] 1]; if {[string match cart* $s] && [dict exists [machine_info media $s] target]} {set w [dict get [machine_info media $s] target]}; lappend o $s $w [lindex [$s] 2]}}; join $o \\n")
	if not r.ok:
		return
	carts = []
	has_disk = false
	has_tape = false
	disk_name = ""
	tape_name = ""
	taping = false
	var parts: PackedStringArray = str(r.result).split("\n")
	GameView.muted = parts[0] in ["on", "true", "1", "yes"]   # 고급 설정 has it too
	parts.remove_at(0)
	for i in range(0, parts.size() - 2, 3):
		var what := parts[i + 1] if parts[i + 1] != "empty" else ""
		match parts[i]:
			"diska":
				has_disk = true
				disk_name = what.get_file()
			"cassetteplayer":
				has_tape = true
				tape_name = what.get_file()
				taping = "record" in parts[i + 2]
			_:
				if what != "" and what != Omni.EXPANDER:
					var ext: bool = not Omni.extension_by_id(what).is_empty()
					carts.append([Media.slot(parts[i])[1], Omni.extension_name(what) if ext else what.get_file()])

# the words of the disk key: its number among several, else none
func disk_label() -> String:
	var d := gv.disks
	if d.wanted != "":
		return d.label().replace("→ ", "→")
	if not d.choice() or d.at() == -1:
		return ""
	return d.disks[d.at()].name

func state() -> Array:
	var d := gv.disks
	return [gv.paused, gv.frozen, gv.fast, gv.muted, page(), d.busy, d.wanted, d.now, d.open_for >= 0.0, d.choice(), d.disks.size(),
		has_disk, has_tape, disk_name, tape_name, taping, carts, size.x, gv.strip_floats(), gv.recording.on, int(gv.recording.seconds())]

# only when something is different
func refresh() -> void:
	var now := state()
	if now == was:
		return
	was = now.duplicate(true)
	var d := gv.disks
	var wide := size.x >= WIDE
	var waits := d.wanted != ""
	disk.visible = has_disk and (wide or disk_name != "")
	disk.text = disk_label()
	disk.icon = UI.tex("lock" if waits else "floppy")
	paint(disk, UI.ACCENT if waits or (d.busy and disk_name != "") else (UI.FG if disk_name != "" else Color("#6B7180")), false)
	cart.visible = wide or not carts.is_empty()
	cart.text = str(carts.size()) if carts.size() > 1 else ""
	paint(cart, UI.FG if not carts.is_empty() else Color("#6B7180"), false)
	tape.visible = has_tape and (wide or tape_name != "")
	paint(tape, UI.ACCENT if taping else (UI.FG if tape_name != "" else Color("#6B7180")), false)
	var still := gv.paused or gv.frozen
	pause.icon = UI.tex("play" if still else "pause")
	paint(pause, UI.FG, still)
	paint(ff, UI.FG, gv.fast)
	record.visible = gv.recording.possible() and (wide or gv.recording.on)
	record.icon = UI.tex("stop" if gv.recording.on else "record")
	record.text = Recording.clock(gv.recording.seconds()) if gv.recording.on else ""
	record.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if gv.recording.on else HORIZONTAL_ALIGNMENT_CENTER
	paint(record, UI.ACCENT if gv.recording.on else UI.FG, false)
	mute.icon = UI.tex("mute" if gv.muted else "sound")
	paint(mute, UI.FG, gv.muted)
	paint(monitor, UI.FG, page() == "화면")
	paint(menu, UI.FG, gv.paused and page() != "화면")
	for b in [disk, cart]:   # a number goes beside the icon
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if b.text != "" else HORIZONTAL_ALIGNMENT_CENTER
	fill_picks(d.open_for >= 0.0 and d.choice() and not gv.paused)
	layout()
	write()
	queue_redraw()

func fill_picks(on: bool) -> void:
	picks.visible = on
	left.visible = not on
	if over != null and over.get_parent() == picks:
		over = null
	for c in picks.get_children():
		picks.remove_child(c)
		c.queue_free()
	if not on:
		return
	for d in gv.disks.disks:
		var b := key(picks, "", func(): gv.disks.choose(d.path))
		b.text = d.name
		b.set_meta("hint", d.path.get_file())
		paint(b, UI.FG, d.path == gv.disks.now)
	var x := key(picks, "close", gv.disks.close)
	x.add_theme_constant_override("icon_max_width", 16)
	x.set_meta("hint", "바꾸지 않기")

# --- places -----------------------------------------------------------------------

func layout() -> void:
	var y := (HEIGHT - KEY) / 2.0
	var at_left := picks if picks.visible else left
	for r in [left, picks, middle, right]:
		r.size = r.get_combined_minimum_size()
		r.position.y = y
	at_left.position.x = PAD
	monitor.visible = size.x >= 400.0   # its page is in the menu too
	right.size = right.get_combined_minimum_size()
	right.position.x = size.x - PAD - right.size.x
	var left_end := PAD + at_left.size.x + (12.0 if at_left.size.x > 0.0 else 0.0)
	var middle_x := roundf((size.x - middle.size.x) / 2.0) if size.x >= WIDE else left_end
	# many disks to choose from: they come first
	middle.visible = middle_x >= left_end and middle_x + middle.size.x + GAP <= right.position.x
	middle.position.x = middle_x
	right.visible = left_end <= right.position.x
	place_hint()

# beside the keys it is about
func place_hint() -> void:
	var near_left := size.x >= WIDE and (said == "" and over != null and over.get_parent() in [left, picks])
	var at_left := picks if picks.visible else left
	var from := PAD + at_left.size.x + 10.0
	var to := (middle.position.x if middle.visible else right.position.x) - 10.0
	if not near_left:
		from = (middle.position.x + middle.size.x if middle.visible else from) + 10.0
		to = (right.position.x if right.visible else size.x) - 10.0
	var room := to - from
	hint.visible = room >= HINT_LEAST and hint_text.text != ""
	var key_width := hint_key.get_combined_minimum_size().x + 7.0 if hint_key.visible else 0.0
	var words := hint_text.get_theme_font("font").get_string_size(hint_text.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 2.0
	hint_text.custom_minimum_size.x = maxf(0.0, minf(words, room - key_width))
	hint.size = Vector2(hint_text.custom_minimum_size.x + key_width, KEY)
	hint.position = Vector2(from if near_left else to - hint.size.x, (HEIGHT - KEY) / 2.0)

# --- words --------------------------------------------------------------------------

func say(text: String, seconds := 1.6) -> void:
	said = text
	said_for = seconds
	write()

# [what it does, its key]; no key when the player gave it to the MSX
func words_for(b: Button) -> Array:
	var free := func(code: int, name: String) -> String:
		return "" if gv.controls != null and gv.controls.map.has("k:%d" % code) else name
	match b:
		disk:
			if gv.disks.wanted != "":
				return ["다 쓰면 바꿉니다: " + gv.disks.name_of(gv.disks.wanted), ""]
			if disk_name == "":
				return ["디스크 없음", ""]
			return [("디스크 %s · " % disk.text if disk.text.is_valid_int() else "") + disk_name, ""]
		cart:
			if carts.is_empty():
				return ["카트리지 없음 · 오른쪽 버튼으로 SCC+", ""]
			if carts.size() == 1:
				return ["%s · %s" % carts[0], ""]
			return [" · ".join(carts.map(func(c): return "%s %s" % [c[0].trim_prefix("카트리지 "), c[1]])), ""]
		tape: return [("녹음 중 · " if taping else "") + tape_name if tape_name != "" else "테이프 없음", ""]
		rewind: return ["1초 되감기", free.call(KEY_PAGEUP, "PageUp")]
		pause: return ["계속하기" if gv.paused or gv.frozen else "일시정지", free.call(KEY_PAUSE, "Pause") if not gv.paused else "F10"]
		ff: return ["보통 빠르기" if gv.fast else "빨리감기 %d배" % int(GameView.FAST), free.call(KEY_F9, "F9")]
		mute: return ["소리 켜기" if gv.muted else "음소거", free.call(KEY_F12, "F12") if not gv.paused else ""]
		record: return ["녹화 끝내기" if gv.recording.on else "녹화", "Shift+F10"]
		monitor: return ["화면 설정", ""]
		menu: return ["게임으로" if gv.paused else "메뉴", "F10"]
	return [b.get_meta("hint", ""), ""]

func write() -> void:
	var w := ["", ""]
	var color := UI.FG2
	if said != "":
		w = [said, ""]
	elif is_instance_valid(over) and over != null:
		w = words_for(over)
	else:
		color = UI.ACCENT
		if gv.frozen: w = ["일시정지", ""]
		elif gv.fast: w = ["빨리감기 %d배" % int(GameView.FAST), ""]
	hint_text.text = w[0]
	hint_text.add_theme_color_override("font_color", color)
	hint_key.text = w[1]
	hint_key.visible = w[1] != ""
	place_hint()
