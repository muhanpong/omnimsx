class_name StateMedia
extends RefCounted
# What was on the disks and hard disks when a state was saved (Arthur 12-25:
# a saved state takes the floppies and the hard disk along). openMSX keeps
# only the name of the image in a state; what the game wrote on it later
# stayed, next to a machine that remembers other contents.
#
# Beside <state>.oms there is <state>.media.json: for each drive the image,
# its size and the checksums of its 256 KB pieces ("" = all zero). The pieces
# are in savestates/media/, packed, each once however many states have it. A
# state so costs what changed since the last one. An image nobody wrote to
# is not even read again.
#
# Before a state is loaded its contents go back into the image; what was in
# there is kept for the drive's page (LAST versions).
#
# Images over LIMIT (large SD cards) stay as openMSX has them: the drive is
# write-protected when the image is newer than the state.

const PIECE := 1 << 18
const LIMIT := 128 << 20
const LAST := 3

static var seen := {}       # image -> {mtime, size, at, entry}: read before
static var task := -1       # packing, on a thread of its own
static var packed := {}     # what that task found out

static func store() -> String:
	return Omni.user_dir + "/savestates/media"

static func list_path(state: String) -> String:
	return Omni.user_dir + "/savestates/" + state + ".media.json"

static func piece_path(sha: String) -> String:
	return store() + "/" + sha + ".zst"

static func too_large(path: String) -> bool:
	return FileAccess.get_size(path) > LIMIT

# {drive: the file openMSX really has open}
static func open_images(gv: GameView) -> Dictionary:
	var out := {}
	for s in gv.media.slots():
		if s[2] in ["disk", "hdd"]:
			var r := gv.cmd("lindex [%s] 1" % s[0])
			if r.ok and FileAccess.file_exists(r.result) and not too_large(r.result):
				out[s[0]] = str(r.result)
	return out

# --- saving -------------------------------------------------------------------

# Right after "savestate", the game standing still: openMSX just read what
# was written, so nothing is left in its buffers. The images are read here,
# the rest is done beside the game.
static func capture(gv: GameView, state: String) -> void:
	settle()
	DirAccess.remove_absolute(list_path(state))
	var drives := {}
	var bytes := {}
	var images := open_images(gv)
	for id in images:
		var path: String = images[id]
		drives[id] = path
		if not bytes.has(path) and not fresh(path):
			bytes[path] = [FileAccess.get_modified_time(path), Time.get_unix_time_from_system(), FileAccess.get_file_as_bytes(path)]
	if drives.is_empty():
		return
	var known := {}
	for path in drives.values():
		if not bytes.has(path):
			known[path] = seen[path].entry
	packed = {}
	DirAccess.make_dir_recursive_absolute(store())
	task = WorkerThreadPool.add_task(pack_all.bind(bytes, known, drives, list_path(state), store(), packed))

# the image is as it was when last read. A file's time has whole seconds:
# one written in the second it was read is read again.
static func fresh(path: String) -> bool:
	var s: Dictionary = seen.get(path, {})
	return not s.is_empty() and s.size == FileAccess.get_size(path) and s.mtime == FileAccess.get_modified_time(path) and s.at > s.mtime + 2

static func pack_all(bytes: Dictionary, known: Dictionary, drives: Dictionary, list: String, dir: String, out: Dictionary) -> void:
	var entries := known.duplicate()
	for path in bytes:
		var e := pack(bytes[path][2], dir)
		if e.is_empty():
			return   # no room: the state is as good as one without its disks
		entries[path] = e
		out[path] = {"mtime": bytes[path][0], "size": e.size, "at": bytes[path][1], "entry": e}
	var lines := {}
	for id in drives:
		lines[id] = {"file": Media.to_record(drives[id]), "size": entries[drives[id]].size, "pieces": entries[drives[id]].pieces}
	write_json(list, lines)

# {size, pieces}, the pieces that are not there yet written; {} = failed
static func pack(all: PackedByteArray, dir: String) -> Dictionary:
	var pieces := []
	for at in range(0, all.size(), PIECE):
		var part := all.slice(at, at + PIECE)
		var sha := sum(part)
		pieces.append(sha)
		var path := dir + "/" + sha + ".zst"
		if sha == "" or FileAccess.file_exists(path):
			continue
		var f := FileAccess.open(path + ".new", FileAccess.WRITE)
		if f == null:
			return {}
		var ok := f.store_buffer(part.compress(FileAccess.COMPRESSION_ZSTD))
		f.close()
		if not ok or DirAccess.rename_absolute(path + ".new", path) != OK:
			DirAccess.remove_absolute(path + ".new")
			return {}
	return {"size": all.size(), "pieces": pieces}

static func sum(part: PackedByteArray) -> String:
	if part.count(0) == part.size():
		return ""
	var c := HashingContext.new()
	c.start(HashingContext.HASH_SHA1)
	c.update(part)
	return c.finish().hex_encode()

static func write_json(path: String, what: Variant) -> void:
	var f := FileAccess.open(path + ".new", FileAccess.WRITE)
	if f == null:
		return
	var ok := f.store_string(JSON.stringify(what))
	f.close()
	if ok:
		DirAccess.rename_absolute(path + ".new", path)
	else:
		DirAccess.remove_absolute(path + ".new")

# until the last state's images are packed
static func settle() -> void:
	if task == -1:
		return
	WorkerThreadPool.wait_for_task_completion(task)
	task = -1
	seen.merge(packed, true)
	packed = {}

# --- loading ------------------------------------------------------------------

# Before "loadstate": the images get their contents of then. Returns what
# was replaced, {path: entry}, to put it back when the state does not load.
static func restore(gv: GameView, state: String) -> Dictionary:
	settle()
	var list: Dictionary = Omni.load_json(list_path(state), {})
	var before := {}
	flush(gv)
	for id in list:
		var path := Media.from_record(list[id].file)
		if before.has(path):
			continue
		var was := put_back(path, list[id])
		if not was.is_empty():
			before[path] = was
	return before

# What the running machine wrote is in the file, not in a buffer that goes
# into it later: reading the disk through openMSX makes it so
static func flush(gv: GameView) -> void:
	for id in open_images(gv):
		gv.cmd("diskmanipulator dir " + id)

# Writes an entry's contents into the image. Returns the contents it had
# (kept for the drive's page too), or {} when nothing was to do or it could
# not be done; then the image is as it was.
static func put_back(path: String, entry: Dictionary) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(store())
	var there := FileAccess.file_exists(path)
	if there and too_large(path):
		return {}
	var was := {"size": 0, "pieces": []}
	if there:
		was = seen[path].entry if fresh(path) else pack(FileAccess.get_file_as_bytes(path), store())
		if was.is_empty() or (int(was.size) == int(entry.size) and was.pieces == entry.pieces):
			return {}
	# all of it at hand before anything is written
	var parts := {}
	for i in entry.pieces.size():
		if i < was.pieces.size() and was.pieces[i] == entry.pieces[i] and int(was.size) == int(entry.size):
			continue
		var part := unpack(entry.pieces[i], mini(PIECE, int(entry.size) - i * PIECE))
		if part.is_empty():
			return {}
		parts[i] = part
	if not there:
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.READ_WRITE if there else FileAccess.WRITE_READ)
	if f == null:
		return {}
	if there:
		keep_version(path, was)
	seen.erase(path)
	if int(was.size) != int(entry.size):
		f.resize(int(entry.size))
	for i in parts:
		f.seek(i * PIECE)
		f.store_buffer(parts[i])
	f.close()
	return was if there else {}

static func unpack(sha: String, size: int) -> PackedByteArray:
	var out := PackedByteArray()
	if sha == "":
		out.resize(size)
		return out
	var raw := FileAccess.get_file_as_bytes(piece_path(sha))
	if raw.is_empty():
		return out
	out = raw.decompress(size, FileAccess.COMPRESSION_ZSTD)
	return out if out.size() == size and sum(out) == sha else PackedByteArray()

# --- what was replaced ----------------------------------------------------------

static func versions_path(path: String) -> String:
	return store() + "/" + Media.to_record(path).md5_text() + ".json"

# [{time, entry}] of an image, newest first
static func versions(path: String) -> Array:
	return Omni.load_json(versions_path(path), {}).get("versions", [])

static func keep_version(path: String, entry: Dictionary) -> void:
	var list := versions(path).filter(func(v): return v.entry.pieces != entry.pieces)
	list.push_front({"time": Time.get_unix_time_from_system(), "entry": entry})
	write_json(versions_path(path), {"versions": list.slice(0, LAST)})

# --- order ----------------------------------------------------------------------

# pieces no state and no version has any more go
static func sweep() -> void:
	settle()
	var used := {}
	var lists := []
	for dir in [Omni.user_dir + "/savestates", store()]:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json"):
				var text := FileAccess.get_file_as_string(dir + "/" + f)
				var d: Variant = JSON.parse_string(text)
				if not d is Dictionary:
					return   # cannot say what it needs
				lists.append(d)
	for d in lists:
		for e in d.versions.map(func(v): return v.entry) if d.has("versions") else d.values():
			for sha in e.pieces:
				used[sha] = true
	var gone := []
	for f in DirAccess.get_files_at(store()):
		if f.ends_with(".zst") and not used.has(f.get_basename()):
			gone.append(store() + "/" + f)
	if not gone.is_empty():
		Omni.delete_files(gone)
