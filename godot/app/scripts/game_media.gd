class_name GameMedia
extends RefCounted
# The media of a running game: the 미디어 pages of the menu, putting disks,
# tapes, hard disks and cartridges in and out, making blank ones, and what
# to put back in at the next start.
#
# How openMSX takes them: "diska <file>", "cassetteplayer insert <file>",
# "hda <file>". Disks and tapes change while the machine runs. A hard disk
# only changes with the machine switched off (an SD card does not mind), so
# the app switches it off and on again around it.

const EMPTY := "비어 있음"
const SCC_PLUS := "scc+"   # offered first for a cartridge slot (Arthur 12-30)

# What is in two cartridge slots changes places. An extension is known to
# openMSX by its own commands, a ROM goes back in with the mapper it had.
# Everything comes out before anything goes in.
const TRADE := """proc omni_trade {a b} {
	set out {}
	set in {}
	foreach from [list $a $b] to [list $b $a] {
		set what [lindex [$from] 1]
		if {$what in {empty {}}} continue
		set info [machine_info media $from]
		if {[dict get $info type] eq "extension"} {
			lappend out [list remove_extension [dict get $info devicename]]
			lappend in [list [string map {cart ext} $to] [dict get $info target]]
		} else {
			lappend out [list $from eject]
			set put [list $to insert [dict get $info target] -romtype [dict get $info mappertype]]
			foreach p [dict get $info patches] {lappend put -ips $p}
			lappend in $put
		}
	}
	foreach c [concat $out $in] {{*}$c}
}"""

var gv: GameView
var picking := ""      # the slot a file is being picked for
var plugged := []      # the extensions in the slots, as the game's record knows them


func _init(game_view: GameView) -> void:
	gv = game_view

# --- state ------------------------------------------------------------------

# slots of the running machine, menu order
func slots() -> Array:
	var r := gv.cmd("machine_info media")
	var there: PackedStringArray = r.result.split(" ", false) if r.ok else PackedStringArray()
	return Media.SLOTS.filter(func(s): return s[0] in there)

func has_slot(id: String) -> bool:
	return slots().any(func(s): return s[0] == id)

# what is in a slot: its path or "" (openMSX answers with a Tcl list:
# "diska:", the file, flags such as "empty", "readonly", the tape's "play")
func path_in(id: String) -> String:
	if Media.slot(id)[2] == "rom":
		# not the slot's own answer: a ROM put in again (another mapper) is
		# "Game.rom (1)" there
		var c := gv.cmd("set i [machine_info media %s]; expr {[dict exists $i target] ? [dict get $i target] : {}}" % id)
		return c.result if c.ok and c.result != "empty" else ""
	var r := gv.cmd("lindex [%s] 1" % id)
	return "" if not r.ok or r.result == "empty" else Media.origin(r.result)

func flags(id: String) -> PackedStringArray:
	var r := gv.cmd("lindex [%s] 2" % id)
	return r.result.split(" ", false) if r.ok else PackedStringArray()

func name_in(id: String) -> String:
	var path := path_in(id)
	if path == "":
		return EMPTY
	# the empty 100 MB image openMSX makes itself when none is given
	if Media.slot(id)[2] == "hdd" and path.contains("/persistent/"):
		return "기본 하드디스크"
	if not Omni.extension_by_id(path).is_empty() or path == Omni.EXPANDER:
		return Omni.extension_name(path)
	return path.get_file()

# openMSX write-protects a hard disk that changed since the loaded state was
# saved: going on writing would mix two different contents
func hdd_locked() -> String:
	for s in slots():
		if s[2] == "hdd" and "readonly" in flags(s[0]) and gv.cmd("file writable [lindex [%s] 1]" % s[0]).result == "1":
			return s[0]
	return ""

# --- at the start -----------------------------------------------------------

# Puts in what belongs to the game; returns what did not work, for a toast
func start() -> String:
	var g := gv.game
	var failed := []
	gv.cmd(TRADE)
	for rel in Omni.beside(g):
		var path := Media.from_record(rel)
		var free := slots().filter(func(s): return s[2] == "rom" and path_in(s[0]) == "")
		if free.is_empty() or not put(free[0][0], path).ok:
			failed.append(path.get_file())
	arrange()   # first: moving a drive's cartridge empties the drive
	var media := Media.remembered(Omni.game_record(g.key))
	if g.kind == "hdd" and not g.files.is_empty():
		media["hda"] = g.files[0]   # no content of the core's: attached here
	else:
		media.erase(Media.OWN_SLOT.get(g.kind, ""))
	for s in Media.SLOTS:
		if media.has(s[0]):
			var r := put(s[0], media[s[0]], false)
			if not r.ok:
				failed.append(s[1])
	plugged = extensions_in()
	return "" if failed.is_empty() else "넣지 못했습니다: %s (이 기종에 넣을 곳이 없음)" % ", ".join(failed)

# --- putting in and taking out ----------------------------------------------

# the bare command; autorun: a tape types its own loading command in BASIC
func put(id: String, path: String, autorun := true) -> Dictionary:
	var kind: String = Media.slot(id)[2]
	path = Media.live(path)
	if path == "":
		return {"ok": false, "result": "디스크 사본을 만들지 못했습니다. 저장 공간을 확인해 주세요"}
	match kind:
		"hdd":
			var hot := "hotswappable" in flags(id)
			if not hot:
				gv.cmd("set power off")
			var r := gv.cmd("%s insert %s" % [id, Media.tcl(path)])
			if not hot:
				gv.cmd("set power on")
				gv.reset_pending = false
			return r
		"tape":
			var before: String = gv.cmd("set autoruncassettes").result
			gv.cmd("set autoruncassettes " + ("on" if autorun else "off"))
			var r := gv.cmd("cassetteplayer insert " + Media.tcl(path))
			gv.cmd("set autoruncassettes " + before)
			return r
	var mapper := gv.chosen_mapper(path) if kind == "rom" else ""
	var r := gv.cmd("%s insert %s%s" % [id, Media.tcl(path), " -romtype " + mapper if mapper != "" else ""])
	if r.ok and kind == "rom":
		gv.cmd("reset")
	return r

# from the menu: put a file in, keep it for the next start, back to the game
func insert(id: String, path: String) -> void:
	var s := Media.slot(id)
	if s[2] == "hdd" and hdd_locked() == id:
		# the protection stays on the drive, whatever goes in: only a new
		# start of the game lifts it
		if path == path_in(id) or Media.OWN_SLOT.get(gv.game.kind, "") != id:
			Media.remember(gv.game, id, path)
			gv.restart()
		else:
			fail("지금은 읽기만 되는 하드디스크입니다. 게임을 나갔다 다시 켠 뒤 바꿔 주세요")
		return
	if s[2] == "disk" and path != path_in(id):
		gv.disks.look()
		if gv.disks.busy:   # in the middle of a save, or right after it
			gv.disks.wait_for(id, path)
			if gv.paused:
				gv.set_paused(false)
			return
	var own := path.begins_with(Media.my_dir() + "/")
	var r := put(id, path, not own)
	if not r.ok:
		fail("넣지 못했습니다: " + str(r.result))
		return
	if s[2] == "rom":
		keep_carts()
	else:
		keep(id, path)
	var text := "넣었습니다: %s → %s" % [path.get_file(), s[1]]
	if s[2] == "hdd" and not "hotswappable" in flags(id):
		text += " · 기계를 껐다 켰습니다"
	gv.show_toast(text)
	if s[2] == "disk":
		gv.disks.refresh()
	if gv.paused:
		gv.set_paused(false)

# --- changing places --------------------------------------------------------
# Two cartridges, or the disks of two drives, change places (Arthur 12-25):
# dragged by the row's grip, or from the row's hold keys (SlotDrag). A slot
# may be empty: then the other one moves.

# the slots this one's content can change places with
func partners(id: String, there: Array) -> Array:
	var kind: String = Media.slot(id)[2]
	if not kind in ["rom", "disk"] or path_in(id) == Omni.EXPANDER:
		return []
	return there.filter(func(s): return s[0] != id and s[2] == kind and path_in(s[0]) != Omni.EXPANDER)

func swap(a: String, b: String) -> void:
	if gv.jog != null:
		gv.jog.take_over()   # in a replay openMSX would not listen
	if Media.slot(a)[2] == "disk":
		swap_disks(a, b)
		return
	var moved := path_in(b) == ""
	change_carts(func(): return trade(a, b), func():
		return "%s로 옮겼습니다" % Media.slot(b)[1] if moved else "%s와 %s를 맞바꿨습니다" % [Media.slot(a)[1], letter(b)])

# Does something to the cartridges and resets; the result line can undo it.
# work answers like cmd(), done says what it did.
func change_carts(work: Callable, done: Callable) -> void:
	var before := Omni.game_record(gv.game.key)
	var undo: String = gv.game.key + "_undo"
	if not gv.cmd("savestate " + undo).ok or not gv.has_state(undo):
		fail("되돌릴 상태를 저장하지 못해 바꾸지 않았습니다. 저장 공간을 확인해 주세요.")
		return
	gv.undo_until = 0   # what the menu offered to go back to is written over
	var r: Dictionary = work.call()
	if not r.ok:
		# one of them may be out already
		var back := gv.cmd("loadstate " + undo)
		gv.pages.refresh()
		var why := str(r.result)
		if why.contains("slot"):
			why = "이 확장은 그 슬롯에 들어가지 않습니다"
		fail("바꾸지 못했습니다: " + why + ("" if back.ok else " · 원래대로 되돌리지도 못했습니다: " + str(back.result)))
		return
	gv.cmd("reset")
	gv.reset_pending = false
	keep_carts()
	gv.pages.refresh()
	gv.pages.result("%s · 리셋했습니다" % done.call(), [
		["되돌리기", func():
			var u := gv.cmd("loadstate " + undo)
			if u.ok:
				keep_carts()
				var rec := Omni.game_record(gv.game.key)
				for what in ["exts", "media"]:   # an extension's drives too
					if before.has(what):
						rec[what] = before[what]
					else:
						rec.erase(what)
				Omni.save_game_record(gv.game.key, rec)
			gv.pages.refresh()
			gv.pages.result("바꾸기 전으로 되돌렸습니다" if u.ok else str(u.result), [["계속하기", func(): gv.set_paused(false)]])],
		["계속하기", func(): gv.set_paused(false)]])

# --- extensions in a slot -----------------------------------------------------
# An extension goes into the slot it was asked for, whatever was there comes
# out. The same one may be in several slots (Arthur 12-30: SCC+ in A and B);
# openMSX then calls the second "scc+ (1)", the app goes by the slot.

func plug(id: String, ext: String) -> void:
	if gv.jog != null:
		gv.jog.take_over()
	if not gv.paused:   # asked for from the row under the picture
		gv.set_paused(true)
	gv.pages.reset(gv.root_page())
	gv.pages.push(page())
	var own_out := gv.own_cart() != "" and path_in(id) == gv.own_cart()
	change_carts(func(): return plug_in(id, ext), func():
		return "%s → %s%s" % [Omni.extension_name(ext), Media.slot(id)[1], " · 이 게임의 카트리지를 뺐습니다" if own_out else ""])

func plug_in(id: String, ext: String) -> Dictionary:
	var source := gv.current_source()
	if path_in(id) != "":
		var out := gv.cmd(id + " eject")
		if not out.ok:
			return out
	var r := gv.cmd("%s %s" % [id.replace("cart", "ext"), Media.tcl(ext)])
	if r.ok:
		Advanced.apply(gv.core)
		gv.show_source(source)
	return r

# held, a cartridge slot offers these
func plug_items(id: String) -> Array:
	var what := path_in(id)
	if what == Omni.EXPANDER:
		return []
	return [
		["꺼내기", func():
			open_slot(id)
			eject(id)] if what == SCC_PLUS else ["SCC+", func(): plug(id, SCC_PLUS)],
		["다른 확장", func(): gv.pages.push(plug_page(id))]]

# the one key for all slots (the row under the picture): SCC+ into which?
# Not in the place of the game itself, that is for the pages.
func scc_items() -> Array:
	return slots().filter(func(s): return s[2] == "rom" and not path_in(s[0]) in [SCC_PLUS, Omni.EXPANDER] and (path_in(s[0]) == "" or path_in(s[0]) != gv.own_cart())) \
		.slice(0, 3).map(func(s): return ["%s에 SCC+" % letter(s[0]), func(): plug(s[0], SCC_PLUS)])

func plug_page(id: String) -> Dictionary:
	return {"title": "%s에 확장" % Media.slot(id)[1], "build": func(body): build_plug(body, id), "related": []}

func build_plug(body: VBoxContainer, id: String) -> void:
	body.add_child(UI.caption("누르면 이 슬롯에 끼우고 리셋합니다. 들어 있던 것은 빠집니다. 다른 슬롯에 있는 확장도 하나 더 끼울 수 있습니다."))
	var now := path_in(id)
	var fits := func(e: Dictionary): return int(e.get("slot", 0)) == 1 and e.id != Omni.EXPANDER and Omni.extension_ready(e)
	var quick := [SCC_PLUS]
	for ext in Omni.frequent_extensions():
		if ext != SCC_PLUS and fits.call(Omni.extension_by_id(ext)):
			quick.append(ext)
	body.add_child(UI.chips(quick.map(func(ext): return UI.chip(Omni.extension_name(ext), ext == now, func(): plug(id, ext)))))
	body.add_child(UI.section("카트리지 확장"))
	AzIndex.fill(body, Omni.extensions.filter(fits), func(e): return e.get("name", e.code), func(e):
		return UI.row(e.get("name", e.code), "%s · %s" % [e.mf, e.type], "지금" if e.id == now else "", func(): plug(id, e.id)))

# "카트리지 A", for openMSX's name of an extension
func slot_of(instance: String) -> String:
	for s in slots():
		if s[2] == "rom" and gv.cmd("set i [machine_info media %s]; expr {[dict exists $i devicename] ? [dict get $i devicename] : {}}" % s[0]).result == instance:
			return s[1]
	return "슬롯 밖"

func extensions_in() -> Array:
	return slots().filter(func(s): return s[2] == "rom").map(func(s): return path_in(s[0])) \
		.filter(func(w): return w != Omni.EXPANDER and not Omni.extension_by_id(w).is_empty())

# what went into the slots and came out since the last time, into the record
func keep_extensions(rec: Dictionary) -> void:
	var now := extensions_in()
	var gone := plugged.duplicate()
	var added := []
	for ext in now:
		if ext in gone:
			gone.erase(ext)
		else:
			added.append(ext)
	plugged = now
	if gone.is_empty() and added.is_empty():
		return
	var exts: Array = Omni.exts_of(rec)
	for ext in gone:
		exts.erase(ext)
		if Omni.is_hdd_extension(ext):
			Media.forget_hard_disks(rec)
	exts.append_array(added)
	rec["exts"] = exts

static func letter(id: String) -> String:
	return Media.slot(id)[1].right(1)

# the bare exchange, what hangs on the cartridges included: the media of
# their drives, the chips' settings and the chosen VDP output
func trade(a: String, b: String) -> Dictionary:
	var drives := {}
	for s in slots():
		if s[2] != "rom":
			drives[s[0]] = path_in(s[0])
	var source := gv.current_source()
	var r := gv.cmd("omni_trade %s %s" % [a, b])
	if not r.ok:
		return r
	for id in drives:
		if drives[id] != "" and has_slot(id) and path_in(id) != drives[id]:
			var p := put(id, drives[id], false)
			if not p.ok:
				return p
	Advanced.apply(gv.core)
	gv.show_source(source)
	return r

# Where the game's cartridge ("game"), the ROMs beside it (their files) and
# the extensions are: {name: slot}. The second of two alike is "name#2".
func places() -> Dictionary:
	var out := {}
	var own := gv.own_cart()
	for s in slots():
		if s[2] != "rom":
			continue
		var what := path_in(s[0])
		if what != "" and what == own:
			out["game"] = s[0]
		elif Omni.kind_of(what) == "rom":
			out[Media.to_record(what)] = s[0]
		elif what != Omni.EXPANDER and not Omni.extension_by_id(what).is_empty():
			var name := what
			var n := 2
			while out.has(name):
				name = "%s#%d" % [what, n]
				n += 1
			out[name] = s[0]
	return out

# the name without the number of its double
static func plain(what: String) -> String:
	var ext := what.get_slice("#", 0)
	return what if Omni.extension_by_id(ext).is_empty() else ext

# For the next start of this game, under the file it was started with. With
# the game's own cartridge out it is another game that is played: not kept.
func keep_carts() -> void:
	var where := places()
	if gv.own_cart() != "" and not where.has("game"):
		return
	var rec := Omni.game_record(gv.game.key)
	keep_extensions(rec)
	Omni.save_game_record(gv.game.key, rec)
	keep_places(where)

func keep_places(where: Dictionary) -> void:
	var rec := Omni.game_record(gv.game.key)
	rec["beside"] = where.keys().filter(func(w): return Omni.kind_of(w) == "rom")
	if where.is_empty():
		rec.erase("slots")
	else:
		rec["slots"] = where
	Omni.save_game_record(gv.game.key, rec)

# At the start openMSX fills the slots in its own order, extensions first:
# back to where the player had them. What is no longer there is passed over.
func arrange() -> void:
	var wanted: Dictionary = Omni.game_record(gv.game.key).get("slots", {})
	var changed := false
	var meant := {}   # slot -> what
	for what in wanted:
		meant[wanted[what]] = plain(what)
	for to: String in meant:
		var what: String = meant[to]
		var now := {}
		var there := places()
		for w in there:
			now[there[w]] = plain(w)
		# where it is; of two alike, the one that is not in a right place
		var from := now.keys().filter(func(s): return now[s] == what and meant.get(s) != what)
		if now.get(to) != what and not from.is_empty() and has_slot(to) and path_in(to) != Omni.EXPANDER:
			var r := trade(from[0], to)
			if not r.ok:
				gv.core.note("slots: %s to %s: %s" % [what, to, r.result])
				keep_places({})
				gv.restart.call_deferred()   # a cartridge may be missing now
				return
			changed = true
	if changed:
		gv.cmd("reset")

func swap_disks(a: String, b: String) -> void:
	gv.disks.look()
	if gv.disks.busy:   # goes on when the drive is done, as any disk does
		gv.disks.wait_for(DiskChange.BOTH, path_in(b) if path_in(b) != "" else path_in(a))
		if gv.paused:
			gv.set_paused(false)
		return
	var r := trade_disks()
	gv.pages.refresh()
	if r.ok:
		gv.pages.result("디스크 드라이브 A와 B의 디스크를 맞바꿨습니다", [["되돌리기", func(): swap_disks(a, b)], ["계속하기", func(): gv.set_paused(false)]])
	else:
		fail("바꾸지 못했습니다: " + str(r.result))

func trade_disks() -> Dictionary:
	var was := {"diska": path_in("diska"), "diskb": path_in("diskb")}
	var r := exchange_disks(was.diskb, was.diska)
	if not r.ok:
		exchange_disks(was.diska, was.diskb)
	elif gv.game.kind != "disk":
		# (a disk game starts with its own disk in A, whatever was there last)
		Media.remember(gv.game, "diska", was.diskb)
		Media.remember(gv.game, "diskb", was.diska)
	gv.disks.refresh()
	return r

func exchange_disks(in_a: String, in_b: String) -> Dictionary:
	gv.cmd("diska eject")
	gv.cmd("diskb eject")
	for d in [["diska", in_a], ["diskb", in_b]]:
		if d[1] != "":
			var r := put(d[0], d[1])
			if not r.ok:
				return r
	return {"ok": true, "result": ""}

# for the next start, and in drive A for changing back to it
func keep(id: String, path: String) -> void:
	Media.remember(gv.game, id, path)
	if id == "diska":
		Media.remember_own_disk(gv.game, path)

# A disk written since the loaded state (or the moment the jog shuttle went
# back to) is write-protected by openMSX; putting it in again lifts that
# (its contents stay the newer ones)
func free_disks() -> void:
	for id in ["diska", "diskb"]:
		if not has_slot(id):
			continue
		var path := path_in(id)
		if path != "" and "readonly" in flags(id) and gv.cmd("file writable " + Media.tcl(Media.live(path))).result == "1":
			gv.cmd(id + " eject")
			put(id, path)

func fail(text: String) -> void:
	if gv.paused:
		gv.pages.result(text)
	else:
		gv.show_toast(text)

func eject(id: String) -> void:
	var s := Media.slot(id)
	var r := gv.cmd(id + " eject")
	if not r.ok:
		fail("꺼내지 못했습니다: " + str(r.result))
		return
	if s[2] == "rom":
		gv.cmd("reset")
		keep_carts()
	Media.remember(gv.game, id, "")
	gv.disks.refresh()
	gv.pages.back()
	gv.pages.result(s[1] + "을(를) 비웠습니다")

func create(id: String, template: String) -> void:
	var path := Media.create_blank(template, gv.game.title)
	if path == "":
		fail("만들지 못했습니다. 저장 공간을 확인해 주세요.")
		return
	Omni.sync_up_pending = Omni.android != null
	insert(id, path)

# --- pages ------------------------------------------------------------------

func page() -> Dictionary:
	return {"title": "미디어", "build": build,
		"related": [["기계", func(): gv.pages.push(gv.machine_page())]]}

func open_slot(id: String) -> void:
	gv.pages.push(slot_page(Media.slot(id)))

func build(body: VBoxContainer) -> void:
	var there := slots()
	# the other disks of the inserted disk's set: one tap to swap
	gv.disks.refresh()
	if gv.disks.choice():
		body.add_child(UI.section("디스크 바꾸기 (드라이브 A)"))
		body.add_child(UI.chips(gv.disks.disks.map(func(d): return UI.chip(gv.disks.name_of(d.path), d.path == gv.disks.now, func(): insert("diska", d.path)))))
	var can_swap := false
	for s in there:
		var name := name_in(s[0])
		var sub: String = "넣거나 바꾸기" if name != EMPTY else {"disk": "넣기, 빈 디스크 만들기", "tape": "넣기, 새 테이프에 녹음"}.get(s[2], "넣기")
		if s[2] == "rom":
			if name == EMPTY:
				sub = "비어 있음 · 넣으면 리셋됩니다"
			else:
				var c := gv.cart_in(s[0])
				if c.is_empty():
					sub = "확장"
				else:
					sub = ("이 게임 · " if c.path == gv.own_cart() else "") + "매퍼 " + c.mapper
		elif s[2] == "tape" and name != EMPTY:
			sub = tape_text()
		var row := UI.row(s[1] + ": " + name, sub, "", func(): open_slot(s[0]))
		body.add_child(row)
		var others := partners(s[0], there)
		if not others.is_empty():
			can_swap = can_swap or name != EMPTY
			SlotDrag.attach(row, s[0], name if name != EMPTY else "", swap)
		Hold.attach(row, func(): return hold_items(s))
	if can_swap:
		body.add_child(UI.caption("왼쪽 점 손잡이를 끌어 다른 슬롯에 놓으면 서로 바뀝니다. 카트리지를 바꾸면 리셋됩니다."))
	if there.any(func(s): return s[2] == "rom" and path_in(s[0]) != Omni.EXPANDER):
		body.add_child(UI.caption("카트리지 슬롯을 %s SCC+ 같은 확장을 바로 끼웁니다." % ("오른쪽 버튼으로 누르거나 길게 누르면" if Omni.android == null and not DisplayServer.is_touchscreen_available() else "길게 누르면")))
	if not there.any(func(s): return s[2] == "disk"):
		body.add_child(UI.reason("이 기종엔 디스크 드라이브가 없습니다.", [
			["디스크 드라이브 확장 끼우기", func(): gv.pages.push(gv.add_extension_page("fdd"))],
			["디스크 있는 기종으로 다시 켜기", func(): gv.pages.push(gv.game_machine_page("fdc"))]]))
	if not there.any(func(s): return s[2] == "hdd"):
		body.add_child(UI.row("하드디스크: 없음", "카트리지를 끼우고 연결하기", "", func(): gv.pages.push(add_hdd_page())))
	if Omni.android == null:
		body.add_child(UI.caption("디스크, 테이프, 하드디스크 파일을 게임 창에 끌어다 놓아도 바로 넣습니다."))

# hold a slot's row: an extension, the next disk, a blank one, out
func hold_items(s: Array) -> Array:
	var id: String = s[0]
	var items := plug_items(id) if s[2] == "rom" else []
	if path_in(id) != "":
		for o in partners(id, slots()).slice(0, 3):
			items.append(["%s와 맞바꾸기" % letter(o[0]) if path_in(o[0]) != "" else "%s로 옮기기" % letter(o[0]), func(): swap(id, o[0])])
	if s[2] == "rom":
		return items
	if s[2] == "disk":
		var now := path_in(id)
		for d in Media.changing_disks(gv.game, now):
			if d.path != now and items.size() < 3:
				items.append([gv.disks.name_of(d.path), func(): insert(id, d.path)])
		items.append(["빈 디스크", func(): create(id, "d720")])
	elif s[2] == "tape":
		if path_in(id) != "":
			items.append(["되감기", rewind])
		items.append(["새 테이프", record])
	if path_in(id) != "" and s[2] != "hdd":
		items.append(["꺼내기", func():
			open_slot(id)
			eject(id)])
	return items

func slot_page(s: Array) -> Dictionary:
	return {"title": s[1], "build": func(body): build_slot(body, s),
		"related": func(): return [["미디어", func(): gv.pages.back()],
			["확장", func(): gv.pages.push(gv.machine_page())] if s[2] == "hdd" else null]}

func build_slot(body: VBoxContainer, s: Array) -> void:
	var id: String = s[0]
	var kind: String = s[2]
	var now := path_in(id)
	body.add_child(UI.caption("지금: " + name_in(id) + (" · 읽기만 됨" if now != "" and "readonly" in flags(id) else "")))
	match kind:
		"rom":
			body.add_child(UI.caption("카트리지를 넣거나 빼면 기계를 리셋합니다."))
			var c := gv.cart_in(id)
			if not c.is_empty():
				var row := UI.row("매퍼", Omni.mapper_name(c.mapper) + ("" if gv.chosen_mapper(c.path) != "" else " · 자동"), "바꾸기", func(): gv.pages.push(gv.mapper_page(id)))
				body.add_child(row)
				# hold: the common mappers right beside the row (Tauri 0.12)
				Hold.attach(row, func():
					var items := [["자동", func(): gv.set_mapper(id, "")]]
					for m in ["ASCII8", "ASCII16", "Konami", "KonamiSCC"]:
						items.append([m, func(): gv.set_mapper(id, m)])
					return items)
			if now != Omni.EXPANDER:
				body.add_child(UI.section("확장 끼우기"))
				body.add_child(UI.chips([
					UI.chip("SCC+", now == SCC_PLUS, func():
						if now != SCC_PLUS:
							plug(id, SCC_PLUS)),
					UI.chip("다른 확장", false, func(): gv.pages.push(plug_page(id)))]))
		"tape":
			build_tape(body, now)
		"hdd":
			build_hdd_notes(body, id, now)
	if kind in ["disk", "hdd"] and now != "":
		build_versions(body, id, now)
	if now != "" and (kind != "hdd" or "hotswappable" in flags(id)):
		body.add_child(UI.row("꺼내기", "", "", func(): eject(id)))
	build_files(body, kind, now, func(path): insert(id, path), func(template): create(id, template), id)

# what a loaded state replaced on this disk
func build_versions(body: VBoxContainer, id: String, now: String) -> void:
	var path := Media.live(now)
	if StateMedia.too_large(path):
		body.add_child(UI.caption("%dMB보다 큰 하드디스크라 저장 상태에 내용이 담기지 않습니다. 무엇을 끼웠는지만 기억합니다." % (StateMedia.LIMIT >> 20)))
		return
	var list := StateMedia.versions(path)
	if list.is_empty():
		return
	body.add_child(UI.section("상태를 불러오기 전 내용"))
	for v in list:
		body.add_child(UI.row(SavedStates.when(int(v.time)), "이 디스크를 그때 내용으로 바꾸기", "", func(): put_version(id, now, v.entry)))

func put_version(id: String, path: String, entry: Dictionary) -> void:
	gv.disks.look()
	if Media.slot(id)[2] == "disk" and gv.disks.busy:
		fail("디스크를 쓰는 중입니다. 게임이 다 쓴 뒤에 바꿔 주세요")
		return
	StateMedia.flush(gv)
	var was := StateMedia.put_back(Media.live(path), entry)
	if was.is_empty():
		fail("이미 그 내용이거나, 내용을 읽지 못했습니다")
		return
	var r := put(id, path, false)
	gv.pages.refresh()
	gv.pages.result("내용을 바꿨습니다" if r.ok else str(r.result), [["되돌리기", func(): put_version(id, path, was)], ["계속하기", func(): gv.set_paused(false)]])

# blank ones, a file from outside, the user's own, the library
func build_files(body: VBoxContainer, kind: String, now: String, choose: Callable, make: Callable, slot_id: String) -> void:
	var blanks := Media.BLANKS.filter(func(b): return b[2] == kind)
	if not blanks.is_empty():
		body.add_child(UI.section("새로 만들어 넣기 (포맷된 빈 것)"))
		body.add_child(UI.chips(blanks.map(func(b): return UI.chip(b[1], false, func(): make.call(b[0])))))
	if Omni.can_pick_files():
		body.add_child(UI.row("다른 파일 고르기", "고른 파일은 라이브러리에 넣고 바로 끼웁니다", "", func():
			picking = slot_id
			Omni.pick_files()))
	var own: Array = gv.game.files.filter(func(f): return Omni.kind_of(f) == kind)
	for group in [["이 게임", own], ["내 미디어", Media.mine(kind)], ["라이브러리", Media.library_files(kind).filter(func(f): return not f in own)]]:
		if group[1].is_empty():
			continue
		body.add_child(UI.section(group[0]))
		AzIndex.fill(body, group[1], func(f): return f.get_file(), func(f):
			return UI.row(f.get_file(), Media.size_text(f), "지금" if f == now else "넣기", func(): choose.call(f)))

# --- tape -------------------------------------------------------------------

static func clock(s: float) -> String:
	return "%d:%02d" % [int(s) / 60, int(s) % 60]

func tape_text() -> String:
	var pos := clock(gv.cmd("cassetteplayer getpos").result.to_float())
	if "record" in flags("cassetteplayer"):
		return "녹음 중 · " + pos
	return "%s / %s" % [pos, clock(gv.cmd("cassetteplayer getlength").result.to_float())]

func build_tape(body: VBoxContainer, now: String) -> void:
	if now != "" and "record" in flags("cassetteplayer"):
		body.add_child(UI.caption("위치 " + tape_text()))
		body.add_child(UI.caption("MSX에서 저장하면(CSAVE나 게임의 저장) 이 테이프에 녹음됩니다. 다 됐으면 녹음을 끝내 주세요."))
		body.add_child(UI.primary("녹음 끝내고 되감기", rewind))
		return
	if now != "":
		body.add_child(UI.caption("위치 " + tape_text()))
		body.add_child(UI.row("처음으로 되감기", "", "", rewind))
	body.add_child(UI.row("새 테이프에 녹음", "게임이나 BASIC에서 테이프로 저장할 때", "", record))

func rewind() -> void:
	var was_recording := "record" in flags("cassetteplayer")
	var path := path_in("cassetteplayer")
	var r := gv.cmd("cassetteplayer rewind")
	if was_recording and not FileAccess.file_exists(path):
		# openMSX removes a tape nothing was saved on
		Media.remember(gv.game, "cassetteplayer", "")
		tell("녹음된 것이 없어 테이프를 뺐습니다")
		return
	if was_recording:
		Media.remember(gv.game, "cassetteplayer", path)
		Omni.sync_up_pending = Omni.android != null
	tell(("녹음을 끝냈습니다: " + path.get_file() if was_recording else "처음으로 되감았습니다") if r.ok else str(r.result))

func record() -> void:
	var path := Media.new_path(gv.game.title, "tape")
	var r := gv.cmd("cassetteplayer new " + Media.tcl(path))
	if not r.ok:
		fail("테이프를 만들지 못했습니다: " + str(r.result))
		return
	Media.remember(gv.game, "cassetteplayer", path)
	gv.show_toast("새 테이프를 넣었습니다. MSX에서 저장하면 녹음됩니다", 4.0)
	if gv.paused:
		gv.set_paused(false)

func tell(text: String) -> void:
	if gv.paused:
		gv.pages.refresh()
		gv.pages.result(text)
	else:
		gv.show_toast(text)

# --- hard disk --------------------------------------------------------------

func build_hdd_notes(body: VBoxContainer, id: String, now: String) -> void:
	if hdd_locked() == id:
		body.add_child(UI.reason("불러온 저장 상태보다 하드디스크 내용이 새것이라, 내용이 섞이지 않게 읽기만 됩니다.", [
			["게임을 처음부터 다시 켜기", func(): insert(id, now)]]))
	if now.contains("/persistent/"):
		body.add_child(UI.caption("확장이 만든 100MB 하드디스크입니다. 포맷되어 있지 않고 이 확장을 쓰는 모든 게임이 함께 씁니다. 아래에서 새로 만들면 바로 쓸 수 있습니다."))
	if "hotswappable" in flags(id):
		body.add_child(UI.caption("SD 카드라서 켜진 채로 바꿀 수 있습니다."))
	else:
		body.add_child(UI.caption("하드디스크를 바꾸면 기계를 껐다 켭니다. 필요하면 먼저 상태를 저장해 주세요. MSX에서는 보통 A: 드라이브가 됩니다."))

# no hard disk yet: pick or make one, the cartridge goes in with it
func add_hdd_page() -> Dictionary:
	return {"title": "하드디스크", "build": build_add_hdd,
		"related": [["확장", func(): gv.pages.push(gv.machine_page())]]}

func build_add_hdd(body: VBoxContainer) -> void:
	var id := Omni.hdd_extension()
	if id == "":
		body.add_child(UI.reason("하드디스크를 연결할 카트리지의 ROM이 없습니다. Sunrise IDE ROM(Nextor-2.1.1.SunriseIDE.ROM 또는 ide250.dat)을 추가해 주세요.",
			[["파일 고르기", func(): Omni.pick_files()]] if Omni.can_pick_files() else []))
		return
	var machine: String = gv.cmd("machine_info config_name").result
	if machine.begins_with("C-BIOS"):
		body.add_child(UI.reason("C-BIOS는 카트리지만 켭니다. 하드디스크에는 실제 기종이 필요합니다.", [
			["기종 바꾸기", func(): gv.pages.push(gv.game_machine_page("mapper"))]]))
		return
	if not Omni.machine_has(machine, ["mapper"]) and not gv.running_extensions().any(func(e): return e.begins_with("ram")):
		body.add_child(UI.reason("이 기종은 메모리가 적어 하드디스크를 읽지 못합니다 (메모리 매퍼 128KB 필요).", [
			["메모리 512KB 끼우기", func():
				gv.set_extension("ram512k", true)],
			["메모리 넉넉한 기종으로 다시 켜기", func(): gv.pages.push(gv.game_machine_page("mapper"))]]))
		return
	body.add_child(UI.caption("고르면 %s 카트리지를 끼우고 기계를 껐다 켭니다. 필요하면 먼저 상태를 저장해 주세요." % Omni.extension_name(id)))
	build_files(body, "hdd", "", attach, func(template):
		var path := Media.create_blank(template, gv.game.title)
		if path == "":
			fail("만들지 못했습니다. 저장 공간을 확인해 주세요.")
			return
		Omni.sync_up_pending = Omni.android != null
		attach(path), "hda")

# the cartridge (kept with the game, like one chosen in 확장), then the disk
func attach(path: String) -> void:
	if not has_slot("hda"):
		var ext := Omni.hdd_extension()
		if ext == "" or not gv.set_extension(ext, true):
			return   # the page says why (no free slot)
	insert("hda", path)

# --- files from outside -----------------------------------------------------

# picked in the menu, opened with the app or dropped: into the slot asked
# for, else into the first slot of the file's kind
func received(result: Dictionary) -> void:
	var slot_id := picking
	picking = ""
	var files: Array = result.get("paths", [])
	if slot_id != "":
		var kind: String = Media.slot(slot_id)[2]
		var fits := files.filter(func(f): return Omni.kind_of(f) == kind)
		if fits.is_empty():
			fail("고른 파일 중에 %s 파일이 없습니다" % Media.KIND_NAMES[kind])
		elif kind == "hdd":
			attach(fits[0])
		else:
			insert(slot_id, fits[0])
		return
	for f in files:
		var kind := Omni.kind_of(f)
		if kind == "rom":
			continue
		var own: String = Media.OWN_SLOT[kind]
		if not gv.paused:
			gv.set_paused(true)
		gv.pages.reset(gv.root_page())
		gv.pages.push(page())
		gv.pages.result("받았습니다: " + f.get_file(), [["지금 넣기", func():
			if kind == "hdd":
				attach(f)
			elif has_slot(own):
				insert(own, f)
			else:
				gv.pages.result("이 기종엔 넣을 곳이 없습니다")]])
		return
	gv.show_toast(Omni.describe_received(result))

func dropped(paths: PackedStringArray) -> void:
	var r := Omni.receive(paths)
	picking = ""
	for f in r.paths:
		var kind := Omni.kind_of(f)
		if kind == "hdd":
			received(r)   # restarts the machine: asks first
			return
		if kind != "rom":
			var own: String = Media.OWN_SLOT[kind]
			if has_slot(own):
				insert(own, f)
			else:
				gv.show_toast("이 기종엔 디스크 드라이브가 없습니다" if kind == "disk" else "이 기종엔 테이프 단자가 없습니다")
			return
	gv.show_toast("카트리지는 런처에서 새 게임으로 시작하세요" if not r.paths.is_empty() else Omni.describe_received(r))
