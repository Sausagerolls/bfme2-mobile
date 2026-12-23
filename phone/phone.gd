# Phone start-up for OpenBFME. GPL-3.0. Loaded before OpenBFME's own start-up script.
extends Node

const TouchInput := preload("touch_input.gd")
const TouchDock := preload("touch_dock.gd")
const LeftOff := preload("left_off.gd")
const CloudSaves := preload("cloud_saves.gd")
const BOX_BUTTON_MM := 8.0
const ANDROID_FOLDER := "/storage/emulated/0/Android/data/org.bfmeport.phone/files/game"


static func missing_parts(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	for part in ["bfme2/ini.big", "rotwk/INI.big"]:
		if not FileAccess.file_exists(folder.path_join(part)):
			out.append(part.get_base_dir())
	return out


## The game files the converter put inside the app itself, or "".
static func packed_games() -> String:
	if not OS.has_feature("template"):
		return ""
	var inside := OS.get_executable_path().get_base_dir()
	var folder := inside.path_join("game") if OS.has_feature("ios") else inside.get_base_dir().path_join("Resources/game")
	return folder if missing_parts(folder).is_empty() else ""


static func _use(folder: String) -> void:
	OS.set_environment("BFME2_INSTALL", folder.path_join("bfme2"))
	OS.set_environment("ROTWK_INSTALL", folder.path_join("rotwk"))
	# an app for AltStore has no room for the videos: the player may copy them to the app's own files
	for videos in [folder.path_join("videos"), OS.get_user_data_dir().path_join("videos")]:
		if DirAccess.dir_exists_absolute(videos):
			OS.set_environment("BFME_VIDEOS", videos)


var _touch: Node = null
var _left_off: Node = null
var _cloud: Node = null


func _enter_tree() -> void:
	var on_phone := OS.has_feature("android") or OS.has_feature("ios")
	# This is an unofficial build: send OpenBFME's servers no crash reports, update checks or player counts.
	OS.set_environment("OPENBFME_CRASH_UPLOAD", "0")
	OS.set_environment("OPENBFME_NO_UPDATE_CHECK", "1")
	OS.set_environment("OPENBFME_NO_ONLINE_COUNT", "1")
	if on_phone or OS.get_cmdline_user_args().has("--touch-test"):
		first_settings(OS.get_user_data_dir().path_join("openbfme-display.cfg"), on_phone)
	var packed := packed_games()
	if packed != "" and not on_phone:
		_use(packed)
	if on_phone:
		# OpenBFME keeps a start-up cache under $HOME/.cache, which a phone app may not write; without this it is recomputed every start
		OS.set_environment("XDG_CACHE_HOME", OS.get_cache_dir())
		# the app's own storage: Documents on iOS, and where `bfmeport install` puts them on Android
		var folder := OS.get_user_data_dir().path_join("game")
		if OS.has_feature("android") and not missing_parts(folder).is_empty():
			folder = ANDROID_FOLDER
		if packed != "":
			folder = packed
		var missing := missing_parts(folder)
		if not OS.get_cmdline_user_args().is_empty():   # OpenBFME would take this for a test and not keep profiles
			push_error("PHONE unexpected start options: %s" % OS.get_cmdline_user_args())
		print("PHONE game files in ", folder, " missing: ", missing)
		if missing.is_empty():
			_use(folder)
		else:
			DirAccess.make_dir_recursive_absolute(folder)
			_explain.call_deferred(folder)
	if on_phone or OS.get_cmdline_user_args().has("--touch-test"):
		var touch := TouchInput.new()
		touch.hud_source = _find_hud
		touch.menu_source = _find_menu
		touch.store_source = _find_powers
		touch.foreign_source = _find_foreign
		touch.locate = _locate
		touch.dock = TouchDock.new()
		touch.dock.hud_source = _find_hud
		_touch = touch
		add_child(touch)
		add_child(touch.dock)
		get_tree().node_added.connect(_watch_boxes)
	if on_phone:
		_left_off = LeftOff.new()
		add_child(_left_off)
	if OS.has_feature("ios"):
		_cloud = CloudSaves.new()
		add_child(_cloud)
		if _left_off != null:
			_left_off.cloud = _cloud
		_no_crash_notice.call_deferred()


## Phones close apps without warning, so OpenBFME would report a crash at almost every start. Its log still says so.
func _no_crash_notice() -> void:
	var release := get_node_or_null("/root/Release")
	if release != null:
		release.previous_crash_log = ""


## iOS has no way to end an app, so Godot goes on running after Exit Game, with nothing on the screen.
func _process(_delta: float) -> void:
	if OS.has_feature("ios"):
		var asked: Variant = get_tree().current_scene.get("shell_requests") if get_tree().current_scene != null else null
		if asked is Array and not asked.is_empty() and asked[-1][0] == "ExitGame":
			OS.kill(OS.get_process_id())


func _watch_boxes(node: Node) -> void:
	if node is AcceptDialog:
		node.about_to_popup.connect(_enlarge.bind(node), CONNECT_DEFERRED)


## Message boxes: large enough to read and press, and still on the screen.
func _enlarge(box: AcceptDialog) -> void:
	var view := get_viewport().get_visible_rect().size
	var room := view * 0.94 / Vector2(box.size)
	var z := minf(BOX_BUTTON_MM * _touch.menu.mm / maxf(box.get_ok_button().size.y, 1.0), minf(room.x, room.y))
	if z > 1.0 and box.content_scale_factor == 1.0:
		var large := Vector2(box.size) * z
		box.content_scale_factor = z
		box.min_size = Vector2i.ZERO
		box.size = Vector2i(large)
		box.position = Vector2i((view - large) * 0.5)


## OpenBFME's menu player while a menu has the input.
func _find_menu() -> Object:
	var scene := get_tree().current_scene
	if scene == null or not "_shell" in scene:
		return null
	var shell: Variant = scene.get("_shell")
	return shell if is_instance_valid(shell) and shell.is_booted() and shell.modal_menu() else null


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _touch != null:
		_touch.back()
	elif what == NOTIFICATION_APPLICATION_PAUSED and _left_off != null:
		_left_off.keep()
		if _cloud != null:
			_cloud.soon()                         # send saves made since the last look, while iOS still lets the app run
		if _find_hud() != null and _find_menu() == null and _touch != null:
			_touch.back()                         # a call or another app: the battle waits at the pause menu


	elif what == NOTIFICATION_APPLICATION_RESUMED:
		if _cloud != null:
			_cloud.soon()                         # saves made on the other device meanwhile
		await get_tree().create_timer(3.0).timeout
		print("PHONE back in the app; sound last mixed %d ms ago, master muted %s" % [AudioServer.get_time_since_last_mix() * 1000.0, AudioServer.is_bus_mute(0)])


## Start on OpenBFME's low graphics preset: smaller textures, fewer effects. The player can change it in Options.
## iPhones and iPads start at 30 frames a second: an even 30 looks smoother than an uneven 40 to 60, and keeps them cooler.
static func first_settings(file: String, whole_screen: bool) -> void:
	if FileAccess.file_exists(file):
		return
	var c := ConfigFile.new()
	var start := {"window_mode": "borderless" if whole_screen else "windowed", "preset": "low", "probe": "low", "render_scale": 0.7, "scaler": "bilinear",
		"max_fps": 30 if OS.has_feature("ios") else 60}
	for k in start:
		c.set_value("display", k, start[k])
	c.save(file)


func _find_hud() -> Object:
	var scene := get_tree().current_scene
	if scene == null or not "_hud" in scene:
		return null
	return scene.get("_hud")


## Another player's unit or building under a point, when some of ours are selected and nothing waits for a target.
func _find_foreign(at: Vector2) -> Dictionary:
	var hud: Object = _find_hud()
	if hud == null or hud.get_selection().is_empty() or hud.get_placement().get("placing", false) \
			or hud.get_spellbook_state().get("targeting", false) or hud.beacon_state().get("gui_command", "") != "":
		return {}
	var scene := get_tree().current_scene
	var first: Dictionary = scene._world.get_object(hud.get_selection()[0])
	if first.get("owner", "") != scene._local_name:
		return {}                             # something foreign is selected already: a tap selects
	var id: int = hud.pick_probe(at, 0).get("picked", 0)
	if id == 0:
		return {}
	var thing: Dictionary = scene._world.get_object(id)
	if not thing.get("ok", false) or thing.owner == scene._local_name:
		return {}
	if thing.contained_by != 0:              # one soldier stands for the battalion
		id = thing.contained_by
	return {"id": id, "pixel": _locate(id)}


func _locate(id: int) -> Vector2:
	var hud: Object = _find_hud()
	if hud == null:
		return Vector2.INF
	var thing: Dictionary = get_tree().current_scene._world.get_object(id)
	return hud.world_to_pixel(Vector2(thing.x, thing.y)) if thing.get("ok", false) else Vector2.INF


## The powers on offer while the powers screen is open: {id, at, rect (window), active: can be taken now}
func _find_powers() -> Array:
	var hud: Object = _find_hud()
	var out := []
	if hud == null or _find_menu() != null:
		return out
	var store: Dictionary = hud.get_spellbook_state().get("store", {})
	if not store.get("open", false):
		return out
	var shell: Object = get_tree().current_scene._shell
	for level in range(1, 9):                 # it lies over the battle's own panel, at the next free level
		for b in shell.list_buttons(level):
			var at := str(b.path).find("SpellStore.Buttons.Spell")
			if at < 0 or not b.seen or not b.hittable:
				continue
			var n := str(b.path).substr(at + 24).to_int()
			var from: Vector2 = shell.stage_to_window(b.bounds.position)
			var states: Array = store.get("states", [])
			out.append({"id": str(n), "at": shell.stage_to_window(Vector2(b.x, b.y)), "rect": Rect2(from, shell.stage_to_window(b.bounds.end) - from),
					"active": n >= 1 and n <= states.size() and states[n - 1] == "_active"})
	return out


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
