# Saved games shared through iCloud between the player's iPhone and iPad. GPL-3.0.
#
# Only an app signed with a paid Apple developer account can have an iCloud container; without one the engine answers no
# folder and this does nothing. Both devices must use the same iCloud account, with iCloud Drive on.
#
# Each file is compared three ways: here, in iCloud, and as it was when both last matched (kept in icloud-saves.json). That
# tells a change from a deletion on either side. When both sides changed the same save, both versions are kept.
extends Node

const EVERY := 120.0                    # seconds between looks, besides at start and on coming back to the app
var settled_ms := 5000                  # a file written in the last few seconds may still be being written
const PART := ".bfme-part"              # a copy on its way: never taken for a save
const OTHER := " (other device)"

var local := ""                         # the saved games: Documents/<user data>/Save
var cloud := ""                         # Saves in the app's iCloud container
var _known: Dictionary = {}             # file name -> md5 when both sides last had the same file
var _record := OS.get_user_data_dir().path_join("icloud-saves.json")
var _thread: Thread = null
var _wait := 3.0
var _looking := false
var settled := false                    # looked once with nothing still on its way from iCloud (or there is no iCloud)
var pending := 0                        # saves iCloud has named but not brought here yet, at the last look


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.has_feature("ios") or not ClassDB.class_has_method("AptMenuPlayer", "phone_cloud_folder"):
		set_process(false)
		return
	var text := FileAccess.get_file_as_string(_record)
	var parsed: Variant = JSON.parse_string(text) if text != "" else null
	if parsed is Dictionary:
		_known = parsed
	# finding the container may wait for iCloud: never on the main thread
	_looking = true
	_thread = Thread.new()
	_thread.start(_find)


func _find() -> String:
	return str(ClassDB.class_call_static("AptMenuPlayer", "phone_cloud_folder"))


func _process(delta: float) -> void:
	if _thread != null and not _thread.is_alive():
		var answer: Variant = _thread.wait_to_finish()
		_thread = null
		if _looking:
			_looking = false
			if str(answer) == "":
				print("PHONE iCloud: none (the app was signed without it)")
				settled = true
				set_process(false)
				return
			cloud = str(answer).path_join("Saves")
			DirAccess.make_dir_recursive_absolute(cloud)
			print("PHONE iCloud: ", cloud)
		else:
			_save_record()
			if str(answer) != "":
				print("PHONE iCloud: ", answer)
			if pending == 0:
				settled = true
			elif not settled:
				_wait = 2.0                     # the start waits for what is on its way (phone/left_off.gd)
	_wait -= delta
	if _wait <= 0.0:
		soon(EVERY)


## Look now (when nothing else is), then again after `after` seconds.
func soon(after: float = EVERY) -> void:
	_wait = after
	if _thread != null or cloud == "":
		return
	if local == "":
		local = _local_folder()
		if local == "":
			_wait = 3.0                     # the game has not found its saved games yet
			return
	_thread = Thread.new()
	_thread.start(_share)


func _local_folder() -> String:
	var scene := get_tree().current_scene
	if scene == null or not ("_save_flow" in scene) or scene.get("_save_flow") == null:
		return ""
	return str(scene._save_flow.save_dir())


func _save_record() -> void:
	var f := FileAccess.open(_record, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_known))


## name -> true for a file that is here, "pending" for one iCloud has not brought to this device yet.
static func _files(folder: String) -> Dictionary:
	var out := {}
	var d := DirAccess.open(folder)
	if d == null:
		return out
	d.include_hidden = true
	for name in d.get_files():
		if name.ends_with(PART):
			DirAccess.remove_absolute(folder.path_join(name))      # left by an app closed mid-copy
		elif name.begins_with(".") and name.ends_with(".icloud"):
			out[name.substr(1, name.length() - 8)] = "pending"
		elif not name.begins_with("."):
			out[name] = true
	return out


static func _copy(from: String, to: String) -> bool:
	var data := FileAccess.get_file_as_bytes(from)
	if data.is_empty() and FileAccess.get_open_error() != OK:
		return false
	var f := FileAccess.open(to + PART, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(data)
	f.close()
	if DirAccess.rename_absolute(to + PART, to) != OK:
		return false
	if ClassDB.class_has_method("AptMenuPlayer", "phone_set_modified"):
		ClassDB.class_call_static("AptMenuPlayer", "phone_set_modified", to, FileAccess.get_modified_time(from))
	return true


static func _other_name(name: String) -> String:
	var ext := name.get_extension()
	return name.get_basename() + OTHER + ("." + ext if ext != "" else "")


## On a thread of its own: bring both folders level. Returns what it did, for the log.
func _share() -> String:
	var here := _files(local)
	var there := _files(cloud)
	var names := {}
	for n in here: names[n] = true
	for n in there: names[n] = true
	for n in _known: names[n] = true
	var now := Time.get_unix_time_from_system()
	var done := PackedStringArray()
	var waiting := 0
	for name in names:
		var mine := local.path_join(name)
		var theirs := cloud.path_join(name)
		if here.has(name) and (now - FileAccess.get_modified_time(mine)) * 1000.0 < settled_ms:
			continue                                         # still being written: next time
		if str(there.get(name, "")) == "pending":
			if ClassDB.class_has_method("AptMenuPlayer", "phone_cloud_fetch"):
				ClassDB.class_call_static("AptMenuPlayer", "phone_cloud_fetch", theirs)
			waiting += 1
			continue                                         # iCloud is bringing it: next time
		var l: String = FileAccess.get_md5(mine) if here.has(name) else ""
		var c: String = FileAccess.get_md5(theirs) if there.has(name) else ""
		var k: String = str(_known.get(name, ""))
		var level := l                                       # the file both sides have afterwards ("": none)
		if l == c:
			pass
		elif c == k:                                         # only this device changed it
			if l == "":
				DirAccess.remove_absolute(theirs)
				done.append("removed from iCloud: " + name)
			elif _copy(mine, theirs):
				done.append("sent: " + name)
			else:
				continue
		elif l == k:                                         # only the other device changed it
			level = c
			if c == "":
				DirAccess.remove_absolute(mine)
				done.append("removed here: " + name)
			elif _copy(theirs, mine):
				done.append("received: " + name)
			else:
				continue
		elif l == "":                                        # removed here but changed there: the change wins
			if not _copy(theirs, mine):
				continue
			done.append("received: " + name)
			level = c
		elif c == "":                                        # removed there but changed here
			if not _copy(mine, theirs):
				continue
			done.append("sent: " + name)
		else:                                                # both changed: keep the other's as a save of its own
			if not _copy(theirs, local.path_join(_other_name(name))) or not _copy(mine, theirs):
				continue
			done.append("kept both: " + name)
		if level == "":
			_known.erase(name)
		else:
			_known[name] = level
	pending = waiting
	return ", ".join(done)
