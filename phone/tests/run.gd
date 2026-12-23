# godot --headless --path phone -s tests/run.gd
extends SceneTree

const Gestures := preload("../touch_gestures.gd")
const TouchInput := preload("../touch_input.gd")
const TouchDock := preload("../touch_dock.gd")
const Menu := preload("../touch_menu.gd")
const CloudSaves := preload("../cloud_saves.gd")
var failed := 0
var checks := 0


class FakeHud extends Node:
	var log: Array = []
	var picked: Array = []
	func select_object_with_message(id: int) -> bool: picked.append(id); return true
	var view_options := {"alternate_mouse": true}
	func set_view_options(o: Dictionary) -> void: view_options.merge(o, true)
	func trackpad_pan(d: Vector2, at: Vector2) -> bool:
		if at.y > 500: return false             # the command bar
		if d != Vector2.ZERO: log.append(["pan", d * 40.0])
		return true
	func trackpad_zoom(f: float, _at: Vector2) -> bool: log.append(["zoom", f]); return true
	func trackpad_rotate(d: float, _at: Vector2) -> bool: log.append(["rotate", d]); return true


class Recorder extends Node:
	var log: Array = []
	func _input(e: InputEvent) -> void:
		if e is InputEventMouseButton: log.append([e.button_index, e.pressed, e.position, e.double_click, Engine.get_process_frames()])


func check(name: String, got: Variant, want: Variant) -> void:
	checks += 1
	if got != want:
		failed += 1
		printerr("FAIL %s: got %s, want %s" % [name, got, want])


func kinds(g: RefCounted) -> Array: return g.take().map(func(a): return a.kind)


func _initialize() -> void:
	var P := Vector2(100, 100)
	var g := Gestures.new()
	g.touch(0, P, true, 0.0, true); g.touch(0, P, false, 0.1, true)
	g.touch(0, P, true, 0.2, true); g.touch(0, P, false, 0.25, true)
	g.touch(0, P, true, 0.3, true); g.touch(0, P, false, 0.35, true)
	check("tap, double tap, then a fresh tap", g.take().map(func(a): return [a.kind, a.double]), [["tap", false], ["tap", true], ["tap", false]])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.drag(0, P + Vector2(5, 0), 0.05); g.touch(0, P + Vector2(5, 0), false, 0.1, true)
	check("a shaky tap is still a tap", kinds(g), ["tap"])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.drag(0, P + Vector2(20, 0), 0.05); g.drag(0, P + Vector2(30, 5), 0.1); g.tick(1.0); g.touch(0, P, false, 1.1, true)
	var sum := Vector2.ZERO
	for a in g.take():
		check("drag only pans", a.kind, "pan"); sum += a.delta
	check("the pan covers the whole drag", sum, Vector2(30, 5))

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.tick(0.2); g.tick(0.4); g.drag(0, P + Vector2(50, 50), 0.5); g.touch(0, P + Vector2(60, 60), false, 0.6, true)
	check("hold then drag draws a box", g.take().map(func(a): return [a.kind, a.at]), [["hold", P], ["press", P], ["move", P + Vector2(50, 50)], ["release", P + Vector2(60, 60)]])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.drag(0, P + Vector2(50, 50), 0.5); g.touch(0, P + Vector2(50, 50), false, 0.6, true)
	check("a hold survives a stutter that swallowed the frames", kinds(g), ["hold", "press", "move", "release"])
	g.touch(0, P, true, 1.0, true); g.touch(0, P, false, 1.6, true)
	check("a long press ending in a stutter is not a tap", kinds(g), ["hold"])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.tick(0.4); g.touch(0, P, false, 0.6, true)
	check("holding still gives no order", kinds(g), ["hold"])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.touch(1, P + Vector2(80, 0), true, 0.03, true); g.touch(0, P, false, 0.15, true); g.touch(1, P, false, 0.18, true)
	check("two-finger tap cancels, nothing else", kinds(g), ["cancel"])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.touch(1, P + Vector2(100, 0), true, 0.03, true)
	var f := 1.0
	for i in 10: g.drag(1, P + Vector2(100 + 10 * (i + 1), 0), 0.1)
	for a in g.take():
		check("a straight pinch never rotates", a.kind != "rotate", true)
		if a.kind == "zoom": f *= a.factor
	check("pinch zooms in about 1.7x", f > 1.6 and f <= 2.0, true)
	g.touch(1, P, false, 0.5, true); g.drag(0, P + Vector2(90, 0), 0.6); g.touch(0, P, false, 0.7, true)
	check("the finger left behind does nothing", kinds(g), [])

	g = Gestures.new()
	g.touch(0, P, true, 0.0, true); g.touch(1, P + Vector2(200, 0), true, 0.03, true)
	var turned := 0.0
	for i in 30: g.drag(1, P + Vector2.from_angle(deg_to_rad(i + 1)) * 200.0, 0.1)
	for a in g.take():
		check("a twist does not zoom", a.kind != "zoom", true)
		if a.kind == "rotate": turned += rad_to_deg(a.radians)
	check("twist turns about 21 degrees", turned > 19.0 and turned < 23.0, true)

	g = Gestures.new()
	g.touch(0, P, true, 0.0, false); g.touch(1, P * 2, true, 0.1, true); g.drag(1, P * 3, 0.2); g.drag(0, P + Vector2(9, 0), 0.2)
	g.touch(0, P, false, 0.3, true); g.drag(1, P * 4, 0.35); g.touch(1, P * 4, false, 0.4, true)
	check("on the interface only the first finger is the mouse", g.take().map(func(a): return [a.kind, a.at]), [["press", P], ["move", P + Vector2(9, 0)], ["release", P]])
	g.touch(0, P, true, 0.0, true); g.tick(0.5); g.drag(0, P * 2, 0.6); g.touch(1, P * 5, true, 0.7, true); g.drag(1, P * 6, 0.8); g.touch(1, P * 6, false, 0.9, true); g.touch(0, P * 2, false, 1.0, true)
	check("a second finger cannot change a selection box", g.take().map(func(a): return [a.kind, a.at]), [["hold", P], ["press", P], ["move", P * 2], ["release", P * 2]])
	g.touch(0, P, true, 0.0, false); g.reset()
	check("losing the screen aborts the press", kinds(g), ["press", "abort"])
	_layout()
	_menus()
	_nodes.call_deferred()


## Stands in for OpenBFME's menu player.
class FakeShell:
	var gadgets: Array = []
	var buttons := {}                     # level -> buttons
	var stack := PackedStringArray(["Skirmish.apt"])
	var pause := {"open": false}
	func get_stage_size() -> Vector2: return Vector2(1280, 720)
	func stage_to_window(p: Vector2) -> Vector2: return p
	func list_gadgets() -> Array: return gadgets
	func list_buttons(level: int) -> Array: return buttons.get(level, [])
	func shell_stack() -> PackedStringArray: return stack
	func shell_top_level() -> int: return 2
	func quit_menu(_r: Dictionary) -> Dictionary: return pause


func _menus() -> void:
	var m := Menu.new(); m.view = Vector2(1280, 720); m.mm = 10.0
	var s := FakeShell.new()
	var gadget := func(kind: String, r: Rect2, open := false) -> Dictionary:
		return {"hidden": false, "enabled": true, "kind": kind, "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y, "text": "", "open": open}
	check("a short menu is enlarged, never past the edges", Menu.fit(Rect2(540, 260, 200, 200), 30.0, m.view, m.mm).get_scale().x > 2.19, true)
	check("a full menu is left alone", Menu.fit(Rect2(0, 0, 1280, 720), 10.0, m.view, m.mm), Transform2D.IDENTITY)
	m.pinch(2.0, Vector2(300, 200))
	check("the point under a pinch stays put", m.to_screen(Vector2(300, 200)), Vector2(300, 200))
	m.lift = 50.0
	check("a raised menu still takes touches where it is drawn", m.to_canvas(m.to_screen(Vector2(400, 300))), Vector2(400, 300))
	m.reset()
	check("a field clear of the keyboard is not raised", m.lift_for(Rect2(0, 100, 100, 30), 300.0), 0.0)
	check("a field behind the keyboard is raised", m.lift_for(Rect2(0, 600, 100, 30), 300.0), 230.0)
	s.gadgets = [gadget.call("button", Rect2(100, 100, 100, 20)), gadget.call("combo", Rect2(400, 100, 100, 20)), gadget.call("combo", Rect2(400, 130, 100, 20))]
	check("a near miss presses the control", m.aim(s, Vector2(150, 140)).at, Vector2(150, 117))
	check("a far miss presses nothing", m.aim(s, Vector2(150, 190)).kind, "")
	check("a closed box is pressed", m.aim(s, Vector2(450, 140)).kind, "combo")
	s.gadgets[1].open = true; s.gadgets[1].h = 150.0
	check("the rows of an open box lie over the box below", m.aim(s, Vector2(450, 140)).kind, "list")
	check("its scroll bar is still pressed", m.aim(s, Vector2(490, 140)).kind, "combo")
	check("without a pause menu the screen on top counts", Menu.top(s), {"screen": "Skirmish.apt", "level": 2})
	s.stack = PackedStringArray(["Palantir.apt"]); s.pause = {"open": true, "level": 3}
	check("the pause menu counts, not the battle panel below it", Menu.top(s), {"screen": "QuitMenu.apt", "level": 3})


func _layout() -> void:
	check("9 mm on a 400 dpi phone", snappedf(TouchDock.button_size(Vector2(2400, 1080), 400.0, 1.0) / 400.0 * 25.4, 0.01), 9.0)
	var pad: float = TouchDock.button_size(Vector2(2048, 1536), 264.0, 1.0) / 264.0 * 25.4
	check("still finger-sized on a tablet", pad > 9.0 and pad < 11.0, true)
	for view: Vector2 in [Vector2(1280, 720), Vector2(1600, 720), Vector2(2400, 1080), Vector2(1024, 768)]:
		var d: float = TouchDock.button_size(view, 420.0, 1.0)
		var many := range(19).map(func(i): return {"id": "c%d" % i, "source": Vector2.ZERO, "radius": 1.0})
		var area := Rect2(Vector2(40, 0), view - Vector2(80, 20))
		var all: Array = TouchDock.arrange(many, [{"id": "a"}, {"id": "b"}, {"id": "c"}], view, area, d, true)
		var clash := 0
		var outside := 0
		for i in all.size():
			if not area.encloses(Rect2(all[i].at - Vector2(d, d) / 2, Vector2(d, d))): outside += 1
			if all[i].at.x - d / 2 < view.x * 0.35 and all[i].at.y + d / 2 > view.y * 0.67: clash += 1
			for j in i:
				if all[i].at.distance_to(all[j].at) < d: clash += 1
		var spells := range(8).map(func(i): return {"id": "spell%d" % i, "source": Vector2.ZERO, "radius": 1.0})
		var with: Array = TouchDock.arrange(many.slice(0, 12), range(6).map(func(i): return {"id": "s%d" % i}), view, area, d, true, spells)
		var hits := 0
		for i in with.size():
			if not area.encloses(Rect2(with[i].at - Vector2(d, d) / 2, Vector2(d, d))): hits += 1
			for j in i:
				if with[i].at.distance_to(with[j].at) < d: hits += 1
		check("powers fit %s without overlap" % view, [hits, with.any(func(i): return i.id == "spell0")], [0, true])
		check("19 commands fit %s without overlap" % view, [outside, clash], [0, 0])


func _nodes() -> void:
	root.size = Vector2i(1280, 720)
	var hud := FakeHud.new(); var rec := Recorder.new(); var t := TouchInput.new()
	t.hud_source = func() -> Object: return hud
	root.add_child(hud); root.add_child(rec); root.add_child(t)
	await process_frame
	t.gestures.slop = 12.0
	check("no duplicate clicks from Godot", Input.emulate_mouse_from_touch, false)
	_send(0, Vector2(300, 200), true); _send(0, Vector2(300, 200), false)
	for i in 5: await process_frame
	check("a map tap becomes one left click", rec.log.map(func(e): return e.slice(0, 4)), [[1, true, Vector2(300, 200), false], [1, false, Vector2(300, 200), false]])
	check("a tap switches to tap-to-order", hud.view_options.alternate_mouse, false)
	check("press and release on separate frames", rec.log.size() == 2 and rec.log[0][4] < rec.log[1][4], true)
	rec.log.clear()
	_send(0, Vector2(300, 200), true)
	var d := InputEventScreenDrag.new(); d.position = Vector2(340, 200); root.push_input(d, true)
	_send(0, Vector2(340, 200), false)
	for i in 3: await process_frame
	check("dragging the map moves the camera against the finger, no click", [hud.log, rec.log], [[["pan", Vector2(-40, 0)]], []])
	_send(0, Vector2(300, 600), true); _send(0, Vector2(300, 600), false)
	for i in 5: await process_frame
	check("the command bar gets a click", rec.log.map(func(e): return [e[0], e[1]]), [[1, true], [1, false]])
	var dock := TouchDock.new()
	root.add_child(dock); t.dock = dock
	dock.set_process(false); dock.size = 90.0
	dock.items = [{"id": "x", "at": Vector2(1200, 660), "source": Vector2(60, 530), "radius": 1.0}] as Array[Dictionary]
	dock.snaps = [{"at": Vector2(640, 300), "r": 20.0}] as Array[Dictionary]
	rec.log.clear(); _send(0, Vector2(1220, 640), true); _send(0, Vector2(1215, 650), false)
	for i in 5: await process_frame
	check("a dock button presses the real one", rec.log.map(func(e): return [e[1], e[2]]), [[true, Vector2(60, 530)], [false, Vector2(60, 530)]])
	rec.log.clear(); _send(0, Vector2(1220, 640), true); _send(0, Vector2(900, 300), false)
	for i in 5: await process_frame
	check("the buttons are back after a touch", dock.visible, true)
	check("sliding off a dock button cancels it", rec.log, [])
	rec.log.clear(); _send(0, Vector2(1220, 640), true); OS.delay_msec(400)
	for i in 3: await process_frame
	_send(0, Vector2(1220, 640), false)
	for i in 5: await process_frame
	check("holding a dock button only describes it", rec.log, [])
	rec.log.clear(); _send(0, Vector2(670, 300), true); _send(0, Vector2(670, 300), false); _send(0, Vector2(700, 300), true); _send(0, Vector2(700, 300), false)
	for i in 8: await process_frame
	check("a near miss hits the small control, a far one does not", rec.log.filter(func(e): return e[1]).map(func(e): return e[2]), [Vector2(640, 300), Vector2(700, 300)])
	var powers := [{"id": "1", "at": Vector2(500, 200), "rect": Rect2(480, 180, 40, 40), "active": true},
			{"id": "2", "at": Vector2(600, 200), "rect": Rect2(580, 180, 40, 40), "active": true}, {"id": "3", "at": Vector2(700, 200), "rect": Rect2(680, 180, 40, 40), "active": false}]
	t.store_source = func() -> Array: return powers
	var bought := []
	for at: Vector2 in [Vector2(505, 205), Vector2(600, 200), Vector2(505, 205), Vector2(505, 205), Vector2(505, 205), Vector2(700, 200), Vector2(700, 200)]:
		rec.log.clear(); _send(0, at, true); _send(0, at, false)
		for i in 5: await process_frame
		bought.append(rec.log.filter(func(e): return e[1]).map(func(e): return e[2]))
	check("a power is taken only by a second tap, and only when it can be", bought, [[], [], [], [Vector2(500, 200)], [], [], []])
	t.store_source = Callable(); t.foreign_source = func(p: Vector2) -> Dictionary: return {"id": 7, "pixel": p} if p.x < 400 else {}
	t.locate = func(_id: int) -> Vector2: return Vector2(310, 200)
	rec.log.clear(); _send(0, Vector2(300, 200), true); _send(0, Vector2(300, 200), false); _send(0, Vector2(302, 200), true); _send(0, Vector2(302, 200), false)
	for i in 5: await process_frame
	check("two taps on an enemy select it and give no order", [hud.picked, rec.log], [[7], []])
	_send(0, Vector2(300, 200), true); _send(0, Vector2(300, 200), false)
	await process_frame
	check("one tap on an enemy waits for a second", rec.log, [])
	OS.delay_msec(400)
	for i in 5: await process_frame
	check("then orders, where the enemy is by now", [hud.picked, rec.log.map(func(e): return [e[1], e[2]])], [[7], [[true, Vector2(310, 200)], [false, Vector2(310, 200)]]])
	var ring: Array = [["Train", "UNIT_BUILD", 100], ["Upgrade", "PLAYER_UPGRADE", 200], ["Gone", "REVIVE", -80], ["Back", "POP_VISIBLE_COMMAND_RANGE", 300]].map(
		func(b): return {"name": b[0], "command": b[1], "state": 1, "rect": Rect2(b[2], 50, 60, 60)})
	var joined: Array = TouchDock.with_ring([{"id": "arc"}], {"Train": true}, ring, Vector2(1560, 720))
	check("a building's menu joins the large buttons, once each, with the way back first", joined.map(func(i): return i.id), ["ring.Back", "arc", "ring.Upgrade"])
	check("a large button gives way to one over a building", [TouchDock.covers(Vector2(100, 100), 90.0, Rect2(120, 60, 60, 60)), TouchDock.covers(Vector2(100, 100), 90.0, Rect2(220, 60, 60, 60))], [true, false])
	_cloud()
	print("%d checks, %d failed" % [checks, failed])
	quit(1 if failed else 0)


## Two devices sharing saved games through one iCloud folder, all on this computer.
func _cloud() -> void:
	var root := OS.get_temp_dir().path_join("bfme-cloud-test-%d" % Time.get_ticks_usec())
	var cloud := root.path_join("cloud")
	DirAccess.make_dir_recursive_absolute(cloud)
	var devices: Array = []
	for n in ["iphone", "ipad"]:
		var d: Node = CloudSaves.new()
		d.local = root.path_join(n)
		d.cloud = cloud
		d.set("_record", root.path_join(n + ".json"))
		DirAccess.make_dir_recursive_absolute(d.local)
		devices.append(d)
	var phone: Node = devices[0]
	var pad: Node = devices[1]
	var write := func(d: Node, name: String, text: String) -> void:
		var f := FileAccess.open(d.local.path_join(name), FileAccess.WRITE)
		f.store_string(text)
		f.close()
	var read := func(d: Node, name: String) -> String: return FileAccess.get_file_as_string(d.local.path_join(name))
	var listed := func(d: Node) -> Array:
		var names := Array(DirAccess.get_files_at(d.local))
		names.sort()
		return names
	# files written "just now" wait a few seconds: let the test's files count as settled
	for d in devices: d.settled_ms = 0

	write.call(phone, "Rohan.obfmesave", "one")
	phone._share(); pad._share()
	check("a save made on the phone reaches the iPad", read.call(pad, "Rohan.obfmesave"), "one")

	write.call(pad, "Rohan.obfmesave", "two")
	pad._share(); phone._share()
	check("a change on the iPad reaches the phone", read.call(phone, "Rohan.obfmesave"), "two")

	DirAccess.remove_absolute(phone.local.path_join("Rohan.obfmesave"))
	phone._share(); pad._share()
	check("a save deleted on one device goes on the other", listed.call(pad), [])

	write.call(phone, "Gondor.obfmesave", "phone's")
	write.call(pad, "Gondor.obfmesave", "iPad's")
	phone._share(); pad._share(); phone._share()
	check("both changed: the iPad keeps both", [read.call(pad, "Gondor.obfmesave"), read.call(pad, "Gondor (other device).obfmesave")], ["iPad's", "phone's"])
	pad._share(); phone._share()
	check("and so does the phone, in the end", listed.call(phone), ["Gondor (other device).obfmesave", "Gondor.obfmesave"])

	FileAccess.open(cloud.path_join(".Isengard.obfmesave.icloud"), FileAccess.WRITE).close()
	pad._share()
	check("a save iCloud has not brought yet is left for next time", listed.call(pad).has("Isengard.obfmesave"), false)
	check("and is counted as on its way", [pad.pending, phone.pending], [1, 0])

	# the battle left off on the phone, against the saved games there
	var keeper: Node = load("res://left_off.gd").new()
	keeper.folder = root.path_join("phone-data")
	DirAccess.make_dir_recursive_absolute(keeper.folder)
	OS.delay_msec(1100)
	write.call(phone, "Rohan.obfmesave", "older")
	OS.delay_msec(1100)
	var f := FileAccess.open(keeper.folder.path_join(keeper.FILE), FileAccess.WRITE)
	f.store_string("left off")
	f.close()
	check("older saves leave the battle to resume", keeper.newer_save(phone.local), "")
	keeper.cloud = phone
	phone.pending = 1
	check("a save still on its way from iCloud does not", keeper.newer_save(phone.local), "1 on the way from iCloud")
	phone.pending = 0
	OS.delay_msec(1100)
	write.call(phone, "Mordor.obfmesave", "from the iPad")
	check("nor does a newer one", keeper.newer_save(phone.local), "Mordor.obfmesave")
	keeper.free()
	for d in devices: d.free()


func _send(i: int, at: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = i; e.position = at; e.pressed = down
	root.push_input(e, true)
