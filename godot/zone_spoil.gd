class_name ZoneSpoil
extends CompositorEffect
## Spoils what ZoneSections has just made for the zone bodies' vertices, between its passes and the 3D
## one: numbers a GPU may get wrong for a frame (issue #77), put there on purpose. BenchPixels makes sure by it that
## VertexWatch sees them on this GPU, and tests/zone_spoiled_test.gd that every kind of damage
## that shows is seen.

const SHADER := """
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, %s) uniform %s img;
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; } p;   // what: one in, frame, xy, zw
void main() {
	ivec3 at = ivec3(gl_GlobalInvocationID);
	uint h = uint(at.x) * 73856093u ^ uint(at.y) * 19349663u ^ uint(at.z) * 83492791u ^ uint(p.what.y) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (h %% uint(p.what.x) != 0u) return;
	vec4 v = imageLoad(img, %s);
	if (p.what.z != 0) v.xy = p.value.xy;
	if (p.what.w != 0) v.zw = p.value.zw;
	imageStore(img, %s, v);
}
"""

## [the texture (ZoneSections' field), one texel in so many, what is put in its x and y, and in its z and w
## ("" keeps)]; empty: nothing is spoiled.
var kind: Array = []
var frames := 0                 # spoiled so far

var _camera: Camera3D
var _sections: ZoneSections
var _shaders := {}              # by the texture's format and type
var _pipes := {}


func watch(camera: Camera3D, sections: ZoneSections) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_camera = camera
	_sections = sections
	var effects := camera.compositor.compositor_effects
	effects.insert(effects.find(sections) + 1, self)
	camera.compositor.compositor_effects = effects


func stop() -> void:
	kind = []
	if _camera == null:
		return
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)
	_camera = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for r: RID in _shaders.values():
			RenderingServer.get_rendering_device().free_rid(r)


func _render_callback(_type: int, _data: RenderData) -> void:
	var what := kind
	if what.is_empty() or _sections._counts == Vector2i.ZERO:
		return
	var rd := RenderingServer.get_rendering_device()
	var tex: RID = _sections.get(what[0])
	var f := rd.texture_get_format(tex)
	var key := [f.format, f.texture_type]
	if not _shaders.has(key):
		var flat := f.texture_type == RenderingDevice.TEXTURE_TYPE_2D
		var at := "at.xy" if flat else "at"
		var src := RDShaderSource.new()
		src.source_compute = SHADER % ["rgba16f" if f.format == RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT else "rgba32f",
				"image2D" if flat else "image2DArray", at, at]
		_shaders[key] = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
		_pipes[key] = rd.compute_pipeline_create(_shaders[key])
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.add_id(tex)
	var value := func(s: String) -> float: return NAN if s == "nan" else (INF if s == "inf" else s.to_float())
	var a: float = value.call(what[2])
	var b: float = value.call(what[3])
	frames += 1
	var push := PackedFloat32Array([a, a, b, b]).to_byte_array()
	push.append_array(PackedInt32Array([what[1], frames, int(what[2] != ""), int(what[3] != "")]).to_byte_array())
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipes[key])
	rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[key], 0, [u]), 0)
	rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, ceili(f.width / 8.0), ceili(f.height / 8.0), f.array_layers)
	rd.compute_list_end()
