class_name Renderer
extends Node3D
## See docs/geometry.md, «Как рисуется кадр» for the rendering method.
## A ray can meet the floor on its way into the zone, in the zone or past it, so the floor's
## quad and the meshes compare depths, each the length of the light's path from the eye.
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
const DIRECT_MARGIN := 0.2      # m: an eye's l off the head's, at most (with room to spare)
const BEAM_IMAGES := 6          # images drawn of the beams
const SCENE_SHADER := preload("res://shaders/scene.gdshader")
const BEAM_SHADER := preload("res://shaders/beam.gdshader")
const GRAVITY_VIEWS := ["off", "floor", "floor and field lines"]
# the meshes: a ball's (the unit sphere; check_scene.gd's balls take the same), a cube's faces in
# CUBE_STEPS x CUBE_STEPS squares, the scene's spheres by size
const BALL_SEGMENTS := 48
const BALL_RINGS := 24
const CUBE_STEPS := 8
const BEAM_POINTS := 48         # a beam's points at most (body.gdshaderinc's BEAM_POINTS)
const BEAM_SIDES := 6           # a beam's tube: its sides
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
var floor_mat := ShaderMaterial.new()   # the quad's: the texture foveation works out
var ball_mat := ShaderMaterial.new()
var cube_mat := ShaderMaterial.new()
var scene_mats: Array[ShaderMaterial] = []
var beam_mats: Array[ShaderMaterial] = [ShaderMaterial.new(), ShaderMaterial.new()]   # each hand's
var balls: MultiMeshInstance3D          # out in a flat universe: seen straight and through the lens
var cubes: MultiMeshInstance3D
var statics: Array[MeshInstance3D] = []
var beams: Array[MultiMeshInstance3D] = []
var floor_quad: MeshInstance3D
var foveation := Foveation.new()   # the floor, the sky, the lens and the bodies in the zone (on the camera's compositor: Main)
var field_lines := FieldLines.new()   # the gravity view's lines over them (there too)
var gravity_view := 0           # 0 off, 1 the floor coloured by gravity, 2 also arrows of its field
var toy_count := 0              # balls and cubes drawn (set_objects)
var head := Vector4.ZERO         # the last frame's place of the head (R^4)
var zone_count := Vector2i.ZERO  # of them in the curved zone (or reaching into it): balls, cubes
var ball_col := PackedVector4Array()   # the balls' (colour, radius) as set_objects got them
var bodies: Array = []          # what set_objects drew: [kind ("ball", "cube"), centre (R^4), radius or half size]
var lens_static := PackedVector4Array()   # the scene's static objects in the lens list, A's then B's
var lens_static_n := Vector2.ZERO


func _init(p_space: WormholeSpace, p_scene: Dictionary) -> void:
	space = p_space
	scene = p_scene
	_lens_statics()


func _setup_materials() -> void:
	floor_mat.shader = FLOOR_SHADER
	floor_mat.render_priority = FLOOR_PRIORITY
	floor_mat.set_shader_parameter("view_far", Main.FAR)
	foveation.sample_mat = floor_mat
	foveation.xr = xr
	field_lines.fov = foveation
	ball_mat.shader = BALL_SHADER
	cube_mat.shader = CUBE_SHADER
	for m in beam_mats:
		m.shader = BEAM_SHADER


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
	floor_quad.material_override = floor_mat
	floor_quad.extra_cull_margin = 16384.0
	floor_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(floor_quad)
	balls = _multimesh(_ball_mesh(), ball_mat, BODY_SLOTS)
	cubes = _multimesh(_cube_mesh(), cube_mat, BODY_SLOTS)
	for mm in [balls, cubes]:
		play.add_child(mm)
	_upload_lens(PackedVector4Array(), PackedVector4Array())
	for k in 2:
		var mi := _body(_scene_mesh(1.0 if k == 0 else -1.0), scene_mats[k])
		statics.append(mi)
		play.add_child(mi)
	var tube := _beam_mesh()
	for m in beam_mats:
		var b := _images(tube, m)
		# below the floor at the start, where nothing of it is seen, until a hand points
		var under := PackedVector4Array([Vector4(10.0, 0.0, -space.lift - 1.0, space.h), Vector4(11.0, 0.0, -space.lift - 1.0, space.h)])
		m.set_shader_parameter("beam_p", under)
		m.set_shader_parameter("beam_r", PackedFloat32Array([0.01, 0.01]))
		m.set_shader_parameter("beam_n", 2)
		beams.append(b)
		play.add_child(b)


## Warm up the beams at startup. Compiling a pipeline at first use can
## stall a frame and leave SteamVR running at half rate.
func _process(_delta: float) -> void:
	if _warm > 0:
		_warm -= 1
		if _warm == 0:
			for k in beams.size():
				beams[k].visible = _beam_on[k]


var _warm := 3                  # frames left drawing the beams (_process)
var _beam_on: Array[bool] = [false, false]


## Every material that reads geo_uniforms.gdshaderinc.
func materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = [ball_mat, cube_mat]
	out.append_array(beam_mats)
	out.append_array(scene_mats)
	return out


## The throat's shape and height in the shaders, and gravity there: each time they change.
func upload_space() -> void:
	# gravity on a fillet for the gravity view's floor in the zone (look.gdshaderinc, look_grav_at)
	var gt := space.gravity_table()
	var img := Image.create_from_data(gt.size() / 2, 1, false, Image.FORMAT_RGF, gt.to_byte_array())
	if _grav_tex == null:
		_grav_tex = ImageTexture.create_from_image(img)
	else:
		_grav_tex.update(img)
	var g := Vector2(space.grav_log, space.grav_k)
	for m in materials():
		_space_params(m)
	var u0 := sin(0.5 * space.th0) * sin(0.5 * space.th0)
	var prof := Vector4(space.rho0, space.fillet, space.Lc, space.L)
	var prof2 := Vector4(space.Rout, u0, space.r(0.0), space.th0)
	foveation.set_space(prof, prof2, _tabx(),
			Vector4(space.lift, space.grav_beta, g.x, g.y), _grav_tex)
	field_lines.set_space(space)


## The throat's shape or height changed.
func space_changed() -> void:
	upload_space()
	_lens_statics()
	_upload_lens(_lens_toys[0], _lens_toys[1])


var _grav_tex: ImageTexture


## The sweep table's axes (geo_G_column): how sigma scales on either side of r_min.
func _tabx() -> Vector4:
	return Vector4(2.0 * space.fillet / space.r(0.0), 1.0 / (0.5 - sin(0.5 * space.th0) ** 2), 0.0, 0.0)


func _space_params(m: ShaderMaterial) -> void:
	var u0 := sin(0.5 * space.th0) * sin(0.5 * space.th0)
	m.set_shader_parameter("g_prof", Vector4(space.rho0, space.fillet, space.Lc, space.L))
	m.set_shader_parameter("g_prof2", Vector4(space.Rout, u0, space.rho0 + 2.0 * space.fillet * u0, space.th0))
	m.set_shader_parameter("g_tabx", _tabx())
	m.set_shader_parameter("g_tab", foveation.tab_tex)
	m.set_shader_parameter("g_lift", space.lift)
	m.set_shader_parameter("g_beta", space.grav_beta)


## Each frame: the head in the curved space (l, n), its frame [right, up, back] there (the play
## space's axes) and its place in the room; the shaders put each view's eye there.
func set_head(l: float, n: Vector3, hf: Array, head_pos: Vector3) -> void:
	head = space.embed(l, n)
	var f := PackedVector4Array(hf)
	for m in materials():
		var k := beam_mats.find(m)
		if k >= 0 and not beams[k].visible:
			continue                    # a beam not drawn: set_beam's frame sets it before this
		m.set_shader_parameter("head_l", l)
		m.set_shader_parameter("head_n", n)
		m.set_shader_parameter("head_f", f)
		m.set_shader_parameter("head_pos", head_pos)
	foveation.set_head(l, n, f, head_pos)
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
## as a body out in a flat universe (seen straight, and in the lens list) or, reaching into the
## curved zone, as one in it (out_of_zone; foveation.gdshaderinc's ZONE_BODIES).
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
	var in_zone := []                           # [how far from the head, the body's rows]
	for i in n:
		var C := pos[i]
		var c := _linear(col[i])
		if not out_of_zone(C, col[i].w):
			var e := _tangent_pair(C)
			in_zone.append([C.distance_squared_to(head), PackedVector4Array([C, e[0], e[1], Vector4(col[i].w, c.r, c.g, c.b)])])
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
		if not out_of_zone(C, half * sqrt(3.0)):
			in_zone.append([C.distance_squared_to(head), PackedVector4Array([C, E1, E2, Vector4(-half, c.r, c.g, c.b)])])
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
	# the nearest first: a ray that meets one need not look behind it (zone_rays.gdshaderinc, zone_meet)
	in_zone.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var zone_rows := PackedVector4Array()
	for z: Array in in_zone:
		zone_rows.append_array(z[1])
	zone_rows.resize(4 * BODY_SLOTS)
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


## A body round C (a point of R^4) reaching reach (chord) stays out of the curved zone's ball, in a
## flat universe (its w single precision: on a long throat that is worlds apart by many metres).
func out_of_zone(C: Vector4, reach: float) -> bool:
	return absf(absf(C.w) - space.h) < 1e-6 + 1.2e-7 * space.h and Vector3(C.x, C.y, C.z).length() >= space.Rout + reach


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


## Hand i's beam (0 left, 1 right): a tube round the line through points of R^4 (pts, at most
## BEAM_POINTS: the rest are left out), radii[k] in radius at pts[k], in colour col (sRGB); fewer
## than two points: none.
func set_beam(i: int, pts: PackedVector4Array, radii: PackedFloat32Array, col: Color) -> void:
	var n := mini(pts.size(), BEAM_POINTS)
	_beam_on[i] = n >= 2
	if _warm == 0:
		beams[i].visible = n >= 2
	if n < 2:
		return
	var m := beam_mats[i]
	m.set_shader_parameter("beam_p", pts.slice(0, n))
	m.set_shader_parameter("beam_r", radii.slice(0, n))
	m.set_shader_parameter("beam_n", n)
	m.set_shader_parameter("beam_col", col)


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
	foveation.gravity = gravity_view > 0
	field_lines.enabled = gravity_view == 2
	print("gravity view: ", GRAVITY_VIEWS[gravity_view])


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


## A mesh drawn once per image (BEAM_IMAGES instances; its shader puts them).
static func _images(mesh: Mesh, mat: ShaderMaterial) -> MultiMeshInstance3D:
	var mi := _multimesh(mesh, mat, BEAM_IMAGES)
	for j in BEAM_IMAGES:
		mi.multimesh.set_instance_transform(j, Transform3D.IDENTITY)
	mi.multimesh.visible_instance_count = BEAM_IMAGES
	return mi


static func _body(mesh: Mesh, mat: ShaderMaterial) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.extra_cull_margin = 16384.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## A beam's tube (body.gdshaderinc, BEAM): a ring of BEAM_SIDES a point, BEAM_POINTS points; each
## vertex (the point, the angle round it, 0).
static func _beam_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	for i in BEAM_POINTS:
		for j in BEAM_SIDES:
			v.append(Vector3(i, TAU * j / BEAM_SIDES, 0.0))
	var idx := PackedInt32Array()
	for i in BEAM_POINTS - 1:
		for j in BEAM_SIDES:
			var a := i * BEAM_SIDES + j
			var b := i * BEAM_SIDES + (j + 1) % BEAM_SIDES
			idx.append_array([a, b, a + BEAM_SIDES, b, b + BEAM_SIDES, a + BEAM_SIDES])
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
