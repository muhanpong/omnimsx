class_name Advanced
extends RefCounted
# 고급 설정: openMSX's own settings as pages (no console needed). The list,
# types and ranges come from the running core, or, in the launcher, from
# data/openmsx_settings.json, which scripts/mk_settings_data.py makes from a
# dump of the core and holds the Korean names, notes and groups as well.
#
# The choices are kept in settings.json ("openmsx": {setting: value}) and
# given to the core after each start, loaded state and plugged extension
# (apply): openMSX's settings.xml is only written at a clean exit, and has
# no place for the settings openMSX does not save (speed, muted channels).
# A null value means: back to the default at the next start.

const DATA := "res://data/openmsx_settings.json"
const FIELD := "\u001f"
const RECORD := "\u001e"
const CHIPS := "chips"        # the group of the sound chips' own settings
const SIGNS := {"picture": ["monitor", "화면 설정"], "sound": ["sound", "소리 설정"], "chips": ["chip", "소리 칩"], "speed": ["speed", "속도"],
	"input": ["gamepad", "입력"], "media": ["tape", "디스크·테이프"], "replay": ["rewind", "플레이 기록"], "machine": ["cart", "기계 호환성"], "dev": ["tools", "개발자용"]}

static var data: Dictionary = {}

var pages: PageStack
var gv: GameView              # null in the launcher
var query := ""

func _init(stack: PageStack, game: GameView = null) -> void:
	pages = stack
	gv = game
	load_data()

static func load_data() -> void:
	if data.is_empty():
		data = Omni.load_json(DATA, {"groups": [], "settings": {}, "managed": {}, "chips": {}})

# --- values kept by the app -------------------------------------------------

static func store() -> Dictionary:
	if not Omni.settings.get("openmsx") is Dictionary:
		Omni.settings["openmsx"] = {}
	return Omni.settings["openmsx"]

# a word for Tcl, whatever is in it
static func word(s: String) -> String:
	var out := s
	for c in ["\\", "\"", "$", "[", "]", "{", "}"]:
		out = out.replace(c, "\\" + c)
	return "\"" + out.replace("\n", "\\n") + "\""

# what the app wants where the user chose nothing: mostly openMSX's default
static func app_default(name: String, core_default: String) -> String:
	return str(data.settings.get(name, {}).get("app_default", core_default))

# Gives the kept values to the running core. A setting that is not there now
# (a chip of an extension that is out) is left alone: "set" would make an
# ordinary Tcl variable of it.
static func apply(core: MsxCore) -> void:
	load_data()
	var kept := store()
	var tcl := ""
	for name in kept:
		if data.managed.has(name):
			continue
		if kept[name] == null:
			tcl += "catch { set i [openmsx_info setting %s]; set %s %s; lappend back %s }\n" % [word(name), word(name),
				word(str(data.settings[name].app_default)) if data.settings.get(name, {}).has("app_default") else "[lindex $i 1]", word(name)]
		else:
			tcl += "if {![catch {openmsx_info setting %s}]} { catch { set %s %s } }\n" % [word(name), word(name), word(str(kept[name]))]
	if tcl == "":
		return
	var back := str(core.command("set back {}\n" + tcl + "join $back \\u001e").result).split(RECORD, false)
	for name in back:
		kept.erase(name)
	if not back.is_empty():
		Omni.save_settings()

# How fast the game runs, for GameView: the core makes frames when the app
# asks for them, openMSX's "speed" only fits the sound to it.
static func speed() -> float:
	return clampf(float(str(store().get("speed", "100"))) if store().get("speed") != null else 100.0, 10.0, 400.0) / 100.0

# --- the settings -----------------------------------------------------------
# {name, type, default, value, min, max, values, help}

func all() -> Array:
	var out := []
	if gv == null:
		for name in data.settings:
			var d: Dictionary = data.settings[name].duplicate()
			if not d.has("type"):
				continue   # only on some machines
			d["name"] = name
			narrow(d)
			d["default"] = app_default(name, str(d.default))
			d["value"] = str(store()[name]) if store().get(name) != null else d.default
			out.append(d)
		return out
	# A machine's own settings are listed twice, also with "::machine1::" in
	# front; the short name is always the running machine's.
	var r := gv.cmd("""set out {}
foreach s [openmsx_info setting] {
	if {[string match ::* $s]} continue
	set i [openmsx_info setting $s]
	if {[lindex $i 0] eq "read-only"} continue
	lappend out [join [list $s [lindex $i 0] [lindex $i 1] [set $s] [join [lindex $i 2] \\u001d] [help set $s]] \\u001f]
}
join [lsort -dictionary $out] \\u001e""")
	if not r.ok:
		return out
	for rec in str(r.result).split(RECORD, false):
		var f := rec.split(FIELD)
		if f.size() < 6:
			continue
		var d := {"name": f[0], "type": f[1], "default": app_default(f[0], f[2]), "value": f[3], "help": f[5]}
		var range_ := f[4].split("\u001d", false)
		if d.type in ["integer", "float"] and range_.size() == 2:
			d["min"] = float(range_[0])
			d["max"] = float(range_[1])
		elif d.type == "enumeration":
			d["values"] = Array(range_)
		d.merge(data.settings.get(f[0], {}))   # names, notes, narrower ranges
		narrow(d)
		out.append(d)
	# as the data file has them; the rest, by name, after those
	var order: Array = data.settings.keys()
	var place := {}
	for i in out.size():
		var at := order.find(out[i].name)
		var chip := chip_part(out[i].name)
		place[out[i].name] = (at if at >= 0 else order.size()) * 1000 + i + (-500 if not chip.is_empty() and chip[1] == "volume" else 0)
	out.sort_custom(func(a, b): return place[a.name] < place[b.name])
	return out

# the part of openMSX's range that makes sense here
static func narrow(d: Dictionary) -> void:
	for k in ["min", "max"]:
		if d.has("app_" + k):
			d[k] = float(d["app_" + k])

func find(name: String) -> Dictionary:
	for d in all():
		if d.name == name:
			return d
	return {}

static func managed(d: Dictionary) -> String:
	return str(data.managed.get(d.name, ""))

static func hidden(d: Dictionary) -> bool:
	return d.name.ends_with("_record") or managed(d) != ""

static func same(d: Dictionary, a: String, b: String) -> bool:
	match d.type:
		"boolean": return is_on(a) == is_on(b)
		"integer", "float": return is_equal_approx(float(a), float(b))
	return a == b

static func is_on(v: String) -> bool:
	return v.to_lower() in ["true", "on", "yes", "1"]

static func is_changed(d: Dictionary) -> bool:
	return not same(d, d.value, d.default)

# "PSG_volume", "PSG_ch1_mute" -> ["PSG", "volume"], ["PSG", "ch1_mute"]
static func chip_part(name: String) -> Array:
	for tail in ["_volume", "_balance"]:
		if name.ends_with(tail) and name != "master_volume":
			return [name.trim_suffix(tail), tail.substr(1)]
	var at := name.rfind("_ch")
	if at > 0 and name.ends_with("_mute"):
		return [name.substr(0, at), name.substr(at + 1)]
	return []

static func group_of(d: Dictionary) -> String:
	if not chip_part(d.name).is_empty():
		return CHIPS
	return d.get("group", "dev" if d.name.ends_with("_callback") else "other")

static func group_name(id: String) -> String:
	for g in data.groups:
		if g[0] == id:
			return g[1]
	return id

static func title_of(d: Dictionary) -> String:
	var c := chip_part(d.name)
	if not c.is_empty():
		var what: String = {"volume": "음량", "balance": "좌우 위치"}.get(c[1], "")
		if what == "":
			what = "채널 %s 끄기" % c[1].trim_prefix("ch").trim_suffix("_mute")
		return "%s · %s" % [chip_name(c[0]), what]
	return d.get("title", d.name)

static func chip_name(id: String) -> String:
	return data.chips.get(id, id)

static func value_text(d: Dictionary, v = null) -> String:
	var s: String = d.value if v == null else str(v)
	match d.type:
		"boolean": return "켬" if is_on(s) else "끔"
		"enumeration": return d.get("labels", {}).get(s, s)
		"integer", "float":
			var n := float(s)
			if d.get("unit", "") == " Hz" and n >= 1e6:
				return "%.2f MHz" % (n / 1e6)
			var t := str(int(n)) if is_equal_approx(n, roundf(n)) else ("%.3f" % n).rstrip("0")
			return t + d.get("unit", "")
	return s if s != "" else "비어 있음"

# --- changing one -----------------------------------------------------------

# Gives the value to the core and keeps it; "" or what openMSX says is wrong
func put(d: Dictionary, value: String) -> String:
	if gv != null:
		var r := gv.cmd("set %s %s" % [word(d.name), word(value)])
		if not r.ok:
			return str(r.result)
	var back := same(d, value, d.default)
	if not back:
		store()[d.name] = value
	elif gv != null:
		store().erase(d.name)
	else:
		store()[d.name] = null   # settings.xml may still have the old one
	Omni.save_settings()
	d["value"] = value
	if gv != null:
		gv.setting_changed(d)
	return ""

func change(d: Dictionary, value: String) -> void:
	var before: String = d.value
	var wrong := put(d, value)
	show_picture(d)
	pages.refresh()
	if wrong != "":
		pages.result("바꾸지 못했습니다: " + wrong)
		return
	var next := [["되돌리기", func(): change(d, before)]]
	if d.get("reset", false) and gv != null:
		next.append(["지금 리셋", gv.do_reset])
	pages.result("%s: %s%s" % [title_of(d), value_text(d), " · 리셋해야 적용됩니다" if d.get("reset", false) else ""], next)

func show_picture(d: Dictionary) -> void:
	if gv != null and group_of(d) == "picture":
		gv.preview()

func reset_all(list: Array) -> void:
	var before := list.map(func(d): return [d, d.value])
	var kept_before := store().duplicate()
	for d in list:
		put(d, d.default)
	# chips that are not in the machine now: when they come back
	for name in store():
		store()[name] = null
	Omni.save_settings()
	pages.refresh()
	pages.result("설정 %d개를 기본값으로 돌렸습니다" % list.size(), [["되돌리기", func():
		for b in before:
			put(b[0], b[1])
		Omni.settings["openmsx"] = kept_before
		Omni.save_settings()
		pages.refresh()
		pages.result("바꾼 설정을 되살렸습니다")]])

# --- pages ------------------------------------------------------------------

func page() -> Dictionary:
	return {"title": "고급" if gv != null else "고급 설정", "build": build, "related": func():
		return [["화면", func(): pages.push(gv.screen_page())], ["소리", func(): pages.push(gv.audio_page())],
			["기계", func(): pages.push(gv.machine_page())]] if gv != null else []}

func build(body: VBoxContainer) -> void:
	var list := all().filter(func(d): return not hidden(d))
	var edit := LineEdit.new()
	edit.placeholder_text = "설정 찾기 (감마, 속도, PSG …)"
	edit.text = query
	edit.clear_button_enabled = true
	edit.custom_minimum_size = Vector2(0, 52)
	body.add_child(edit)
	var rest := VBoxContainer.new()
	rest.add_theme_constant_override("separation", 8)
	body.add_child(rest)
	edit.text_changed.connect(func(t):
		query = t
		fill(rest, list))
	fill(rest, list)

func fill(body: VBoxContainer, list: Array) -> void:
	for c in body.get_children():
		c.queue_free()
	var q := query.strip_edges().to_lower()
	if q != "":
		var found := list.filter(func(d): return q in (d.name + " " + title_of(d) + " " + d.get("note", "") + " " + d.get("help", "")).to_lower())
		body.add_child(UI.section("찾은 설정 %d개" % found.size()))
		for d in found.slice(0, 40):
			body.add_child(row(d))
		if found.size() > 40:
			body.add_child(UI.caption("더 길게 적으면 나머지 %d개도 좁혀집니다." % (found.size() - 40)))
		return
	var mine := list.filter(is_changed)
	if not mine.is_empty():
		body.add_child(UI.section("바꾼 설정 %d개" % mine.size()))
		for d in mine:
			body.add_child(row(d))
		body.add_child(UI.chips([UI.chip("모두 기본값으로", false, func(): reset_all(mine))]))
	body.add_child(UI.section("openMSX 설정"))
	var groups := Cells.even()
	for g in data.groups:
		var here := list.filter(func(d): return group_of(d) == g[0])
		# in a game the replays are with the saved states (saved_states.gd)
		if here.is_empty() or g[0] == "replay" and gv != null:
			continue
		var n := here.filter(is_changed).size()
		var sign: Array = SIGNS.get(g[0], ["tools", g[1]])
		groups.add_child(UI.place(sign[0], sign[1], "%d개" % n if n > 0 else "", func():
			pages.push(chips_page() if g[0] == CHIPS else group_page(g[0]))))
	body.add_child(groups)
	if gv == null:
		body.add_child(UI.caption("소리 칩의 음량과 채널은 게임 중 메뉴의 고급에서 바꿉니다."))
	body.add_child(UI.row("앱이 맡은 설정", "여기서 바꾸지 않는 것과 그 이유", "", func(): pages.push(managed_page())))
	body.add_child(UI.caption("openMSX가 가진 설정입니다. 모든 게임에 적용되고 다음에도 기억합니다."))
	if gv != null:
		body.add_child(UI.section("상태 보기"))
		body.add_child(UI.row("성능", gv.perf_summary(), "", func(): pages.push(gv.perf_page())))
		body.add_child(UI.row("슬롯 보기", "어느 슬롯에 무엇이 있는지", "", func(): pages.push(gv.slots_page())))
		body.add_child(UI.row("진단 기록", "코어가 남긴 기록 보기, logs 폴더에 저장", "", func(): gv.show_diagnostics("진단 기록")))

func row(d: Dictionary) -> Button:
	var title := title_of(d) + (" •" if is_changed(d) else "")
	var sub: String = d.get("note", d.name)
	if d.type == "boolean":
		var on := is_on(d.value)
		return UI.row(title, sub, "", func(): change(d, "off" if on else "on"), UI.toggle(on))
	var value := value_text(d)
	return UI.row(title, sub, value if value.length() <= 16 else value.left(15) + "…", func(): pages.push(setting_page(d)))

# 플레이 자동 기록 is chosen, but openMSX has no history to write down
static func replay_idle() -> bool:
	return is_on(str(store().get("auto_save_replay", "off"))) and not JogShuttle.enabled()

# named as the key that leads here
func group_page(id: String) -> Dictionary:
	return {"title": SIGNS[id][1] if SIGNS.has(id) else group_name(id), "build": func(body: VBoxContainer):
		if id == "replay" and replay_idle():
			body.add_child(UI.reason("되감기(조그 셔틀)가 꺼져 있어 플레이 자동 기록이 저장되지 않습니다.", [["되감기 켜기", func():
				if gv != null and gv.jog != null:
					gv.set_jog(true)
				else:
					Omni.settings["jog"] = true
					Omni.save_settings()
					pages.refresh()
				pages.result("되감기를 켰습니다")]]))
		for d in all():
			if not hidden(d) and group_of(d) == id:
				body.add_child(row(d)), "related": []}

# one row per sound chip in the machine and its extensions
func chips_page() -> Dictionary:
	return {"title": group_name(CHIPS), "build": func(body: VBoxContainer):
		var by := {}
		for d in all():
			var c := chip_part(d.name)
			if not c.is_empty():
				if not by.has(c[0]):
					by[c[0]] = {"muted": 0, "changed": false, "volume": ""}
				if c[1] == "volume":
					by[c[0]].volume = value_text(d)
				if c[1].ends_with("_mute") and is_on(d.value):
					by[c[0]].muted += 1
				by[c[0]].changed = by[c[0]].changed or is_changed(d)
		if by.is_empty():
			body.add_child(UI.caption("이 기종에는 소리 칩이 없습니다."))
		for id in by:
			var c: Dictionary = by[id]
			body.add_child(UI.row(chip_name(id) + (" •" if c.changed else ""),
				"끈 채널 %d개" % c.muted if c.muted > 0 else id, "음량 " + c.volume, func(): pages.push(chip_page(id))))
		body.add_child(UI.caption("지금 켜져 있는 기종과 확장의 소리 칩입니다. 같은 칩이 있는 다른 게임에도 적용됩니다.")),
		"related": [["확장", func(): pages.push(gv.machine_page())]]}

func chip_page(id: String) -> Dictionary:
	return {"title": chip_name(id), "build": func(body: VBoxContainer):
		var channels := []
		for d in all():
			var c := chip_part(d.name)
			if c.is_empty() or c[0] != id:
				continue
			if c[1].ends_with("_mute"):
				var on := not is_on(d.value)
				channels.append(UI.chip(c[1].trim_prefix("ch").trim_suffix("_mute"), on, func(): change(d, "on" if on else "off")))
			else:
				body.add_child(UI.section("음량" if c[1] == "volume" else "좌우 위치 (−100 왼쪽, 0 가운데, 100 오른쪽)"))
				number(body, d)
		if not channels.is_empty():
			body.add_child(UI.section("채널 (밝은 것이 들리는 채널)"))
			body.add_child(UI.chips(channels)), "related": []}

func setting_page(d: Dictionary) -> Dictionary:
	return {"title": title_of(d), "build": func(body: VBoxContainer):
		var note: String = d.get("note", "")
		if note != "":
			body.add_child(UI.label(note, 15, UI.FG2))
		var needs: Array = d.get("needs", [])
		if not needs.is_empty():
			var other := find(needs[0])
			if not other.is_empty() and not same(other, other.value, needs[1]):
				body.add_child(UI.reason(needs[2], [[needs[3], func(): change(other, needs[1])]]))
		match d.type:
			"enumeration": choices(body, d)
			"integer", "float": number(body, d)
			_: text(body, d)
		if is_changed(d):
			body.add_child(UI.chips([UI.chip("기본값으로 (%s)" % value_text(d, d.default), false, func(): change(d, d.default))]))
		if d.get("reset", false):
			body.add_child(UI.caption("리셋해야 적용됩니다."))
		# openMSX's own words, for those who know them or have no note
		body.add_child(UI.section("openMSX 설명 (%s)" % d.name))
		body.add_child(UI.caption(str(d.get("help", "")).strip_edges())), "related": []}

func choices(body: VBoxContainer, d: Dictionary) -> void:
	var values: Array = d.get("values", [])
	if values.size() <= 6:
		body.add_child(UI.chips(values.map(func(v): return UI.chip(value_text(d, v), v == d.value, func(): change(d, v)))))
		return
	for v in values:
		body.add_child(UI.row(value_text(d, v), "" if value_text(d, v) == v else v, "지금" if v == d.value else "", func(): change(d, v)))

# A slider for the thumb, keys for single steps (also the gamepad's way),
# and a field where the range is too wide for either.
func number(body: VBoxContainer, d: Dictionary) -> void:
	var lo: float = d.get("min", 0.0)
	var hi: float = d.get("max", 100.0)
	var whole: bool = d.type == "integer"
	var wide := hi - lo > 5000.0
	var step := 1.0 if whole else 0.01
	if not whole:
		step = 0.1 if hi - lo > 20.0 else 0.01
	var big := 10.0 * step
	if hi - lo > 100.0:
		big = maxf(big, 10.0)
	if wide:
		big = pow(10.0, floorf(log(hi - lo) / log(10.0)) - 1.0)
		step = maxf(step, big / 10.0)
	var now := UI.label(value_text(d), 26, UI.FG)
	now.autowrap_mode = TextServer.AUTOWRAP_OFF
	now.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(now)
	var before := [d.value]
	var bar := UI.slider(lo, hi, step, float(d.value))
	bar.exp_edit = wide and lo > 0.0
	var wanted := func(v: float) -> String: return str(int(roundf(v))) if whole else str(snappedf(v, 0.0001))
	var set_to := func(v: float, settled: bool):
		var wrong := put(d, wanted.call(clampf(v, lo, hi)))
		now.text = value_text(d)
		if not settled:
			return
		show_picture(d)
		pages.refresh()
		if wrong != "":
			pages.result("바꾸지 못했습니다: " + wrong)
		elif before[0] != d.value:
			var old: String = before[0]
			pages.result("%s: %s" % [title_of(d), value_text(d)], [["되돌리기", func(): change(d, old)]])
	# while the thumb moves: at most one change to the core per screen frame
	bar.value_changed.connect(func(v): set_to.call(v, false))
	bar.drag_started.connect(func(): before[0] = d.value)
	bar.drag_ended.connect(func(_c): set_to.call(bar.value, true))
	body.add_child(bar)
	var jump := func(by: float):
		before[0] = d.value
		bar.set_value_no_signal(clampf(float(d.value) + by, lo, hi))
		set_to.call(float(d.value) + by, true)
	var keys := HBoxContainer.new()
	keys.add_theme_constant_override("separation", 8)
	for by in [-big, -step, step, big]:
		var k := UI.button(("+" if by > 0 else "−") + step_text(absf(by)), func(): jump.call(by))
		k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		keys.add_child(k)
	body.add_child(keys)
	if d.has("presets"):
		body.add_child(UI.chips(d.presets.map(func(p): return UI.chip(p[1], same(d, d.value, p[0]), func(): change(d, p[0])))))
	if wide:
		text(body, d)

static func step_text(by: float) -> String:
	if by >= 1e6:
		return str(by / 1e6).trim_suffix(".0") + "M"
	return str(by).trim_suffix(".0") if by < 1e3 else str(by / 1e3).trim_suffix(".0") + "k"

func text(body: VBoxContainer, d: Dictionary) -> void:
	var edit := LineEdit.new()
	edit.text = d.value
	edit.custom_minimum_size = Vector2(0, 52)
	if d.type in ["integer", "float"]:
		edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	body.add_child(edit)
	edit.text_submitted.connect(func(_t): change(d, edit.text.strip_edges()))
	body.add_child(UI.primary("저장", func(): change(d, edit.text.strip_edges())))

func managed_page() -> Dictionary:
	return {"title": "앱이 맡은 설정", "build": func(body: VBoxContainer):
		body.add_child(UI.caption("바꿔도 이 앱에서는 효과가 없거나, 다른 메뉴가 맡고 있는 openMSX 설정입니다."))
		var by := {}
		for name in data.managed:
			var why: String = data.managed[name]
			by[why] = by.get(why, []) + [name]
		for why in by:
			body.add_child(UI.section(why))
			body.add_child(UI.label(", ".join(by[why]), 14, UI.FG2)), "related": []}

# --- for scripts/mk_settings_data.py ----------------------------------------

# openMSX's own data of every setting but the chips', without ours
func dump() -> Array:
	var mine := data
	data = {"groups": [], "settings": {}, "managed": {}, "chips": {}}
	var out := all().filter(func(d): return chip_part(d.name).is_empty())
	data = mine
	return out
