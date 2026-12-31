class_name FalseRay
extends CompositorEffect
## Not in the game: one ray that hits what is not there, that is, a body's colour from one that took a miss for a hit. BenchPixels makes sure by it that
## PixelWatch finds such a one on this GPU. The picture has two kinds of them:
##   TEXEL: one of foveation's texels, for the bodies out of the curved zone. Its colour is put into the texture after the passes that work it out
##     and before the picture is made of it.
##   PIXEL: one of the picture's own, for the bodies in the zone (zone_bodies.gdshaderinc). It is drawn there, over all else.

enum { TEXEL, PIXEL }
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
const PIXEL_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, fog_disabled, shadows_disabled;
uniform vec3 at;        // the pixel, the eye
uniform vec3 colour;
void vertex() {
	POSITION = int(VIEW_INDEX) == int(at.z) ? vec4(2.0 * (floor(at.xy) + 0.5 + VERTEX.xy) / VIEWPORT_SIZE - 1.0, 0.5, 1.0) : vec4(2.0, 2.0, 0.0, 1.0);
}
void fragment() { ALBEDO = colour; }
"""
const COLOUR := Vector4(0.0, 0.0, 0.5, 5.0)

var _kind := TEXEL
var _eye := -1                  # -1: none
var _at := Vector2.ZERO         # pixels
var _pixel: MeshInstance3D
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
	_pixel = MeshInstance3D.new()
	_pixel.mesh = QuadMesh.new()
	_pixel.custom_aabb = AABB(-1e4 * Vector3.ONE, 2e4 * Vector3.ONE)      # its shader puts it in the picture, wherever it is
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = PIXEL_SHADER
	mat.render_priority = 120
	mat.set_shader_parameter("colour", Vector3(COLOUR.x, COLOUR.y, COLOUR.z))
	_pixel.material_override = mat
	_pixel.visible = false
	camera.add_child(_pixel)


func stop() -> void:
	if _camera == null:
		return
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)
	_pixel.queue_free()
	_camera = null


## In the next picture and those after it, at a pixel of eye; none: none any more.
func put(kind: int, eye: int, at: Vector2) -> void:
	_kind = kind
	_eye = eye
	_at = at
	_pixel.visible = eye >= 0 and kind == PIXEL
	(_pixel.material_override as ShaderMaterial).set_shader_parameter("at", Vector3(at.x, at.y, eye))


func none() -> void:
	put(TEXEL, -1, Vector2.ZERO)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r: RID in [_shader, _sampler]:
			if r.is_valid():
				_rd.free_rid(r)


func _render_callback(_type: int, _render: RenderData) -> void:
	if _eye < 0 or _kind != TEXEL:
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
	var push := PackedVector4Array([COLOUR, Vector4(_at.x, _at.y, 0.0, 0.0)]).to_byte_array()
	push.encode_s32(24, _eye)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shader, 0, [tex, warp]), 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, 1, 1, 1)
	_rd.compute_list_end()
