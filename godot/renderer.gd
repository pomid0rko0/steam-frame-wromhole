class_name Renderer
extends Node3D
## See docs/geometry.md, «Как рисуется кадр» for the rendering method.
## A ray can meet the floor on its way into the zone, in the zone or past it. The floor's quad shows Foveation's texture, drawn last with
## no depth of its own, which holds the length of the light's path from the eye to what it shows. The meshes and the bodies in the zone
## compare depths among themselves, each that length too, and ask the texture what of it stands before them (behind.gdshaderinc).
## The floor quad follows the camera. Body shaders read packed geometry from instance
## transforms, so bodies must live under the stationary play-space origin instead.
## Assign a shader before attaching a mesh or Godot compiles its default lit material too.

const FLOOR_SHADER := preload("res://shaders/floor_sample.gdshader")
const BALL_SHADER := preload("res://shaders/toy_ball.gdshader")
const CUBE_SHADER := preload("res://shaders/toy_cube.gdshader")
# One pool per frame. A hand, a toy and a benchmark body cost the same slot.
# Reserve the entire pool in the lens too: all of them may be flat at once.
const LAYOUT: Dictionary = preload("res://inputs.json").data.layout
const BODY_SLOTS := int(LAYOUT.BODY_SLOTS)
const LENS_MAX := int(LAYOUT.LENS_MAX)
const DIRECT_MARGIN := 0.2      # m: an eye's l off the head's as set_head has it, at most (with room to spare)
const LINE_IMAGES := 6          # images drawn of the field lines
const SCENE_SHADER := preload("res://shaders/scene.gdshader")
const ARROW_SHADER := preload("res://shaders/arrows.gdshader")
const BEAM_SHADER := preload("res://shaders/beam.gdshader")
const ZONE_SHADERS := [preload("res://shaders/zone_balls.gdshader"), preload("res://shaders/zone_cubes.gdshader"),
		preload("res://shaders/zone_balls_turns.gdshader"), preload("res://shaders/zone_cubes_turns.gdshader")]       # of each list of cells (zone_cell_at)
const GRAVITY_VIEWS := ["off", "floor", "floor and field lines"]
# the meshes: a ball's (the unit sphere; check_scene.gd's balls take the same), a cube's faces in
# CUBE_STEPS x CUBE_STEPS squares, the scene's spheres by size
const BALL_SEGMENTS := 48
const BALL_RINGS := 24
const CUBE_STEPS := 8
const BEAM_POINTS := 80         # a beam's points at most (beam.gdshader's BEAM_POINTS)
const FLOOR_PRIORITY := 100     # opaque draws go by render_priority, lower first: the floor last
# Both _scene_mesh and _lens_statics must pick the same linear colour for a sphere.
# The palette wraps. B starts at the size of its own sphere list, so equal counts
# give consecutive palette entries across A and B.
const SPHERE_COLORS := [Color(0.62, 0.27, 0.22), Color(0.25, 0.45, 0.62), Color(0.55, 0.52, 0.2),
		Color(0.3, 0.55, 0.35), Color(0.5, 0.3, 0.6), Color(0.65, 0.45, 0.2)]
const PILLAR_COLOR := Color(0.55, 0.45, 0.38)
const BOX_COLOR := Color(0.42, 0.48, 0.58)
# Field lines (docs/gravity.md, «Показ»). Leave room in each chunk for arrows
# as well as the strip. A line crossing a chunk boundary must keep its outline.
const LINE_TOP := 2.0           # m over the top of the curved zone, if the floor is no higher: _field_line
const LINE_REACH := 3.0         # m beyond the zone radius along chart y
const LINE_STEP := 1.0          # m between the lines' starts, across (chart y)
const LINE_DS := 0.2            # m: the steps a line is traced and drawn in
const LINE_WIDTH := 0.03        # half a line's width, m
const LINE_STEPS := 5           # a chunk of a line (line_chunks): its steps, its arrows at most, its vertices
const LINE_ARROWS := 2
const LINE_CV := 2 * (LINE_STEPS + 1) + 3 * LINE_ARROWS
const LINES_CALM := 0.04        # s: the height's row held changes the throat every 0.02 s (Menu.LiftRow), not in every frame
const ARROW_GAP := 1.0          # m along a line between its arrows
const ARROW_LENGTH := 0.24      # m
const ARROW_HALF := 0.12        # half an arrow's width, m
const ARROW_RIM := 0.008        # the outline's width, m
const ARROW_RIM_COLOR := Color(0.02, 0.02, 0.02)
const ARROW_GLOW := 1.15        # an arrow is its g's colour this much brighter (_gravity_color)

var space: WormholeSpace
var scene: Dictionary
var xr: XRInterface             # null on the desktop
var floor_mat := ShaderMaterial.new()   # the floor's quad's: the texture foveation works out
var zone_mats: Array[ShaderMaterial] = [ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new()]   # the bodies' in the zone, each of ZONE_SHADERS
var ball_mat := ShaderMaterial.new()
var cube_mat := ShaderMaterial.new()
var scene_mats: Array[ShaderMaterial] = []
var arrow_mat := ShaderMaterial.new()
var beam_mats: Array[ShaderMaterial] = [ShaderMaterial.new(), ShaderMaterial.new()]   # the left hand's and the right's
var balls: MultiMeshInstance3D          # out in a flat universe: seen straight and through the lens
var cubes: MultiMeshInstance3D
var statics: Array[MeshInstance3D] = []
# the field lines: their chunks (line_mesh) as a MultiMesh drawn indirect (the RenderingServer's: a
# MultiMesh node has no indirect drawing), an instance a chunk's image FieldLines' LINE_LISTS found
# drawn (body.gdshaderinc, ARROWS)
var _line_mm: RID
# the cells of the pictures of the bodies in the zone, each list drawn so too, as many as foveation's ZONE_CELLS counts
var _cells_mm: Array[RID] = []
var _cells_inst: Array[RID] = []
var _cells_mesh_: ArrayMesh
var _cells_set := false       # foveation has their draw commands
var _line_inst: RID
var _line_mesh: ArrayMesh
var arrows_shown := false
var _line_commands_old: Array[RID] = []     # draw commands of the field lines' MultiMeshes before this one, not freed yet (_lines_set)
var _lines_pending := {}        # chunks waiting for their draw command (_lines_commands)
var beams: Array[MeshInstance3D] = []
var floor_quad: MeshInstance3D
# on the camera's compositor (Main), in this order
var space_eyes: SpaceEyes            # where the eyes are, for the two below and every material
var foveation := Foveation.new()     # the floor, the sky, the lens and the bodies in the zone
var field_lines := FieldLines.new()  # the gravity view's lines in the views
var gravity_view := 0           # 0 off, 1 the floor coloured by gravity, 2 also arrows of its field
var toy_count := 0              # balls and cubes drawn (set_objects)
var zone_count := Vector2i.ZERO  # of them in the curved zone or reaching into it: balls, cubes
var ball_col := PackedVector4Array()   # the balls' (colour, radius) as set_objects got them
var bodies: Array = []          # what set_objects drew: [kind ("ball", "cube"), centre (R^4), radius or half size]
var lens_static := PackedVector4Array()   # the scene's static objects for the lens list, A's then B's, z from the floor
var lens_static_n := Vector2.ZERO


func _init(p_space: WormholeSpace, p_scene: Dictionary) -> void:
	space = p_space
	scene = p_scene
	space_eyes = SpaceEyes.new(space)
	foveation.eyes = space_eyes
	field_lines.eyes = space_eyes
	_lens_statics()


func _setup_materials() -> void:
	floor_mat.shader = FLOOR_SHADER
	floor_mat.render_priority = FLOOR_PRIORITY
	for k in zone_mats.size():
		zone_mats[k].shader = ZONE_SHADERS[k]
		zone_mats[k].set_shader_parameter("view_far", Main.FAR)
		zone_mats[k].set_shader_parameter("zone_cells", foveation.cells_tex)
		zone_mats[k].set_shader_parameter("zone_ways", foveation.ways_tex)
		zone_mats[k].set_shader_parameter("zone_halves", foveation.halves_tex)
	foveation.xr = xr
	ball_mat.shader = BALL_SHADER
	cube_mat.shader = CUBE_SHADER
	arrow_mat.shader = ARROW_SHADER
	arrow_mat.set_shader_parameter("arrow_rim", Vector3(ARROW_RIM_COLOR.r, ARROW_RIM_COLOR.g, ARROW_RIM_COLOR.b))
	for m in beam_mats:
		m.shader = BEAM_SHADER
	for side in [1.0, -1.0]:
		var m := ShaderMaterial.new()
		m.shader = SCENE_SHADER
		m.set_shader_parameter("sheet", side)
		scene_mats.append(m)
	# what stands before or behind what the texture shows asks it (behind.gdshaderinc)
	foveation.sample_mats.assign([floor_mat, arrow_mat] + zone_mats)
	foveation.sample_mats.append_array(beam_mats)


func _ready() -> void:
	_setup_materials()
	var play: Node3D = get_parent().get_parent()
	for m in materials():
		m.set_shader_parameter("space_eyes", space_eyes.tex)
	upload_space()
	floor_quad = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	floor_quad.mesh = q
	floor_quad.material_override = floor_mat
	floor_quad.extra_cull_margin = 16384.0
	floor_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(floor_quad)
	_dark = MeshInstance3D.new()
	_dark.mesh = q
	var black := ShaderMaterial.new()
	black.shader = DARK_SHADER
	black.render_priority = RenderingServer.MATERIAL_RENDER_PRIORITY_MAX
	_dark.material_override = black
	_dark.extra_cull_margin = floor_quad.extra_cull_margin
	_dark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_dark)
	balls = _multimesh(_ball_mesh(), ball_mat, BODY_SLOTS)
	cubes = _multimesh(_cube_mesh(), cube_mat, BODY_SLOTS)
	for mm in [balls, cubes]:
		play.add_child(mm)
	_upload_lens(PackedVector4Array(), PackedVector4Array())
	for k in 2:
		var mi := _body(_scene_mesh(1.0 if k == 0 else -1.0), scene_mats[k])
		statics.append(mi)
		play.add_child(mi)
	_line_mesh = line_mesh()
	_lines_set(line_chunks(space))
	_line_inst = _indirect(_line_mm, arrow_mat)
	_cells_mesh_ = _cells_mesh()
	for mat in zone_mats:
		var mm := RenderingServer.multimesh_create()
		RenderingServer.multimesh_allocate_data(mm, int(LAYOUT.CELL_ROOM) / 2 / int(LAYOUT.ZONE_QUADS),
				RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
		RenderingServer.multimesh_set_mesh(mm, _cells_mesh_.get_rid())
		_cells_mm.append(mm)
		_cells_inst.append(_indirect(mm, mat))
	arrow_mat.set_shader_parameter("line_view", field_lines.line_tex)
	arrow_mat.set_shader_parameter("line_data", field_lines.line_data_tex)
	arrow_mat.set_shader_parameter("line_list", field_lines.line_list_tex)
	_arrows_shown(false)
	var ribbon := _beam_mesh()
	# below the floor at the start, where nothing of it is seen, until a hand points
	var under := PackedVector4Array([Vector4(10.0, 0.0, -space.lift - 1.0, space.h), Vector4(11.0, 0.0, -space.lift - 1.0, space.h)])
	for hand in 2:
		var b := _body(ribbon, beam_mats[hand])
		beams.append(b)
		_beam_set.append([under, PackedFloat32Array([0.01, 0.01]), Color.BLACK])
		_beam_params(_beam_set.size() - 1)
		play.add_child(b)


## Warm up gravity views and beams at startup. Compiling a pipeline at first use can
## stall a frame and leave SteamVR running at half rate.
func _process(delta: float) -> void:
	if _lines_want >= 0.0:
		_lines_want += minf(delta, LINES_CALM)       # a long frame is no calm: the row may change the throat in the next
	_lines_ready()
	_lines_commands()
	if not _cells_set:
		var cmd: Array[RID] = []
		cmd.assign(_cells_mm.map(RenderingServer.multimesh_get_command_buffer_rd_rid))
		if cmd.all(func(c: RID) -> bool: return c.is_valid()):
			foveation.set_cells(cmd)
			_cells_set = true
	if _warm > 0:
		_warm -= 1
		_arrows_shown(_warm > 0 or (gravity_view == 2 and not lines_stale()))
		if _warm == 0:
			for k in beams.size():
				beams[k].visible = _beam_on[k]
			set_dark(0.0)


# Black over the view (dark.gdshader), over everything: the menu too
const DARK_SHADER := preload("res://shaders/dark.gdshader")
var _dark: MeshInstance3D
var _warm := 3                  # frames left drawing the field lines and the beams (_process)
var _beam_on: Array[bool] = [false, false]
var _beam_set := []             # each hand's beam: its points, half widths and colour (set_beam)


## Every material that reads geo_uniforms.gdshaderinc.
func materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = [ball_mat, cube_mat, arrow_mat]
	out.append_array(zone_mats)
	out.append_array(beam_mats)
	out.append_array(scene_mats)
	return out


## The throat's tables, which only its radii change (WormholeSpace.set_profile), and its numbers. Slow in GDScript: not per frame.
func upload_space() -> void:
	var tab := space.sweep_table()
	var sweep := ImageTexture.create_from_image(tab.image)
	for m in materials():
		m.set_shader_parameter("g_tabx", tab.axes)
		m.set_shader_parameter("g_tab", sweep)
	foveation.set_tables(tab.axes, sweep, ImageTexture.create_from_image(space.gravity_table()))
	field_lines.set_tables(tab.axes, sweep)
	_numbers()


## The throat's numbers to all that draws it: the menu's rows held change them in every frame.
func _numbers() -> void:
	var numbers := space.numbers()
	for m in materials():
		m.set_shader_parameter("g_space", numbers)
	foveation.set_space(numbers)
	field_lines.set_space(numbers)


## The throat's length or height changed. Hide the field lines, stale now, until _lines_ready has them for the
## latest shape. The bodies' places are to be told anew before the next frame (Main.draw_toys).
func space_changed() -> void:
	_numbers()
	_lines_want = 0.0
	_arrows_shown(false)


var _lines_task := -1           # WorkerThreadPool's task building the field lines, -1 none
var _lines_want := -1.0         # s since the throat changed last and made them stale, -1: built or being built
var _lines_built := []          # what it built: [line_chunks']


func _lines_start() -> void:
	_lines_want = -1.0
	_lines_built = []
	_lines_task = WorkerThreadPool.add_task(_lines_build.bind(space.rho0, space.h, space.fillet, space.lift), false, "field lines")


## Built for another length than the throat's now, or not built yet.
func lines_stale() -> bool:
	return _lines_want >= 0.0 or _lines_task >= 0


## On a worker thread: reads nothing of the app's, only makes new things.
func _lines_build(rho0: float, h: float, fillet: float, lift: float) -> void:
	_lines_built = [line_chunks(WormholeSpace.new(rho0, h, fillet, lift))]


func _exit_tree() -> void:
	if _lines_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_lines_task)
		_lines_task = -1
	# the field lines' and the cells' instances and MultiMeshes (the RenderingServer's: no node frees them), and the
	# MultiMeshes' draw commands: Godot 4.7.2 forgets those as it frees the rest (MeshStorage::_multimesh_allocate_data)
	var commands := _line_commands_old
	for mm in [_line_mm] + _cells_mm:
		commands.append(RenderingServer.multimesh_get_command_buffer_rd_rid(mm))
	for r in [_line_inst, _line_mm] + _cells_inst + _cells_mm:
		RenderingServer.free_rid(r)
	for fx in [space_eyes, foveation, field_lines]:
		fx.release()
	RenderingServer.call_on_render_thread(_free_commands.bind(commands))


static func _free_commands(commands: Array[RID]) -> void:
	for r in commands:
		if r.is_valid():
			RenderingServer.get_rendering_device().free_rid(r)


## The field lines, built: in place, and shown if their view is on and they are not stale again.
## Building them takes many frames, so while the menu's row slides every result would be stale: start
## once the throat has been left alone for longer than the row held ever leaves it (LINES_CALM). Off
## the main thread is not free for it either: both threads take Godot's one lock on its table of
## objects, and the main thread spins on it for milliseconds if the builder loses its processor
## holding it (issue #222).
func _lines_ready() -> void:
	if _lines_task >= 0:
		if not WorkerThreadPool.is_task_completed(_lines_task):
			return
		WorkerThreadPool.wait_for_task_completion(_lines_task)
		_lines_task = -1
		if _lines_want < 0.0:
			_lines_set(_lines_built[0])
			_arrows_shown(gravity_view == 2)
	if _lines_want > LINES_CALM:
		_lines_start()


## The field lines' chunks (line_chunks) to FieldLines, with their MultiMesh's
## draw command.
func _lines_set(chunks: Dictionary) -> void:
	# Each field has its own number of instances. The indirect command
	# belongs to that allocation and its mesh. Replace the two together.
	var old := _line_mm
	_line_mm = RenderingServer.multimesh_create()
	RenderingServer.multimesh_allocate_data(_line_mm, maxi(chunks.n, 1) * LINE_IMAGES,
			RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
	RenderingServer.multimesh_set_mesh(_line_mm, _line_mesh.get_rid())
	if old.is_valid():
		RenderingServer.instance_set_base(_line_inst, _line_mm)
		# Godot forgets its draw command (_exit_tree). FieldLines writes it until it has the new one's.
		_line_commands_old.append(RenderingServer.multimesh_get_command_buffer_rd_rid(old))
		RenderingServer.free_rid(old)
	_lines_pending = chunks
	_lines_commands()


## The field lines' chunks to FieldLines once their MultiMesh's draw command is there (it is made
## with the frame after its data).
func _lines_commands() -> void:
	if _lines_pending.is_empty():
		return
	var cmd := RenderingServer.multimesh_get_command_buffer_rd_rid(_line_mm)
	if not cmd.is_valid():
		return
	field_lines.set_lines(_lines_pending, LINE_IMAGES, cmd)
	_lines_pending = {}
	RenderingServer.call_on_render_thread(_free_commands.bind(_line_commands_old.duplicate()))
	_line_commands_old.clear()


## The field lines shown or not, and their places in the view worked out (FieldLines' LINES) or not.
func _arrows_shown(on: bool) -> void:
	arrows_shown = on
	RenderingServer.instance_set_visible(_line_inst, on)
	field_lines.enabled = on


## Each frame: the head in the curved space (l, n), its frame [right, up, back] there (the play
## space's axes) and its place in the room. SpaceEyes puts each view's eye there.
func set_head(l: float, n: Vector3, hf: Array, head_pos: Vector3) -> void:
	space_eyes.set_head(l, n, hf, head_pos)
	# the bodies seen straight (body.gdshaderinc, DIRECT: the scene's objects, the toys out in a flat
	# universe) only from an eye out of the curved zone in their own universe, from anywhere else their
	# vertices only go off the picture. Which eyes are out there SpaceEyes finds as the frame is drawn,
	# the headset's pose read again. Here the GPU is only spared those that no eye can be out for: the
	# head is DIRECT_MARGIN or more within the zone
	var outside := absf(l) >= space.L - DIRECT_MARGIN
	for k in statics.size():
		RenderingServer.instance_set_visible(statics[k].get_instance(), statics[k].visible and outside and (l > 0.0) == (k == 0))
	for mm in [balls, cubes]:
		RenderingServer.instance_set_visible(mm.get_instance(), mm.visible and outside)


## Check before the first simulation step. A change to the scene or to the game
## rules must still leave room when every moving body is on the same flat sheet.
func capacity_error(required: int) -> String:
	if required > BODY_SLOTS:
		return "Need %d moving bodies, layout.BODY_SLOTS is %d" % [required, BODY_SLOTS]
	var obstacles := lens_static.size() / 4
	if obstacles + BODY_SLOTS > LENS_MAX or LENS_MAX % 4 != 0:
		return "Lens needs %d obstacles + %d bodies in groups of four, layout.LENS_MAX is %d" % [
				obstacles, BODY_SLOTS, LENS_MAX]
	return ""


## The movable balls and cubes: balls by their centres (points of R^4) and (colour, radius), cubes
## by their centres, two body axes each (unit vectors of R^4, tangent at the centre: cube_axes holds
## E1, E2 of the first cube, then the second's...; the third follows from them) and (colour, half
## size). Colours as Godot's Color takes them (sRGB). Each is drawn
## as a body out in a flat universe (seen straight, and in the lens list) or, reaching into the
## curved zone, as one in it (zone_passes.gdshaderinc).
func set_objects(pos: PackedVector4Array, col: PackedVector4Array, cpos := PackedVector4Array(),
		cube_axes := PackedVector4Array(), ccol := PackedVector4Array()) -> void:
	var error := try_set_objects(pos, col, cpos, cube_axes, ccol)
	if error != "":
		# A broken producer must not leave the simulation running with invisible colliders.
		push_error(error)
		get_tree().quit(1)


## Validate the whole submission before changing any pass, including in release builds.
func try_set_objects(pos: PackedVector4Array, col: PackedVector4Array, cpos: PackedVector4Array,
		cube_axes: PackedVector4Array, ccol: PackedVector4Array) -> String:
	var n := pos.size()
	var nc := cpos.size()
	var error := capacity_error(n + nc)
	if error != "":
		return error
	if col.size() != n or ccol.size() != nc or cube_axes.size() != 2 * nc:
		return "Invalid body data: %d balls (%d colours), %d cubes (%d colours, %d axes)" % [
				n, col.size(), nc, ccol.size(), cube_axes.size()]
	var flat := Vector2i.ZERO   # counts of balls and cubes in the flat worlds
	var inz := Vector2i.ZERO    # and in the curved zone
	var lens_a := PackedVector4Array()
	var lens_b := PackedVector4Array()
	var zone_rows := PackedVector4Array()       # their rows (zone_passes.gdshaderinc's ZoneBodies)
	for i in n:
		var C := pos[i]
		var c := _linear(col[i])
		if ball_in_zone(C, col[i].w):
			zone_rows.append_array([C, Vector4(col[i].w, c.r, c.g, c.b),
					Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1)])
			inz.x += 1
		else:
			# The x and y axes already span a tangent pair on either flat sheet.
			_place(balls.multimesh, flat.x, pack(C, Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0)), c)
			flat.x += 1
			var rows := [Vector4(C.x, C.y, C.z, 0.0), Vector4(1.0, 0.0, 0.0, col[i].w),
					Vector4(0.0, 1.0, 0.0, 0.0), Vector4(c.r, c.g, c.b, 0.0)]
			if C.w > 0.0:
				lens_a.append_array(rows)
			else:
				lens_b.append_array(rows)
	for i in nc:
		var C := cpos[i]
		var E1 := cube_axes[2 * i]
		var E2 := cube_axes[2 * i + 1]
		var c := _linear(ccol[i])
		var half := ccol[i].w
		if cube_in_zone(C, E1, E2, half):
			var at := space.point_of(C)
			var N := space.normal4(at[0], at[1])
			zone_rows.append_array([C, Vector4(-half, c.r, c.g, c.b), E1, E2, WormholeSpace.cross4(E1, E2, N), N])
			inz.y += 1
		else:
			_place(cubes.multimesh, flat.y, pack(C, E1, E2), c)
			flat.y += 1
			var rows := [Vector4(C.x, C.y, C.z, 2.0), Vector4(E1.x, E1.y, E1.z, half),
					Vector4(E2.x, E2.y, E2.z, half), Vector4(c.r, c.g, c.b, half)]
			if C.w > 0.0:
				lens_a.append_array(rows)
			else:
				lens_b.append_array(rows)
	balls.multimesh.visible_instance_count = flat.x
	cubes.multimesh.visible_instance_count = flat.y
	zone_rows.resize(int(LAYOUT.ZONE_BODY) * BODY_SLOTS)
	for mat in zone_mats:
		mat.set_shader_parameter("zone_body", zone_rows)
	foveation.set_zone(zone_rows, inz)
	zone_count = inz
	_upload_lens(lens_a, lens_b)
	toy_count = n + nc
	ball_col = col
	bodies.clear()
	for i in n:
		bodies.append(["ball", pos[i], col[i].w])
	for i in nc:
		bodies.append(["cube", cpos[i], ccol[i].w])
	return ""


## One instance of a ball or cube in a flat world.
static func _place(mm: MultiMesh, k: int, xf: Transform3D, c: Color) -> void:
	mm.set_instance_transform(k, xf)
	mm.set_instance_custom_data(k, c)


## Whether a body reaches into the curved zone: the zone is all of the space nearer than Rout to the
## throat's centre in R^4's xyz, and past Rout there are only the two flat sheets, so the body's
## point nearest the centre decides, at any length and shape of the throat. C.w is not compared with
## the sheets' w = h: C is float32, h is not, and the farther apart the sheets the more they differ
## (past h = 32 m by up to 2e-6 m).
func ball_in_zone(C: Vector4, radius: float) -> bool:
	return Vector3(C.x, C.y, C.z).length() < space.Rout + radius


## The same for a cube, by the cube itself: its bounding ball reaches up to 0.73 of the half size
## farther than its face. E1 and E2 lie in the flat sheet, if the cube's centre does.
func cube_in_zone(C: Vector4, E1: Vector4, E2: Vector4, half: float) -> bool:
	var c := Vector3(C.x, C.y, C.z)
	if c.length() < space.Rout:
		return true
	var e1 := Vector3(E1.x, E1.y, E1.z)
	var e2 := Vector3(E2.x, E2.y, E2.z)
	# the throat's centre in the cube's own axes, and how far past its faces along each
	var past := Vector3(c.dot(e1), c.dot(e2), c.dot(e1.cross(e2))).abs() - half * Vector3.ONE
	return past.max(Vector3.ZERO).length() < space.Rout


## The scene's static objects as the lens list has them (lens.gdshaderinc), A's then B's, in R^4's
## xyz of their universe (chart B is mirrored in x), but with z still from the floor. _upload_lens takes
## the height of the throat's centre off as it sends them: kept without it, they would hold a height of
## their own, right only until the throat has another.
func _lens_statics() -> void:
	var counts := [0, 0]
	lens_static = PackedVector4Array()
	for k in 2:
		var key := "A" if k == 0 else "B"
		var mx := 1.0 if k == 0 else -1.0
		var spheres: Array = scene["spheres_" + key]
		for i in spheres.size():
			var p: Array = spheres[i]
			var c: Color = SPHERE_COLORS[(i + (0 if k == 0 else spheres.size())) % SPHERE_COLORS.size()]
			lens_static.append_array([Vector4(mx * p[0], p[1], p[2], 0.0), Vector4(1, 0, 0, p[3]),
					Vector4(0, 1, 0, 0), Vector4(c.r, c.g, c.b, 0)])
			counts[k] += 1
		for p: Array in scene.get("pillars_" + key, []):
			var c := PILLAR_COLOR
			lens_static.append_array([Vector4(mx * p[0], p[1], 0.5 * p[3], 3.0), Vector4(1, 0, 0, p[2]),
					Vector4(0, 1, 0, 0), Vector4(c.r, c.g, c.b, 0.5 * p[3])])
			counts[k] += 1
		for p: Array in scene.get("boxes_" + key, []):
			var c := BOX_COLOR
			lens_static.append_array([Vector4(mx * p[0], p[1], p[2], 1.0), Vector4(1, 0, 0, p[3]),
					Vector4(0, 1, 0, p[3]), Vector4(c.r, c.g, c.b, p[3])])
			counts[k] += 1
	lens_static_n = Vector2(counts[0], counts[1])


## The lens list: the static objects shown (show_scene) and the toys out in each universe (rows of
## four as lens.gdshaderinc takes them), A's then B's, each universe's by nearness (_nearest_first).
func _upload_lens(toys_a: PackedVector4Array, toys_b: PackedVector4Array) -> void:
	var na := int(lens_static_n.x)
	var shown := lens_static.duplicate() if statics.is_empty() or statics[0].visible else PackedVector4Array()
	for i in range(0, shown.size(), 4):
		shown[i].z -= space.lift
	var rows := _nearest_first(shown.slice(0, 4 * na) + toys_a)
	var ca := rows.size() / 4
	rows.append_array(_nearest_first(shown.slice(4 * na) + toys_b))
	_lens_toys = [toys_a, toys_b]
	give_lens(rows, Vector2(ca, rows.size() / 4 - ca))


## Rows of four, counts.x of A's bodies and counts.y of B's after them, to the passes that draw them, in the order they are given in
func give_lens(rows: PackedVector4Array, counts: Vector2) -> void:
	var total := rows.size() / 4
	rows.resize(4 * LENS_MAX)
	# lens_cull: four bodies to four rows, their x, y, z and reaches (bodies past the count none)
	var cull := PackedVector4Array()
	cull.resize(LENS_MAX)
	for g in range(0, total, 4):
		var a := _lens_ball(rows, g)
		var b := _lens_ball(rows, g + 1) if g + 1 < total else Vector4.ZERO
		var c := _lens_ball(rows, g + 2) if g + 2 < total else Vector4.ZERO
		var d := _lens_ball(rows, g + 3) if g + 3 < total else Vector4.ZERO
		cull[g] = Vector4(a.x, b.x, c.x, d.x)
		cull[g + 1] = Vector4(a.y, b.y, c.y, d.y)
		cull[g + 2] = Vector4(a.z, b.z, c.z, d.z)
		cull[g + 3] = Vector4(a.w, b.w, c.w, d.w)
	foveation.set_lens(rows, cull, counts)


## Rows of four of the lens list, the nearest to the throat's centre first. Light leaves the throat outward, so it mostly meets them in this order, and the passes begin
## with it (foveation.gdshaderinc, Walk). In another order they begin a texel anew more often, and not every texel is quite the same: a nearer body that takes less than a
## fiftieth of one from those before it is not worth that, and at the ends of an arc what two share of a texel is told by the one drawn last. That is the thousandth texel, by
## a few hundredths of it (nearer_hides_test.gd), and yet a picture may not go by the order in which toys are picked up: so it is told by where the bodies are.
static func _nearest_first(rows: PackedVector4Array) -> PackedVector4Array:
	var order := PackedVector4Array()
	for i in range(0, rows.size(), 4):
		var c := rows[i]
		order.append(Vector4(Vector3(c.x, c.y, c.z).length_squared(), c.x, c.y, i))
	order.sort()
	var out := PackedVector4Array()
	for o in order:
		out.append_array(rows.slice(int(o.w), int(o.w) + 4))
	return out


## A ball round body i of the lens list (rows of four, lens.gdshaderinc), its radius in w: a
## sphere's own, a cylinder's and a box's out to their corners. A tenth of a millimetre over it, far over
## what the last bits of the float sums of lens_cull's tests could take off: they pass every body
## the ray can meet.
static func _lens_ball(rows: PackedVector4Array, i: int) -> Vector4:
	var c := rows[4 * i]
	var kind := int(c.w + 0.5)
	c.w = rows[4 * i + 1].w
	if kind == 3:
		c.w = Vector2(c.w, rows[4 * i + 3].w).length()
	elif kind != 0:
		c.w = Vector3(c.w, rows[4 * i + 2].w, rows[4 * i + 3].w).length()
	c.w += 1e-4
	return c


var _lens_toys := [PackedVector4Array(), PackedVector4Array()]


## Hand i's beam (0 left, 1 right): the line through points of R^4 (pts, at most BEAM_POINTS: the
## rest are left out), radii[k] to either side at pts[k], in colour col (sRGB); fewer than two
## points: none.
func set_beam(i: int, pts: PackedVector4Array, radii: PackedFloat32Array, col: Color) -> void:
	var n := mini(pts.size(), BEAM_POINTS)
	_beam_on[i] = n >= 2
	if _warm == 0:
		beams[i].visible = n >= 2
	if n < 2:
		return
	_beam_set[i] = [pts.slice(0, n), radii.slice(0, n), col]
	_beam_params(i)


## How much of the view is black, 0 to 1 (Main.lift_to).
func set_dark(x: float) -> void:
	_dark.visible = x > 0.0 or _warm > 0
	(_dark.material_override as ShaderMaterial).set_shader_parameter("dark", x)


## Hand i's beam to the material it is drawn with.
func _beam_params(i: int) -> void:
	var m := beam_mats[i]
	m.set_shader_parameter("beam_p", _beam_set[i][0])
	m.set_shader_parameter("beam_r", _beam_set[i][1])
	m.set_shader_parameter("beam_n", _beam_set[i][0].size())
	m.set_shader_parameter("beam_col", _beam_set[i][2])


static func _linear(c: Vector4) -> Color:
	var k := Color(c.x, c.y, c.z).srgb_to_linear()
	return Color(k.r, k.g, k.b, c.w)


## A body's centre and two axes (points and vectors of R^4) in the 12 numbers of an instance
## transform, as body.gdshaderinc reads them.
static func pack(C: Vector4, E1: Vector4, E2: Vector4) -> Transform3D:
	return Transform3D(Basis(Vector3(C.x, C.y, C.z), Vector3(C.w, E1.x, E1.y), Vector3(E1.z, E1.w, E2.x)),
			Vector3(E2.y, E2.z, E2.w))


## How gravity is shown: GRAVITY_VIEWS (docs/gravity.md, «Показ»).
func set_gravity_view(view: int) -> void:
	gravity_view = clampi(view, 0, GRAVITY_VIEWS.size() - 1)
	foveation.gravity = gravity_view > 0
	_arrows_shown(gravity_view == 2 and not lines_stale())
	Journal.line("gravity view: ", GRAVITY_VIEWS[gravity_view])


## The scene's static objects shown or not (the stereo check scene takes them away).
func show_scene(on: bool) -> void:
	for s in statics:
		s.visible = on
	_upload_lens(_lens_toys[0], _lens_toys[1])


## Eye v's frustum by the runtime's projection: the tangents of its sides' angles off the view
## axis, left, right, bottom, top (negative left of and below the axis).
func frustum(v: int) -> Vector4:
	var p := xr.get_projection_for_view(v, 1.0, Main.NEAR, 100.0)
	# a frustum's projection: x.x = 2 / (right - left), z.x = (right + left) / (right - left), and
	# y.y, z.y likewise for top and bottom
	var across := Vector2(p.z.x - 1.0, p.z.x + 1.0) / p.x.x
	var up := Vector2(p.z.y - 1.0, p.z.y + 1.0) / p.y.y
	return Vector4(across.x, across.y, up.x, up.y)


# ---------------------------------------------------------------- meshes

static func _multimesh(mesh: Mesh, mat: ShaderMaterial, count: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0
	mm.custom_aabb = AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.extra_cull_margin = 16384.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func _body(mesh: Mesh, mat: ShaderMaterial) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.extra_cull_margin = 16384.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## ZONE_QUADS cells, VERTEX.x the corner, VERTEX.y which (zone_bodies.gdshaderinc).
static func _cells_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for k in int(LAYOUT.ZONE_QUADS):
		v.append_array([Vector3(0.0, k, 0.0), Vector3(1.0, k, 0.0), Vector3(2.0, k, 0.0), Vector3(3.0, k, 0.0)])
		idx.append_array([4 * k, 4 * k + 1, 4 * k + 2, 4 * k + 2, 4 * k + 1, 4 * k + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	m.custom_aabb = AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4)
	return m


## A MultiMesh drawn indirect, everywhere in view.
func _indirect(mm: RID, mat: ShaderMaterial) -> RID:
	var inst := RenderingServer.instance_create2(mm, get_parent().get_parent().get_world_3d().scenario)
	RenderingServer.instance_set_custom_aabb(inst, AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4))
	RenderingServer.instance_set_extra_visibility_margin(inst, 16384.0)
	RenderingServer.instance_geometry_set_cast_shadows_setting(inst, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_geometry_set_material_override(inst, mat.get_rid())
	return inst


## A beam's ribbon (beam.gdshader): two vertices a point and two past either end: (the point, the
## side, -1 or 1 past the first or the last).
static func _beam_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for i in BEAM_POINTS + 2:
		var at := clampi(i - 1, 0, BEAM_POINTS - 1)
		v.append_array([Vector3(at, -1.0, i - 1 - at), Vector3(at, 1.0, i - 1 - at)])
		if i > 0:
			var a := 2 * i - 2
			idx.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _ball_mesh() -> Mesh:
	var s := SphereMesh.new()
	s.radius = 1.0
	s.height = 2.0
	s.radial_segments = BALL_SEGMENTS
	s.rings = BALL_RINGS
	return s


static func _cube_mesh() -> Mesh:
	var b := BoxMesh.new()
	b.size = Vector3(2.0, 2.0, 2.0)
	b.subdivide_width = CUBE_STEPS - 1
	b.subdivide_height = CUBE_STEPS - 1
	b.subdivide_depth = CUBE_STEPS - 1
	return b


## One universe's static objects in its chart coordinates (z up), each with its colour.
func _scene_mesh(side: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var key := "A" if side > 0.0 else "B"
	var up := Basis(Vector3(1, 0, 0), PI / 2.0)      # Godot's meshes are y up: y -> z
	var spheres: Array = scene["spheres_" + key]
	for i in spheres.size():
		var s: Array = spheres[i]
		var m := SphereMesh.new()
		m.radius = s[3]
		m.height = 2.0 * s[3]
		m.radial_segments = 64 if s[3] >= 2.0 else 48
		m.rings = m.radial_segments / 2
		_append(st, m, Transform3D(up, Vector3(s[0], s[1], s[2])), SPHERE_COLORS[(i + (0 if side > 0.0 else spheres.size())) % SPHERE_COLORS.size()])
	for p: Array in scene.get("pillars_" + key, []):
		var c := CylinderMesh.new()
		c.top_radius = p[2]
		c.bottom_radius = p[2]
		c.height = p[3]
		c.radial_segments = 48
		c.rings = 8
		_append(st, c, Transform3D(up, Vector3(p[0], p[1], 0.5 * p[3])), PILLAR_COLOR)
	for bx: Array in scene.get("boxes_" + key, []):
		var m := BoxMesh.new()
		m.size = Vector3.ONE * 2.0 * bx[3]
		m.subdivide_width = 3
		m.subdivide_height = 3
		m.subdivide_depth = 3
		_append(st, m, Transform3D(up, Vector3(bx[0], bx[1], bx[2])), BOX_COLOR)
	# shared corners once: each vertex costs the GPU a geodesic (body.gdshaderinc), and without an
	# index every triangle would have its own three
	st.index()
	return st.commit()


static func _append(st: SurfaceTool, mesh: PrimitiveMesh, xf: Transform3D, color: Color) -> void:
	var arr := mesh.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nv: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	for k in idx:
		st.set_color(color)
		st.set_normal(xf.basis * nv[k])
		st.add_vertex(xf * v[k])


## The gravity view's field lines with their arrows (docs/gravity.md, «Показ»; the constants
## LINE_* and ARROW_*) of the space sp, in chunks (nothing but sp is read, so they are built off the
## main thread when the throat changes: Main._space_changed): LINE_STEPS steps of a line, LINE_CV
## vertices each (line_mesh: its strip, then up to LINE_ARROWS arrows; a chunk's last ones repeated
## where it has fewer). Each with its outline (_line_chunks). Returns n: the chunks; in: a vertex's
## point (l, n.y, n.z) and 1 for an arrow's, 0 for the line's (FieldLines' LINES works out where it
## is in the view); data: three texels a vertex for the vertex shader (body.gdshaderinc, ARROWS):
## (its colour, 1 for an arrow's), (how far inside the coloured part), (how far inside its line's, its height
## over the throat's centre).
## On the vertical surface x = 0 take the polar angle from +z, n = (0, sin a, cos a).
static func line_chunks(sp: WormholeSpace) -> Dictionary:
	var k := int((sp.Rout + LINE_REACH) / LINE_STEP)
	var out := {"n": 0, "in": PackedFloat32Array(), "data": PackedFloat32Array()}
	for side in [1.0, -1.0]:
		for i in range(-k, k + 1):
			var pts := _field_line(sp, side, i * LINE_STEP)
			if pts.size() >= 2:
				_line_chunks(sp, pts, out)
	return out


## The chunks' mesh: LINE_CV vertices, VERTEX.x the vertex's place in the chunk: the strip's, two a
## point (k = 2 i + side), its quads between each two points, then each arrow's triangle.
static func line_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	for k in LINE_CV:
		v.append(Vector3(k, 0.0, 0.0))
	var idx := PackedInt32Array()
	for i in LINE_STEPS:
		idx.append_array([2 * i, 2 * i + 2, 2 * i + 1, 2 * i + 1, 2 * i + 2, 2 * i + 3])
	for a in LINE_ARROWS:
		var k0 := 2 * (LINE_STEPS + 1) + 3 * a
		idx.append_array([k0, k0 + 1, k0 + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	m.custom_aabb = AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4)
	return m


## In the orthonormal frame of the meridian (dl, r da), the negative
## gradient of the potential f(l) cos a. On the vertical axis a = 0
## exactly, including where both components vanish at the middle.
static func _force(sp: WormholeSpace, p: Vector2) -> Vector2:
	var f := sp.gravity_f(p.x)
	return Vector2(-f[1] * cos(p.y), f[0] * sin(p.y) / sp.r(p.x))


static func _field_dir(sp: WormholeSpace, p: Vector2) -> Vector2:
	var t := _force(sp, p).normalized()
	return Vector2(t.x, t.y / sp.r(p.x))


## A step of ds m along the field from p: third-order Runge-Kutta.
static func _field_step(sp: WormholeSpace, p: Vector2, ds: float) -> Vector2:
	var k1 := _field_dir(sp, p)
	var k2 := _field_dir(sp, p + 0.5 * ds * k1)
	var k3 := _field_dir(sp, p + 0.75 * ds * k2)
	return p + ds * ((2.0 * k1 + 3.0 * k2 + 4.0 * k3) / 9.0)


static func _over_floor(sp: WormholeSpace, p: Vector2) -> float:
	return sp.r(p.x) * cos(p.y) + sp.lift


## The lines are for who stands on the floor as much as for the throat: they start Rout + LINE_TOP over
## the floor and over the throat's centre, whichever is higher. Measured from the centre alone, they
## would go under the floor with it.
##
## Along the field by arc length. r cos a is non-increasing: its derivative
## has the sign of -(r' f' cos² a + f/r sin² a). Stop at the floor or at
## a zero of the field. The latter are at l = sin a = 0: a step no longer
## than the distance to them in the cylinder metric, with all its stages
## inside it (_field_step), reaches one without stepping past it. What is left of
## a line before either end is divided evenly: a hair's length left over would have no
## direction in single precision, and the line's end would be turned at random.
static func _field_line(sp: WormholeSpace, side: float, y: float) -> Array:
	var top := sp.Rout + LINE_TOP + maxf(-sp.lift, 0.0)      # over the centre
	var p := Vector2(side * (Vector2(y, top).length() - sp.Rout + sp.L), atan2(y, top))
	var pts := [[p.x, p.y, _force(sp, p).length()]]
	while true:
		var zero := Vector2(p.x, sp.rho0 * sin(p.y)).length()
		if zero == 0.0:
			break
		# how far the line goes on: to its end if that is within two steps, evenly divided then
		var left := minf(2.0 * LINE_DS, zero)
		# (a metre along a line is at most a metre down)
		var lands := _over_floor(sp, p) < left and _over_floor(sp, _field_step(sp, p, left)) <= 0.0
		if lands:
			var a := 0.0
			var z := left
			for _it in 16:
				var m := 0.5 * (a + z)
				if _over_floor(sp, _field_step(sp, p, m)) > 0.0:
					a = m
				else:
					z = m
			left = a
		var ds := left / ceilf(left / LINE_DS)
		p = _field_step(sp, p, ds)
		pts.append([p.x, p.y, _force(sp, p).length()])
		if lands and ds == left:
			break
	return pts


## A line through pts ([l, beta, g]) LINE_WIDTH to each side, with an arrow every ARROW_GAP along
## it, in the colour of g where each point is, and its dark outline ARROW_RIM wide all round: the
## outline's outer edge, each vertex with how far it is inside the coloured part (a strip's way in
## from its two edges, LINE_WIDTH - x and LINE_WIDTH + x at x across it, and 1; an arrow's place in
## its coloured triangle's barycentric coordinates) and inside the line's (the same way in, for an
## arrow too, which is coloured over its line), so the outline is the pixels where none of them is
## all positive (body.gdshaderinc, ARROWS), not a mesh of its own. An arrow a hair nearer the eye
## than its line. Into out (line_chunks), a chunk each LINE_STEPS steps.
static func _line_chunks(sp: WormholeSpace, pts: Array, out: Dictionary) -> void:
	var w := LINE_WIDTH + ARROW_RIM
	# each point's two vertices: [(l, a), x across, colour]
	var pairs := []
	for i in pts.size():
		var a: Array = pts[maxi(i - 1, 0)]
		var b: Array = pts[mini(i + 1, pts.size() - 1)]
		var p: Array = pts[i]
		var rr := sp.r(p[0])
		var t := Vector2(b[0] - a[0], (b[1] - a[1]) * rr).normalized()
		var side := Vector2(-t.y, t.x)
		var c := _gravity_color(p[2])
		pairs.append([[Vector2(p[0] + w * side.x, p[1] + w * side.y / rr), w, c], [Vector2(p[0] - w * side.x, p[1] - w * side.y / rr), -w, c]])
	# the arrows, each along the line where it stands: [its step, its three vertices: [(l, a), colour,
	# barycentric, x across the line]]
	var arrows := []
	var s := 0.0
	var next := 0.5 * ARROW_GAP
	for i in range(1, pts.size()):
		var a: Array = pts[i - 1]
		var b: Array = pts[i]
		var rr := sp.r(0.5 * (a[0] + b[0]))
		var d := Vector2(b[0] - a[0], (b[1] - a[1]) * rr)
		var len := d.length()
		while next < s + len:       # (none at the very end: there may be no field to point along)
			var f := (next - s) / len
			var at := Vector2(lerpf(a[0], b[0], f), lerpf(a[1], b[1], f))
			var t := _force(sp, at).normalized()       # (its step's chord turns aside where the field bends)
			var side := Vector2(-t.y, t.x)
			var c := _gravity_color(lerpf(a[2], b[2], f))
			# the coloured triangle, and the outline's round it: (along t, across) from where it stands
			var tip := 0.5 * ARROW_LENGTH * t
			var inner := [tip, -tip + ARROW_HALF * side, -tip - ARROW_HALF * side]
			var back := -(0.5 * ARROW_LENGTH + ARROW_RIM) * t
			var outer := [tip + 2.0 * ARROW_RIM * t, back + (ARROW_HALF + 2.0 * ARROW_RIM) * side, back - (ARROW_HALF + 2.0 * ARROW_RIM) * side]
			var vs := []
			for o: Vector2 in outer:
				vs.append([Vector2(at.x + o.x, at.y + o.y / rr), c, _barycentric(o, inner), o.dot(side)])
			arrows.append([(i - 1) / LINE_STEPS, vs])
			next += ARROW_GAP
		s += len
	var steps := pts.size() - 1
	var first := 0
	for ch in ceili(float(steps) / LINE_STEPS):
		var last: Array = pairs[mini(LINE_STEPS * ch + LINE_STEPS, steps)][1]
		for i in LINE_STEPS + 1:
			for v: Array in pairs[mini(LINE_STEPS * ch + i, steps)]:
				var x: float = v[1]
				var across := Vector2(LINE_WIDTH - x, LINE_WIDTH + x)
				_line_vertex(sp, out, v[0], v[2], false, Color(across.x, across.y, 1.0), across)
		for a in LINE_ARROWS:
			var has_arrow: bool = first < arrows.size() and arrows[first][0] == ch
			for k in 3:
				if has_arrow:
					var v: Array = arrows[first][1][k]
					var x: float = v[3]
					_line_vertex(sp, out, v[0], v[1], true, v[2], Vector2(LINE_WIDTH - x, LINE_WIDTH + x))
				else:
					var x: float = last[1]
					_line_vertex(sp, out, last[0], last[2], false, Color(-1.0, -1.0, -1.0), Vector2(LINE_WIDTH - x, LINE_WIDTH + x))
			if has_arrow:
				first += 1
		out.n += 1


## A vertex of the field lines' chunks at (l, beta) of the surface n.x = 0 (line_chunks), with its height over the
## throat's centre: what is under the floor is not drawn.
static func _line_vertex(sp: WormholeSpace, out: Dictionary, q: Vector2, c: Color, arrow: bool, inner: Color, line: Vector2) -> void:
	var a := 1.0 if arrow else 0.0
	out.in.append_array([q.x, sin(q.y), cos(q.y), a])
	out.data.append_array([c.r, c.g, c.b, a, inner.r, inner.g, inner.b, 0.0, line.x, line.y, sp.r(q.x) * cos(q.y), 0.0])


## Point o's barycentric coordinates in the triangle tri (three Vector2), as a Color's r, g, b.
static func _barycentric(o: Vector2, tri: Array) -> Color:
	var e1: Vector2 = tri[1] - tri[0]
	var e2: Vector2 = tri[2] - tri[0]
	var q: Vector2 = o - tri[0]
	var den := e1.cross(e2)
	var u := q.cross(e2) / den
	var v := e1.cross(q) / den
	return Color(1.0 - u - v, u, v, 0.0)


## An arrow's colour at g (in g): look.gdshaderinc's look_grav_colour, brighter by ARROW_GLOW.
static func _gravity_color(g: float) -> Color:
	var t := 10.0 * g if g < 1.0 else 10.0 + 4.342944819 * log(g)
	var u := clampf(t / 10.0, 0.0, 1.0)
	var c := Color(0.03, 0.03, 0.10).lerp(Color(0.45, 0.08, 0.50), u * 2.0) if u < 0.5 \
			else Color(0.45, 0.08, 0.50).lerp(Color(0.95, 0.40, 0.12), u * 2.0 - 1.0)
	c = c.lerp(Color(0.95, 0.80, 0.18), smoothstep(0.85, 1.0, u))
	if t > 10.0:
		var v := clampf((t - 10.0) / 10.0, 0.0, 1.0)
		c = Color(0.95, 0.80, 0.18).lerp(Color(0.95, 0.12, 0.05), v * 2.0) if v < 0.5 \
				else Color(0.95, 0.12, 0.05).lerp(Color.WHITE, v * 2.0 - 1.0)
	return Color(c.r * ARROW_GLOW, c.g * ARROW_GLOW, c.b * ARROW_GLOW)
