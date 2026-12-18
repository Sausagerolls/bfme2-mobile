# Makes OpenBFME's menus usable with a finger. GPL-3.0.
# The menus are drawn on the window's canvas, so enlarging that canvas enlarges them; touches are converted to match.
# Also finds which control a finger meant, and which field wants the keyboard.
extends RefCounted

const CONTROL_MM := 7.0          # enlarge a menu until its smallest control is about this tall, if it fits
const REACH_MM := 3.5            # a touch this close to a control counts as on it
const MOST := 2.2                # automatic; a pinch may go to MOST_PINCH
const MOST_PINCH := 4.0
const SCROLL_BAR := 34.0         # width of a drop-down list's scroll bar, in the menus' own units
const PRESSABLE := ["button", "radio", "checkbox", "slider", "combo", "list", "entry"]

var view := Vector2(1280, 720)
var mm := 10.0                   # pixels in a millimetre of glass
var now := Transform2D.IDENTITY  # canvas -> screen, as drawn
var goal := Transform2D.IDENTITY
var lift := 0.0                  # raised this far, to keep a text field above the phone's keyboard
var pinched := false             # the player chose the size; leave it until the screen changes
var wants_pinch := false         # controls are small here and only a pinch can help
var _screen := ""
var _settled := 0              # when the new screen's opening animation is over, in ms
var _seen := Transform2D.IDENTITY


static func pixels_per_mm(v: Vector2, dpi: float, scale: float) -> float:
	return dpi / 25.4 / maxf(scale, 0.01) if dpi > 0.0 else v.y / 68.0


## The transform that shows `content` as large as needed, never past the canvas edges.
static func fit(content: Rect2, smallest: float, v: Vector2, per_mm: float) -> Transform2D:
	if content.size.x <= 0.0 or content.size.y <= 0.0 or smallest <= 0.0:
		return Transform2D.IDENTITY
	var room := v / (content.size + Vector2(content.size.y, content.size.y) * 0.24)
	var z := minf(minf(room.x, room.y), minf(CONTROL_MM * per_mm / smallest, MOST))
	return placed(z, v * 0.5 - content.get_center() * z, v) if z > 1.08 else Transform2D.IDENTITY


static func placed(z: float, origin: Vector2, v: Vector2) -> Transform2D:
	z = clampf(z, 1.0, MOST_PINCH)
	return Transform2D(0.0, Vector2(z, z), 0.0, origin.clamp(v - v * z, Vector2.ZERO))


func to_canvas(at: Vector2) -> Vector2:
	return now.affine_inverse() * (at + Vector2(0, lift))


func to_screen(at: Vector2) -> Vector2:
	return now * at - Vector2(0, lift)


func pinch(factor: float, at: Vector2) -> void:
	var z := clampf(now.get_scale().x * factor, 1.0, MOST_PINCH)
	now = placed(z, at + Vector2(0, lift) - to_canvas(at) * z, view)
	goal = now
	pinched = true


func pan(delta: Vector2) -> void:
	now = placed(now.get_scale().x, now.origin + delta, view)
	goal = now
	pinched = true


func reset() -> void:
	now = Transform2D.IDENTITY
	goal = now
	lift = 0.0
	_seen = now
	pinched = false
	wants_pinch = false
	_screen = ""


func step(delta: float) -> void:
	now = goal if _near(now, goal) else now.interpolate_with(goal, minf(1.0, delta * 12.0))


static func _near(a: Transform2D, b: Transform2D) -> bool:
	return absf(a.x.x - b.x.x) < 0.005 and a.origin.distance_to(b.origin) < 1.0


## The menu in front: {screen, level}. The pause menu lies over the battle and is not in OpenBFME's stack of screens.
static func top(shell: Object) -> Dictionary:
	var stack: PackedStringArray = shell.shell_stack()
	var screen: String = stack[-1] if not stack.is_empty() else ""
	if screen == "Palantir.apt":
		var pause: Dictionary = shell.quit_menu({"kind": "state"})
		if pause.get("open", false):
			return {"screen": "QuitMenu.apt", "level": pause.level}
	return {"screen": screen, "level": shell.shell_top_level()}


## Everything that can be pressed now: {rect (canvas), kind, text}
func controls(shell: Object) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var stage := Rect2(Vector2.ZERO, shell.get_stage_size()).grow(3.0)
	var combos: Array[Rect2] = []
	for g in shell.list_gadgets():
		if g.hidden or not g.enabled or not g.kind in PRESSABLE:
			continue
		var r := Rect2(g.x, g.y, g.w, g.h)
		if g.kind == "combo":
			combos.append(r.grow(2.0))
		var open: bool = g.get("open", false)
		if open:                         # an open box is as tall as its rows; beside them is its scroll bar
			out.append({"rect": Rect2(r.position, r.size - Vector2(SCROLL_BAR, 0)), "kind": "list", "text": "", "open": true})
		out.append({"rect": r, "kind": g.kind, "text": g.get("text", ""), "open": open})
	for b in shell.list_buttons(top(shell).level):
		var r: Rect2 = b.get("hit_bounds", b.bounds)
		# skip what is covered, and the invisible sheets that stop presses reaching the screen below
		if b.seen and b.hittable and stage.encloses(r):
			out.append({"rect": r, "kind": "button", "text": ""})
	out = out.filter(func(c): return c.kind != "entry" or not combos.any(func(k): return k.encloses(c.rect)))
	for c in out:
		var a: Vector2 = shell.stage_to_window(c.rect.position)
		c.rect = Rect2(a, shell.stage_to_window(c.rect.end) - a)
	return out


## What a finger at `at` (screen) meant: {at (screen), kind, text}
func aim(shell: Object, at: Vector2) -> Dictionary:
	var p := to_canvas(at)
	var all := controls(shell)
	var inside := {}
	for c in all:
		if c.get("open", false) and c.rect.has_point(p):      # its rows lie over other controls
			return {"at": at, "kind": c.kind, "text": c.text, "rect": c.rect}
	for c in all:
		if c.rect.has_point(p) and (inside.is_empty() or c.rect.get_area() < inside.rect.get_area()):
			inside = c
	if not inside.is_empty():
		return {"at": at, "kind": inside.kind, "text": inside.text, "rect": inside.rect}
	var nearest := REACH_MM * mm / now.get_scale().x
	var out := {"at": at, "kind": "", "text": ""}
	for c in all:
		if c.kind == "list":
			continue
		var edge := minf(3.0, minf(c.rect.size.x, c.rect.size.y) * 0.5)
		var q: Vector2 = p.clamp(c.rect.position + Vector2(edge, edge), c.rect.end - Vector2(edge, edge))
		if p.distance_to(q) < nearest:
			nearest = p.distance_to(q)
			out = {"at": to_screen(q), "kind": c.kind, "text": c.text, "rect": c.rect}
	return out


## How far to raise the menu so that `field` (canvas) clears a keyboard covering the bottom `covered` pixels.
func lift_for(field: Rect2, covered: float) -> float:
	return maxf(0.0, (now * field.end).y + 2.0 * mm - (view.y - covered)) if covered > 0.0 else 0.0


## Choose the size for the screen that is up. Called a few times a second, never while a finger is down.
func look(shell: Object) -> void:
	var screen: String = top(shell).screen
	if screen != _screen:
		_screen = screen
		pinched = false
		_settled = Time.get_ticks_msec() + (4000 if screen == "MainMenu.apt" else 300)
	if pinched or Time.get_ticks_msec() < _settled:
		return
	var content := Rect2()
	var smallest := INF
	for c in controls(shell):
		content = c.rect if content.size == Vector2.ZERO else content.merge(c.rect)
		if c.kind != "list" and c.kind != "slider":
			smallest = minf(smallest, c.rect.size.y)
	var want := Transform2D.IDENTITY if smallest == INF else fit(content, smallest, view, mm)
	if _near(want, _seen):          # the same twice: the screen has finished moving
		goal = want
		wants_pinch = smallest < INF and smallest * want.get_scale().x < CONTROL_MM * mm * 0.6
	_seen = want
