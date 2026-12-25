@tool
extends EditorPlugin
# Puts the OmniMSX Android plugin (godot/android/plugin, built into
# bin/omnimsx-android-release.aar) into Android exports. Needs the Gradle
# build (Android preset: gradle_build/use_gradle_build).

var export_plugin: AndroidExport

func _enter_tree() -> void:
	export_plugin = AndroidExport.new()
	add_export_plugin(export_plugin)

func _exit_tree() -> void:
	remove_export_plugin(export_plugin)
	export_plugin = null

class AndroidExport extends EditorExportPlugin:
	func _get_name() -> String:
		return "OmniMSXAndroid"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(["omnimsx_android/bin/omnimsx-android-release.aar"])

	# "Open with" and share: game files, system ROMs, zips. Godot's activity
	# merges only attributes from libraries, so the filters come from here;
	# the plugin takes the files (OmniPlugin.received()).
	func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		return """
			<intent-filter>
				<action android:name="android.intent.action.VIEW" />
				<category android:name="android.intent.category.DEFAULT" />
				<category android:name="android.intent.category.BROWSABLE" />
				<data android:scheme="content" />
				<data android:scheme="file" />
				<data android:mimeType="application/octet-stream" />
				<data android:mimeType="application/zip" />
				<data android:mimeType="application/x-msx-rom" />
			</intent-filter>
			<intent-filter>
				<action android:name="android.intent.action.SEND" />
				<action android:name="android.intent.action.SEND_MULTIPLE" />
				<category android:name="android.intent.category.DEFAULT" />
				<data android:mimeType="application/octet-stream" />
				<data android:mimeType="application/zip" />
				<data android:mimeType="application/x-msx-rom" />
			</intent-filter>
"""
