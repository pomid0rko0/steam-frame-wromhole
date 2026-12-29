class_name FalseRay
extends CompositorEffect
## Not in the game: one ray that hits what is not there. Puts a body's colour into one texel of foveation's texture, after the passes that
## work it out and before the picture is made of it: what is left of a ray that took a miss for a hit. BenchPixels makes sure by it that
## PixelWatch finds such a one on this GPU.

const SHADER := """
#version 450
layout(local_size_x = 1) in;
layout(set = 0, binding = 0, rgba16f) uniform image2DArray tex;
layout(set = 0, binding = 1) uniform sampler2D warp;
layout(push_constant, std430) uniform Push { vec4 colour; vec2 at; int eye, pad; } p;     // linear, the way to it; the pixel
void main() {
	// (fov_sample.gdshaderinc, fov_place)
	vec4 w0 = texelFetch(warp, ivec2(0, p.eye), 0), w1 = texelFetch(warp, ivec2(1, p.eye), 0);
	vec2 q = p.at - w0.xy;
	float r = length(q), k = r > w1.x ? (w1.x + asinh(w1.y * (r - w1.x)) / w1.y) / r : 1.0;
	imageStore(tex, ivec3(ivec2(w0.zw + k * q), p.eye), p.colour);
}
"""
const COLOUR := Vector4(0.0, 0.0, 0.5, 5.0)

var eye := -1                   # -1: none
var at := Vector2.ZERO          # pixels

var _camera: Camera3D
var _foveation: Foveation
var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _sampler: RID


func watch(camera: Camera3D, foveation: Foveation) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_camera = camera
	_foveation = foveation
	camera.compositor.compositor_effects += [self]


func stop() -> void:
	if _camera == null:
		return
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)
	_camera = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r: RID in [_shader, _sampler]:
			if r.is_valid():
				_rd.free_rid(r)


func _render_callback(_type: int, _render: RenderData) -> void:
	if eye < 0:
		return
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
		var src := RDShaderSource.new()
		src.source_compute = SHADER
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("false ray: " + spirv.compile_error_compute)
			return
		_shader = _rd.shader_create_from_spirv(spirv)
		_pipe = _rd.compute_pipeline_create(_shader)
		_sampler = _rd.sampler_create(RDSamplerState.new())
	if not _pipe.is_valid():
		return
	var tex := RDUniform.new()
	tex.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	tex.add_id(_foveation._tex)
	var warp := RDUniform.new()
	warp.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	warp.binding = 1
	warp.add_id(_sampler)
	warp.add_id(_foveation._warp)
	var push := PackedVector4Array([COLOUR, Vector4(at.x, at.y, 0.0, 0.0)]).to_byte_array()
	push.encode_s32(24, eye)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shader, 0, [tex, warp]), 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, 1, 1, 1)
	_rd.compute_list_end()
