# Phones close apps in the background to get their memory back. The battle is therefore saved as the player leaves the app,
# and the next start goes straight back to it, at the pause menu. GPL-3.0.
#
# Not when a newer saved game is there, such as one made on the player's other device and shared through iCloud
# (cloud_saves.gd): then the battle left off becomes a saved game of its own, and the start stays at the main menu.
extends Node

const FILE := "left-off.obfmesave"
const TRYING := "left-off-trying.obfmesave"      # being loaded; still there at the next start if that went wrong
const PART := "left-off-part.obfmesave"
const NAME := "Where you left off"

var folder := OS.get_user_data_dir()
var cloud: Node = null                          # cloud_saves.gd, when the app has iCloud
var cloud_wait_ms := 20000                      # how long the start waits for iCloud's saves to arrive
var resuming := false
var _menu_since := -1
var _looked := false
var _due := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## OpenBFME's main scene, once it has its saved games.
func _game() -> Node:
	var scene := get_tree().current_scene
	return scene if scene != null and "_save_flow" in scene and scene.get("_save_flow") != null and "_state" in scene else null


func _remove(file: String) -> void:
	if FileAccess.file_exists(folder.path_join(file)):
		DirAccess.remove_absolute(folder.path_join(file))


## Save what is being played. Only a finished file replaces the last one: the app may be closed at any moment.
func keep() -> bool:
	var game := _game()
	if game == null or resuming:
		return false
	var war: Variant = game.get("_wotr")
	var on_war_map: bool = war != null and war.is_active() and game._state == game.State.STRATEGIC
	if game._state != game.State.PLAYING and not on_war_map:
		return false
	if (war != null and war.net) or is_instance_valid(game._caster):
		return false                          # with other people, or a replay
	if not on_war_map and int(game._world.get_quit_menu_context().get("mode", 2)) in [1, 5]:
		return false
	var from := Time.get_ticks_msec()
	var part := folder.path_join(PART)
	var saved: Dictionary
	if on_war_map:
		saved = war.save_map(part, NAME)
	elif war != null and war.in_battle():
		saved = war.save_battle(part, NAME)
	else:
		var campaign: bool = game._campaign_flow != null and game._campaign_flow.active
		saved = game._world.save_game(part, {"description": NAME, "kind": 1 if campaign else 2})
	var ok: bool = saved.get("ok", false) and DirAccess.rename_absolute(part, folder.path_join(FILE)) == OK
	print("PHONE left off: ok=%s in %d ms %s" % [ok, Time.get_ticks_msec() - from, saved.get("error", "")])
	return ok


func _process(delta: float) -> void:
	_due -= delta
	if _due > 0.0 or resuming:
		return
	_due = 0.5
	var game := _game()
	if game == null:
		return
	if game._state == game.State.MENU:
		if _looked:
			_remove(FILE)                     # that battle is over
		elif game._shell != null and game._shell.is_booted() and Array(game._shell.shell_stack()).has("MainMenu.apt"):
			if _menu_since < 0:
				_menu_since = Time.get_ticks_msec()
			if _cloud_busy() and Time.get_ticks_msec() - _menu_since < cloud_wait_ms:
				return                        # iCloud may be bringing a newer save
			_looked = true
			resume()
	elif game._state == game.State.SCORE:
		_remove(FILE)
	elif game._state == game.State.PLAYING:
		_looked = true


func _cloud_busy() -> bool:
	return cloud != null and is_instance_valid(cloud) and cloud.is_processing() and not cloud.settled


## A saved game newer than the battle left off, or "".
func newer_save(saves: String) -> String:
	var mine := FileAccess.get_modified_time(folder.path_join(FILE))
	if cloud != null and is_instance_valid(cloud) and cloud.pending > 0:
		return "%d on the way from iCloud" % cloud.pending
	if saves == "":
		return ""
	for name in DirAccess.get_files_at(saves):
		if name.ends_with(".obfmesave") and FileAccess.get_modified_time(saves.path_join(name)) > mine:
			return name
	return ""


func resume() -> void:
	var game := _game()
	var file := folder.path_join(FILE)
	var trying := folder.path_join(TRYING)
	if FileAccess.file_exists(trying):        # the last attempt closed the app: leave it to the player, among the saved games
		var saves: String = game._save_flow.save_dir()
		if saves != "":
			DirAccess.rename_absolute(trying, saves.path_join(NAME + ".obfmesave"))
		_remove(TRYING)
		_remove(FILE)
		return
	if not FileAccess.file_exists(file):
		return
	var saves: String = game._save_flow.save_dir()
	var newer := newer_save(saves)
	if newer != "":
		print("PHONE not back where you left off: newer save ", newer)
		if saves != "":
			var when := FileAccess.get_modified_time(file)
			var kept := saves.path_join(NAME + ".obfmesave")
			if DirAccess.rename_absolute(file, kept) == OK and ClassDB.class_has_method("AptMenuPlayer", "phone_set_modified"):
				ClassDB.class_call_static("AptMenuPlayer", "phone_set_modified", kept, when)   # listed when it was played
		_remove(FILE)
		return
	resuming = true
	DirAccess.rename_absolute(file, trying)
	var error: String = await game._save_flow.load_save(trying)
	var playing: bool = error.is_empty() and game._state in [game.State.PLAYING, game.State.STRATEGIC]
	print("PHONE back where you left off: ", "ok" if playing else "failed " + error)
	if playing:
		DirAccess.rename_absolute(trying, file)
		await get_tree().create_timer(0.5).timeout
		if not game._quit_open:
			game._toggle_quit_menu()          # time to look around before the battle goes on
	else:
		_remove(TRYING)
	resuming = false
