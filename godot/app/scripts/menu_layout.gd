class_name MenuLayout
extends RefCounted
# 메뉴 구성: the layout of the menus as a file of its own (menu.gd). Saved
# ones are in the user folder's menu/; loading checks a file, takes what is
# good in it and keeps a copy in the app's data, so the file may go again.

const DIR := "menu"

static func dir() -> String:
	return Omni.user_dir + "/" + DIR

static func files() -> Array:
	var out := Array(DirAccess.get_files_at(dir())).filter(func(f): return f.get_extension().to_lower() == "json")
	out.sort_custom(func(a, b): return FileAccess.get_modified_time(dir() + "/" + a) > FileAccess.get_modified_time(dir() + "/" + b))
	return out

static func build_now(body: VBoxContainer, _m: MenuItems) -> void:
	body.add_child(UI.caption("메뉴의 자리, 순서, 이름, 묶음만 담은 파일입니다. 게임, 저장 상태, 다른 설정은 바뀌지 않습니다."))
	body.add_child(UI.info("지금 메뉴: " + ("불러온 구성" if Menu.is_own() else "앱의 기본 구성"), str(Omni.settings.get("menu_file", "")) if Menu.is_own() else "불러온 것이 없습니다"))
	if Menu.broken != "":
		body.add_child(UI.caption("불러왔던 구성을 쓰지 못해 기본 메뉴를 보여 줍니다: " + Menu.broken))
	for n in Menu.notes.slice(0, 6):
		body.add_child(UI.caption("· " + n))

static func build_built_in(body: VBoxContainer, m: MenuItems, title: String) -> void:
	if Menu.is_own() or Menu.broken != "":
		body.add_child(UI.row(title, "저장한 파일은 그대로 둡니다", "", func():
			var back: Variant = undo(m)
			Menu.to_built_in()
			show(m, "기본 메뉴로 돌아왔습니다", [back] if back != null else []), Control.new()))

static func build_save(body: VBoxContainer, m: MenuItems, title: String) -> void:
	body.add_child(UI.row(title, "%s/%s 폴더에 만듭니다" % [Omni.folder_label(), DIR], "", func(): save(m), Control.new()))

static func save(m: MenuItems) -> void:
	var name := free_file()
	DirAccess.make_dir_recursive_absolute(dir())
	# without the notes on openMSX's own menu: those are for the app's makers
	var menu := Menu.now.duplicate()
	menu.erase("origin")
	if not Menu.write(dir() + "/" + name, menu):
		m.pages.result("저장하지 못했습니다. 저장 공간을 확인해 주세요")
		return
	share_folder()
	m.pages.refresh()
	var next := []
	if Omni.android != null:
		next.append(["공유", func(): Omni.android.shareText(name, Menu.text_of(menu))])
	elif Desktop.on():
		next.append(["폴더 열기", func(): OS.shell_open(dir())])
	m.pages.result("저장했습니다: " + name, next)

static func free_file() -> String:
	var d := Time.get_date_dict_from_system()
	var base := "menu-%04d%02d%02d" % [d.year, d.month, d.day]
	var n := 1
	while FileAccess.file_exists("%s/%s%s.json" % [dir(), base, "" if n == 1 else "-%d" % n]):
		n += 1
	return base + ("" if n == 1 else "-%d" % n) + ".json"

# Android: into the folder the user sees
static func share_folder() -> void:
	if Omni.android != null and Omni.android.hasFolder():
		var android: Object = Omni.android
		var from := dir()
		Omni.work(func(): android.syncUpFolder(from, DIR))

static func build_load(body: VBoxContainer, m: MenuItems, title: String) -> void:
	body.add_child(UI.section(title))
	var list := files()
	if list.is_empty():
		body.add_child(UI.caption("저장한 메뉴 구성이 없습니다. 위에서 저장한 파일을 고쳐서 불러오면 됩니다."))
	for f in list:
		body.add_child(UI.row(f, SavedStates.when(FileAccess.get_modified_time(dir() + "/" + f)), "", func(): take(m, dir() + "/" + f), Control.new()))
	if Omni.can_pick_files():
		body.add_child(UI.row("다른 파일 고르기", "고른 파일은 %s 폴더에도 넣어 둡니다" % DIR, "", func():
			Omni.menu_wanted = true
			Omni.pick_files()))
	# not in a game: reading the folder again would bring old saved states back
	if Omni.android != null and m.gv == null:
		body.add_child(UI.row("폴더 다시 읽기", "파일을 직접 고치거나 넣었을 때", "", func(): Omni.sync_down(), Control.new()))

# one that puts back what is used now
static func undo(m: MenuItems) -> Variant:
	if Menu.broken != "":
		return null
	var own := Menu.is_own()
	var was := Menu.now
	var said := Menu.notes
	var file := str(Omni.settings.get("menu_file", ""))
	return ["되돌리기", func():
		if own:
			if not Menu.take(was, said):
				m.pages.result("되돌리지 못했습니다. 저장 공간을 확인해 주세요")
				return
			name_it(file)
		else:
			Menu.to_built_in()
		show(m, "되돌렸습니다", [])]

static func name_it(file: String) -> void:
	Omni.settings["menu_file"] = file
	Omni.save_settings()

static func take(m: MenuItems, path: String) -> bool:
	var r := Menu.read(path)
	if r.error != "":
		m.pages.result("불러오지 못했습니다. %s. 메뉴는 그대로입니다" % r.error)
		return false
	var back: Variant = undo(m)
	if not Menu.take(r.menu, r.notes):
		m.pages.result("불러오지 못했습니다. 저장 공간을 확인해 주세요")
		return false
	name_it(path.get_file())
	show(m, "불러왔습니다: " + path.get_file(), [back] if back != null else [])
	return true

# this page again, on top of the new first page
static func show(m: MenuItems, text: String, next: Array) -> void:
	m.pages.reset(m.gv.root_page() if m.gv != null else m.launcher.library_page())
	m.pages.push(m.page("menu-layout"))
	m.pages.result(text, next)

# Files that came in (picked, dropped, opened with the app) and are layouts:
# the one picked on the page is used, another one is only offered.
static func received(m: MenuItems, result: Dictionary) -> bool:
	var paths: Array = result.get("menus", [])
	var wanted := Omni.menu_wanted
	Omni.menu_wanted = false
	if paths.is_empty():
		if not wanted or result.games + result.sysroms + result.same > 0:
			return false
		m.pages.result("불러오지 못했습니다. %s. 메뉴는 그대로입니다" % result.get("menu_error", "메뉴 구성 파일이 아닙니다"))
		return true
	if m.gv != null and not m.gv.paused:
		m.gv.set_paused(true)
	var path: String = paths[0]
	if wanted:
		take(m, path)
	else:
		show(m, "메뉴 구성을 받았습니다: " + path.get_file(), [["불러오기", func(): take(m, path)]])
	return true
