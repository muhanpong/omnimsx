extends Node
# OMNIMSX_TOUR=link, on an Android emulator only: presses the button that
# links the user's folder and tells what came of it. The system's picker is
# answered from outside by godot/scripts/link-on-emulator.py.

func run(root: Control, _dir: String) -> void:
	for i in 30:
		await get_tree().process_frame
	print("link start: folder ", Omni.has_folder())
	for b in root.launcher.find_children("*", "Button", true, false):
		if b.text.contains("연결") and not b.is_queued_for_deletion():
			b.pressed.emit()
			break
	await Omni.storage_changed
	while Omni.syncing:
		await get_tree().process_frame
	print("link done: folder ", Omni.has_folder(), " at ", Omni.folder_label())
