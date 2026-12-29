extends SceneTree
## Numbers a GPU gets wrong for a frame in what the compute passes hand on for the zone's bodies (issue #77), put there on
## purpose: a body they spoil may be missing, with what is behind it in its place, but no pixel of either eye's picture comes out
## black (a colour not a number, or below nought) or undrawn.
##   godot --path . --resolution 160x90 -s res://tests/zone_black_test.gd

const U := preload("res://tests/util.gd")
const Ways := preload("res://tests/zone_ways_test.gd")
const LIMIT := 240000           # ms
const TIMES := 6                # pictures of each kind from each head, other texels spoiled in each
const BLACK := 10               # of 255: the scene's darkest colours, a cube's edge in the shade, are far over it
const NOTHING := Color(1.0, 0.0, 1.0)
# what is spoiled: the texture or buffer (Foveation's field), one texel or vector in so many, in its so many last rows (0: in all; of a
# buffer the vectors before so many), what is put there in x and y, and in z and w (null keeps)
const KINDS := {"ways' places not numbers": ["_nears", 7, 0, NAN, null], "ways' lengths not numbers": ["_nears", 7, 0, null, NAN],
		"ways absurd": ["_nears", 7, 0, 1e30, null], "their lengths absurd": ["_nears", 7, 0, null, 1e25], "their lengths below nought": ["_nears", 7, 0, null, -1.0],
		"what a ray asks first not numbers": ["_nears", 3, PASTS, NAN, NAN], "what it asks first absurd": ["_nears", 3, PASTS, 1e30, null],
		"which ways not numbers": ["_spans", 11, 0, NAN, NAN], "which ways absurd": ["_spans", 11, 0, null, 2000.0]}
const PASTS := 2 * Foveation.ZONE_NEARS     # where near_past's rows end (zone_near.gdshaderinc's near_at)
const SPOIL := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, FORMAT) uniform image2D img;
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; ivec4 seed; } p;   // what: one in, the first row, xy, zw
void main() {
	ivec2 n = imageSize(img);
	int i = int(gl_GlobalInvocationID.x);
	ivec2 at = ivec2(i % n.x, i / n.x);
	uint h = uint(at.x) * 73856093u ^ uint(at.y) * 19349663u ^ uint(p.seed.x) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (at.y >= n.y || at.y < p.what.y || h % uint(p.what.x) != 0u) return;
	vec4 v = imageLoad(img, at);
	if (p.what.z != 0) v.xy = p.value.xy;
	if (p.what.w != 0) v.zw = p.value.zw;
	imageStore(img, at, v);
}
"""
const SPOIL_BUFFER := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, std430) buffer Vectors { vec4 v[]; };
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; ivec4 seed; } p;   // what: one in, those before so many (0: all), xy, zw
void main() {
	uint i = gl_WorkGroupID.y * 65536u + gl_GlobalInvocationID.x;
	uint h = i * 73856093u ^ uint(p.seed.x) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (i >= uint(v.length()) || (p.what.y > 0 && i >= uint(p.what.y)) || h % uint(p.what.x) != 0u) return;
	if (p.what.z != 0) v[i].xy = p.value.xy;
	if (p.what.w != 0) v[i].zw = p.value.zw;
}
"""


## Between Foveation's passes that work the ways near the bodies out and those that read them (its worked_out).
class Spoil extends RefCounted:
	var foveation: Foveation
	var kind := []
	var seed_ := 0
	var _shaders := {}              # of a texture and of a buffer
	var _pipes := {}

	func _init(of: Foveation) -> void:
		foveation = of

	func run() -> void:
		if kind.is_empty():
			return
		var rd := RenderingServer.get_rendering_device()
		var what: RID = foveation.get(kind[0])
		var buffer: bool = kind[0] == "_nears"
		var rows := 0
		var groups := Vector2i(1024, ceili(Foveation.NEAR_ROWS * Foveation.ZONE_NEARS / 65536.0))
		if not buffer:
			var f := rd.texture_get_format(what)
			rows = f.height
			groups = Vector2i(ceili(f.width * f.height / 64.0), 1)
		if not _shaders.has(buffer):
			var src := RDShaderSource.new()
			src.source_compute = SPOIL_BUFFER if buffer else SPOIL.replace("FORMAT", "rgba16f")
			_shaders[buffer] = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
			_pipes[buffer] = rd.compute_pipeline_create(_shaders[buffer])
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if buffer else RenderingDevice.UNIFORM_TYPE_IMAGE
		u.add_id(what)
		var put := func(v: Variant) -> float: return 0.0 if v == null else v
		var a: float = put.call(kind[3])
		var b: float = put.call(kind[4])
		var push := PackedFloat32Array([a, a, b, b]).to_byte_array()
		push.append_array(PackedInt32Array([kind[1], kind[2] if buffer else (rows - kind[2] if kind[2] > 0 else 0), int(kind[3] != null),
				int(kind[4] != null), seed_, 0, 0, 0]).to_byte_array())
		var cl := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl, _pipes[buffer])
		rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[buffer], 0, [u]), 0)
		rd.compute_list_set_push_constant(cl, push, push.size())
		rd.compute_list_dispatch(cl, groups.x, groups.y, 1)
		rd.compute_list_end()

	func free_shaders() -> void:
		for s: RID in _shaders.values():
			RenderingServer.get_rendering_device().free_rid(s)


var main: Main
var hmd
var spoil: Spoil
var frames := 0
var step := -1                  # of heads x (whole, KINDS) x TIMES
var whole: Array[Image] = []
var found := {}                 # kind -> [pictures it shows in, black pixels, undrawn]


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 8:
		RenderingServer.set_default_clear_color(NOTHING)
		main.menu.visible = false
		main.foveation.set_level(5)
		Ways.put_bodies(main)
		spoil = Spoil.new(main.foveation)
		main.foveation.worked_out = spoil.run
		Ways.put_head(main, 0)
	if frames < 12:
		return false
	# a head's first pictures are not judged: main settles at the new place
	var each := 4 + KINDS.size() * TIMES
	if step >= 0 and step % each >= 3:
		_judge(step % each - 4)
	step += 1
	if step % each == 0:
		if step / each == Ways.HEADS.size():
			_verdict()
			return true
		Ways.put_head(main, step / each)
	var k := step % each - 4
	spoil.kind = [] if k < 0 else KINDS.values()[k / TIMES]
	spoil.seed_ = step
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false


## The picture just drawn: k below 0 the whole one, else of KINDS, TIMES each.
func _judge(k: int) -> void:
	var rid: RID = main.xr_view.get_texture().get_rid()
	var eyes: Array[Image] = []
	for e in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(rid, e)
		img.convert(Image.FORMAT_RGB8)
		eyes.append(img)
	if k < 0:
		whole = eyes
	var name: String = "nothing" if k < 0 else KINDS.keys()[k / TIMES]
	var n: Array = found.get_or_add(name, [0, 0, 0])
	var shows := false
	for e in 2:
		shows = shows or eyes[e].compute_image_metrics(whole[e], false).max > 40
		var px := eyes[e].get_data()
		for i in range(0, px.size(), 3):
			if px[i + 1] < BLACK:
				if px[i] < BLACK and px[i + 2] < BLACK:
					n[1] += 1
				elif px[i] > 250 and px[i + 2] > 250:
					n[2] += 1
	n[0] += int(shows)


func _verdict() -> void:
	for name: String in found:
		var n: Array = found[name]
		U.check("%s spoiled: no black pixel, none undrawn" % name, n[1] + n[2] == 0 and (n[0] > 0) == (name != "nothing"),
				"%d black, %d undrawn; shows in %d pictures" % [n[1], n[2], n[0]])
	U.check("every kind", found.size() == KINDS.size() + 1)
	main.foveation.worked_out = Callable()
	spoil.free_shaders()
	U.finish(self, hmd)
