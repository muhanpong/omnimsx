class_name AzIndex
extends Control
# The letters in front of a long list of names (Arthur 12-25): # 0 A B C ...
# and ㄱ ㄴ ㄷ ..., あ for Japanese names; only those the list has. Touch or
# click one to go there, slide along them to run through the list. A small
# arrow on top goes back to the start of the page.
#
# AzIndex.fill() puts the rows into a page: a list of LONG rows or more is
# sorted by name, with a line before each letter's names; PageStack shows the
# letters when it finds such lines. A shorter list stays as it was.

const LONG := 20               # rows from which a list gets its letters
const AT_ONCE := 30            # rows made with the page; the others when they
                               # are about to be seen (500 rows took 0.3 s)
const WIDTH := 36.0
const CELL := 34.0             # at most, per letter
const TEXT := 12
const LINE_H := 15.0           # letters closer than this: some become dots,
const DOTTED_H := 23.0         # and those left stand this far apart
const PAD := 8.0
const BUBBLE := 64.0
const TOP := "top"
const HANGUL := "ㄱㄱㄴㄷㄷㄹㅁㅂㅂㅅㅅㅇㅈㅈㅊㅋㅌㅍㅎ"   # the 19 first consonants, doubled ones with the plain
const ORDER := "#0ABCDEFGHIJKLMNOPQRSTUVWXYZㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎあ"

var pages: PageStack
var entries: Array = []        # [letter, its line in the list (null: the top)]
var current := -1
var held := false
var late: Array = []           # places whose rows are still to be made
var shown_scroll := -1         # scroll position `current` belongs to

static func letter_of(name: String) -> String:
	var c := name.strip_edges().to_upper()
	if c == "":
		return "#"
	var u := c.unicode_at(0)
	if u >= 0xFF01 and u <= 0xFF5E:
		u -= 0xFEE0            # full-width letters and digits
	if u >= 0x30 and u <= 0x39:
		return "0"
	if u >= 0x41 and u <= 0x5A:
		return String.chr(u)
	if u >= 0xAC00 and u <= 0xD7A3:
		return HANGUL[(u - 0xAC00) / 588]
	if u >= 0x1100 and u <= 0x1112:
		return HANGUL[u - 0x1100]   # file names from a Mac: letters apart
	if (u >= 0x3041 and u <= 0x30FF) or (u >= 0x4E00 and u <= 0x9FFF) or (u >= 0xFF66 and u <= 0xFF9D):
		return "あ"
	return "#"

# Rows for the items: name_of(item) is what the row is listed under,
# row_of(item) makes it. Side by side when the page has more "columns" (Launcher).
static func fill(body: VBoxContainer, items: Array, name_of: Callable, row_of: Callable) -> void:
	body.set_meta("listed", true)
	if items.size() < LONG:
		var all := holder(body)
		for i in items:
			all.add_child(row_of.call(i))
		return
	var list := items.map(func(i):
		var name: String = name_of.call(i)
		return [ORDER.find(letter_of(name)), name, i])
	list.sort_custom(func(a, b): return a[0] < b[0] if a[0] != b[0] else a[1].naturalnocasecmp_to(b[1]) < 0)
	var last := -1
	var into: Container = body
	var made := 0
	var high := 0.0
	for e in list:
		if e[0] != last:
			last = e[0]
			var line := UI.section(ORDER[last])
			line.set_meta("az", ORDER[last])
			body.add_child(line)
			into = holder(body)
		if made < AT_ONCE:
			var row: Control = row_of.call(e[2])
			into.add_child(row)
			high = row.custom_minimum_size.y
			made += 1
		else:
			var place := Control.new()   # as high as a row: nothing moves later
			place.custom_minimum_size.y = high
			place.set_meta("row", row_of.bind(e[2]))
			into.add_child(place)

# the row that belongs in a place kept by fill()
static func make(place: Control) -> Control:
	if not place.has_meta("row"):
		return place
	var row: Control = place.get_meta("row").call()
	var into := place.get_parent()
	var at := place.get_index()
	into.remove_child(place)
	into.add_child(row)
	into.move_child(row, at)
	row.position = place.position   # until the list is laid out again
	row.size = place.size
	place.queue_free()
	return row

static func holder(body: VBoxContainer) -> Container:
	var columns: int = body.get_meta("columns", 1)
	if columns < 2:
		return body
	var c := Cells.rows(columns)
	body.add_child(c)
	return c

func _init(p: PageStack) -> void:
	pages = p
	custom_minimum_size = Vector2(WIDTH, 0)
	z_index = 1                # the large letter lies over the list
	visible = false

# after a page is built: its letters, if it has any
func read(body: VBoxContainer) -> void:
	entries = []
	held = false
	current = -1
	shown_scroll = -1
	late = []
	for c in body.find_children("*", "Control", true, false):
		if c.has_meta("row") and not c.is_queued_for_deletion():
			late.append(c)
	var above := false         # something before the first letter
	for c in body.get_children():
		if c.is_queued_for_deletion():
			continue
		if c.has_meta("az"):
			if entries.is_empty() and above:
				entries.append([TOP, null])
			entries.append([c.get_meta("az"), c])
		above = true
	visible = not entries.is_empty()
	queue_redraw()

func place_of(i: int) -> float:
	return 0.0 if entries[i][1] == null else entries[i][1].position.y

# the entry a place in the list belongs to
func entry_at(y: float) -> int:
	var at := 0
	for i in entries.size():
		if place_of(i) <= y:
			at = i
	return at

func go(i: int) -> void:
	pages.fling = 0.0
	pages.scroll.scroll_vertical = int(place_of(i))
	# the last letters may not reach the top: the one chosen stays lit
	current = i
	shown_scroll = pages.scroll.scroll_vertical
	queue_redraw()

# gamepad left/right: the first row of the letter before or after a row
func row_beside(row: Control, d: int) -> Control:
	var found: Control = null
	var here := row.global_position.y
	for e in entries:
		if e[1] == null:
			continue
		var first: Control = e[1].get_parent().get_child(e[1].get_index() + 1)
		if first is Cells:
			first = first.shown()[0]
		if d > 0 and first.global_position.y > here:
			go(entries.find(e))
			return make(first)
		if d < 0 and first.global_position.y < here:
			found = first
	if found != null:
		go(entry_at(found.global_position.y - pages.body.global_position.y))
		return make(found)
	return null

# the rows a screen above and below what is seen
func make_near() -> void:
	var view := pages.scroll.get_global_rect()
	if view.size.y <= 0.0:
		return
	view = view.grow(view.size.y)
	var left := []
	for p in late:
		if not is_instance_valid(p) or not p.has_meta("row") or p.get_parent() == null:
			continue
		var r: Rect2 = p.get_global_rect()
		if r.size.x > 0.0 and r.position.y < view.end.y and r.end.y > view.position.y:
			make(p)
		else:
			left.append(p)
	late = left

func _process(_delta: float) -> void:
	if visible and not late.is_empty() and is_visible_in_tree():
		make_near()
	if visible and not held and pages.scroll.scroll_vertical != shown_scroll:
		shown_scroll = pages.scroll.scroll_vertical
		var now := entry_at(shown_scroll + 1.0)
		if now != current:
			current = now
			queue_redraw()

func cell() -> float:
	return minf(CELL, (size.y - 2.0 * PAD) / entries.size())

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		held = event.pressed
		if held:
			touch(event.position.y)
		queue_redraw()
		accept_event()
	elif event is InputEventMouseMotion and held:
		touch(event.position.y)
		accept_event()

func touch(y: float) -> void:
	if entries.is_empty():
		return
	var i := clampi(int((y - PAD) / cell()), 0, entries.size() - 1)
	if i != current or pages.scroll.scroll_vertical != shown_scroll:
		go(i)

func _draw() -> void:
	if entries.is_empty():
		return
	var h := cell()
	var step := 1 if h >= LINE_H else ceili(DOTTED_H / h)
	for i in entries.size():
		var mid := Vector2(size.x / 2.0, PAD + h * (i + 0.5))
		var lit := i == current
		if lit:
			draw_circle(mid, 11.0, UI.FG)
			mark(entries[i][0], mid, TEXT, UI.BG)
		elif step > 1 and current >= 0 and absi(i - current) * h < 17.0:
			continue           # room for the lit one
		elif i % step == 0:
			mark(entries[i][0], mid, TEXT, UI.FG2)
		elif i % step == step / 2:
			draw_circle(mid, 1.5, UI.MUTE)
	if held and current >= 0:
		var y := clampf(PAD + h * (current + 0.5), BUBBLE / 2.0, maxf(BUBBLE / 2.0, size.y - BUBBLE / 2.0))
		var box := Rect2(size.x + 12.0, y - BUBBLE / 2.0, BUBBLE, BUBBLE)
		draw_style_box(UI.key(UI.PRESS, 16), box)
		mark(entries[current][0], box.get_center() - Vector2(0, 2), 32, UI.FG)

func mark(text: String, mid: Vector2, px: int, color: Color) -> void:
	if text == TOP:
		var r := px * 0.42
		draw_colored_polygon(PackedVector2Array([mid + Vector2(0, -r), mid + Vector2(r, r * 0.7), mid + Vector2(-r, r * 0.7)]), color)
		return
	var font := get_theme_default_font()
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	draw_string(font, mid + Vector2(-w / 2.0, (font.get_ascent(px) - font.get_descent(px)) / 2.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)
