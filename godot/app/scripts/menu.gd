class_name Menu
extends RefCounted
# The menus as data: which item is on which page, in what order and under what
# name is in data/menu.json, drawn by this file. What an item does is code, in
# menu_items.gd. docs/MENU.md tells how to write the file.
#
# The player can put a layout of their own in its place (ui/menu.json, saved
# and loaded on the page 메뉴 구성). Such a file may be old, partial or wrong:
# settle() drops what nobody knows, puts back what is missing and keeps the
# way out of a game and the way back to the built-in layout in reach.

const BUILT_IN := "res://data/menu.json"
const MARK := "omnimsx_menu"     # says what file this is, and its version
const VERSION := 1
const LARGEST := 1 << 20
const STYLES := ["tiles", "places"]
const WORDS := ["game", "library", "touch", "computer", "wide", "tall", "real-machines"]   # for "when"
# the page a menu starts with, and the items it is then given
const ROOTS := {"game": "game", "library": "library", "title": "title"}
# These cannot be hidden or lost: [item, where it is needed]
const KEPT := [["game.resume", "game"], ["game.exit", "game"], ["page:menu-layout", "game"],
	["library.folder", "library"], ["library.games", "library"], ["page:menu-layout", "library"], ["title.start", "title"]]

static var built: Dictionary = {}    # data/menu.json
static var now: Dictionary = {}      # what is drawn
static var notes: Array = []         # what settle() had to do to the player's file
static var broken := ""              # why the player's file is not used

static func own_path() -> String:
	return Omni.ui_path("menu.json")

static func boot() -> void:
	built = JSON.parse_string(FileAccess.get_file_as_string(BUILT_IN))
	now = built
	notes = []
	broken = ""
	if not FileAccess.file_exists(own_path()):
		return
	var r := read(own_path())
	if r.error == "":
		now = r.menu
		notes = r.notes
	else:
		broken = r.error

static func is_own() -> bool:
	return not is_same(now, built)

# --- files --------------------------------------------------------------------

# {"error": "" or why not, "menu": the settled layout, "notes": [...]}
static func read(path: String, how := parse) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "파일을 읽지 못했습니다"}
	if f.get_length() > LARGEST:
		return {"error": "메뉴 구성 파일이 아닙니다 (너무 큼)"}
	return how.call(f.get_as_text())

# what a file says, before anything is settled: {"error", "file"}
static func raw(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text.trim_prefix("\ufeff")) != OK:
		return {"error": "JSON 형식이 틀렸습니다 (%d번째 줄 근처)" % (json.get_error_line() + 1)}
	var d: Variant = json.data
	if not d is Dictionary or not d.has(MARK) or not d.get("pages") is Dictionary:
		return {"error": "메뉴 구성 파일이 아닙니다"}
	if not (d[MARK] is float or d[MARK] is int) or int(d[MARK]) > VERSION:
		return {"error": "더 새 버전의 앱에서 만든 메뉴 구성입니다"}
	return {"error": "", "file": d}

static func parse(text: String) -> Dictionary:
	var r := raw(text)
	if r.error != "":
		return r
	var said := []
	var menu := settle(r.file, said)
	return {"error": "", "menu": menu, "notes": said}

# Takes this layout from now on; false when it cannot be kept
static func take(menu: Dictionary, said: Array) -> bool:
	DirAccess.make_dir_recursive_absolute(own_path().get_base_dir())
	if not write(own_path(), menu):
		return false
	now = menu
	notes = said
	broken = ""
	return true

static func to_built_in() -> void:
	DirAccess.remove_absolute(own_path())
	now = built
	notes = []
	broken = ""

# beside the file first: a full disk leaves the old one
static func write(path: String, menu: Dictionary) -> bool:
	var f := FileAccess.open(path + ".part", FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_string(text_of(menu))
	f.close()
	if not ok or DirAccess.rename_absolute(path + ".part", path) != OK:
		DirAccess.remove_absolute(path + ".part")
		return false
	return true

# One item a line, to be read and changed by hand
static func text_of(menu: Dictionary) -> String:
	var out := "{\n\t\"%s\": %d,\n" % [MARK, VERSION]
	if menu.has("help"):
		out += "\t\"help\": " + lines_of(menu.help, 1) + ",\n"
	if not menu.get("hidden", []).is_empty():
		out += "\t\"hidden\": " + lines_of(menu.hidden, 1) + ",\n"
	out += "\t\"pages\": {\n"
	var parts := []
	for id in menu.pages:
		parts.append("\t\t%s: %s" % [word(id), dict_of(menu.pages[id], 2)])
	out += ",\n".join(parts) + "\n\t}"
	if menu.has("origin"):
		out += ",\n\t\"origin\": {\n" + ",\n".join(menu.origin.keys().map(func(k): return "\t\t%s: %s" % [word(k), word(menu.origin[k])])) + "\n\t}"
	return out + "\n}\n"

static func word(v: Variant) -> String:
	return JSON.stringify(v, "", false)

static func lines_of(list: Array, deep: int) -> String:
	if list.is_empty():
		return "[]"
	var tabs := "\t".repeat(deep + 1)
	return "[\n" + ",\n".join(list.map(func(x): return tabs + (dict_of(x, deep + 1) if x is Dictionary else word(x)))) + "\n" + "\t".repeat(deep) + "]"

static func dict_of(d: Dictionary, deep: int) -> String:
	return "{" + ", ".join(d.keys().map(func(k): return word(k) + ": " + (lines_of(d[k], deep) if k in ["items", "related"] else word(d[k])))) + "}"

# --- one entry of a list --------------------------------------------------------
# "# words" a heading, "id" an item, {"note": ...} small print,
# {"style": "tiles", "items": [...]} a block of keys, {"id": ..., "text": ...}

static func id_of(e: Variant) -> String:
	if e is String:
		return "" if e.begins_with("#") else e
	return str(e.get("id", "")) if e is Dictionary else ""

static func words_of(e: Variant) -> Array:
	var w: Variant = e.get("when", []) if e is Dictionary else []
	return w if w is Array else [w]

# every entry of a page that is an item: [entry, "items" or "related"]
static func entries(page: Dictionary) -> Array:
	var out := []
	for e in page.get("items", []):
		if e is Dictionary and e.has("style"):
			for x in e.items:
				out.append([x, "items"])
		else:
			out.append([e, "items"])
	for e in page.get("related", []):
		out.append([e, "related"])
	return out.filter(func(x): return id_of(x[0]) != "")

static func is_link(id: String) -> bool:
	return id.begins_with("page:")

# where an item leads: [[page, scope], ...]
static func leads(id: String, scope: String, defs: Dictionary) -> Array:
	var out := []
	if is_link(id):
		out.append([id.trim_prefix("page:"), scope])
	for t in defs.get(id, {}).get("to", []):
		out.append(t if t is Array else [t, scope])
	return out

static func known(id: String, scope: String, defs: Dictionary, pages: Dictionary) -> bool:
	if id.begins_with("setting:"):
		return scope in ["game", "library", "title"]
	if is_link(id):
		var p := id.trim_prefix("page:")
		# made for one thing (a file, a slot), only code can open it; or a page
		# of another menu
		return pages.has(p) and (defs.has(id) or not MenuItems.NEEDS.has(p) and not owned().has(id))
	return defs.has(id)

# the links that only some menu's table has: no other menu can follow them
static var owned_links: Dictionary = {}
static func owned() -> Dictionary:
	if owned_links.is_empty():
		var all := {}
		for d in all_defs().values():
			for id in d:
				if is_link(id):
					all[id] = true
		owned_links = all
	return owned_links

static func all_defs() -> Dictionary:
	var out := {}
	for s in ROOTS:
		out[s] = MenuItems.new().defs(s)
	return out

# The pages one can walk to: {"page scope": true}. sure: without the links
# that are only there at times.
static func reach(pages: Dictionary, defs: Dictionary, sure := false, roots := ROOTS.keys()) -> Dictionary:
	var seen := {}
	var todo := roots.map(func(s): return [ROOTS[s], s])
	while not todo.is_empty():
		var at: Array = todo.pop_back()
		var key := "%s %s" % at
		if seen.has(key) or not pages.has(at[0]):
			continue
		seen[key] = true
		for t in MenuItems.MADE.get(at[0], []):
			if not sure:
				todo.append([t, at[1]])
		for x in entries(pages[at[0]]):
			var id := id_of(x[0])
			if not known(id, at[1], defs[at[1]], pages):
				continue
			if sure and not always(x[0], at[1], defs[at[1]]):
				continue
			todo.append_array(leads(id, at[1], defs[at[1]]))
	return seen

static func always(e: Variant, scope: String, defs: Dictionary) -> bool:
	return not defs.get(id_of(e), {}).has("when") and words_of(e).all(func(w): return w == ("game" if scope == "game" else "library"))

# --- the player's file ------------------------------------------------------------

static func settle(file: Dictionary, said: Array) -> Dictionary:
	var defs := all_defs()
	var somewhere := func(id: String, pages: Dictionary) -> bool:
		if id.begins_with("setting:"):
			return Advanced.is_placeable(id.trim_prefix("setting:"))
		return ROOTS.keys().any(func(s): return known(id, s, defs[s], pages))
	var kept_ids := KEPT.map(func(k): return k[0])
	var hidden := []
	if file.get("hidden") is Array:
		for id in file.hidden:
			if not id is String:
				continue
			if id in kept_ids:
				said.append("\"%s\"은(는) 숨길 수 없습니다" % name_of(id))
			else:
				hidden.append(id)
	# the pages of the file, in the order of the built-in ones; then new ones
	var pages := {}
	var names: Array = built.pages.keys()
	for id in file.pages:
		if not id in names:
			names.append(id)
	var placed := {}
	for id in names:
		var mine: Variant = file.pages.get(id)
		if not mine is Dictionary:
			if file.pages.has(id):
				said.append("화면 \"%s\"의 내용이 잘못되어 기본 구성을 씁니다" % id)
				if not built.pages.has(id):
					continue
			pages[id] = built.pages[id].duplicate(true)
			continue
		var p := {}
		var base: Dictionary = built.pages.get(id, {})
		p["title"] = mine.title if good_title(mine.get("title")) else base.get("title", id)
		if good_title(mine.get("title-library")):
			p["title-library"] = mine["title-library"]
		for icon in [mine.get("icon"), base.get("icon")]:
			if icon is String and is_icon(icon):
				p["icon"] = icon
				break
		if MenuItems.MADE.has(id):
			pass   # what is on it is the app's work
		elif mine.get("items") is Array:
			p["items"] = mine.items.map(func(e): return clean(e, true))
		else:
			p["items"] = base.get("items", []).duplicate(true)
		p["related"] = mine.related.map(func(e): return clean(e, false)) if mine.get("related") is Array else base.get("related", []).duplicate(true)
		pages[id] = p
		p["own"] = true
	# what is unknown or hidden goes out
	for id in pages:
		var drop := func(e: Variant) -> bool:
			if e == null:
				return true
			var i := id_of(e)
			if i == "":
				return false
			if i in hidden:
				return true
			if not somewhere.call(i, pages):
				said.append("모르는 항목: " + i)
				return true
			return false
		sift(pages[id], func(e): return not drop.call(e))
		if pages[id].get("own", false):
			for x in entries(pages[id]):
				placed[id_of(x[0])] = true
	# an item is where the file has it: not also on a page the file leaves out
	for id in pages:
		if not pages[id].has("own"):
			sift(pages[id], func(e): return id_of(e) == "" or is_link(id_of(e)) or not placed.has(id_of(e)))
		pages[id].erase("own")
	# What is nowhere goes back to its built-in page: items of a newer app,
	# a line lost by hand. First the pages, so that there is somewhere to go.
	var back := []
	for round_ in 20:
		var there := reach(pages, defs)
		var changed := false
		for id in built.pages:
			for x in entries(built.pages[id]):
				var i := id_of(x[0])
				if i in hidden:
					continue
				var missing := true
				if is_link(i):
					var to := i.trim_prefix("page:")
					missing = not ROOTS.keys().any(func(s): return there.has("%s %s" % [to, s]))
				else:
					missing = not pages.keys().any(func(q): return ROOTS.keys().any(func(s): return there.has("%s %s" % [q, s]) and known(i, s, defs[s], pages)) \
						and entries(pages[q]).any(func(y): return id_of(y[0]) == i))
				if not missing or not ROOTS.keys().any(func(s): return there.has("%s %s" % [id, s])):
					continue
				put(pages[id], x, built.pages[id])
				if not i in back:
					back.append(i)
				changed = true
				there = reach(pages, defs)
		if not changed:
			break
	# the ways that must always be there
	for k in KEPT:
		var sure := reach(pages, defs, true, [k[1]])
		if not pages.keys().any(func(q): return sure.has("%s %s" % [q, k[1]]) and entries(pages[q]).any(func(y): return id_of(y[0]) == k[0] and always_kept(y[0], k))):
			var root: Dictionary = pages[ROOTS[k[1]]]
			sift(root, func(e): return id_of(e) != k[0])
			put(root, [k[0], "related" if k[0] == "page:menu-layout" and k[1] == "library" else "items"], built.pages[ROOTS[k[1]]])
			if not k[0] in back:
				back.append(k[0])
	if not back.is_empty():
		said.append("빠져 있어 제자리에 둔 항목: " + ", ".join(back.map(name_of)))
	var out := {}
	if built.has("help"):
		out["help"] = built.help
	if not hidden.is_empty():
		out["hidden"] = hidden
	out["pages"] = pages
	return out

# its own "when" in code (no folder linked yet) is no way to lose it
static func always_kept(e: Variant, k: Array) -> bool:
	return words_of(e).all(func(w): return w == ("game" if k[1] == "game" else "library"))

static func good_title(t: Variant) -> bool:
	return t is String and t.strip_edges() != ""

static func is_icon(name: String) -> bool:
	return name.is_valid_filename() and ResourceLoader.exists("res://icons/%s.svg" % name)

# one entry as it may be written, or null
static func clean(e: Variant, block: bool) -> Variant:
	if e is String:
		return e if e.strip_edges() != "" else null
	if not e is Dictionary:
		return null
	if block and e.get("style") in STYLES and e.get("items") is Array:
		return {"style": e.style, "items": e.items.map(func(x): return clean(x, false))}
	var out := {}
	for k in ["id", "note", "text", "icon", "sub", "now", "when"]:
		if not e.has(k):
			continue
		var v: Variant = e[k]
		match k:
			"now": if v is bool: out[k] = v
			"icon": if v is String and is_icon(v): out[k] = v
			"when":
				var w := (v if v is Array else [v]).filter(func(x): return x in WORDS) as Array
				if not w.is_empty():
					out[k] = w[0] if w.size() == 1 else w
			_: if v is String and (k == "sub" or v.strip_edges() != ""): out[k] = v
	return out if out.has("id") or out.has("note") else null

static func sift(page: Dictionary, good: Callable) -> void:
	for list in ["items", "related"]:
		if not page.has(list):
			continue
		for e in page[list]:
			if e is Dictionary and e.has("style"):
				e.items = e.items.filter(good)
		page[list] = page[list].filter(func(e): return e is Dictionary and e.has("style") or good.call(e))

# the entry at the end of the same kind of list as on the built-in page
static func put(page: Dictionary, x: Array, base: Dictionary) -> void:
	if x[1] == "related":
		page["related"] = page.get("related", []) + [x[0]]
		return
	for block in base.get("items", []):
		if block is Dictionary and block.has("style") and block.items.any(func(e): return id_of(e) == id_of(x[0])):
			for mine in page.get("items", []):
				if mine is Dictionary and mine.get("style") == block.style:
					mine.items.append(x[0])
					return
			page["items"] = page.get("items", []) + [{"style": block.style, "items": [x[0]]}]
			return
	page["items"] = page.get("items", []) + [x[0]]

# what the built-in layout says of an item: its name, icon and small print.
# A page has its own name and icon: what one link to it says is that link's.
static func base_of(id: String) -> Dictionary:
	if is_link(id):
		return {}
	for p in built.pages.values():
		for x in entries(p):
			if x[0] is Dictionary and id_of(x[0]) == id:
				return x[0]
	return {}

static func name_of(id: String) -> String:
	var b := base_of(id)
	if b.has("text"):
		return b.text
	if is_link(id) and built.pages.has(id.trim_prefix("page:")):
		return title_of(built.pages[id.trim_prefix("page:")], "library")
	if id.begins_with("setting:"):
		return str(Advanced.data.settings.get(id.trim_prefix("setting:"), {}).get("title", id))
	return id

# {"title": "고급", "title-library": "고급 설정"}: another name in the launcher
static func title_of(p: Dictionary, scope: String) -> String:
	return str(p.get("title-library", p.get("title", "")) if scope != "game" else p.get("title", ""))

# --- drawing ------------------------------------------------------------------

# The page for a PageStack. more: what code adds or sets itself ("title",
# "full_title", "build" for the pages in MenuItems.MADE, ...)
static func page(id: String, items: MenuItems, more := {}) -> Dictionary:
	var out := {"id": id,
		"title": func(): return title_of(now.pages.get(id, {}), items.scope),
		"build": func(body: VBoxContainer): build(body, id, items),
		"related": func(): return related(id, items)}
	out.merge(more, true)
	return out

static func is_shown(e: Variant, id: String, items: MenuItems, defs: Dictionary) -> bool:
	if not words_of(e).all(items.is_now):
		return false
	if id == "":
		return true
	if not known(id, items.scope, defs, now.pages):
		return false
	if id.begins_with("setting:"):
		return not items.setting(id).is_empty()
	var d: Dictionary = defs.get(id, {})
	if d.has("when") and not d.when.call():
		return false
	if is_link(id) and not d.has("when"):
		# a page of nothing but settings this machine does not have
		var on_it := entries(now.pages[id.trim_prefix("page:")])
		if not on_it.is_empty() and on_it.all(func(x): return id_of(x[0]).begins_with("setting:")):
			return on_it.any(func(x): return not items.setting(id_of(x[0])).is_empty())
	return true

static func build(body: VBoxContainer, id: String, items: MenuItems) -> void:
	var defs := items.defs(items.scope)
	items.fresh()
	var after := []
	var waiting := []    # a heading with nothing under it is not drawn
	for e in now.pages.get(id, {}).get("items", []):
		if e is String and e.begins_with("#"):
			waiting = [UI.section(e.trim_prefix("#").strip_edges())]
			continue
		var before := body.get_child_count()
		for w in waiting:
			body.add_child(w)
		var with_head := body.get_child_count()
		if e is Dictionary and e.has("style"):
			draw_block(body, e, items, defs, after)
		else:
			draw_entry(body, e, items, defs, after)
		if body.get_child_count() == with_head:
			for w in waiting:
				body.remove_child(w)
		else:
			waiting = []
		assert(body.get_child_count() >= before)
	for w in waiting:
		w.free()
	for f in after:
		f.call(body)

static func draw_block(body: VBoxContainer, block: Dictionary, items: MenuItems, defs: Dictionary, after: Array) -> void:
	var cells := Cells.actions() if block.style == "tiles" else Cells.even()
	var others := []
	for e in block.items:
		var id := id_of(e)
		if id == "" or not is_shown(e, id, items, defs):
			continue
		var l := look(e, id, items, defs)
		if not l.has("act"):
			others.append(e)   # not a key: under the block
		elif block.style == "tiles":
			cells.add_child(UI.tile(l.icon, l.text, l.main, l.act, items.tile_height(), l.get("leave", false)))
		else:
			cells.add_child(UI.place(l.icon, l.text, l.now, l.act))
	if cells.get_child_count() > 0:
		body.add_child(cells)
	else:
		cells.free()
	for e in others:
		draw_entry(body, e, items, defs, after)

static func draw_entry(body: VBoxContainer, e: Variant, items: MenuItems, defs: Dictionary, after: Array) -> void:
	var id := id_of(e)
	if not is_shown(e, id, items, defs):
		return
	if id == "":
		if e is Dictionary and e.has("note"):
			body.add_child(UI.caption(e.note))
		return
	var d: Dictionary = defs.get(id, {})
	if d.has("build"):
		d.build.call(body, text_for(e, id, items))
		if d.has("after"):
			after.append(d.after)
		return
	if id.begins_with("setting:"):
		body.add_child(items.adv.row(items.setting(id)))
		return
	var l := look(e, id, items, defs)
	body.add_child(UI.row(l.text, l.sub, l.value, l.act, l.tail))

static func text_for(e: Variant, id: String, items: MenuItems) -> String:
	if e is Dictionary and e.has("text"):
		return e.text
	var base := base_of(id)
	if base.has("text"):
		return base.text
	return title_of(now.pages.get(id.trim_prefix("page:"), {}), items.scope) if is_link(id) else ""

# how an item looks as a key: {text, icon, now, sub, value, main, act, tail}
# with_now: false where the value is not shown, it may take a look at every file
static func look(e: Variant, id: String, items: MenuItems, defs: Dictionary, with_now := true) -> Dictionary:
	var d: Dictionary = defs.get(id, {})
	if d.has("build"):
		return {}
	if id.begins_with("setting:"):
		var s := items.setting(id)
		return {"text": Advanced.title_of(s), "icon": "sliders", "now": Advanced.value_text(s), "main": false, "act": func(): items.pages.push(items.adv.setting_page(s))}
	var base := base_of(id)
	var target := id.trim_prefix("page:")
	var out := {"main": d.get("main", false), "leave": d.get("leave", false), "tail": d.tail.call() if d.has("tail") else null}
	var text := text_for(e, id, items)
	out["text"] = d.text.call(text) if d.has("text") else text
	out["icon"] = d.icon.call() if d.has("icon") else (e.get("icon", "") if e is Dictionary else "")
	if out.icon == "":
		out.icon = base.get("icon", now.pages.get(target, {}).get("icon", "sliders"))
	if not with_now:
		out["now"] = ""
	elif d.has("now"):
		out["now"] = str(d.now.call())
	elif is_link(id):
		var n := items.changed_on(target)
		out["now"] = "%d개" % n if n > 0 else ""
	else:
		out["now"] = ""
	out["sub"] = e.sub if e is Dictionary and e.has("sub") else (str(d.sub.call()) if d.has("sub") else str(base.get("sub", "")))
	out["value"] = str(d.value.call()) if d.has("value") else ("" if out.sub != "" else out.now)
	if d.has("do"):
		out["act"] = d.do
	elif d.has("go"):
		out["act"] = func(): items.pages.push(d.go.call())
	else:
		out["act"] = func(): go(target, items)
	return out

# Where the player came from, except for pages about one file or button:
# back there, not a second one on top
static func go(target: String, items: MenuItems) -> void:
	var stack := items.pages.stack
	var at := stack.size() - 2
	while at > 0 and stack[at].get("id", "") != target and MenuItems.NEEDS.has(stack[at].get("id", "")):
		at -= 1
	if at >= 0 and stack[at].get("id", "") == target:
		stack.resize(at + 2)
		items.pages.back()
	else:
		items.pages.push(page(target, items))

static func related(id: String, items: MenuItems) -> Array:
	var defs := items.defs(items.scope)
	items.fresh()
	var out := []
	for e in now.pages.get(id, {}).get("related", []):
		var i := id_of(e)
		if i == "" or not is_shown(e, i, items, defs):
			continue
		var l := look(e, i, items, defs, e is Dictionary and e.get("now", false))
		if l.has("act"):
			out.append([l.text, l.act, l.now])
	return out
