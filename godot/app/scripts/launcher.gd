class_name Launcher
extends Control
# The launcher: library, game page, machine and extension pickers, system
# ROMs, about. One column of rows on a page stack; related menus at the page
# bottom; files dropped anywhere on the window are sorted into the user folder.

signal play(game: Dictionary, resume: bool)

var pages: PageStack
var notice: Label
var ext_group := "all"
var desktop: Desktop   # null on a phone

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(UI.body())   # the molded console body
	var center := MarginContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_theme_constant_override("separation", 8)
	center.add_child(column)
	notice = UI.label("", 14, UI.FG2)
	notice.visible = false
	column.add_child(notice)
	pages = PageStack.new()
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(pages)
	fit(center, column)
	pages.reset(library_page())
	Omni.library_changed.connect(func(): if pages.depth() == 1: pages.refresh())
	Omni.storage_changed.connect(func(): pages.refresh())
	Omni.folder_linked.connect(func(): show_notice(""))
	Omni.folder_refused.connect(func(): show_notice("폴더를 연결하지 않았습니다. 다음 화면에서 \"이 폴더 사용\"과 \"허용\"을 차례로 눌러 주세요."))
	get_viewport().size_changed.connect(func(): fit(center, column))

# The column in the middle: on a wide touch screen (a tablet held sideways, a
# foldable opened) wider, with long lists in two columns. Again at each turn
# or fold; clear of the camera and the home bar.
func fit(center: MarginContainer, column: Control) -> void:
	var s := get_viewport_rect().size
	var safe := Omni.safe()
	for m in [["left", safe.x], ["top", safe.y], ["right", safe.z], ["bottom", safe.w]]:
		center.add_theme_constant_override("margin_" + m[0], maxi(16, int(m[1]) + 8))
	var room := s.x - maxf(16, safe.x + 8) - maxf(16, safe.z + 8)
	var columns := 2 if desktop == null and room >= 860.0 else 1
	column.custom_minimum_size.x = minf(1080 if columns > 1 else 720, room)
	if columns != pages.body.get_meta("columns", 1):
		pages.body.set_meta("columns", columns)
		if pages.body.get_meta("listed", false):
			pages.refresh()

func show_notice(text: String) -> void:
	notice.text = text
	notice.visible = text != ""

# files opened, shared or dropped are in their places now
func received(r: Dictionary) -> void:
	var text := Omni.describe_received(r)
	if r.sysroms > 0:
		text += " · 쓸 수 있는 실제 기종 %d개" % Omni.ready_machines()
	show_notice(text)
	if pages.stack.back().get("sysroms", false):
		pages.refresh()

# --- library ---------------------------------------------------------------

const RECENT := 5   # games played last, on top of a long library

func library_page() -> Dictionary:
	var related := [["기본 설정", func(): pages.push(defaults_page())], ["시스템 ROM", func(): pages.push(sysrom_page())], ["내 미디어", func(): pages.push(my_media_page())], ["녹화 영상", func(): pages.push(Recording.list_page(pages))], ["정보", func(): pages.push(about_page())]]
	if Omni.can_pick_files() and Omni.has_folder():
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
	if Desktop.on() and OpenMsxHome.link().is_empty() and not Omni.settings.has("openmsx_link_later") and OpenMsxHome.look().found:
		body.add_child(UI.reason("이 컴퓨터에 쓰던 openMSX 폴더가 있습니다. 시스템 ROM과 게임을 여기서도 쓸까요?", [
			["살펴보기", func(): pages.push(openmsx_page())],
			["나중에", func():
				Omni.settings["openmsx_link_later"] = true   # 정보 keeps the way there
				Omni.save_settings()
				pages.refresh()]]))
	elif Omni.sysrom_sha1.is_empty() and not Omni.syncing and Omni.can_pick_files() and not Omni.settings.has("sysroms_later"):
		body.add_child(UI.reason("시스템 ROM이 아직 없습니다. 가지고 있는 시스템 ROM 압축 파일(zip)을 풀지 않고 그대로 열면 실제 MSX 기종을 쓸 수 있습니다. 없어도 C-BIOS로 카트리지 게임은 켜집니다.", [
			["시스템 ROM 압축 파일 열기", func(): Omni.pick_files()],
			["나중에", func():
				Omni.settings["sysroms_later"] = true   # 시스템 ROM keeps the way there
				Omni.save_settings()
				pages.refresh()]]))
	if Omni.library.is_empty():
		body.add_child(UI.label("아직 게임이 없습니다.", 18))
		if Omni.android != null:
			body.add_child(UI.caption("게임 파일(.rom .dsk .cas .zip, 하드디스크 이미지)이나 시스템 ROM을 추가하면 알맞은 폴더로 정리됩니다. 파일 앱에서 OmniMSX G로 열거나 공유해도 되고, Documents/OmniMSX/share 아래에 직접 넣어도 됩니다."))
			body.add_child(UI.primary("파일 추가", func(): Omni.pick_files()))
			body.add_child(UI.row("폴더 다시 읽기", Omni.folder_label(), "", func(): Omni.sync_down()))
		else:
			body.add_child(UI.caption("게임 파일(.rom .dsk .cas .zip, 하드디스크 이미지)이나 시스템 ROM을 이 창에 끌어다 놓으면 알맞은 폴더로 정리됩니다. 폴더에 직접 넣어도 됩니다."))
			if Omni.can_pick_files():
				body.add_child(UI.primary("파일 추가", func(): Omni.pick_files()))
			body.add_child(UI.row("사용자 폴더 열기", Omni.user_dir, "", func(): OS.shell_open(Omni.user_dir)))
		body.add_child(UI.row("C-BIOS로 시험 카트리지 실행", "게임 없이 화면, 소리, 메뉴 확인", "", func():
			play.emit({"key": "hello", "title": "시험 카트리지", "files": [], "kind": "rom", "record": {}}, false)))
		return
	if Omni.library.size() >= AzIndex.LONG:
		# by name; the ones played last are also on top
		var recent := Omni.library.filter(func(g): return g.record.has("played")).slice(0, RECENT)
		if not recent.is_empty():
			body.add_child(UI.section("최근에 한 게임"))
			for g in recent:
				body.add_child(library_row(g))
	AzIndex.fill(body, Omni.library, func(g): return g.title, library_row)
	if not Omni.hidden_games.is_empty():
		body.add_child(UI.row("숨긴 게임 %d개" % Omni.hidden_games.size(), "목록에 다시 넣기", "", func(): pages.push(hidden_page())))

func library_row(g: Dictionary) -> Button:
	var rec: Dictionary = g.record
	var sub := Omni.machine_name(Omni.machine_for(g))
	if rec.has("played"):
		sub += " · " + ago(rec.played)
	if g.files.size() > 1:
		sub += (" · 디스크 %d장" if g.kind == "disk" else " · 테이프 %d개") % g.files.size()
	elif g.kind != "rom":
		sub += " · " + Media.KIND_NAMES[g.kind]
	if g.has("tail") and g.title == g.file_title:
		sub = g.tail + " · " + sub   # what the cut title does not show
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
	return row

func hidden_page() -> Dictionary:
	return {"title": "숨긴 게임", "build": build_hidden, "related": []}

func build_hidden(body: VBoxContainer) -> void:
	body.add_child(UI.caption("누르면 라이브러리에 다시 나옵니다."))
	AzIndex.fill(body, Omni.hidden_games, func(g): return g.title, func(g):
		return UI.row(g.title, g.files[0].get_file() if not g.files.is_empty() else "", "", func():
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
	return {"title": func(): return g.title, "full_title": func(): return full_name(g),
		"build": func(body): build_game(body, g), "related": func(): return game_related(g)}

# The file name behind a title that is one: with its extension and what
# DiskNames took off. "" for a renamed game or one of several disks, whose
# file names are listed on the page.
func full_name(g: Dictionary) -> String:
	if g.files.size() != 1 or g.title != g.get("file_title", g.title):
		return ""
	return g.files[0].get_file()

# the game's setup pages with what they hold now; system ROMs only when
# something is missing
func game_related(g: Dictionary) -> Array:
	var machine: String = Omni.machine_for(g)
	var exts: Array = Omni.exts_for(g)
	var missing := not Omni.machine_ready(Omni.machine_by_id(machine))
	return [["기종", func(): pages.push(machine_page(g)), Omni.machine_name(machine)],
		["확장", func(): pages.push(extension_page(g)), "%d개" % exts.size() if not exts.is_empty() else "없음"],
		["시스템 ROM", func(): pages.push(sysrom_page()), "모자람"] if missing else null]

# Where the setup cannot work as chosen: the reason in its place and the
# ways out, instead of a start that fails (Tauri-era map: "전제").
func setup_problems(body: VBoxContainer, g: Dictionary) -> void:
	var rec := Omni.game_record(g.key)
	var machine: String = Omni.machine_for(g)
	var exts: Array = Omni.exts_for(g)
	var m := Omni.machine_by_id(machine)
	var needs := Omni.media_needs(g)
	var has: Array = m.get("has", [])
	var other := ["다른 기종", func(): pages.push(machine_page(g))]
	if not Omni.machine_ready(m):
		body.add_child(UI.reason("이 기종의 시스템 ROM이 없습니다. 켜면 C-BIOS로 바뀝니다.", [
			["시스템 ROM", func(): pages.push(sysrom_page())], other]))
	elif machine.begins_with("C-BIOS") and not needs.is_empty():
		# C-BIOS starts cartridges only
		var real := Omni.suggest_machine(needs)
		if real == "":
			body.add_child(UI.reason("디스크, 테이프, 하드디스크는 실제 기종에서만 켜집니다. 지금은 C-BIOS뿐입니다. 실제 기종의 시스템 ROM을 넣어 주세요.", [
				["시스템 ROM", func(): pages.push(sysrom_page())]]))
		else:
			body.add_child(UI.reason("C-BIOS는 카트리지만 켭니다. 디스크, 테이프, 하드디스크에는 실제 기종이 필요합니다.", [
				["%s 쓰기" % Omni.machine_name(real), func():
					rec["machine"] = real
					Omni.save_game_record(g.key, rec)
					pages.refresh()], other]))
	else:
		if not rec.has("machine") and machine != Omni.machine_of(rec):
			body.add_child(UI.caption("기본 기종 C-BIOS는 카트리지만 켜서, 이 게임은 %s(으)로 켭니다." % Omni.machine_name(machine)))
		if "fdc" in needs and not "fdc" in has \
				and not exts.any(func(id): return Omni.extension_by_id(id).get("cat", "") == "fdd"):
			body.add_child(UI.reason("이 기종엔 디스크 드라이브가 없습니다.", [
				["디스크 있는 기종", func(): pages.push(machine_page(g, "fdc"))],
				["디스크 드라이브 확장", func():
					ext_group = Omni.EXT_GROUPS.fdd
					pages.push(extension_page(g))]]))
		if "tape" in needs and not "tape" in has:
			body.add_child(UI.reason("이 기종엔 테이프 단자가 없습니다.", [["테이프 되는 기종", func(): pages.push(machine_page(g, "tape"))]]))
		if "mapper" in needs:
			hdd_problems(body, g, m, exts)
	var plan := Omni.slot_plan(g.kind, machine, exts, Omni.beside(g).size())
	if not plan.ok:
		body.add_child(UI.reason("카트리지 슬롯이 모자랍니다 (필요 %d, 있음 %d)." % [plan.need, plan.have], [
			["확장 줄이기", func(): pages.push(extension_page(g))],
			["슬롯 많은 기종", func(): pages.push(machine_page(g, "slots"))]]))
	elif plan.expander:
		body.add_child(UI.caption("카트리지 슬롯이 모자라 슬롯 확장기를 함께 끼웁니다."))


# A hard disk needs its cartridge and, for that, enough mapped memory
func hdd_problems(body: VBoxContainer, g: Dictionary, m: Dictionary, exts: Array) -> void:
	var cartridges := exts.filter(Omni.is_hdd_extension)
	if cartridges.is_empty() and not "hdd" in m.get("has", []):
		body.add_child(UI.reason("하드디스크를 연결할 카트리지의 ROM이 없습니다. Sunrise IDE ROM(Nextor-2.1.1.SunriseIDE.ROM 또는 ide250.dat)을 넣어 주세요.", [
			["시스템 ROM", func(): pages.push(sysrom_page())]]))
	elif not cartridges.is_empty() and not cartridges[0] in Omni.exts_of(Omni.game_record(g.key)):
		body.add_child(UI.caption("하드디스크를 연결하려고 %s 카트리지를 함께 끼웁니다." % Omni.extension_name(cartridges[0])))
	if not "mapper" in m.get("has", []) and not exts.any(func(id): return id in ["ram512k", "ram1mb", "ram2mb", "ram4mb"]):
		body.add_child(UI.reason("이 기종은 메모리가 적어 하드디스크를 읽지 못합니다 (메모리 매퍼 128KB 필요).", [
			["메모리 512KB 끼우기", func():
				var rec := Omni.game_record(g.key)
				rec["exts"] = Omni.exts_of(rec) + ["ram512k"]
				Omni.save_game_record(g.key, rec)
				pages.refresh()],
			["메모리 넉넉한 기종", func(): pages.push(machine_page(g, "mapper"))]]))

func build_game(body: VBoxContainer, g: Dictionary) -> void:
	var rec: Dictionary = Omni.game_record(g.key)
	if Omni.has_autosave(g.key):
		body.add_child(UI.primary("이어 하기", func(): play.emit(g, true)))
		body.add_child(UI.button("처음부터 시작", func(): play.emit(g, false)))
	else:
		body.add_child(UI.primary("시작", func(): play.emit(g, false)))
	body.add_child(UI.section("설정"))
	var machine: String = Omni.machine_for(g)
	var beside := Omni.beside(g)
	if not beside.is_empty():
		body.add_child(UI.row("함께 꽂는 카트리지", ", ".join(beside.map(func(rel): return rel.get_file())), "빼기", func():
			rec["beside"] = []
			Omni.save_game_record(g.key, rec)
			pages.refresh()))
	body.add_child(UI.row("기종", Omni.machine_name(machine) + ("" if rec.has("machine") else " · 기본"), "", func(): pages.push(machine_page(g))))
	var exts: Array = Omni.exts_of(rec)
	var ext_text := ("없음" if exts.is_empty() else ", ".join(exts.map(func(e): return Omni.extension_name(e)))) + ("" if rec.has("exts") else " · 기본")
	body.add_child(UI.row("확장", ext_text, "", func(): pages.push(extension_page(g))))
	if g.kind == "rom" and not g.files.is_empty():
		body.add_child(UI.row("매퍼", Omni.mapper_name(rec.get("romtype", "")), "", func(): pages.push(mapper_page(g))))
	var inserted := Media.remembered(rec)
	body.add_child(UI.row("디스크 · 테이프 · 하드디스크", "게임 말고 더 넣은 것 없음" if inserted.is_empty() else ", ".join(inserted.values().map(func(f): return f.get_file())), "", func(): pages.push(game_media_page(g))))
	setup_problems(body, g)
	var mm := Omni.machine_by_id(machine)
	if not mm.is_empty():
		body.add_child(UI.caption(Omni.media_summary(mm)))
	body.add_child(UI.section("파일"))
	for f in g.files:
		body.add_child(UI.info(f.get_file(), f.get_base_dir().trim_prefix(Omni.user_dir + "/")))
	var linked: bool = g.files.any(Omni.is_outside)
	if linked:
		body.add_child(UI.caption("사용자 폴더 밖에 있는 파일입니다. 읽기만 하고, 디스크는 사본으로 켭니다."))
	body.add_child(UI.section("편집"))
	body.add_child(UI.row("이름 바꾸기", "목록에 보이는 이름 (파일 이름은 그대로)", "", func(): pages.push(rename_page(g))))
	if g.files.size() > 1:
		body.add_child(UI.row("파일 나누기", "한 게임으로 묶인 파일을 따로 둡니다", "", func(): pages.push(split_page(g))))
	var joint := Omni.joint_files(g)
	if not joint.is_empty():
		body.add_child(UI.row("다시 묶기", "나눈 파일 %d개를 한 게임으로 되돌립니다: %s" % [joint.size(), g.joint], "", func():
			Omni.set_apart(g, joint, false)
			pages.reset(library_page())
			pages.result("다시 묶었습니다: " + g.joint)))
	body.add_child(UI.row("목록에서 숨기기", "파일은 그대로 두고 라이브러리에서만 뺍니다", "", func():
		rec["hidden"] = true
		Omni.save_game_record(g.key, rec)
		Omni.scan_library()
		pages.reset(library_page())))
	if linked:
		return
	body.add_child(UI.confirm_row("게임 지우기", "파일과 저장 상태를 사용자 폴더에서 지웁니다", func():
		Omni.delete_game(g)
		pages.reset(library_page())
		show_notice("지웠습니다: " + g.title)))

# files that are one item and should not be
func split_page(g: Dictionary) -> Dictionary:
	var split := func(files: Array):
		Omni.set_apart(g, files)
		pages.reset(library_page())
		pages.result("나눴습니다. 게임 페이지의 \"다시 묶기\"로 되돌립니다")
	return {"title": "파일 나누기", "build": func(body: VBoxContainer):
		body.add_child(UI.caption("기종, 확장 같은 설정은 나눈 뒤에도 그대로입니다. 저장 상태는 게임을 켤 때 쓰는 첫 파일(%s)에 남습니다." % g.files[0].get_file()))
		body.add_child(UI.primary("%d개 모두 따로" % g.files.size(), func(): split.call(g.files)))
		if g.files.size() > 2:
			body.add_child(UI.section("하나만 빼기"))
			for f in g.files:
				body.add_child(UI.row(f.get_file(), "이 파일만 따로", "", func(): split.call([f]))),
		"related": []}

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
	var state := {}
	return {"title": {"fdc": "디스크 있는 기종", "tape": "테이프 되는 기종", "mapper": "메모리 넉넉한 기종", "slots": "슬롯 많은 기종"}.get(need, "기종"),
		"build": func(body): build_machines(body, g, need, state),
		"related": func():
			var exts: Array = Omni.exts_for(g)
			return [["확장", func(): pages.push(extension_page(g)), "%d개" % exts.size() if not exts.is_empty() else "없음"],
				["시스템 ROM", func(): pages.push(sysrom_page())]]}

func build_machines(body: VBoxContainer, g: Dictionary, need: String, state: Dictionary) -> void:
	var rec: Dictionary = Omni.game_record(g.key)
	var current: String = Omni.machine_for(g)
	var missing := 0
	var note := "이 게임을 켤 기종입니다. ROM이 다 있는 기종만 보입니다."
	if g.key == Omni.DEFAULTS_KEY:
		note = "기종을 따로 고르지 않은 게임은 이 기종으로 켭니다. ROM이 다 있는 기종만 보입니다."
	elif not rec.has("machine"):
		note += " 지금은 기본 기종을 따릅니다."
	if need != "":
		body.add_child(UI.chips([UI.chip("조건 없이 모두 보기", false, func(): pages.back(); pages.push(machine_page(g)))]))
	var list := []
	for m in Omni.machines:
		if not Omni.machine_ready(m):
			missing += 1
			continue
		if need in ["fdc", "tape", "mapper"] and not need in m.get("has", []):
			continue
		if need == "slots" and not Omni.slot_plan(g.kind, m.id, Omni.exts_for(g), Omni.beside(g).size()).ok:
			continue
		list.append(m)
	MachineList.fill(body, pages, state, list, current, "선택됨", note, func(id):
		rec["machine"] = id
		Omni.save_game_record(g.key, rec)
		Omni.scan_library()
		pages.back())
	if missing > 0:
		body.add_child(UI.row("ROM이 없어 못 쓰는 기종 %d개" % missing, "시스템 ROM을 넣으면 여기 나타납니다", "", func(): pages.push(sysrom_page())))

# --- extensions ------------------------------------------------------------

func extension_page(g: Dictionary) -> Dictionary:
	return {"title": "확장", "build": func(body): build_extensions(body, g),
		"related": func():
			var machine: String = Omni.machine_for(g)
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
		body.add_child(UI.caption("다음 시작 때 적용됩니다. 게임 중에는 메뉴의 기계에서 바로 끼우고 뺍니다." + ("" if rec.has("exts") else " 지금은 기본 확장을 따릅니다.")))
	# in use: on top, one tap turns it off
	body.add_child(UI.section("사용 중"))
	if chosen.is_empty():
		body.add_child(UI.caption("없음"))
	for id in chosen:
		var e := Omni.extension_by_id(id)
		body.add_child(UI.row(Omni.extension_name(id), ("%s · %s" % [e.get("mf", ""), e.get("type", "")]) if not e.is_empty() else "", "끄기", func(): toggle.call(id)))
	var plan := Omni.slot_plan(g.kind, Omni.machine_for(g), chosen, Omni.beside(g).size())
	var slot_text := "카트리지 슬롯: 필요 %d · 기종에 %d" % [plan.need, Omni.machine_slots(Omni.machine_for(g))]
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
	var list := []
	for e in Omni.extensions:
		var grp: String = Omni.EXT_GROUPS.get(e.get("cat", "etc"), "기타·개발용")
		if ext_group != "all" and grp != ext_group:
			continue
		if not Omni.extension_ready(e):
			missing += 1
			continue
		if e.id in chosen or e.id == Omni.EXPANDER:
			continue   # in use: listed on top; the expander goes in by itself
		list.append(e)
	AzIndex.fill(body, list, func(e): return e.get("name", e.code), func(e):
		return UI.row(e.get("name", e.code), "%s · %s%s" % [e.mf, e.type, " · 카트리지 슬롯" if int(e.get("slot", 0)) == 1 else ""], "", func(): toggle.call(e.id)))
	if missing > 0:
		body.add_child(UI.caption("ROM이 없어 못 쓰는 확장 %d개는 숨겼습니다." % missing))

# --- an openMSX folder that is there already ----------------------------------

const LINK_WORDS := {"link": "연결", "copy": "복사", "off": "안 씀"}

func openmsx_now() -> String:
	var l := OpenMsxHome.link()
	if l.is_empty():
		return "연결 안 됨"
	if not DirAccess.dir_exists_absolute(l.path):
		return "폴더를 찾을 수 없음 · " + l.path
	return "시스템 ROM %s · 게임 %s · %s" % [LINK_WORDS.get(l.get("systemroms"), "안 씀"), LINK_WORDS.get(l.get("software"), "안 씀"), l.path]

func openmsx_page() -> Dictionary:
	var l := OpenMsxHome.link()
	var pick := {"path": "", "systemroms": l.get("systemroms", "link"), "software": l.get("software", "link"), "saves": "copy" if l.is_empty() else "off"}
	return {"title": "기존 openMSX 폴더", "build": func(body): build_openmsx(body, pick), "related": []}

func build_openmsx(body: VBoxContainer, pick: Dictionary) -> void:
	var now := OpenMsxHome.look()
	if pick.path != "":
		now = {"path": pick.path, "found": true, "missing": false}
	body.add_child(UI.caption("이미 쓰던 openMSX의 시스템 ROM과 게임을 여기서도 씁니다. openMSX 폴더에는 아무것도 쓰지 않습니다."))
	if now.missing:
		body.add_child(UI.reason("연결한 폴더가 없습니다: " + now.path, [["연결 끊기", func():
			OpenMsxHome.unlink()
			pages.refresh()]]))
	var other := func():
		DisplayServer.file_dialog_show("openMSX 폴더 고르기", OS.get_environment("HOME"), "", true, DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, PackedStringArray(),
			func(ok: bool, paths: PackedStringArray, _filter: int):
				if not ok or paths.is_empty():
					return
				if OpenMsxHome.is_home(paths[0]):
					pick.path = paths[0]
					pages.refresh()
				else:
					pages.result("openMSX 폴더가 아닙니다 (share나 savestates 폴더가 없음)"))
	var can_pick := DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)
	if not now.found:
		body.add_child(UI.label("openMSX 폴더를 찾지 못했습니다.", 18))
		body.add_child(UI.caption("찾아본 곳: " + now.path))
		if can_pick:
			body.add_child(UI.row("폴더 고르기", "openMSX의 사용자 폴더", "", other))
		return
	if now.missing:
		return
	body.add_child(UI.info(now.path, "시스템 ROM %d개 · 게임 파일 %d개 · 저장 상태 %d개" % [now.systemroms, now.software, now.saves] if now.has("saves") else "고른 폴더"))
	for part in [["systemroms", "시스템 ROM", ["link", "copy", "off"]], ["software", "게임", ["link", "copy", "off"]], ["saves", "저장 상태", ["copy", "off"]]]:
		body.add_child(UI.section(part[1]))
		body.add_child(UI.chips(part[2].map(func(v): return UI.chip(LINK_WORDS[v], pick[part[0]] == v, func():
			pick[part[0]] = v
			pages.refresh()))))
	body.add_child(UI.caption("연결: 있던 자리에서 읽습니다. 디스크는 사본으로 켜서 원본이 바뀌지 않습니다. 복사: 사용자 폴더로 가져옵니다."))
	body.add_child(UI.primary("이대로 쓰기", func():
		var said := OpenMsxHome.apply(now.path, pick.systemroms, pick.software, pick.saves)
		pick.saves = "off"   # copied once
		pages.refresh()
		pages.result(said, [["라이브러리", func(): pages.reset(library_page())]])))
	if not OpenMsxHome.link().is_empty():
		body.add_child(UI.row("연결 끊기", "복사한 파일은 남습니다", "", func():
			OpenMsxHome.unlink()
			pages.refresh()
			pages.result("연결을 끊었습니다")))
	if can_pick:
		body.add_child(UI.row("다른 폴더 고르기", "", "", other))

# --- system ROMs, about ----------------------------------------------------

# Android, first start: one folder grant (Documents/OmniMSX), kept after.
func build_link_folder(body: VBoxContainer) -> void:
	body.add_child(UI.label("OmniMSX 폴더를 연결해 주세요.", 18))
	var makes: bool = Omni.android != null and Omni.android.canMakeFolder()
	body.add_child(UI.caption("게임, 시스템 ROM, 저장 상태는 Documents/OmniMSX 폴더에 둡니다. 앱은 이 폴더만 봅니다."))
	if makes:
		body.add_child(UI.label("폴더는 앱이 만듭니다. 다음 화면에서 맨 아래 \"이 폴더 사용\"을 누르고, 이어서 \"허용\"을 누르면 끝납니다.", 16))
	else:
		body.add_child(UI.label("다음 화면의 Documents에서 새 폴더 OmniMSX를 만들어 들어간 뒤 \"이 폴더 사용\"을 누르고, 이어서 \"허용\"을 누르세요.", 16))
	body.add_child(UI.primary("폴더 만들고 연결" if makes else "폴더 연결", func(): Omni.request_folder()))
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
	return {"title": "시스템 ROM", "build": build_sysroms, "sysroms": true,
		"related": func(): return [["기본 기종", func(): pages.push(machine_page(defaults_game())), Omni.machine_name(Omni.machine_of(Omni.game_record(Omni.DEFAULTS_KEY)))]] if Omni.ready_machines() > 0 else []}

func build_sysroms(body: VBoxContainer) -> void:
	if not Omni.has_folder():
		build_link_folder(body)
		return
	body.add_child(UI.label("ROM 파일 %d개, 쓸 수 있는 실제 기종 %d개" % [Omni.sysrom_sha1.size(), Omni.ready_machines()], 18))
	if Omni.can_pick_files():
		body.add_child(UI.primary("압축 파일이나 ROM 열기", func(): Omni.pick_files()))
	if Omni.android != null:
		body.add_child(UI.caption("C-BIOS 기종은 ROM 없이 늘 쓸 수 있습니다. 실제 기종은 시스템 ROM이 있어야 켜집니다. 압축 파일(zip)은 풀지 않고 그대로 열면 Documents/OmniMSX/share/systemroms로 정리됩니다. 파일 앱에서 OmniMSX G로 열거나 공유해도 됩니다."))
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
	if Desktop.on():
		body.add_child(UI.row("기존 openMSX 폴더", openmsx_now(), "", func(): pages.push(openmsx_page())))
		body.add_child(UI.row("단축키", "일시정지, 음소거, 빨리감기, 되감기, 저장, MSX 특수키", "", func(): pages.push(Desktop.keys_page())))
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
		Omni.build_orientation(body, pages.refresh)
		if desktop != null:
			desktop.build_ui_size(body, pages.refresh)
		body.add_child(UI.section("openMSX"))
		body.add_child(UI.row("고급 설정", "화면, 소리, 속도, 입력, 장치 · 모든 게임에 적용", "", func(): pages.push(Advanced.new(pages).page()))),
		"related": [["시스템 ROM", func(): pages.push(sysrom_page())]]}

# --- media -----------------------------------------------------------------
# What is in a game's other slots when it starts: a disk to save on, a tape,
# a hard disk. The game's own file has its slot already.

func game_media_page(g: Dictionary) -> Dictionary:
	return {"title": "디스크 · 테이프 · 하드디스크", "build": func(body): build_game_media(body, g),
		"related": func(): return [["기종", func(): pages.push(machine_page(g)), Omni.machine_name(Omni.machine_for(g))],
			["내 미디어", func(): pages.push(my_media_page())]]}

func build_game_media(body: VBoxContainer, g: Dictionary) -> void:
	body.add_child(UI.caption("게임을 켤 때 함께 넣을 것입니다. 게임 중에 미디어 메뉴에서 넣은 것도 여기 기억됩니다."))
	var inserted := Media.remembered(Omni.game_record(g.key))
	for id in ["diska", "diskb", "cassetteplayer", "hda"]:
		var s := Media.slot(id)
		if Media.OWN_SLOT.get(g.kind, "") == id:
			body.add_child(UI.row(s[1], "이 게임: " + g.files[0].get_file() if not g.files.is_empty() else ""))
			continue
		body.add_child(UI.row(s[1], inserted[id].get_file() if inserted.has(id) else "비어 있음", "", func(): pages.push(start_slot_page(g, s))))
	setup_problems(body, g)

func start_slot_page(g: Dictionary, s: Array) -> Dictionary:
	return {"title": s[1], "build": func(body: VBoxContainer):
		var now: String = Media.remembered(Omni.game_record(g.key)).get(s[0], "")
		var choose := func(path: String):
			Media.remember(g, s[0], path)
			pages.back()
			pages.result((s[1] + ": " + path.get_file()) if path != "" else s[1] + "을(를) 비웠습니다")
		if now != "":
			body.add_child(UI.row("비우기", "지금: " + now.get_file(), "", func(): choose.call("")))
		if s[2] == "tape":
			body.add_child(UI.caption("새 테이프는 게임 중 미디어 › 테이프에서 녹음을 시작하면 만들어집니다."))
		else:
			body.add_child(UI.section("새로 만들기 (포맷된 빈 것)"))
			blank_chips(body, s[2], g.title, choose)
		file_rows(body, s[2], now, choose),
		"related": [["내 미디어", func(): pages.push(my_media_page())]]}

# chips that make a blank disk or hard disk and hand over its path
func blank_chips(body: VBoxContainer, kind: String, title: String, done: Callable) -> void:
	var list := []
	for b in Media.BLANKS:
		if b[2] == kind:
			list.append(UI.chip(b[1], false, func():
				var path := Media.create_blank(b[0], title)
				if path == "":
					pages.result("만들지 못했습니다. 저장 공간을 확인해 주세요.")
					return
				Omni.sync_up()
				done.call(path)))
	body.add_child(UI.chips(list))

func file_rows(body: VBoxContainer, kind: String, now: String, choose: Callable) -> void:
	for group in [["내 미디어", Media.mine(kind)], ["라이브러리", Media.library_files(kind)]]:
		if group[1].is_empty():
			continue
		body.add_child(UI.section(group[0]))
		AzIndex.fill(body, group[1], func(f): return f.get_file(), func(f):
			return UI.row(f.get_file(), Media.size_text(f), "선택됨" if f == now else "", func(): choose.call(f)))

func my_media_page() -> Dictionary:
	return {"title": "내 미디어", "build": build_my_media, "related": []}

func build_my_media(body: VBoxContainer) -> void:
	body.add_child(UI.caption("직접 만든 디스크, 테이프, 하드디스크입니다. 게임 저장이나 MSX-DOS 설치에 씁니다. 사용자 폴더의 " + Media.MY_DIR + "에 있습니다."))
	var made := func(path: String):
		pages.refresh()
		pages.result("만들었습니다: " + path.get_file())
	body.add_child(UI.section("새로 만들기 (포맷된 빈 것)"))
	blank_chips(body, "disk", "빈", made)
	blank_chips(body, "hdd", "빈", made)
	var files := Media.mine()
	if not files.is_empty():
		body.add_child(UI.section("가지고 있는 것"))
	AzIndex.fill(body, files, func(f): return f.get_file(), func(f):
		return UI.row(f.get_file(), Media.KIND_NAMES[Omni.kind_of(f)] + " · " + Media.size_text(f), "", func(): pages.push(my_file_page(f))))

func my_file_page(path: String) -> Dictionary:
	return {"title": path.get_file(), "build": func(body: VBoxContainer):
		var kind := Omni.kind_of(path)
		var title := path.get_file().get_basename()
		var g := {"key": Omni.my_key(path), "title": title, "files": [path], "kind": kind, "record": {}}
		body.add_child(UI.primary("이것만 넣고 켜기", func(): play.emit(g, false)))
		setup_problems(body, g)
		body.add_child(UI.caption(Media.KIND_NAMES[kind] + " · " + Media.size_text(path)))
		body.add_child(UI.confirm_row("지우기", "안에 저장한 것도 함께 지워집니다", func():
			Omni.delete_files([path])
			pages.back()
			pages.result("지웠습니다: " + path.get_file()))),
		"related": [["기종", func():
			var title := path.get_file().get_basename()
			pages.push(machine_page({"key": Omni.my_key(path), "title": title, "files": [path], "kind": Omni.kind_of(path), "record": {}}))]]}
