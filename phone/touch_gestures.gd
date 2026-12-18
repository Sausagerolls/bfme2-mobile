# Touch gestures for the OpenBFME phone build. GPL-3.0.
# Turns raw touches into a list of actions. No nodes and no clock of its own, so it can be tested exactly.
extends RefCounted

const HOLD_TIME := 0.35        # seconds still before a hold
const DOUBLE_TAP_TIME := 0.35
const TWO_FINGER_TAP_TIME := 0.30
const TWIST_START := deg_to_rad(8.0)   # below this a pinch never turns the camera
const PINCH_START := 1.06

enum Mode { IDLE, PENDING, PAN, BOX, HOLD, POINTER, TWO, WAIT_RELEASE, LIST, SCROLL }

var slop := 12.0               # pixels a resting finger may wander; set from the screen density
var actions: Array[Dictionary] = []
var mode := Mode.IDLE
var _points := {}              # finger index -> position
var _first := 0                # the finger that began the gesture
var _start := Vector2.ZERO
var _start_time := 0.0
var _last_tap := Vector2.INF
var _last_tap_time := -10.0
var _two_time := 0.0
var _two_moved := false
var _two_dist := 1.0
var _two_angle := 0.0
var _zooming := false
var _twisting := false
var _two_center := Vector2.ZERO
var _two_origin := Vector2.ZERO
var _menu := false             # two fingers may take over from a press, to enlarge the menu


func take() -> Array[Dictionary]:
	var out := actions
	actions = []
	return out


func _emit(kind: String, at: Vector2, extra := {}) -> void:
	var a := {"kind": kind, "at": at}
	a.merge(extra)
	actions.append(a)


## on_map: the finger landed on the battlefield, not on a button or menu
## menu: "" in a battle; otherwise what is under the finger in a menu: "list" or anything else
func touch(index: int, at: Vector2, down: bool, now: float, on_map: bool, menu := "") -> void:
	if down:
		_points[index] = at
		if _points.size() == 1:
			_first = index
			_start = at
			_start_time = now
			_menu = menu != ""
			if menu == "list":
				mode = Mode.LIST          # a tap picks a row, a drag scrolls
			elif on_map:
				mode = Mode.PENDING
			else:
				mode = Mode.POINTER
				_emit("press", at)
		elif _points.size() == 2 and mode in [Mode.PENDING, Mode.PAN, Mode.HOLD]:
			_begin_two(now)
		elif _points.size() == 2 and _menu and mode in [Mode.POINTER, Mode.LIST, Mode.SCROLL]:
			if mode == Mode.POINTER:
				_emit("abort", _start)
			_begin_two(now)
		elif mode == Mode.TWO:
			mode = Mode.WAIT_RELEASE      # a third finger: stop rather than guess
		return
	if not _points.has(index):
		return
	tick(now)                         # no frame may have run since the hold time passed
	_points.erase(index)
	match mode:
		Mode.PENDING:
			var twice := now - _last_tap_time <= DOUBLE_TAP_TIME and at.distance_to(_last_tap) <= slop * 3.0
			_emit("tap", _start, {"double": twice})
			_last_tap = _start
			_last_tap_time = -10.0 if twice else now
		Mode.LIST:
			_emit("tap", _start, {"double": false})
		Mode.BOX, Mode.POINTER:
			if index != _first:
				return                        # an extra finger came and went
			_emit("release", at)
		Mode.TWO:
			if not _two_moved and now - _two_time <= TWO_FINGER_TAP_TIME:
				_emit("cancel", _two_origin)
	if _points.is_empty():
		mode = Mode.IDLE
	else:
		mode = Mode.WAIT_RELEASE          # the finger left behind must not pan or tap


func drag(index: int, at: Vector2, now: float) -> void:
	if not _points.has(index):
		return
	var before: Vector2 = _points[index]
	tick(now)
	_points[index] = at
	match mode:
		Mode.PENDING:
			if at.distance_to(_start) > slop:
				mode = Mode.PAN
				_emit("pan", at, {"delta": at - _start})
		Mode.PAN:
			_emit("pan", at, {"delta": at - before})
		Mode.LIST:
			if at.distance_to(_start) > slop:
				mode = Mode.SCROLL
				_emit("scroll", _start, {"delta": at.y - _start.y})
		Mode.SCROLL:
			_emit("scroll", _start, {"delta": at.y - before.y})
		Mode.HOLD:
			if at.distance_to(_start) > slop:
				mode = Mode.BOX
				_emit("press", _start)
				_emit("move", at)
		Mode.BOX, Mode.POINTER:
			if index == _first:
				_emit("move", at)
		Mode.TWO:
			_drag_two()


func tick(now: float) -> void:
	if mode == Mode.PENDING and now - _start_time >= HOLD_TIME:
		mode = Mode.HOLD
		_emit("hold", _start)


## The app lost the screen: let go of everything without giving an order.
func reset() -> void:
	if mode in [Mode.BOX, Mode.POINTER]:
		_emit("abort", _start)
	_points.clear()
	mode = Mode.IDLE


func _begin_two(now: float) -> void:
	mode = Mode.TWO
	_two_time = now
	_two_moved = false
	_zooming = false
	_twisting = false
	var p := _points.values()
	_two_center = (p[0] + p[1]) / 2.0
	_two_origin = _two_center
	_two_dist = maxf(p[0].distance_to(p[1]), 1.0)
	_two_angle = (p[1] - p[0]).angle()


func _drag_two() -> void:
	var p := _points.values()
	var center: Vector2 = (p[0] + p[1]) / 2.0
	var dist := maxf(p[0].distance_to(p[1]), 1.0)
	var angle: float = (p[1] - p[0]).angle()
	if not _two_moved and center.distance_to(_two_origin) > slop:
		_two_moved = true
	if not _zooming and absf(dist - _two_dist) > slop and maxf(dist / _two_dist, _two_dist / dist) > PINCH_START:
		_zooming = true
		_two_moved = true
		_two_dist = dist                  # start from here, so the view does not jump
	if not _twisting and dist > slop * 4.0 and absf(angle_difference(_two_angle, angle)) > TWIST_START:
		_twisting = true
		_two_moved = true
		_two_angle = angle
	if not _two_moved:
		return
	if center != _two_center:
		_emit("pan", center, {"delta": center - _two_center})
		_two_center = center
	if _zooming and dist != _two_dist:
		_emit("zoom", center, {"factor": dist / _two_dist})
		_two_dist = dist
	if _twisting and angle != _two_angle:
		_emit("rotate", center, {"radians": angle_difference(_two_angle, angle)})
		_two_angle = angle
