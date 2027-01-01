extends Node
# OmniMSX app state (autoload "Omni"): folders, library, machines,
# extensions, system ROMs, per-game records and app settings.
#
# Folders (same split as the Tauri app, project decision 2026-12-14):
# - user folder (OPENMSX_HOME): Documents/OmniMSX on desktop, with
#   share/systemroms, share/software/{roms,disks,tapes}, savestates, ...
# - app data: openmsx/ (OPENMSX_USER_DATA: settings.xml), ui/ (OmniMSX
#   records), system/ (the core's share copy)

signal library_changed
signal storage_changed          # Android: folder linked, or a sync finished
signal files_received(result: Dictionary)   # Android: "open with"/share
signal folder_linked
signal folder_refused      # Android: the folder picker was left without a folder
var menu_wanted := false      # the next file picked is a layout of the menus (menu_layout.gd)
signal receiving_started   # files_received follows when they are in place

const LAYOUT_MARK := "OmniMSX layout 1"
const CART_EXT := ["rom", "ri", "mx1", "mx2", "col", "sg", "sc"]
const DISK_EXT := ["dsk", "di1", "di2", "dmk", "xsa"]
const TAPE_EXT := ["cas", "wav", "tsx"]
const HDD_EXT := ["hdd", "sdc"]
const RAW_EXT := ["img", "ima"]     # floppy or hard disk, by size
const HDD_MIN := 3 << 20            # a .dsk larger than any floppy
const DEFAULT_MACHINE := "C-BIOS_MSX2+"
const CBIOS := [
	{"id": "C-BIOS_MSX2+", "mf": "C-BIOS", "code": "MSX2+", "type": "MSX2+", "region": "int", "roms": [], "builtin": true},
	{"id": "C-BIOS_MSX2", "mf": "C-BIOS", "code": "MSX2", "type": "MSX2", "region": "int", "roms": [], "builtin": true},
	{"id": "C-BIOS_MSX1", "mf": "C-BIOS", "code": "MSX1", "type": "MSX", "region": "int", "roms": [], "builtin": true},
]
const EXT_GROUPS := {
	"sound": "소리", "fdd": "디스크 드라이브", "hdd": "하드디스크·SD", "flash": "멀티롬·저장 카트리지",
	"sram": "멀티롬·저장 카트리지", "mem": "메모리", "gfx": "그래픽", "comm": "MIDI·통신",
	"jp": "일본어", "etc": "기타·개발용",
}

var user_dir := ""
var data_dir := ""
var machines: Array = []
var extensions: Array = []
var romtypes: Array = []   # [{id, name}] from openMSX (data/romtypes.json)
# the mappers most cartridges need when openMSX guesses wrong
const COMMON_MAPPERS := ["ASCII8", "ASCII16", "Konami", "KonamiSCC", "Mirrored", "Normal", "ASCII8SRAM8", "ASCII16SRAM2", "RType", "CrossBlaim", "GameMaster2", "Zemina80in1"]
var settings := {"screen": "sharp"}
var sysrom_sha1 := {}        # sha1 -> path
var library: Array = []      # [{key, title, files:[path], kind}]
var hidden_games: Array = []  # games the user took off the list (record "hidden")
# Android: the OmniMSX plugin (godot/android/plugin). The user folder is
# Documents/OmniMSX by the Storage Access Framework; openMSX runs on a
# private mirror (user_dir) that is synced down and up around games.
var android: Object = null
var syncing := false
var sync_up_pending := false   # asked while another sync ran
var game_running := false      # set by the game view
var game_open := false         # the game view is up (main.gd): its screen direction holds
var sync_down_pending := false

func _ready() -> void:
	data_dir = OS.get_user_data_dir()
	var env := OS.get_environment("OMNIMSX_HOME")
	if env != "":
		user_dir = env
	elif OS.get_name() == "Android":
		user_dir = data_dir + "/home"   # mirror of Documents/OmniMSX
	elif OS.get_name() == "iOS":
		# Godot's data folder is the app's Documents there, which the Files
		# app shows as "OmniMSX": that is the user folder, and the app's own
		# files go out of sight
		user_dir = data_dir
		data_dir = user_dir.get_base_dir() + "/Library/Application Support/OmniMSX"
	else:
		user_dir = documents_dir() + "/OmniMSX"
	ensure_layout()
	machines = CBIOS.duplicate(true) + load_json("res://data/machines.json", [])
	extensions = load_json("res://data/extensions.json", [])
	romtypes = load_json("res://data/romtypes.json", [])
	settings.merge(load_json(ui_path("settings.json"), {}), true)
	var device: String = settings.get("audio_device", "")
	if device != "" and device in AudioServer.get_output_device_list():
		AudioServer.output_device = device
	var first_desktop := Desktop.on() and not settings.has("old_app_seen")
	if first_desktop:
		OpenMsxHome.take_over_settings()
	Menu.boot()
	write_openmsx_settings()
	scan_sysroms()
	scan_library()
	if first_desktop:
		if OpenMsxHome.take_over_games() > 0:
			scan_library()
		settings["old_app_seen"] = true
		save_settings()
	if Engine.has_singleton("OmniMSX"):
		android = Engine.get_singleton("OmniMSX")
		android.folder_result.connect(_on_folder_result, CONNECT_DEFERRED)
		android.files_received.connect(func(_n): take_received(), CONNECT_DEFERRED)
		if android.hasFolder():
			sync_down()
		take_received.call_deferred()

# The documents folder. Godot asks the program xdg-user-dir on Linux, which
# a small system may not have: then the file it would read, then ~/Documents.
static func documents_dir() -> String:
	var dir := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if OS.get_name() != "Linux" or (dir != "" and dir != "/" and dir != OS.get_environment("HOME")):
		return dir
	var config := OS.get_environment("XDG_CONFIG_HOME")
	var text := FileAccess.get_file_as_string((config if config != "" else OS.get_environment("HOME") + "/.config") + "/user-dirs.dirs")
	var m := RegEx.create_from_string("(?m)^XDG_DOCUMENTS_DIR=\"(.+)\"").search(text)
	if m != null:
		return m.get_string(1).replace("$HOME", OS.get_environment("HOME")).trim_suffix("/")
	return OS.get_environment("HOME") + "/Documents"

# a file that is not in the user folder: it is only read
func is_outside(path: String) -> bool:
	return not path.begins_with(user_dir + "/")

# --- work in other threads ---------------------------------------------------

# Godot wants every task waited for: with one that was not, the app crashed
# when it closed (heap corruption, Godot 4.5).
var tasks: Array[int] = []

func work(what: Callable) -> void:
	for id in tasks.filter(WorkerThreadPool.is_task_completed):
		WorkerThreadPool.wait_for_task_completion(id)
		tasks.erase(id)
	tasks.append(WorkerThreadPool.add_task(what))

func _exit_tree() -> void:
	for id in tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	tasks.clear()

# --- Android user folder ----------------------------------------------------

func has_folder() -> bool:
	return android == null or android.hasFolder()

# where the user's folder is, as the user knows it
func folder_label() -> String:
	if android != null:
		return android.folderPath() if android.hasFolder() else "연결 안 됨"
	return user_dir

func request_folder() -> void:
	if android != null:
		android.requestFolder()

func _on_folder_result(ok: bool) -> void:
	if ok:
		folder_linked.emit()
		sync_down()
	storage_changed.emit()
	if not ok and not has_folder():
		folder_refused.emit()

# folder -> mirror, in a worker thread (it reads the whole folder)
func sync_down() -> void:
	if android == null:
		return
	if syncing:
		sync_down_pending = true   # e.g. a folder linked during an upload
		return
	syncing = true
	storage_changed.emit()
	var gone := forget_later
	forget_later = []
	work(func():
		for rel in gone:
			android.deleteInFolder(rel)
		android.syncDown(user_dir)
		_sync_done.call_deferred(true))

# mirror -> folder: what openMSX wrote, and files received here
func sync_up() -> void:
	if android == null:
		return
	if syncing:
		sync_up_pending = true
		return
	syncing = true
	work(func():
		android.syncUp(user_dir)
		android.syncUpFolder(user_dir + "/share/systemroms", "share/systemroms")
		android.syncUpFolder(user_dir + "/logs", "logs")
		android.syncUpFolder(user_dir + "/" + MenuLayout.DIR, MenuLayout.DIR)
		android.moveVideos(user_dir + "/" + Recording.DIR)
		_sync_done.call_deferred(false))

# a finished recording into the phone's folder, at once: other apps see it
# there, and it does not take its place twice
func move_videos() -> void:
	if android == null:
		return
	var a: Object = android
	work(func():
		a.moveVideos(user_dir + "/" + Recording.DIR)
		storage_changed.emit.call_deferred())

func _sync_done(rescan: bool) -> void:
	syncing = false
	if rescan:
		scan_sysroms()
		scan_library()
	storage_changed.emit()
	if sync_up_pending:
		sync_up_pending = false
		sync_up()
	elif sync_down_pending and not game_running:
		sync_down_pending = false
		sync_down()

# --- crash record -------------------------------------------------------------
# The core writes its log to logs/core-last.txt while a game runs and adds
# the call stack if the app crashes; a clean stop ends it with a marker.

func crash_log_path() -> String:
	return user_dir + "/logs/core-last.txt"

# the record of a game that ended in a crash, or "" (read once per start)
var crash_checked := false
var crash_text := ""

func last_crash() -> String:
	if not crash_checked:
		crash_checked = true
		var t := FileAccess.get_file_as_string(crash_log_path())
		if t != "" and not t.contains("*** clean stop") and not ended_in_background(t):
			crash_text = t
	return crash_text

# the last mark is "*** backgrounded": the system ended the app while it
# was in the background (it does that), not a crash
static func ended_in_background(t: String) -> bool:
	var at := t.rfind("*** ")
	return at >= 0 and t.substr(at).begins_with("*** backgrounded")

func forget_crash() -> void:
	crash_text = ""
	DirAccess.rename_absolute(crash_log_path(), user_dir + "/logs/core-crash-seen.txt")

# The system's file picker; chosen files arrive like "open with" (signal
# files_received). False where the desktop has no such dialog.
func can_pick_files() -> bool:
	return android != null or DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)

func pick_files() -> void:
	if android != null:
		android.pickFiles()
	elif can_pick_files():
		DisplayServer.file_dialog_show("파일 고르기", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, PackedStringArray(),
			func(ok: bool, paths: PackedStringArray, _filter: int):
				if ok and not paths.is_empty():
					receive_later(paths))

func take_received() -> void:
	if android == null:
		return
	var paths: PackedStringArray = android.received()
	if paths.is_empty():
		return
	receive_later(paths, true)

static func describe_received(r: Dictionary) -> String:
	var parts := []
	if r.games > 0: parts.append("게임 파일 %d개" % r.games)
	if r.sysroms > 0: parts.append("시스템 ROM %d개" % r.sysroms)
	if r.same > 0: parts.append("이미 있는 파일 %d개" % r.same)
	if r.skipped > 0: parts.append("모르는 파일 %d개 건너뜀" % r.skipped)
	if r.get("archives", 0) > 0: parts.append("열 수 없는 압축 파일 %d개 (zip만 됩니다)" % r.archives)
	return "받음: " + ", ".join(parts) if not parts.is_empty() else ""

# --- folders ---------------------------------------------------------------

func ensure_layout() -> void:
	for d in ["share/systemroms", "share/software/roms", "share/software/disks",
			"share/software/tapes", "share/software/harddisks", Media.MY_DIR, MenuLayout.DIR, "savestates", "screenshots", "persistent"]:
		DirAccess.make_dir_recursive_absolute(user_dir + "/" + d)
	for d in ["openmsx", "ui/game", "system", "saves"]:
		DirAccess.make_dir_recursive_absolute(data_dir + "/" + d)
	var mark := user_dir + "/.omnimsx"
	if not FileAccess.file_exists(mark):
		var f := FileAccess.open(mark, FileAccess.WRITE)
		if f:
			f.store_string(LAYOUT_MARK + "\n")

func ui_path(name: String) -> String:
	return data_dir + "/ui/" + name

# openMSX looks for system ROMs and software in its file pool: point it at
# the user folder, and a linked openMSX folder's after it, in settings.xml.
# openMSX keeps the file after that; on a computer only the pool is written
# anew when it changed.
func write_openmsx_settings() -> void:
	var path := data_dir + "/openmsx/settings.xml"
	var there := FileAccess.file_exists(path)
	if there and android != null:
		return
	var pool := "{-path {%s/share/systemroms} -types system_rom} {-path {%s/share/software} -types {rom disk tape}}" % [user_dir, user_dir]
	if OpenMsxHome.linked_dir("systemroms") != "":
		pool += " {-path {%s} -types system_rom}" % OpenMsxHome.linked_dir("systemroms")
	if OpenMsxHome.linked_dir("software") != "":
		pool += " {-path {%s} -types {rom disk tape}}" % OpenMsxHome.linked_dir("software")
	pool += " {-path {{{$OPENMSX_SYSTEM_DATA}}/systemroms} -types system_rom}"
	if there:
		var old := FileAccess.get_file_as_string(path)
		var m := RegEx.create_from_string("<setting id=\"__filepool\">([^<]*)</setting>").search(old)
		if m == null or m.get_string(1).xml_unescape() == pool:
			return
		var out := FileAccess.open(path, FileAccess.WRITE)
		if out:
			out.store_string(old.substr(0, m.get_start(1)) + pool.xml_escape() + old.substr(m.get_end(1)))
		return
	var xml := "<!DOCTYPE settings SYSTEM 'settings.dtd'>\n<settings>\n  <settings>\n    <setting id=\"__filepool\">%s</setting>\n  </settings>\n</settings>\n" % pool.xml_escape()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(xml)

func core_env() -> void:
	OS.set_environment("OMNIMSX_OPENMSX_HOME", user_dir)
	OS.set_environment("OMNIMSX_OPENMSX_USER_DATA", data_dir + "/openmsx")

# --- json ------------------------------------------------------------------

func load_json(path: String, fallback: Variant) -> Variant:
	if not FileAccess.file_exists(path):
		return fallback
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return fallback if v == null else v

func save_json(path: String, value: Variant) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(value, "\t"))

# --- screen direction ------------------------------------------------------
# While a game is on: "auto" follows the phone (and its rotation lock),
# "landscape"/"portrait" stay that way round (both ways up). The launcher
# always follows the phone.

const ORIENTATIONS := [["auto", "자동"], ["landscape", "가로"], ["portrait", "세로"]]

func can_rotate() -> bool:
	return OS.has_feature("mobile") or OS.get_environment("OMNIMSX_TOUCH") != ""

func orientation() -> String:
	return settings.get("orientation", "auto")

func set_orientation(mode: String) -> void:
	settings["orientation"] = mode
	save_settings()
	if game_open:
		apply_orientation(mode)

# What the camera, the rounded corners and the home bar take from the edges:
# left, top, right, bottom in the app's units. OMNIMSX_SAFE=<l,t,r,b> tries it.
func safe() -> Vector4:
	var env := OS.get_environment("OMNIMSX_SAFE").split_floats(",", false)
	if env.size() == 4:
		return Vector4(env[0], env[1], env[2], env[3])
	if not OS.has_feature("mobile"):
		return Vector4.ZERO
	var all := Rect2(Vector2.ZERO, Vector2(DisplayServer.window_get_size()))
	var free := all.intersection(Rect2(DisplayServer.get_display_safe_area()))
	if not free.has_area():
		return Vector4.ZERO
	var unit := maxf(0.1, get_viewport().get_final_transform().get_scale().x)
	return Vector4(free.position.x, free.position.y, all.end.x - free.end.x, all.end.y - free.end.y) / unit

func apply_orientation(mode: String) -> void:
	if OS.has_feature("mobile"):
		DisplayServer.screen_set_orientation({
			"landscape": DisplayServer.SCREEN_SENSOR_LANDSCAPE,
			"portrait": DisplayServer.SCREEN_SENSOR_PORTRAIT}.get(mode, DisplayServer.SCREEN_SENSOR))
	elif can_rotate() and mode != "auto":
		# a phone tried out on a desktop: turn the window instead
		var win := get_window()
		if (win.size.x > win.size.y) != (mode == "landscape"):
			win.size = Vector2i(win.size.y, win.size.x)

# 화면 방향 chips, for the in-game screen page and the launcher's defaults
func build_orientation(body: VBoxContainer, changed: Callable, title: String) -> void:
	if not can_rotate():
		return
	body.add_child(UI.section(title))
	var list := []
	for o in ORIENTATIONS:
		list.append(UI.chip(o[1], orientation() == o[0], func():
			set_orientation(o[0])
			changed.call()))
	body.add_child(UI.chips(list))
	body.add_child(UI.caption("자동: 기기를 돌리는 대로 (기기의 회전 잠금을 따름) · 가로, 세로: 게임 중에는 그 방향으로 고정"))

func save_settings() -> void:
	save_json(ui_path("settings.json"), settings)

# --- system ROMs -----------------------------------------------------------

static func sha1_of(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	while f.get_position() < f.get_length():
		ctx.update(f.get_buffer(1 << 20))
	return ctx.finish().hex_encode()

# sha1 of every file under share/systemroms, cached by path + size + time
# known: path -> sha1 of files just written, not read again for it
func scan_sysroms(known := {}) -> void:
	var cache: Dictionary = load_json(ui_path("sysrom-cache.json"), {})
	var fresh := {}
	sysrom_sha1.clear()
	var files := list_files(user_dir + "/share/systemroms", true)
	if OpenMsxHome.linked_dir("systemroms") != "":
		files.append_array(list_files(OpenMsxHome.linked_dir("systemroms"), true))
	for path in files:
		var stamp := "%d:%d" % [FileAccess.get_size(path), FileAccess.get_modified_time(path)]
		var sha: String = cache.get(path, {}).get("sha1", "") if cache.get(path, {}).get("stamp", "") == stamp else ""
		if sha == "":
			sha = known[path] if known.has(path) else sha1_of(path)
		fresh[path] = {"stamp": stamp, "sha1": sha}
		sysrom_sha1[sha] = path
	save_json(ui_path("sysrom-cache.json"), fresh)

# real machines that have all their ROMs
func ready_machines() -> int:
	return machines.filter(func(m): return not m.get("builtin", false) and machine_ready(m)).size()

func machine_ready(m: Dictionary) -> bool:
	for rom in m.get("roms", []):
		var found := false
		for sha in rom[1]:
			if sysrom_sha1.has(sha):
				found = true
				break
		if not found:
			return false
	return true

func extension_ready(e: Dictionary) -> bool:
	return machine_ready(e)

func machine_by_id(id: String) -> Dictionary:
	for m in machines:
		if m.id == id:
			return m
	return {}

func machine_name(id: String) -> String:
	var m := machine_by_id(id)
	if m.is_empty():
		return id
	return "%s %s" % [m.mf, m.code]

func extension_by_id(id: String) -> Dictionary:
	for e in extensions:
		if e.id == id:
			return e
	return {}

# --- cartridge slots ---------------------------------------------------------
# A game cartridge and cartridge extensions (sound cartridges, disk drives,
# flash carts) share the machine's cartridge slots, mostly two. When they do
# not fit, a slot expander goes in first: it takes one slot and gives four
# (openMSX "slotexpander"). Checked in openMSX: C-BIOS MSX2+ with a game ROM
# and two cartridge extensions fails to start ("Not enough free cartridge
# slots"; the core then starts C-BIOS without extensions), with the
# expander all of them run.
const EXPANDER := "slotexpander"

func machine_slots(machine_id: String) -> int:
	return int(machine_by_id(machine_id).get("slots", 2))

# {need, have, expander (added by the app), ok}
func slot_plan(game_kind: String, machine_id: String, exts: Array, roms := 0) -> Dictionary:
	var need := (1 if game_kind == "rom" else 0) + roms
	var has_expander := false
	for id in exts:
		if id == EXPANDER:
			has_expander = true
		elif int(extension_by_id(id).get("slot", 0)) == 1:
			need += 1
	var have := machine_slots(machine_id)
	if has_expander:
		have += 3
	var plan := {"need": need, "have": have, "expander": false, "ok": need <= have}
	if not plan.ok and not has_expander and need <= have + 2:   # expander uses one of them
		plan.expander = true
		plan.have = have + 3
		plan.ok = true
	return plan

# the extensions a game starts with: the chosen ones, an expander first if needed
# (roms: how many are plugged in beside the game)
func start_extensions(game_kind: String, machine_id: String, exts: Array, roms := 0) -> Array:
	var out := exts.duplicate()
	if slot_plan(game_kind, machine_id, exts, roms).expander:
		out.push_front(EXPANDER)
	return out.slice(0, 10)

# extensions most used over all games (quick pick), most first
func frequent_extensions(limit := 8) -> Array:
	var count := {}
	var dir := ui_path("game")
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".json"):
			continue
		var rec: Dictionary = load_json(dir + "/" + f, {})
		for id in rec.get("exts", []):
			count[id] = count.get(id, 0) + 1
		for id in rec.get("ext_uses", {}):
			count[id] = count.get(id, 0) + int(rec.ext_uses[id])
	var ids := count.keys().filter(func(id): return id != EXPANDER and extension_ready(extension_by_id(id)))
	ids.sort_custom(func(a, b): return count[a] > count[b])
	return ids.slice(0, limit)

# machines the games use, most first, then the default and the usual ones
func frequent_machines(limit := 8) -> Array:
	var count := {}
	var dir := ui_path("game")
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".json"):
			var id: String = load_json(dir + "/" + f, {}).get("machine", "")
			if id != "":
				count[id] = count.get(id, 0) + 1
	var ids := count.keys()
	ids.sort_custom(func(a, b): return count[a] > count[b])
	for id in [game_record(DEFAULTS_KEY).get("machine", DEFAULT_MACHINE), DEFAULT_MACHINE] + REAL_MACHINES:
		if not id in ids:
			ids.append(id)
	return ids.filter(func(id):
		var m := machine_by_id(id)
		return not m.is_empty() and machine_ready(m)).slice(0, limit)

func extension_names(ids: Array) -> String:
	return "없음" if ids.is_empty() else ", ".join(ids.map(extension_name))

func extension_name(id: String) -> String:
	for e in extensions:
		if e.id == id:
			return e.get("name", e.code)
	return id

# --- library ---------------------------------------------------------------

static func list_files(dir: String, recursive: bool) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if not f.begins_with("."):
			out.append(dir + "/" + f)
	if recursive:
		for sub in d.get_directories():
			if not sub.begins_with("."):
				out.append_array(list_files(dir + "/" + sub, true))
	return out

# size: of a file that is not on the disk (in a zip); else it is looked up
static func kind_of(path: String, size := -1) -> String:
	var ext := path.get_extension().to_lower()
	if ext in HDD_EXT:
		return "hdd"
	if ext in RAW_EXT or ext == "dsk":
		return "hdd" if (size if size >= 0 else FileAccess.get_size(path)) >= HDD_MIN else "disk"
	if ext == "gz":
		ext = path.get_basename().get_extension().to_lower()
	if ext in CART_EXT:
		return "rom"
	if ext in DISK_EXT:
		return "disk"
	if ext in TAPE_EXT:
		return "tape"
	return ""

# file-name rule of the Tauri app: <game> = title, other chars -> _, max 40
static func game_key(title: String) -> String:
	var re := RegEx.create_from_string("[^A-Za-z0-9가-힣_-]")
	return re.sub(title, "_", true).left(40)

func scan_library() -> void:
	var paths := Array(list_files(user_dir + "/share/software", true)).filter(func(f):
		return kind_of(f) != "" and not f.begins_with(Media.my_dir() + "/"))
	# a linked openMSX folder's, and files the earlier app used in place
	var seen := {}
	for f in paths:
		seen[f.get_file()] = true
	var more := Array(list_files(OpenMsxHome.linked_dir("software"), true)) if OpenMsxHome.linked_dir("software") != "" else []
	for f in more + settings.get("outside", []):
		if FileAccess.file_exists(f) and kind_of(f) != "" and not (seen.has(f.get_file()) and same_as_mine(f, paths)):
			paths.append(f)
	var games := DiskNames.games(paths, settings.get("apart", []).map(Media.from_record))
	for g in games:
		g.files.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)   # Disk 2 before Disk 10
	give_keys(games)
	tell_apart(games)
	library = []
	hidden_games = []
	for g in games:
		if g.kind == "disk" and g.files.size() > 1:
			take_over_records(g)
		g["record"] = game_record(g.key)
		g["file_title"] = g.title
		if g.record.get("title", "") != "":
			g.title = g.record.title
		if g.record.get("hidden", false):
			hidden_games.append(g)
		else:
			library.append(g)
	library.sort_custom(func(a, b):
		var ta: float = a.record.get("played", 0.0)
		var tb: float = b.record.get("played", 0.0)
		return ta > tb if ta != tb else a.title.naturalnocasecmp_to(b.title) < 0)
	library_changed.emit()

# --- which records are whose --------------------------------------------------
# An item's records and saved states go by its key. Many titles make the same
# key (it has 40 characters, and all but letters and digits are "_" in it), so
# ui/keys.json says which file each key belongs to. The first one keeps the
# plain key; another item gets one with a checksum in it.

func base_key(g: Dictionary) -> String:
	# a hard disk is not one of the disks of a game of that name
	return game_key(g.title) if g.kind != "hdd" else game_key(g.title).left(36) + "_HDD"

func own_key(base: String, path: String, taken: Dictionary) -> String:
	var of := Media.to_record(path)
	var key := ""
	while key == "" or taken.has(key):
		of = of.md5_text()
		key = base.left(33) + "_" + of.left(6)
	return key

func give_keys(games: Array) -> void:
	var owners: Dictionary = load_json(ui_path("keys.json"), {})   # key -> file
	var before := owners.duplicate()
	var key_of := {}
	for key in owners:
		key_of[owners[key]] = key
	var used := {}
	var take := func(g: Dictionary, key: String):
		g["key"] = key
		used[key] = true
		owners[key] = Media.to_record(g.files[0])
	for g in games:
		for f in g.files:
			var key: String = key_of.get(Media.to_record(f), "")
			if key != "" and not used.has(key):
				take.call(g, key)
				break
	# a file that is gone, and one of its name elsewhere: it was moved. Or one
	# of its title: another version in its place
	for same in [func(f): return f.get_file(), func(f): return kind_of(f, 0) + DiskNames.parse(f).title]:
		var lost := {}
		for key in owners:
			var path := Media.from_record(owners[key])
			if not used.has(key) and not is_outside(path) and not path.begins_with(Media.my_dir() + "/") and not FileAccess.file_exists(path):
				lost[same.call(path)] = key
		for g in games:
			if not g.has("key") and lost.has(same.call(g.files[0])):
				take.call(g, lost[same.call(g.files[0])])
				lost.erase(same.call(g.files[0]))
	var want := {}
	for g in games:
		if not g.has("key"):
			(want.get_or_add(base_key(g), []) as Array).append(g)
	for base in want:
		var list: Array = want[base]
		# before 0.4.41 all of these were one item
		var shared: bool = not owners.has(base) and list.size() > 1
		list.sort_custom(func(a, b): return a.files[0].naturalnocasecmp_to(b.files[0]) < 0)
		var states := {}   # state -> item, of those another one than the first may own
		if shared:
			states = owners_of_states(base, list)
			var last := there_first(list, states.get(autosave_name(base), list[0]))
			list.erase(last)
			list.push_front(last)
		for g in list:
			take.call(g, base if not owners.has(base) else own_key(base, g.files[0], owners))
		if shared:
			for g in list.slice(1):
				hand_on(base, g.key, states.keys().filter(func(st): return is_same(states[st], g)))
	if owners != before:
		save_json(ui_path("keys.json"), owners)

# The key of a file in "내 미디어", which is started by itself
func my_key(path: String) -> String:
	var owners: Dictionary = load_json(ui_path("keys.json"), {})
	var rel := Media.to_record(path)
	if owners.find_key(rel) != null:
		return owners.find_key(rel)
	var base := game_key("my_" + path.get_file().get_basename())
	var key := base if not owners.has(base) or not FileAccess.file_exists(Media.from_record(owners[base])) else own_key(base, path, owners)
	owners[key] = rel
	save_json(ui_path("keys.json"), owners)
	return key

# The record is of the item that was there first, not the one that sorts
# first: the oldest file (one received has the time it came in). Files that
# came together say nothing; then the one played last.
func there_first(games: Array, played: Dictionary) -> Dictionary:
	var by_time := games.map(func(g): return [FileAccess.get_modified_time(g.files[0]), g])
	by_time.sort_custom(func(a, b): return a[0] < b[0])
	return by_time[0][1] if by_time[1][0] > by_time[0][0] + 2 else played

# {state: item}: which cartridge the saved states of a shared key are of. A
# state has the checksum of the ROM in it. Others stay with the first item.
func owners_of_states(key: String, games: Array) -> Dictionary:
	var out := {}
	var roms := {}
	for s in SavedStates.of(key):
		if roms.is_empty():
			for g in games:
				if g.kind == "rom":
					roms[sha1_of(g.files[0])] = g
		var sha := SavedStates.first_in(SavedStates.path(s.state), roms.keys())
		if sha != "":
			out[s.state] = roms[sha]
	return out

# Another item goes on with the machine, extensions and so on of this one,
# and with those of its saved states that are the other's
func hand_on(from: String, to: String, states: Array = []) -> void:
	var old := game_record(from)
	if not old.is_empty() and not FileAccess.file_exists(ui_path("game/%s.json" % to)):
		var rec := old.duplicate(true)
		for what in ["title", "own_disk", "state_sources"]:
			rec.erase(what)
		if states.is_empty():   # never played: what was found out about the other ROM is not its own
			for what in ["played", "romtype", "romtypes", "slots", "beside"]:
				rec.erase(what)
		var sources := {}
		for st in states:
			if old.get("state_sources", {}).has(st):
				sources[to + st.trim_prefix(from)] = old.state_sources[st]
		if not sources.is_empty():
			rec["state_sources"] = sources
		if not rec.is_empty():
			save_game_record(to, rec)
	var dir := user_dir + "/savestates/"
	var gone := []
	for st in states:
		for ext in [".oms", ".png", ".media.json"]:
			if FileAccess.file_exists(dir + st + ext) and DirAccess.rename_absolute(dir + st + ext, dir + to + st.trim_prefix(from) + ext) == OK:
				gone.append("savestates/" + st + ext)
	if not gone.is_empty():
		forget_in_folder(gone)
		sync_up.call_deferred()

# Takes files of an item out of it, each to be an item of its own (false: puts
# them back). The one with the first file keeps the records and saves.
func set_apart(g: Dictionary, files: Array, on := true) -> void:
	var apart: Array = settings.get("apart", []).duplicate()
	for f in files:
		apart.erase(Media.to_record(f))
		if on:
			apart.append(Media.to_record(f))
	settings["apart"] = apart
	save_settings()
	scan_library()
	if not on:
		return
	for other in library + hidden_games:
		if other.key != g.key and other.files.any(func(f): return f in g.files):
			hand_on(g.key, other.key)
	scan_library()

# the files that were one item with this one before they were taken apart
func joint_files(g: Dictionary) -> Array:
	if not g.has("joint"):
		return []
	var out := []
	for other in library + hidden_games:
		if other.kind == g.kind and other.get("joint", other.get("file_title", "")) == g.joint:
			out.append_array(other.files)
	return out if out.size() > 1 else []

# Items of one title get their file name, or their folder or type, into it;
# long titles that start alike get a "tail": the list cuts titles at the end
func tell_apart(games: Array) -> void:
	for name in [func(g): return DiskNames.base_name(g.files[0]),
			func(g): return "%s (%s)" % [g.title, g.files[0].get_base_dir().get_file()],
			func(g): return "%s (%s)" % [g.title, g.files[0].get_extension()]]:
		var same := {}
		for g in games:
			(same.get_or_add(g.kind + g.title, []) as Array).append(g)
		for list in same.values():
			if list.size() > 1 and list.any(func(g): return name.call(g) != name.call(list[0])):
				for g in list:
					if g.files.size() == 1:
						g.title = name.call(g)
	var starts := {}
	for g in games:
		starts[g.title.left(24)] = starts.get(g.title.left(24), 0) + 1
	for g in games:
		if g.title.length() > 30 and starts[g.title.left(24)] > 1:
			g["tail"] = "…" + g.title.right(18)

# is a file from outside also in the user folder (same name and content)?
func same_as_mine(path: String, mine: Array) -> bool:
	for f in mine:
		if f != path and f.get_file() == path.get_file() and FileAccess.get_size(f) == FileAccess.get_size(path) and sha1_of(f) == sha1_of(path):
			return true
	return false

# Disks that were games of their own before 0.4.33 (names it did not know)
# are one game now: it goes on with the record and saves of the one played
# last. The old ones stay where they are.
func take_over_records(g: Dictionary) -> void:
	if FileAccess.file_exists(ui_path("game/%s.json" % g.key)):
		return
	var from := ""
	var last := -1.0
	for f in g.files:
		var old := game_key(DiskNames.old_title(f))
		if old == g.key or not FileAccess.file_exists(ui_path("game/%s.json" % old)):
			continue
		var played: float = game_record(old).get("played", 0.0)
		if played > last:
			last = played
			from = old
	if from == "":
		return
	var rec := game_record(from)
	if rec.has("state_sources"):
		var kept := {}
		for st in rec.state_sources:
			kept[g.key + st.trim_prefix(from)] = rec.state_sources[st]
		rec.state_sources = kept
	save_game_record(g.key, rec)
	for st in ["_auto", "_quick"]:
		for ext in [".oms", ".png", ".media.json"]:
			var path: String = user_dir + "/savestates/" + from + st + ext
			if FileAccess.file_exists(path):
				DirAccess.copy_absolute(path, user_dir + "/savestates/" + g.key + st + ext)
	if android != null:
		sync_up.call_deferred()

# Removes a game's files from the user folder (and on Android from
# Documents/OmniMSX), with its records and saves.
func delete_game(g: Dictionary) -> void:
	var paths: Array = g.files.duplicate()
	for s in SavedStates.of(g.key):
		for ext in [".oms", ".png", ".media.json"]:
			paths.append(user_dir + "/savestates/" + s.state + ext)
	DirAccess.remove_absolute(ui_path("game/%s.json" % g.key))
	# the key is free again: a new version may have the same one
	var owners: Dictionary = load_json(ui_path("keys.json"), {})
	owners.erase(g.key)
	save_json(ui_path("keys.json"), owners)
	delete_files(paths)
	scan_library()

# deletes files of the user folder, on Android also from Documents/OmniMSX
func delete_files(paths: Array) -> void:
	var rels := PackedStringArray()
	for f in paths:
		if not FileAccess.file_exists(f) or is_outside(f):
			continue   # what is not ours is only read
		DirAccess.remove_absolute(f)
		rels.append(f.trim_prefix(user_dir + "/"))
	forget_in_folder(rels)

# Files that are gone here go in Documents/OmniMSX too: the mirror would
# bring them back otherwise. The folder lock may be held by a sync, so not
# on the main thread.
var forget_later := []   # gone before the plugin was there: first thing in sync_down()

func forget_in_folder(rels: Array) -> void:
	if android == null:
		if OS.get_name() == "Android":
			forget_later.append_array(rels)
	elif not rels.is_empty():
		var a: Object = android
		work(func():
			for rel in rels:
				a.deleteInFolder(rel))

# Defaults for games that have no machine or extensions of their own
# (Arthur 12-17): kept like a game's record, under this key
const DEFAULTS_KEY := "_defaults"

func machine_of(rec: Dictionary) -> String:
	if rec.has("machine"):
		return rec.machine
	return game_record(DEFAULTS_KEY).get("machine", DEFAULT_MACHINE)

# --- what a game's media need -----------------------------------------------
# C-BIOS starts cartridges only (it has no BASIC and no disk or tape
# routines), so a disk, tape or hard disk needs a real machine; a hard disk
# also needs its cartridge, whose DOS 2 / Nextor kernel wants 128 KB of
# mapped memory. Checked in openMSX, all with a blank hard disk of ours:
# NMS 8250 and FS-A1GT save on it, FS-A1WSX (64 KB) only with a memory
# mapper extension.

# machines to start such games with, when the user has not picked one
const REAL_MACHINES := ["Panasonic_FS-A1WSX", "Panasonic_FS-A1WX", "Philips_NMS_8250", "Panasonic_FS-A1GT",
	"Panasonic_FS-A1ST", "Philips_NMS_8255", "Philips_NMS_8245", "Sony_HB-F1XDJ", "Sony_HB-F1XV", "Sony_HB-F700P"]
# hard disk cartridges the app plugs in by itself, best first
const HDD_EXTENSIONS := ["SunriseIDE_Nextor", "ide"]

# "fdc", "tape", "mapper" (for a hard disk): what the game's files and the
# media put into its other slots need
func media_needs(g: Dictionary) -> Array:
	var kinds := [g.get("kind", "rom")]
	for id in Media.remembered(game_record(g.key)):
		kinds.append(Media.slot(id)[2])
	var needs := []
	for pair in [["disk", "fdc"], ["tape", "tape"], ["hdd", "mapper"]]:
		if pair[0] in kinds:
			needs.append(pair[1])
	return needs

func machine_has(id: String, needs: Array) -> bool:
	var has: Array = machine_by_id(id).get("has", [])
	return needs.all(func(n): return n in has)

# a machine that can be started now and has all of it, or ""
func suggest_machine(needs: Array) -> String:
	for id in REAL_MACHINES:
		if machine_has(id, needs) and machine_ready(machine_by_id(id)):
			return id
	for type in ["MSX2+", "MSXturboR", "MSX2", "MSX"]:
		for m in machines:
			if m.type == type and machine_has(m.id, needs) and machine_ready(m):
				return m.id
	return ""

# the machine a game starts with: its own, else the default; a default
# C-BIOS gives way to a real machine when the media need one
func machine_for(g: Dictionary) -> String:
	var rec := game_record(g.key)
	var id := machine_of(rec)
	if not rec.has("machine") and id.begins_with("C-BIOS"):
		var needs := media_needs(g)
		if not needs.is_empty():
			var real := suggest_machine(needs)
			if real != "":
				return real
	return id

func is_hdd_extension(id: String) -> bool:
	return extension_by_id(id).get("cat", "") == "hdd" or id == "Carnivore2"

# the hard disk cartridge to plug in (its ROM is there), or ""
func hdd_extension() -> String:
	for id in HDD_EXTENSIONS:
		if not extension_by_id(id).is_empty() and extension_ready(extension_by_id(id)):
			return id
	return ""

# the extensions a game starts with, a hard disk cartridge added when it
# has a hard disk and nothing to connect it to
func exts_for(g: Dictionary) -> Array:
	var exts := exts_of(game_record(g.key))
	if "mapper" in media_needs(g) and not exts.any(is_hdd_extension) \
			and not "hdd" in machine_by_id(machine_for(g)).get("has", []):
		var id := hdd_extension()
		if id != "":
			exts = exts + [id]
	return exts

# the ROMs a game was last played with in the other slots, as in its record
func beside(g: Dictionary) -> Array:
	return game_record(g.key).get("beside", []).filter(func(rel): return FileAccess.file_exists(Media.from_record(rel)))

func exts_of(rec: Dictionary) -> Array:
	if rec.has("exts"):
		return rec.exts
	return game_record(DEFAULTS_KEY).get("exts", []).duplicate()

# what media the machine takes, from its config (machines.json)
func media_summary(m: Dictionary) -> String:
	var parts := ["카트리지 슬롯 %d개" % machine_slots(m.id)]
	if m.id.begins_with("C-BIOS"):
		return "이 기종: " + parts[0] + " · 카트리지만 켭니다 (디스크, 테이프, 하드디스크는 실제 기종으로)"
	parts.append("디스크 드라이브 있음" if "fdc" in m.get("has", []) else "디스크 드라이브 없음 (확장으로 추가)")
	if not "tape" in m.get("has", []):
		parts.append("테이프 없음")
	return "이 기종: " + " · ".join(parts)

func game_record(key: String) -> Dictionary:
	return load_json(ui_path("game/%s.json" % key), {})

func save_game_record(key: String, rec: Dictionary) -> void:
	save_json(ui_path("game/%s.json" % key), rec)

func autosave_name(key: String) -> String:
	return key + "_auto"

func has_autosave(key: String) -> bool:
	return FileAccess.file_exists(user_dir + "/savestates/" + autosave_name(key) + ".oms")

# --- received files (drag and drop) ----------------------------------------

# Sorts dropped files into the user folder: system ROMs (known sha1) to
# share/systemroms, cartridges, disks and tapes to share/software/...
# Same content already there: kept once; same name, other content: "name-2".
# "paths" in the result: where the media ended up (also those that were
# there already). move: the files are ours to take (Android's inbox).
func receive(paths: PackedStringArray, move := false) -> Dictionary:
	var result := sort_in(paths, move)
	scan_sysroms(take_placed())
	scan_library()
	return result

# The same in a worker thread, for what the user opens in the launcher or on
# the phone: a full set of system ROMs takes long enough to look like a hang.
# One batch after another; files_received tells of each.
var receiving := false
var receive_queue: Array = []

func receive_later(paths: PackedStringArray, move := false) -> void:
	receive_queue.append([paths, move])
	if not receiving:
		_receive_next()

func _receive_next() -> void:
	receiving = true
	receiving_started.emit()
	var batch: Array = receive_queue.pop_front()
	work(func():
		var result := sort_in(batch[0], batch[1])
		_received.call_deferred(batch, result))

func _received(batch: Array, result: Dictionary) -> void:
	scan_sysroms(take_placed())
	scan_library()
	if batch[1]:   # Android's inbox: nothing of it stays there
		for p in batch[0]:
			DirAccess.remove_absolute(p)
	if game_running:
		sync_up_pending = true   # openMSX may be writing; after the game
	else:
		sync_up()
	receiving = false
	files_received.emit(result)
	if not receive_queue.is_empty() and not receiving:
		_receive_next()

# the sorting itself, one at a time; touches files only, no list of the app
var sorting := Mutex.new()

func sort_in(paths: PackedStringArray, move := false) -> Dictionary:
	sorting.lock()
	var result := _sort_in(paths, move)
	sorting.unlock()
	return result

func take_placed() -> Dictionary:
	sorting.lock()
	var known := placed_sha1
	placed_sha1 = {}
	sorting.unlock()
	return known

func _sort_in(paths: PackedStringArray, move: bool) -> Dictionary:
	var known_sysroms := {}
	for m in machines + extensions:
		for rom in m.get("roms", []):
			for sha in rom[1]:
				known_sysroms[sha] = true
	var result := {"games": 0, "sysroms": 0, "same": 0, "skipped": 0, "archives": 0, "zips": 0, "paths": [], "menus": []}
	for path in paths:
		if DirAccess.dir_exists_absolute(path):
			result = add_counts(result, _sort_in(list_files(path, true), move))
			continue
		var ext := path.get_extension().to_lower()
		if ext == "zip":
			result.zips += 1
			var r := receive_zip(path, known_sysroms)
			for k in r:
				result[k] += r[k]
			continue
		if ext in ["7z", "rar", "lzh", "tar", "tgz", "xz"]:
			result.archives += 1
			continue
		if ext == "json":
			var wrong: String = Menu.read(path, Menu.raw).error
			if wrong == "" and place_file(path, sha1_of(path), user_dir + "/" + MenuLayout.DIR, move) != "skipped":
				result.menus.append(last_placed)
			else:
				result["menu_error"] = wrong
				result.skipped += 1
			continue
		# no system ROM is that large: a hard disk image is not read for it
		var sha := sha1_of(path) if FileAccess.get_size(path) <= 16 << 20 else ""
		var dest_dir := ""
		if known_sysroms.has(sha):
			dest_dir = user_dir + "/share/systemroms"
		else:
			match kind_of(path):
				"rom": dest_dir = user_dir + "/share/software/roms"
				"disk": dest_dir = user_dir + "/share/software/disks"
				"tape": dest_dir = user_dir + "/share/software/tapes"
				"hdd": dest_dir = user_dir + "/share/software/harddisks"
		if dest_dir == "":
			result.skipped += 1
			continue
		var r := place_file(path, sha, dest_dir, move)
		if r != "skipped" and not dest_dir.ends_with("systemroms"):
			result.paths.append(last_placed)
		if r == "same":
			result.same += 1
		elif r == "skipped":
			result.skipped += 1
		elif dest_dir.ends_with("systemroms"):
			result.sysroms += 1
		else:
			result.games += 1
	return result

static func add_counts(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	for k in b:
		out[k] = out[k] + b[k] if out.has(k) else b[k]
	return out

func receive_zip(path: String, known_sysroms: Dictionary) -> Dictionary:
	var r := {"games": 0, "sysroms": 0, "same": 0, "skipped": 0, "zips": 0, "paths": []}
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		r.skipped += 1
		return r
	# first pass: which entries are known system ROMs. A zip that is mostly
	# system ROMs is a BIOS set: its other ROM files (other dumps, extension
	# firmware) go to systemroms too, not into the game library.
	var entries := []
	var known := 0
	for name in zip.get_files():
		if name.ends_with("/") or name.get_file().begins_with("."):
			continue
		var bytes := zip.read_file(name)
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA1)
		ctx.update(bytes)
		var sha := ctx.finish().hex_encode()
		var is_sys := known_sysroms.has(sha)
		if is_sys:
			known += 1
		entries.append([name, sha, is_sys])
	var bios_set := known > 0 and known * 2 >= entries.size()
	var set_dir := user_dir + "/share/software/" + path.get_file().get_basename()
	for e in entries:
		var name: String = e[0]
		var dest := ""
		var as_sys: bool = e[2] or (bios_set and (kind_of(name, 0) == "rom" or name.get_extension().to_lower() in ["bin", "sc"]))
		if as_sys:
			dest = user_dir + "/share/systemroms"
		elif kind_of(name, 0) != "":
			dest = set_dir
		if dest == "":
			r.skipped += 1
			continue
		var p := place(zip.read_file(name), e[1], dest, name.get_file())
		if p != "skipped" and not as_sys:
			r.paths.append(last_placed)
		if p == "same":
			r.same += 1
		elif p == "placed":
			r[("sysroms" if as_sys else "games")] += 1
		else:
			r.skipped += 1
	zip.close()
	return r

var last_placed := ""   # the path place() or place_file() used
var placed_sha1 := {}   # path -> sha1 of files just placed, for scan_sysroms

# "" + a free name for the file, or "same" when it is there already
func free_name(sha: String, dest_dir: String, file_name: String) -> Array:
	DirAccess.make_dir_recursive_absolute(dest_dir)
	var dest := dest_dir + "/" + file_name
	var n := 2
	while FileAccess.file_exists(dest):
		if sha1_of(dest) == sha:
			return ["same", dest]
		dest = "%s/%s-%d.%s" % [dest_dir, file_name.get_basename(), n, file_name.get_extension()]
		n += 1
	return ["", dest]

func place(bytes: PackedByteArray, sha: String, dest_dir: String, file_name: String) -> String:
	var found := free_name(sha, dest_dir, file_name)
	last_placed = found[1]
	if found[0] == "same":
		return "same"
	placed_sha1[last_placed] = sha
	var f := FileAccess.open(last_placed, FileAccess.WRITE)
	if f == null:
		return "skipped"
	return "placed" if f.store_buffer(bytes) else "skipped"

# the same for a file, copied piece by piece (hard disk images are large)
func place_file(src: String, sha: String, dest_dir: String, move: bool) -> String:
	if FileAccess.file_exists(dest_dir + "/" + src.get_file()) and sha == "":
		sha = sha1_of(src)
	var found := free_name(sha, dest_dir, src.get_file())
	last_placed = found[1]
	if src == last_placed or found[0] == "same":
		return "same"
	if move and DirAccess.rename_absolute(src, last_placed) == OK:
		return "placed"
	if DirAccess.copy_absolute(src, last_placed) != OK:
		DirAccess.remove_absolute(last_placed)
		return "skipped"
	return "placed"


# --- cartridge mapper (romtype) ---------------------------------------------
# openMSX guesses a ROM's mapper from its database and contents; when it
# guesses wrong the game shows garbage or hangs. The pick is kept per game
# (record "romtype", "" = automatic).

func mapper_name(id: String) -> String:
	if id == "":
		return "자동"
	for t in romtypes:
		if t.id == id:
			return "%s (%s)" % [id, t.name]
	return id

# a page body: the current mapper, the common ones, then all of them
func build_mapper_body(body: VBoxContainer, current: String, chosen: String, pick: Callable) -> void:
	if current != "":
		body.add_child(UI.caption("지금 쓰는 매퍼: " + mapper_name(current) + ("" if chosen != "" else " · 자동으로 고른 것")))
	body.add_child(UI.section("자주 쓰는 매퍼"))
	var common := [UI.chip("자동", chosen == "", func(): pick.call(""))]
	for id in COMMON_MAPPERS:
		common.append(UI.chip(id, chosen == id, func(): pick.call(id)))
	body.add_child(UI.chips(common))
	body.add_child(UI.caption("게임이 깨지거나 멈추면 다른 매퍼를 골라 보세요. 고른 매퍼는 이 게임에 기억됩니다."))
	body.add_child(UI.section("모든 매퍼 (%d개)" % romtypes.size()))
	AzIndex.fill(body, romtypes.filter(func(t): return not t.id in COMMON_MAPPERS), func(t): return t.id, func(t):
		return UI.row(t.id, t.name, "지금" if t.id == chosen else "", func(): pick.call(t.id)))
