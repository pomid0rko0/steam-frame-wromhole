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
const SCENE_SHADER := preload("res://shaders/scene.gdshader")
const BEAM_SHADER := preload("res://shaders/beam.gdshader")
const ZONE_SHADERS := [preload("res://shaders/zone_balls.gdshader"), preload("res://shaders/zone_cubes.gdshader"),
		preload("res://shaders/zone_balls_turns.gdshader"), preload("res://shaders/zone_cubes_turns.gdshader"),       # of each list of cells (zone_cell_at)
		preload("res://shaders/zone_balls_middles.gdshader"), preload("res://shaders/zone_cubes_middles.gdshader"), preload("res://shaders/zone_cubes_edges.gdshader"),
		preload("res://shaders/zone_balls_edges.gdshader")]       # and of the middles of their faces, a near cube's edges and a near ball's outline (ZONE_WALLS)
const CELL_LISTS := 4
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

var space: WormholeSpace
var scene: Dictionary
var xr: XRInterface             # null on the desktop
var floor_mat := ShaderMaterial.new()   # the floor's quad's: the texture foveation works out
var zone_mats: Array[ShaderMaterial] = [ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new(), ShaderMaterial.new()]   # the bodies' in the zone, each of ZONE_SHADERS
var ball_mat := ShaderMaterial.new()
var cube_mat := ShaderMaterial.new()
var scene_mats: Array[ShaderMaterial] = []
var beam_mats: Array[ShaderMaterial] = [ShaderMaterial.new(), ShaderMaterial.new()]   # the left hand's and the right's
var balls: MultiMeshInstance3D          # out in a flat universe: seen straight and through the lens
var cubes: MultiMeshInstance3D
var statics: Array[MeshInstance3D] = []
# the cells of the pictures of the bodies in the zone, each list a MultiMesh drawn indirect (the RenderingServer's: a MultiMesh node has no indirect drawing),
# as many as foveation's ZONE_CELLS counts
var _cells_mm: Array[RID] = []
var _cells_inst: Array[RID] = []
var _cells_mesh_: ArrayMesh
var _cells_set := false       # foveation has their draw commands
var beams: Array[MeshInstance3D] = []
var floor_quad: MeshInstance3D
# on the camera's compositor (Main), in this order
var space_eyes: SpaceEyes            # where the eyes are, for the others and every material
var foveation := Foveation.new()     # the floor, the sky, the lens and the bodies in the zone
var field_lines := FieldLines.new()  # the gravity view's lines, over foveation's texture
var gravity_view := 0           # 0 off, 1 the floor coloured by gravity, 2 also the lines of its field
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
	field_lines.foveation = foveation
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
		if k >= CELL_LISTS:
			# (first of all: a pixel of theirs costs next to nothing, and hides what is behind it before that is worked out)
			zone_mats[k].render_priority = -1
			zone_mats[k].set_shader_parameter("zone_middles", foveation.middles_tex)
	foveation.xr = xr
	ball_mat.shader = BALL_SHADER
	cube_mat.shader = CUBE_SHADER
	for m in beam_mats:
		m.shader = BEAM_SHADER
	for side in [1.0, -1.0]:
		var m := ShaderMaterial.new()
		m.shader = SCENE_SHADER
		m.set_shader_parameter("sheet", side)
		scene_mats.append(m)
	field_lines.setup()
	# what stands before or behind what the texture shows asks it (behind.gdshaderinc)
	foveation.sample_mats.assign([floor_mat, ball_mat, cube_mat] + zone_mats)
	foveation.sample_mats.append_array(beam_mats + scene_mats)
	for m: ShaderMaterial in materials():
		if m.shader not in with_lines:
			var sh := Shader.new()
			sh.code = m.shader.code.replace("shader_type spatial;", "shader_type spatial;\n#define LINES")
			with_lines[m.shader] = sh
			without_lines[sh] = m.shader
	_choose_programs(true)


## The bodies and the beams drawn by the programs that ask whether a field line is before them, or by those that do not (behind.gdshaderinc).
func _choose_programs(lines: bool) -> void:
	var others := with_lines if lines else without_lines
	for m in materials():
		if m.shader in others:
			m.shader = others[m.shader]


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
	_cells_mesh_ = _cells_mesh()
	for k in zone_mats.size():
		var mat := zone_mats[k]
		var mm := RenderingServer.multimesh_create()
		RenderingServer.multimesh_allocate_data(mm, (int(LAYOUT.CELL_ROOM) / 2 if k < CELL_LISTS else int(LAYOUT.MIDDLE_ROOM)) / int(LAYOUT.ZONE_QUADS),
				RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
		RenderingServer.multimesh_set_mesh(mm, _cells_mesh_.get_rid())
		_cells_mm.append(mm)
		_cells_inst.append(_indirect(mm, mat))
	var ribbon := _beam_mesh()
	# below the floor at the start, where nothing of it is seen, until a hand points
	var under := PackedVector4Array([Vector4(10.0, 0.0, -space.lift - 1.0, space.h), Vector4(11.0, 0.0, -space.lift - 1.0, space.h)])
	for hand in 2:
		var b := _body(ribbon, beam_mats[hand])
		beams.append(b)
		_beam_set.append([under, PackedFloat32Array([0.01, 0.01]), Color.BLACK])
		_beam_params(_beam_set.size() - 1)
		play.add_child(b)


## Warm up the beams and the bodies' programs at startup, those with the field lines and then those without. Compiling
## a pipeline at first use can stall a frame and leave SteamVR running at half rate.
func _process(_delta: float) -> void:
	if not _cells_set:
		var cmd: Array[RID] = []
		cmd.assign(_cells_mm.map(RenderingServer.multimesh_get_command_buffer_rd_rid))
		if cmd.all(func(c: RID) -> bool: return c.is_valid()):
			foveation.set_cells(cmd)
			_cells_set = true
	if _warm > 0:
		_warm -= 1
		_choose_programs(_warm > WARM or (_warm == 0 and gravity_view == 2))
		if _warm == 0:
			for k in beams.size():
				beams[k].visible = _beam_on[k]
			set_dark(0.0)


# Black over the view (dark.gdshader), over everything: the menu too
const DARK_SHADER := preload("res://shaders/dark.gdshader")
var _dark: MeshInstance3D
const WARM := 2                 # frames by each of their programs
var _warm := 2 * WARM + 1       # frames left drawing the beams and the bodies (_process)
# The programs of materials() for while the field lines are shown, by those for while they are not, and back (_choose_programs)
var with_lines: Dictionary[Shader, Shader] = {}
var without_lines: Dictionary[Shader, Shader] = {}
var _beam_on: Array[bool] = [false, false]
var _beam_set := []             # each hand's beam: its points, half widths and colour (set_beam)


## Every material that reads geo_uniforms.gdshaderinc.
func materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = [ball_mat, cube_mat]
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
	_numbers()


## The throat's numbers to all that draws it: the menu's rows held change them in every frame.
func _numbers() -> void:
	var numbers := space.numbers()
	for m in materials():
		m.set_shader_parameter("g_space", numbers)
	foveation.set_space(numbers)
	field_lines.set_space()


## The throat's length or height changed. The bodies' places are to be told anew before the next frame (Main.draw_toys).
func space_changed() -> void:
	_numbers()


func _exit_tree() -> void:
	# the cells' instances and MultiMeshes (the RenderingServer's: no node frees them), and the
	# MultiMeshes' draw commands: Godot 4.7.2 forgets those as it frees the rest (MeshStorage::_multimesh_allocate_data)
	var commands: Array[RID] = []
	for mm in _cells_mm:
		commands.append(RenderingServer.multimesh_get_command_buffer_rd_rid(mm))
	for r in _cells_inst + _cells_mm:
		RenderingServer.free_rid(r)
	for fx in [space_eyes, foveation, field_lines]:
		fx.release()
	RenderingServer.call_on_render_thread(_free_commands.bind(commands))


static func _free_commands(commands: Array[RID]) -> void:
	for r in commands:
		if r.is_valid():
			RenderingServer.get_rendering_device().free_rid(r)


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
	field_lines.enabled = gravity_view == 2
	foveation.lines = gravity_view == 2
	if _warm == 0:
		_choose_programs(gravity_view == 2)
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
