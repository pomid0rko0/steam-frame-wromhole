class_name NodeLab
extends CompositorEffect
## Issue #77, this branch only: are the zone cubes' nodes on their cubes on this GPU? Each frame a head on the
## throat's axis and CUBES toy cubes, most with a corner, an edge or the centre within 0.01 rad of an eye's
## axis. Their nodes as today's passes make them, and as the build that flashed did (old77, 0a3a02d's shaders):
## computed only, never drawn. Counted by cube and eye: any node not a number, any farther from the
## centre than the cube reaches.

const CUBES := 14
const FRAMES := 4300
const FAR_BY := 1.15            # of the cube's half diagonal: the space's curve bends an edge out by less
const CHECK := """
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2D g_tab;
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 prof; vec4 prof2; vec4 tabx; vec4 head_nl; vec4 head_p; vec4 head_fr[3]; vec4 floor_; mat4 inv_view; vec4 eye_off[2];
} zp;
layout(set = 0, binding = 2, std140) uniform Bodies { vec4 body[4 * %d]; } zb;
layout(set = 0, binding = 3, rgba32f) uniform restrict readonly image2DArray img;
layout(set = 0, binding = 4, std430) buffer Out { uint bad[2 * %d]; uint off[2 * %d]; uint worst[2 * %d]; uint seen; } o;
#define g_prof zp.prof
#define g_prof2 zp.prof2
#define g_tabx zp.tabx
#define head_l zp.head_nl.w
#define head_n zp.head_nl.xyz
#define head_f zp.head_fr
#define head_pos zp.head_p.xyz
#define g_lift zp.floor_.x
%s
%s
void main() {
	ivec3 at = ivec3(gl_GlobalInvocationID);
	int slot = at.y / 62;
	if (at.x > 64 || slot >= %d) return;
	atomicAdd(o.seen, 1u);
	vec4 a = imageLoad(img, ivec3(2 * at.x, at.y, at.z)), b = imageLoad(img, ivec3(2 * at.x + 1, at.y, at.z));
	if (b.z > 0.5) return;                     // no part of the surface, dropped (today's)
	int k = 2 * slot + at.z;
	if (b.y > 0.5 || !geo_finite(a.x + a.y + a.z + a.w + b.x)) { atomicAdd(o.bad[k], 1u); return; }
	float el; vec3 en; vec4 ex, ey, ez;
	geo_eye(zp.inv_view, zp.eye_off[at.z].xyz, el, en, ex, ey, ez);
	float alpha = clamp(a.y, 0.0, GEO_PI);     // as the vertex shader takes it
	vec4 P = zone_point(a.x, alpha, en, vec3(a.zw, b.x));
	float d = distance(P, zb.body[4 * slot]) / (sqrt(3.0) * zb.body[4 * slot + 3].x);
	if (!geo_finite(d)) { atomicAdd(o.bad[k], 1u); return; }
	atomicMax(o.worst[k], floatBitsToUint(d));
	if (d > %f) atomicAdd(o.off[k], 1u);
}
"""

var main: Main
var frame := 0
var done := false
var totals := {"old": [0, 0, 0, 0.0], "new": [0, 0, 0, 0.0]}   # cube-eyes: seen, with a node no number, with one off, the farthest
var _rows := PackedByteArray()
var _rng := RandomNumberGenerator.new()
var _rd: RenderingDevice
var _s := {}
var _p := {}
var _bodies: RID
var _old_tex: RID
var _out := {}
var _sampler: RID
var _shown := 0


func start(m: Main) -> void:
	main = m
	_rng.seed = 77
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	var effects := main.camera.compositor.compositor_effects
	effects.insert(effects.find(main.renderer.zone_sections) + 1, self)
	main.camera.compositor.compositor_effects = effects


func stop() -> void:
	main.camera.compositor.compositor_effects = main.camera.compositor.compositor_effects.filter(func(e: CompositorEffect) -> bool: return e != self)
	for k: String in totals:
		var t: Array = totals[k]
		print("nodes: %s: %d cubes by eye, %d with a node not a number, %d with one off the cube, the farthest %.3f of its half diagonal" % [k, t[0], t[1], t[2], t[3]])


## The next pose and its cubes, for BenchPixels to draw.
func pose() -> Array:
	var sp := main.space
	var l := _rng.randf_range(-7.0, 7.0)
	main.place_on_axis(l, 0.0 if _rng.randf() < 0.5 else 180.0, _rng.randf_range(-12, 12), _rng.randf_range(-20, 20))
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var hf: Array = Viewer.tilt(hp[2], deg_to_rad(main.view_pitch), deg_to_rad(main.view_roll), main._head_forward_xz())
	var cubes := []
	var rows := PackedVector4Array()
	for i in CUBES:
		var eye := BenchPixels._from_head(sp, hp, hf, head.basis * Vector3(0.032 if i % 2 == 0 else -0.032, 0.0, 0.0))
		var half: float = [0.1, 0.15, 0.25, 0.3][_rng.randi() % 4]
		var way := _rng.randf_range(half * 1.8 + 0.1, 4.0)
		var gl: float = eye[0] + (way if _rng.randf() < 0.5 else -way)
		var R := Basis.from_euler(Vector3(_rng.randf_range(-3, 3), _rng.randf_range(-1.5, 1.5), _rng.randf_range(-3, 3)))
		var pt := Vector3([-1, 1][_rng.randi() % 2], [-1, 1][_rng.randi() % 2], [-1, 1][_rng.randi() % 2]) * half
		var kind := _rng.randi() % 4
		if kind == 1:
			pt.x = _rng.randf_range(-0.9, 0.9) * half
		elif kind == 2:
			pt = Vector3.ZERO
		var n0: Vector3 = eye[1]
		var e1 := BenchPixels._across(n0)
		var e2 := n0.cross(e1)
		var off := R * pt
		var spread := 0.01 if kind < 3 else 0.3      # and a quarter of them anywhere
		var err := Vector2(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1)) * spread * way
		var r := sp.r(gl)
		var nc := (n0 + (-off.y + err.x) / r * e1 + (-off.z + err.y) / r * e2).normalized()
		var axes: Array[Vector4] = []
		for c: Vector3 in [R.x, R.y]:
			var u := c.y * e1 + c.z * e2
			u -= u.dot(nc) * nc
			axes.append(sp.embed_vector(gl, nc, Vector4(c.x, u.x, u.y, u.z)).normalized())
		axes[1] = (axes[1] - axes[1].dot(axes[0]) * axes[0]).normalized()
		var C := sp.embed(gl, nc)
		if main.renderer.out_of_zone(C, half * sqrt(3.0)):
			C = sp.embed(signf(gl) * 3.0, nc)       # only the zone's have nodes: keep the slots dense
			axes = [sp.embed_vector(3.0, nc, Vector4(1, 0, 0, 0)).normalized(), sp.embed_vector(3.0, nc, Vector4(0.0, e1.x, e1.y, e1.z)).normalized()]
			axes[1] = (axes[1] - axes[1].dot(axes[0]) * axes[0]).normalized()
		cubes.append([C, axes[0], axes[1], BenchPixels._colour(Toys.CUBE_COLORS[i % 6], half)])
		rows.append_array([C, axes[0], axes[1], Vector4(half, 0, 0, 0)])
	rows.resize(80)
	_rows = rows.to_byte_array()
	frame += 1
	return cubes


func _text(path: String) -> String:
	return (load(path) as ShaderInclude).code


func _build() -> void:
	_rd = RenderingServer.get_rendering_device()
	var old := _text("res://old77/zone_sections.gdshaderinc").replace("#include_geo_and_zone",
			_text("res://old77/geo.gdshaderinc") + "\n" + _text("res://old77/zone.gdshaderinc"))
	# tables' sizes and other names only the engine's shaders need
	var geo := _text("res://shaders/layout.gdshaderinc") + "\n" + _text("res://shaders/geo.gdshaderinc")
	var sources := {"old": "#version 450\n#define CUBE\n" + old,
			"check": CHECK % [20, CUBES, CUBES, CUBES, geo, _text("res://shaders/zone.gdshaderinc"), CUBES, FAR_BY]}
	for k: String in sources:
		var src := RDShaderSource.new()
		src.source_compute = sources[k]
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("node lab, %s: %s" % [k, spirv.compile_error_compute])
			enabled = false
			done = true
			return
		_s[k] = _rd.shader_create_from_spirv(spirv)
		_p[k] = _rd.compute_pipeline_create(_s[k])
	_bodies = _rd.uniform_buffer_create(1280)
	var f := RDTextureFormat.new()
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	f.width = 130
	f.height = 20 * 62
	f.array_layers = 2
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_old_tex = _rd.texture_create(f, RDTextureView.new())
	_sampler = _rd.sampler_create(RDSamplerState.new())
	for k in ["old", "new"]:
		_out[k] = _rd.storage_buffer_create(4 * (6 * CUBES + 1))


func _uniforms(shader: String, img: RID, out: RID) -> RID:
	var zs := main.renderer.zone_sections
	var us: Array[RDUniform] = []
	for b in (5 if out.is_valid() else 4):
		var u := RDUniform.new()
		u.binding = b
		u.uniform_type = [RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,
				RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, RenderingDevice.UNIFORM_TYPE_IMAGE, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER][b]
		if b == 0:
			u.add_id(_sampler)
		u.add_id([zs._tab, zs._ubo, _bodies, img, out][b])
		us.append(u)
	return UniformSetCacheRD.get_cache(_s[shader], 0, us)


func _render_callback(_t: int, _d: RenderData) -> void:
	if _rows.is_empty() or done:
		return
	if _s.is_empty():
		_build()
		if done:
			return
	var zs := main.renderer.zone_sections
	if zs._counts != Vector2i(0, CUBES):
		return
	_rd.buffer_update(_bodies, 0, _rows.size(), _rows)
	var pc := PackedFloat32Array([64.0, 48.0, 12.0, 62.0]).to_byte_array()
	pc.append_array(PackedInt32Array([0, 0, 0, 0]).to_byte_array())
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _p.old)
	_rd.compute_list_bind_uniform_set(cl, _uniforms("old", _old_tex, RID()), 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(65 * 62 / 64.0), CUBES, 2)
	_rd.compute_list_end()
	var zero := PackedByteArray()
	zero.resize(4 * (6 * CUBES + 1))
	for k: String in _out:
		_rd.buffer_update(_out[k], 0, zero.size(), zero)
		cl = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _p.check)
		_rd.compute_list_bind_uniform_set(cl, _uniforms("check", _old_tex if k == "old" else zs._tex, _out[k]), 0)
		_rd.compute_list_dispatch(cl, 9, ceili(CUBES * 62 / 8.0), 2)
		_rd.compute_list_end()
		_rd.buffer_get_data_async(_out[k], _read.bind(k, frame))


func _read(bytes: PackedByteArray, k: String, at: int) -> void:
	_sum.call_deferred(bytes.to_int32_array(), bytes, k, at)


func _sum(n: PackedInt32Array, bytes: PackedByteArray, k: String, at: int) -> void:
	if n[6 * CUBES] != 65 * 62 * CUBES * 2:
		return
	var t: Array = totals[k]
	for i in 2 * CUBES:
		t[0] += 1
		var far := bytes.decode_float(4 * (4 * CUBES + i))
		t[1] += int(n[i] > 0)
		t[2] += int(n[2 * CUBES + i] > 0)
		t[3] = maxf(t[3], far)
		if (n[i] > 0 or n[2 * CUBES + i] > 0) and _shown < 60:
			_shown += 1
			print("nodes: %s, picture %d cube %d eye %d: %d not numbers, %d off, the farthest %.3f" % [k, at, i / 2, i % 2, n[i], n[2 * CUBES + i], far])
