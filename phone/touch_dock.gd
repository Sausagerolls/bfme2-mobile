# Finger-sized copies of the game's small round buttons. GPL-3.0.
# Each shows a live, enlarged view of the real button (so costs, counts, cooldowns and glow are the game's own),
# and touching it presses the real one. The game's panel is not changed.
extends CanvasLayer

const FINGER_MM := 9.0
const REFRESH := 0.2             # seconds; asking the game more often could make it wait for its logic
const HIDDEN_STATE := 0          # ControlBar ButtonState::Hidden
const SNAP := 1.9                # a touch this many button radii away still counts as the button
# the Palantir's own buttons (from the bottom left corner) and the button radii, in window heights: see panel_unit()
const SYSTEM := {"menu": Vector2(0.1090, 0.2720), "powers": Vector2(0.1670, 0.2800), "objectives": Vector2(0.2240, 0.2720)}
const SYSTEM_R := 0.0240
const ARC_R := 0.0250
const SIDE_R := 0.0280
const HERO_R := 0.0360
const SPELL_R := 0.0330
const STANCE := "CommandButtons.subMenu%d.trays.%d.rot.bttnFrame.Button"    # the choices beside a unit's stance button

const GROUPS := 4
const CAPTION := 0.21            # height of the words under a button, in button sizes
const CAPTIONS := {"menu": "Menu", "powers": "Powers", "objectives": "Goals", "all": "My army", "home": "Go home", "help": "Help", "save": "New group"}
const DIK := {"ctrl": 0x1D, "alt": 0x38, "1": 0x02, "2": 0x03, "3": 0x04, "4": 0x05, "all": 0x10, "home": 0x23}
const HELP := "One finger
    Tap: select, or give an order
    Tap an enemy twice: select it, not attack it
    Drag: move the camera
    Hold, then drag: draw a box around units
    Hold a round button: read what it does

Two fingers
    Pinch: zoom (menus too)
    Twist: turn the camera
    Tap: cancel, or deselect

Groups
    +: save the selected units as a group
    Its number: select them. Tap twice: go to them
    Hold the number: save other units there

Powers
    Tap one to read about it, again to take it
    Yours wait at the top right: tap, then tap a target

Placing a building
    Tap where it goes, or hold and drag to turn it

Touch anywhere to close"

const SHADER := "shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear;
uniform vec2 source; uniform vec2 radius; uniform float pressed; uniform float plain;
uniform sampler2D art : source_color, filter_linear; uniform vec4 region; uniform float own_art; uniform float state;
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = length(p), e = fwidth(d);
	vec3 c = textureLod(screen, source + p * radius, 0.0).rgb;
	if (own_art > 0.5) {
		c = textureLod(art, region.xy + region.zw * UV, 0.0).rgb;
		if (state > 1.5 && abs(state - 5.0) > 0.5) c = mix(c, vec3(dot(c, vec3(0.299, 0.587, 0.114))), state > 2.5 ? 0.0 : 1.0) * 0.56;
	}
	c *= 1.0 - 0.35 * pressed;
	c = mix(c, mix(vec3(0.13, 0.11, 0.08), vec3(0.30, 0.25, 0.16), pressed), plain);
	vec3 rim = mix(vec3(0.10, 0.08, 0.05), vec3(0.78, 0.66, 0.42), smoothstep(0.93, 0.96, d));
	COLOR = vec4(mix(c, rim, smoothstep(0.90, 0.93, d)), 1.0 - smoothstep(1.0 - e, 1.0, d));
}"

var hud_source := Callable()
var items: Array[Dictionary] = []    # {id, at (dock centre), source (window point), radius (window heights)}
var snaps: Array[Dictionary] = []    # {at, r}: small controls that stay where the game puts them
var size := 90.0
var saved := {}                  # group number -> saved this battle
var _battle := 0                 # whose groups they are
var _last_run := ""
var _last_run_time := -10.0
var _help: Control = null
var dpi := 0.0                   # 0: unknown
var _views := {}
var _pressed := ""
var _due := 0.0
var _away := false               # the ring is off the screen, with its building
var _ring: Array = []            # the names of the buttons over the building, as last shown
var _shader := Shader.new()


func _ready() -> void:
	layer = 40
	process_mode = Node.PROCESS_MODE_ALWAYS
	_shader.code = SHADER
	if OS.has_feature("mobile"):
		dpi = DisplayServer.screen_get_dpi()


## The game keeps its panel's shape on screens wider than 4:3 and squeezes it sideways on narrower ones (AptWidescreen.h).
static func panel_unit(view: Vector2) -> Vector2:
	return Vector2(minf(view.y, view.x * 0.75), view.y)


## Finger-sized on the glass, whatever the screen. Unknown density: a size that suits a phone.
static func button_size(view: Vector2, dpi: float, pixels_per_unit: float) -> float:
	if dpi <= 0.0:
		return view.y * 0.115
	var finger := FINGER_MM / 25.4 * dpi / maxf(pixels_per_unit, 0.01)
	return clampf(finger, view.y * 0.07, view.y * 0.155)


## Commands fill from the bottom right, upwards; the menu buttons sit in the top left corner.
static func arrange(commands: Array, system: Array, view: Vector2, area: Rect2, d: float, side_bar: bool, powers: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var step := d * 1.12
	var right := minf(area.end.x, view.x * (0.955 if side_bar else 1.0)) - d * 0.62
	var left := view.x * 0.36 + d * 0.5
	var columns := clampi(int((right - left) / step) + 1, 1, 7)
	for i in commands.size():
		var c: Dictionary = commands[i].duplicate()
		c.at = Vector2(right - (i % columns) * step, area.end.y - d * 0.62 - (i / columns) * step)
		out.append(c)
	var row := step + d * CAPTION * 1.25        # the words need room
	var across := 0
	var down := 0
	for i in system.size():
		var s: Dictionary = system[i].duplicate()
		if s.id == "save" or str(s.id).is_valid_int():   # the groups, two by two, between the top row and the minimap
			s.at = Vector2(area.position.x + d * 0.62 + (down % 2) * step, area.position.y + d * 0.62 + (1 + down / 2) * row)
			down += 1
		else:
			s.at = Vector2(area.position.x + d * 0.62 + across * step, area.position.y + d * 0.62)
			across += 1
		out.append(s)
	# the powers fill from the top right, as far as the other buttons leave room
	var free := clampi(int((right - (area.position.x + d * 0.62 + across * step)) / step) + 1, 1, 7)
	var rows := ceili(commands.size() / float(columns))
	var lowest := area.end.y - d * 0.62 - rows * step
	for i in powers.size():
		var p: Dictionary = powers[i].duplicate()
		p.at = Vector2(right - (i % free) * step, area.position.y + d * 0.62 + (i / free) * step)
		if p.at.y <= lowest:
			out.append(p)
	return out


## Adds the buttons that only the ring over a building has, such as its menus and what is in them. The way back comes first,
## so that it is always in the corner.
static func with_ring(commands: Array, shown: Dictionary, bubbles: Array, view: Vector2, pictures := Callable()) -> Array:
	var out := commands.duplicate()
	for b in bubbles:
		if shown.has(b.name) or int(b.state) == HIDDEN_STATE or (not pictures.is_valid() and not Rect2(Vector2.ZERO, view).has_point(b.rect.get_center())):
			continue
		var item := {"id": "ring." + str(b.name), "source": b.rect.get_center(), "radius": minf(b.rect.size.x, b.rect.size.y) * 0.5 / view.y}
		if pictures.is_valid():
			var picture: Dictionary = pictures.call(b.image)
			if not picture.found:
				continue
			item.merge({"art": picture.texture, "region": picture.region, "state": int(b.state), "press": str(b.name)})
		if b.command == "POP_VISIBLE_COMMAND_RANGE":
			out.push_front(item)
		else:
			out.append(item)
	return out


static func covers(at: Vector2, d: float, bubble: Rect2) -> bool:
	return at.distance_to(bubble.get_center()) < (d + minf(bubble.size.x, bubble.size.y)) * 0.5


## The dock button under a finger, or {}.
func pick(at: Vector2) -> Dictionary:
	for i in items:
		if at.distance_to(i.at) <= size * 0.56:
			return i
	return {}


## Where a touch near a small control was meant to go; the touch itself when it is near none.
func snap(at: Vector2) -> Vector2:
	var best := at
	var nearest := INF
	for s in snaps:
		var d := at.distance_to(s.at)
		if d <= s.r * SNAP and d < nearest:
			nearest = d
			best = s.at
	return best


## The buttons with a word or a number: the keys a PC player would press.
func run(id: String, held: bool) -> void:
	var h: Variant = hud_source.call() if hud_source.is_valid() else null
	if id == "help":
		show_help()
		return
	if not is_instance_valid(h):
		return
	var again: bool = id == _last_run and Time.get_ticks_msec() / 1000.0 - _last_run_time < 0.5
	_last_run = id
	_last_run_time = Time.get_ticks_msec() / 1000.0
	if id == "save":
		id = free_group()
		held = true
	if id == "":
		return
	if not id.is_valid_int():
		_key(h, id, "")
	elif held:
		if not h.get_selection().is_empty():
			_key(h, id, "ctrl")
			saved[id] = true
	elif saved.has(id):
		_key(h, id, "alt" if again else "")
	_due = 0.0


## The lowest group number not in use, or "".
func free_group() -> String:
	for n in range(1, GROUPS + 1):
		if not saved.has(str(n)):
			return str(n)
	return ""


func _key(h: Object, key: String, with: String) -> void:
	if with != "":
		h.inject_key(DIK[with], true)
	h.inject_key(DIK[key], true)
	h.inject_key(DIK[key], false)
	if with != "":
		h.inject_key(DIK[with], false)


func show_help() -> void:
	close_help()
	_help = ColorRect.new()
	_help.color = Color(0.04, 0.03, 0.02, 0.93)
	_help.set_anchors_preset(Control.PRESET_FULL_RECT)
	var words := Label.new()
	words.set_anchors_preset(Control.PRESET_FULL_RECT)
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.offset_left = get_viewport().get_visible_rect().size.x * 0.28
	words.add_theme_font_size_override("font_size", int(get_viewport().get_visible_rect().size.y / 29.0))
	words.add_theme_color_override("font_color", Color(0.93, 0.86, 0.70))
	words.text = HELP
	_help.add_child(words)
	add_child(_help)


func close_help() -> bool:
	if _help == null:
		return false
	_help.queue_free()
	_help = null
	return true


func press(id: String) -> void:
	_pressed = id
	_due = 0.0
	for k in _views:
		_views[k].material.set_shader_parameter("pressed", 1.0 if k == id else 0.0)


func _process(delta: float) -> void:
	_due -= delta
	if _due <= 0.0:
		_due = REFRESH
		refresh()
	else:
		_follow()


## Between refreshes: the ring moves with its building and the stances slide out, so their large copies look where they are now.
func _follow() -> void:
	var moving := items.filter(func(i): return (str(i.id).begins_with("ring.") and not i.has("art")) or str(i.id).begins_with("stance"))
	var h: Variant = hud_source.call() if hud_source.is_valid() and (not moving.is_empty() or not _ring.is_empty()) else null
	if not is_instance_valid(h):
		return
	var view := get_viewport().get_visible_rect().size
	var now := {}
	var away := false
	for b in h.get_hud6_state().get("radial", {}).get("buttons", []):
		now[str(b.name)] = b.rect.get_center()
		away = not Rect2(Vector2.ZERO, view).has_point(b.rect.get_center())
	if now.keys() != _ring or away != _away:          # another menu, or the building left the screen or came back
		_due = REFRESH
		refresh()
		return
	for i in moving:
		if i.has("frame"):
			var w: Dictionary = h.find_button_window(i.frame)
			if w.found:
				i.source = Vector2(w.x, w.y)
		else:
			i.source = now[str(i.id).trim_prefix("ring.")]
		if _views.has(i.id):
			_views[i.id].material.set_shader_parameter("source", i.source / view)


func _playing(h: Object, view: Vector2) -> bool:
	# the camera accepts a zero pan only with no menu open; three places, in case one is covered by a building's bubbles
	for p in [Vector2(0.5, 0.2), Vector2(0.75, 0.35), Vector2(0.35, 0.4)]:
		if h.trackpad_pan(Vector2.ZERO, view * p):
			return true
	return false


func refresh() -> void:
	var h: Variant = hud_source.call() if hud_source.is_valid() else null
	var view := get_viewport().get_visible_rect().size
	items.clear()
	snaps.clear()
	_ring = []
	if is_instance_valid(h) and _playing(h, view):
		_collect(h, view)
	_show(view)


func _collect(h: Object, view: Vector2) -> void:
	var commands: Array = []
	var choices: Array = []
	var shown := {}                  # the names of the commands that have a button
	var side_bar := false
	for b in h.get_command_buttons():
		if int(b.state) == HIDDEN_STATE:
			continue
		var w: Dictionary = h.find_button_window(b.frame)
		if not w.found:
			continue
		var r := ARC_R if b.in_palantir else SIDE_R
		# with a building selected the side bar waits beyond the screen's edge; its buttons are then the ones over the building
		if not Rect2(Vector2.ZERO, view).grow(-r * view.y * 0.5).has_point(Vector2(w.x, w.y)):
			continue
		side_bar = side_bar or not b.in_palantir
		commands.append({"id": str(b.frame), "source": Vector2(w.x, w.y), "radius": r})
		shown[b.name] = true
		if b.command == "TOGGLE_STANCE":
			for k in 3:
				var c: Dictionary = h.find_button_window(STANCE % [b.position, k])
				if c.found:
					choices.append({"id": "stance%d" % k, "frame": STANCE % [b.position, k], "source": Vector2(c.x, c.y), "radius": ARC_R})
	var unit := panel_unit(view)
	var system: Array = []
	for k in SYSTEM:
		system.append({"id": k, "source": Vector2(SYSTEM[k].x * unit.x, view.y - SYSTEM[k].y * unit.y), "radius": SYSTEM_R})
	if h.get_instance_id() != _battle:
		_battle = h.get_instance_id()
		saved.clear()
	var plain: Array = [{"id": "all", "text": "All"}, {"id": "home", "text": "Base"}, {"id": "help", "text": "?"}]
	var ring: Array = h.get_hud6_state().get("radial", {}).get("buttons", [])
	_ring = ring.map(func(b): return str(b.name))
	_away = not ring.is_empty() and not Rect2(Vector2.ZERO, view).has_point(ring[-1].rect.get_center())
	var bubbles: Array = ring.filter(func(b): return Rect2(Vector2.ZERO, view).intersects(b.rect))   # a builder's are kept off the screen
	commands = with_ring(commands + choices, shown, bubbles, view)
	if _away and not side_bar:       # nothing to copy from: draw the buttons from the game's pictures, so that they stay
		commands = with_ring(commands, shown, ring, view, h.get_mapped_image)
	for n in range(1, GROUPS + 1):
		if saved.has(str(n)):
			plain.append({"id": str(n), "text": str(n)})
	if bubbles.is_empty() and not (_away and not side_bar) and free_group() != "" and not h.get_selection().is_empty():   # units; a building has bubbles
		plain.append({"id": "save", "text": "+"})
	var powers := _powers(h, view)
	var to_view := get_viewport().get_screen_transform().affine_inverse()
	var safe := to_view * Rect2(DisplayServer.get_display_safe_area()) if OS.has_feature("mobile") else Rect2(Vector2.ZERO, view)
	var area := safe.intersection(Rect2(Vector2.ZERO, view))
	if area.size.x < view.x * 0.5 or area.size.y < view.y * 0.5:
		area = Rect2(Vector2.ZERO, view)     # no sensible answer from the device
	size = button_size(view, dpi, get_viewport().get_screen_transform().get_scale().y)
	items = arrange(commands, system + plain, view, area, size, side_bar, powers)
	# the buttons over a building come first: step aside where they would be covered
	items = items.filter(func(i): return commands.any(func(c): return c.id == i.id) or not bubbles.any(func(b): return covers(i.at, size, b.rect)))
	for c in (commands + system + powers).filter(func(i): return not i.has("art")):
		snaps.append({"at": c.source, "r": c.radius * view.y})
	for b in bubbles:
		snaps.append({"at": b.rect.get_center(), "r": minf(b.rect.size.x, b.rect.size.y) * 0.5})
	for n in range(1, 9):
		var w: Dictionary = h.find_button_window("HeroSelectUI.Hero%d" % n)
		if w.found and Rect2(Vector2.ZERO, view).has_point(Vector2(w.x, w.y)):
			snaps.append({"at": Vector2(w.x, w.y), "r": HERO_R * view.y})


## The powers already taken. The game lists them down the screen's edge, where a phone may have its camera.
func _powers(h: Object, view: Vector2) -> Array:
	var out: Array = []
	var book: Dictionary = h.get_spellbook_state()
	if not book.get("shown", false):
		return out
	var path: String = book.path
	if path.begins_with("_level"):
		path = path.substr(path.find(".") + 1)
	for k in book.slots.size():
		if book.slots[k] == "_unused" or book.slot_buttons[k] < 0:
			continue
		for form in ["%s.Spell%d", "%s.Spells.Spell%d", "%s.Buttons.Spell%d", "%s.Spell%dClip"]:
			var w: Dictionary = h.find_button_window(form % [path, k + 1])
			if w.found:
				if Rect2(Vector2.ZERO, view).has_point(Vector2(w.x, w.y)):
					out.append({"id": "spell%d" % k, "source": Vector2(w.x, w.y), "radius": SPELL_R})
				break
	return out


func _show(view: Vector2) -> void:
	var seen := {}
	for i in items:
		seen[i.id] = true
		if not _views.has(i.id):
			var r := ColorRect.new()
			r.mouse_filter = Control.MOUSE_FILTER_IGNORE
			r.material = ShaderMaterial.new()
			r.material.shader = _shader
			if i.has("text"):
				var word := Label.new()
				word.set_anchors_preset(Control.PRESET_FULL_RECT)
				word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				word.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				word.text = i.text
				word.add_theme_color_override("font_color", Color(0.93, 0.86, 0.70))
				word.mouse_filter = Control.MOUSE_FILTER_IGNORE
				r.add_child(word)
			if i.id in CAPTIONS or i.id.is_valid_int():
				var caption := Label.new()
				caption.name = "Caption"
				caption.text = CAPTIONS.get(i.id, "Group %s" % i.id)
				caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
				caption.add_theme_color_override("font_color", Color(0.96, 0.91, 0.78))
				caption.add_theme_color_override("font_outline_color", Color.BLACK)
				r.add_child(caption)
			add_child(r)
			_views[i.id] = r
		var v: ColorRect = _views[i.id]
		v.position = i.at - Vector2(size, size) * 0.5
		v.size = Vector2(size, size)
		var under: Label = v.get_node_or_null("Caption")
		if under != null:
			under.add_theme_font_size_override("font_size", int(size * CAPTION))
			under.add_theme_constant_override("outline_size", int(size * 0.06))
			under.position = Vector2(-size * 0.25, size * 0.97)
			under.size = Vector2(size * 1.5, size * CAPTION * 1.3)
		v.material.set_shader_parameter("plain", 1.0 if i.has("text") else 0.0)
		if i.has("text"):
			v.get_child(0).add_theme_font_size_override("font_size", int(size * (0.5 if i.text.length() == 1 else 0.32)))
		else:
			v.material.set_shader_parameter("source", i.source / view)
			v.material.set_shader_parameter("radius", panel_unit(view) * i.radius / view)
		v.material.set_shader_parameter("own_art", 1.0 if i.has("art") else 0.0)
		if i.has("art"):
			var whole: Vector2 = i.art.get_size()
			v.material.set_shader_parameter("art", i.art)
			v.material.set_shader_parameter("region", Vector4(i.region.position.x / whole.x, i.region.position.y / whole.y, i.region.size.x / whole.x, i.region.size.y / whole.y))
			v.material.set_shader_parameter("state", float(i.state))
		v.material.set_shader_parameter("pressed", 1.0 if i.id == _pressed else 0.0)
	for k in _views.keys():
		if not seen.has(k):
			_views[k].queue_free()
			_views.erase(k)
