# godot --headless --path phone -s tests/run.gd
extends SceneTree

const Gestures := preload("../touch_gestures.gd")
const TouchInput := preload("../touch_input.gd")
var failed := 0
var checks := 0


class FakeHud extends Node:
	var log: Array = []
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
	_nodes.call_deferred()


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
	print("%d checks, %d failed" % [checks, failed])
	quit(1 if failed else 0)


func _send(i: int, at: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = i; e.position = at; e.pressed = down
	root.push_input(e, true)
