extends Node
# OMNIMSX_TOUR=map: the layout of the menus (data/menu.json) against the code
# that draws it, and what happens to a player's own file: partial, wrong,
# old, or written to lock the player out. Shows each page once.

const FILLER := "res://content/hello.rom"
var root: Control
var dir := ""
var failed := 0

func check(what: String, ok: bool, more: Variant = "") -> void:
	if not ok:
		failed += 1
	print("map %s: %s%s" % ["ok" if ok else "FAIL", what, "" if ok else " | " + str(more)])

func wait(n := 2) -> void:
	for i in n:
		await get_tree().process_frame

func run(r: Node, d: String) -> void:
	root = r
	dir = d
	DirAccess.make_dir_recursive_absolute(d)
	Menu.to_built_in()
	built_in()
	files()
	hostile()
	await in_the_app()
	print("map done, %d failed" % failed)
	get_tree().quit(1 if failed > 0 else 0)

# --- the built-in layout -----------------------------------------------------------

func built_in() -> void:
	var m := Menu.built
	var defs := Menu.all_defs()
	check("the file is as the app writes it", Menu.text_of(m) == FileAccess.get_file_as_string(Menu.BUILT_IN))
	var there := Menu.reach(m.pages, defs)
	var lonely: Array = m.pages.keys().filter(func(id): return not Menu.ROOTS.keys().any(func(s): return there.has("%s %s" % [id, s])))
	check("every page can be reached", lonely.is_empty(), lonely)
	check("the app's own pages are in the file", MenuItems.MADE.keys().all(func(id): return m.pages.has(id) and not m.pages[id].has("items")), MenuItems.MADE.keys().filter(func(id): return not m.pages.has(id)))
	# every entry is known wherever its page is reached, unless it says where
	var wrong := []
	var used := {}
	var on := {}
	for id in m.pages:
		var p: Dictionary = m.pages[id]
		if not Menu.good_title(p.get("title")):
			wrong.append("%s has no title" % id)
		if p.has("icon") and not Menu.is_icon(p.icon):
			wrong.append("%s: icon %s" % [id, p.icon])
		for x in Menu.entries(p):
			var i := Menu.id_of(x[0])
			used[i] = true
			if x[1] == "items" and not Menu.is_link(i):
				on[i] = on.get(i, {})
				on[i][id] = true
			if not Menu.ROOTS.keys().any(func(s): return there.has("%s %s" % [id, s]) and not ("game" in Menu.words_of(x[0]) and s != "game") \
					and not ("library" in Menu.words_of(x[0]) and s == "game") and Menu.known(i, s, defs[s], m.pages)):
				wrong.append("%s on %s" % [i, id])
			if x[0] is Dictionary:
				if x[0].has("icon") and not Menu.is_icon(x[0].icon):
					wrong.append("%s: icon %s" % [i, x[0].icon])
				if Menu.clean(x[0], false) != x[0]:
					wrong.append("%s: an entry with something unknown in it" % i)
	check("every entry is known where it is", wrong.is_empty(), wrong)
	var unused := {}
	for s in defs:
		for id in defs[s]:
			if not used.has(id):
				unused[id] = true
	for root_page in ["page:game", "page:library", "page:title"]:
		unused.erase(root_page)
	check("everything the app can do is in a menu", unused.is_empty(), unused.keys())
	Advanced.load_data()
	var lost: Array = Advanced.data.settings.keys().filter(func(n): return not used.has("setting:" + n))
	check("every named setting of openMSX is in a menu", lost.is_empty(), lost)
	var strange := used.keys().filter(func(i): return i.begins_with("setting:") and not Advanced.is_placeable(i.trim_prefix("setting:")))
	check("no setting the app looks after itself", strange.is_empty(), strange)
	var twice := on.keys().filter(func(i): return on[i].size() > 1 and not i in ["library.folder", "orientation"])
	check("nothing is on two pages", twice.is_empty(), twice.map(func(i): return [i, on[i].keys()]))
	# where it is in openMSX's own menu, or why it is only here
	var origin: Dictionary = m.origin
	var untold := used.keys().filter(func(i): return not i.begins_with("setting:") and str(origin.get(i, "")).strip_edges() == "")
	check("openMSX's own place is noted for each", untold.is_empty(), untold)
	var gone := origin.keys().filter(func(i): return not used.has(i))
	check("and for nothing that is gone", gone.is_empty(), gone)
	for k in Menu.KEPT:
		check("%s is always there in %s" % k, kept(m, k, defs))

# can the player always get there
func kept(menu: Dictionary, k: Array, defs: Dictionary) -> bool:
	var sure := Menu.reach(menu.pages, defs, true, [k[1]])
	return menu.pages.keys().any(func(q): return sure.has("%s %s" % [q, k[1]]) and Menu.entries(menu.pages[q]).any(func(x): return Menu.id_of(x[0]) == k[0] and Menu.always_kept(x[0], k)))

# --- a file of the player ------------------------------------------------------------

func own(d: Dictionary) -> Dictionary:
	var out := {Menu.MARK: 1, "pages": {}}
	out.merge(d, true)
	return Menu.parse(JSON.stringify(out))

func page_has(menu: Dictionary, page: String, id: String) -> bool:
	return Menu.entries(menu.pages[page]).any(func(x): return Menu.id_of(x[0]) == id)

func without_origin(menu: Dictionary) -> Dictionary:
	var out := menu.duplicate()
	out.erase("origin")
	return out

func files() -> void:
	var plain := Menu.parse(Menu.text_of(without_origin(Menu.built)))
	check("saved and loaded: the same", plain.error == "" and plain.notes.is_empty() and Menu.text_of(plain.menu) == Menu.text_of(without_origin(Menu.built)), plain.get("notes"))
	var r := own({"pages": {"screen": {"title": "보기", "items": ["setting:gamma", {"id": "screen.effect", "text": "효과"}, "screen.size"]}}})
	check("a page of the file is as the file has it", r.menu.pages.screen.title == "보기" and Menu.id_of(r.menu.pages.screen.items[0]) == "setting:gamma" and r.menu.pages.screen.items[1].text == "효과")
	check("what was left out is back at its end", page_has(r.menu, "screen", "screen.border") and r.notes.size() == 1, r.notes)
	check("a setting moves, it is not doubled", not page_has(r.menu, "set-picture", "setting:gamma") and page_has(r.menu, "set-picture", "setting:contrast"))
	var h := own({"hidden": ["page:videos", "screen.effect", "game.exit"]})
	check("hidden is gone", not h.menu.pages.keys().any(func(p): return page_has(h.menu, p, "page:videos") or page_has(h.menu, p, "screen.effect")))
	check("the way out cannot be hidden", page_has(h.menu, "game", "game.exit") and h.notes.size() == 1, h.notes)
	check("hidden stays in the saved file", Menu.parse(Menu.text_of(h.menu)).menu.hidden == ["page:videos", "screen.effect"])
	var n := own({"pages": {"my-page": {"title": "내 화면", "items": ["setting:gamma", "screen.effect"]}, "game": {"items": [{"style": "places", "items": ["page:my-page"]}]}}})
	check("a page of one's own", page_has(n.menu, "game", "page:my-page") and page_has(n.menu, "my-page", "screen.effect") and not page_has(n.menu, "screen", "screen.effect"), n.notes)
	check("an unknown item is dropped and told", own({"pages": {"screen": {"items": ["screen.hologram"]}}}).notes.any(func(t): return t.contains("screen.hologram")))

func hostile() -> void:
	for t in ["", "{", "[]", "{}", "null", "{\"pages\": {}}", "{\"omnimsx_menu\": 1}", "{\"omnimsx_menu\": 1, \"pages\": []}", "{\"omnimsx_menu\": \"x\", \"pages\": {}}", "{\"omnimsx_menu\": 99, \"pages\": {}}"]:
		check("refused: " + t, Menu.parse(t).error != "")
	check("says which line is wrong", Menu.parse("{\n\"omnimsx_menu\": 1,\n\"pages\": {,}\n}").error.contains("3번째 줄"), Menu.parse("{\n\"omnimsx_menu\": 1,\n\"pages\": {,}\n}").error)
	var defs := Menu.all_defs()
	var everything: Array = Menu.KEPT.map(func(k): return k[0]) + Menu.built.pages.keys().map(func(p): return "page:" + p)
	var empty := {}
	for p in Menu.built.pages:
		empty[p] = {"title": "", "items": [], "related": []}
	var odd := {}
	for p in Menu.built.pages:
		odd[p] = {"title": 5, "icon": "../x", "items": [null, 3, [], {}, {"id": 7}, {"style": "tiles"}, {"style": "tiles", "items": [null, {"style": "places", "items": []}]}, {"id": "game.exit", "when": ["wide", "nonsense", 4]}], "related": [{}, 1, "#", "page:" + p]}
	for w in [["empty pages", {"pages": empty}], ["everything hidden", {"hidden": everything}], ["nonsense", {"pages": odd, "hidden": [1, {}]}], ["pages that are no pages", {"pages": {"game": 1, "library": "x", "title": null, "about": []}}],
			["the way back only in a hidden corner", {"pages": {"about": {"items": []}, "advanced": {"items": []}, "set-dev": {"items": ["page:menu-layout", "game.exit", "game.resume"]}}, "hidden": ["page:set-dev", "page:about", "page:advanced"]}],
			["the way out only sideways", {"pages": {"game": {"items": [{"id": "game.exit", "when": "wide"}, {"id": "page:menu-layout", "when": "touch"}, {"id": "page:advanced", "when": "wide"}]}}}]]:
		var r := own(w[1])
		var bad := Menu.KEPT.filter(func(k): return not kept(r.menu, k, defs))
		check("%s: the ways out stay" % w[0], r.error == "" and bad.is_empty(), [r.error, bad])
		check("%s: settled for good" % w[0], Menu.text_of(Menu.parse(Menu.text_of(r.menu)).menu) == Menu.text_of(r.menu))

# --- in the app -----------------------------------------------------------------------

func label(ps: PageStack, text: String) -> Button:
	for l in ps.find_children("*", "Label", true, false):
		if l.text == text and not l.is_queued_for_deletion() and l.is_visible_in_tree():
			var b: Node = l
			while b != null and not b is Button:
				b = b.get_parent()
			if b != null and not b.is_queued_for_deletion():
				return b
	for b in ps.find_children("*", "Button", true, false):
		if b.text == text and not b.is_queued_for_deletion():
			return b
	return null

func press(ps: PageStack, text: String) -> void:
	var b := label(ps, text)
	check("there is a key \"%s\"" % text, b != null, ps.title_label.text)
	if b != null:
		b.pressed.emit()
	await wait(3)

func snap(name: String) -> void:
	await wait(3)
	RenderingServer.force_draw()
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])

func shown(ps: PageStack) -> String:
	return ps.result_row.get_children().filter(func(c): return c is Label and not c.is_queued_for_deletion()).map(func(c): return c.text).reduce(func(a, b): return a + b, "")

func in_the_app() -> void:
	DirAccess.make_dir_recursive_absolute(MenuLayout.dir())
	for f in MenuLayout.files():
		DirAccess.remove_absolute(MenuLayout.dir() + "/" + f)
	FileAccess.open(Omni.user_dir + "/share/software/roms/Map.rom", FileAccess.WRITE).store_buffer(FileAccess.get_file_as_bytes(FILLER))
	Omni.scan_library()
	var ps: PageStack = root.launcher.pages
	ps.reset(root.launcher.library_page())
	await wait(3)
	await press(ps, "정보")
	await press(ps, "메뉴 구성")
	check("nothing to go back from", label(ps, "기본 메뉴로 돌아가기") == null)
	await snap("l1-layout")
	await press(ps, "지금 메뉴를 파일로 저장")
	check("a file is saved", MenuLayout.files().size() == 1 and shown(ps).begins_with("저장했습니다"), shown(ps))
	# changed by hand, as a player would
	var name: String = MenuLayout.files()[0]
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MenuLayout.dir() + "/" + name))
	d.pages.library.title = "내 게임"
	d.pages.screen.items.push_front("setting:gamma")
	d.pages["set-picture"]["items"].erase("setting:gamma")
	d.pages.game.items[1].items.reverse()
	FileAccess.open(MenuLayout.dir() + "/mine.json", FileAccess.WRITE).store_string(JSON.stringify(d))
	FileAccess.open(MenuLayout.dir() + "/broken.json", FileAccess.WRITE).store_string("{\n\"omnimsx_menu\": 1,,\n}")
	ps.refresh()
	await wait(3)
	await press(ps, "broken.json")
	check("a broken file changes nothing", not Menu.is_own() and shown(ps).contains("2번째 줄"), shown(ps))
	await press(ps, "mine.json")
	check("loaded at once", Menu.is_own() and Menu.notes.is_empty() and PageStack.text_of(ps.stack[0].title) == "내 게임" and ps.title_label.text == "메뉴 구성", Menu.notes)
	await snap("l2-loaded")
	# the app starts again
	Menu.boot()
	check("kept for the next start", Menu.is_own() and Menu.now.pages.library.title == "내 게임")
	DirAccess.remove_absolute(MenuLayout.dir() + "/mine.json")
	await in_a_game()
	ps = root.launcher.pages
	ps.reset(root.launcher.library_page())
	ps.push(root.launcher.menu().page("menu-layout"))
	await wait(3)
	await press(ps, "기본 메뉴로 돌아가기")
	check("the built-in menu again", not Menu.is_own() and not FileAccess.file_exists(Menu.own_path()) and PageStack.text_of(ps.stack[0].title) == "라이브러리")
	await press(ps, "되돌리기")
	check("and back", Menu.is_own() and Menu.now.pages.library.title == "내 게임")
	# a file that came in from outside is only offered; the one asked for is used
	var outside := dir + "/from-outside.json"
	d.pages.library.title = "밖에서"
	FileAccess.open(outside, FileAccess.WRITE).store_string(JSON.stringify(d))
	Omni.receive_later(PackedStringArray([outside]))
	await Omni.files_received
	await wait(3)
	check("offered, not taken", Menu.now.pages.library.title == "내 게임" and label(ps, "불러오기") != null, shown(ps))
	Omni.menu_wanted = true
	Omni.receive_later(PackedStringArray([outside]))
	await Omni.files_received
	await wait(3)
	check("picked: taken", Menu.now.pages.library.title == "밖에서", shown(ps))
	# a file of the app's data that got damaged
	FileAccess.open(Menu.own_path(), FileAccess.WRITE).store_string("{")
	Menu.boot()
	check("a damaged one: the built-in menu, and it says so", not Menu.is_own() and Menu.broken != "")
	Menu.to_built_in()
	ps.reset(root.launcher.library_page())

func in_a_game() -> void:
	root.launcher.play.emit(Omni.library.filter(func(g): return g.title == "Map")[0], false)
	while root.game_view == null or not root.game_view.running or root.game_view.gamepad == null:
		await wait()
	var gv: GameView = root.game_view
	await get_tree().create_timer(0.5).timeout
	gv.set_paused(true)
	await wait(3)
	var ps := gv.pages
	await snap("g1-own-menu")
	var names := ps.body.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("place") and not b.is_queued_for_deletion()).map(func(b): return b.get_meta("place"))
	check("the order of the file", names.find("미디어") > names.find("고급") and names.find("고급") >= 0, names)
	await press(ps, "화면")
	check("a setting of openMSX on another page", label(ps, "감마") != null)
	await snap("g2-screen")
	ps.push(gv.menu.page("menu-layout"))
	await wait(3)
	await press(ps, "기본 메뉴로 돌아가기")
	check("in a game too", not Menu.is_own() and gv.paused and ps.depth() == 2 and ps.title_label.text == "메뉴 구성")
	await press(ps, "되돌리기")
	var was := Menu.now
	Menu.now = own({"hidden": ["setting:gamma", "setting:umr_callback"]}).menu
	gv.menu.fresh()
	check("a hidden setting does not turn up among the others", not (gv.menu.rest(false) + gv.menu.rest(true)).any(func(d): return d.name in ["gamma", "umr_callback"]))
	Menu.now = was
	# every page with nothing but the layout to go by
	for id in Menu.now.pages:
		if MenuItems.MADE.has(id) or not Menu.reach(Menu.now.pages, Menu.all_defs()).has(id + " game"):
			continue
		ps.reset(gv.root_page())
		ps.push(gv.menu.page(id))
		await wait(1)
		check("page %s has something on it" % id, id == "set-other" or ps.body.get_children().any(func(c): return not c.is_queued_for_deletion()))
	gv.exit_game()
	await wait(10)
