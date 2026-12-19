# Connects touch gestures to OpenBFME. GPL-3.0.
# Uses only what the in-game screen already offers: trackpad_pan / _zoom / _rotate for the camera, and
# ordinary mouse events for the rest. Outside a battle one finger is simply the mouse.
extends Node

const Gestures := preload("touch_gestures.gd")
const Menu := preload("touch_menu.gd")
const LOOK_EVERY := 0.15       # seconds between looks at a menu
const SCROLL_MM := 4.0         # a list moves one notch for this much finger
const PAN_UNITS := 40.0        # InGameHudNode::trackpad_pan multiplies its input by this

var gestures := Gestures.new()
var menu := Menu.new()
var menu_source := Callable()  # returns OpenBFME's menu player while a menu is up, or null
var keyboard := Callable(_show_keyboard)
var dpi := 0.0                 # 0: unknown
var _look_due := 0.0
var _scrolled := 0.0
var _typing := false
var _field := Rect2()            # the text field being typed in, on the canvas
var _keyboard_up := false
var store_source := Callable()  # returns the powers screen's powers, {id, at, rect, active}, or nothing when it is closed
var _power := {}               # the power under the finger
var _power_finger := -1
var _power_read := ""          # the power whose description is up; a second tap takes it
var _hint: CanvasLayer = null
var _hinted := false           # the pinch hint was shown since the app started
var dock: CanvasLayer = null   # the enlarged buttons, if any
var _dock_finger := -1
var _dock_item := {}
var _dock_time := 0.0
var _dock_held := false
var foreign_source := Callable()  # (point) -> {id, pixel} of another player's thing there, when a tap would send our units at it; or {}
var locate := Callable()       # (id) -> where that thing is on the screen now, or Vector2.INF
var _waiting := {}             # a tap on such a thing, held back in case a second one follows: {id, at, pixel, due}
var _ignored := {}             # the finger that closed the help card
var _shift := {}               # finger -> correction, for a touch that landed beside a small control
var hud_source := Callable()   # returns the in-game screen, or null in menus
var _clock := Callable(func() -> float: return Time.get_ticks_msec() / 1000.0)
var _queue: Array[InputEvent] = []
var _held := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS     # menus opened over a paused game still need touch
	process_priority = -100
	Input.emulate_mouse_from_touch = false      # otherwise every touch would also arrive as a click
	if OS.has_feature("mobile"):
		dpi = DisplayServer.screen_get_dpi()
	gestures.slop = maxf(12.0, DisplayServer.screen_get_dpi() * 0.07)   # about 2 mm


func _hud() -> Object:
	var h: Variant = hud_source.call() if hud_source.is_valid() else null
	return h if is_instance_valid(h) else null


func _menu() -> Object:
	var m: Variant = menu_source.call() if menu_source.is_valid() else null
	return m if is_instance_valid(m) else null


## A zero pan is accepted only where the camera may move: over the battlefield, with no menu open.
func _on_map(at: Vector2) -> bool:
	var h := _hud()
	return h != null and h.trackpad_pan(Vector2.ZERO, at)


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.canceled:
			_let_go()
		elif not _dock_touch(event) and not _power_touch(event):
			var shell := _menu()
			var under := "none" if shell != null else ""
			if event.pressed and gestures.mode == Gestures.Mode.IDLE:
				_scrolled = 0.0
				if shell != null:
					var aim := menu.aim(shell, event.position)
					_shift[event.index] = aim.at - event.position
					if aim.kind != "":
						under = aim.kind
					_type_into(aim)
				elif dock != null:
					_shift[event.index] = dock.snap(event.position) - event.position
			var at: Vector2 = event.position + _shift.get(event.index, Vector2.ZERO)
			gestures.touch(event.index, at, event.pressed, _clock.call(), event.pressed and shell == null and _on_map(at), under)
			if not event.pressed:
				_shift.erase(event.index)
	elif event is InputEventScreenDrag:
		if event.index != _dock_finger and event.index != _power_finger:
			gestures.drag(event.index, event.position + _shift.get(event.index, Vector2.ZERO), _clock.call())
	else:
		return
	get_viewport().set_input_as_handled()


## Returns true when the finger belongs to an enlarged button.
func _dock_touch(event: InputEventScreenTouch) -> bool:
	if dock == null:
		return false
	if dock._help != null:
		if event.pressed and _dock_finger == -1 and gestures.mode == Gestures.Mode.IDLE:
			dock.close_help()
			_ignored[event.index] = true
		return true
	if _ignored.has(event.index):
		if not event.pressed:
			_ignored.erase(event.index)
		return true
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
	var still: Dictionary = dock.pick(event.position)
	if still.get("id", "") != _dock_item.id:
		pass
	elif still.has("art"):                     # its small button is off the screen
		var h := _hud()
		if h != null:
			h.press_command_button(still.press)
		return true
	elif _dock_item.has("text"):
		dock.run(_dock_item.id, _dock_held)
		return true
	elif not _dock_held:
		_perform({"kind": "tap", "at": still.source, "double": false})
	# leave the small button, or its description would stay open; a building to place then shows mid-screen
	_perform({"kind": "hold", "at": get_viewport().get_visible_rect().size * Vector2(0.5, 0.42)})
	return true


## The powers screen: a PC shows a description while the mouse rests on a power and takes it with a click. Here the first
## tap shows the description and the second takes the power. Returns true when the finger belongs to a power.
func _power_touch(event: InputEventScreenTouch) -> bool:
	if event.pressed:
		if _power_finger != -1 or gestures.mode != Gestures.Mode.IDLE or not store_source.is_valid():
			return false
		_power = {}
		for p in store_source.call():
			if p.rect.grow(1.5 * menu.mm).has_point(event.position) and (_power.is_empty() or event.position.distance_to(p.at) < event.position.distance_to(_power.at)):
				_power = p
		if _power.is_empty():
			_power_read = ""
			return false
		_power_finger = event.index
		_move(_power.at)                      # the game shows the description of what the pointer rests on
		return true
	if event.index != _power_finger:
		return false
	_power_finger = -1
	if not _power.rect.grow(3.0 * menu.mm).has_point(event.position):
		_power_read = ""
	elif _power.id != _power_read:
		_power_read = _power.id
		if _power.active:
			_show_hint("Tap it again to take this power")
	elif _power.active:
		_power_read = ""
		_perform({"kind": "tap", "at": _power.at, "double": false})
		_show_hint("Accept keeps it, Reset gives the points back")
	return true


func _let_go() -> void:
	_power_finger = -1
	_power_read = ""
	_waiting = {}
	gestures.reset()
	_shift.clear()
	if _dock_finger != -1:
		_dock_finger = -1
		dock.press("")
		dock.visible = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_let_go()


## Android's Back button or gesture: what Escape does on a PC (close this menu, or open the pause menu).
func back() -> void:
	if dock != null and dock.close_help():
		return
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = down
		_queue.append(e)


## A line of text at the top of the screen for a few seconds. It takes no touches.
func _show_hint(text: String) -> void:
	if is_instance_valid(_hint):
		_hint.queue_free()
	var layer := CanvasLayer.new()
	_hint = layer
	layer.layer = 90
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", int(menu.mm * 3.2))
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.0, 0.0, 0.0, 0.85)
	back.set_corner_radius_all(int(menu.mm))
	back.set_content_margin_all(menu.mm * 1.5)
	label.add_theme_stylebox_override("normal", back)
	layer.add_child(label)
	add_child(layer)
	label.position = Vector2((menu.view.x - label.get_combined_minimum_size().x) * 0.5, menu.mm * 2.0)
	var fade := label.create_tween()
	fade.tween_interval(5.0)
	fade.tween_property(label, "modulate:a", 0.0, 0.6)
	fade.tween_callback(layer.queue_free)


func _type_into(aim: Dictionary) -> void:
	if aim.kind == "entry":
		_typing = true
		_field = aim.rect
		keyboard.call(true, aim.text)
	elif _typing:
		_typing = false
		keyboard.call(false, "")


func _show_keyboard(show: bool, text: String) -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return
	if show:
		DisplayServer.virtual_keyboard_show(text, Rect2(), DisplayServer.KEYBOARD_TYPE_DEFAULT, 40, text.length(), text.length())
	else:
		DisplayServer.virtual_keyboard_hide()


func _tend_menu(delta: float) -> void:
	var shell := _menu()
	menu.view = get_viewport().get_visible_rect().size
	menu.mm = Menu.pixels_per_mm(menu.view, dpi, get_viewport().get_screen_transform().get_scale().y)
	if shell == null:
		menu.reset()
		if _typing:
			_type_into({"kind": ""})
	else:
		_look_due -= delta
		if _look_due <= 0.0 and gestures.mode == Gestures.Mode.IDLE and _queue.is_empty():
			_look_due = LOOK_EVERY
			menu.look(shell)
		menu.step(delta)
		if menu.wants_pinch and not _hinted:
			_hinted = true
			_show_hint("Pinch with two fingers to make this larger")
	if _typing:                               # keep the field above the phone's keyboard
		var covered := DisplayServer.virtual_keyboard_get_height() / maxf(get_viewport().get_screen_transform().get_scale().y, 0.01)
		_keyboard_up = _keyboard_up or covered > 0.0
		if covered <= 0.0 and _keyboard_up:     # closed with the keyboard's own button
			_typing = false
			_keyboard_up = false
		menu.lift = menu.lift_for(_field, covered)
	else:
		_keyboard_up = false
		menu.lift = 0.0
	var drawn := menu.now.translated(Vector2(0, -menu.lift))
	if get_viewport().canvas_transform != drawn:
		get_viewport().canvas_transform = drawn


func _process(delta: float) -> void:
	_tend_menu(delta)
	gestures.tick(_clock.call())
	if _dock_finger != -1 and not _dock_held and _clock.call() - _dock_time >= Gestures.HOLD_TIME:
		_dock_held = true
		if not _dock_item.has("text") and not _dock_item.has("art"):
			dock.visible = false              # the description opens underneath
			_move(_dock_item.source)              # the game shows the description of what the pointer rests on
	for a in gestures.take():
		if not _inspect(a):
			_perform(a)
	if not _waiting.is_empty() and _clock.call() >= _waiting.due:
		_order_waiting()
	# at most one button change per frame, as a real mouse gives: the game looks at what is under the pointer between them
	while not _queue.is_empty():
		var e: InputEvent = _queue.pop_front()
		if e is InputEventMouseButton:
			_held = e.pressed and e.button_index == MOUSE_BUTTON_LEFT
		get_viewport().push_input(e, true)
		# except the right button: the game ignores a right click that lasts longer than a moment, whatever the frame rate
		if e is InputEventMouseButton and not (e.button_index == MOUSE_BUTTON_RIGHT and e.pressed):
			break


## With our units selected, a tap on an enemy attacks it; a double tap selects it instead. The first tap waits for the second,
## or the units would already be on their way. Returns true when the action was dealt with here.
func _inspect(a: Dictionary) -> bool:
	if not foreign_source.is_valid() or _menu() != null:
		_waiting = {}
		return false
	if a.kind != "tap":
		_order_waiting()
		return false
	var h := _hud()
	if a.double and not _waiting.is_empty() and h != null:
		var id: int = _waiting.id
		_waiting = {}
		h.select_object_with_message(id)
		return true
	_order_waiting()
	var thing: Dictionary = foreign_source.call(a.at)
	if thing.is_empty():
		return false
	_waiting = {"id": thing.id, "at": a.at, "pixel": thing.pixel, "due": _clock.call() + Gestures.DOUBLE_TAP_TIME}
	return true


## No second tap came: give the order, where the thing is by now.
func _order_waiting() -> void:
	if _waiting.is_empty():
		return
	var w := _waiting
	_waiting = {}
	var now: Vector2 = locate.call(w.id) if locate.is_valid() else Vector2.INF
	_perform({"kind": "tap", "at": w.at + (now - w.pixel if now.is_finite() else Vector2.ZERO), "double": false})


func _perform(a: Dictionary) -> void:
	var at: Vector2 = a.at
	var h := _hud()
	var shell := _menu()
	if shell != null:
		match a.kind:
			"pan":
				menu.pan(a.delta)
				return
			"zoom":
				menu.pinch(a.factor, at)
				return
			"rotate", "cancel":
				return
			"scroll":
				_scroll(a.delta, menu.to_canvas(at))
				return
			"abort":
				pass
			_:
				at = menu.to_canvas(at)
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
	if shell != null and a.kind in ["tap", "release"]:
		_move(Vector2(-1, -1))                  # a finger that left points at nothing: no description stays up


func _scroll(delta: float, at: Vector2) -> void:
	_scrolled += delta / (SCROLL_MM * menu.mm)
	while absf(_scrolled) >= 1.0:
		var button := MOUSE_BUTTON_WHEEL_UP if _scrolled > 0.0 else MOUSE_BUTTON_WHEEL_DOWN   # the list follows the finger
		_scrolled -= signf(_scrolled)
		_move(at)
		_button(button, true, at)
		_button(button, false, at)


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
