class_name Recording
extends RefCounted
# 녹화: the game's own picture and sound into an MP4 (extension/src/recorder.h).
# The video runs on the MSX's clock: no menu, no buttons, and nothing while
# the menu is open or the game stands still. Files are <game>_<date>.mp4 in
# the user folder's videos/. On Android they are made in the app's copy of
# the folder and moved over when done (Omni.move_videos).

const DIR := "videos"
const LEAST_SPACE := 300 << 20   # bytes free to begin
const LOW_SPACE := 100 << 20     # and to go on
const WAIT := 8000               # ms for the encoder to close the file

var gv: GameView
var on := false
var path := ""
var button: Button      # on a phone: how long it has been, and the way to end it
var key: Button         # the same upright, in the console body
var since_look := 0.0

func _init(game_view: GameView) -> void:
	gv = game_view

static func dir() -> String:
	return Omni.user_dir + "/" + DIR

func possible() -> bool:
	return gv.core != null and gv.core.can_record()

func start() -> bool:
	if on or not gv.running or not possible():
		return false
	DirAccess.make_dir_recursive_absolute(dir())
	for f in DirAccess.get_files_at(dir()):
		if f.ends_with(".mp4.part"):
			DirAccess.remove_absolute(dir() + "/" + f)   # cut off by a crash: no player opens it
	if space_left() < LEAST_SPACE:
		tell("저장 공간이 모자라 녹화할 수 없습니다")
		return false
	var t := Time.get_datetime_dict_from_system()
	path = "%s/%s_%04d%02d%02d-%02d%02d%02d.mp4" % [dir(), gv.game.key, t.year, t.month, t.day, t.hour, t.minute, t.second]
	var ok: bool = gv.core.start_recording(path + ".part")
	var why := ""
	if ok and Omni.android != null:
		why = Omni.android.startRecording(library(), path + ".part", gv.core.get_fps(), roundi(gv.core.get_sample_rate()))
		if why != "":
			gv.core.fail_recording(why)
			gv.core.stop_recording(100)
			ok = false
	if not ok:
		gv.core.note("recording: cannot start: " + why)
		DirAccess.remove_absolute(path + ".part")
		tell("녹화를 시작하지 못했습니다 (기계 › 진단 기록)")
		return false
	on = true
	since_look = 0.0
	update()
	return true

# the extension's file as the system's loader names it
static func library() -> String:
	return "omnimsx_host.android.template_release.arm64"

# Closes the file; the game waits for it, a moment. {ok, seconds, name}
func stop() -> Dictionary:
	if not on:
		return {"ok": false}
	on = false
	var r: Dictionary = gv.core.stop_recording(WAIT)
	gv.core.note("recording: %s" % r)
	if r.ok:
		r.ok = DirAccess.rename_absolute(path + ".part", path) == OK
	elif r.error == "no pictures":
		DirAccess.remove_absolute(path + ".part")
	r["name"] = path.get_file()
	update()
	if r.ok:
		Omni.move_videos()
	return r

# ended by the player or by itself; what became of it is said where they look
func finish(why := "") -> void:
	var r := stop()
	var text := ""
	if r.ok:
		text = why + "녹화를 저장했습니다 · " + clock(r.seconds)
	elif r.get("error", "") == "no pictures":
		text = "녹화한 장면이 없습니다"
	else:
		text = "녹화를 저장하지 못했습니다 (기계 › 진단 기록)"
	if gv.paused:
		gv.pages.refresh()
		gv.pages.result(text, [
			["보기", func(): Recording.open(r.name)],
			["공유", func(): Recording.open(r.name, true)] if Omni.android != null else null,
			["녹화 영상", func(): gv.pages.push(list_page(gv.pages))]] if r.ok else [])
	else:
		gv.say(text + (" · 메뉴 › 녹화 영상" if r.ok else ""), 4.0)

func toggle() -> void:
	if on:
		finish()
	elif start():
		gv.set_paused(false)
		gv.say("녹화를 시작했습니다" + (" · Shift+F10으로 끝내기" if gv.desktop != null else ""), 2.0)

func tell(text: String) -> void:
	if gv.paused:
		gv.pages.result(text)
	else:
		gv.say(text, 4.0)

func seconds() -> float:
	return gv.core.get_recording().seconds if on else 0.0

static func clock(s: float) -> String:
	var t := int(s)
	return "%d:%02d" % [t / 60, t % 60] if t < 3600 else "%d:%02d:%02d" % [t / 3600, t / 60 % 60, t % 60]

static func space_left() -> int:
	var d := DirAccess.open(dir())
	return d.get_space_left() if d != null else 0

# while the game plays
func tick(delta: float) -> void:
	if not on:
		return
	since_look += delta
	if since_look < 0.25:
		return
	since_look = 0.0
	if not gv.core.get_recording().on:
		finish()   # the encoder gave up
	elif space_left() < LOW_SPACE:
		finish("저장 공간이 모자라 ")
	else:
		update()

# --- on a phone: a key of its own while it records -------------------------------
# Upright it stands in the console body's row of keys (빠른 메뉴, 키보드,
# 디스크), sideways in the top right corner beside the rotate key: never by the
# thumb, where a press meant for B or the pad would end the video.

const GAP := 8.0

func build_button() -> void:
	button = gv.corner_button("stop")
	look(button)
	gv.add_child(button)
	gv.move_child(button, gv.menu_button.get_index())
	place()
	update()

# how long it has been, in amber like everything that is on
func look(b: Button) -> void:
	b.add_theme_constant_override("icon_max_width", 18)
	b.add_theme_constant_override("h_separation", 6)
	b.add_theme_font_size_override("font_size", 14)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
		b.add_theme_color_override(c, UI.ACCENT)
	b.custom_minimum_size = Vector2(86, UI.HIT)   # as wide for 0:01 as for 59:59
	b.pressed.connect(finish)

# the console body's key
func attach(b: Button) -> void:
	key = b
	look(b)
	b.size_flags_horizontal = Control.SIZE_FILL
	update()

# the first place that is clear of the other keys and the pad, and of the
# picture if there is one
func place() -> void:
	if button == null:
		return
	button.text = clock(0.0) if button.text == "" else button.text
	button.size = Vector2.ZERO   # as small as its text allows
	var s := button.get_combined_minimum_size()
	var right := gv.size.x - 16.0
	var spots := [Vector2(right - s.x, 16)]
	if gv.rotate_button != null:
		spots = [Vector2(right - UI.HIT - GAP - s.x, 16), Vector2(right - s.x, 16 + UI.HIT + GAP)]
	for with_picture in [true, false]:
		for at: Vector2 in spots:
			if clear(Rect2(at, s), with_picture):
				button.position = at
				return
	button.position = spots[0]

func settle() -> void:
	place()
	update()

func clear(r: Rect2, with_picture: bool) -> bool:
	if with_picture and gv.bezel.visible and r.intersects(gv.bezel.get_rect()):
		return false
	return gv.touch == null or not gv.touch_shown() or not gv.touch.reaches(r)

func update() -> void:
	var there: bool = on and not gv.paused and not gv.strip_on()   # the row under the picture has its own
	if button != null:
		button.visible = there and not gv.is_portrait()
	if key != null and key.visible != there:
		key.visible = there
		gv.console.fit_toggles()
	if on:
		for b in [button, key]:
			if b != null:
				b.text = clock(seconds())

# the one on the screen now, or null
func shown() -> Button:
	for b in [button, key]:
		if b != null and b.is_visible_in_tree():
			return b
	return null

func covers(p: Vector2) -> bool:
	return button != null and button.is_visible_in_tree() and button.get_global_rect().grow(4).has_point(p)

# --- the videos --------------------------------------------------------------------

# [{name, time, size, here}], newest first; here: a file of the mirror or of
# a computer's folder, else in the phone's folder
static func list() -> Array:
	var out := []
	for f in DirAccess.get_files_at(dir()):
		if f.ends_with(".mp4"):
			var full := dir() + "/" + f
			var file := FileAccess.open(full, FileAccess.READ)
			out.append({"name": f, "time": int(FileAccess.get_modified_time(full)), "size": file.get_length() if file != null else 0, "here": true})
	if Omni.android != null:
		for line: String in Omni.android.videos():
			var name := line.get_slice("|", 0) + "|" + line.get_slice("|", 1) + "|"
			var known := out.filter(func(v): return v.name == line.trim_prefix(name))
			if known.is_empty():
				out.append({"name": line.trim_prefix(name), "time": int(line.get_slice("|", 0)), "size": int(line.get_slice("|", 1)), "here": false})
	out.sort_custom(func(a, b): return a.time > b.time if a.time != b.time else a.name > b.name)
	return out

# the game a video is of, by the record key its name begins with
static func title_of(name: String) -> String:
	var key := name.get_basename()
	var at := key.rfind("_")
	if at > 0:
		key = key.left(at)
	for g in Omni.library:
		if g.key == key:
			return g.title
	return "시험 카트리지" if key == "hello" else key

static func open(name: String, share := false) -> void:
	if Omni.android != null:
		Omni.android.openVideo(name, share)
	else:
		OS.shell_open(dir() + "/" + name)

static func remove(name: String) -> void:
	DirAccess.remove_absolute(dir() + "/" + name)
	if Omni.android != null:
		Omni.android.deleteInFolder(DIR + "/" + name)

static func size_text(bytes: int) -> String:
	return "%.1f GB" % (bytes / 1e9) if bytes >= 1e9 else ("%.1f MB" % (bytes / 1e6) if bytes < 1e7 else "%d MB" % int(bytes / 1e6))

static func list_page(pages: PageStack) -> Dictionary:
	return {"title": "녹화 영상", "build": func(body: VBoxContainer):
		var videos := list()
		if videos.is_empty():
			body.add_child(UI.label("아직 녹화한 영상이 없습니다.", 18))
		for v in videos:
			var moving: bool = v.here and Omni.android != null
			var row := UI.row(title_of(v.name), SavedStates.when(v.time) + " · " + size_text(v.size) + (" · 폴더로 옮기는 중" if moving else ""), "", func(): pages.push(video_page(pages, v)))
			row.disabled = moving
			body.add_child(row)
		body.add_child(UI.caption("게임 중 메뉴의 \"녹화\"%s로 시작하고 끝냅니다. 게임 화면과 소리만 담기고 버튼과 메뉴는 들어가지 않습니다. 메뉴를 열거나 일시정지한 동안은 건너뜁니다. 음소거하면 소리 없이 녹화됩니다.%s" % (["나 Shift+F10으", " 빨리감기한 부분은 보통 빠르기로 담깁니다."] if Desktop.on() else ["", ""])))
		body.add_child(UI.row("저장하는 곳", (Omni.folder_label() + "/" + DIR), "", (func(): OS.shell_open(dir())) if Omni.android == null else Callable())),
		"related": []}

static func video_page(pages: PageStack, v: Dictionary) -> Dictionary:
	return {"title": title_of(v.name), "build": func(body: VBoxContainer):
		body.add_child(UI.caption("%s · %s\n%s" % [SavedStates.when(v.time), size_text(v.size), v.name]))
		body.add_child(UI.primary("보기", func(): open(v.name)))
		if Omni.android != null:
			body.add_child(UI.row("공유", "다른 앱으로 보내기", "", func(): open(v.name, true)))
		else:
			body.add_child(UI.row("폴더 열기", dir(), "", func(): OS.shell_open(dir())))
		body.add_child(UI.confirm_row("지우기", "이 영상만 지웁니다", func():
			remove(v.name)
			pages.back()
			pages.result("지웠습니다"))),
		"related": []}
