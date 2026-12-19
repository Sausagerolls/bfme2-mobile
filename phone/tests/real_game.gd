# Drives the real game with simulated touches and saves pictures. Used only by `bfmeport touchtest`.
extends Node

var shots := ""
var results: Array = []


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--touch-shots="): shots = a.trim_prefix("--touch-shots=")
	_run()


# By the clock: the engine's timers run early when a long frame has just passed.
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


func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(shots.path_join(name + ".png"))


func note(name: String, ok: bool, detail: Variant) -> void:
	results.append(ok)
	print("TOUCH %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])


## Average milliseconds per frame over a few seconds.
func pace(seconds := 4.0) -> float:
	var from := Time.get_ticks_usec(); var frames := 0
	while Time.get_ticks_usec() - from < seconds * 1e6:
		await get_tree().process_frame
		frames += 1
	return (Time.get_ticks_usec() - from) / 1000.0 / frames


func _run() -> void:
	var phone := get_node("/root/Phone")
	var hud: Object = null
	for i in 600:
		hud = phone._find_hud()
		if hud != null: break
		await wait(0.5)
	if hud == null:
		print("TOUCH FAIL the battle never started"); get_tree().quit(1); return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)   # a window in the background is otherwise held to a few frames a second
	Engine.max_fps = 60
	await wait(12.0)
	var size := get_viewport().get_visible_rect().size
	var mid := size * Vector2(0.5, 0.42)
	print("TOUCH view ", size, " camera ", hud.get_camera())
	for c in phone.get_children():
		if c is CanvasLayer and "dpi" in c and size.aspect() < 1.5: c.dpi = 132.0   # as on a 9.7 inch tablet
	var home: Vector2 = hud.get_camera().position
	await shot("1-start")
	# the two builders stand to the right of the fortress at the start of this map
	var a := size * Vector2(0.70, 0.64); var b := size * Vector2(0.995, 0.90)
	send(0, a, true); await wait(0.5); await slide(0, a, b, 25); await wait(0.1); await shot("2-box"); send(0, b, false); await wait(1.0)
	var picked: Array = Array(hud.get_selection())
	note("hold and drag selects units", picked.size() > 0, picked)
	await shot("3-selected")
	send(0, mid, true); send(1, mid + Vector2(90, 0), true); await wait(0.1); send(1, mid + Vector2(90, 0), false); send(0, mid, false); await wait(1.0)
	note("two-finger tap clears the selection", picked.size() > 0 and hud.get_selection().size() == 0, hud.get_selection())
	var unit := size * (Vector2(0.742, 0.728) if size.aspect() > 1.5 else Vector2(0.75, 0.675))   # a taller window sees more
	send(0, unit, true); await wait(0.08); send(0, unit, false); await wait(1.0)
	var one: Array = Array(hud.get_selection())
	note("tap selects one unit", one.size() == 1, one)
	await shot("4-tapped")
	var goal := size * (Vector2(0.60, 0.86) if size.aspect() > 1.5 else Vector2(0.60, 0.74))
	send(0, goal, true); await wait(0.08); send(0, goal, false); await wait(5.0)
	note("tapping the ground keeps the unit selected", one.size() == 1 and Array(hud.get_selection()) == one, hud.get_selection())
	await shot("5-after-order")
	var fort := Vector2.INF                  # another thing of ours, away from the buttons
	for y in range(8, 16): for x in range(6, 17):
		var p := size * Vector2(x, y) / 20.0
		var r: Dictionary = hud.pick_probe(p, 0)
		if fort == Vector2.INF and r.picked != 0 and not one.has(r.picked) and r.picked == hud.pick_probe(p + Vector2(0, 15), 0).picked and hud.trackpad_pan(Vector2.ZERO, p): fort = p
	var other: int = hud.pick_probe(fort, 0).picked
	send(0, fort, true); await wait(0.08); send(0, fort, false); await wait(1.2)
	note("with a unit selected, tapping a building selects it", Array(hud.get_selection()) == [other], [other, hud.get_selection()])
	var ring: Dictionary = hud.get_hud6_state().radial
	note("the buttons over a building are round", ring.count > 0 and ring.size.x == ring.size.y, ring.size)
	var view := Rect2(Vector2.ZERO, size)
	var large: Array = phone._touch.dock.items.filter(func(i): return i.has("source"))
	note("no large button copies something off the screen", large.size() > 3 and large.all(func(i): return view.has_point(i.source)), large.size())
	await shot("5a-building")
	var large_ids := func() -> Array: return phone._touch.dock.items.filter(func(i): return i.has("source")).map(func(i): return i.id)
	var press := func(id: String) -> void:
		for i in phone._touch.dock.items:
			if i.id == id:
				send(0, i.at, true); await wait(0.08); send(0, i.at, false); await wait(1.5)
				return
	var first_ids: Array = large_ids.call()
	await press.call("ring.Command_SelectUpgradesMenFortress")
	var offers: Array = hud.get_hud6_state().radial.buttons
	note("a fortress's upgrades are all large buttons", offers.size() > 3 and offers.all(func(b): return large_ids.call().has("ring." + b.name)), large_ids.call())
	note("the ring over it stays on the screen", offers.all(func(b): return view.encloses(b.rect)), offers.map(func(b): return b.rect))
	await shot("5a-upgrades")
	# the copies must look exactly where the ring is drawn, in every frame of a camera move
	var still_home: bool = hud.get_camera().position == home
	var worst := 0.0; var path := 0.0; var last := Vector2.INF
	send(0, size * Vector2(0.45, 0.62), true)
	for f in 40:
		var e := InputEventScreenDrag.new()
		e.index = 0; e.relative = Vector2(5, 2) * (1 if f < 20 else -1)
		e.position = size * Vector2(0.45, 0.62) + Vector2(5, 2) * (f + 1 if f < 20 else 39 - f)
		get_viewport().push_input(e, true)
		await RenderingServer.frame_post_draw
		if f == 15: await shot("5a-moving")
		for over in hud.get_hud6_state().radial.buttons:
			for large_one in phone._touch.dock.items:
				if large_one.id == "ring." + over.name:
					worst = maxf(worst, large_one.source.distance_to(over.rect.get_center()))
					if over.command == "POP_VISIBLE_COMMAND_RANGE":
						if last != Vector2.INF: path += last.distance_to(large_one.source)
						last = large_one.source
	send(0, size * Vector2(0.45, 0.62), false)
	await wait(1.0)
	if still_home: home = hud.get_camera().position      # only this test moved it
	note("the large copies follow the ring in every frame", path > 60.0 and worst < 1.0, {"moved": path, "furthest off": worst})
	var with_menu: Array = large_ids.call()
	var here: Dictionary = hud.get_camera()
	hud.camera_look_at(here.position + Vector2(2500, 0))
	await wait(1.0)
	var pictured: Array = phone._touch.dock.items.filter(func(i): return i.has("art"))
	note("the buttons stay when their building is off the screen", pictured.size() == offers.size() and phone._touch.dock.items.filter(func(i): return i.has("source")).map(func(i): return i.id) == with_menu, pictured.map(func(i): return i.id))
	await shot("5a-away")
	await press.call("ring.Command_RadialBack")
	note("and work there", large_ids.call() == first_ids, large_ids.call())
	await press.call("ring.Command_SelectUpgradesMenFortress")
	hud.camera_look_at(here.position)
	await wait(1.0)
	note("the ring is copied again once it is back", large_ids.call() == with_menu and phone._touch.dock.items.all(func(i): return not i.has("art")), large_ids.call())
	if still_home: home = hud.get_camera().position
	print("TOUCH ms per frame with a fortress menu open: ", snappedf(await pace(), 0.1))
	await press.call("ring.Command_RadialBack")
	note("the way back returns to the fortress's own buttons", large_ids.call() == first_ids, large_ids.call())
	var now_at: Vector2 = Vector2.INF        # the unit has walked to where it was sent
	for y in range(20, 60): for x in range(20, 62):
		var p := size * Vector2(x, y) / 64.0
		if now_at == Vector2.INF and one.has(hud.pick_probe(p, 0).picked) and hud.trackpad_pan(Vector2.ZERO, p): now_at = p
	send(0, now_at, true); await wait(0.08); send(0, now_at, false); await wait(1.2)
	note("with a building selected, tapping a unit selects it", Array(hud.get_selection()) == one, [one, now_at, hud.get_selection()])
	var game := get_tree().current_scene
	var spot: Variant = hud.pixel_to_world(size * Vector2(0.83, 0.45))   # open ground, away from the large buttons
	var enemy := -1
	for p in game._world.cheat_players():
		if p.index != game._local_index: enemy = p.index
	other = game._world.create_object("GondorFarm", enemy, spot.x, spot.y, 0.0)
	await wait(1.0)
	var foe: Vector2 = phone._locate(other) + Vector2(0, -8)
	print("TOUCH enemy ", other, " ", game._world.get_object(other).get("owner"), " at ", foe, " picks ", hud.pick_probe(foe, 0).picked, " foreign ", phone._find_foreign(foe))
	await shot("5-enemy")
	send(0, foe, true); await wait(0.06); send(0, foe, false); await wait(0.8)
	note("one tap on an enemy keeps our unit selected", Array(hud.get_selection()) == one, hud.get_selection())
	foe = phone._locate(other) + Vector2(0, -8)
	for n in 2:
		send(0, foe, true); await wait(0.06); send(0, foe, false); await wait(0.08)
	await wait(1.0)
	note("two taps on an enemy select it", Array(hud.get_selection()) == [other], [other, hud.get_selection()])
	await shot("5-enemy-selected")
	now_at = phone._locate(one[0]) + Vector2(0, -8)
	send(0, now_at, true); await wait(0.08); send(0, now_at, false); await wait(1.2)
	note("then a tap selects our unit again", Array(hud.get_selection()) == one, hud.get_selection())
	spot = hud.pixel_to_world(size * Vector2(0.80, 0.62))
	other = game._world.create_object("MordorFighter", enemy, spot.x, spot.y, 0.0)
	await wait(0.3)
	foe = phone._locate(other) + Vector2(0, -8)
	for n in 2:
		send(0, foe, true); await wait(0.05); send(0, foe, false); await wait(0.05)
	await wait(0.8)
	note("two taps on a moving enemy select it", Array(hud.get_selection()) == [other], [other, hud.get_selection()])
	await shot("5-enemy-unit")
	game._world.debug_kill_object(other) if game._world.has_method("debug_kill_object") else null
	now_at = phone._locate(one[0]) + Vector2(0, -8)
	send(0, now_at, true); await wait(0.08); send(0, now_at, false); await wait(1.2)
	spot = hud.pixel_to_world(size * Vector2(0.83, 0.40))
	var troop: int = game._world.create_object("GondorFighterHorde", game._local_index, spot.x, spot.y, 0.0)
	await wait(2.0)
	var troop_at: Vector2 = phone._locate(troop) + Vector2(0, -8)
	send(0, troop_at, true); await wait(0.08); send(0, troop_at, false); await wait(1.2)
	await press.call("CommandButtons.0")
	var stances: Array = large_ids.call().filter(func(i): return i.begins_with("stance"))
	note("a unit's stances are large buttons", stances.size() == 3, [hud.get_selection(), stances])
	await shot("5a-stances")
	await press.call("stance2")
	note("choosing a stance closes its menu", large_ids.call().size() > 3 and not large_ids.call().has("stance0"), large_ids.call())
	now_at = phone._locate(one[0]) + Vector2(0, -8)
	send(0, now_at, true); await wait(0.08); send(0, now_at, false); await wait(1.2)
	var dock: Object = null
	for c in phone.get_children():
		if c is CanvasLayer and "items" in c: dock = c
	await wait(0.5)
	print("TOUCH dock size ", dock.size, " items ", dock.items.map(func(i): return [i.id, i.at.round(), i.get("source", Vector2.INF).round()]), " snaps ", dock.snaps.size())
	var times: Array = []
	for on in [true, false, true, false]:
		dock.visible = on
		await wait(0.5)
		times.append(snappedf(await pace(), 0.1))
	dock.visible = true
	print("TOUCH ms per frame with, without, with, without the dock: ", times)
	var build: Array = dock.items.filter(func(i): return i.id.begins_with("SideCommandBar"))
	note("a selected builder fills the dock", build.size() > 0, build.size())
	if build.size() > 0:
		send(0, build[0].at, true); await wait(0.6); await shot("5b-held"); send(0, build[0].at, false); await wait(0.5)
		note("holding a dock button does not press it", not hud.get_placement().get("placing", false), hud.get_hud6_state().help.title)
		send(0, build[0].at, true); await wait(0.1); send(0, build[0].at, false); await wait(1.0)
		note("tapping a dock button starts placing the building", hud.get_placement().get("placing", false), hud.get_placement())
		await shot("5d-placing")
		send(0, mid, true); send(1, mid + Vector2(90, 0), true); await wait(0.1); send(1, mid, false); send(0, mid, false); await wait(1.0)
		note("two-finger tap gives up placing it", not hud.get_placement().get("placing", false), "")
	var menu: Dictionary = dock.items.filter(func(i): return i.id == "menu")[0]
	send(0, menu.at, true); await wait(0.1); send(0, menu.at, false); await wait(2.0)
	note("the dock's menu button opens the menu and the dock steps aside", phone._find_hud() != null and get_tree().current_scene._quit_open and dock.items.is_empty(), dock.items.size())
	await shot("5c-menu")
	get_tree().current_scene._toggle_quit_menu(); await wait(2.0)
	var before: Dictionary = hud.get_camera()
	var steady: bool = before.position == home
	send(0, mid, true); await slide(0, mid, mid + Vector2(220, 0)); send(0, mid + Vector2(220, 0), false)
	await wait(0.4)
	note("drag moves the camera", str(hud.get_camera()) != str(before), [hud.get_camera().position, hud.get_camera().height_above_ground, hud.get_camera().angle])
	await shot("6-after-drag-right")
	before = hud.get_camera()
	send(0, mid, true); send(1, mid + Vector2(120, 0), true); await slide(1, mid + Vector2(120, 0), mid + Vector2(300, 0))
	send(1, mid, false); send(0, mid, false); await wait(0.4)
	note("pinch zooms", str(hud.get_camera()) != str(before), [hud.get_camera().position, hud.get_camera().height_above_ground, hud.get_camera().angle])
	await shot("7-after-pinch")
	before = hud.get_camera()
	send(0, mid, true); send(1, mid + Vector2(250, 0), true)
	for d in 40:
		var e := InputEventScreenDrag.new(); e.index = 1; e.position = mid + Vector2.from_angle(deg_to_rad(d + 1)) * 250
		get_viewport().push_input(e, true); await get_tree().process_frame
	send(1, mid, false); send(0, mid, false); await wait(0.4)
	note("twist rotates", str(hud.get_camera()) != str(before), [hud.get_camera().position, hud.get_camera().height_above_ground, hud.get_camera().angle])
	await shot("8-after-twist")
	var keeper: Node = load("res://phone/left_off.gd").new()
	keeper.folder = shots
	var began := Time.get_ticks_msec()
	add_child(keeper)
	var kept: bool = keeper.keep()
	var took := Time.get_ticks_msec() - began
	var check: Dictionary = get_tree().current_scene._world.check_save(shots.path_join("left-off.obfmesave"))
	note("leaving the app saves the battle, well within the seconds a phone allows", kept and check.get("ok", false) and took < 2000, took)
	keeper.queue_free()
	note("the camera stayed still during selection and orders", steady, "")
	print("TOUCH DONE %d of %d" % [results.count(true), results.size()])
	get_tree().quit(0 if not results.has(false) else 1)
