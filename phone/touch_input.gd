# Connects touch gestures to OpenBFME. GPL-3.0.
# Uses only what the in-game screen already offers: trackpad_pan / _zoom / _rotate for the camera, and
# ordinary mouse events for the rest. Outside a battle one finger is simply the mouse.
extends Node

const Gestures := preload("touch_gestures.gd")
const PAN_UNITS := 40.0        # InGameHudNode::trackpad_pan multiplies its input by this

var gestures := Gestures.new()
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
			gestures.reset()
		else:
			gestures.touch(event.index, event.position, event.pressed, _clock.call(), event.pressed and _on_map(event.position))
	elif event is InputEventScreenDrag:
		gestures.drag(event.index, event.position, _clock.call())
	else:
		return
	get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		gestures.reset()


func _process(_delta: float) -> void:
	gestures.tick(_clock.call())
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
