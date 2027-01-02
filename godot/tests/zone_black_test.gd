extends SceneTree
## Numbers a GPU gets wrong for a frame in what the compute passes hand on for the zone's bodies (issue #77), put there on
## purpose: a body they spoil may be missing, with what is behind it in its place, but no pixel of either eye's picture comes out
## black (a colour not a number, or below nought) or undrawn. And none of them is dear: a search that such numbers never end held
## the GPU for thousands of rounds a pixel, and with a body before the eyes a driver may take that for a hang.
##   godot --path . --resolution 160x90 -s res://tests/zone_black_test.gd

const U := preload("res://tests/util.gd")
const Ways := preload("res://tests/zone_ways_test.gd")
const Curved := preload("res://tests/curved_check.gd")
const LIMIT := 240000           # ms
const TIMES := 6                # pictures of each kind from each head, other texels spoiled in each
const BLACK := 10               # of 255: the scene's darkest colours, a cube's edge in the shade, are far over it
const NOTHING := Color(1.0, 0.0, 1.0)
const DEARER := 3.0             # the middle one of a kind's pictures takes no more than so many whole ones: it was up to seven with one vector in seven spoiled, and is up to one and a half
# what is spoiled: the texture or buffer (Foveation's field), one texel or vector in so many, what is put there in x and y, and in z and w (null keeps)
const KINDS := {"ways' places not numbers": ["_near_ways", 7, NAN, null], "ways' lengths not numbers": ["_near_ways", 7, null, NAN],
		"ways absurd": ["_near_ways", 7, 1e30, null], "their lengths absurd": ["_near_ways", 7, null, 1e25], "their lengths below nought": ["_near_ways", 7, null, -1.0],
		"what the pixels read not numbers": ["_ways", 11, NAN, NAN], "what they read absurd": ["_ways", 11, 1e30, null],
		"slopes not numbers": ["_halves", 11, NAN, NAN], "slopes absurd": ["_halves", 11, null, 6e4],
		"which cells not numbers": ["_cells", 5, NAN, NAN], "which cells absurd": ["_cells", 5, 1e6, null],
		"which places not numbers": ["_middles", 5, NAN, NAN], "which places absurd": ["_middles", 5, 1e6, null],
		"which stretches are near absurd": ["_zone_held", 3, 1e30, 1e30], "which places to ask about absurd": ["_zone_cut", 3, null, 1e30], "whose places to ask about absurd": ["_zone_cut", 3, 1e30, null]}
# the buffers of those: after what of Foveation's they are spoiled, and how many vectors at their beginning are not, by which the next pass is dispatched
const BUFFERS := {"_near_ways": ["ways", 0], "_zone_held": ["ways", 2], "_zone_cut": ["cut", 1]}
const SPOIL := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, FORMAT) uniform image2D img;
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; ivec4 seed; } p;   // what: one in, xy, zw
void main() {
	ivec2 n = imageSize(img);
	int i = int(gl_GlobalInvocationID.x);
	ivec2 at = ivec2(i % n.x, i / n.x);
	uint h = uint(at.x) * 73856093u ^ uint(at.y) * 19349663u ^ uint(p.seed.x) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (at.y >= n.y || h % uint(p.what.x) != 0u) return;
	vec4 v = imageLoad(img, at);
	if (p.what.y != 0) v.xy = p.value.xy;
	if (p.what.z != 0) v.zw = p.value.zw;
	imageStore(img, at, v);
}
"""
const SPOIL_BUFFER := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, std430) buffer Vectors { vec4 v[]; };
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; ivec4 seed; } p;   // what: one in, xy, zw
void main() {
	uint i = gl_WorkGroupID.y * 65536u + gl_GlobalInvocationID.x;
	uint h = i * 73856093u ^ uint(p.seed.x) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (i < uint(p.seed.y) || i >= uint(v.length()) || h % uint(p.what.x) != 0u) return;
	if (p.what.y != 0) v[i].xy = p.value.xy;
	if (p.what.z != 0) v[i].zw = p.value.zw;
}
"""


## Between Foveation's pass that works the ways next to the bodies out and the one that lists their cells, and after that (its worked_out).
class Spoil extends RefCounted:
	var foveation: Foveation
	var kind := []
	var seed_ := 0
	var _shaders := {}              # of each
	var _pipes := {}

	func _init(of: Foveation) -> void:
		foveation = of

	func run(done: String) -> void:
		if kind.is_empty() or done != (BUFFERS[kind[0]][0] if BUFFERS.has(kind[0]) else "cells"):
			return
		var rd := RenderingServer.get_rendering_device()
		var what: RID = foveation.get(kind[0])
		var buffer := BUFFERS.has(kind[0])
		var groups := Vector2i(1024, ceili(float(Foveation.LAYOUT.ZONE_WAYS_ROWS) * int(Foveation.LAYOUT.WAY_ROOM) / 65536.0))
		if not buffer:
			var f := rd.texture_get_format(what)
			groups = Vector2i(1024, ceili(f.width * f.height / 65536.0))
		if not _shaders.has(kind[0]):
			var src := RDShaderSource.new()
			src.source_compute = SPOIL_BUFFER if buffer else SPOIL.replace("FORMAT", "rgba16f" if kind[0] == "_halves" else "rgba32f")
			_shaders[kind[0]] = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
			_pipes[kind[0]] = rd.compute_pipeline_create(_shaders[kind[0]])
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if buffer else RenderingDevice.UNIFORM_TYPE_IMAGE
		u.add_id(what)
		var put := func(v: Variant) -> float: return 0.0 if v == null else v
		var a: float = put.call(kind[2])
		var b: float = put.call(kind[3])
		var push := PackedFloat32Array([a, a, b, b]).to_byte_array()
		push.append_array(PackedInt32Array([kind[1], int(kind[2] != null), int(kind[3] != null), 0, seed_, BUFFERS[kind[0]][1] if buffer else 0, 0, 0]).to_byte_array())
		var cl := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl, _pipes[kind[0]])
		rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[kind[0]], 0, [u]), 0)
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
var took := {}                  # kind -> us each picture took, "nothing" the whole ones
var since := 0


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
	if step >= 0:
		# (until it is there to read)
		var _drawn := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), 0)
		var i := step % each - 4
		if step % each > 0:
			took.get_or_add("nothing" if i < 0 else KINDS.keys()[i / TIMES], []).append(Time.get_ticks_usec() - since)
		if i >= -1:
			_judge(i)
	step += 1
	if step % each == 0:
		if step / each == Ways.HEADS.size():
			_verdict()
			return true
		Ways.put_head(main, step / each)
	if step % each == 1:
		# a cube and a ball in the hand, drawn by their places without a search
		var hp: Array = main._head_pose
		var near := []
		for at: Vector3 in [Vector3(-0.12, 0.0, -0.4), Vector3(0.15, 0.0, -0.4)]:
			var p: Array = Curved._walk(main.space, hp, hmd.head.basis * at)
			near.append([p[0], p[1], 0.1])
		Ways.put_bodies(main, near)
	var k := step % each - 4
	spoil.kind = [] if k < 0 else KINDS.values()[k / TIMES]
	spoil.seed_ = step
	since = Time.get_ticks_usec()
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
	var middle := func(of: Array) -> float:
		of.sort()
		return 1e-3 * of[of.size() / 2]
	var whole_ms: float = middle.call(took.nothing)
	for name: String in KINDS:
		var ms: float = middle.call(took[name])
		U.check("%s spoiled: no dearer a picture" % name, ms < DEARER * whole_ms, "%.1f ms, %.1f of a whole one (%.1f ms)" % [ms, ms / whole_ms, whole_ms])
	main.foveation.worked_out = Callable()
	spoil.free_shaders()
	U.finish(self, hmd)
