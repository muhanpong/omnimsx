extends Node
# OMNIMSX_TOUR=sysrom: the first start of a phone with nothing on it, up to a
# real machine. The folder is linked, the archive of system ROMs is opened
# from the library's first page and again from 시스템 ROM. A stand-in takes the
# place of the Android plugin. The ROMs are made up, for a made-up machine;
# OMNIMSX_SYSROM_ZIP=<a real set> opens that one too. Starts from an empty
# user folder. Prints "sysrom ok/FAIL: ..." lines.

class Phone extends RefCounted:
	var linked := false
	var makes := true
	var refuse := false
	var picked := 0
	var give: Array = []    # what the picker hands out next
	var inbox := PackedStringArray()
	func hasFolder() -> bool: return linked
	func folderPath() -> String: return "Documents/OmniMSX"
	func canMakeFolder() -> bool: return makes
	func requestFolder() -> void:
		linked = not refuse
		Omni._on_folder_result(linked)
	func pickFiles() -> void:
		picked += 1
		inbox = PackedStringArray(give)
		Omni.take_received()
	func received() -> PackedStringArray:
		var out := inbox
		inbox = PackedStringArray()
		return out
	func syncDown(_to: String) -> bool: return true
	func syncUp(_from: String) -> bool: return true
	func syncUpFolder(_from: String, _rel: String) -> bool: return true
	func moveVideos(_from: String) -> bool: return true
	func deleteInFolder(_rel: String) -> bool: return true

const LINK := "폴더 만들고 연결"
const OPEN := "시스템 ROM 압축 파일 열기"

var root: Control
var dir := ""
var phone := Phone.new()

func check(what: String, ok: bool, more: Variant = "") -> void:
	print("sysrom %s: %s %s" % ["ok" if ok else "FAIL", what, more])

func wait(n := 4) -> void:
	for i in n:
		await get_tree().process_frame

func snap(name: String) -> void:
	await wait()
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])

func button(text: String) -> Button:
	for b in root.launcher.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and not b.is_queued_for_deletion() and b.text == text:
			return b
	return null

func press(text: String) -> void:
	var b := button(text)
	if b == null:
		check("a button " + text, false)
		return
	b.pressed.emit()

func fake_rom(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(16384)
	b.fill(n)
	return b

func sha1(b: PackedByteArray) -> String:
	var c := HashingContext.new()
	c.start(HashingContext.HASH_SHA1)
	c.update(b)
	return c.finish().hex_encode()

func zip(path: String, files: Dictionary) -> void:
	var z := ZIPPacker.new()
	z.open(path)
	for n in files:
		z.start_file(n)
		z.write_file(files[n])
		z.close_file()
	z.close()

# opens the files by the button; true when the app kept drawing meanwhile
func open_by(text: String, files: Array) -> Dictionary:
	phone.give = files
	var got := []
	Omni.files_received.connect(func(r): got.append(r), CONNECT_ONE_SHOT)
	var t0 := Time.get_ticks_msec()
	press(text)
	var said: String = root.launcher.notice.text
	var frames := 0
	while got.is_empty() and Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
		frames += 1
	await wait()
	print("sysrom took %d ms, %d frames: %s" % [Time.get_ticks_msec() - t0, frames, root.launcher.notice.text])
	check("says that it is at work", said.contains("정리하는 중"), said)
	return got[0] if not got.is_empty() else {}

func run(main: Control, shot_dir: String) -> void:
	root = main
	dir = shot_dir
	DirAccess.make_dir_recursive_absolute(dir)
	var pages: PageStack = root.launcher.pages
	var a := fake_rom(1)
	var b := fake_rom(2)
	var c := fake_rom(3)
	Omni.machines.append({"id": "Test_Real", "mf": "Test", "code": "Real", "type": "MSX2", "roms": [["main", [sha1(a)]], ["sub", [sha1(b)]]]})
	check("starts empty", Omni.sysrom_sha1.is_empty() and Omni.library.is_empty())
	Omni.android = phone
	pages.reset(root.launcher.library_page())
	await snap("1-link")
	check("first the folder", button(LINK) != null and button(OPEN) == null)
	pages.push(root.launcher.sysrom_page())
	check("시스템 ROM without a folder leads to it", button(LINK) != null and button("압축 파일이나 ROM 열기") == null)
	pages.back()
	phone.makes = false   # Android 9 and older
	pages.refresh()
	check("an old phone: the user makes it", button("폴더 연결") != null)
	await snap("1b-link-old")
	phone.makes = true
	pages.refresh()
	phone.refuse = true
	press(LINK)
	check("the picker left: says what to press", root.launcher.notice.text.contains("이 폴더 사용") and button(LINK) != null)
	phone.refuse = false
	press(LINK)
	check("linked: that word is gone", not root.launcher.notice.visible)
	while Omni.syncing:
		await wait()
	await snap("2-first")
	check("then the archive", button(OPEN) != null)
	# 나중에: gone for good, the page keeps the way
	press("나중에")
	await wait()
	check("later: no card", button(OPEN) == null)
	Omni.settings.erase("sysroms_later")
	pages.refresh()
	# a game first: the card stays until there are ROMs
	var inbox := Omni.data_dir + "/sysrom-inbox/"
	DirAccess.make_dir_recursive_absolute(inbox)
	var game := inbox + "Some Game.rom"
	DirAccess.copy_absolute("res://content/hello.rom", game)
	await open_by("파일 추가", [game])
	check("card beside a game", Omni.library.size() == 1 and button(OPEN) != null, Omni.library.size())
	await snap("3-with-game")
	var wrong := inbox + "bios.7z"
	FileAccess.open(wrong, FileAccess.WRITE).store_string("7z")
	await open_by(OPEN, [wrong])
	check("says that only zip opens", root.launcher.notice.text.contains("zip만"), root.launcher.notice.text)
	var set_zip := inbox + "bios.zip"
	zip(set_zip, {"machines/test/main.rom": a, "machines/test/sub.rom": b, "machines/test/other.rom": c, "readme.txt": "x".to_utf8_buffer()})
	var r: Dictionary = await open_by(OPEN, [set_zip])
	check("the archive's ROMs", r.get("sysroms") == 3 and r.get("games") == 0, r)
	check("card gone", button(OPEN) == null)
	check("the machine can be used", Omni.ready_machines() == 1 and root.launcher.notice.text.contains("실제 기종 1개"), root.launcher.notice.text)
	check("inbox left empty", DirAccess.get_files_at(inbox).is_empty(), DirAccess.get_files_at(inbox))
	check("picker opened each time", phone.picked == 3, phone.picked)
	await snap("4-done")
	# from the page, which counts anew by itself
	pages.push(root.launcher.sysrom_page())
	var more := inbox + "more.zip"
	var real := OS.get_environment("OMNIMSX_SYSROM_ZIP")
	if real != "":
		DirAccess.copy_absolute(real, more)
	else:
		zip(more, {"main.rom": a, "again.rom": b})
	r = await open_by("압축 파일이나 ROM 열기", [more])
	var shown := pages.body.get_children().filter(func(n): return n is Label and not n.is_queued_for_deletion())
	check("the page counts anew", shown.any(func(l): return l.text == "ROM 파일 %d개, 쓸 수 있는 실제 기종 %d개" % [Omni.sysrom_sha1.size(), Omni.ready_machines()]))
	check("no game made of ROMs", Omni.library.size() == 1, r)
	await snap("5-page")
	Omni.android = null
	print("sysrom done")
	get_tree().quit()
