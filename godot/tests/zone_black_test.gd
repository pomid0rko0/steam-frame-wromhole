extends SceneTree
## Numbers a GPU gets wrong for a frame in what the compute passes hand to the vertices of the zone's bodies (issue
## #77), put there on purpose: a triangle they spoil may be missing, with what is behind it in its place, but
## no pixel of either eye's picture comes out black (a colour not a number, or below nought) or undrawn.
##   godot --path . --resolution 160x90 -s res://tests/zone_black_test.gd

const U := preload("res://tests/util.gd")
const Ways := preload("res://tests/zone_ways_test.gd")
const LIMIT := 240000           # ms
const TIMES := 6                # pictures of each kind from each head, other texels spoiled in each
const BLACK := 10               # of 255: the scene's darkest colours, a cube's edge in the shade, are far over it
const NOTHING := Color(1.0, 0.0, 1.0)
# what is spoiled: the texture (ZoneSections' field), one texel in so many, in its so many last rows (0: in all), what is
# put there in x and y, and in z and w (null keeps). A colour below nought comes by itself on a pixel or two of a
# triangle with an absurd vertex, one in hundreds of pictures; the bodies' own put so (_list's last row) show it whole
const KINDS := {"nodes' places not numbers": ["_tex", 7, 0, NAN, null], "nodes' directions not numbers": ["_tex", 7, 0, null, NAN],
		"nodes absurd": ["_tex", 7, 0, 1e30, null], "ways not numbers": ["_path", 11, 0, NAN, NAN], "ways absurd": ["_path", 11, 0, 1e25, 1e25],
		"colours not numbers": ["_list", 5, 1, null, NAN],
		"colours below nought": ["_list", 5, 1, null, -1.0]}
const SPOIL := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, rgba32f) uniform image2DArray img;
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; ivec4 seed; } p;   // what: one in, the first row, xy, zw
void main() {
	ivec3 n = imageSize(img);
	int i = int(gl_GlobalInvocationID.x);
	ivec3 at = ivec3(i % n.x, i / n.x % n.y, i / (n.x * n.y));
	uint h = uint(at.x) * 73856093u ^ uint(at.y) * 19349663u ^ uint(at.z) * 83492791u ^ uint(p.seed.x) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (at.z >= n.z || at.y < p.what.y || h % uint(p.what.x) != 0u) return;
	vec4 v = imageLoad(img, at);
	if (p.what.z != 0) v.xy = p.value.xy;
	if (p.what.w != 0) v.zw = p.value.zw;
	imageStore(img, at, v);
}
"""


## Between ZoneSections' passes and the 3D one.
class Spoil extends CompositorEffect:
	var sections: ZoneSections
	var kind := []
	var seed_ := 0
	var _shader: RID
	var _pipe: RID

	func _init(of: ZoneSections) -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
		sections = of

	func _render_callback(_type: int, _data: RenderData) -> void:
		if kind.is_empty():
			return
		var rd := RenderingServer.get_rendering_device()
		if not _shader.is_valid():
			var src := RDShaderSource.new()
			src.source_compute = SPOIL
			_shader = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
			_pipe = rd.compute_pipeline_create(_shader)
		var tex: RID = sections.get(kind[0])
		var f := rd.texture_get_format(tex)
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u.add_id(tex)
		var put := func(v: Variant) -> float: return 0.0 if v == null else v
		var a: float = put.call(kind[3])
		var b: float = put.call(kind[4])
		var push := PackedFloat32Array([a, a, b, b]).to_byte_array()
		push.append_array(PackedInt32Array([kind[1], f.height - kind[2] if kind[2] > 0 else 0, int(kind[3] != null),
				int(kind[4] != null), seed_, 0, 0, 0]).to_byte_array())
		var cl := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl, _pipe)
		rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shader, 0, [u]), 0)
		rd.compute_list_set_push_constant(cl, push, push.size())
		rd.compute_list_dispatch(cl, ceili(f.width * f.height * f.array_layers / 64.0), 1, 1)
		rd.compute_list_end()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and _shader.is_valid():
			RenderingServer.get_rendering_device().free_rid(_shader)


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
		Ways.put_bodies(main)
		spoil = Spoil.new(main.renderer.zone_sections)
		var effects := main.camera.compositor.compositor_effects
		effects.insert(effects.find(spoil.sections) + 1, spoil)
		main.camera.compositor.compositor_effects = effects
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
	spoil.kind = []
	U.finish(self, hmd)
