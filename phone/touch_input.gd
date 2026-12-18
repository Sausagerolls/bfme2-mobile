# Connects touch gestures to OpenBFME. GPL-3.0.
# Uses only what the in-game screen already offers: trackpad_pan / _zoom / _rotate for the camera, and
# ordinary mouse events for the rest. Outside a battle one finger is simply the mouse.
extends Node

const Gestures := preload("touch_gestures.gd")
const PAN_UNITS := 40.0        # InGameHudNode::trackpad_pan multiplies its input by this

var gestures := Gestures.new()
var dock: CanvasLayer = null   # the enlarged buttons, if any
var _dock_finger := -1
var _dock_item := {}
var _dock_time := 0.0
var _dock_held := false
var _shift := {}               # finger -> correction, for a touch that landed beside a small control
var hud_source := Callable()   # returns the in-game screen, or null in menus
var _clock := Callable(func() -> float: return Time.get_ticks_msec() / 1000.0)
var _queue: Array[InputEvent] = []
var _held := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS     # menus opened over a paused game still need touch
	process_priority = -100
	Input.emulate_mouse_from_touch = false      # otherwise every touch would also arrive as a click
	gestures.slop = maxf(12.0, DisplayServer.screen_get_dpi() * 0.07)   # about 2 mm


func _hud() -> Object:
	var h: Variant = hud_source.call() if hud_source.is_valid() else null
	return h if is_instance_valid(h) else null


## A zero pan is accepted only where the camera may move: over the battlefield, with no menu open.
func _on_map(at: Vector2) -> bool:
	var h := _hud()
	return h != null and h.trackpad_pan(Vector2.ZERO, at)


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.canceled:
			_let_go()
		elif not _dock_touch(event):
			if event.pressed and dock != null and gestures.mode == Gestures.Mode.IDLE:
				_shift[event.index] = dock.snap(event.position) - event.position
			var at: Vector2 = event.position + _shift.get(event.index, Vector2.ZERO)
			gestures.touch(event.index, at, event.pressed, _clock.call(), event.pressed and _on_map(at))
			if not event.pressed:
				_shift.erase(event.index)
	elif event is InputEventScreenDrag:
		if event.index != _dock_finger:
			gestures.drag(event.index, event.position + _shift.get(event.index, Vector2.ZERO), _clock.call())
	else:
		return
	get_viewport().set_input_as_handled()


## Returns true when the finger belongs to an enlarged button.
func _dock_touch(event: InputEventScreenTouch) -> bool:
	if dock == null:
		return false
	if event.pressed:
		if _dock_finger != -1 or gestures.mode != Gestures.Mode.IDLE:
			return false
		_dock_item = dock.pick(event.position)
		if _dock_item.is_empty():
			return false
		_dock_finger = event.index
		_dock_time = _clock.call()
		_dock_held = false
		dock.press(_dock_item.id)
		return true
	if event.index != _dock_finger:
		return false
	_dock_finger = -1
	dock.press("")
	dock.visible = true
	# a short press that ends on the same button; a long one only showed its description
	if not _dock_held and dock.pick(event.position).get("id", "") == _dock_item.id:
		_perform({"kind": "tap", "at": _dock_item.source, "double": false})
	# leave the small button, or its description would stay open; a building to place then shows mid-screen
	_perform({"kind": "hold", "at": get_viewport().get_visible_rect().size * Vector2(0.5, 0.42)})
	return true


func _let_go() -> void:
	gestures.reset()
	_shift.clear()
	if _dock_finger != -1:
		_dock_finger = -1
		dock.press("")
		dock.visible = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_let_go()


func _process(_delta: float) -> void:
	gestures.tick(_clock.call())
	if _dock_finger != -1 and not _dock_held and _clock.call() - _dock_time >= Gestures.HOLD_TIME:
		_dock_held = true
		dock.visible = false                  # the description opens underneath
		_move(_dock_item.source)              # the game shows the description of what the pointer rests on
	for a in gestures.take():
		_perform(a)
	# at most one button change per frame, as a real mouse gives: the game looks at what is under the pointer between them
	while not _queue.is_empty():
		var e: InputEvent = _queue.pop_front()
		if e is InputEventMouseButton:
			_held = e.pressed and e.button_index == MOUSE_BUTTON_LEFT
		get_viewport().push_input(e, true)
		if e is InputEventMouseButton:
			break


func _perform(a: Dictionary) -> void:
	var at: Vector2 = a.at
	var h := _hud()
	if h != null and a.kind in ["tap", "press", "cancel", "hold"]:
		# A tap must give orders, and a finger near the edge must not scroll. OpenBFME puts the options screen's values back
		# whenever it applies its options, so say it each time.
		h.set_view_options({"alternate_mouse": false, "edge_scroll_mode": "off"})
	match a.kind:
		"tap":
			_move(at)
			_button(MOUSE_BUTTON_LEFT, true, at, a.double)
			_button(MOUSE_BUTTON_LEFT, false, at)
		"cancel":
			_move(at)
			_button(MOUSE_BUTTON_RIGHT, true, at)
			_button(MOUSE_BUTTON_RIGHT, false, at)
		"press":
			_move(at)
			_button(MOUSE_BUTTON_LEFT, true, at)
		"move", "hold":
			_move(at)
		"release":
			_move(at)
			_button(MOUSE_BUTTON_LEFT, false, at)
		"abort":                                # let go off-screen, so no button under the finger is pressed
			_move(Vector2(-1, -1))
			_button(MOUSE_BUTTON_LEFT, false, Vector2(-1, -1))
		"pan":                                  # the ground follows the finger, so the camera goes the other way
			if h != null:
				h.trackpad_pan(-a.delta / PAN_UNITS, at)
		"zoom":
			if h != null:
				h.trackpad_zoom(a.factor, at)
		"rotate":
			if h != null:
				h.trackpad_rotate(rad_to_deg(a.radians), at)


func _move(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if _held else 0
	_queue.append(e)


func _button(button: MouseButton, down: bool, at: Vector2, twice := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = down
	e.double_click = twice
	e.position = at
	e.global_position = at
	_queue.append(e)
