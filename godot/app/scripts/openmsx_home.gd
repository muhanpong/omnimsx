class_name OpenMsxHome
extends RefCounted
# On a computer there may already be an openMSX setup (~/.openMSX, on
# Windows Documents\openMSX), and people came from the earlier OmniMSX for
# computers (Tauri). Both go on here.
#
# openMSX's folder is only read (Arthur 2026-12-14): its system ROMs and
# games are linked (searched and listed where they are) or copied, its saved
# states are copied. Disks from there run from a copy (Media.live()).
# The choice is settings.json's "openmsx_link".
#
# The earlier app kept its own records elsewhere. They are read once, at the
# first start: extensions, mapper, machine and saved states of each game,
# files used "이번만", and the link to openMSX's folder.

const OLD_APP := "io.github.muhanpong.omnimsx"

static func default_home() -> String:
	if OS.get_environment("OMNIMSX_OPENMSX") != "":   # tests
		return OS.get_environment("OMNIMSX_OPENMSX")
	if OS.get_name() == "Windows":
		return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS) + "/openMSX"
	return OS.get_environment("HOME") + "/.openMSX"

# an openMSX user folder, and not ours
static func is_home(dir: String) -> bool:
	return dir != "" and dir != Omni.user_dir and DirAccess.dir_exists_absolute(dir) \
		and not FileAccess.file_exists(dir + "/.omnimsx") \
		and (DirAccess.dir_exists_absolute(dir + "/share") or DirAccess.dir_exists_absolute(dir + "/savestates"))

static func link() -> Dictionary:
	var l: Variant = Omni.settings.get("openmsx_link")
	return l if l is Dictionary else {}

# the folder's "systemroms" or "software", while linked and there
static func linked_dir(what: String) -> String:
	if Omni.android != null or link().get(what, "") != "link":
		return ""
	var dir: String = str(link().get("path", "")) + "/share/" + what
	return dir if DirAccess.dir_exists_absolute(dir) else ""

# {path, found, missing, systemroms, software, saves: how many files}
static func look() -> Dictionary:
	var dir: String = link().get("path", "")
	if dir == "":
		dir = default_home()
		if not is_home(dir):
			return {"path": dir, "found": false, "missing": false}
	var out := {"path": dir, "found": true, "missing": not DirAccess.dir_exists_absolute(dir)}
	out["systemroms"] = Omni.list_files(dir + "/share/systemroms", true).size()
	out["software"] = Array(Omni.list_files(dir + "/share/software", true)).filter(func(f): return Omni.kind_of(f) != "").size()
	out["saves"] = states_in(dir).size()
	return out

static func states_in(dir: String) -> Array:
	return Array(Omni.list_files(dir + "/savestates", false)).filter(func(f): return f.get_extension().to_lower() == "oms")

# Takes the choice over and copies what is to be copied; what it did, in words
static func apply(dir: String, systemroms: String, software: String, saves: String) -> String:
	Omni.settings["openmsx_link"] = {"path": dir, "systemroms": systemroms, "software": software, "saves": saves}
	Omni.save_settings()
	var said := []
	for what in [["systemroms", systemroms], ["software", software]]:
		if what[1] == "copy":
			var r: Dictionary = Omni.receive(PackedStringArray([dir + "/share/" + what[0]]))
			said.append(Omni.describe_received(r).trim_prefix("받음: "))
	if saves == "copy":
		said.append("저장 상태 %d개 복사" % copy_states(dir))
	Omni.write_openmsx_settings()
	Omni.scan_sysroms()
	Omni.scan_library()
	said = said.filter(func(t): return t != "")
	return "연결했습니다" + ("" if said.is_empty() else ": " + ", ".join(said))

static func unlink() -> void:
	Omni.settings.erase("openmsx_link")
	Omni.save_settings()
	Omni.write_openmsx_settings()
	Omni.scan_sysroms()
	Omni.scan_library()

# with their pictures; a different one of the same name is kept as name-2
static func copy_states(dir: String) -> int:
	var to := Omni.user_dir + "/savestates"
	var n := 0
	for f in states_in(dir):
		var found := Omni.free_name(Omni.sha1_of(f), to, f.get_file())
		if found[0] == "same" or DirAccess.copy_absolute(f, found[1]) != OK:
			continue
		n += 1
		var picture: String = f.get_basename() + ".png"
		if FileAccess.file_exists(picture):
			DirAccess.copy_absolute(picture, (found[1] as String).get_basename() + ".png")
	return n

# --- the earlier app ------------------------------------------------------------

static func old_dir() -> String:
	if OS.get_environment("OMNIMSX_OLD_APP") != "":   # tests
		return OS.get_environment("OMNIMSX_OLD_APP")
	return OS.get_data_dir() + "/" + OLD_APP

# once, before the first look at the library: what is not a game's
static func take_over_settings() -> void:
	var ui := old_dir() + "/ui"
	var l: Variant = Omni.load_json(ui + "/openmsx-link.json", {})
	if l is Dictionary and str(l.get("path", "")) != "" and not Omni.settings.has("openmsx_link"):
		Omni.settings["openmsx_link"] = {"path": l.path, "systemroms": l.get("bios", "off"), "software": l.get("games", "off"), "saves": l.get("saves", "off")}
	var refs: Variant = Omni.load_json(ui + "/refs.json", [])
	if refs is Array:
		var outside: Array = refs.map(func(r): return str(r.get("path", "")) if r is Dictionary else "")
		outside = outside.filter(func(p): return p.is_absolute_path())
		if not outside.is_empty():
			Omni.settings["outside"] = outside

# and after it: each game's. Returns how many games came along.
static func take_over_games() -> int:
	var ui := old_dir() + "/ui"
	var n := 0
	for g in Omni.library + Omni.hidden_games:
		# what was chosen here already stays
		var rec: Dictionary = Omni.game_record(g.key)
		var before := rec.duplicate()
		for f in g.files:
			var old: String = Omni.game_key((f as String).get_file().get_basename())
			var kept: Variant = Omni.load_json(ui + "/game/%s.json" % old, {})
			if kept is Dictionary and kept.get("exts") is Array and not rec.has("exts"):
				rec["exts"] = kept.exts.filter(func(id): return not Omni.extension_by_id(str(id)).is_empty())
			var type := ui + "/romtype/" + old
			if FileAccess.file_exists(type) and not rec.has("romtype"):
				rec["romtype"] = FileAccess.get_file_as_string(type).strip_edges()
			if Omni.base_key(g) == g.key or old != Omni.base_key(g):   # else they are of another game with that name
				take_states(old, g.key)
		var last: String = Omni.user_dir + "/savestates/" + Omni.autosave_name(g.key) + ".oms"
		if FileAccess.file_exists(last):
			if not rec.has("played"):
				rec["played"] = FileAccess.get_modified_time(last)
			var machine := machine_in(last)
			if not rec.has("machine") and not Omni.machine_by_id(machine).is_empty() and Omni.machine_ready(Omni.machine_by_id(machine)):
				rec["machine"] = machine
		if rec != before:
			Omni.save_game_record(g.key, rec)
			n += 1
	return n

# the states of a game that had another name there (one of several disks)
static func take_states(old: String, key: String) -> void:
	if old == key:
		return
	var dir := Omni.user_dir + "/savestates/"
	for f in Omni.list_files(dir.trim_suffix("/"), false):
		var name: String = f.get_file()
		if not RegEx.create_from_string("^_(auto|quick|[0-9]+)\\.(oms|png)$").search(name.trim_prefix(old)) or not name.begins_with(old):
			continue
		var to := dir + key + name.trim_prefix(old)
		if not FileAccess.file_exists(to):
			DirAccess.copy_absolute(f, to)

# the machine a saved state is of: its config's file name stands near the
# start of the (gzipped) state
static func machine_in(state: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(state)
	if bytes.size() < 20:
		return ""
	var gz := StreamPeerGZIP.new()
	if gz.start_decompression(false, 1 << 18) != OK:
		return ""
	gz.put_partial_data(bytes.slice(0, mini(bytes.size(), 1 << 16)))
	var got := gz.get_partial_data(1 << 17)
	if got[0] != OK:
		return ""
	var text := (got[1] as PackedByteArray).get_string_from_ascii()
	var m := RegEx.create_from_string("<hwname>([^<]+)</hwname>").search(text)
	return m.get_string(1) if m != null else ""
