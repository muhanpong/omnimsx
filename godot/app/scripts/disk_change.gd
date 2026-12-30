class_name DiskChange
extends RefCounted
# Changing the disk of a game that comes on several, from the game screen
# (Arthur 12-25): a key that shows the disk in drive A and, pressed, turns
# into one key per disk; held, the disks beside it to slide onto. With two
# disks a press changes to the other one. Only there when there is a choice.
#
# The key is locked while the drive works: a disk changed in the middle of a
# save gets the old disk's directory written over its own (tested on an NMS
# 8250, files lost). Between two blocks some machines stop the motor for up
# to a second, so the drive counts as working until QUIET seconds after it
# stopped. A disk chosen meanwhile waits for the lock to open.

const QUIET := 1.5       # MSX seconds without the drive's lamp
const POLL := 0.25       # s between two looks at the drive
const PATIENCE := 10.0   # s a disk waits before the player may force it
const BOTH := "both"      # wanted_slot: drives A and B change disks
const PICKS_OPEN := 6.0  # s the disk keys stay without a press

var gv: GameView
var disks := []          # Media.changing_disks()
var now := ""            # path in drive A
var drive := false       # the machine has a drive A
var busy := false        # locked
var wanted := ""         # path waiting for the lock to open
var wanted_slot := "diska"
var waited := 0.0
var since_poll := 0.0
var open_for := -1.0     # how long the disk keys are open, -1 = closed
var corner: Button       # sideways, or without the touch controls
var corner_picks: HFlowContainer
var keys := []           # the buttons showing the state: [button, small]

func _init(game_view: GameView) -> void:
	gv = game_view

# --- the drive ----------------------------------------------------------------

# after the core started, and after each loaded state (another clock)
func start() -> void:
	gv.cmd("proc omni_fdd {args} {set ::omni_fdd_at [machine_info time]}"
		+ "; proc omni_fdd_busy {} {set t [machine_info time]; if {$::led_FDD || $t < $::omni_fdd_at} {set ::omni_fdd_at $t}; expr {$t - $::omni_fdd_at < %s}}" % QUIET
		+ "; omni_fdd; trace remove variable ::led_FDD write omni_fdd; trace add variable ::led_FDD write omni_fdd")
	wanted = ""
	refresh()

func look() -> void:
	since_poll = 0.0
	var r := gv.cmd("string cat [omni_fdd_busy] [lindex [diska] 1]")
	drive = r.ok
	var path: String = str(r.result).substr(1) if r.ok else ""
	busy = r.ok and str(r.result).begins_with("1")
	if path != now:
		now = path
		disks = Media.changing_disks(gv.game, now)

func refresh() -> void:
	look()
	disks = Media.changing_disks(gv.game, now)
	update()

# each frame of the running game
func tick(delta: float) -> void:
	if open_for >= 0.0:
		open_for += delta
		if open_for > PICKS_OPEN:
			close()
	since_poll += delta
	if wanted == "" and (since_poll < POLL or not choice()):
		return
	if since_poll < 0.1:
		return
	var step := since_poll
	var before := [busy, now]
	look()
	if wanted != "" and gv.jog != null and gv.jog.past:
		wanted = ""   # gone back in time: chosen for another moment
		update()
	if wanted != "":
		var was := waited
		waited += step
		if not busy:
			var path := wanted
			wanted = ""
			change(wanted_slot, path)
			return
		if was < PATIENCE and waited >= PATIENCE:
			gv.show_toast("드라이브가 계속 돌고 있습니다. 저장 중이 아니면 한 번 더 눌러 지금 바꾸세요", 5.0)
	if before != [busy, now]:
		update(before[1] != now)

func choice() -> bool:
	return drive and disks.size() > 1

func at() -> int:
	return disks.find_custom(func(d): return d.path == now)

func name_of(path: String) -> String:
	for d in disks:
		if d.path == path:
			return "%s 디스크" % d.name if not (d.name as String).is_valid_int() else "디스크 " + d.name
	return path.get_file()

# --- changing -------------------------------------------------------------------

func choose(path: String) -> void:
	close()
	if wanted != "":
		var same := path == wanted
		wanted = ""
		if same and waited >= PATIENCE:
			change(wanted_slot, path)
			return
		if same:
			gv.show_toast("바꾸지 않습니다")
			update()
			return
	if path == now:
		update()
		return
	if gv.jog != null:
		gv.jog.take_over()   # in a replay openMSX would not listen
	look()
	if busy:
		wait_for("diska", path)
	else:
		change("diska", path)

# a disk for the moment the drive is done
func wait_for(slot: String, path: String) -> void:
	wanted = path
	wanted_slot = slot
	waited = 0.0
	gv.show_toast("디스크를 쓰는 중입니다. 끝나면 바꿉니다: " + name_of(path))
	update()

func change(slot: String, path: String) -> void:
	if slot == BOTH:
		var t := gv.media.trade_disks()
		gv.show_toast("디스크 드라이브 A와 B의 디스크를 맞바꿨습니다" if t.ok else "바꾸지 못했습니다: " + str(t.result))
		return
	var r := gv.media.put(slot, path)
	if r.ok:
		gv.media.keep(slot, path)
		gv.show_toast("넣었습니다: " + name_of(path))
		Input.vibrate_handheld(20)
	else:
		gv.show_toast("넣지 못했습니다: " + str(r.result))
	refresh()

# the key itself
func press() -> void:
	if wanted != "":
		choose(wanted)   # not after all, or now anyway
	elif disks.size() == 2 and at() != -1:
		choose(disks[1 - at()].path)
	elif open_for >= 0.0:
		close()
	else:
		open_for = 0.0
		fill()

func close() -> void:
	if open_for >= 0.0:
		open_for = -1.0
		fill()

# --- keys -----------------------------------------------------------------------

func label() -> String:
	if wanted != "":
		return "→ " + str(disks[disks.find_custom(func(d): return d.path == wanted)].name) if disks.any(func(d): return d.path == wanted) else "→"
	var i := at()
	if i == -1:
		return "없음" if now == "" else "다른 것"
	var name: String = disks[i].name
	return "%s/%d" % [name, disks.filter(func(d): return d.name.is_valid_int()).size()] if name.is_valid_int() else name

# a button that shows the disk and changes it
func attach(b: Button, small: bool) -> void:
	keys.append([b, small])
	b.pressed.connect(press)
	Hold.attach(b, func():
		close()
		return disks.filter(func(d): return d.path != now).map(func(d): return [name_of(d.path), func(): choose(d.path)]))

func build_corner() -> void:
	corner = gv.corner_button("floppy")
	corner.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	corner.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	corner.add_theme_constant_override("icon_max_width", 16)
	corner.add_theme_constant_override("v_separation", 0)
	corner.add_theme_font_size_override("font_size", 11)
	for s in ["normal", "hover", "pressed"]:
		var box: StyleBox = corner.get_theme_stylebox(s).duplicate()
		box.set_content_margin_all(5)
		corner.add_theme_stylebox_override(s, box)
	attach(corner, true)
	gv.add_child(corner)
	corner_picks = HFlowContainer.new()
	corner_picks.add_theme_constant_override("h_separation", 8)
	corner_picks.add_theme_constant_override("v_separation", 8)
	corner_picks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gv.add_child(corner_picks)
	for c in [corner, corner_picks]:
		gv.move_child(c, gv.menu_button.get_index())

# full: nothing but the picture and the menu button, the key goes beside it.
# Else sideways: top left, under the small jog shuttle when that is there.
func place(full: bool, side: float, below: float) -> void:
	if corner == null:
		return
	var s := gv.size
	corner.size = Vector2(UI.HIT, UI.HIT)
	corner.position = Vector2(s.x - 124 - Omni.safe().z, s.y - 64 - Omni.safe().w) if full else Vector2(16 + Omni.safe().x, below)
	corner_picks.alignment = FlowContainer.ALIGNMENT_END if full else FlowContainer.ALIGNMENT_BEGIN
	var w := s.x - 32 if full else maxf(side - 24, 112)
	corner_picks.position = Vector2(16, s.y - 64 - UI.HIT - 8) if full else Vector2(16 + Omni.safe().x, below + UI.HIT + 8)
	corner_picks.size = Vector2(w, UI.HIT)
	update()

# do the keys over the pad's zone take this touch?
func covers(p: Vector2) -> bool:
	return corner != null and corner.is_visible_in_tree() and (corner.get_global_rect().grow(4).has_point(p)
		or corner_picks.visible and corner_picks.get_children().any(func(c): return c.get_global_rect().grow(4).has_point(p)))

func update(refill := true) -> void:
	keys = keys.filter(func(k): return is_instance_valid(k[0]))
	var there := choice()
	for k in keys:
		var b: Button = k[0]
		b.visible = there
		b.text = label() if k[1] else (label() if gv.console != null and gv.console.crowded else "디스크 " + label())
		b.icon = UI.tex("lock" if busy else "floppy")
		for c in ["font_color", "font_hover_color", "icon_normal_color", "icon_hover_color"]:
			if wanted != "":
				b.add_theme_color_override(c, UI.ACCENT)
			elif busy:
				b.add_theme_color_override(c, UI.MUTE)
			else:
				b.remove_theme_color_override(c)
	if corner != null:
		corner.visible = there and not gv.paused and not gv.is_portrait() and not gv.strip_on()   # the row under the picture has its own
	if gv.console != null:
		gv.console.fit_toggles()
	if refill:
		fill()

# the disk keys, in the place of the layout on screen
func fill() -> void:
	var on := open_for >= 0.0 and choice() and not gv.paused
	var upright := gv.is_portrait()
	if corner_picks != null:
		put_picks(corner_picks, on and not upright and not gv.strip_on(), false)
	if gv.console != null:
		put_picks(gv.console.picks, on and upright, true)
		gv.console.toggles.visible = not (on and upright)

func put_picks(box: Container, on: bool, wide: bool) -> void:
	box.visible = on
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	if not on:
		return
	for d in disks:
		var b := Button.new()
		b.text = d.name
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(UI.HIT, UI.HIT)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if wide else Control.SIZE_SHRINK_BEGIN
		b.clip_text = wide   # ten disks still fit in the row
		if d.path == now:
			for st in ["normal", "hover", "pressed"]:
				b.add_theme_stylebox_override(st, UI.key(UI.FG, 12, UI.MUTE, 4, 3, true))
			for c in ["font_color", "font_hover_color", "font_pressed_color"]:
				b.add_theme_color_override(c, UI.BG)
		else:
			UI.keycap(b, UI.KEY_TOP, 12, UI.KEY_LIP, 4)
		b.pressed.connect(func(): choose(d.path))
		box.add_child(b)
	if wide:
		var x := Button.new()
		x.icon = UI.tex("close")
		x.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		x.focus_mode = Control.FOCUS_NONE
		x.custom_minimum_size = Vector2(UI.HIT, UI.HIT)
		x.add_theme_constant_override("icon_max_width", 18)
		UI.keycap(x, UI.KEY_TOP, 12, UI.KEY_LIP, 4)
		x.pressed.connect(close)
		box.add_child(x)
