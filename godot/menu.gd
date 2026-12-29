class_name Menu
extends Node3D
## The menu, drawn by Godot itself, and the line under it.
##
## The menu is worked with buttons (handle_input; which: README.md, «Управление») and follows the
## head loosely (_follow): there at the wormhole and inside it, without being glued to the view.
## Its head is frame_rate.gd's lines on a plate in the colour of its verdict.
##
## A setting is a row: a subclass of Row (the end of this file) in _make_rows; one kept for the
## next start also in SETTINGS: loaded in _ready, written by _save. A value stepped to takes effect
## only after SETTLE (or with A, another row, closing): stepping through the rates must not switch
## the headset at every step, nor the foveations make their textures again. A row that slides (the
## throat's length or height) changes instead every frame its direction is held, by its rate, at once.

# shares of the full size (full_eye) each eye's picture can be, left to right in the menu
const SCALES := [0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5]
const FRAME_EYE := 2160         # the Steam Frame's screen, pixels a side per eye (README.md, «Требования»)
# names of Foveation.set_level's levels
const FOVEATIONS := ["выкл", "слабая", "средняя", "сильная", "очень сильная", "предельная"]
const FOV_LOG := ["off", "weak", "medium", "strong", "stronger", "strongest"]
const DEFAULT_FOVEATION := 5    # until one is chosen
const SETTINGS := "user://settings.cfg"
const GRAVITY_NAMES := ["выкл", "пол", "пол и силовые линии"]   # Renderer.GRAVITY_VIEWS' names, one each
const TURNS := ["плавный", "рывком %d°"]           # main.smooth_turn true, false (main.SNAP_ANGLE)
const FALLS := ["с гравитацией", "без гравитации"]  # main.viewer.gravity true, false
const OFF_ON := ["выкл", "вкл"]
const ON_OFF := ["вкл", "выкл"]
const HINT := "крестовина или левый стик: выбрать, менять\nA — нажать · B — закрыть"
const BENCH_STOP := "остановить: открой меню, нажми A"
const SETTLE := 0.5             # s a value stepped to waits before it takes effect
const LENGTH_RATE := 0.5        # the throat's length held: its (length + LENGTH_PAD) grows or shrinks so much a second
const LENGTH_PAD := 2.0         # m (so 0 to 80 m in about 7 s, the video's 8 m from 0 in 3)
const NOTICE_TIME := 2.0        # s a notice stays on the line below (notice)
const REPEAT_AFTER := 0.4       # s a direction is held before it repeats
const REPEAT := 0.12            # s between repeats
const STICK_ON := 0.6           # the left stick as a D-pad: pushed out this far it points
const STICK_OFF := 0.3          # and let go back under this it doesn't
const STATUS_LINES := 4         # the head's lines at least: the rows below stay put
const PIXEL := 0.001            # m per font pixel
const FONT_STATUS := 24
const FONT_ROW := 26
const FONT_SMALL := 19          # the speed check's result, the hint
const FONT_STRIP := 22
const ROW_H := 0.038            # m
const PAD := 0.02
const GAP := 0.012
const ARROW := 0.012            # m: the arrows by the picked row's value
const STRIP_WRAP := 0.6         # m: the line below wraps at this width
const MENU_DIST := 1.1          # m in front of the head
const MENU_DROP := 0.3          # m below the eyes
const STRIP_DIST := 1.3
const STRIP_DROP := 0.55
const TURN := deg_to_rad(30.0)  # the head turned this far from the menu: it comes round
const COLOR_TEXT := Color(1.0, 0.97, 0.88)
const COLOR_PENDING := Color(1.0, 0.8, 0.25)        # chosen, not (yet) in effect
const COLOR_OFF := Color(0.5, 0.5, 0.52)            # nothing to change here now
const COLOR_PANEL := Color(0.05, 0.06, 0.09, 0.97)
const COLOR_CURSOR := Color(0.2, 0.3, 0.48, 0.96)
const COLOR_OK := Color(0.05, 0.33, 0.12, 0.92)
const COLOR_BAD := Color(0.45, 0.06, 0.05, 0.92)
const COLOR_WAIT := Color(0.05, 0.06, 0.09, 0.9)

var main: Main                  # the settings the rows change
var rate: FrameRate
var xr: OpenXRInterface         # null without OpenXR (the desktop, the tests' fake headsets)
var head: Node3D                # the XR camera, a sibling in the play space
var yaw := 0.0                  # the menu's bearing from the head
var turning := false
var placed := false
var render_scale := 1.0         # the eye's size chosen, a share of full_eye (the speed check sets 100% meanwhile)
var foveation := 0              # the foveation level chosen (the speed check sets others meanwhile)
var scale_chosen := false       # chosen in the menu, now or before (kept): else the default
var foveation_chosen := false
var runtime_eye := Vector2.ZERO # each eye's picture as the runtime recommends it (SteamVR: its resolution setting for the app)
var full_eye := 0               # pixels a side at 100%: the Frame's screen under SteamVR, else the runtime's own
var eye_share := 1.0            # the share of full_eye set_eye was last asked for (from the next frame on)
var text := ""                  # the head's lines
var open := false               # the menu is shown
var choices := SETTINGS         # the file what is chosen here is kept in: who holds the controllers has one (BenchPlay)
var strip_on := true            # the line below is shown while the menu is closed
var cursor := 0                 # the row picked
var pending := -1               # the picked row's value stepped to, not yet in effect; -1 none
var pending_t := 0.0
var rows: Array[Row] = []       # those shown, top to bottom
var drawn := {}                 # the rows and the speed check's line as they are on the screen (refresh)
var sized := []                 # what _place last placed
var labels: Array = []          # [name, value], Label3D: a line of the menu each
var controlled := false         # MCP shows a recorded frame (show_recorded), not the settings
var rate_options: Array = []
var bench_text := ""            # the speed check's line: how it goes, what came out
var bench_unseen := false       # the line below shows it until the menu is opened
var notice_text := ""           # a button's setting on the line below for a while (notice)
var notice_left := 0.0
var was := {}                   # buttons down last frame (handle_input)
var slid := false               # a sliding row changed since its direction was let go: kept then
var dir_held := Vector2i.ZERO   # the direction held (_direction)
var held_for := 0.0             # s it has been held: then it repeats
var armed := true               # a direction let go once since the menu opened (a stick out to walk does not act)
var stick_dir := Vector2i.ZERO  # the left stick as a D-pad, with hysteresis
var menu: Node3D
var strip: Node3D
var plate: MeshInstance3D       # behind the head's lines, coloured by the verdict
var plate_mat: StandardMaterial3D
var back_quad: MeshInstance3D    # behind all of the menu
var cursor_quad: MeshInstance3D
var status_label: Label3D
var bench_label: Label3D
var hint_label: Label3D
var arrows: Array = []          # MeshInstance3D: left and right of the picked row's value
var strip_label: Label3D
var strip_plate: MeshInstance3D
var strip_mat: StandardMaterial3D
var menu_w := 0.5               # m
var value_half := 0.0           # the values' column, half its width
var rows_y := 0.0               # the first row's middle


func _ready() -> void:
	assert(GRAVITY_NAMES.size() == Renderer.GRAVITY_VIEWS.size(), "a name for each gravity view")
	menu = Node3D.new()
	menu.transform = Transform3D(Basis(Vector3.RIGHT, -atan2(MENU_DROP, MENU_DIST)), Vector3(0.0, -MENU_DROP, -MENU_DIST))
	add_child(menu)
	strip = Node3D.new()
	strip.transform = Transform3D(Basis(Vector3.RIGHT, -atan2(STRIP_DROP, STRIP_DIST)), Vector3(0.0, -STRIP_DROP, -STRIP_DIST))
	add_child(strip)
	back_quad = _quad(menu, _flat(COLOR_PANEL, 19))
	plate_mat = _flat(COLOR_WAIT, 20)
	plate = _quad(menu, plate_mat)
	cursor_quad = _quad(menu, _flat(COLOR_CURSOR, 21))
	status_label = _text(menu, "", FONT_STATUS, HORIZONTAL_ALIGNMENT_LEFT, VERTICAL_ALIGNMENT_TOP)
	bench_label = _text(menu, "", FONT_SMALL, HORIZONTAL_ALIGNMENT_LEFT, VERTICAL_ALIGNMENT_TOP)
	bench_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label = _text(menu, HINT, FONT_SMALL, HORIZONTAL_ALIGNMENT_LEFT, VERTICAL_ALIGNMENT_TOP)
	hint_label.modulate = COLOR_OFF.lerp(COLOR_TEXT, 0.5)
	for side in [-1.0, 1.0]:
		arrows.append(_arrow(side))
	strip_mat = _flat(COLOR_WAIT, 20)
	strip_plate = _quad(strip, strip_mat)
	strip_label = _text(strip, "", FONT_STRIP, HORIZONTAL_ALIGNMENT_CENTER, VERTICAL_ALIGNMENT_CENTER)
	strip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	strip_label.width = STRIP_WRAP / PIXEL
	var cfg := _load()
	strip_on = bool(cfg.get_value("ui", "strip", true))
	main.hands.beam = bool(cfg.get_value("ui", "beam", false))
	if xr:
		runtime_eye = xr.get_render_target_size() / xr.render_target_size_multiplier
		var runtime := str(xr.get_system_info().get("XRRuntimeName", ""))
		full_eye = FRAME_EYE if runtime.begins_with("SteamVR") else int(runtime_eye.x)
		scale_chosen = cfg.has_section_key("render", "eye")
		foveation_chosen = cfg.has_section_key("render", "foveation_level")
		set_render_scale(float(cfg.get_value("render", "eye", 1.0)))
		_set_foveation(int(cfg.get_value("render", "foveation_level", DEFAULT_FOVEATION)))
		var eye := eye_size(render_scale)
		Journal.line("refresh: foveation %d (%s) at the start; eye gaze (XR_EXT_eye_gaze_interaction) %s; eye %dx%d (%.0f%%), %s recommends %dx%d"
				% [foveation, FOV_LOG[foveation], xr.is_eye_gaze_interaction_supported(), eye.x, eye.y,
				render_scale * 100.0, runtime, int(runtime_eye.x), int(runtime_eye.y)])
	rate.changed.connect(_on_rate)
	_set_text("...")
	_show()


func _flat(c: Color, priority: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.render_priority = priority
	return m


func _quad(parent: Node3D, mat: StandardMaterial3D) -> MeshInstance3D:
	var q := MeshInstance3D.new()
	q.mesh = QuadMesh.new()
	q.material_override = mat
	parent.add_child(q)
	return q


func _text(parent: Node3D, s: String, size: int, h: HorizontalAlignment, v: VerticalAlignment) -> Label3D:
	var l := Label3D.new()
	l.text = s
	l.font_size = size
	l.pixel_size = PIXEL
	l.outline_size = 0
	l.no_depth_test = true
	l.render_priority = 22
	l.modulate = COLOR_TEXT
	l.horizontal_alignment = h
	l.vertical_alignment = v
	parent.add_child(l)
	return l


## A small triangle pointing left (side -1) or right (+1): the picked row's value can go there.
## (The default font has no arrows.)
func _arrow(side: float) -> MeshInstance3D:
	var m := ArrayMesh.new()
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	var s := 0.5 * ARROW
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(side * s, 0.0, 0.0), Vector3(-side * s, 0.7 * ARROW, 0.0),
			Vector3(-side * s, -0.7 * ARROW, 0.0)])
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = _flat(COLOR_TEXT, 22)
	mi.material_override.cull_mode = BaseMaterial3D.CULL_DISABLED
	menu.add_child(mi)
	return mi


static func _font() -> Font:
	return ThemeDB.fallback_font


static func _width(s: String, size: int) -> float:
	var w := 0.0
	for line in s.split("\n"):
		w = maxf(w, _font().get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x * PIXEL)
	return w


static func _line(size: int) -> float:
	return _font().get_height(size) * PIXEL


# ---------------------------------------------------------------- the buttons

## Return true if the menu was open at any point in this frame. Main must reserve the
## shared controls even on close, or the same B press would also put a ball in the hand.
func handle_input(dt: float, input: Controls) -> bool:
	var was_open := open
	var left := input.left
	var right := input.right
	var toggle_down := input.keys.has(KEY_M) or left.down.has(&"menu_button") or right.down.has(&"menu_button") \
			or left.down.has(&"primary_click")
	var a := input.keys.has(KEY_ENTER) or right.down.has(&"ax_button")
	var b := input.keys.has(KEY_BACKSPACE) or right.down.has(&"by_button")
	var dir := _direction(input)
	if _pressed("menu", toggle_down):
		toggle()
		armed = false           # what is held now (the stick out to walk) waits to be let go
	var pressed_a := _pressed("a", a)
	var pressed_b := _pressed("b", b)
	if open and was_open:
		var slides := not rows.is_empty() and rows[cursor].slides() and rows[cursor].enabled()
		if not armed:
			armed = dir == Vector2i.ZERO
		elif dir.x != 0 and slides:
			if dir != dir_held:
				held_for = 0.0
			rows[cursor].slide(dir.x, dt)
			held_for += dt
			slid = true
			refresh()
		elif dir != Vector2i.ZERO:
			var fire := dir != dir_held
			held_for = 0.0 if fire else held_for + dt
			if held_for >= REPEAT_AFTER:
				held_for -= REPEAT
				fire = true
			if fire:
				if dir.y != 0:
					move(dir.y)
				else:
					change(dir.x)
				left.tick()
		if pressed_a:
			press()
			right.tick()
		elif pressed_b:
			back()
			right.tick()
	if slid and dir.x == 0:
		slid = false
		_slid()
	dir_held = dir
	return was_open or open


func _pressed(key: String, down: bool) -> bool:
	var before: bool = was.get(key, false)
	was[key] = down
	return down and not before


## The direction held: the D-pad or arrow keys, else the left stick as a D-pad (pushed out past
## STICK_ON, let go under STICK_OFF, its main axis the direction); y down is +1 (the next row).
func _direction(input: Controls) -> Vector2i:
	var keys := input.keys
	var buttons := input.left.down
	var d := Vector2i(int(keys.has(KEY_RIGHT)) - int(keys.has(KEY_LEFT)), int(keys.has(KEY_DOWN)) - int(keys.has(KEY_UP)))
	d += Vector2i(int(buttons.has(&"dpad_right")) - int(buttons.has(&"dpad_left")),
			int(buttons.has(&"dpad_down")) - int(buttons.has(&"dpad_up")))
	var s := input.left.stick
	if s.length() > STICK_ON:
		stick_dir = Vector2i(0, -int(signf(s.y))) if absf(s.y) >= absf(s.x) else Vector2i(int(signf(s.x)), 0)
	elif s.length() < STICK_OFF:
		stick_dir = Vector2i.ZERO
	if d == Vector2i.ZERO:
		d = stick_dir
	d = d.clamp(Vector2i(-1, -1), Vector2i(1, 1))
	return Vector2i(0, d.y) if d.y != 0 else d


# ---------------------------------------------------------------- the menu

func toggle() -> void:
	set_open(not open)


## Closing puts a value stepped to into effect.
func set_open(on: bool) -> void:
	if on == open:
		return
	if not on:
		_apply_pending()
	open = on
	if open:
		bench_unseen = false    # it is under its row now
		if main.bench.running:
			select("bench")     # A stops it
		_follow(0.0, true)      # in front of where the head looks now
		refresh()
	_show()
	_update_strip()
	Journal.line("menu: %s" % ("open" if open else "closed"))


## The picked row up (step -1) or down (+1), round at the ends. What was stepped to on the row
## left takes effect.
func move(step: int) -> void:
	if not open or rows.is_empty():
		return
	_apply_pending()
	cursor = posmod(cursor + step, rows.size())
	refresh()


## The picked row's value one to the left (step -1) or right (+1); it takes effect SETTLE s later
## (or at once with A, on another row, on closing).
func change(step: int) -> void:
	if not open or rows.is_empty():
		return
	var r := rows[cursor]
	if not r.enabled():
		return
	var from := pending if pending >= 0 else r.current()
	var to := clampi(from + step, 0, r.count() - 1)
	if to == from:
		return
	pending = -1 if to == r.current() else to
	pending_t = 0.0
	refresh()


## A: the picked row's action (Row.act), or the value stepped to in effect now, or else the next
## value at once (Row.steps_on_a; round at the end: a switch goes on and off).
func press() -> void:
	if not open or rows.is_empty():
		return
	var r := rows[cursor]
	if not r.enabled() or r.act():
		return
	if pending < 0 and r.steps_on_a():
		pending = posmod(r.current() + 1, r.count())
	_apply_pending()


func back() -> void:
	set_open(false)


## Pick the row with this key (tests).
func select(key: String) -> bool:
	for i in rows.size():
		if rows[i].key == key:
			_apply_pending()
			cursor = i
			refresh()
			return true
	return false


func picked() -> String:
	return rows[cursor].key if not rows.is_empty() else ""


func _apply_pending() -> void:
	if pending < 0 or rows.is_empty():
		return
	var r := rows[cursor]
	var i := pending
	pending = -1
	if r.enabled():
		r.apply(i)
	refresh()


## Made again when the rate choices change.
func _layout() -> void:
	rows.clear()
	rate_options = rate.options()
	for r in _make_rows():
		if r.shown():
			rows.append(r)
	# the widest name and value make the columns
	var name_w := 0.0
	var val_w := 0.0
	for r in rows:
		name_w = maxf(name_w, _width(r.name_text(), FONT_ROW))
		for i in r.count():
			val_w = maxf(val_w, _width(r.text(i), FONT_ROW))
	val_w = maxf(val_w, _width("100% (8888×8888)", FONT_ROW) if xr else 0.0)
	menu_w = 2.0 * PAD + name_w + 2.0 * GAP + 2.0 * (ARROW + GAP) + val_w
	for s: String in [HINT] + FrameRate.widest_lines():
		menu_w = maxf(menu_w, 2.0 * PAD + _width(s, FONT_STATUS))
	value_half = 0.5 * val_w
	cursor = clampi(cursor, 0, maxi(rows.size() - 1, 0))
	pending = -1
	refresh()


## Where everything in the menu goes, top to bottom: the head's lines on their plate, the rows,
## the speed check's result, the hint.
func _place() -> void:
	var w: float = drawn.width
	var name_x := -0.5 * w + PAD
	var value_x: float = 0.5 * w - PAD - ARROW - GAP - drawn.value_half
	for i in 2:
		arrows[i].position.x = value_x + (2 * i - 1) * (drawn.value_half + GAP + 0.5 * ARROW)
	bench_label.width = (w - 2.0 * PAD) / PIXEL
	var head_h := maxi(STATUS_LINES, status_label.text.count("\n") + 1) * _line(FONT_STATUS) + 2.0 * GAP
	var bench_h := 0.0
	bench_label.visible = bench_label.text != ""
	if bench_label.visible:
		bench_h = _font().get_multiline_string_size(bench_label.text, HORIZONTAL_ALIGNMENT_LEFT,
				bench_label.width, FONT_SMALL).y * PIXEL + GAP
	var hint_h := (HINT.count("\n") + 1) * _line(FONT_SMALL)
	var h: float = head_h + GAP + drawn.lines.size() * ROW_H + bench_h + GAP + hint_h + PAD
	var top := 0.5 * h
	(back_quad.mesh as QuadMesh).size = Vector2(w, h)
	back_quad.position = Vector3(0.0, 0.0, -0.003)
	(plate.mesh as QuadMesh).size = Vector2(w, head_h)
	plate.position = Vector3(0.0, top - 0.5 * head_h, -0.002)
	status_label.position = Vector3(name_x, top - GAP, 0.0)
	var y := top - head_h - GAP
	rows_y = y - 0.5 * ROW_H
	while labels.size() < drawn.lines.size():
		labels.append([_text(menu, "", FONT_ROW, HORIZONTAL_ALIGNMENT_LEFT, VERTICAL_ALIGNMENT_CENTER),
				_text(menu, "", FONT_ROW, HORIZONTAL_ALIGNMENT_CENTER, VERTICAL_ALIGNMENT_CENTER)])
	for i in labels.size():
		labels[i][0].position = Vector3(name_x, rows_y - i * ROW_H, 0.0)
		labels[i][1].position = Vector3(value_x, rows_y - i * ROW_H, 0.0)
		for l: Label3D in labels[i]:
			l.visible = i < drawn.lines.size()
	y -= drawn.lines.size() * ROW_H
	bench_label.position = Vector3(name_x, y - 0.5 * GAP, 0.0)
	y -= bench_h
	hint_label.position = Vector3(name_x, y - GAP, 0.0)
	(cursor_quad.mesh as QuadMesh).size = Vector2(w - GAP, ROW_H * 0.96)


## Draw the settings as they are now. drawn is a new value every time: a recorded frame keeps it.
func refresh() -> void:
	if rows.is_empty() or controlled:
		return
	var lines := []
	for i in rows.size():
		var r := rows[i]
		var here := i == cursor and pending >= 0
		lines.append([r.name_text(), COLOR_TEXT if r.enabled() else COLOR_OFF, r.text(pending if here else r.current()),
				COLOR_OFF if not r.enabled() else (COLOR_PENDING if here or r.waiting() else COLOR_TEXT)])
	var r := rows[cursor]
	var at := pending if pending >= 0 else r.current()
	var movable := r.enabled() and r.count() > 1
	var slides := r.enabled() and r.slides()
	drawn = {"lines": lines, "picked": cursor, "arrows": [movable and at > 0 or slides, movable and at < r.count() - 1 or slides],
			"bench": bench_text, "width": menu_w, "value_half": value_half}
	_draw_rows()


func _draw_rows() -> void:
	bench_label.text = drawn.bench
	var sizes := [drawn.lines.size(), drawn.bench, drawn.width, drawn.value_half, status_label.text.count("\n")]
	if sizes != sized:      # measuring the result's text is not free, and a sliding row draws every frame
		sized = sizes
		_place()
	for i in drawn.lines.size():
		for k in 2:
			labels[i][k].text = drawn.lines[i][2 * k]
			labels[i][k].modulate = drawn.lines[i][2 * k + 1]
	cursor_quad.position = Vector3(0.0, rows_y - drawn.picked * ROW_H, -0.001)
	for i in 2:
		arrows[i].position.y = cursor_quad.position.y
		arrows[i].visible = drawn.arrows[i]


## MCP replays a frame (scene/frame.gd). It shows what was on the screen then, because the settings
## behind it (the display's rate, the picture's size) are the headset's now, not the frame's.
func show_recorded(status: String, frame_rows: Dictionary, colour: Color) -> void:
	text = status
	status_label.text = status
	plate_mat.albedo_color = colour
	strip_mat.albedo_color = colour
	drawn = frame_rows
	_draw_rows()


func _show() -> void:
	menu.visible = open
	strip.visible = not open and (strip_on or _bench_below() or notice_text != "")


## What a button set (it has no row in sight), on the line below for NOTICE_TIME, shown even
## with the line off.
func notice(s: String) -> void:
	notice_text = s
	notice_left = NOTICE_TIME
	_show()
	_update_strip()


## The speed check's line goes on the line below: while it runs (and its countdown) and until the
## menu is opened.
func _bench_below() -> bool:
	return bench_text != "" and (bench_unseen or main.bench.running)


func _process(delta: float) -> void:
	_follow(delta)
	if notice_text != "":
		notice_left -= delta
		if notice_left <= 0.0:
			notice_text = ""
			_show()
			_update_strip()
	if pending >= 0:
		pending_t += delta
		if pending_t >= SETTLE:
			_apply_pending()


## The menu and the line hang in the room ahead of the head, turned to its bearing: they follow
## its steps quickly, and its turns once it has turned TURN away (or at once: snap).
func _follow(delta: float, snap := false) -> void:
	var h := head.transform
	if main.bench.running and not open:
		transform = h           # the line is in the timed picture: in one place of it, as all the rest (main.place_head)
		return
	var f := -h.basis.z
	var head_yaw := atan2(-f.x, -f.z) if Vector2(f.x, f.z).length() > 0.2 else yaw
	var d := wrapf(head_yaw - yaw, -PI, PI)
	if not placed or snap:
		yaw = head_yaw
		turning = false
	elif turning or absf(d) > TURN:
		turning = absf(d) > 0.05
		yaw += d * minf(1.0, 5.0 * delta)
	position = h.origin if not placed or snap else position.lerp(h.origin, minf(1.0, 10.0 * delta))
	basis = Basis(Vector3.UP, yaw)
	placed = true


# ---------------------------------------------------------------- the settings

## A choice of the eye's size; kept for the next start.
func choose_scale(v: float) -> void:
	if xr == null:
		return
	set_render_scale(v)
	scale_chosen = true
	_save()
	var eye := eye_size(render_scale)
	Journal.line("refresh: eye %dx%d (%.0f%%), foveation %d" % [eye.x, eye.y, render_scale * 100.0, foveation])
	_set_text(_compose())


## The throat's setting let go of (its row slid to it): kept for the next start, and in the log. Only
## here: _save also runs during the speed check, whose places have throats of their own.
func _slid() -> void:
	var cfg := _load(choices)
	cfg.set_value("throat", "length", 2.0 * main.space.Lc)
	cfg.set_value("throat", "lift", main.chosen_lift())
	_write(cfg, choices)
	Journal.line("menu: throat ", main.throat_text())


## The throat's length kept (main.set_length), or by default (main.LENGTH).
static func saved_length(default: float) -> float:
	return float(_load().get_value("throat", "length", default))


static func saved_lift(default: float) -> float:
	return float(_load().get_value("throat", "lift", default))


## What FrameRate has to put back at the next start, by the app's key in SteamVR's settings, while
## a speed check holds another rate: [the app's own rate, then FrameRate.left]. Empty: nothing.
static func kept_rate(key: String) -> Array:
	return _load().get_value("rate_back", key, [])


static func keep_rate(key: String, rates: Array) -> void:
	var cfg := _load()
	cfg.set_value("rate_back", key, null if rates.is_empty() else rates)    # null: no such key
	_write(cfg)


## A foveation choice; kept for the next start.
func choose_foveation(level: int) -> void:
	if xr == null:
		return
	_set_foveation(level)
	foveation_chosen = true
	_save()
	Journal.line("refresh: foveation %d (%s), eye at %.0f%%" % [foveation, FOV_LOG[foveation], render_scale * 100.0])
	_set_text(_compose())


func show_gaze(on: bool) -> void:
	if main.gaze_dot == null:
		return
	main.gaze_dot.visible = on
	Journal.line("refresh: gaze dot %s, gaze %s" % ["on" if on else "off", main.gaze_text()])
	refresh()


## The hands' pointing beams on or off (Hands.beam); kept for the next start.
func show_beam(on: bool) -> void:
	main.hands.beam = on
	_save()
	Journal.line("menu: the pointing beams %s" % ("on" if on else "off"))
	refresh()


## The line below on or off; kept for the next start.
func set_strip(on: bool) -> void:
	strip_on = on
	_save()
	Journal.line("menu: the line below %s" % ("on" if on else "off"))
	_show()
	refresh()


## The settings kept: a setting is written once chosen, so one never chosen follows the default.
## As chosen, not as the speed check has them now: some rows work while it runs.
func _save() -> void:
	var cfg := _load(choices)
	cfg.set_value("ui", "strip", strip_on)
	cfg.set_value("ui", "beam", main.hands.beam)
	if xr:
		_keep(cfg, "eye", render_scale, scale_chosen)
		_keep(cfg, "foveation_level", foveation, foveation_chosen)
	_write(cfg, choices)


static func _keep(cfg: ConfigFile, key: String, value: Variant, chosen: bool) -> void:
	if chosen:
		cfg.set_value("render", key, value)
	elif cfg.has_section_key("render", key):
		cfg.erase_section_key("render", key)


static var _writing := -1       # WorkerThreadPool's task writing the settings, -1 none

## Never on the main thread: on the Frame a write can keep it asleep for 4 ms, and the frame in
## which the throat's length is let go was late.
static func _write(cfg: ConfigFile, path := SETTINGS) -> void:
	_written()
	_writing = WorkerThreadPool.add_task(_replace.bind(cfg, path), true, "settings")


## The file on disk is the old one or the new one, whole, at every moment. Written in place, it is
## empty for a while, and an app killed right then (a crash, tools/frame.sh stop, SteamVR's panel)
## loses every setting, with the rate to put back. The new one is read back first: on a full disk
## ConfigFile.save says OK and leaves it empty. A power cut is another matter: only the kernel decides
## what of it is on the disk by then, and Godot has no fsync.
static func _replace(cfg: ConfigFile, path: String) -> void:
	var new := path + ".new"
	cfg.save(new)
	if FileAccess.get_file_as_string(new) != cfg.encode_to_text() or DirAccess.rename_absolute(new, path) != OK:
		DirAccess.remove_absolute(new)
		Journal.line("settings: not written, the ones before stay. No room on the disk?")


## Returns once the file is whole: before it is read or written again, and before the app quits.
static func _written() -> void:
	if _writing >= 0:
		WorkerThreadPool.wait_for_task_completion(_writing)
		_writing = -1


func _exit_tree() -> void:
	_written()


## The settings file, as written now. One with render/scale is from before the eye's size was the
## app's own: its scale was a share of the runtime's size; render/foveation and render/own_order
## chose among foveations there are no more (SteamVR's density map, our former warps): they go.
static func _load(path := SETTINGS) -> ConfigFile:
	_written()
	var cfg := ConfigFile.new()
	cfg.load(path)
	for k in ["scale", "foveation", "own_order"]:
		if cfg.has_section_key("render", k):
			cfg.erase_section_key("render", k)
	return cfg


func _set_foveation(level: int) -> void:
	foveation = clampi(level, 0, FOVEATIONS.size() - 1)
	main.foveation.set_level(foveation)


## Where the foveation's fovea is: where the eyes look (eye tracking), or ahead of the head.
func foveation_source() -> String:
	return "по взгляду" if main.foveation.gaze_on else "по центру"


## The foveation's coarse texels tinted by their size (Foveation.show), or not; not kept.
func show_foveation(on: bool) -> void:
	main.foveation.show = on
	Journal.line("menu: the foveation's zones %s" % ("shown" if on else "hidden"))
	refresh()


## The eye's size chosen (SCALES' share of full_eye).
func set_render_scale(s: float) -> void:
	render_scale = s if SCALES.has(s) else 1.0
	set_eye(render_scale)


## Each eye's picture at share s of full_eye from the next frame on, not kept (the speed check's
## 100%). The images the runtime takes are made that size (OpenXR's render target multiplier on what
## it recommends; Godot makes them again when the size changes), not a 3D render scale inside them:
## no upscale of Godot's own before the runtime fits the picture to the lens.
## The size changes at a frame's start (SceneTree.process_frame), before the XR viewport takes it
## (Viewport's internal process): changed after, the frame's images would be the new size and the
## viewport's buffers the old, and Godot would draw nothing into them ("All textures in a
## framebuffer should be the same size", in the headset's log).
func set_eye(s: float) -> void:
	if xr == null or runtime_eye.x <= 0.0:
		return
	eye_share = s
	if not get_tree().process_frame.is_connected(_apply_eye):
		get_tree().process_frame.connect(_apply_eye, CONNECT_ONE_SHOT)


func _apply_eye() -> void:
	xr.render_target_size_multiplier = _multiplier(eye_share)
	main.foveation.resize()


## Each eye's picture in pixels at share s of full_eye.
func eye_size(s: float) -> Vector2i:
	return Vector2i(runtime_eye * _multiplier(s))     # Godot's own way: truncated


## A quarter pixel over the size wanted: Godot truncates the multiplied size to whole pixels.
func _multiplier(s: float) -> float:
	return (roundf(full_eye * s) + 0.25) / runtime_eye.x


# ---------------------------------------------------------------- the text

func bench_status(s: String) -> void:
	bench_text = s
	bench_unseen = not open
	_show()
	_set_text(text)


## The frame rate's lines or verdict changed.
func _on_rate() -> void:
	if controlled:
		return              # FrameRate.resume says so again on release
	if xr:
		var ok: Variant = rate.verdict()
		plate_mat.albedo_color = COLOR_WAIT if ok == null else (COLOR_OK if ok else COLOR_BAD)
		strip_mat.albedo_color = plate_mat.albedo_color
	_set_text(_compose())


func _compose() -> String:
	var joined := "\n".join(rate.status() + rate.notes())
	while joined.count("\n") < STATUS_LINES - 1:
		joined += "\n"
	return joined


func _compose_line() -> String:
	var s := rate.status()
	var first: String = s[0]
	if xr != null and rate.rate > 0.0:
		first += " · " + rate.gpu_budget()
	elif s.size() > 1:
		first += " · " + s[1]
	var lines := [first] + rate.notes()
	if notice_text != "":
		lines.push_front(notice_text)
	if _bench_below():
		lines.append(bench_text)
		if main.bench.running:
			lines.append(BENCH_STOP)
	return "\n".join(lines)


func _set_text(s: String) -> void:
	text = s
	status_label.text = s
	_update_strip()
	if rate.options() != rate_options or rows.is_empty():
		_layout()
	else:
		refresh()


func _update_strip() -> void:
	display_line(_compose_line())


func display_line(s: String) -> void:
	strip_label.text = s
	var size := _font().get_multiline_string_size(strip_label.text, HORIZONTAL_ALIGNMENT_CENTER,
			strip_label.width, FONT_STRIP) * PIXEL
	(strip_plate.mesh as QuadMesh).size = size + Vector2(2.0 * GAP, GAP)
	strip_plate.position = Vector3(0.0, 0.0, -0.002)


# ---------------------------------------------------------------- the rows

## Every row, top to bottom; _layout leaves out those not shown here.
func _make_rows() -> Array[Row]:
	return [RateRow.new(self, "rate", "частота"), ScaleRow.new(self, "scale", "разрешение"),
			FovRow.new(self, "fov", "фовеация"), ZonesRow.new(self, "zones", "зоны фовеации"),
			GazeRow.new(self, "gaze", "точка взгляда"), BeamRow.new(self, "beam", "луч прицела"),
			LengthRow.new(self, "length", "длина горла"), LiftRow.new(self, "lift", "высота центра"),
			GravRow.new(self, "grav", "гравитация"), FlyRow.new(self, "fly", "полёт"),
			TurnRow.new(self, "turn", "поворот"),
			StripRow.new(self, "strip", "строка частоты"),
			BenchRow.new(self, "bench", "замер скорости")]


## A setting: its values 0 .. count() - 1, current() the one in effect.
class Row:
	var menu: Menu
	var key: String                 # its name for the tests and the log
	var title: String               # and in the menu

	func _init(p_menu: Menu, p_key: String, p_title: String) -> void:
		menu = p_menu
		key = p_key
		title = p_title

	## It makes sense here (else it is left out).
	func shown() -> bool:
		return true

	func count() -> int:
		return 2

	## -1: none of them.
	func current() -> int:
		return 0

	func apply(_i: int) -> void:
		pass

	func text(_i: int) -> String:
		return ""

	func name_text() -> String:
		return title

	## It can be changed now. While the speed check holds the viewer (main.hold), what it times or
	## reads stays as it is.
	func enabled() -> bool:
		return true

	## Chosen, not (yet) in effect.
	func waiting() -> bool:
		return false

	## A with nothing stepped to sets the next value.
	func steps_on_a() -> bool:
		return count() > 1

	## A's own action instead of a value: true if there is one (done).
	func act() -> bool:
		return false

	## Held left or right it changes every frame (slide), not a step at a time.
	func slides() -> bool:
		return false

	func slide(_dir: int, _dt: float) -> void:
		pass


## The throat's dimensions. A restores the video's value for this row.
class ThroatRow extends Row:
	func count() -> int:
		return 1

	func enabled() -> bool:
		return not menu.main.hold

	func slides() -> bool:
		return true

	func act() -> bool:
		reset()
		menu._slid()
		menu.refresh()
		return true

	func reset() -> void:
		pass


class LengthRow extends ThroatRow:
	func text(_i: int) -> String:
		var m := 2.0 * menu.main.space.Lc
		return ("%.1f м" % m).replace(".", ",") if m < 9.95 else "%d м" % roundi(m)

	func slide(dir: int, dt: float) -> void:
		var m := 2.0 * menu.main.space.Lc + LENGTH_PAD
		m *= exp(dir * LENGTH_RATE * dt)
		menu.main.set_length(clampf(m - LENGTH_PAD, 0.0, WormholeSpace.LENGTH_MAX))

	func reset() -> void:
		menu.main.set_length(menu.main.LENGTH)


class LiftRow extends ThroatRow:
	# A tap moves one division. Holding moves one metre per second,
	# counting whole divisions so the printed height is the actual cut.
	const DIVISIONS := 50

	func text(_i: int) -> String:
		return ("%.2f м" % menu.main.chosen_lift()).replace(".", ",")

	func slide(dir: int, dt: float) -> void:
		var t := menu.held_for
		var steps := ceili((t + dt) * DIVISIONS) - ceili(t * DIVISIONS)
		var tick := roundi(menu.main.chosen_lift() * DIVISIONS) + steps * dir
		menu.main.lift_to(float(tick) / DIVISIONS)

	func reset() -> void:
		menu.main.lift_to(menu.main.LIFT)


## The refresh rate (frame_rate.gd).
class RateRow extends Row:
	func shown() -> bool:
		return menu.xr != null

	func count() -> int:
		return menu.rate_options.size()

	## The one chosen, in effect or not yet.
	func current() -> int:
		var chosen := menu.rate.chosen()
		for i in menu.rate_options.size():
			if absf(menu.rate_options[i] - chosen) < 0.5:
				return i
		return -1

	func apply(i: int) -> void:
		menu.rate.choose(menu.rate_options[i])

	func text(i: int) -> String:
		if i < 0:
			return "%.0f Гц" % menu.rate.rate if menu.rate.rate > 0.0 else "—"
		return "%.0f Гц" % menu.rate_options[i]

	func enabled() -> bool:
		return menu.rate_options.size() > 1 and not menu.main.hold

	## The display has not followed the rate chosen.
	func waiting() -> bool:
		var i := current()
		return i >= 0 and menu.rate.rate > 0.0 and absf(menu.rate_options[i] - menu.rate.rate) > 0.5

	## The next rate on A would be a switch of the display nobody asked for.
	func steps_on_a() -> bool:
		return false


## Each eye's picture, as a share of the full size (set_eye). Below 100% fewer pixels to draw, a
## softer picture. Above, more to draw for a sharper middle: SteamVR stretches the picture's middle
## as it fits it to the lens, and a bigger picture has a pixel of its own for each of the screen's
## there.
class ScaleRow extends Row:
	func shown() -> bool:
		return menu.xr != null

	func count() -> int:
		return SCALES.size()

	func current() -> int:
		var i := SCALES.find(menu.render_scale)
		return i if i >= 0 else SCALES.find(1.0)

	func apply(i: int) -> void:
		menu.choose_scale(SCALES[i])

	## With the pixels of each eye's picture at that share.
	func text(i: int) -> String:
		var px := menu.eye_size(SCALES[i])
		var pct := roundi(SCALES[i] * 100.0)
		return "%d%% (%d×%d)" % [pct, px.x, px.y] if px.x > 0 else "%d%%" % pct

	func enabled() -> bool:
		return not menu.main.hold


## Foveated rendering (foveation.gd).
class FovRow extends Row:
	func shown() -> bool:
		return menu.xr != null

	func count() -> int:
		return FOVEATIONS.size()

	func current() -> int:
		return menu.foveation

	func apply(i: int) -> void:
		menu.choose_foveation(i)

	func text(i: int) -> String:
		return FOVEATIONS[i]

	func name_text() -> String:
		return title + " · " + menu.foveation_source()

	func enabled() -> bool:
		return not menu.main.hold


## The foveation's coarse texels tinted by their size (Foveation.show): where the floor is coarser.
class ZonesRow extends Row:
	func shown() -> bool:
		return menu.xr != null

	func current() -> int:
		return 1 if menu.main.foveation.show else 0

	func apply(i: int) -> void:
		menu.show_foveation(i == 1)

	func text(i: int) -> String:
		return OFF_ON[i]


## The dot where SteamVR's eye tracking says the eyes look.
class GazeRow extends Row:
	func shown() -> bool:
		return menu.main.gaze_dot != null

	func current() -> int:
		return 1 if menu.main.gaze_dot.visible else 0

	func apply(i: int) -> void:
		menu.show_gaze(i == 1)

	func text(i: int) -> String:
		return OFF_ON[i]


## How gravity is shown (docs/gravity.md).
class GravRow extends Row:
	func count() -> int:
		return Renderer.GRAVITY_VIEWS.size()

	func current() -> int:
		return menu.main.renderer.gravity_view

	func apply(i: int) -> void:
		menu.main.set_gravity_view(i)

	func text(i: int) -> String:
		return GRAVITY_NAMES[i]

	func enabled() -> bool:
		return not menu.main.hold


## Flying with nothing pushed: falls or hovers (viewer.gd).
class FlyRow extends Row:
	func current() -> int:
		return 0 if menu.main.viewer.gravity else 1

	func apply(i: int) -> void:
		menu.main.set_fall(i == 0)

	func text(i: int) -> String:
		return FALLS[i]

	func enabled() -> bool:
		return not menu.main.hold


## Smooth or snap turns.
class TurnRow extends Row:
	func current() -> int:
		return 0 if menu.main.smooth_turn else 1

	func apply(i: int) -> void:
		menu.main.set_smooth_turn(i == 0)

	func text(i: int) -> String:
		return TURNS[i] if i == 0 else TURNS[i] % roundi(rad_to_deg(Main.SNAP_ANGLE))


## The hands' pointing beams (hands.gd's pull).
class BeamRow extends Row:
	func shown() -> bool:
		return not menu.main.hands.list.is_empty()

	func current() -> int:
		return 1 if menu.main.hands.beam else 0

	func apply(i: int) -> void:
		menu.show_beam(i == 1)

	func text(i: int) -> String:
		return OFF_ON[i]


## The line below the menu.
class StripRow extends Row:
	func current() -> int:
		return 0 if menu.strip_on else 1

	func apply(i: int) -> void:
		menu.set_strip(i == 0)

	func text(i: int) -> String:
		return ON_OFF[i]


## The speed check (bench.gd): starts it, and stops it while it runs. Its result goes under this row.
class BenchRow extends Row:
	func count() -> int:
		return 1

	func text(_i: int) -> String:
		if menu.main.bench.running:
			return "остановить"
		return "замерить"

	func enabled() -> bool:
		return menu.main.bench.running or not menu.main.hold

	func act() -> bool:
		if menu.main.bench.running:
			menu.main.bench.stop()
		else:
			menu.main.bench.start()
			menu.set_open(false)    # eyes closed now: the line below says how it goes
		return true
