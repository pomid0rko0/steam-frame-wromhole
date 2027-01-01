class_name Renderer
extends Node3D
## See docs/geometry.md, «Как рисуется кадр» for the rendering method.
## A ray can meet the floor on its way into the zone, in the zone or past it. The floor's quad shows Foveation's texture,
## which holds the length of the light's path from the eye to what it shows, for whatever may be behind that.
## The floor quad follows the camera. Body shaders read packed geometry from instance
## transforms, so bodies must live under the stationary play-space origin instead.
## Assign a shader before attaching a mesh or Godot compiles its default lit material too.

const FLOOR_SHADER := preload("res://shaders/floor_sample.gdshader")
const BALL_SHADER := preload("res://shaders/toy_ball.gdshader")
const CUBE_SHADER := preload("res://shaders/toy_cube.gdshader")
const ZONE_BALL_SHADER := preload("res://shaders/zone_ball.gdshader")
const ZONE_CUBE_SHADER := preload("res://shaders/zone_cube.gdshader")
const CYLINDER_BALL_SHADER := preload("res://shaders/zone_cylinder_ball.gdshader")
const CYLINDER_CUBE_SHADER := preload("res://shaders/zone_cylinder_cube.gdshader")
# One pool per frame. A hand, a toy and a benchmark body cost the same slot.
# Reserve the entire pool in the lens too: all of them may be flat at once.
const LAYOUT: Dictionary = preload("res://inputs.json").data.layout
const BODY_SLOTS := int(LAYOUT.BODY_SLOTS)
const LENS_MAX := int(LAYOUT.LENS_MAX)
const DIRECT_MARGIN := 0.2      # m: an eye's l off the head's as set_head has it, at most (with room to spare)
# a body in the curved zone: each of its images in the picture (ZONE_IMAGES at most) on the mesh its
# place there needs (zone_sections.gdshaderinc's SIZES): the fine one for one of the first ZS_FINE
# when large, a ball's thin ones (ZONE_LODS: the coarse one's nodes, fewer) and a cube's ribbon when
# thin, else the coarse one (body.gdshaderinc, ZONE: azimuths about the eye's axis, points round
# each section);
# each mesh a MultiMesh drawn indirect, its instances the list ZoneSections' LISTS makes and their
# count written by it. An instance spans one part across the mesh, with both end columns, so the
# triangles and all their vertices stay the same. Seen from the throat's cylinder, a body's k-th
# turn round it is a ring as long as its first image that thins only as 1 / k
const ZONE_IMAGES := int(LAYOUT.ZONE_IMAGES)
const ZONE_AZIMUTHS := [64, 64]  # balls', cubes'
const ZONE_ROUND := 48
const ZONE_ROUND_COARSE := 12
# the zone's meshes, in ZoneSections' lists' order: [kind (0 balls, 1 cubes), azimuths, points round a
# section]: the fine one's nodes, or the coarse one's (each mesh's azimuths and points a divisor of
# theirs); a cube's last, the ribbon: each column's three nodes of the coarse one that ZoneSections'
# RIBBONS chose (ZONE_RIBBON)
const ZONE_LODS := [[0, 64, 48], [0, 64, 12], [0, 64, 6], [0, 32, 6], [0, 16, 4], [1, 64, 48], [1, 64, 12], [1, 64, 2]]
const ZONE_RIBBON := 7
const SCENE_SHADER := preload("res://shaders/scene.gdshader")
const BEAM_SHADER := preload("res://shaders/beam.gdshader")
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
var floor_mat := ShaderMaterial.new()
var ball_mat := ShaderMaterial.new()
var cube_mat := ShaderMaterial.new()
var zone_mats: Array[ShaderMaterial] = []   # ZONE_LODS in order, general then cylinder
var scene_mats: Array[ShaderMaterial] = []
var beam_mats: Array[ShaderMaterial] = []   # the left hand's and the right's
var balls: MultiMeshInstance3D          # out in a flat universe: seen straight and through the lens
var cubes: MultiMeshInstance3D
# in the curved zone (or reaching into it): ZONE_LODS' meshes, MultiMeshes drawn indirect, and their
# instances (the RenderingServer's: a MultiMesh node has no indirect drawing); the meshes kept
var _zone_mm: Array[RID] = []
var _zone_inst: Array[RID] = []
var _zone_meshes: Array[Mesh] = []
var _zone_cmds := false         # their draw commands handed to zone_sections
var statics: Array[MeshInstance3D] = []
var beams: Array[MeshInstance3D] = []
var floor_quad: MeshInstance3D
# on the camera's compositor (Main), in this order
var space_eyes: SpaceEyes            # where the eyes are, for the others and every material
var foveation := Foveation.new()     # the texture the quad shows
var zone_sections := ZoneSections.new()   # the zone bodies' meshes
var field_lines := FieldLines.new()  # the gravity view's lines, over that texture
var gravity_view := 0           # 0 off, 1 the floor coloured by gravity, 2 also the lines of its field
var toy_count := 0              # balls and cubes drawn (set_objects)
var zone_count := Vector2i.ZERO  # of them drawn as the curved zone's (_zone_bodies): balls, cubes
var ball_col := PackedVector4Array()   # the balls' (colour, radius) as set_objects got them
var bodies: Array = []          # what set_objects drew: [kind ("ball", "cube"), centre (R^4), radius or half size]
var lens_static := PackedVector4Array()   # the scene's static objects for the lens list, A's then B's, z from the floor
var lens_static_n := Vector2.ZERO


func _init(p_space: WormholeSpace, p_scene: Dictionary) -> void:
	space = p_space
	scene = p_scene
	space_eyes = SpaceEyes.new(space)
	foveation.eyes = space_eyes
	zone_sections.eyes = space_eyes
	field_lines.foveation = foveation
	_lens_statics()


func _setup_materials() -> void:
	floor_mat.shader = FLOOR_SHADER
	floor_mat.render_priority = FLOOR_PRIORITY
	foveation.xr = xr
	ball_mat.shader = BALL_SHADER
	cube_mat.shader = CUBE_SHADER
	# the meshes' nodes: ZoneSections' slots, balls' first, then cubes', each the fine mesh's rows,
	# then the coarse one's (both kinds' meshes alike: one grid for its compute shader)
	assert(ZONE_AZIMUTHS[0] == ZONE_AZIMUTHS[1])
	zone_sections.setup(ZONE_AZIMUTHS[0], ZONE_ROUND, ZONE_ROUND_COARSE)
	# Both programs read the same list. LISTS gives one of them no instances.
	for draw in 2 * ZONE_LODS.size():
		var k := draw % ZONE_LODS.size()
		var kind: int = ZONE_LODS[k][0]
		var fine: bool = ZONE_LODS[k][2] == ZONE_ROUND
		assert(ZONE_AZIMUTHS[kind] % ZONE_LODS[k][1] == 0 and (ZONE_ROUND if fine else ZONE_ROUND_COARSE) % ZONE_LODS[k][2] == 0)
		var pieces := ZoneSections.pieces(k)
		assert(ZONE_LODS[k][1] % pieces == 0)
		var m := ShaderMaterial.new()
		if draw < ZONE_LODS.size():
			m.shader = ZONE_BALL_SHADER if kind == 0 else ZONE_CUBE_SHADER
		else:
			m.shader = CYLINDER_BALL_SHADER if kind == 0 else CYLINDER_CUBE_SHADER
		# the nodes the mesh's VERTEX.xy span: the fine mesh's, else the coarse one's
		m.set_shader_parameter("zone_round", float(ZONE_ROUND if fine else ZONE_ROUND_COARSE))
		m.set_shader_parameter("zone_columns", float(ZONE_AZIMUTHS[kind]) / pieces)
		m.set_shader_parameter("zone_nodes", zone_sections.tex)
		m.set_shader_parameter("zone_cull", zone_sections.cull_tex)
		m.set_shader_parameter("zone_paths", zone_sections.path_tex)
		m.set_shader_parameter("zone_list", zone_sections.list_tex)
		m.set_shader_parameter("zone_list_row", k)
		m.set_shader_parameter("zone_row", 0 if fine else ZONE_ROUND + 1)
		m.set_shader_parameter("zone_slot_rows", ZONE_ROUND + ZONE_ROUND_COARSE + 2)
		if k == ZONE_RIBBON:
			m.set_shader_parameter("zone_ribbon", true)
			m.set_shader_parameter("zone_ribbons", zone_sections.ribbon_tex)
		zone_mats.append(m)
	zone_sections.foveation = foveation     # their images past ZONE_IMAGES' go into its texture (Foveation.render_tail)
	field_lines.setup()
	for hand in 2:
		var m := ShaderMaterial.new()
		m.shader = BEAM_SHADER
		beam_mats.append(m)
	foveation.sample_mats = [floor_mat, ball_mat, cube_mat, beam_mats[0], beam_mats[1]]
	foveation.sample_mats.append_array(zone_mats + scene_mats)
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
	for side in [1.0, -1.0]:
		var m := ShaderMaterial.new()
		m.shader = SCENE_SHADER
		m.set_shader_parameter("sheet", side)
		scene_mats.append(m)
	_setup_materials()
	var play: Node3D = get_parent().get_parent()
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
	for draw in zone_mats.size():
		var k := draw % ZONE_LODS.size()
		var pieces := ZoneSections.pieces(k)
		if draw < ZONE_LODS.size():
			_zone_meshes.append(_zone_mesh(int(ZONE_LODS[k][1] / pieces), ZONE_LODS[k][2]))
		var grid := _zone_meshes[k]
		var mm := RenderingServer.multimesh_create()
		RenderingServer.multimesh_allocate_data(mm, BODY_SLOTS * ZONE_IMAGES * pieces,
				RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
		RenderingServer.multimesh_set_mesh(mm, grid.get_rid())
		var inst := RenderingServer.instance_create2(mm, play.get_world_3d().scenario)
		RenderingServer.instance_set_custom_aabb(inst, AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4))
		RenderingServer.instance_set_extra_visibility_margin(inst, 16384.0)
		RenderingServer.instance_geometry_set_cast_shadows_setting(inst, RenderingServer.SHADOW_CASTING_SETTING_OFF)
		RenderingServer.instance_geometry_set_material_override(inst, zone_mats[draw].get_rid())
		_zone_mm.append(mm)
		_zone_inst.append(inst)
	_zone_commands()
	for mm in [balls, cubes]:
		play.add_child(mm)
	_upload_lens(PackedVector4Array(), PackedVector4Array())
	for k in 2:
		var mi := _body(_scene_mesh(1.0 if k == 0 else -1.0), scene_mats[k])
		statics.append(mi)
		play.add_child(mi)
	var ribbon := _beam_mesh()
	# below the floor at the start, where nothing of it is seen, until a hand points
	var under := PackedVector4Array([Vector4(10.0, 0.0, -space.lift - 1.0, space.h), Vector4(11.0, 0.0, -space.lift - 1.0, space.h)])
	for hand in 2:
		var b := _body(ribbon, beam_mats[hand])
		beams.append(b)
		_beam_set.append([under, PackedFloat32Array([0.01, 0.01]), Color.BLACK])
		play.add_child(b)
		_beam_params(hand)


## Warm up the beams and the zone's meshes at startup, by the programs with the field lines and then by those without. Compiling
## a pipeline at first use can stall a frame and leave SteamVR running at half rate.
func _process(_delta: float) -> void:
	_zone_commands()
	if _warm > 0:
		_warm -= 1
		_zone_visible()
		_choose_programs(_warm > WARM or (_warm == 0 and gravity_view == 2))
		if _warm == 0:
			for k in beams.size():
				beams[k].visible = _beam_on[k]
			set_dark(0.0)


## The meshes of the kinds of bodies there are in the zone, and whether their images past the meshes' are worked out.
func _zone_visible() -> void:
	zone_sections.tail_on = tail_shown and zone_count != Vector2i.ZERO and space.Lc > 0.0
	for k in _zone_inst.size():
		RenderingServer.instance_set_visible(_zone_inst[k], _warm > 0 or zone_count[ZONE_LODS[k % ZONE_LODS.size()][0]] > 0)


## The zone meshes' draw commands to zone_sections, once they are there.
func _zone_commands() -> void:
	if _zone_cmds:
		return
	var cmds: Array[RID] = []
	for mm in _zone_mm:
		cmds.append(RenderingServer.multimesh_get_command_buffer_rd_rid(mm))
	if cmds.size() == zone_mats.size() and cmds.all(func(r: RID) -> bool: return r.is_valid()):
		zone_sections.set_commands(cmds)
		_zone_cmds = true


# Black over the view (dark.gdshader), over everything: the menu too
const DARK_SHADER := preload("res://shaders/dark.gdshader")
var _dark: MeshInstance3D
const WARM := 2                 # frames by each of their programs
var _warm := 2 * WARM + 1       # frames left drawing the beams and the zone's meshes (_process)
# The programs of materials() for while the field lines are shown, by those for while they are not, and back (_choose_programs)
var with_lines: Dictionary[Shader, Shader] = {}
var without_lines: Dictionary[Shader, Shader] = {}
# the tail's strips (Foveation.render_tail), else one band; the speed check compares (bench.gd)
var tail_strips := true:
	set(v):
		tail_strips = v
		zone_sections.tail_strips = v
# the tail drawn where there is one; the speed check takes it away to time it (bench.gd's VARIANTS)
var tail_shown := true:
	set(v):
		tail_shown = v
		_zone_visible()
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
		m.set_shader_parameter("space_eyes", space_eyes.tex)
	foveation.set_tables(tab.axes, sweep, ImageTexture.create_from_image(space.gravity_table()))
	zone_sections.set_tables(tab.axes, sweep)
	_numbers()


## The throat's numbers to all that draws it: the menu's rows held change them in every frame.
func _numbers() -> void:
	var numbers := space.numbers()
	for m in materials():
		m.set_shader_parameter("g_space", numbers)
	foveation.set_space(numbers)
	zone_sections.set_space(numbers)
	field_lines.set_space()


## The throat's length or height changed. The bodies' places are to be told anew before the next frame (Main.draw_toys).
func space_changed() -> void:
	_numbers()
	_zone_visible()


func _exit_tree() -> void:
	# the zone meshes' instances and MultiMeshes (the RenderingServer's: no node
	# frees them), and the MultiMeshes' draw commands: Godot 4.7.2 forgets those as it frees the rest
	# (MeshStorage::_multimesh_allocate_data)
	var commands: Array[RID] = []
	for mm in _zone_mm:
		commands.append(RenderingServer.multimesh_get_command_buffer_rd_rid(mm))
	for r in _zone_inst + _zone_mm:
		RenderingServer.free_rid(r)
	for fx in [space_eyes, foveation, zone_sections, field_lines]:
		fx.release()
	RenderingServer.call_on_render_thread(_free_commands.bind(commands))
	_zone_inst.clear()
	_zone_mm.clear()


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
## as a body out in a flat universe (seen straight, and in the lens list) or as one in the curved
## zone (_zone_bodies; its meshes' nodes by ZoneSections, this frame's).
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
	var zone_rows := PackedVector4Array()       # dense: cubes start at this frame's zone ball count
	zone_rows.resize(4 * BODY_SLOTS)
	var zoned := _zone_bodies(pos, col, cpos, cube_axes, ccol)
	for i in n:
		var C := pos[i]
		var c := _linear(col[i])
		if zoned[i] != 0:
			var e := _tangent_pair(C)
			var k: int = 4 * inz.x
			zone_rows[k] = C
			zone_rows[k + 1] = e[0]
			zone_rows[k + 2] = e[1]
			zone_rows[k + 3] = Vector4(col[i].w, c.r, c.g, c.b)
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
		if zoned[n + i] != 0:
			var k: int = 4 * (inz.x + inz.y)
			zone_rows[k] = C
			zone_rows[k + 1] = E1
			zone_rows[k + 2] = E2
			zone_rows[k + 3] = Vector4(half, c.r, c.g, c.b)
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
	zone_sections.set_bodies(zone_rows, inz)
	zone_count = inz
	_zone_visible()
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


## Which bodies (the balls, then the cubes; 1 or 0 each) are drawn as the curved zone's. Those that
## reach into it, and no other for its own sake: one costs the GPU many times a flat body. What is wholly
## in the zone light meets before anything out past it. But a body can stick out of the zone, and then a
## flat one can stand between the zone and that part of it (a hand before the toy it reaches for). Seen
## through the zone the flat one is only in Foveation's texture, as coarse as that is. So it is drawn as
## the zone's too, a mesh, so that depth orders the two, and so are those before it in turn. The scene's obstacles stand farther
## out than a body can stick out (tests/zone_test.gd).
func _zone_bodies(pos: PackedVector4Array, col: PackedVector4Array, cpos: PackedVector4Array,
		cube_axes: PackedVector4Array, ccol: PackedVector4Array) -> PackedByteArray:
	var n := pos.size()
	var centres := pos + cpos
	var reach := PackedFloat32Array()        # the radius of a ball round each that holds it
	var out := PackedByteArray()
	var new: Array[int] = []                 # the zone's, what is before them not looked for yet
	for i in centres.size():
		var cube := i - n
		reach.append(col[i].w if cube < 0 else ccol[cube].w * sqrt(3.0))
		out.append(int(ball_in_zone(pos[i], reach[i]) if cube < 0
				else cube_in_zone(cpos[cube], cube_axes[2 * cube], cube_axes[2 * cube + 1], ccol[cube].w)))
		if out[i] != 0:
			new.append(i)
	while not new.is_empty():
		var i: int = new.pop_back()
		var C := centres[i]
		for k in centres.size():
			if out[k] != 0:
				continue
			# what of the ball round C is in the other's flat sheet is a ball there, less wide the
			# farther C is from the sheet
			var P := centres[k]
			var off := signf(P.w) * space.h - C.w
			var wide := reach[i] * reach[i] - off * off
			if wide > 0.0 and _before(Vector3(P.x, P.y, P.z), reach[k], Vector3(C.x, C.y, C.z), sqrt(wide)):
				out[k] = 1
				new.append(k)
	return out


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


## Whether a flat body in the ball round c of radius r can stand between the zone and the ball round
## z of radius s in its sheet: light goes straight there, so only if it meets the convex hull of that
## ball and the zone's (round 0, of radius Rout), and only if that ball sticks out of the zone's.
## The hull is the balls round t z / |z|, t from 0 to |z|, of radii that go evenly from Rout to s:
## which of them comes nearest c is known in closed form.
func _before(c: Vector3, r: float, z: Vector3, s: float) -> bool:
	var d := z.length()
	if d + s <= space.Rout:
		return false
	var k := (s - space.Rout) / d
	var along := c.dot(z) / d
	var off := sqrt(maxf(c.length_squared() - along * along, 0.0))
	var t := d if k >= 1.0 else clampf(along + k * off / sqrt(1.0 - k * k), 0.0, d)
	return Vector2(off, along - t).length() < space.Rout + k * t + r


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
	var m: ShaderMaterial = beams[i].material_override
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


## Two orthonormal vectors of R^4 tangent to the space at its point C (a ball's frame: any). They are made of the two axes
## that the normal leans to least.
func _tangent_pair(C: Vector4) -> Array[Vector4]:
	var p := space.point_of(C)
	var N := space.normal4(p[0], p[1])
	var lean := N.abs()
	var first := 0
	for i in [1, 2, 3]:
		if lean[i] < lean[first]:
			first = i
	lean[first] = INF
	var next := 0
	for i in [1, 2, 3]:
		if lean[i] < lean[next]:
			next = i
	var e1 := -N[first] * N
	e1[first] += 1.0
	e1 = e1.normalized()
	var e2 := -N[next] * N
	e2[next] += 1.0
	return [e1, (e2 - e2.dot(e1) * e1).normalized()]


## How gravity is shown: GRAVITY_VIEWS (docs/gravity.md, «Показ»).
func set_gravity_view(view: int) -> void:
	gravity_view = clampi(view, 0, GRAVITY_VIEWS.size() - 1)
	foveation.gravity = gravity_view > 0
	field_lines.enabled = gravity_view == 2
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


## A body in the curved zone's mesh (body.gdshaderinc, ZONE): a grid of azimuths x round squares,
## VERTEX.xy in [0, 1]^2.
static func _zone_mesh(azimuths: int, round: int) -> ArrayMesh:
	var v := PackedVector3Array()
	for i in azimuths + 1:
		for j in round + 1:
			v.append(Vector3(float(i) / azimuths, float(j) / round, 0.0))
	var idx := PackedInt32Array()
	var w := round + 1
	for i in azimuths:
		for j in round:
			var a := i * w + j
			idx.append_array([a, a + w, a + 1, a + 1, a + w, a + w + 1])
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
