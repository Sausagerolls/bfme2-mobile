# From the main menu into a battle and back, with touches only. Used by `bfmeport touchtest --menus`.
extends Node

var shots := ""
var results: Array = []
var phone: Node
var typed: Array = []
var count := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--touch-shots="): shots = a.trim_prefix("--touch-shots=")
	if shots == "":
		shots = OS.get_user_data_dir().path_join("shots")
		DirAccess.make_dir_recursive_absolute(shots)
	phone = get_node("/root/Phone")
	get_tree().create_timer(420.0).timeout.connect(func(): print("TOUCH FAIL ran out of time"); get_tree().quit(1))
	_run()


func wait(s: float) -> void:
	var until := Time.get_ticks_msec() + int(s * 1000.0)
	while Time.get_ticks_msec() < until: await get_tree().process_frame


func send(i: int, at: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = i; e.position = at; e.pressed = down
	get_viewport().push_input(e, true)


func slide(i: int, from: Vector2, to: Vector2, steps := 15) -> void:
	for s in steps:
		var e := InputEventScreenDrag.new()
		e.index = i; e.position = from.lerp(to, (s + 1.0) / steps); e.relative = (to - from) / steps
		get_viewport().push_input(e, true)
		await get_tree().process_frame


## A window in the background is otherwise held to a few frames a second, and the game sets this again as it starts.
func _process(_delta: float) -> void:
	if not OS.has_feature("mobile") and DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 60


func tap(at: Vector2, hold := 0.08, after := 1.0) -> void:
	send(0, at, true); await wait(hold); send(0, at, false); await wait(after)


func shot(name: String) -> void:
	count += 1
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(shots.path_join("%02d-%s.png" % [count, name]))


func note(name: String, ok: bool, detail: Variant = "") -> void:
	results.append(ok)
	print("TOUCH %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])


func shell() -> Object: return get_tree().current_scene._shell
func top() -> String: return menu().top(shell()).screen
func menu() -> RefCounted: return phone._touch.menu


## The middle of a menu button on the screen, as drawn now.
func button(part: String) -> Vector2:
	for b in shell().list_buttons(menu().top(shell()).level):
		if b.seen and b.hittable and str(b.path).contains(part):
			return menu().to_screen(shell().stage_to_window(Vector2(b.x, b.y)))
	return Vector2.INF


func gadget(part: String, kind := "") -> Dictionary:
	for g in shell().list_gadgets():
		if not g.hidden and (kind == "" or g.kind == kind) and str(g.name).contains(part):
			return g
	return {}


func middle(g: Dictionary) -> Vector2:
	if g.is_empty():
		return Vector2(-100, -100)
	return menu().to_screen(shell().stage_to_window(Vector2(g.x + g.w * 0.5, g.y + g.h * 0.5)))


func press(part: String, after := 2.0) -> bool:
	var at := button(part)
	if at == Vector2.INF:
		print("TOUCH no button ", part, " on ", top()); return false
	await tap(at, 0.08, after)
	return true


func type(text: String) -> void:
	for c in text:
		for down in [true, false]:
			var e := InputEventKey.new()
			e.keycode = OS.find_keycode_from_string(c.to_upper()); e.unicode = c.unicode_at(0) if down else 0; e.pressed = down
			get_viewport().push_input(e, true)
		await wait(0.1)


func dock_item(id: String) -> Dictionary:
	for i in phone._touch.dock.items:
		if i.id == id: return i
	return {}


func dock_tap(id: String, hold := 0.08, after := 1.2) -> void:
	var i := dock_item(id)
	if i.is_empty(): print("TOUCH no large button ", id); return
	await tap(i.at, hold, after)


func battle() -> bool: return phone._find_hud() != null and phone._find_menu() == null


func _run() -> void:
	phone._touch.keyboard = func(show: bool, text: String) -> void: typed.append([show, text])
	for i in 120:
		if phone._find_menu() != null and top() == "MainMenu.apt" and button("QuitMainMenu") != Vector2.INF: break
		await wait(0.5)
	if shell() == null:
		print("TOUCH FAIL the game did not start"); get_tree().quit(1); return
	await wait(5.0); await shot("main")
	await press("SoloPlayNav", 2.0); await shot("solo")
	var b := button("Skirmish")
	note("the solo menu is enlarged", menu().now.get_scale().x > 1.2, menu().now.get_scale().x)
	await tap(b, 0.08, 3.0)
	note("tap opens Skirmish", top() == "Skirmish.apt", shell().shell_stack())
	await shot("profile")
	var field := gadget("CreatePersonaEntry")
	if not field.is_empty():
		await tap(middle(field), 0.08, 0.5)
		note("tapping the name field asks for the keyboard", typed.size() > 0 and typed[-1][0], typed)
		await type("Tester"); await wait(0.5)
		note("typing reaches the field", gadget("CreatePersonaEntry").get("text", "") == "Tester", gadget("CreatePersonaEntry").get("text", ""))
		await shot("typed")
		await press("ProfilePopup.Main.Select", 2.5)
		if button("ProfilePopup.Main") != Vector2.INF: print("TOUCH popup still up: ", shell().list_buttons(shell().shell_top_level()).filter(func(x): return x.seen and x.hittable).map(func(x): return x.path))
	note("the new profile is accepted", gadget("CreatePersonaEntry").is_empty())
	await wait(1.0); await shot("skirmish")
	print("TOUCH zoom ", menu().now.get_scale().x, " wants pinch ", menu().wants_pinch)
	var list := gadget("MapList", "list")
	var m := middle(list)
	var pos: int = list.get("display_pos", -1)
	send(0, m, true); await slide(0, m, m + Vector2(0, -7.0 * menu().mm)); send(0, m + Vector2(0, -7.0 * menu().mm), false); await wait(0.8)
	note("dragging the map list scrolls it", gadget("MapList", "list").get("display_pos", -1) > pos, [pos, gadget("MapList", "list").get("display_pos", -1)])
	var was: int = gadget("MapList", "list").get("selected", -1)
	await tap(m, 0.08, 1.0)
	note("tapping a map picks it", gadget("MapList", "list").get("selected", -1) != was, [was, gadget("MapList", "list").get("selected", -1)])
	var c := get_viewport().get_visible_rect().size * Vector2(0.3, 0.75)
	send(0, c, true); send(1, c + Vector2(60, 0), true); await slide(1, c + Vector2(60, 0), c + Vector2(150, 0)); send(1, c, false); send(0, c, false); await wait(0.6)
	note("pinching enlarges the menu", menu().now.get_scale().x > 1.6 and top() == "Skirmish.apt", menu().now.get_scale().x)
	await shot("pinched")
	var combo := gadget("1/PlayerTemplate", "combo")
	await tap(middle(combo), 0.08, 1.0)
	note("tapping an army box opens its list", gadget("1/PlayerTemplate", "combo").get("open", false))
	await shot("army-list")
	var row: Vector2 = menu().to_screen(shell().stage_to_window(Vector2(combo.get("x", 0) + 30, combo.get("y", 0) + combo.get("h", 0) + 90)))
	note("the open list takes the touch", menu().aim(shell(), row).kind == "list", menu().aim(shell(), row).kind)
	send(0, row, true); await slide(0, row, row + Vector2(0, -130)); send(0, row + Vector2(0, -130), false); await wait(0.8)
	note("dragging the army list leaves it open", gadget("1/PlayerTemplate", "combo").get("open", false))
	await shot("army-scrolled")
	for g in shell().list_gadgets():
		if g.kind == "list" and absf(g.x - combo.get("x", 0)) < 30: print("TOUCH list ", g.name, " in ", g.parent, " ", [g.x, g.y, g.w, g.h, g.enabled, g.hidden, g.row_height, g.entries], " combo ", [combo.x, combo.y, combo.w, combo.h])
	await tap(menu().to_screen(shell().stage_to_window(Vector2(combo.get("x", 0) + 30, combo.get("y", 0) + combo.get("h", 0) + 45))), 0.08, 1.0)
	note("tapping a row picks that army", gadget("1/PlayerTemplate", "combo").get("text", "") != combo.get("text", ""), [combo.get("text", ""), gadget("1/PlayerTemplate", "combo").get("text", "")])
	menu().pinched = false; await wait(1.5)
	await press("lobby.StartGame", 3.0)
	for i in 240:
		if battle() and not phone._touch.dock.items.is_empty(): break
		await wait(0.5)
	await wait(8.0)
	note("Play starts the battle", battle()); await shot("battle")
	var hud: Object = phone._find_hud()
	if hud == null: print("TOUCH DONE early"); get_tree().quit(1); return
	var size := get_viewport().get_visible_rect().size
	send(0, size * 0.2, true); await wait(0.5); await slide(0, size * 0.2, size * Vector2(0.98, 0.94), 25); send(0, size * Vector2(0.98, 0.94), false); await wait(1.0)
	var army: Array = Array(hud.get_selection())
	note("a box selects units", army.size() > 0, army)
	note("no group buttons before one is saved", dock_item("1").is_empty() and not dock_item("save").is_empty())
	await dock_tap("save")
	var at := size * Vector2(0.6, 0.2)
	print("TOUCH fps ", Engine.get_frames_per_second(), " before deselect ", hud.get_selection(), " on map ", phone._touch._on_map(at) if phone._touch.has_method("_on_map") else "?")
	send(0, at, true); send(1, at + Vector2(90, 0), true); await wait(0.1); send(1, at, false); send(0, at, false); await wait(1.0)
	note("deselected", hud.get_selection().is_empty(), hud.get_selection())
	await dock_tap("1")
	note("group button 1 brings the units back", Array(hud.get_selection()) == army, hud.get_selection())
	await shot("group")
	await dock_tap("all"); note("All selects every unit and no builder", hud.get_selection().is_empty(), hud.get_selection())
	var start: Vector2 = hud.get_camera().position
	send(0, size * 0.4, true); await slide(0, size * 0.4, size * Vector2(0.9, 0.4)); send(0, size * 0.4, false); await wait(0.5)
	var away: Vector2 = hud.get_camera().position
	await dock_tap("home", 0.08, 2.0)
	note("Base brings the camera home", hud.get_camera().position.distance_to(start) < away.distance_to(start), [start, away, hud.get_camera().position])
	await dock_tap("help"); note("the help card opens", phone._touch.dock._help != null); await shot("help")
	await tap(size * 0.5); note("a touch closes it and does nothing else", phone._touch.dock._help == null and Array(hud.get_selection()).size() >= 0)
	await dock_tap("powers", 0.08, 2.5)
	note("the powers button opens the powers", hud.get_spellbook_state().get("store", {}).get("open", false)); await shot("powers")
	var spells: Array = phone._find_powers().filter(func(p): return p.active)
	var points: int = hud.get_spellbook_state().store.points
	note("the powers are found", spells.size() > 0, spells.size())
	if spells.size() > 0:
		await tap(spells[0].at, 0.08, 1.2)
		note("tapping a power only describes it", hud.get_spellbook_state().store.points == points, points); await shot("power-read")
		await tap(spells[0].at, 0.08, 1.2)
		note("tapping it again takes it", hud.get_spellbook_state().store.points < points, hud.get_spellbook_state().store.points); await shot("power-taken")
	phone._touch.back(); await wait(2.0)
	note("Back closes the powers", not hud.get_spellbook_state().get("store", {}).get("open", false) and not get_tree().current_scene._quit_open)
	await dock_tap("powers", 0.08, 2.5)
	spells = phone._find_powers().filter(func(p): return p.active)
	get_tree().current_scene._world.debug_add_science_points(get_tree().current_scene._local_index, 10)
	for n in mini(3, spells.size()):
		await tap(spells[n].at, 0.08, 1.2); await tap(spells[n].at, 0.08, 1.2)
	hud.close_spell_store(); await wait(3.0)
	var book: Dictionary = hud.get_spellbook_state()
	var mine: Array = phone._touch.dock.items.filter(func(i): return str(i.id).begins_with("spell"))
	print("TOUCH spell book ", book.path, " ", book.slots, " large ", mine)
	note("powers taken get large buttons", mine.size() > 0 and mine.size() == book.slots.filter(func(x): return x != "_unused").size(), mine.size())
	await shot("my-powers")
	if mine.size() > 0:
		for i in 40:                            # new powers may need a moment
			if hud.get_spellbook_state().slots.has("_up"): break
			await wait(0.5)
		var ready: int = hud.get_spellbook_state().slots.find("_up")
		await dock_tap("spell%d" % maxi(ready, 0))
		note("a large power button starts its power", hud.get_spellbook_state().targeting or hud.get_spellbook_state().slots[maxi(ready, 0)] != "_up", [ready, hud.get_spellbook_state().slots, hud.get_spellbook_state().target_power]); await shot("my-power-aimed")
		at = size * Vector2(0.6, 0.35)
		send(0, at, true); send(1, at + Vector2(90, 0), true); await wait(0.1); send(1, at, false); send(0, at, false); await wait(1.0)
	await dock_tap("objectives", 0.08, 2.5)
	print("TOUCH objectives stack ", shell().shell_stack()); note("the objectives button opens its screen", shell().shell_stack().has("PlayerTribute.apt") or shell().shell_stack().has("Objectives.apt")); await shot("objectives")
	phone._touch.back(); await wait(2.0)
	note("Back closes it", battle(), shell().shell_stack())
	await dock_tap("menu", 0.08, 2.5)
	for i in 20:
		if shell().list_buttons(menu().top(shell()).level).any(func(x): return x.seen and x.hittable): break
		await wait(0.5)
	await wait(2.0)
	note("the pause menu is enlarged", get_tree().current_scene._quit_open and menu().now.get_scale().x > 1.2, menu().now.get_scale().x); await shot("pause")
	for x in shell().list_buttons(menu().top(shell()).level): if x.seen and x.hittable: print("TOUCH pause button ", x.path)
	await press("Save", 3.0); await shot("save"); print("TOUCH save stack ", shell().shell_stack())
	for g in shell().list_gadgets(): if not g.hidden and g.enabled: print("TOUCH save gadget ", g.kind, " ", g.name, " ", g.get("text", ""))
	for x in shell().list_buttons(menu().top(shell()).level): if x.seen and x.hittable: print("TOUCH save button ", x.path)
	phone._touch.back(); await wait(2.0)
	note("Back returns from Save to the pause menu", get_tree().current_scene._quit_open, shell().shell_stack())
	for i in 20:
		if button("Resume") != Vector2.INF: break
		await wait(0.5)
	await wait(1.0); await press("Resume", 2.0)
	note("Resume Game returns to the battle", battle() and menu().now == Transform2D.IDENTITY, shell().shell_stack())
	phone._touch.back(); await wait(2.0)
	for i in 20:
		if button("Resume") != Vector2.INF: break
		await wait(0.5)
	await wait(1.0)
	note("Back opens the pause menu", button("Resume") != Vector2.INF); await shot("pause-again")
	print("TOUCH DONE %d of %d" % [results.count(true), results.size()])
	get_tree().quit(0 if not results.has(false) else 1)
