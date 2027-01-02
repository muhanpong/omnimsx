class_name MenuItems
extends RefCounted
# What the items of data/menu.json do. Where they are is not decided here:
# an item must work on any page of its menu, so it takes nothing for granted
# about what stands around it.
#
# An item is a Dictionary with either
#   "build": func(body, text)   puts what it likes on the page (text: its name)
# or a key, drawn as a row, tile, place or chip:
#   "do": func()                acts
#   "go": func() -> page        opens a page (page:<id> does it by itself)
#   "sub", "value", "now", "icon", "text": func() (text: func(name))
#   "tail": func() -> Control   the end of its row; "main": true = amber tile
# and, for both, "when": func() -> bool (left out = always there) and
# "to": [page or [page, scope], ...], the pages it leads to, for the checks.
# The tables are made anew for each page, also with nothing running (the
# checks): only the functions in them may touch gv, launcher or g.

# Pages whose content is the app's own work (a list, one file, one button):
# the layout has their name and what is related. id: the pages they lead to.
const MADE := {
	"game-machine": [], "add-extension": [], "game-mapper": ["media"], "slot-extension": [], "add-hdd": ["game-machine"],
	"media-slot": ["game-mapper", "slot-extension"], "state": [], "video": [],
	"button": ["buttons"], "button-press": ["button"], "setting": [], "sound-chip": [],
	"crash": [], "hidden": [], "openmsx-folder": ["library"],
	"title-machine": ["sysrom"], "title-extensions": [], "title-mapper": [], "title-media": ["start-slot"], "start-slot": [],
	"rename": [], "split": [], "my-file": ["title-machine", "title-extensions", "sysrom"],
}
# those that are about one thing: a bare "page:<id>" cannot know which
const NEEDS := {"game-mapper": 1, "slot-extension": 1, "media-slot": 1, "state": 1, "video": 1, "button": 1, "setting": 1, "sound-chip": 1,
	"start-slot": 1, "my-file": 1}

var scope := ""          # game, library, title (a game's pages in the launcher)
var pages: PageStack
var gv: GameView
var launcher: Launcher
var g: Dictionary = {}
var adv: Advanced
var settings_now: Dictionary = {}   # of the page being built

static func of_game(game_view: GameView) -> MenuItems:
	var m := MenuItems.new()
	m.scope = "game"
	m.gv = game_view
	m.pages = game_view.pages
	m.adv = Advanced.new(m.pages, game_view)
	return m

static func of_launcher(l: Launcher, title := {}) -> MenuItems:
	var m := MenuItems.new()
	m.scope = "library" if title.is_empty() else "title"
	m.launcher = l
	m.pages = l.pages
	m.g = title
	m.adv = Advanced.new(m.pages)
	return m

func page(id: String, more := {}) -> Dictionary:
	return Menu.page(id, self, more)

func defs(of: String) -> Dictionary:
	var out := shared_defs()
	if of == "game":
		out.merge(game_defs(), true)
	else:
		out.merge(library_defs(), true)
		if of == "title":
			out.merge(title_defs(), true)
	return out

# the words for "when" in the layout
func is_now(w: String) -> bool:
	match w:
		"game": return scope == "game"
		"library": return scope != "game"
		"touch": return gv.touch != null if gv != null else not Desktop.on()
		"computer": return gv.touch == null if gv != null else Desktop.on()
		"wide": return pages.get_viewport_rect().size.x > pages.get_viewport_rect().size.y
		"tall": return not is_now("wide")
		"real-machines": return Omni.ready_machines() > 0
	return true

func tile_height() -> float:
	return gv.tile_height() if gv != null else 76.0

# --- openMSX's settings ---------------------------------------------------------

func fresh() -> void:
	settings_now = {}

func settings() -> Dictionary:
	if settings_now.is_empty():
		for d in adv.all():
			if not Advanced.hidden(d):
				settings_now[d.name] = d
	return settings_now

func setting(id: String) -> Dictionary:
	return settings().get(id.trim_prefix("setting:"), {})

func changed_on(page_id: String) -> int:
	var n := 0
	for x in Menu.entries(Menu.now.pages.get(page_id, {})):
		var id := Menu.id_of(x[0])
		if id.begins_with("setting:"):
			var d := setting(id)
			n += 1 if not d.is_empty() and Advanced.is_changed(d) else 0
		elif id in ["settings.rest", "settings.callbacks"]:
			n += rest(id == "settings.callbacks").filter(Advanced.is_changed).size()
	return n

func refresh() -> void:
	pages.refresh()

func shared_defs() -> Dictionary:
	return {
		"page:keys": {"when": func(): return Desktop.on()},
		"keys.list": {"build": func(body, _t): Desktop.build_keys(body)},
		"page:videos": {"when": func(): return gv == null or gv.recording.possible(), "now": func():
			var n := Recording.list().size()
			return "%d개" % n if n > 0 else ""},
		"page:advanced": {}, "page:managed": {}, "page:set-replay": {},
		"videos.list": {"build": func(body, _t): Recording.build_list(body, pages), "to": ["video"]},
		"orientation": {"build": func(body, t): Omni.build_orientation(body, refresh, t)},
		"advanced.search": {"build": func(body, t): adv.build_search(body, t, settings().values()), "after": func(body): adv.found(body, settings().values()), "to": ["setting"]},
		"advanced.changed": {"build": func(body, t): adv.build_changed(body, t, settings().values())},
		"advanced.replay-idle": {"build": func(body, _t): adv.build_replay_idle(body)},
		"settings.rest": {"build": func(body, _t): rest(false).map(func(d): body.add_child(adv.row(d)))},
		"settings.callbacks": {"build": func(body, _t): rest(true).map(func(d): body.add_child(adv.row(d)))},
		"page:set-other": {"when": func(): return not rest(false).is_empty()},
		"managed.list": {"build": func(body, _t): adv.build_managed(body)},
		"page:menu-layout": {"now": func(): return "내 구성" if Menu.is_own() else "기본"},
		"layout.now": {"build": func(body, _t): MenuLayout.build_now(body, self)},
		"layout.save": {"build": func(body, t): MenuLayout.build_save(body, self, t)},
		"layout.load": {"build": func(body, t): MenuLayout.build_load(body, self, t)},
		"layout.built-in": {"build": func(body, t): MenuLayout.build_built_in(body, self, t)},
	}

# settings of openMSX that no page names: new ones after an update
func rest(callbacks: bool) -> Array:
	var named := {}
	for id in Menu.now.get("hidden", []):
		named[id] = true
	for p in Menu.now.pages.values():
		for x in Menu.entries(p):
			named[Menu.id_of(x[0])] = true
	return settings().values().filter(func(d): return d.name.ends_with("_callback") == callbacks and not named.has("setting:" + d.name) and Advanced.chip_part(d.name).is_empty())

# --- in a game ------------------------------------------------------------------

func game_defs() -> Dictionary:
	var out := {
		"page:game": {}, "page:sound-check": {}, "page:slots": {},
		# the first page: what to do
		"game.resume": {"main": true, "do": func(): gv.set_paused(false)},
		"game.save": {"do": func(): gv.do_save()},
		"game.load": {"do": func(): gv.do_load()},
		# a dot while something waits for a reset (an extension plugged in)
		"game.reset": {"do": func(): gv.do_reset(), "text": func(t): return t + " •" if gv.reset_pending else t},
		# GFX9000 / Video9000 plugged in: one tap goes to the next output
		"game.vdp": {"when": func(): return gv.video_sources().size() > 1, "text": func(_t): return gv.source_label(gv.current_source(), true), "do": func(): gv.next_source()},
		"game.rotate": {"when": func(): return Omni.can_rotate(), "text": func(_t): return "가로로" if gv.size.y > gv.size.x else "세로로", "do": func():
			gv.turn_screen()
			gv.set_paused(false)},
		"game.back5": {"when": func(): return gv.desktop != null, "do": func():
			gv.set_paused(false)
			gv.jump(-5.0)},
		"game.fast": {"when": func(): return gv.desktop != null, "do": func():
			gv.set_paused(false)
			gv.set_fast(true)},
		"game.screenshot": {"when": func(): return gv.desktop != null, "do": func(): gv.screenshot()},
		"game.record": {"when": func(): return gv.recording.possible(), "icon": func(): return "stop" if gv.recording.on else "record",
			"text": func(t): return "끝 " + Recording.clock(gv.recording.seconds()) if gv.recording.on else t, "do": func(): gv.recording.toggle()},
		"game.exit": {"leave": true, "do": func(): gv.exit_game()},
		# media
		"page:media": {"now": func(): return gv.disk_now().trim_prefix("디스크 ") if gv.tile_height() < 70.0 else gv.disk_now()},
		"media.disks": {"build": func(body, t): gv.media.build_disks(body, t)},
		"media.slots": {"build": func(body, _t): gv.media.build_slots(body), "to": ["media-slot", "slot-extension"]},
		"media.no-drive": {"build": func(body, _t): gv.media.build_no_drive(body), "to": ["add-extension", "game-machine"]},
		"media.hdd-machine": {"when": func(): return pages.stack.back().get("slot", ["", "", ""])[2] == "hdd", "go": func(): return page("machine"), "to": ["machine"]},
		"page:add-hdd": {"when": func(): return not gv.media.has_kind("hdd"), "go": func(): return gv.media.add_hdd_page()},
		# saved states
		"page:states": {"now": func():
			var n := SavedStates.of(gv.game.key).size()
			return "%d개" % n if n > 0 else ""},
		"states.new": {"build": func(body, t): SavedStates.build_new(gv, body, t)},
		"states.list": {"build": func(body, _t): SavedStates.build_list(gv, body), "to": ["state"]},
		"page:set-replay": {"now": func(): return "켬" if Advanced.replays() else "끔", "value": func(): return "켬" if Advanced.replays() else "끔",
			"sub": func(): return "되감기가 꺼져 있어 저장되지 않습니다" if Advanced.replay_idle() else "플레이를 리플레이 파일로 자동 저장"},
		# the picture
		"page:screen": {"now": func(): return gv.screen_mode_name()},
		"screen.source": {"build": func(body, t): gv.build_source(body, t)},
		"screen.window": {"build": func(body, t): if gv.desktop != null: gv.desktop.build_window(body, t, refresh_paused)},
		"screen.strip": {"build": func(body, t): if gv.desktop != null: gv.desktop.build_strip(body, t, refresh_paused)},
		"screen.titlebar": {"build": func(body, t): if gv.desktop != null: gv.desktop.build_titlebar(body, t, refresh_paused)},
		"screen.size": {"build": func(body, t): gv.build_picture_size(body, t)},
		"screen.border": {"build": func(body, t): gv.build_border(body, t)},
		"screen.landscape": {"build": func(body, t): gv.build_landscape(body, t)},
		"screen.effect": {"build": func(body, t): gv.build_effect(body, t)},
		"screen.gfx9000": {"when": func(): return gv.video_sources().size() <= 1 and not Omni.extension_by_id("gfx9000").is_empty(), "do": func(): gv.set_extension("gfx9000", true)},
		"screen.vdp": {"when": func(): return gv.video_sources().size() > 1, "now": func(): return "VDP " + gv.source_label(gv.current_source(), true), "go": func(): return page("screen"), "to": ["screen"]},
		# sound
		"page:sound": {"now": func(): return gv.sound_now()},
		"sound.volume": {"build": func(body, t): gv.build_volume(body, adv, t)},
		"sound.mute": {"do": func():
			gv.set_muted(not gv.is_muted())
			refresh(), "tail": func(): return UI.toggle(gv.is_muted()), "now": func(): return "켬" if gv.is_muted() else "끔", "value": func(): return ""},
		"page:sound-device": {"sub": func(): return gv.device_name(AudioServer.output_device)},
		"sound.devices": {"build": func(body, _t): gv.build_devices(body)},
		"sound.check": {"build": func(body, _t): gv.build_sound_check(body)},
		"page:sound-chips": {"now": func():
			var n := settings().values().filter(func(d): return not Advanced.chip_part(d.name).is_empty() and Advanced.is_changed(d)).size()
			return "%d개" % n if n > 0 else ""},
		"chips.list": {"build": func(body, _t): adv.build_chips(body), "to": ["sound-chip"]},
		# buttons
		"page:controls": {"now": func(): return gv.pad_style_name()},
		"controls.pad": {"build": func(body, t): if gv.touch != null: gv.build_touch_pad(body, t)},
		"controls.port": {"build": func(body, t): ButtonPages.port_section(gv, body, t)},
		"page:buttons": {"sub": func(): return "화면 버튼, 게임패드, 키보드" if gv.touch != null else "게임패드, 키보드"},
		"controls.flick": {"build": func(body, t): ButtonPages.flick_section(gv, body, t)},
		"controls.jog": {"build": func(body, t): gv.build_jog(body, t)},
		"controls.gamepad": {"build": func(body, t): gv.build_gamepad(body, t)},
		"controls.gamepad-dead": {"build": func(body, t): gv.build_gamepad_dead(body, t)},
		"controls.gamepad-view": {"build": func(body, t): gv.build_gamepad_view(body, t)},
		"controls.body": {"build": func(body, t): gv.build_portrait_body(body, t)},
		"buttons.who": {"build": func(body, t): ButtonPages.build_who(gv, body, t)},
		"buttons.screen": {"build": func(body, t): ButtonPages.build_screen(gv, body, t), "to": ["button"]},
		"buttons.gamepad": {"build": func(body, t): ButtonPages.build_gamepad(gv, body, t), "to": ["button"]},
		"buttons.keyboard": {"build": func(body, t): ButtonPages.build_keyboard(gv, body, t), "to": ["button"]},
		"page:button-press": {"go": func(): return ButtonPages.press_page(gv)},
		"buttons.reset": {"build": func(body, t): ButtonPages.build_reset(gv, body, t)},
		# the machine
		"page:machine": {"now": func():
			var n := gv.running_extensions().filter(func(id): return id != Omni.EXPANDER).size()
			return "확장 %d개" % n if n > 0 else ""},
		"page:game-machine": {"go": func(): return gv.game_machine_page(), "sub": func(): return gv.machine_now(), "value": func(): return "바꾸기"},
		"machine.extensions": {"build": func(body, _t): gv.build_plugged(body)},
		"page:add-extension": {"go": func(): return gv.add_extension_page()},
		# what the core does
		"page:performance": {"sub": func(): return gv.perf_summary()},
		"performance.now": {"build": func(body, _t): gv.build_perf(body)},
		"performance.sound-thread": {"build": func(body, t): gv.build_sound_thread(body, t)},
		"slots.map": {"build": func(body, _t): gv.build_slotmap(body)},
		"diagnostics": {"do": func(): gv.show_diagnostics("진단 기록")},
	}
	return out

# a window's answer may come when the menu is closed
func refresh_paused() -> void:
	if is_instance_valid(gv) and gv.paused:
		pages.refresh()

# --- in the launcher --------------------------------------------------------------

func library_defs() -> Dictionary:
	var folder := func(): return Omni.has_folder()
	return {
		"library.folder": {"when": func(): return not Omni.has_folder(), "build": func(body, _t): launcher.build_link_folder(body)},
		"page:crash": {"when": func(): return Omni.has_folder() and Omni.last_crash() != "", "go": func(): return launcher.crash_page()},
		"library.reading": {"when": folder, "build": func(body, _t): launcher.build_reading(body)},
		"library.first-steps": {"when": folder, "build": func(body, _t): launcher.build_first_steps(body), "to": ["openmsx-folder"]},
		"library.games": {"when": folder, "build": func(body, _t): launcher.build_library(body), "to": [["title", "title"]]},
		"page:hidden": {"when": func(): return Omni.has_folder() and not Omni.hidden_games.is_empty() and not Omni.library.is_empty(),
			"text": func(t): return "%s %d개" % [t, Omni.hidden_games.size()], "go": func(): return launcher.hidden_page()},
		"library.add": {"when": func(): return Omni.can_pick_files() and Omni.has_folder(), "do": func(): Omni.pick_files()},
		"page:library": {}, "page:defaults": {}, "page:sysrom": {}, "page:my-media": {}, "page:about": {},
		# system ROMs
		"sysrom.open": {"when": folder, "build": func(body, t): launcher.build_sysroms(body, t)},
		"sysrom.folder": {"when": func(): return Omni.has_folder() and Omni.android == null, "sub": func(): return Omni.user_dir + "/share/systemroms", "do": func(): OS.shell_open(Omni.user_dir + "/share/systemroms")},
		"sysrom.again": {"when": folder, "do": func(): launcher.look_again()},
		# what a game starts with until it gets its own
		"defaults.machine": {"go": func(): return launcher.machine_page(launcher.defaults_game()), "to": [["title-machine", "title"]],
			"sub": func(): return Omni.machine_name(Omni.machine_of(Omni.game_record(Omni.DEFAULTS_KEY))), "now": func(): return Omni.machine_name(Omni.machine_of(Omni.game_record(Omni.DEFAULTS_KEY))), "value": func(): return ""},
		"defaults.extensions": {"go": func(): return launcher.extension_page(launcher.defaults_game()), "to": [["title-extensions", "title"]],
			"sub": func(): return Omni.extension_names(Omni.exts_of(Omni.game_record(Omni.DEFAULTS_KEY)))},
		"defaults.summary": {"build": func(body, _t): launcher.build_summary(body, Omni.machine_of(Omni.game_record(Omni.DEFAULTS_KEY)))},
		"defaults.reset": {"when": func():
			var rec := Omni.game_record(Omni.DEFAULTS_KEY)
			return rec.has("machine") or rec.has("exts"), "do": func(): launcher.reset_defaults()},
		"defaults.ui-size": {"build": func(body, t): if launcher.desktop != null: launcher.desktop.build_ui_size(body, refresh, t)},
		# media of one's own
		"my-media.new": {"build": func(body, t): launcher.build_new_media(body, t)},
		"my-media.list": {"build": func(body, t): launcher.build_my_media(body, t), "to": [["my-file", "title"]]},
		# about
		"about.version": {"build": func(body, t): body.add_child(UI.row(t, "버전 %s" % ProjectSettings.get_setting("application/config/version", "0.1.0")))},
		"about.folder": {"sub": func(): return Omni.folder_label() if Omni.android != null else Omni.user_dir, "do": func(): if Omni.android != null: Omni.request_folder() else: OS.shell_open(Omni.user_dir)},
		"page:openmsx-folder": {"when": func(): return Desktop.on(), "sub": func(): return launcher.openmsx_now(), "go": func(): return launcher.openmsx_page()},
		"about.data": {"sub": func(): return Omni.data_dir, "do": func(): OS.shell_open(Omni.data_dir)},
	}

# --- a game's pages in the launcher (g) ------------------------------------------

func title_defs() -> Dictionary:
	return {
		"page:title": {},
		"title.start": {"build": func(body, t): launcher.build_start(body, g, t)},
		"title.beside": {"when": func(): return not Omni.beside(g).is_empty(), "sub": func(): return ", ".join(Omni.beside(g).map(func(rel): return rel.get_file())), "value": func(): return "빼기", "do": func():
			launcher.keep(g, "beside", [])
			refresh()},
		"page:title-machine": {"go": func(): return launcher.machine_page(g), "now": func(): return Omni.machine_name(Omni.machine_for(g)), "value": func(): return "",
			"sub": func(): return Omni.machine_name(Omni.machine_for(g)) + ("" if Omni.game_record(g.key).has("machine") else " · 기본")},
		"page:title-extensions": {"go": func(): return launcher.extension_page(g), "value": func(): return "", "now": func():
			var n: int = Omni.exts_for(g).size()
			return "%d개" % n if n > 0 else "없음",
			"sub": func(): return Omni.extension_names(Omni.exts_of(Omni.game_record(g.key))) + ("" if Omni.game_record(g.key).has("exts") else " · 기본")},
		"page:title-mapper": {"when": func(): return g.kind == "rom" and not g.files.is_empty(), "go": func(): return launcher.mapper_page(g), "sub": func(): return Omni.mapper_name(Omni.game_record(g.key).get("romtype", ""))},
		"page:title-media": {"go": func(): return launcher.game_media_page(g), "sub": func():
			var inserted := Media.remembered(Omni.game_record(g.key))
			return "게임 말고 더 넣은 것 없음" if inserted.is_empty() else ", ".join(inserted.values().map(func(f): return f.get_file()))},
		"title.problems": {"build": func(body, _t): launcher.setup_problems(body, g), "to": ["sysrom", "title-machine", "title-extensions"]},
		"title.summary": {"build": func(body, _t): launcher.build_summary(body, Omni.machine_for(g))},
		"title.sysrom": {"when": func(): return not Omni.machine_ready(Omni.machine_by_id(Omni.machine_for(g))), "now": func(): return "모자람", "go": func(): return page("sysrom"), "to": ["sysrom"]},
		"title.files": {"build": func(body, _t): launcher.build_files(body, g)},
		"page:rename": {"go": func(): return launcher.rename_page(g)},
		"page:split": {"when": func(): return g.files.size() > 1, "go": func(): return launcher.split_page(g)},
		"title.join": {"when": func(): return not Omni.joint_files(g).is_empty(), "sub": func(): return "나눈 파일 %d개를 한 게임으로 되돌립니다: %s" % [Omni.joint_files(g).size(), g.joint], "do": func(): launcher.join_files(g)},
		"title.hide": {"do": func(): launcher.hide_game(g)},
		"title.delete": {"build": func(body, t): launcher.build_delete(body, g, t)},
	}
