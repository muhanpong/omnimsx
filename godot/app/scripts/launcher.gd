class_name Launcher
extends Control
# The launcher: library, game page, machine and extension pickers, system
# ROMs, about. One column of rows on a page stack; related menus at the page
# bottom; files dropped anywhere on the window are sorted into the user folder.

signal play(game: Dictionary, resume: bool)

var pages: PageStack
var notice: Label
var ext_group := "all"

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(UI.body())   # the molded console body
	var center := MarginContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		center.add_theme_constant_override("margin_" + side, 16)
	add_child(center)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.custom_minimum_size = Vector2(min(720, get_viewport_rect().size.x - 32), 0)
	column.add_theme_constant_override("separation", 8)
	center.add_child(column)
	notice = UI.label("", 14, UI.FG2)
	notice.visible = false
	column.add_child(notice)
	pages = PageStack.new()
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(pages)
	pages.reset(library_page())
	Omni.library_changed.connect(func(): if pages.depth() == 1: pages.refresh())
	Omni.storage_changed.connect(func(): pages.refresh())
	get_viewport().size_changed.connect(func():
		column.custom_minimum_size.x = min(720, get_viewport_rect().size.x - 32))

func show_notice(text: String) -> void:
	notice.text = text
	notice.visible = text != ""

# --- library ---------------------------------------------------------------

func library_page() -> Dictionary:
	var related := [["기본 설정", func(): pages.push(defaults_page())], ["시스템 ROM", func(): pages.push(sysrom_page())], ["정보", func(): pages.push(about_page())]]
	if Omni.android != null and Omni.has_folder():
		related.push_front(["파일 추가", func(): Omni.pick_files()])
	return {"title": "라이브러리", "build": build_library, "related": related}

func build_library(body: VBoxContainer) -> void:
	if not Omni.has_folder():
		build_link_folder(body)
		return
	if Omni.last_crash() != "":
		body.add_child(UI.row("지난번 게임이 비정상 종료됐습니다", "기록 보기, 복사, 공유", "", func(): pages.push(crash_page())))
	if Omni.syncing:
		body.add_child(UI.caption("Documents/OmniMSX 폴더를 읽는 중입니다…"))
	if Omni.library.is_empty():
		body.add_child(UI.label("아직 게임이 없습니다.", 18))
		if Omni.android != null:
			body.add_child(UI.caption("게임 파일(.rom .dsk .cas .zip)이나 시스템 ROM을 추가하면 알맞은 폴더로 정리됩니다. 파일 앱에서 OmniMSX G로 열거나 공유해도 되고, Documents/OmniMSX/share 아래에 직접 넣어도 됩니다."))
			body.add_child(UI.primary("파일 추가", func(): Omni.pick_files()))
			body.add_child(UI.row("폴더 다시 읽기", Omni.folder_label(), "", func(): Omni.sync_down()))
		else:
			body.add_child(UI.caption("게임 파일(.rom .dsk .cas .zip)이나 시스템 ROM을 이 창에 끌어다 놓으면 알맞은 폴더로 정리됩니다. 폴더에 직접 넣어도 됩니다."))
			body.add_child(UI.row("사용자 폴더 열기", Omni.user_dir, "", func(): OS.shell_open(Omni.user_dir)))
		body.add_child(UI.row("C-BIOS로 시험 카트리지 실행", "게임 없이 화면, 소리, 메뉴 확인", "", func():
			play.emit({"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}, false)))
		return
	for g in Omni.library:
		var rec: Dictionary = g.record
		var sub := Omni.machine_name(Omni.machine_of(rec))
		if rec.has("played"):
			sub += " · " + ago(rec.played)
		if g.files.size() > 1:
			sub += " · 디스크 %d장" % g.files.size()
		var row := UI.row(g.title, sub, "", func(): pages.push(game_page(g)))
		# hold: start right from the list
		Hold.attach(row, func():
			var list := []
			if Omni.has_autosave(g.key):
				list.append(["이어 하기", func(): play.emit(g, true)])
			list.append(["처음부터", func(): play.emit(g, false)])
			list.append(["기종", func():
				pages.push(game_page(g))
				pages.push(machine_page(g))])
			list.append(["확장", func():
				pages.push(game_page(g))
				pages.push(extension_page(g))])
			return list)
		body.add_child(row)
	if not Omni.hidden_games.is_empty():
		body.add_child(UI.row("숨긴 게임 %d개" % Omni.hidden_games.size(), "목록에 다시 넣기", "", func(): pages.push(hidden_page())))

func hidden_page() -> Dictionary:
	return {"title": "숨긴 게임", "build": build_hidden, "related": []}

func build_hidden(body: VBoxContainer) -> void:
	body.add_child(UI.caption("누르면 라이브러리에 다시 나옵니다."))
	for g in Omni.hidden_games:
		body.add_child(UI.row(g.title, g.files[0].get_file() if not g.files.is_empty() else "", "", func():
			var rec := Omni.game_record(g.key)
			rec.erase("hidden")
			Omni.save_game_record(g.key, rec)
			Omni.scan_library()
			if Omni.hidden_games.is_empty():
				pages.back()
			else:
				pages.refresh()))

static func ago(t: float) -> String:
	var d := Time.get_unix_time_from_system() - t
	if d < 3600:
		return "방금"
	if d < 86400:
		return "%d시간 전" % int(d / 3600)
	return "%d일 전" % int(d / 86400)

# --- game ------------------------------------------------------------------

func game_page(g: Dictionary) -> Dictionary:
	return {"title": g.title, "build": func(body): build_game(body, g), "related": func(): return game_related(g)}

# the game's setup pages with what they hold now; system ROMs only when
# something is missing
func game_related(g: Dictionary) -> Array:
	var rec := Omni.game_record(g.key)
	var machine: String = Omni.machine_of(rec)
	var exts: Array = Omni.exts_of(rec)
	var missing := not Omni.machine_ready(Omni.machine_by_id(machine))
	return [["기종", func(): pages.push(machine_page(g)), Omni.machine_name(machine)],
		["확장", func(): pages.push(extension_page(g)), "%d개" % exts.size() if not exts.is_empty() else "없음"],
		["시스템 ROM", func(): pages.push(sysrom_page()), "모자람"] if missing else null]

# Where the setup cannot work as chosen: the reason in its place and the
# ways out, instead of a start that fails (Tauri-era map: "전제").
func setup_problems(body: VBoxContainer, g: Dictionary) -> void:
	var rec := Omni.game_record(g.key)
	var machine: String = Omni.machine_of(rec)
	var exts: Array = Omni.exts_of(rec)
	var m := Omni.machine_by_id(machine)
	if not Omni.machine_ready(m):
		body.add_child(UI.reason("이 기종의 시스템 ROM이 없습니다. 켜면 C-BIOS로 바뀝니다.", [
			["시스템 ROM", func(): pages.push(sysrom_page())],
			["다른 기종", func(): pages.push(machine_page(g))]]))
	if g.kind == "disk" and not "fdc" in m.get("has", []) \
			and not exts.any(func(id): return Omni.extension_by_id(id).get("cat", "") == "fdd"):
		body.add_child(UI.reason("이 기종엔 디스크 드라이브가 없습니다.", [
			["디스크 있는 기종", func(): pages.push(machine_page(g, "fdc"))],
			["디스크 드라이브 확장", func():
				ext_group = Omni.EXT_GROUPS.fdd
				pages.push(extension_page(g))]]))
	var plan := Omni.slot_plan(g.kind, machine, exts)
	if not plan.ok:
		body.add_child(UI.reason("카트리지 슬롯이 모자랍니다 (필요 %d, 있음 %d)." % [plan.need, plan.have], [
			["확장 줄이기", func(): pages.push(extension_page(g))],
			["슬롯 많은 기종", func(): pages.push(machine_page(g, "slots"))]]))
	elif plan.expander:
		body.add_child(UI.caption("카트리지 슬롯이 모자라 슬롯 확장기를 함께 끼웁니다."))


func build_game(body: VBoxContainer, g: Dictionary) -> void:
	var rec: Dictionary = Omni.game_record(g.key)
	if Omni.has_autosave(g.key):
		body.add_child(UI.primary("이어 하기", func(): play.emit(g, true)))
		body.add_child(UI.button("처음부터 시작", func(): play.emit(g, false)))
	else:
		body.add_child(UI.primary("시작", func(): play.emit(g, false)))
	body.add_child(UI.section("설정"))
	var machine: String = Omni.machine_of(rec)
	body.add_child(UI.row("기종", Omni.machine_name(machine) + ("" if rec.has("machine") else " · 기본"), "", func(): pages.push(machine_page(g))))
	var exts: Array = Omni.exts_of(rec)
	var ext_text := ("없음" if exts.is_empty() else ", ".join(exts.map(func(e): return Omni.extension_name(e)))) + ("" if rec.has("exts") else " · 기본")
	body.add_child(UI.row("확장", ext_text, "", func(): pages.push(extension_page(g))))
	if g.kind == "rom" and not g.files.is_empty():
		body.add_child(UI.row("매퍼", Omni.mapper_name(rec.get("romtype", "")), "", func(): pages.push(mapper_page(g))))
	setup_problems(body, g)
	var mm := Omni.machine_by_id(machine)
	if not mm.is_empty():
		body.add_child(UI.caption(Omni.media_summary(mm)))
	body.add_child(UI.section("파일"))
	for f in g.files:
		body.add_child(UI.row(f.get_file(), f.get_base_dir().trim_prefix(Omni.user_dir + "/")))
	body.add_child(UI.section("편집"))
	body.add_child(UI.row("이름 바꾸기", "목록에 보이는 이름 (파일 이름은 그대로)", "", func(): pages.push(rename_page(g))))
	body.add_child(UI.row("목록에서 숨기기", "파일은 그대로 두고 라이브러리에서만 뺍니다", "", func():
		rec["hidden"] = true
		Omni.save_game_record(g.key, rec)
		Omni.scan_library()
		pages.reset(library_page())))
	var del := UI.row("게임 지우기", "파일과 저장 상태를 사용자 폴더에서 지웁니다", "", Callable())
	del.disabled = false
	var armed := [false]
	del.pressed.connect(func():
		if not armed[0]:
			armed[0] = true
			(del.get_child(0).get_child(0).get_child(0) as Label).text = "한 번 더 누르면 지웁니다"
			return
		Omni.delete_game(g)
		pages.reset(library_page())
		show_notice("지웠습니다: " + g.title))
	body.add_child(del)

func rename_page(g: Dictionary) -> Dictionary:
	return {"title": "이름 바꾸기", "build": func(body): build_rename(body, g), "related": []}

func build_rename(body: VBoxContainer, g: Dictionary) -> void:
	var edit := LineEdit.new()
	edit.text = g.title
	edit.custom_minimum_size = Vector2(0, 52)
	edit.select_all_on_focus = true
	body.add_child(edit)
	var save := func():
		var rec := Omni.game_record(g.key)
		var t := edit.text.strip_edges()
		if t == "" or t == g.get("file_title", ""):
			rec.erase("title")
		else:
			rec["title"] = t
		Omni.save_game_record(g.key, rec)
		Omni.scan_library()
		g.title = t if t != "" else g.get("file_title", g.title)
		pages.back()
	edit.text_submitted.connect(func(_t): save.call())
	body.add_child(UI.primary("저장", save))
	body.add_child(UI.button("파일 이름으로 되돌리기", func():
		edit.text = g.get("file_title", g.title)
		save.call()))
	edit.grab_focus.call_deferred()

# --- machines --------------------------------------------------------------

# need: "" all, "fdc" with a disk drive, "slots" with room for the game's
# cartridges (the ways out of a reason line on the game page)
func machine_page(g: Dictionary, need := "") -> Dictionary:
	return {"title": {"fdc": "디스크 있는 기종", "slots": "슬롯 많은 기종"}.get(need, "기종"),
		"build": func(body): build_machines(body, g, need),
		"related": func():
			var exts: Array = Omni.exts_of(Omni.game_record(g.key))
			return [["확장", func(): pages.push(extension_page(g)), "%d개" % exts.size() if not exts.is_empty() else "없음"],
				["시스템 ROM", func(): pages.push(sysrom_page())]]}

func build_machines(body: VBoxContainer, g: Dictionary, need := "") -> void:
	var rec: Dictionary = Omni.game_record(g.key)
	var current: String = Omni.machine_of(rec)
	var missing := 0
	if g.key == Omni.DEFAULTS_KEY:
		body.add_child(UI.caption("기종을 따로 고르지 않은 게임은 이 기종으로 켭니다. ROM이 다 있는 기종만 보입니다."))
	else:
		body.add_child(UI.caption("이 게임을 켤 기종입니다. ROM이 다 있는 기종만 보입니다."))
		if not rec.has("machine"):
			body.add_child(UI.caption("지금은 기본 기종을 따릅니다."))
	if need != "":
		body.add_child(UI.chips([UI.chip("조건 없이 모두 보기", false, func(): pages.back(); pages.push(machine_page(g)))]))
	for m in Omni.machines:
		if not Omni.machine_ready(m):
			missing += 1
			continue
		if need == "fdc" and not "fdc" in m.get("has", []):
			continue
		if need == "slots" and not Omni.slot_plan(g.kind, m.id, Omni.exts_of(rec)).ok:
			continue
		var name := Omni.machine_name(m.id)
		var sub: String = ("%s · %s" % [m.type, m.year]) if m.has("year") else str(m.type)
		var b := UI.row(name, sub, "선택됨" if m.id == current else "", func():
			rec["machine"] = m.id
			Omni.save_game_record(g.key, rec)
			Omni.scan_library()
			pages.back())
		body.add_child(b)
	if missing > 0:
		body.add_child(UI.row("ROM이 없어 못 쓰는 기종 %d개" % missing, "시스템 ROM을 넣으면 여기 나타납니다", "", func(): pages.push(sysrom_page())))

# --- extensions ------------------------------------------------------------

func extension_page(g: Dictionary) -> Dictionary:
	return {"title": "확장", "build": func(body): build_extensions(body, g),
		"related": func():
			var machine: String = Omni.machine_of(Omni.game_record(g.key))
			return [["기종", func(): pages.push(machine_page(g)), Omni.machine_name(machine)],
				["시스템 ROM", func(): pages.push(sysrom_page())]]}

func build_extensions(body: VBoxContainer, g: Dictionary) -> void:
	var rec: Dictionary = Omni.game_record(g.key)
	var chosen: Array = Omni.exts_of(rec)
	var toggle := func(id: String):
		if id in chosen:
			chosen.erase(id)
		elif chosen.size() < 9:   # room for a slot expander
			chosen.append(id)
		rec["exts"] = chosen
		Omni.save_game_record(g.key, rec)
		pages.refresh()
	if g.key == Omni.DEFAULTS_KEY:
		body.add_child(UI.caption("확장을 따로 고르지 않은 게임은 이 확장들을 끼우고 켭니다."))
	else:
		body.add_child(UI.caption("다음 시작 때 적용됩니다. 게임 중에는 메뉴의 기계 > 확장에서 바로 켜고 끕니다." + ("" if rec.has("exts") else " 지금은 기본 확장을 따릅니다.")))
	# in use: on top, one tap turns it off
	body.add_child(UI.section("사용 중"))
	if chosen.is_empty():
		body.add_child(UI.caption("없음"))
	for id in chosen:
		var e := Omni.extension_by_id(id)
		body.add_child(UI.row(Omni.extension_name(id), ("%s · %s" % [e.get("mf", ""), e.get("type", "")]) if not e.is_empty() else "", "끄기", func(): toggle.call(id)))
	var plan := Omni.slot_plan(g.kind, Omni.machine_of(Omni.game_record(g.key)), chosen)
	var slot_text := "카트리지 슬롯: 필요 %d · 기종에 %d" % [plan.need, Omni.machine_slots(Omni.machine_of(rec))]
	if plan.expander:
		slot_text += " → 슬롯 확장기를 함께 끼웁니다"
	elif not plan.ok:
		slot_text += " → 모자랍니다. 확장을 줄여 주세요"
	body.add_child(UI.caption(slot_text))
	# quick pick: the ones used most over all games
	var frequent := Omni.frequent_extensions()
	if not frequent.is_empty():
		body.add_child(UI.section("자주 쓰는 확장"))
		var quick := []
		for id in frequent:
			quick.append(UI.chip(Omni.extension_name(id), id in chosen, func(): toggle.call(id)))
		body.add_child(UI.chips(quick))
	body.add_child(UI.section("모든 확장"))
	var groups := ["all"]
	for e in Omni.extensions:
		var grp: String = Omni.EXT_GROUPS.get(e.get("cat", "etc"), "기타·개발용")
		if not grp in groups:
			groups.append(grp)
	var chip_list := []
	for grp in groups:
		chip_list.append(UI.chip("전체" if grp == "all" else grp, grp == ext_group, func():
			ext_group = grp
			pages.refresh()))
	body.add_child(UI.chips(chip_list))
	var missing := 0
	for e in Omni.extensions:
		var grp: String = Omni.EXT_GROUPS.get(e.get("cat", "etc"), "기타·개발용")
		if ext_group != "all" and grp != ext_group:
			continue
		if not Omni.extension_ready(e):
			missing += 1
			continue
		if e.id in chosen or e.id == Omni.EXPANDER:
			continue   # in use: listed on top; the expander goes in by itself
		body.add_child(UI.row(e.get("name", e.code), "%s · %s%s" % [e.mf, e.type, " · 카트리지 슬롯" if int(e.get("slot", 0)) == 1 else ""], "", func(): toggle.call(e.id)))
	if missing > 0:
		body.add_child(UI.caption("ROM이 없어 못 쓰는 확장 %d개는 숨겼습니다." % missing))

# --- system ROMs, about ----------------------------------------------------

# Android, first start: one folder grant (Documents/OmniMSX), kept after.
func build_link_folder(body: VBoxContainer) -> void:
	body.add_child(UI.label("OmniMSX 폴더를 연결해 주세요.", 18))
	body.add_child(UI.caption("게임, 시스템 ROM, 저장 상태는 Documents/OmniMSX 폴더에 둡니다. 다음 화면에서 이 폴더를 고르고 \"이 폴더 사용\"을 누르세요. 폴더가 없으면 그 화면에서 만들 수 있습니다. 앱은 이 폴더만 봅니다."))
	body.add_child(UI.primary("폴더 연결", func(): Omni.request_folder()))
	body.add_child(UI.row("C-BIOS로 시험 카트리지 실행", "게임 없이 화면, 소리, 메뉴 확인", "", func():
		play.emit({"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}, false)))

func crash_page() -> Dictionary:
	return {"title": "비정상 종료 기록", "build": build_crash, "related": []}

func build_crash(body: VBoxContainer) -> void:
	var text := Omni.last_crash()
	body.add_child(UI.caption("게임 중에 앱이 멈췄을 때 코어가 남긴 기록입니다. 복사하거나 공유해서 보내 주세요. 파일: " + Omni.folder_label() + "/logs/core-last.txt"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var note := UI.caption("")
	row.add_child(UI.primary("복사", func():
		DisplayServer.clipboard_set(text)
		note.text = "복사했습니다"))
	if Omni.android != null:
		row.add_child(UI.button("공유", func(): Omni.android.shareText("OmniMSX 비정상 종료 기록", text)))
	row.add_child(UI.button("지우기", func():
		Omni.forget_crash()
		pages.back()))
	note.autowrap_mode = TextServer.AUTOWRAP_OFF
	note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(note)
	body.add_child(row)
	var box := TextEdit.new()
	box.text = text
	box.editable = false
	box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.custom_minimum_size = Vector2(0, 420)
	box.add_theme_font_size_override("font_size", 12)
	body.add_child(box)

func sysrom_page() -> Dictionary:
	return {"title": "시스템 ROM", "build": build_sysroms, "related": []}

func build_sysroms(body: VBoxContainer) -> void:
	var ready := 0
	for m in Omni.machines:
		if Omni.machine_ready(m) and not m.get("builtin", false):
			ready += 1
	body.add_child(UI.label("ROM 파일 %d개, 쓸 수 있는 실제 기종 %d개" % [Omni.sysrom_sha1.size(), ready], 18))
	if Omni.android != null:
		body.add_child(UI.caption("C-BIOS 기종은 ROM 없이 늘 쓸 수 있습니다. 실제 기종의 ROM 파일이나 ROM zip을 OmniMSX로 열거나 공유하면 Documents/OmniMSX/share/systemroms로 정리됩니다."))
		body.add_child(UI.row("다시 확인", "폴더에 직접 넣은 파일을 읽습니다", "", func(): Omni.sync_down()))
	else:
		body.add_child(UI.caption("C-BIOS 기종은 ROM 없이 늘 쓸 수 있습니다. 실제 기종의 ROM 파일이나 ROM zip을 이 창에 끌어다 놓으면 share/systemroms로 정리됩니다."))
		body.add_child(UI.row("시스템 ROM 폴더 열기", Omni.user_dir + "/share/systemroms", "", func(): OS.shell_open(Omni.user_dir + "/share/systemroms")))
		body.add_child(UI.row("다시 확인", "폴더에 직접 넣은 파일을 읽습니다", "", func():
			Omni.scan_sysroms()
			pages.refresh()))

func about_page() -> Dictionary:
	return {"title": "정보", "build": build_about, "related": []}

func build_about(body: VBoxContainer) -> void:
	body.add_child(UI.row("OmniMSX (Godot)", "버전 %s" % ProjectSettings.get_setting("application/config/version", "0.1.0")))
	if Omni.android != null:
		body.add_child(UI.row("사용자 폴더", Omni.folder_label(), "", func(): Omni.request_folder()))
	else:
		body.add_child(UI.row("사용자 폴더", Omni.user_dir, "", func(): OS.shell_open(Omni.user_dir)))
	body.add_child(UI.row("앱 데이터", Omni.data_dir, "", func(): OS.shell_open(Omni.data_dir)))
	body.add_child(UI.caption("openMSX (GPL-2.0) libretro 코어를 씁니다. Godot Engine (MIT)."))

func mapper_page(g: Dictionary) -> Dictionary:
	return {"title": "매퍼", "build": func(body: VBoxContainer):
		var rec := Omni.game_record(g.key)
		Omni.build_mapper_body(body, "", rec.get("romtype", ""), func(id: String):
			rec["romtype"] = id
			Omni.save_game_record(g.key, rec)
			pages.back()
			pages.result("매퍼: " + Omni.mapper_name(id) + " · 다음에 켤 때부터", [["시작", func(): play.emit(g, false)]])),
		"related": [["기종", func(): pages.push(machine_page(g))], ["확장", func(): pages.push(extension_page(g))]]}

# --- defaults --------------------------------------------------------------
# The machine and extensions a game starts with until it gets its own

func defaults_game() -> Dictionary:
	return {"key": Omni.DEFAULTS_KEY, "title": "기본 설정", "files": [], "kind": "rom", "record": {}}

func defaults_page() -> Dictionary:
	return {"title": "기본 설정", "build": func(body: VBoxContainer):
		var d := defaults_game()
		var rec := Omni.game_record(d.key)
		body.add_child(UI.caption("게임마다 따로 고르지 않았을 때 쓰는 값입니다. 게임 페이지에서 고르면 그 게임만 바뀝니다."))
		body.add_child(UI.row("기본 기종", Omni.machine_name(Omni.machine_of(rec)), "", func(): pages.push(machine_page(d))))
		var exts := Omni.exts_of(rec)
		body.add_child(UI.row("기본 확장", "없음" if exts.is_empty() else ", ".join(exts.map(func(e): return Omni.extension_name(e))), "", func(): pages.push(extension_page(d))))
		var m := Omni.machine_by_id(Omni.machine_of(rec))
		if not m.is_empty():
			body.add_child(UI.caption(Omni.media_summary(m)))
		if rec.has("machine") or rec.has("exts"):
			body.add_child(UI.row("처음 값으로", "C-BIOS MSX2+, 확장 없음", "", func():
				Omni.save_game_record(d.key, {})
				Omni.scan_library()
				pages.refresh()))
		Omni.build_orientation(body, pages.refresh),
		"related": [["시스템 ROM", func(): pages.push(sysrom_page())]]}
