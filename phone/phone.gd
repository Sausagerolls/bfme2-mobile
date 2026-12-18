# Phone start-up for OpenBFME. GPL-3.0. Loaded before OpenBFME's own start-up script.
extends Node

const TouchInput := preload("touch_input.gd")
const TouchDock := preload("touch_dock.gd")
const ANDROID_FOLDER := "/storage/emulated/0/Android/data/org.bfmeport.phone/files/game"


static func missing_parts(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	for part in ["bfme2/ini.big", "rotwk/INI.big"]:
		if not FileAccess.file_exists(folder.path_join(part)):
			out.append(part.get_base_dir())
	return out


func _enter_tree() -> void:
	var on_phone := OS.has_feature("android") or OS.has_feature("ios")
	# This is an unofficial build: send OpenBFME's servers no crash reports, update checks or player counts.
	OS.set_environment("OPENBFME_CRASH_UPLOAD", "0")
	OS.set_environment("OPENBFME_NO_UPDATE_CHECK", "1")
	OS.set_environment("OPENBFME_NO_ONLINE_COUNT", "1")
	if on_phone:
		# iOS: the app's Documents folder, which Finder and the Files app can open
		var folder := ANDROID_FOLDER if OS.has_feature("android") else OS.get_user_data_dir().path_join("game")
		var missing := missing_parts(folder)
		print("PHONE game files in ", folder, " missing: ", missing)
		if missing.is_empty():
			OS.set_environment("BFME2_INSTALL", folder.path_join("bfme2"))
			OS.set_environment("ROTWK_INSTALL", folder.path_join("rotwk"))
		else:
			DirAccess.make_dir_recursive_absolute(folder)
			_explain.call_deferred(folder)
	if on_phone or OS.get_cmdline_user_args().has("--touch-test"):
		var touch := TouchInput.new()
		touch.hud_source = _find_hud
		touch.dock = TouchDock.new()
		touch.dock.hud_source = _find_hud
		add_child(touch)
		add_child(touch.dock)


func _find_hud() -> Object:
	var scene := get_tree().current_scene
	if scene == null or not "_hud" in scene:
		return null
	return scene.get("_hud")


func _explain(folder: String) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 128
	var back := ColorRect.new()
	back.color = Color.BLACK
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	var text := Label.new()
	text.set_anchors_preset(Control.PRESET_FULL_RECT)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.text = "Your game files are not on this phone yet.\n\nOn your PC, prepare them from your own copies of The Battle for Middle-earth II and The Rise of the Witch-king, then copy both folders (bfme2 and rotwk) into:\n\n%s\n\nThen start this app again." % (folder if OS.has_feature("android") else "the folder named game in this app's files")
	layer.add_child(back)
	layer.add_child(text)
	add_child(layer)
