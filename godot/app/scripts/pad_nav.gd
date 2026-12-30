class_name PadNav
extends Node
# The menus by gamepad (Arthur 12-22), in the launcher and in the game sheet:
#   D-pad / left stick  move the ring to the next item (held: repeats)
#   A                   press it
#   B, LB               back one page (first page of the game sheet: play on)
#   RB                  the related menus at the page bottom, one after another
#   X                   the item's hold row (이어 하기, 기종, ...), if it has one
#   LT / RT             a long list, one screen up / down
#   left / right        in a list with letters, the letter before / after
# By the keys of a keyboard too: arrows, Enter or Space, Esc (desktop.gd),
# Tab the related menus, Shift+Enter or the menu key the hold row, PageUp and
# PageDown; Home and End the ends of the list.
# The widgets keep Godot's focus off (a finger or mouse needs none), so the
# ring is ours: drawn over the item, shown while the gamepad is in use and
# gone at the first touch or click. Each page keeps its place on the stack.

const REPEAT_FIRST := 0.4      # s a direction is held before it repeats
const REPEAT := 0.09
const STICK_ON := 0.6
const STICK_OFF := 0.4
const HINT := "A 선택 · B·LB 뒤로 · RB 관련 메뉴 · X 바로 가기 · LT/RT 넘기기"

const KEY_HINT := "화살표 이동 · Enter 선택 · Esc 뒤로 · Tab 관련 메뉴 · Shift+Enter 바로 가기"

var main                       # main.gd
var on := false                # the gamepad or the keyboard was used last
var by_keys := false           # the keyboard
var ring: Panel
var target: Control            # the item under the ring
var modal_place := [1, 0]      # place in a full-screen notice (no page)
var hold: Hold                 # hold row opened by X
var hold_pick := 0
var pressed := {}              # held D-pad buttons
var axes := {}                 # stick and trigger values
var dir := Vector2i.ZERO
var next_repeat := 0.0
var shown_page                 # page the ring was last on
var settle := 0                # frames left to keep the ring in view

func _init(m) -> void:
	main = m

func _ready() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 90
	add_child(layer)
	ring = Panel.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color(UI.ACCENT, 0.10)
	s.border_color = UI.ACCENT
	s.set_border_width_all(3)
	s.set_corner_radius_all(14)
	ring.add_theme_stylebox_override("panel", s)
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ring.visible = false
	layer.add_child(ring)
	Input.joy_connection_changed.connect(func(_id, _on):
		pressed.clear()
		axes.clear()
		dir = Vector2i.ZERO)

# --- where we are ----------------------------------------------------------

func modal() -> Control:
	for c in get_tree().get_nodes_in_group("pad_modal"):
		if not c.is_queued_for_deletion() and c.is_visible_in_tree():
			return c
	return null

# the page stack on screen, or null while a game plays
func pages() -> PageStack:
	if main.game_view != null:
		return main.game_view.pages if main.game_view.paused else null
	return main.launcher.pages

func in_menu() -> bool:
	return modal() != null or pages() != null

# items by region: 0 result line, 1 page, 2 related row
func regions() -> Array:
	var m := modal()
	if m != null:
		return [[], items(m), []]
	var p := pages()
	return [items(p.result_row), items(p.body), items(p.related_row)]

func items(from: Node) -> Array:
	var out := []
	for c in from.get_children():
		if c.is_queued_for_deletion() or not (c is Control) or not c.visible:
			continue
		if (c is BaseButton and not c.disabled) or c is LineEdit:
			out.append(c)
		else:
			out.append_array(items(c))
	return out

func place() -> Array:
	if modal() != null:
		return modal_place
	var page: Dictionary = pages().stack.back()
	if not page.has("pad"):
		page["pad"] = [1, 0]
	return page["pad"]

# the item at the remembered place (pages rebuild their items when shown)
func find_target(r: Array) -> Control:
	if is_instance_valid(target) and not target.is_queued_for_deletion():
		for i in 3:
			var at: int = r[i].find(target)
			if at >= 0:
				return target
	var p := place()
	if r[p[0]].is_empty():
		for i in [1, 2, 0]:
			if not r[i].is_empty():
				p[0] = i
				p[1] = 0
				break
	var list: Array = r[p[0]]
	return null if list.is_empty() else list[clampi(p[1], 0, list.size() - 1)]

func go_to(c: Control, r: Array) -> void:
	target = c
	var p := place()
	for i in 3:
		var at: int = r[i].find(c)
		if at >= 0:
			p[0] = i
			p[1] = at
	settle = 2
	keep_in_view()

func in_body(c: Control) -> bool:
	return modal() == null and pages() != null and pages().body.is_ancestor_of(c)

func keep_in_view() -> void:
	if target == null or not in_body(target):
		return
	var p := pages()
	p.fling = 0.0
	var r := in_list(target)
	var top := p.scroll.scroll_vertical
	if r.position.y < top:
		p.scroll.scroll_vertical = int(floor(r.position.y))
	elif r.end.y > top + view_height():
		p.scroll.scroll_vertical = int(ceil(min(r.end.y - view_height(), r.position.y)))

# where an item is in the list, scrolled or not (the list itself moves only
# at the next layout after a scroll), with a little air around it
func in_list(c: Control) -> Rect2:
	var r := c.get_global_rect()
	r.position -= pages().body.global_position
	return r.grow(4)

func view_height() -> float:
	var s := pages().scroll
	return s.size.y - s.get_theme_stylebox("panel").get_minimum_size().y

# --- moving ----------------------------------------------------------------

func move(d: Vector2i) -> void:
	if hold != null:
		if d.x != 0:
			pick_hold(hold_pick + d.x)
		return
	var r := regions()
	var from := find_target(r)
	if from == null:
		scroll_by(d.y * 120)
		return
	go_to(from, r)
	# the regions one under the other, wherever the list is scrolled to
	var all := []
	for i in 3:
		for c in r[i]:
			var box: Rect2 = c.get_global_rect()
			box.position.y += (i - 1) * 100000.0
			all.append([c, box])
	var cur: Rect2
	for a in all:
		if a[0] == from:
			cur = a[1]
	var best: Control = null
	var best_score := INF
	for a in all:
		if a[0] == from:
			continue
		var b: Rect2 = a[1]
		var score := INF
		if d.y != 0:
			var gap := (b.position.y - cur.end.y) if d.y > 0 else (cur.position.y - b.end.y)
			if gap < -4.0:
				continue
			# the nearest line, and on it the item nearest to this one's
			# left part (a full-width row leads to the first chip)
			var x: float = cur.position.x + minf(cur.size.x / 2.0, 60.0)
			score = gap * 100.0 + max(0.0, max(b.position.x - x, x - b.end.x))
		else:
			var side := (b.position.x - cur.end.x) if d.x > 0 else (cur.position.x - b.end.x)
			if side < -4.0 or b.position.y >= cur.end.y - 4.0 or b.end.y <= cur.position.y + 4.0:
				continue
			score = side
		if score < best_score:
			best_score = score
			best = a[0]
	if best == null and d.x != 0 and in_body(from) and (from.get_parent() == pages().body or from.get_parent() is Cells):
		best = pages().index.row_beside(from, d.x)
	if best != null:
		go_to(best, r)
	elif d.y != 0:
		scroll_by(d.y * 120)   # the text above the first or below the last item

func scroll_by(dy: float) -> void:
	if modal() == null and pages() != null:
		pages().fling = 0.0
		pages().scroll.scroll_vertical += int(dy)

# one screen on: the first item then in view gets the ring
func page_by(d: int) -> void:
	if hold != null or modal() != null:
		return
	var p := pages()
	var before := p.scroll.scroll_vertical
	scroll_by(d * p.scroll.size.y * 0.8)
	var r := regions()
	if r[1].is_empty():
		return
	if p.scroll.scroll_vertical != before:
		for c in r[1]:
			if in_list(c).position.y >= p.scroll.scroll_vertical:
				go_to(c, r)
				return
	go_to(r[1][-1] if d > 0 else r[1][0], r)   # at an end already

func next_related() -> void:
	if hold != null or modal() != null:
		return
	var r := regions()
	var list: Array = r[2]
	if list.is_empty():   # the first page of the game has them in the page
		list = r[1].filter(func(c): return c.has_meta("place"))
	if list.is_empty():
		return
	go_to(list[(list.find(target) + 1) % list.size()], r)

# --- pressing --------------------------------------------------------------

func press() -> void:
	if hold != null:
		var list: Array = hold.bar.get_meta("items")
		var cb: Callable = list[hold_pick][1]
		close_hold()
		cb.call_deferred()
		return
	var c := find_target(regions())
	if c is LineEdit:
		c.grab_focus()
	elif c is BaseButton:
		c.pressed.emit()

func back() -> void:
	if hold != null:
		close_hold()
		return
	var typing := get_viewport().gui_get_focus_owner()
	if typing is LineEdit:
		typing.release_focus()
		return
	var m := modal()
	if m != null:
		m.queue_free()
	elif pages().depth() > 1 or pages().allow_back_on_root:
		pages().back()

func hold_of(c: Control) -> Hold:
	if c != null:
		for h in c.get_children():
			if h is Hold:
				return h
	return null

func open_hold() -> void:
	if hold != null:
		return
	var c := find_target(regions())
	var h := hold_of(c)
	if h == null:
		return
	h.press_pos = c.get_global_rect().get_center()
	h.open()
	if h.bar != null:
		hold = h
		pick_hold.call_deferred(0)

func pick_hold(i: int) -> void:
	if hold == null or hold.bar == null:
		return
	hold_pick = clampi(i, 0, hold.bar.get_child_count() - 1)
	hold.highlight((hold.bar.get_child(hold_pick) as Control).get_global_rect().get_center())

func close_hold() -> void:
	if is_instance_valid(hold):
		hold.close()
	hold = null

# --- events ----------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventMouseButton:
		# not the made-up release far outside that cancels a press
		if event.pressed:
			on = false
			close_hold()
		return
	if event is InputEventKey:
		if event.pressed and key(event):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton:
		button(event)
	elif event is InputEventJoypadMotion:
		motion(event)
	else:
		return
	if in_menu():
		get_viewport().set_input_as_handled()

# The first press after a touch only shows the ring.
func wake(keys := false) -> bool:
	var was := on
	on = true
	by_keys = keys
	return was

# true: the menu took it
func key(event: InputEventKey) -> bool:
	if not in_menu() or event.alt_pressed or event.ctrl_pressed or event.meta_pressed:
		return false
	var code := event.keycode
	var typing := get_viewport().gui_get_focus_owner()
	if typing is TextEdit:
		return false
	if typing is LineEdit:
		if not code in [KEY_DOWN, KEY_TAB]:
			return false
		typing.release_focus()   # out of the search field, into the list
	const WAYS := {KEY_UP: Vector2i.UP, KEY_DOWN: Vector2i.DOWN, KEY_LEFT: Vector2i.LEFT, KEY_RIGHT: Vector2i.RIGHT}
	if not (WAYS.has(code) or code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_TAB, KEY_MENU, KEY_PAGEUP, KEY_PAGEDOWN, KEY_HOME, KEY_END]):
		if code == KEY_ESCAPE and hold != null:
			close_hold()
			return true
		return false
	var was := wake(true)
	if WAYS.has(code):
		if was:
			move(WAYS[code])
		return true
	match code:
		KEY_PAGEUP: page_by(-1)
		KEY_PAGEDOWN: page_by(1)
		KEY_HOME: to_end(0)
		KEY_END: to_end(-1)
		KEY_TAB: next_related()
		_:
			if was and not event.echo:
				if code == KEY_MENU or event.shift_pressed:
					open_hold()
				else:
					press()
	return true

func to_end(i: int) -> void:
	var r := regions()
	if hold == null and not r[1].is_empty():
		go_to(r[1][i], r)

func button(event: InputEventJoypadButton) -> void:
	var b := event.button_index
	if b in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		if event.pressed:
			pressed[b] = true
		else:
			pressed.erase(b)
		direction()
		return
	if not event.pressed:
		return
	var was := wake()
	if not in_menu():
		return
	match b:
		JOY_BUTTON_B, JOY_BUTTON_LEFT_SHOULDER: back()
		JOY_BUTTON_RIGHT_SHOULDER: next_related()
		JOY_BUTTON_A:
			if was:
				press()
		JOY_BUTTON_X:
			if was:
				open_hold()

func motion(event: InputEventJoypadMotion) -> void:
	var before: float = axes.get(event.axis, 0.0)
	axes[event.axis] = event.axis_value
	if event.axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
		if before <= 0.5 and event.axis_value > 0.5:
			wake()
			if in_menu():
				page_by(1 if event.axis == JOY_AXIS_TRIGGER_RIGHT else -1)
	elif event.axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
		direction()

# one of four directions from the D-pad, else the stick
func direction() -> void:
	var d := Vector2i(int(pressed.has(JOY_BUTTON_DPAD_RIGHT)) - int(pressed.has(JOY_BUTTON_DPAD_LEFT)),
		int(pressed.has(JOY_BUTTON_DPAD_DOWN)) - int(pressed.has(JOY_BUTTON_DPAD_UP)))
	if d.y != 0:
		d.x = 0
	if d == Vector2i.ZERO:
		var s := Vector2(axes.get(JOY_AXIS_LEFT_X, 0.0), axes.get(JOY_AXIS_LEFT_Y, 0.0))
		if s.length() > (STICK_OFF if dir != Vector2i.ZERO else STICK_ON):
			d = Vector2i(int(signf(s.x)), 0) if absf(s.x) > absf(s.y) else Vector2i(0, int(signf(s.y)))
	if d == dir:
		return
	dir = d
	if d == Vector2i.ZERO:
		return
	next_repeat = REPEAT_FIRST
	if wake() and in_menu():
		move(d)

func _process(delta: float) -> void:
	if hold != null and (not is_instance_valid(hold) or hold.bar == null):
		hold = null
	var menu := in_menu()
	if menu and on and dir != Vector2i.ZERO:
		next_repeat -= delta
		if next_repeat <= 0.0:
			next_repeat = REPEAT
			move(dir)
	var p := pages()
	for q in [main.launcher.pages, main.game_view.pages if main.game_view != null else null]:
		if q != null:
			q.show_pad_hint(("좌우 글자 이동 · " if q.index.visible else "") + (KEY_HINT if by_keys else HINT) if on and q == p else "")
	if not menu or not on:
		ring.visible = false
		return
	var r := regions()
	var t := find_target(r)
	if t != null and t != target:
		go_to(t, r)
	if settle > 0:
		settle -= 1
		keep_in_view()
	ring.visible = t != null and hold == null
	if t != null:
		var box := t.get_global_rect().grow(3)
		ring.position = box.position
		ring.size = box.size
