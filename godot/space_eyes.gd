class_name SpaceEyes
extends CompositorEffect
## Where each eye is in the space, once a frame, for everything that draws: the materials read tex
## (geo_uniforms.gdshaderinc's geo_eye), Foveation and FieldLines take rows with their parameters.
##
## The last digit of an eye's l decides whether it is out of the curved zone, and with that who draws the
## bodies out in the flat universes: their meshes for an eye out there, the floor's pass for one in the zone.
## A second place that worked the eye out would round it otherwise. On the zone's edge each could then leave
## those bodies to the other, and that eye would lose them all for a frame (tests/eye_edge_test.gd).
##
## Only as Godot draws is the camera known: the headset's pose is read again after the scripts have run. So
## this is the first of the camera's compositor effects. Godot draws on the main thread here (project.godot
## sets no thread model), so the space is not changing meanwhile.

const TEXELS := 5       # an eye's: (l, n), the camera's right, up and back carried there (R^4 tangent vectors), (r, the root of u, r - rho0)

var tex := Texture2DRD.new()        # a row an eye
var rows := PackedFloat32Array()    # the same numbers

var _rd: RenderingDevice
var _tex: RID
var _space: WormholeSpace
var _head := []                     # l, n, the play space's axes there [right, up, back], its place in the room


func _init(space: WormholeSpace) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_space = space
	rows.resize(2 * 4 * TEXELS)
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var f := RDTextureFormat.new()
	f.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	f.width = TEXELS
	f.height = 2
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_tex = _rd.texture_create(f, RDTextureView.new())
	tex.texture_rd_rid = _tex


## Each frame: the head in the space and in the room (Renderer.set_head).
func set_head(l: float, n: Vector3, axes: Array, at: Vector3) -> void:
	_head = [l, n, axes, at]


## Its point of R^4 (before the first frame, the throat's middle).
func head() -> Vector4:
	return _space.embed(_head[0], _head[1]) if not _head.is_empty() else _space.embed(0.0, Vector3.RIGHT)


## The row of the eye at off in the space of the camera cam, for that head: the head moved by the way between
## them in the room, as everything here moves (WormholeSpace.geodesic).
static func row(sp: WormholeSpace, head: Array, cam: Transform3D, off: Vector3) -> PackedFloat32Array:
	var way := WormholeSpace.combine(head[2], cam * off - (head[3] as Vector3))
	var at := sp.geodesic(head[0], head[1], way.normalized(), way.length(), head[2])
	var n: Vector3 = at[1]
	var out := PackedFloat32Array([at[0], n.x, n.y, n.z])
	for axis: Vector3 in [cam.basis.x, cam.basis.y, cam.basis.z]:
		var a := WormholeSpace.combine(at[2], axis)
		out.append_array([a.x, a.y, a.z, a.w])
	# r there, by the l and L the shaders have (g_prof.w), both rounded: an eye they take for out has r >= Rout
	var al := absf(out[0])
	var L := Vector2(sp.L, 0.0).x
	var s := sin(0.5 * sp._theta(al))
	var dr := al - L + sp.fillet if al >= L else 2.0 * sp.fillet * s * s
	out.append_array([sp.rho0 + dr, s, dr, 0.0])
	return out


func _render_callback(_type: int, render_data: RenderData) -> void:
	if _head.is_empty():
		return
	var data := render_data.get_render_scene_data()
	var cam := data.get_cam_transform()
	rows.clear()
	for v in 2:
		rows.append_array(row(_space, _head, cam, data.get_view_eye_offset(mini(v, data.get_view_count() - 1))))
	_rd.texture_update(_tex, 0, rows.to_byte_array())


## What this made on the GPU, as the app exits (Foveation.release).
func release() -> void:
	enabled = false
	tex.texture_rd_rid = RID()
	RenderingServer.call_on_render_thread(func() -> void:
		if _tex.is_valid():
			_rd.free_rid(_tex)
			_tex = RID())
