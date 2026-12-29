class_name ZoneSpoil
extends CompositorEffect
## Spoils what ZoneSections has just made for the zone bodies' vertices, between its passes and the 3D
## one: numbers a GPU may get wrong for a frame (issue #77), put there on purpose. BenchPixels makes sure by it that
## VertexWatch sees them on this GPU, tests/zone_spoiled_test.gd that it sees every kind of damage that shows, and
## tests/zone_black_test.gd that none shows black.

const SHADER := """
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, %s) uniform %s img;
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; ivec4 where; ivec4 columns; } p;   // what: one in, frame, xy, zw; where: rows, layers
void main() {
	ivec3 at = ivec3(gl_GlobalInvocationID);
	uint h = uint(p.what.z == 3 ? at.x / 2 : at.x) * 73856093u ^ uint(at.y) * 19349663u ^ uint(at.z) * 83492791u ^ uint(p.what.y) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (at.x >= p.columns.x || at.y < p.where.x || at.y >= p.where.y || at.z < p.where.z || at.z >= p.where.w || h %% uint(p.what.x) != 0u) return;
	vec4 v = imageLoad(img, %s);
	if (p.what.z == 1) v.xy = p.value.xy;
	if (p.what.w == 1) v.zw = p.value.zw;
	%s
	imageStore(img, %s, v);
}
"""
# the left eye's texels taken from the right one's; a node of a column of the first half (two texels) taken from
# half the columns on: a good node of the same body, joined to the wrong ones
const FROM_ELSEWHERE := """
	if (p.what.z == 2) {
		if (at.z != 0) return;
		v = imageLoad(img, ivec3(at.xy, 1));
	} else if (p.what.z == 3) {
		int half_ = imageSize(img).x / 4 * 2;
		if (at.x >= half_) return;
		v = imageLoad(img, ivec3(at.x + half_, at.yz));
	}"""

const FROM := {"other eye": 2, "other column": 3}

## What is spoiled, each [the texture (ZoneSections' field), one texel in so many, what is put in its x and y, and in its
## z and w ("" keeps; in the first also one of FROM), and after that, if not all: whose:
## Vector4i(the bodies' slots from, to, the eyes from, to), of _cull then only their images, not their tails; or for
## _list how many of its last rows].
var kinds: Array = []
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
	kinds = []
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
	if kinds.is_empty() or _sections._counts == Vector2i.ZERO:
		return
	frames += 1
	for kind: Array in kinds:
		_spoil(kind)


func _spoil(kind: Array) -> void:
	var rd := RenderingServer.get_rendering_device()
	var tex: RID = _sections.get(kind[0])
	var f := rd.texture_get_format(tex)
	var key := [f.format, f.texture_type]
	if not _shaders.has(key):
		var flat := f.texture_type == RenderingDevice.TEXTURE_TYPE_2D
		var at := "at.xy" if flat else "at"
		var src := RDShaderSource.new()
		src.source_compute = SHADER % ["rgba16f" if f.format == RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT else "rgba32f",
				"image2D" if flat else "image2DArray", at, "" if flat else FROM_ELSEWHERE, at]
		_shaders[key] = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
		_pipes[key] = rd.compute_pipeline_create(_shaders[key])
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.add_id(tex)
	var value := func(s: String) -> float: return NAN if s == "nan" else (INF if s == "inf" else s.to_float())
	var a: float = value.call(kind[2])
	var b: float = value.call(kind[3])
	var where := [0, f.height, 0, f.array_layers]
	var columns := f.width
	if kind.size() > 4 and kind[4] is int:
		where[0] = f.height - kind[4]
	elif kind.size() > 4:
		var rows: int = {"_tex": int(_sections._grid.w), "_path": ZoneSections.PATH_N.x, "_cull": 1, "_ribbon": Renderer.ZONE_IMAGES}[kind[0]]
		where = [kind[4].x * rows, kind[4].y * rows, kind[4].z, kind[4].w]
		if kind[0] == "_cull":
			columns = Renderer.ZONE_IMAGES
	var push := PackedFloat32Array([a, a, b, b]).to_byte_array()
	push.append_array(PackedInt32Array([kind[1], frames, FROM.get(kind[2], int(kind[2] != "")), int(kind[3] != "")] + where + [columns, 0, 0, 0]).to_byte_array())
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipes[key])
	rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[key], 0, [u]), 0)
	rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, ceili(f.width / 8.0), ceili(f.height / 8.0), f.array_layers)
	rd.compute_list_end()
