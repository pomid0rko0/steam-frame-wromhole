class_name Renderer
extends Node3D
## See docs/geometry.md, «Как рисуется кадр» for the rendering method.
## A ray can meet the floor on its way into the zone, in the zone or past it, so the floor's
## quad and the meshes compare depths, each the length of the light's path from the eye.
## The floor quad follows the camera. Body shaders read packed geometry from instance
## transforms, so bodies must live under the stationary play-space origin instead.
## Assign a shader before attaching a mesh or Godot compiles its default lit material too.

# the floor's shaders: plain, coloured by gravity (both gravity views), then the same with the floor
# in the curved zone too (_floor_material), each in a material of its own: a ShaderMaterial keeps
# only the uniforms its shader has, so one material switched between them would lose the gravity table
const FLOOR_SHADERS := [preload("res://shaders/floor.gdshader"), preload("res://shaders/floor_gravity.gdshader"),
		preload("res://shaders/floor_in_zone.gdshader"), preload("res://shaders/floor_gravity_in_zone.gdshader")]
# under foveation the quad only samples its texture (either gravity view's: it works both out)
const FLOOR_SAMPLE_SHADER := preload("res://shaders/floor_sample.gdshader")
const BALL_SHADER := preload("res://shaders/toy_ball.gdshader")
const CUBE_SHADER := preload("res://shaders/toy_cube.gdshader")
const ZONE_BALL_SHADER := preload("res://shaders/zone_ball.gdshader")
const ZONE_CUBE_SHADER := preload("res://shaders/zone_cube.gdshader")
const CYLINDER_BALL_SHADER := preload("res://shaders/zone_cylinder_ball.gdshader")
const CYLINDER_CUBE_SHADER := preload("res://shaders/zone_cylinder_cube.gdshader")
const ZONE_TAIL_SHADER := preload("res://shaders/zone_tail.gdshader")
# One pool per frame. A hand, a toy and a benchmark body cost the same slot.
# Reserve the entire pool in the lens too: all of them may be flat at once.
const LAYOUT: Dictionary = preload("res://inputs.json").data.layout
const BODY_SLOTS := int(LAYOUT.BODY_SLOTS)
const LENS_MAX := int(LAYOUT.LENS_MAX)
const EYES_OFF := 0.05          # m: an eye from the head's middle, at most
const HIDE_REACH := 1.0         # m from the head, and the size over the distance, of a body worth asking what it hides (hiders)
const HIDE_SHARE := 0.12
const DIRECT_MARGIN := 0.2      # m: an eye's l off the head's, at most (with room to spare)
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
const TAIL_SEGMENTS := int(LAYOUT.TAIL_SEGMENTS)   # quads across a sector of the view
const TAIL_PER := ZoneSections.TAIL_STRIPS + 1   # its instances a body slot and side: the strips and the band
const LINE_IMAGES := 6          # images drawn of the field lines
const SCENE_SHADER := preload("res://shaders/scene.gdshader")
# the field lines' and the beams' with foveation off, then on (behind.gdshaderinc), each in a material
# of its own, as the floor's
const ARROW_SHADERS := [preload("res://shaders/arrows.gdshader"), preload("res://shaders/arrows_sample.gdshader")]
const BEAM_SHADERS := [preload("res://shaders/beam.gdshader"), preload("res://shaders/beam_sample.gdshader")]
const GRAVITY_VIEWS := ["off", "floor", "floor and field lines"]
# the meshes: a ball's (the unit sphere; check_scene.gd's balls take the same), a cube's faces in
# CUBE_STEPS x CUBE_STEPS squares, the scene's spheres by size
const BALL_SEGMENTS := 48
const BALL_RINGS := 24
const CUBE_STEPS := 8
const BEAM_POINTS := 80         # a beam's points at most (beam.gdshaderinc's BEAM_POINTS)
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
const LINE_TOP := 2.0           # m over the curved zone's top
const LINE_REACH := 3.0         # m beyond the zone radius along chart y
const LINE_STEP := 1.0          # m between the lines' starts, across (chart y)
const LINE_DS := 0.2            # m: the steps a line is traced and drawn in
const LINE_WIDTH := 0.03        # half a line's width, m
const LINE_STEPS := 5           # a chunk of a line (line_chunks): its steps, its arrows at most, its vertices
const LINE_ARROWS := 2
const LINE_CV := 2 * (LINE_STEPS + 1) + 3 * LINE_ARROWS
const ARROW_GAP := 1.0          # m along a line between its arrows
const ARROW_LENGTH := 0.24      # m
const ARROW_HALF := 0.12        # half an arrow's width, m
const ARROW_RIM := 0.008        # the outline's width, m
const ARROW_RIM_COLOR := Color(0.02, 0.02, 0.02)
const ARROW_GLOW := 1.15        # an arrow is its g's colour this much brighter (_gravity_color)

var space: WormholeSpace
var scene: Dictionary
var xr: XRInterface             # null on the desktop
var floor_mats: Array[ShaderMaterial] = []   # FLOOR_SHADERS' materials
var floor_mat: ShaderMaterial   # the one drawn (_floor_material) without our own foveation
var floor_sample_mat := ShaderMaterial.new()   # the one drawn with it
var ball_mat := ShaderMaterial.new()
var cube_mat := ShaderMaterial.new()
var zone_mats: Array[ShaderMaterial] = []   # ZONE_LODS in order, general then cylinder
var scene_mats: Array[ShaderMaterial] = []
var arrow_mats: Array[ShaderMaterial] = []  # ARROW_SHADERS' materials
var beam_mats: Array[ShaderMaterial] = []   # BEAM_SHADERS': the left hand's and the right's of the first, then of the second
var balls: MultiMeshInstance3D          # out in a flat universe: seen straight and through the lens
var cubes: MultiMeshInstance3D
# in the curved zone (or reaching into it): ZONE_LODS' meshes, MultiMeshes drawn indirect, and their
# instances (the RenderingServer's: a MultiMesh node has no indirect drawing); the meshes kept
var _zone_mm: Array[RID] = []
var _zone_inst: Array[RID] = []
var _zone_meshes: Array[Mesh] = []
var _zone_cmds := false         # their draw commands handed to zone_sections
var tail_mat := ShaderMaterial.new()   # and their images past ZONE_IMAGES' (zone_tail.gdshader)
var tail: MultiMeshInstance3D   # an instance per body slot and side (zone_tail.gdshader)
var statics: Array[MeshInstance3D] = []
# the field lines: their chunks (line_mesh) as a MultiMesh drawn indirect (the RenderingServer's: a
# MultiMesh node has no indirect drawing), an instance a chunk's image ZoneSections' LINE_LISTS found
# drawn (body.gdshaderinc, ARROWS)
var _line_mm: RID
var _line_inst: RID
var _line_mesh: ArrayMesh
var arrows_shown := false
var _line_commands_old: Array[RID] = []     # draw commands of the field lines' MultiMeshes before this one, not freed yet (_lines_set)
var _lines_pending := {}        # chunks waiting for their draw command (_lines_commands)
var beams: Array[MeshInstance3D] = []
var floor_quad: MeshInstance3D
var foveation := Foveation.new()   # the floor coarser away from the gaze (on the camera's compositor: Main)
var zone_sections := ZoneSections.new()   # the zone bodies' meshes (on the camera's compositor too)
var gravity_view := 0           # 0 off, 1 the floor coloured by gravity, 2 also arrows of its field
var toy_count := 0              # balls and cubes drawn (set_objects)
var zone_count := Vector2i.ZERO  # of them drawn as the curved zone's (_zone_bodies): balls, cubes
var ball_col := PackedVector4Array()   # the balls' (colour, radius) as set_objects got them
var bodies: Array = []          # what set_objects drew: [kind ("ball", "cube"), centre (R^4), radius or half size]
var lens_static := PackedVector4Array()   # the scene's static objects in the lens list, A's then B's
var lens_static_n := Vector2.ZERO


func _init(p_space: WormholeSpace, p_scene: Dictionary) -> void:
	space = p_space
	scene = p_scene
	_lens_statics()


func _setup_materials() -> void:
	for sh in FLOOR_SHADERS:
		var m := ShaderMaterial.new()
		m.shader = sh
		m.render_priority = FLOOR_PRIORITY
		m.set_shader_parameter("view_far", Main.FAR)
		floor_mats.append(m)
	floor_sample_mat.shader = FLOOR_SAMPLE_SHADER
	floor_sample_mat.render_priority = FLOOR_PRIORITY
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
	tail_mat.shader = ZONE_TAIL_SHADER
	tail_mat.set_shader_parameter("view_far", Main.FAR)
	tail_mat.set_shader_parameter("zone_cull", zone_sections.cull_tex)
	# under foveation the tail goes into its texture per texel instead (Foveation.render_tail, from
	# zone_sections' passes)
	zone_sections.foveation = foveation
	for sh in ARROW_SHADERS:
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("arrow_rim", Vector3(ARROW_RIM_COLOR.r, ARROW_RIM_COLOR.g, ARROW_RIM_COLOR.b))
		arrow_mats.append(m)
	for sh in BEAM_SHADERS:
		for hand in 2:
			var m := ShaderMaterial.new()
			m.shader = sh
			beam_mats.append(m)
	foveation.sample_mats = [floor_sample_mat, arrow_mats[1], beam_mats[2], beam_mats[3]]
	foveation.sample_mats.append_array(zone_mats)       # what the floor in the zone can hide (floor_hides.gdshaderinc)


func _ready() -> void:
	_setup_materials()
	var play: Node3D = get_parent().get_parent()
	for side in [1.0, -1.0]:
		var m := ShaderMaterial.new()
		m.shader = SCENE_SHADER
		m.set_shader_parameter("sheet", side)
		scene_mats.append(m)
	upload_space()
	floor_quad = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	floor_quad.mesh = q
	_floor_material()
	foveation.toggled.connect(_floor_material)
	foveation.toggled.connect(_line_materials)
	foveation.toggled.connect(_tail_visible)
	floor_quad.extra_cull_margin = 16384.0
	floor_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(floor_quad)
	# every material the floor's quad may take, in a corner's few pixels for the warm frames (_process)
	var corner := QuadMesh.new()
	corner.size = Vector2(0.01, 0.01)
	corner.center_offset = Vector3(-0.99, -0.99, 0.0)
	for m in floor_mats + [floor_sample_mat]:
		var c := MeshInstance3D.new()
		c.mesh = corner
		c.material_override = m
		c.extra_cull_margin = floor_quad.extra_cull_margin
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(c)
		_warm_quads.append(c)
	_dark = MeshInstance3D.new()
	_dark.mesh = q
	var black := ShaderMaterial.new()
	black.shader = DARK_SHADER
	black.render_priority = RenderingServer.MATERIAL_RENDER_PRIORITY_MAX
	_dark.material_override = black
	_dark.extra_cull_margin = floor_quad.extra_cull_margin
	_dark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_dark)
	# under the camera too: sectors of each eye's view round its radial direction, per body and side
	# its strips and band (zone_tail.gdshader); those of the bodies in the zone drawn (set_objects)
	tail = _multimesh(_zone_mesh(TAIL_SEGMENTS, 1), tail_mat, 2 * BODY_SLOTS * TAIL_PER)
	for i in tail.multimesh.instance_count:
		tail.multimesh.set_instance_transform(i, Transform3D.IDENTITY)
	tail.multimesh.visible_instance_count = tail.multimesh.instance_count
	tail.visible = false
	add_child(tail)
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
	_line_mesh = line_mesh()
	_lines_set(line_chunks(space))
	_line_inst = RenderingServer.instance_create2(_line_mm, play.get_world_3d().scenario)
	RenderingServer.instance_set_custom_aabb(_line_inst, AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4))
	RenderingServer.instance_set_extra_visibility_margin(_line_inst, 16384.0)
	RenderingServer.instance_geometry_set_cast_shadows_setting(_line_inst, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	for m in arrow_mats:
		m.set_shader_parameter("line_view", zone_sections.line_tex)
		m.set_shader_parameter("line_data", zone_sections.line_data_tex)
		m.set_shader_parameter("line_list", zone_sections.line_list_tex)
	_arrows_shown(false)
	var ribbon := _beam_mesh()
	# below the floor at the start, where nothing of it is seen, until a hand points
	var under := PackedVector4Array([Vector4(10.0, 0.0, -space.lift - 1.0, space.h), Vector4(11.0, 0.0, -space.lift - 1.0, space.h)])
	for hand in 2:
		var b := _body(ribbon, beam_mats[hand])
		beams.append(b)
		_beam_set.append([under, PackedFloat32Array([0.01, 0.01]), Color.BLACK])
		play.add_child(b)
	_line_materials()


## Warm up gravity views and beams at startup. Compiling a pipeline at first use can
## stall a frame and leave SteamVR running at half rate.
func _process(_delta: float) -> void:
	_lines_ready()
	_lines_commands()
	_zone_commands()
	if _warm > 0:
		_warm -= 1
		_arrows_shown(_warm > 0 or (gravity_view == 2 and not lines_stale()))
		_tail_visible()
		if _warm == 0:
			for k in beams.size():
				beams[k].visible = _beam_on[k]
			set_dark(0.0)
			for c in _warm_quads:
				c.queue_free()
			_warm_quads.clear()


func _tail_visible() -> void:
	tail.visible = _warm > 0 or (_tail_on and tail_shown and not foveation.enabled)
	zone_sections.tail_on = _tail_on and tail_shown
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


## The floor's quad's material: foveation's while it is on (it samples its texture), else the gravity
## view's per-pixel floor, each for a floor in the curved zone or out of it.
func _floor_material() -> void:
	var in_zone := int(space.floor_in_zone())
	floor_mat = floor_mats[2 * in_zone + mini(gravity_view, 1)]
	floor_quad.material_override = floor_sample_mat if foveation.enabled else floor_mat
	for m in zone_mats:
		m.set_shader_parameter("floor_hides", in_zone == 1 and foveation.enabled)


## The field lines' and the beams' materials, for foveation on or off.
func _line_materials() -> void:
	var on := int(foveation.enabled)
	RenderingServer.instance_geometry_set_material_override(_line_inst, arrow_mats[on].get_rid())
	for hand in beams.size():
		beams[hand].material_override = beam_mats[2 * on + hand]
		_beam_params(hand)


# Black over the view (dark.gdshader), over everything: the menu too
const DARK_SHADER := preload("res://shaders/dark.gdshader")
var _dark: MeshInstance3D
var _warm := 3                  # frames left drawing the gravity views, the beams and the tail (_process)
var _warm_quads: Array[MeshInstance3D] = []
var _tail_on := false           # a body in the zone, and a throat with a cylinder: the tail drawn
# the tail's strips drawn (zone_tail.gdshader), else one band; the speed check compares (bench.gd)
var tail_strips := true:
	set(v):
		tail_strips = v
		tail_mat.set_shader_parameter("tail_strips_on", v)
		zone_sections.tail_strips = v
# the tail drawn where it is on; the speed check takes it away to time it (bench.gd's VARIANTS)
var tail_shown := true:
	set(v):
		tail_shown = v
		if tail:
			_tail_visible()
var _beam_on: Array[bool] = [false, false]
var _beam_set := []             # each hand's beam: its points, half widths and colour (set_beam)


## Every material that reads geo_uniforms.gdshaderinc.
func materials(include_cylinder := true) -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = [ball_mat, cube_mat]
	out.append_array(arrow_mats)
	if include_cylinder:
		out.append_array(zone_mats)
	else:
		out.append_array(zone_mats.slice(0, ZONE_LODS.size()))
	out.append(tail_mat)
	out.append_array(beam_mats)
	out.append_array(floor_mats)
	out.append_array(scene_mats)
	return out


## The throat's shape and what is built for it (WormholeSpace.set_profile's list): the profile,
## the sweep table, the floor's lift and gravity there. Slow in GDScript: not per frame.
func upload_space() -> void:
	var tab := space.sweep_table()
	_sweep_tex = ImageTexture.create_from_image(tab.image)
	_sweep_axes = tab.axes
	_profile()


func _profile() -> void:
	# gravity on a fillet for the gravity view's floor in the zone (look.gdshaderinc, look_grav_at)
	var gt := space.gravity_table()
	var img := Image.create_from_data(gt.size() / 2, 1, false, Image.FORMAT_RGF, gt.to_byte_array())
	if _grav_tex == null:
		_grav_tex = ImageTexture.create_from_image(img)
	else:
		_grav_tex.update(img)
	var g := Vector2(space.grav_a, space.grav_k)
	for m in floor_mats:
		if m.shader in [FLOOR_SHADERS[1], FLOOR_SHADERS[3]]:
			m.set_shader_parameter("g_grav", g)
			m.set_shader_parameter("g_gravtab", _grav_tex)
	for m in materials():
		_space_params(m)
	var u0 := sin(0.5 * space.th0) * sin(0.5 * space.th0)
	var prof := Vector4(space.rho0, space.fillet, space.Lc, space.L)
	var prof2 := Vector4(space.Rout, u0, space.r(0.0), space.th0)
	foveation.set_space(prof, prof2, _sweep_axes, _sweep_tex,
			Vector4(space.lift, space.grav_beta, g.x, g.y), _grav_tex)
	zone_sections.set_space(prof, prof2, _sweep_axes, _sweep_tex, Vector2(space.lift, space.grav_beta))


## The throat's length or height changed. The sweep table stays valid. Hide the field lines, stale now, until
## _lines_ready has them for the latest shape.
func space_changed() -> void:
	_profile()
	_floor_material()
	_lens_statics()
	_upload_lens(_lens_toys[0], _lens_toys[1])
	_tail_on = zone_count != Vector2i.ZERO and space.Lc > 0.0
	_tail_visible()
	_lines_want = Engine.get_process_frames()
	_arrows_shown(false)


var _lines_task := -1           # WorkerThreadPool's task building the field lines, -1 none
var _lines_want := -1           # the frame that last made them stale, -1: built or being built
var _lines_built := []          # what it built: [line_chunks']


func _lines_start() -> void:
	_lines_want = -1
	var shape := Vector4(space.rho0, space.h, space.fillet, space.lift)
	_lines_built = []
	_lines_task = WorkerThreadPool.add_task(_lines_build.bind(shape), false, "field lines")


## Built for another length than the throat's now, or not built yet.
func lines_stale() -> bool:
	return _lines_want >= 0 or _lines_task >= 0


## On a worker thread: reads nothing of the app's, only makes new things.
func _lines_build(shape: Vector4) -> void:
	_lines_built = [line_chunks(WormholeSpace.new(shape.x, shape.y, shape.z, shape.w))]


func _exit_tree() -> void:
	if _lines_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_lines_task)
		_lines_task = -1
	# the zone meshes' and the field lines' instances and MultiMeshes (the RenderingServer's: no node
	# frees them), and the MultiMeshes' draw commands: Godot 4.7.2 forgets those as it frees the rest
	# (MeshStorage::_multimesh_allocate_data)
	var commands := _line_commands_old
	for mm in _zone_mm + [_line_mm]:
		commands.append(RenderingServer.multimesh_get_command_buffer_rd_rid(mm))
	for r in _zone_inst + _zone_mm + [_line_inst, _line_mm]:
		RenderingServer.free_rid(r)
	for fx in [foveation, zone_sections]:
		fx.release()
	RenderingServer.call_on_render_thread(_free_commands.bind(commands))
	_zone_inst.clear()
	_zone_mm.clear()


static func _free_commands(commands: Array[RID]) -> void:
	for r in commands:
		if r.is_valid():
			RenderingServer.get_rendering_device().free_rid(r)


## The field lines, built: in place, and shown if their view is on and they are not stale again.
## Building them takes many frames, so while the length slides every result would be stale: start
## once a frame has left the length alone. Off the main thread is not free for it either: both
## threads take Godot's one lock on its table of objects, and the main thread spins on it for
## milliseconds if the builder loses its processor holding it (issue #222).
func _lines_ready() -> void:
	if _lines_task >= 0:
		if not WorkerThreadPool.is_task_completed(_lines_task):
			return
		WorkerThreadPool.wait_for_task_completion(_lines_task)
		_lines_task = -1
		if _lines_want < 0:
			_lines_set(_lines_built[0])
			_arrows_shown(gravity_view == 2)
	if _lines_want >= 0 and _lines_want < Engine.get_process_frames():
		_lines_start()


## The field lines' chunks (line_chunks) to ZoneSections, with their MultiMesh's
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
		# Godot forgets its draw command (_exit_tree). ZoneSections writes it until it has the new one's.
		_line_commands_old.append(RenderingServer.multimesh_get_command_buffer_rd_rid(old))
		RenderingServer.free_rid(old)
	_lines_pending = chunks
	_lines_commands()


## The field lines' chunks to ZoneSections once their MultiMesh's draw command is there (it is made
## with the frame after its data).
func _lines_commands() -> void:
	if _lines_pending.is_empty():
		return
	var cmd := RenderingServer.multimesh_get_command_buffer_rd_rid(_line_mm)
	if not cmd.is_valid():
		return
	zone_sections.set_lines(_lines_pending, LINE_IMAGES, cmd)
	_lines_pending = {}
	RenderingServer.call_on_render_thread(_free_commands.bind(_line_commands_old.duplicate()))
	_line_commands_old.clear()


## The field lines shown or not, and their places in the view worked out (ZoneSections' LINES) or not.
func _arrows_shown(on: bool) -> void:
	arrows_shown = on
	RenderingServer.instance_set_visible(_line_inst, on)
	zone_sections.set_lines_shown(on)


var _grav_tex: ImageTexture
var _sweep_tex: ImageTexture
var _sweep_axes := Vector4.ZERO


func _space_params(m: ShaderMaterial) -> void:
	var u0 := sin(0.5 * space.th0) * sin(0.5 * space.th0)
	m.set_shader_parameter("g_prof", Vector4(space.rho0, space.fillet, space.Lc, space.L))
	m.set_shader_parameter("g_prof2", Vector4(space.Rout, u0, space.rho0 + 2.0 * space.fillet * u0, space.th0))
	m.set_shader_parameter("g_tabx", _sweep_axes)
	m.set_shader_parameter("g_tab", _sweep_tex)
	m.set_shader_parameter("g_lift", space.lift)
	m.set_shader_parameter("g_beta", space.grav_beta)


## Each frame: the head in the curved space (l, n), its frame [right, up, back] there (the play
## space's axes) and its place in the room; the shaders put each view's eye there.
func set_head(l: float, n: Vector3, hf: Array, head_pos: Vector3) -> void:
	var f := PackedVector4Array(hf)
	# Only the cylinder programs take the eye and axes straight from IMAGES.
	for m in materials(false):
		var k := beam_mats.find(m)
		if k >= 0 and not (beams[k % 2].visible and beams[k % 2].material_override == m):
			continue                    # a beam not drawn: set_beam's frame sets it before this
		m.set_shader_parameter("head_l", l)
		m.set_shader_parameter("head_n", n)
		m.set_shader_parameter("head_f", f)
		m.set_shader_parameter("head_pos", head_pos)
	foveation.set_head(l, n, f, head_pos)
	foveation.set_hiders(hiders(l, n, hf))
	zone_sections.set_head(l, n, f, head_pos)
	# the bodies seen straight (body.gdshaderinc, DIRECT: the scene's objects, the toys out in a flat
	# universe) only from an eye out of the curved zone in their own universe, from anywhere else their
	# vertices only go off the picture: not drawn then (the eyes within DIRECT_MARGIN of the head)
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
	tail_mat.set_shader_parameter("tail_rows", zone_rows)
	tail_mat.set_shader_parameter("tail_count", inz)
	# the zone's bodies' (its balls', then its cubes'); while warming, all
	if tail and _warm == 0:
		tail.multimesh.visible_instance_count = 2 * TAIL_PER * (inz.x + inz.y)
	_tail_on = inz.x + inz.y > 0 and space.Lc > 0.0
	zone_count = inz
	if tail:
		_tail_visible()
	_upload_lens(lens_a, lens_b)
	toy_count = n + nc
	ball_col = col
	bodies.clear()
	for i in n:
		bodies.append(["ball", pos[i], col[i].w, zoned[i] != 0])
	for i in nc:
		bodies.append(["cube", cpos[i], ccol[i].w, zoned[n + i] != 0, cube_axes[2 * i], cube_axes[2 * i + 1]])
	# till the next head: set_head finds them anew
	foveation.set_hiders([])
	return ""


## The bodies right before the head at (l, n) (its frame hf) that hide a good part of the view for sure, for Foveation.set_hiders:
## each seen straight, a mesh, with neither the zone's lens nor the floor before it. A body in the curved zone is put where the
## geodesic to its centre leads, with the axes carried back along it, as in a flat space, and made less by all that the space's
## bend moves its outline there (tests/hide_test.gd).
func hiders(l: float, n: Vector3, hf: Array) -> Array:
	var E := space.embed(l, n)
	var found := []
	for b in bodies:
		var C: Vector4 = b[1]
		var size: float = b[2]
		var d := (C - E).length()
		if d > HIDE_REACH or size < HIDE_SHARE * d or size > d:
			continue
		var reach := size if b[0] == "ball" else sqrt(3.0) * size
		var low := minf(E.z - EYES_OFF, C.z - reach) + space.lift
		if b[3]:
			# how far a geodesic between them dips below both
			low -= (d + reach) * (d + reach) / (8.0 * minf(space.rho0, space.fillet))
		else:
			var from := Vector3(E.x, E.y, E.z)
			var to := Vector3(C.x, C.y, C.z)
			if absf(l) < space.L + EYES_OFF or l * C.w < 0.0 \
					or Geometry3D.get_closest_point_to_segment(Vector3.ZERO, from, to).length() < space.Rout + reach + EYES_OFF:
				continue
		if low < 0.0:
			continue
		# by Jacobi's equation, a point q off the centre c away is seen aside by at most K (c^2 q / 6 + c q^2 / 3 + q^3 / 6)
		# to the third order; half as much again for the rest
		var c := d + EYES_OFF
		var q := reach + EYES_OFF
		var bent := 1.5 / (space.rho0 * minf(space.rho0, space.fillet)) * q * (c * c / 6.0 + c * q / 3.0 + q * q / 6.0) if b[3] else 0.0
		if bent < 0.3 * size:
			found.append([size / d, b, size - bent - 0.001])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var out := []
	for f: Array in found.slice(0, Foveation.HIDERS):
		var b: Array = f[1]
		var at := space.point_of(b[1])
		var T := space.toward(l, n, at[0], at[1])
		var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
		if b[0] == "cube":
			var there := space.geodesic(l, n, T.normalized(), T.length(), hf)
			for k in 2:
				var e := Vector3.ZERO
				for j in 3:
					e[j] = b[4 + k].dot(space.embed_vector(there[0], there[1], there[2][j]))
				axes[k] = e
			axes[0] = axes[0].normalized()
			axes[2] = axes[0].cross(axes[1]).normalized()
			axes[1] = axes[2].cross(axes[0])
		out.append([Vector3(T.dot(hf[0]), T.dot(hf[1]), T.dot(hf[2])), axes[0], axes[1], axes[2], f[2], b[0] == "ball"])
	return out


## One instance of a ball or cube in a flat world.
static func _place(mm: MultiMesh, k: int, xf: Transform3D, c: Color) -> void:
	mm.set_instance_transform(k, xf)
	mm.set_instance_custom_data(k, c)


## Which bodies (the balls, then the cubes; 1 or 0 each) are drawn as the curved zone's. Those that
## reach into it, and no other for its own sake: one costs the GPU many times a flat body and is
## drawn over all that is seen through the throat, a pillar in front of it too. That painting order
## (floor.gdshaderinc) is right for what is in the zone: light from there meets it before it comes
## out. But a body can stick out of the zone, and then a flat one can stand between the zone and
## that part of it (a hand before the toy it reaches for). Such a one is drawn as the zone's too, so
## that depth orders the two, and so are those before it in turn. The scene's obstacles stand farther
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
## xyz of their universe (chart B is mirrored in x).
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
			lens_static.append_array([Vector4(mx * p[0], p[1], p[2] - space.lift, 0.0), Vector4(1, 0, 0, p[3]),
					Vector4(0, 1, 0, 0), Vector4(c.r, c.g, c.b, 0)])
			counts[k] += 1
		for p: Array in scene.get("pillars_" + key, []):
			var c := PILLAR_COLOR
			lens_static.append_array([Vector4(mx * p[0], p[1], 0.5 * p[3] - space.lift, 3.0), Vector4(1, 0, 0, p[2]),
					Vector4(0, 1, 0, 0), Vector4(c.r, c.g, c.b, 0.5 * p[3])])
			counts[k] += 1
		for p: Array in scene.get("boxes_" + key, []):
			var c := BOX_COLOR
			lens_static.append_array([Vector4(mx * p[0], p[1], p[2] - space.lift, 1.0), Vector4(1, 0, 0, p[3]),
					Vector4(0, 1, 0, p[3]), Vector4(c.r, c.g, c.b, p[3])])
			counts[k] += 1
	lens_static_n = Vector2(counts[0], counts[1])


## The lens list: the static objects shown (show_scene) and the toys out in each universe (rows of
## four as lens.gdshaderinc takes them), A's then B's.
func _upload_lens(toys_a: PackedVector4Array, toys_b: PackedVector4Array) -> void:
	var na := int(lens_static_n.x)
	var on := statics.is_empty() or statics[0].visible
	var rows := PackedVector4Array()
	if on:
		rows.append_array(lens_static.slice(0, 4 * na))
	rows.append_array(toys_a)
	var ca := rows.size() / 4
	if on:
		rows.append_array(lens_static.slice(4 * na))
	rows.append_array(toys_b)
	var total := rows.size() / 4
	var cb := total - ca
	rows.resize(4 * LENS_MAX)
	_lens_toys = [toys_a, toys_b]
	# lens_cull: four bodies to four rows, their x, y, z and reaches (bodies past the count none)
	var cull := PackedVector4Array()
	cull.resize(LENS_MAX)
	for i in total:
		var c := rows[4 * i]
		var g := 4 * (i >> 2)
		var k := i & 3
		c.w = _lens_reach(rows, i)
		for j in 4:
			var row := cull[g + j]
			row[k] = c[j]
			cull[g + j] = row
	for m: ShaderMaterial in floor_mats + [arrow_mats[0], beam_mats[0], beam_mats[1]]:
		m.set_shader_parameter("lens_body", rows)
		m.set_shader_parameter("lens_cull", cull)
		m.set_shader_parameter("lens_n", Vector2(ca, cb))
	foveation.set_lens(rows, cull, Vector2(ca, cb))


## How far from its centre body i of the lens list (rows of four, lens.gdshaderinc) reaches: a
## sphere its radius, a cylinder and a box their corners'. A tenth of a millimetre over it, far over
## what the last bits of the float sums of lens_cull's tests could take off: they pass every body
## the ray can meet.
static func _lens_reach(rows: PackedVector4Array, i: int) -> float:
	var r1 := rows[4 * i + 1]
	var r3 := rows[4 * i + 3]
	var reach: float
	match int(rows[4 * i].w + 0.5):
		0:
			reach = r1.w
		3:
			reach = Vector2(r1.w, r3.w).length()
		_:
			reach = Vector3(r1.w, rows[4 * i + 2].w, r3.w).length()
	return reach + 1e-4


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


## Two orthonormal vectors of R^4 tangent to the space at its point C (a ball's frame: any).
func _tangent_pair(C: Vector4) -> Array:
	var p := space.point_of(C)
	var N := space.normal4(p[0], p[1])
	var axes := [Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1)]
	axes.sort_custom(func(a: Vector4, b: Vector4) -> bool: return absf(a.dot(N)) < absf(b.dot(N)))
	var e1: Vector4 = axes[0] - axes[0].dot(N) * N
	e1 = e1.normalized()
	var e2: Vector4 = axes[1] - axes[1].dot(N) * N
	e2 = (e2 - e2.dot(e1) * e1).normalized()
	return [e1, e2]


## How gravity is shown: GRAVITY_VIEWS (docs/gravity.md, «Показ»).
func set_gravity_view(view: int) -> void:
	gravity_view = clampi(view, 0, GRAVITY_VIEWS.size() - 1)
	_floor_material()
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


## A beam's ribbon (beam.gdshaderinc): two vertices a point and two past either end: (the point, the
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


## The gravity view's field lines with their arrows (docs/gravity.md, «Показ»; the constants
## LINE_* and ARROW_*) of the space sp, in chunks (nothing but sp is read, so they are built off the
## main thread when the throat changes: Main._space_changed): LINE_STEPS steps of a line, LINE_CV
## vertices each (line_mesh: its strip, then up to LINE_ARROWS arrows; a chunk's last ones repeated
## where it has fewer). Each with its outline (_line_chunks). Returns n: the chunks; in: a vertex's
## point (l, n.y, n.z) and 1 for an arrow's, 0 for the line's (ZoneSections' LINES works out where it
## is in the view); data: three texels a vertex for the vertex shader (body.gdshaderinc, ARROWS):
## (its colour, 1 for an arrow's), (how far inside the coloured part), (how far inside its line's).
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


## Along the field by arc length. r cos a is non-increasing: its derivative
## has the sign of -(r' f' cos² a + f/r sin² a). Stop at the floor or at
## a zero of the field. The latter are at l = sin a = 0: a step no longer
## than the distance to them in the cylinder metric, with all its stages
## inside it (third-order Runge-Kutta), reaches one without stepping past it.
static func _field_line(sp: WormholeSpace, side: float, y: float) -> Array:
	var top := sp.Rout + LINE_TOP
	if top + sp.lift <= 0.0:
		return []
	var p := Vector2(side * (Vector2(y, top).length() - sp.Rout + sp.L), atan2(y, top))
	var pts := [[p.x, p.y, _force(sp, p).length()]]
	while true:
		var ds := minf(LINE_DS, Vector2(p.x, sp.rho0 * sin(p.y)).length())
		if ds == 0.0:
			break
		var k1 := _field_dir(sp, p)
		var k2 := _field_dir(sp, p + 0.5 * ds * k1)
		var k3 := _field_dir(sp, p + 0.75 * ds * k2)
		var q := p + ds * ((2.0 * k1 + 3.0 * k2 + 4.0 * k3) / 9.0)
		var hit := sp.r(q.x) * cos(q.y) + sp.lift <= 0.0
		if hit:
			var a := 0.0
			var z := 1.0
			for _it in 16:
				var m := 0.5 * (a + z)
				var v := p.lerp(q, m)
				if sp.r(v.x) * cos(v.y) + sp.lift > 0.0:
					a = m
				else:
					z = m
			q = p.lerp(q, a)
		pts.append([q.x, q.y, _force(sp, q).length()])
		if hit:
			break
		p = q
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
		while len > 0.0 and next <= s + len:
			var f := (next - s) / len
			var at := Vector2(lerpf(a[0], b[0], f), lerpf(a[1], b[1], f))
			var t := d / len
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
				_line_vertex(out, v[0], v[2], false, Color(across.x, across.y, 1.0), across)
		for a in LINE_ARROWS:
			var has_arrow: bool = first < arrows.size() and arrows[first][0] == ch
			for k in 3:
				if has_arrow:
					var v: Array = arrows[first][1][k]
					var x: float = v[3]
					_line_vertex(out, v[0], v[1], true, v[2], Vector2(LINE_WIDTH - x, LINE_WIDTH + x))
				else:
					var x: float = last[1]
					_line_vertex(out, last[0], last[2], false, Color(-1.0, -1.0, -1.0), Vector2(LINE_WIDTH - x, LINE_WIDTH + x))
			if has_arrow:
				first += 1
		out.n += 1


## A vertex of the field lines' chunks at (l, beta) of the surface n.x = 0 (line_chunks).
static func _line_vertex(out: Dictionary, q: Vector2, c: Color, arrow: bool, inner: Color, line: Vector2) -> void:
	var a := 1.0 if arrow else 0.0
	out.in.append_array([q.x, sin(q.y), cos(q.y), a])
	out.data.append_array([c.r, c.g, c.b, a, inner.r, inner.g, inner.b, 0.0, line.x, line.y, 0.0, 0.0])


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
