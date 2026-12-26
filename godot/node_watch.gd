class_name NodeWatch
extends CompositorEffect
## Are the nodes ZoneSections has just made on their bodies, on this GPU? Every node of every body in the
## zone, each frame, both eyes: a number, and no farther from the body's centre than the body reaches.
##
## A node thrown off its cube draws a huge sharp shape across the view for a frame, darker than the sky behind it.
## That was issue #77: a section's steps that did not settle, where the eye's line to the throat's centre
## passes by a cube's corner or edge. Its colour is the cube's, so PixelWatch can't tell it from a cube,
## and how often it happens differs from GPU to GPU.

const CUBE_REACH := 1.15        # of its half diagonal: the space's curve takes a corner 1.04 of it away
const BALL_REACH := 1.05        # of its radius
const SHADER := """
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
%s
layout(set = 0, binding = 0) uniform sampler2D g_tab;   // geo.gdshaderinc names it; not read here
// ZoneSections' Params, as far as this reads them, and its Bodies and nodes (zone_sections.gdshaderinc)
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 prof, prof2, tabx, head_nl, head_p, head_fr[3], floor_;
	mat4 inv_view;
	vec4 eye_off[2];
} zp;
layout(set = 0, binding = 2, std140) uniform Bodies { vec4 body[4 * BODY_SLOTS]; } zb;
layout(set = 0, binding = 3, rgba32f) uniform restrict readonly image2DArray nodes;
layout(set = 0, binding = 4, std430) buffer Out { uint id, seen, nan, off, worst; } o;
layout(push_constant, std430) uniform Push { ivec4 grid; ivec2 counts; int id; float share; } p;   // grid: columns, a slot's rows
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
	int slot = at.y / p.grid.y;
	if (at.x > p.grid.x || slot >= p.counts.x + p.counts.y) return;
	atomicAdd(o.seen, 1u);
	vec4 a = imageLoad(nodes, ivec3(2 * at.x, at.y, at.z)), b = imageLoad(nodes, ivec3(2 * at.x + 1, at.y, at.z));
	if (b.z > 0.5) return;      // no part of the surface: not drawn
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(zp.inv_view, zp.eye_off[at.z].xyz, el, en, ex, ey, ez);
	vec4 P = zone_point(a.x, clamp(a.y, 0.0, GEO_PI), en, vec3(a.zw, b.x));     // as the vertex shader takes it
	bool cube = slot >= p.counts.x;
	float d = distance(P, zb.body[4 * slot]) / (zb.body[4 * slot + 3].x * (cube ? sqrt(3.0) * %f : %f) * p.share);
	if (b.y > 0.5 || !geo_finite(a.x + a.y + d)) {
		atomicAdd(o.nan, 1u);
		return;
	}
	atomicMax(o.worst, floatBitsToUint(d));
	if (d > 1.0) atomicAdd(o.off, 1u);
}
"""

var id := 0                     # the frame's, by whoever drives the scene
var share := 1.0                # of the reach allowed: under 1 good nodes are off, to see that they are counted
var report: Callable            # (id, bodies by eye (-1: not all their nodes were read), nodes not numbers, off, the
                                # farthest of its body's reach), on the main thread

var _camera: Camera3D
var _sections: ZoneSections
var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _sampler: RID
var _out: RID


## Each frame from now on, right after ZoneSections.
func watch(camera: Camera3D, sections: ZoneSections) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_camera = camera
	_sections = sections
	var effects := camera.compositor.compositor_effects
	effects.insert(effects.find(sections) + 1, self)
	camera.compositor.compositor_effects = effects


func stop() -> void:
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r: RID in [_shader, _sampler, _out]:
			if r.is_valid():
				_rd.free_rid(r)


func _build() -> bool:
	_rd = RenderingServer.get_rendering_device()
	var text := func(name: String) -> String: return (load("res://shaders/%s.gdshaderinc" % name) as ShaderInclude).code
	var src := RDShaderSource.new()
	src.source_compute = SHADER % [text.call("layout"), text.call("geo"), text.call("zone"), CUBE_REACH, BALL_REACH]
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		push_error("node watch: " + spirv.compile_error_compute)
		enabled = false
		return false
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipe = _rd.compute_pipeline_create(_shader)
	_sampler = _rd.sampler_create(RDSamplerState.new())
	_out = _rd.storage_buffer_create(20)
	return true


func _render_callback(_type: int, _data: RenderData) -> void:
	var counts := _sections._counts
	if counts == Vector2i.ZERO:
		report.call_deferred(id, 0, 0, 0, 0.0)
		return
	if not _shader.is_valid() and not _build():
		return
	var columns := int(_sections._grid.x)
	var rows := int(_sections._grid.w)
	_rd.buffer_update(_out, 0, 20, PackedInt32Array([id, 0, 0, 0, 0]).to_byte_array())
	var us: Array[RDUniform] = []
	for r: Array in [[RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, _sampler, _sections._tab],
			[RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, _sections._ubo], [RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, _sections._bodies],
			[RenderingDevice.UNIFORM_TYPE_IMAGE, _sections._tex], [RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, _out]]:
		var u := RDUniform.new()
		u.uniform_type = r[0]
		u.binding = us.size()
		for x: RID in r.slice(1):
			u.add_id(x)
		us.append(u)
	var push := PackedInt32Array([columns, rows, 0, 0, counts.x, counts.y, id, 0]).to_byte_array()
	push.encode_float(28, share)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shader, 0, us), 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, ceili((columns + 1) / 8.0), ceili((counts.x + counts.y) * rows / 8.0), 2)
	_rd.compute_list_end()
	_rd.buffer_get_data_async(_out, _read.bind(2 * (counts.x + counts.y), (columns + 1) * rows))


func _read(bytes: PackedByteArray, bodies: int, each: int) -> void:
	var n := bytes.to_int32_array()
	report.call_deferred(n[0], bodies if n[1] == bodies * each else -1, n[2], n[3], bytes.decode_float(16))
