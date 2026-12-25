class_name DiskNames
extends RefCounted
# Which disk files are one game, told from their names:
#   "Game (Disk 1 of 3).dsk", "Game (Disk 2 of 3)(Data)[a].dsk", "Game 디스크 1.dsk"
#   "Game-1.dsk" and "Game-2.dsk" side by side, numbered from 1 without a gap
#   "game1.dsk" and "game2.dsk" too when they have a folder of their own (a
#   zip); in the common folder those may be a game and its sequel

const WORD := "(?:disk|disc|side|디스크)"
# folders every game's files go to: neighbours there need not belong together
const COMMON := ["software", "roms", "disks", "tapes", "harddisks"]

static func base_name(path: String) -> String:
	var t := path.get_file().get_basename()
	if t.get_extension().to_lower() in Omni.DISK_EXT + Omni.CART_EXT:   # "Game.dsk.gz"
		t = t.get_basename()
	return t.strip_edges()

# {title, disk: "1" ("" = the name says nothing), tags: "[a]"}
static func parse(path: String) -> Dictionary:
	var t := base_name(path)
	# in brackets, with only more brackets after it
	var m := RegEx.create_from_string("(?i)^(.+?)[ _-]*[(\\[]%s[ _-]*([0-9]+|[a-z])(?![a-z0-9])([^)\\]]*)[)\\]]((?:[ _]*[(\\[][^)\\]]*[)\\]])*)$" % WORD).search(t)
	if m != null:
		var part := RegEx.create_from_string("(?i) of [0-9]+").sub(m.get_string(3), "")
		var tags := ""
		for tag in RegEx.create_from_string("\\[[^\\]]*\\]").search_all(m.get_string(4)):
			tags += tag.get_string()
		return {"title": m.get_string(1).strip_edges(), "disk": (m.get_string(2) + part).to_lower(), "tags": tags}
	# bare, at the end; a letter only after a gap ("Seaside A" is a title)
	m = RegEx.create_from_string("(?i)^(.+?)(?:[ _-]*(?:disk|disc|디스크)[ _-]*([0-9]{1,2})|[ _-]+%s[ _-]+([0-9]{1,2}|[a-d]))(?: of [0-9]+)?$" % WORD).search(t)
	if m != null:
		return {"title": m.get_string(1).strip_edges(), "disk": (m.get_string(2) + m.get_string(3)).to_lower(), "tags": ""}
	return {"title": t, "disk": "", "tags": ""}

# {path: title of its game} for all files of the library
static func titles(paths: Array) -> Dictionary:
	var out := {}
	var parsed := {}
	var seen := {}    # title -> {disk: how often}
	var rows := {}    # folder, extension and stem -> {number: path}
	for path in paths:
		var p := parse(path)
		parsed[path] = p
		out[path] = p.title
		if p.disk != "":
			var disks: Dictionary = seen.get_or_add(p.title, {})
			disks[p.disk] = disks.get(p.disk, 0) + 1
		elif Omni.kind_of(path) == "disk":
			var m := RegEx.create_from_string("^(.*?[^ _#-])([ _#-]*)([0-9]{1,2}|[A-Da-d])$").search(p.title)
			if m == null:
				continue
			var gap := m.get_string(2)
			var marked := gap.contains("-") or gap.contains("_") or gap.contains("#")
			var alone: bool = not path.get_base_dir().get_file().to_lower() in COMMON
			var no := m.get_string(3).to_lower()
			if not (marked or alone) or (gap == "" and not no.is_valid_int()):
				continue
			var stem := "%s|%s|%s" % [path.get_base_dir(), path.get_extension().to_lower(), m.get_string(1)]
			var n := int(no) if no.is_valid_int() else no.unicode_at(0) - 96
			(rows.get_or_add(stem + gap + ("#" if no.is_valid_int() else "a"), {}) as Dictionary)[n] = path
	# the same disk twice: other dumps, kept apart by their tags
	for path in paths:
		var p: Dictionary = parsed[path]
		if p.tags != "" and seen[p.title].values().max() > 1:
			out[path] = p.title + " " + p.tags
	for stem in rows:
		var row: Dictionary = rows[stem]
		if row.size() > 1 and range(1, row.size() + 1).all(func(n): return row.has(n)):
			for n in row:
				out[row[n]] = (stem as String).split("|", true, 2)[2].left(-1).rstrip(" _#-")
	return out

# The library's items, [{title, kind, files}]: a cartridge or a hard disk is
# always one of its own, however alike the names; only disks (or tapes) that
# titles() finds to be of one game share an item. Files of "apart" stay alone
# (the player took them out); theirs has "joint", the title they left.
static func games(paths: Array, apart: Array = []) -> Array:
	var out := []
	var sets := {}
	var all := titles(paths)
	for path in paths:
		var kind := Omni.kind_of(path)
		if path in apart:
			out.append({"title": base_name(path), "kind": kind, "files": [path], "joint": all[path]})
		elif kind in ["disk", "tape"]:
			var id: String = kind + "|" + all[path]
			if not sets.has(id):
				sets[id] = {"title": all[path], "kind": kind, "files": []}
				out.append(sets[id])
			sets[id].files.append(path)
		else:
			out.append({"title": all[path], "kind": kind, "files": [path]})
	# the same disk twice is no set: other copies, told apart by their folder
	# ("Ys.dsk" in two of them), then by their type ("Ys.dsk", "Ys.dmk")
	for by in [func(f): return f.get_base_dir(), func(f): return f.get_extension().to_lower()]:
		var next := []
		for g in out:
			next.append_array(parts(g, by) if twice(g.files) else [g])
		out = next
	return out

static func twice(files: Array) -> bool:
	var seen := {}
	for f in files:
		var label: String = parse(f).disk
		if label == "":
			label = base_name(f)
			if f.get_extension().to_lower() in ["di1", "di2"]:
				label += f.get_extension().to_lower()
		if seen.has(label):
			return true
		seen[label] = true
	return false

static func parts(g: Dictionary, by: Callable) -> Array:
	var out := {}
	for f in g.files:
		(out.get_or_add(by.call(f), []) as Array).append(f)
	return out.values().map(func(files): return {"title": g.title, "kind": g.kind, "files": files})

# the title before 0.4.33, to find what a file's records were kept under
static func old_title(path: String) -> String:
	return RegEx.create_from_string("(?i)[ _-]*[\\(\\[]?(disk|disc|side)[ _-]*[0-9a-z]+( of [0-9]+)?[\\)\\]]?$").sub(base_name(path), "").strip_edges()
