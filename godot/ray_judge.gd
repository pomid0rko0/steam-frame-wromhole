class_name RayJudge
extends CompositorEffect
## Not in the game: what is true of a picture, for PixelWatch to judge its pixels by. On the headset's camera it writes down where the
## eyes are, which way each pixel looks and which bodies there are; shaders/ray_judge.gdshaderinc then follows a pixel's ray and
## says how far off it a body is.
##
## None of it comes from what it judges. The bodies and the head are told by who placed them (expect), the eyes are Godot's own view of the
## frame, carried from the head along geodesics on the CPU, and the throat is WormholeSpace's. So it does not matter how the game finds the bodies:
## by meshes, as when the shapes of issue #77 flew over the view, or by a ray a pixel, one of which may hit what is not there. Only this it is told of that:
## a body all out of the curved zone may come from foveation's texels, and its edge is blurred there.
##
## Every body has to have a colour of one channel alone, which nothing else in the scene has (BenchPixels): all the light on a body
## scales its colour (look.gdshaderinc, look_body), so such a pixel shows a body, and any other shows none.

const ROWS := 2 + 6 + 6 + 2 + 1 + 1 + 6 * Renderer.BODY_SLOTS    # Truth's vec4s (ray_judge.gdshaderinc)
const EYES := 0.002             # m: the eyes Godot draws with, one from the other, may be so far off the headset's

var truth: RID                  # the buffer
var count := 0                  # bodies told of
var apart := 0.0                # m: how far off they are

var _main: Main
var _camera: Camera3D
var _rd: RenderingDevice
var _head := []                 # what expect was told: the head's pose, its place in the room
var _head_at := Vector3.ZERO
var _apart := Vector3.ZERO      # from the left eye to the right, in the room, by the headset
var _bodies: Array = []         # [centre, its l, a cube's axes there or [], radius or half size]
var _open := false              # nothing in the zone is there to hide its bodies


## Each frame from now on.
func watch(main: Main) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_main = main
	_camera = main.camera
	_camera.compositor.compositor_effects += [self]


func stop() -> void:
	if _camera == null:
		return
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)
	_camera = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and truth.is_valid():
		_rd.free_rid(truth)


## What the next frame shows, by whoever places it: the head's pose (l, n, axes) and its place in the room, and the bodies as Bench.extras gives them.
func expect(head: Array, head_at: Vector3, bodies: Dictionary) -> void:
	var sp: WormholeSpace = _main.space
	var xr: XRInterface = _main.xr
	_head = head
	_head_at = head_at
	_apart = xr.get_transform_for_view(1, Transform3D.IDENTITY).origin - xr.get_transform_for_view(0, Transform3D.IDENTITY).origin
	_bodies.clear()
	for b: Array in bodies.balls:
		_bodies.append([b[0], sp.point_of(b[0])[0], [], b[1].w])
	for c: Array in bodies.cubes:
		var at := sp.point_of(c[0])
		var N := sp.normal4(at[0], at[1])
		_bodies.append([c[0], at[0], [c[1], c[2], _cross4(c[1], c[2], N), N], c[3].w])
	count = _bodies.size()
	# light that leaves the zone never comes back: to an eye in it nothing out in a flat universe is before a body all in it,
	# nor is the floor where it is not in the zone. The field lines are in it
	_open = not sp.floor_in_zone() and _main.renderer.gravity_view < 2


func foveation() -> Foveation:
	return _main.foveation


## The vector of R^4 across all three, as long as the box they span is big.
static func _cross4(a: Vector4, b: Vector4, c: Vector4) -> Vector4:
	var minor := func(i: int, j: int, k: int) -> float:
		return a[i] * (b[j] * c[k] - b[k] * c[j]) - a[j] * (b[i] * c[k] - b[k] * c[i]) + a[k] * (b[i] * c[j] - b[j] * c[i])
	return Vector4(minor.call(1, 2, 3), -minor.call(0, 2, 3), minor.call(0, 1, 3), -minor.call(0, 1, 2))


func _render_callback(_type: int, render: RenderData) -> void:
	if _head.is_empty():
		return
	if not truth.is_valid():
		_rd = RenderingServer.get_rendering_device()
		truth = _rd.storage_buffer_create(16 * ROWS)
	var data := render.get_render_scene_data()
	var cam := data.get_cam_transform()
	var sp: WormholeSpace = _main.space
	var eyes := PackedVector4Array()
	var axes := PackedVector4Array()
	var rays := PackedVector4Array()
	for v in 2:
		var d := cam * data.get_view_eye_offset(v) - _head_at
		var way := WormholeSpace.combine(_head[2], d)
		var at := sp.geodesic(_head[0], _head[1], way.normalized(), way.length(), _head[2])
		eyes.append(Vector4(at[0], at[1].x, at[1].y, at[1].z))
		for c: Vector3 in [cam.basis.x, cam.basis.y, cam.basis.z]:
			axes.append(WormholeSpace.combine(at[2], c))
		# the ray that p takes to w = 1 (view.gdshaderinc, geo_view_rays)
		var p := data.get_view_projection(v)
		var back := Basis(Vector3(p.x.x, p.x.y, p.x.w), Vector3(p.y.x, p.y.y, p.y.w), Vector3(p.z.x, p.z.y, p.z.w)).inverse()
		for c: Vector3 in [back.x, back.y, back.z]:
			rays.append(Vector4(c.x, c.y, c.z, 0.0))
	var fovea := _main.foveation.fovea.duplicate()
	fovea.resize(8)
	var out := PackedVector4Array(eyes)
	out.append_array(axes)
	out.append_array(rays)
	for v in 2:
		out.append(Vector4(fovea[4 * v], fovea[4 * v + 1], fovea[4 * v + 2], fovea[4 * v + 3]))
	out.append(Vector4(sp.rho0, sp.fillet, sp.Lc, sp.th0))
	out.append(Vector4(count, 0.0, 0.0, 0.0))
	for b: Array in _bodies:
		var C: Vector4 = b[0]
		var cube := not (b[2] as Array).is_empty()
		var reach: float = b[3] * (sqrt(3.0) if cube else 1.0)
		out.append(C)
		for k in 4:
			out.append(b[2][k] if cube else Vector4.ZERO)
		var seen := 0
		for v in 2:
			var from := sp.embed(eyes[v].x, Vector3(eyes[v].y, eyes[v].z, eyes[v].w))
			seen |= int(_open and absf(eyes[v].x) < sp.L and absf(b[1]) + reach < sp.L and from.distance_to(C) > reach + 0.1) << v
		# (its nearest point out there; of a cube, whose corners reach on, at the least. A hair less: the game may count it the other way)
		out.append(Vector4(b[3], float(cube), seen, float(absf(b[1]) - b[3] > sp.L - 1e-3)))
	out.resize(ROWS)
	_rd.buffer_update(truth, 0, 16 * ROWS, out.to_byte_array())
	apart = (cam.basis * (data.get_view_eye_offset(1) - data.get_view_eye_offset(0)) - _apart).length()
