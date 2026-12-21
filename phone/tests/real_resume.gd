# Loads a saved battle from the main menu and checks that it can be played: no cutscene bars, the buttons shown.
# A campaign save once came back inside its mission's opening cutscene. Used with `--resume-save=<file>`.
extends Node

var shots := ""
var save := ""


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--touch-shots="): shots = a.trim_prefix("--touch-shots=")
		if a.begins_with("--resume-save="): save = a.trim_prefix("--resume-save=")
	get_tree().create_timer(300.0).timeout.connect(func(): print("TOUCH FAIL ran out of time"); get_tree().quit(1))
	_run()


func wait(s: float) -> void:
	var until := Time.get_ticks_msec() + int(s * 1000.0)
	while Time.get_ticks_msec() < until: await get_tree().process_frame


func note(name: String, ok: bool, detail: Variant = "") -> void:
	print("TOUCH %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])


func _run() -> void:
	var game: Node = null
	while game == null or game._shell == null or not game._shell.is_booted() or not Array(game._shell.shell_stack()).has("MainMenu.apt"):
		await wait(0.5)
		game = get_tree().current_scene if get_tree().current_scene != null and "_save_flow" in get_tree().current_scene else null
	var error: String = await game._save_flow.load_save(save)
	note("the save loads", error.is_empty() and game._state == game.State.PLAYING, error)
	await wait(10.0)
	note("the buttons are shown", not game._control_bar_hidden, "")
	if shots != "":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shots.path_join("resumed.png"))
	print("TOUCH DONE")
	get_tree().quit(0)
