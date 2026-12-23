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

const LAYOUT_MARK := "OmniMSX layout 1"
const CART_EXT := ["rom", "ri", "mx1", "mx2", "col", "sg", "sc"]
const DISK_EXT := ["dsk", "di1", "di2", "dmk", "xsa"]
const TAPE_EXT := ["cas", "wav"]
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
	else:
		user_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS) + "/OmniMSX"
	ensure_layout()
	machines = CBIOS.duplicate(true) + load_json("res://data/machines.json", [])
	extensions = load_json("res://data/extensions.json", [])
	romtypes = load_json("res://data/romtypes.json", [])
	settings.merge(load_json(ui_path("settings.json"), {}), true)
	var device: String = settings.get("audio_device", "")
	if device != "" and device in AudioServer.get_output_device_list():
		AudioServer.output_device = device
	write_openmsx_settings()
	scan_sysroms()
	scan_library()
	if Engine.has_singleton("OmniMSX"):
		android = Engine.get_singleton("OmniMSX")
		android.folder_result.connect(_on_folder_result, CONNECT_DEFERRED)
		android.files_received.connect(func(_n): take_received(), CONNECT_DEFERRED)
		if android.hasFolder():
			sync_down()
		take_received.call_deferred()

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
		sync_down()
	storage_changed.emit()

# folder -> mirror, in a worker thread (it reads the whole folder)
func sync_down() -> void:
	if android == null:
		return
	if syncing:
		sync_down_pending = true   # e.g. a folder linked during an upload
		return
	syncing = true
	storage_changed.emit()
	WorkerThreadPool.add_task(func():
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
	WorkerThreadPool.add_task(func():
		android.syncUp(user_dir)
		android.syncUpFolder(user_dir + "/share/systemroms", "share/systemroms")
		android.syncUpFolder(user_dir + "/logs", "logs")
		_sync_done.call_deferred(false))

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

# Android: the system file picker; chosen files arrive like "open with"
func pick_files() -> void:
	if android != null:
		android.pickFiles()

func take_received() -> void:
	if android == null:
		return
	var paths: PackedStringArray = android.received()
	if paths.is_empty():
		return
	var r := receive(paths)
	for p in paths:
		DirAccess.remove_absolute(p)
	if game_running:
		sync_up_pending = true   # openMSX may be writing; after the game
	else:
		sync_up()
	files_received.emit(r)

static func describe_received(r: Dictionary) -> String:
	var parts := []
	if r.games > 0: parts.append("게임 파일 %d개" % r.games)
	if r.sysroms > 0: parts.append("시스템 ROM %d개" % r.sysroms)
	if r.same > 0: parts.append("이미 있는 파일 %d개" % r.same)
	if r.skipped > 0: parts.append("모르는 파일 %d개 건너뜀" % r.skipped)
	return "받음: " + ", ".join(parts) if not parts.is_empty() else ""

# --- folders ---------------------------------------------------------------

func ensure_layout() -> void:
	for d in ["share/systemroms", "share/software/roms", "share/software/disks",
			"share/software/tapes", "savestates", "screenshots", "persistent"]:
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
# the user folder once, in settings.xml (openMSX keeps the file after that).
func write_openmsx_settings() -> void:
	var path := data_dir + "/openmsx/settings.xml"
	if FileAccess.file_exists(path):
		return
	var pool := "{-path {%s/share/systemroms} -types system_rom} {-path {%s/share/software} -types {rom disk tape}} {-path {{{$OPENMSX_SYSTEM_DATA}}/systemroms} -types system_rom}" % [user_dir, user_dir]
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
func build_orientation(body: VBoxContainer, changed: Callable) -> void:
	if not can_rotate():
		return
	body.add_child(UI.section("게임 화면 방향"))
	var list := []
	for o in ORIENTATIONS:
		list.append(UI.chip(o[1], orientation() == o[0], func():
			set_orientation(o[0])
			changed.call()))
	body.add_child(UI.chips(list))
	body.add_child(UI.caption("자동: 휴대폰을 돌리는 대로 (휴대폰의 회전 잠금을 따름) · 가로, 세로: 게임 중에는 그 방향으로 고정"))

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
func scan_sysroms() -> void:
	var cache: Dictionary = load_json(ui_path("sysrom-cache.json"), {})
	var fresh := {}
	sysrom_sha1.clear()
	for path in list_files(user_dir + "/share/systemroms", true):
		var stamp := "%d:%d" % [FileAccess.get_size(path), FileAccess.get_modified_time(path)]
		var sha: String = cache.get(path, {}).get("sha1", "") if cache.get(path, {}).get("stamp", "") == stamp else ""
		if sha == "":
			sha = sha1_of(path)
		fresh[path] = {"stamp": stamp, "sha1": sha}
		sysrom_sha1[sha] = path
	save_json(ui_path("sysrom-cache.json"), fresh)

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
func slot_plan(game_kind: String, machine_id: String, exts: Array) -> Dictionary:
	var need := 1 if game_kind == "rom" else 0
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
func start_extensions(game_kind: String, machine_id: String, exts: Array) -> Array:
	var out := exts.duplicate()
	if slot_plan(game_kind, machine_id, exts).expander:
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

static func kind_of(path: String) -> String:
	var ext := path.get_extension().to_lower()
	if ext == "gz":
		ext = path.get_basename().get_extension().to_lower()
	if ext in CART_EXT:
		return "rom"
	if ext in DISK_EXT:
		return "disk"
	if ext in TAPE_EXT:
		return "tape"
	return ""

# "Game (Disk 1 of 2).dsk" and "Game (Disk 2 of 2).dsk" are one game
static func title_of(path: String) -> String:
	var t := path.get_file().get_basename()
	if t.get_extension().to_lower() in DISK_EXT + CART_EXT:
		t = t.get_basename()
	var re := RegEx.create_from_string("(?i)[ _-]*[\\(\\[]?(disk|disc|side)[ _-]*[0-9a-z]+( of [0-9]+)?[\\)\\]]?$")
	t = re.sub(t, "")
	return t.strip_edges()

# file-name rule of the Tauri app: <game> = title, other chars -> _, max 40
static func game_key(title: String) -> String:
	var re := RegEx.create_from_string("[^A-Za-z0-9가-힣_-]")
	return re.sub(title, "_", true).left(40)

func scan_library() -> void:
	var games := {}
	for path in list_files(user_dir + "/share/software", true):
		var kind := kind_of(path)
		if kind == "":
			continue
		var title := title_of(path)
		var key := game_key(title)
		if not games.has(key):
			games[key] = {"key": key, "title": title, "files": [], "kind": kind}
		games[key].files.append(path)
	library = []
	hidden_games = []
	for g in games.values():
		g.files.sort()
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

# Removes a game's files from the user folder (and on Android from
# Documents/OmniMSX), with its records and saves.
func delete_game(g: Dictionary) -> void:
	var rels := PackedStringArray()
	for f in g.files:
		DirAccess.remove_absolute(f)
		if f.begins_with(user_dir + "/"):
			rels.append(f.trim_prefix(user_dir + "/"))
	for st in [autosave_name(g.key), g.key + "_quick"]:
		for ext in [".oms", ".png"]:
			var rel: String = "savestates/" + st + ext
			if FileAccess.file_exists(user_dir + "/" + rel):
				DirAccess.remove_absolute(user_dir + "/" + rel)
				rels.append(rel)
	DirAccess.remove_absolute(ui_path("game/%s.json" % g.key))
	if android != null and not rels.is_empty():
		# the mirror would bring the files back otherwise; the folder lock
		# may be held by a sync, so not on the main thread
		var a: Object = android
		WorkerThreadPool.add_task(func():
			for rel in rels:
				a.deleteInFolder(rel))
	scan_library()

# Defaults for games that have no machine or extensions of their own
# (Arthur 12-17): kept like a game's record, under this key
const DEFAULTS_KEY := "_defaults"

func machine_of(rec: Dictionary) -> String:
	if rec.has("machine"):
		return rec.machine
	return game_record(DEFAULTS_KEY).get("machine", DEFAULT_MACHINE)

func exts_of(rec: Dictionary) -> Array:
	if rec.has("exts"):
		return rec.exts
	return game_record(DEFAULTS_KEY).get("exts", []).duplicate()

# what media the machine takes, from its config (machines.json)
func media_summary(m: Dictionary) -> String:
	var parts := ["카트리지 슬롯 %d개" % machine_slots(m.id)]
	parts.append("디스크 드라이브 있음" if "fdc" in m.get("has", []) else "디스크 드라이브 없음 (확장으로 추가)")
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
func receive(paths: PackedStringArray) -> Dictionary:
	var known_sysroms := {}
	for m in machines + extensions:
		for rom in m.get("roms", []):
			for sha in rom[1]:
				known_sysroms[sha] = true
	var result := {"games": 0, "sysroms": 0, "same": 0, "skipped": 0, "zips": 0}
	for path in paths:
		if DirAccess.dir_exists_absolute(path):
			result = add_counts(result, receive(list_files(path, true)))
			continue
		var ext := path.get_extension().to_lower()
		if ext == "zip":
			result.zips += 1
			var r := receive_zip(path, known_sysroms)
			for k in r:
				result[k] += r[k]
			continue
		var sha := sha1_of(path)
		var dest_dir := ""
		if known_sysroms.has(sha):
			dest_dir = user_dir + "/share/systemroms"
		else:
			match kind_of(path):
				"rom": dest_dir = user_dir + "/share/software/roms"
				"disk": dest_dir = user_dir + "/share/software/disks"
				"tape": dest_dir = user_dir + "/share/software/tapes"
		if dest_dir == "":
			result.skipped += 1
			continue
		var r := place(path, FileAccess.get_file_as_bytes(path), sha, dest_dir, path.get_file())
		if r == "same":
			result.same += 1
		elif r == "skipped":
			result.skipped += 1
		elif dest_dir.ends_with("systemroms"):
			result.sysroms += 1
		else:
			result.games += 1
	scan_sysroms()
	scan_library()
	return result

static func add_counts(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	for k in b:
		out[k] = out.get(k, 0) + b[k]
	return out

func receive_zip(path: String, known_sysroms: Dictionary) -> Dictionary:
	var r := {"games": 0, "sysroms": 0, "same": 0, "skipped": 0, "zips": 0}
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
		var as_sys: bool = e[2] or (bios_set and (kind_of(name) == "rom" or name.get_extension().to_lower() in ["bin", "sc"]))
		if as_sys:
			dest = user_dir + "/share/systemroms"
		elif kind_of(name) != "":
			dest = set_dir
		if dest == "":
			r.skipped += 1
			continue
		var p := place(name, zip.read_file(name), e[1], dest, name.get_file())
		if p == "same":
			r.same += 1
		elif p == "placed":
			r[("sysroms" if as_sys else "games")] += 1
		else:
			r.skipped += 1
	zip.close()
	return r

func place(_src: String, bytes: PackedByteArray, sha: String, dest_dir: String, file_name: String) -> String:
	DirAccess.make_dir_recursive_absolute(dest_dir)
	var dest := dest_dir + "/" + file_name
	var n := 2
	while FileAccess.file_exists(dest):
		if sha1_of(dest) == sha:
			return "same"
		dest = "%s/%s-%d.%s" % [dest_dir, file_name.get_basename(), n, file_name.get_extension()]
		n += 1
	var f := FileAccess.open(dest, FileAccess.WRITE)
	if f == null:
		return "skipped"
	f.store_buffer(bytes)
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
	for t in romtypes:
		if t.id in COMMON_MAPPERS:
			continue
		body.add_child(UI.row(t.id, t.name, "지금" if t.id == chosen else "", func(): pick.call(t.id)))
