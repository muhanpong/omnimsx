class_name SavedStates
extends RefCounted
# 저장 목록: as many saved states of a game as the player likes, next to the
# quick one. Files in savestates/: <game>_quick, <game>_1, <game>_2 ...,
# <game>_auto (leaving the game), <game>_undo (before the last load) and
# <game>_machine1 ... (before the player changed the machine); the
# earlier app used the same names, so its states are listed too.

const NAMES := {"quick": "빠른 저장", "auto": "자동 저장", "undo": "마지막으로 불러오기 직전"}

const MACHINE := "machine"
const MACHINE_NAME := "기종 바꾸기 전"

static func path(state: String) -> String:
	return Omni.user_dir + "/savestates/" + state + ".oms"

# [{state, name, time}], newest first
static func of(key: String) -> Array:
	var out := []
	for f in DirAccess.get_files_at(Omni.user_dir + "/savestates"):
		if not f.ends_with(".oms") or not f.begins_with(key + "_"):
			continue
		var tail := f.trim_prefix(key + "_").trim_suffix(".oms")
		var machine := tail.begins_with(MACHINE) and tail.trim_prefix(MACHINE).is_valid_int()
		if NAMES.has(tail) or tail.is_valid_int() or machine:
			out.append({"state": f.trim_suffix(".oms"), "name": MACHINE_NAME if machine else NAMES.get(tail, "저장 " + tail), "time": FileAccess.get_modified_time(path(f.trim_suffix(".oms")))})
	out.sort_custom(func(a, b): return a.time > b.time if a.time != b.time else a.state < b.state)
	return out

# the first of these ASCII words in a state (gzipped XML); "" = none
static func first_in(path: String, words: Array) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	var gz := StreamPeerGZIP.new()
	if words.is_empty() or bytes.size() < 20 or gz.start_decompression(false, 1 << 18) != OK:
		return ""
	var at := 0
	var tail := ""
	while at < bytes.size():
		var r := gz.put_partial_data(bytes.slice(at, at + (1 << 16)))
		if r[0] != OK:
			return ""
		at += r[1]
		var some: int = r[1]
		while gz.get_available_bytes() > 0:
			var got := gz.get_partial_data(gz.get_available_bytes())
			if got[0] != OK or got[1].is_empty():
				return ""
			some += got[1].size()
			var text: String = tail + (got[1] as PackedByteArray).get_string_from_ascii()
			var best := -1
			var found := ""
			for w in words:
				var i := text.find(w)
				if i >= 0 and (best < 0 or i < best):
					best = i
					found = w
			if found != "":
				return found
			tail = text.right(64)
		if some == 0:
			return ""
	return ""

static func free_state(key: String, kind := "") -> String:
	var n := 1
	while FileAccess.file_exists(path("%s_%s%d" % [key, kind, n])):
		n += 1
	return "%s_%s%d" % [key, kind, n]

static func when(t: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(t + int(Time.get_time_zone_from_system().bias) * 60)
	return "%d월 %d일 %02d:%02d" % [d.month, d.day, d.hour, d.minute]

static func page(gv: GameView) -> Dictionary:
	return {"title": "저장 목록", "build": func(body: VBoxContainer):
		body.add_child(UI.primary("새로 저장", func():
			var state := free_state(gv.game.key)
			var r := gv.cmd("savestate " + state)
			if r.ok:
				gv.cmd("savestate_status " + state + " -wait")   # to be listed below
			gv.pages.refresh()
			gv.pages.result("저장했습니다: 저장 " + state.get_slice("_", state.get_slice_count("_") - 1) if r.ok else "저장 실패")))
		# as in openMSX's own menu: states and replays together (above the
		# list, which may be long)
		var on := Advanced.is_on(str(Advanced.store().get("auto_save_replay", "off")))
		body.add_child(UI.row("플레이 기록", "되감기가 꺼져 있어 저장되지 않습니다" if Advanced.replay_idle() else "플레이를 리플레이 파일로 자동 저장",
			"켬" if on else "끔", func(): gv.pages.push(Advanced.new(gv.pages, gv).group_page("replay"))))
		body.add_child(UI.section("저장한 상태"))
		var list := of(gv.game.key)
		if list.is_empty():
			body.add_child(UI.caption("아직 저장한 상태가 없습니다."))
		for s in list:
			body.add_child(UI.row(s.name, when(s.time), "", func(): gv.pages.push(state_page(gv, s)))),
		"related": []}

static func state_page(gv: GameView, s: Dictionary) -> Dictionary:
	return {"title": s.name, "build": func(body: VBoxContainer):
		body.add_child(UI.caption(when(s.time)))
		var picture := path(s.state).get_basename() + ".png"
		if FileAccess.file_exists(picture):
			var image := Image.load_from_file(picture)
			if image != null and not image.is_empty():
				var r := TextureRect.new()
				r.texture = ImageTexture.create_from_image(image)
				r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				r.custom_minimum_size = Vector2(0, 200)
				r.mouse_filter = Control.MOUSE_FILTER_IGNORE
				body.add_child(r)
		body.add_child(UI.primary("불러오기", func():
			gv.pages.back()
			gv.load_named(s.state, s.name)))
		if s.state.trim_prefix(gv.game.key + "_").is_valid_int():
			body.add_child(UI.confirm_row("여기에 덮어쓰기", "지금 장면을 이 자리에 저장합니다", func():
				var r := gv.cmd("savestate " + s.state)
				if r.ok:
					gv.watch_save(s.state)
				gv.pages.back()
				gv.pages.result(("저장했습니다: " + s.name) if r.ok else "저장 실패"), "한 번 더 누르면 덮어씁니다"))
		body.add_child(UI.confirm_row("지우기", "이 저장 상태만 지웁니다", func():
			gv.cmd("savestate_status " + s.state + " -wait")
			StateMedia.settle()
			Omni.delete_files([path(s.state), path(s.state).get_basename() + ".png", StateMedia.list_path(s.state)])
			gv.pages.back()
			gv.pages.result("지웠습니다: " + s.name))),
		"related": []}
