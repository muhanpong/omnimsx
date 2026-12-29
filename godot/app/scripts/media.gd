class_name Media
extends RefCounted
# Disks, tapes and hard disks as files: which slot takes what, blank media
# made by the app, and the user's own media folder.
#
# Blank disks and hard disks are written from content/blank.json (the boot
# sector, FAT and partition table openMSX itself writes, see
# scripts/mk_media_data.py), so they can be made without a running machine.
# They come formatted: a game or BASIC can save on them at once.

# media the app made for the user; kept out of the game list
const MY_DIR := "share/software/my-media"

# openMSX's names of the media slots, in the order the menu shows them
const SLOTS := [
	["carta", "카트리지 A", "rom"], ["cartb", "카트리지 B", "rom"], ["cartc", "카트리지 C", "rom"], ["cartd", "카트리지 D", "rom"],
	["carte", "카트리지 E", "rom"], ["cartf", "카트리지 F", "rom"],   # with a slot expander
	["diska", "디스크 드라이브 A", "disk"], ["diskb", "디스크 드라이브 B", "disk"],
	["cassetteplayer", "테이프", "tape"],
	["hda", "하드디스크", "hdd"], ["hdb", "하드디스크 2", "hdd"], ["hdc", "하드디스크 3", "hdd"], ["hdd", "하드디스크 4", "hdd"]]

const CARTS := ["carta", "cartb", "cartc", "cartd", "carte", "cartf"]

# where a game's own file goes, by its kind
const OWN_SLOT := {"disk": "diska", "tape": "cassetteplayer", "hdd": "hda"}

# [template, name on the chip, kind]
const BLANKS := [
	["d720", "디스크 720KB", "disk"], ["d360", "디스크 360KB (단면)", "disk"],
	["hd32", "하드디스크 32MB", "hdd"], ["hd96", "하드디스크 96MB (32MB씩 3개)", "hdd"]]

const KIND_NAMES := {"rom": "카트리지", "disk": "디스크", "tape": "테이프", "hdd": "하드디스크"}

static func slot(id: String) -> Array:
	for s in SLOTS:
		if s[0] == id:
			return s
	return []

# without its cartridge a game's hard disk is not to be put back: the next
# start would plug a cartridge in for it
static func forget_hard_disks(rec: Dictionary) -> void:
	for s in SLOTS:
		if s[2] == "hdd":
			rec.get("media", {}).erase(s[0])

static func my_dir() -> String:
	return Omni.user_dir + "/" + MY_DIR

# the user's own media of one kind ("" = all)
static func mine(kind := "") -> Array:
	var out := []
	for f in Omni.list_files(my_dir(), false):
		var k := Omni.kind_of(f)
		if k != "" and (kind == "" or k == kind):
			out.append(f)
	out.sort()
	return out

static func size_text(path: String) -> String:
	var n := FileAccess.get_size(path)
	return "%d MB" % (n >> 20) if n >= 1 << 20 else "%d KB" % (n >> 10)

# a free file name in the user's media folder: "Game 디스크.dsk", "... 2.dsk"
static func new_path(title: String, kind: String) -> String:
	var re := RegEx.create_from_string("[\\\\/:*?\"<>|{}\\[\\]$\\x00-\\x1f]")
	var name := re.sub(title, " ", true).strip_edges().left(60).strip_edges()
	name = (name + " " + KIND_NAMES[kind]).strip_edges()
	var ext := "wav" if kind == "tape" else "dsk"
	DirAccess.make_dir_recursive_absolute(my_dir())
	var path := "%s/%s.%s" % [my_dir(), name, ext]
	var n := 2
	while FileAccess.file_exists(path):
		path = "%s/%s %d.%s" % [my_dir(), name, n, ext]
		n += 1
	return path

# Writes a blank, formatted image and returns its path ("" = no room or no
# permission). The rest of the file is empty, so it takes almost no space
# until something is saved on it.
static func create_blank(template: String, title: String) -> String:
	var all: Dictionary = Omni.load_json("res://content/blank.json", {})
	if not all.has(template):
		return ""
	var t: Dictionary = all[template]
	var path := new_path(title, "hdd" if template.begins_with("hd") else "disk")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	var ok := f.resize(int(t.size)) == OK
	for p in t.parts:
		f.seek(int(p[0]))
		ok = f.store_buffer(Marshalls.base64_to_raw(p[1])) and ok
	# MSX-DOS 2 tells disks apart by the volume id in the boot sector
	for at in t.boots:
		f.seek(int(at) + 39)
		ok = f.store_32(randi() & 0x7F7F7F7F) and ok
	f.close()
	if not ok:
		DirAccess.remove_absolute(path)
		return ""
	return path

# paths in a game's record are kept relative to the user folder
static func to_record(path: String) -> String:
	return path.trim_prefix(Omni.user_dir + "/")

static func from_record(rel: String) -> String:
	return rel if rel.is_absolute_path() else Omni.user_dir + "/" + rel

# --- the file a disk really runs from -----------------------------------------
# On a computer that is not always the library's own file:
# - a file outside the user folder (linked from an openMSX folder, or used
#   in place) is never written: it runs from a copy under persistent/disks
# - the earlier app (Tauri) ran every disk from a copy there, so what games
#   saved on a disk is in it. The copy goes on as long as it is the newer one
# Everything in the app names a disk by its library file; only what goes to
# openMSX and comes back from it passes through live() and origin().

static var origins := {}   # copy -> library file

static func copies_dir() -> String:
	return Omni.user_dir + "/persistent/disks/"

# as the earlier app named them; two disks of one name shared a copy there
static func old_copy(path: String) -> String:
	return copies_dir() + Omni.game_key(path.get_file().get_basename()) + "/" + path.get_file()

static func own_copy(path: String) -> String:
	return copies_dir() + Omni.game_key(path.get_file().get_basename()) + "-" + path.md5_text().left(6) + "/" + path.get_file()

static func named_alike(path: String) -> bool:
	for g in Omni.library + Omni.hidden_games:
		for f in g.files:
			if f != path and f.get_file() == path.get_file():
				return true
	return false

static func live(path: String) -> String:
	if Omni.android != null or not Omni.kind_of(path) in ["disk", "hdd"]:
		return path
	var old := old_copy(path)
	var known := FileAccess.file_exists(old) and FileAccess.get_size(old) == FileAccess.get_size(path) and not named_alike(path)
	var out := path
	if Omni.is_outside(path):
		out = own_copy(path)
		if not FileAccess.file_exists(out):
			DirAccess.make_dir_recursive_absolute(out.get_base_dir())
			if DirAccess.copy_absolute(old if known else path, out) != OK:
				DirAccess.remove_absolute(out)
				return ""
	elif known and FileAccess.get_modified_time(old) >= FileAccess.get_modified_time(path):
		out = old
	if out != path:
		origins[out] = path
	return out

static func origin(path: String) -> String:
	if origins.has(path) or not path.begins_with(copies_dir()):
		return origins.get(path, path)
	# from a saved state of another day
	origins[path] = path
	for g in Omni.library + Omni.hidden_games:
		for f in g.files:
			if path in [old_copy(f), own_copy(f)]:
				origins[path] = f
	return origins[path]

# what the user put into the game's other slots: {slot: path}, files that
# are gone left out
static func remembered(rec: Dictionary) -> Dictionary:
	var out := {}
	var media: Dictionary = rec.get("media", {})
	for s in SLOTS:
		if media.has(s[0]):
			var path := from_record(media[s[0]])
			if FileAccess.file_exists(path):
				out[s[0]] = path
	return out

static func remember(g: Dictionary, slot_id: String, path: String) -> void:
	if OWN_SLOT.get(g.get("kind", ""), "") == slot_id:
		return   # the game's own disk: it starts with its first one
	var rec := Omni.game_record(g.key)
	var media: Dictionary = rec.get("media", {})
	if path == "":
		media.erase(slot_id)
	else:
		media[slot_id] = to_record(path)
	if media.is_empty():
		rec.erase("media")
	else:
		rec["media"] = media
	Omni.save_game_record(g.key, rec)

# the disks a disk belongs with ("Game (Disk 1 of 3)" ...): one game in the
# library; [] when it is alone
static func disk_set(path: String) -> Array:
	for g in Omni.library + Omni.hidden_games:
		if path in g.files:
			var disks: Array = g.files.filter(func(f): return Omni.kind_of(f) == "disk")
			return disks if disks.size() > 1 else []
	return []

# The disks a running game changes between, [{path, name}]: its own set (or
# the set of the disk in the drive) and the disk the player added to it, to
# save on. "now" is the disk in drive A.
static func changing_disks(g: Dictionary, now: String) -> Array:
	var disks: Array = g.files.filter(func(f): return Omni.kind_of(f) == "disk")
	if disks.is_empty():
		disks = disk_set(now)
	var out := []
	for i in disks.size():
		out.append({"path": disks[i], "name": str(i + 1)})
	var rel: String = Omni.game_record(g.key).get("own_disk", "")
	if rel != "":
		var path := from_record(rel)
		if not path in disks and FileAccess.file_exists(path):
			out.append({"path": path, "name": "유저" if path.begins_with(my_dir() + "/") else "추가"})
	return out

# a disk put into drive A that is none of the game's: one to change to
static func remember_own_disk(g: Dictionary, path: String) -> void:
	if g.get("kind", "") != "disk" or path in g.files:
		return
	var rec := Omni.game_record(g.key)
	rec["own_disk"] = to_record(path)
	Omni.save_game_record(g.key, rec)

# files that go into a slot of this kind, library order
static func library_files(kind: String) -> Array:
	var out := []
	for g in Omni.library:
		for f in g.files:
			if Omni.kind_of(f) == kind and not f in out:
				out.append(f)
	return out

# a path as one word of a Tcl command
static func tcl(path: String) -> String:
	var out := ""
	for c in path:
		out += ("\\" + c) if c in " \\{}[]$\";" else c
	return out
