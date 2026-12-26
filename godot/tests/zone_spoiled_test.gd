extends SceneTree
## Numbers that came out not numbers, or absurd ones, in what the compute passes hand to the zone bodies'
## vertices must not reach the eyes as black or as a hole: the headset's GPU makes such numbers where the
## PC's never does, and in issue #77 whole black shapes flashed at the throat for a frame. So between
## ZoneSections and the 3D pass this spoils a share of its texels, a kind of damage at a time
## (KINDS), and flies the pixels' watch (BenchPixels) through it: a spoiled triangle may be missing, never
## black, and what is behind it must show.
##   godot --path . --resolution 160x90 -s res://tests/zone_spoiled_test.gd

const U := preload("res://tests/util.gd")
const LIMIT := 400000           # ms
const PICTURES := 200           # of each kind
const STRIDE := 17              # of the flight's pictures
# [what, the texture (ZoneSections' field), one texel in so many, what is put there: x and y, z and w ("" keeps)]
const KINDS := [["nodes' places not numbers", "_tex", 7, "nan", ""], ["nodes' directions not numbers", "_tex", 7, "", "nan"],
		["every node not a number", "_tex", 1, "nan", "nan"], ["nodes infinite", "_tex", 7, "inf", ""],
		["nodes absurd", "_tex", 7, "1e30", ""], ["ways not numbers", "_path", 11, "nan", "nan"],
		["ways infinite", "_path", 11, "inf", "inf"], ["ways absurd", "_path", 11, "1e25", "1e25"]]


class Spoil extends CompositorEffect:
	const SHADER := """
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rgba32f) uniform image2DArray img;
layout(push_constant, std430) uniform Push { vec4 value; ivec4 what; } p;   // what: one in, frame, xy, zw
void main() {
	ivec3 at = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(at, imageSize(img)))) return;
	uint h = uint(at.x) * 73856093u ^ uint(at.y) * 19349663u ^ uint(at.z) * 83492791u ^ uint(p.what.y) * 2654435761u;
	h ^= h >> 13; h *= 1274126177u; h ^= h >> 16;
	if (h % uint(p.what.x) != 0u) return;
	vec4 v = imageLoad(img, at);
	if (p.what.z != 0) v.xy = p.value.xy;
	if (p.what.w != 0) v.zw = p.value.zw;
	imageStore(img, at, v);
}
"""
	var sections: ZoneSections
	var kind: Array = []
	var spoiled := 0
	var _shader: RID
	var _pipe: RID
	var _frame := 0

	func _render_callback(_type: int, _data: RenderData) -> void:
		if kind.is_empty():
			return
		var rd := RenderingServer.get_rendering_device()
		if not _shader.is_valid():
			var src := RDShaderSource.new()
			src.source_compute = SHADER
			_shader = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
			_pipe = rd.compute_pipeline_create(_shader)
		var tex: RID = sections.get(kind[1])
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u.add_id(tex)
		var f := rd.texture_get_format(tex)
		var value := func(s: String) -> float: return NAN if s == "nan" else (INF if s == "inf" else s.to_float())
		_frame += 1
		var push := PackedFloat32Array([value.call(kind[3]), value.call(kind[3]), value.call(kind[4]), value.call(kind[4])]).to_byte_array()
		push.append_array(PackedInt32Array([kind[2], _frame, int(kind[3] != ""), int(kind[4] != "")]).to_byte_array())
		var cl := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl, _pipe)
		rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shader, 0, [u]), 0)
		rd.compute_list_set_push_constant(cl, push, push.size())
		rd.compute_list_dispatch(cl, ceili(f.width / 8.0), ceili(f.height / 8.0), f.array_layers)
		rd.compute_list_end()
		spoiled += 1


	# its uniform sets go with it: left in Godot's cache, they are an error at exit
	func free_shader() -> void:
		if _shader.is_valid():
			RenderingServer.get_rendering_device().free_rid(_shader)
			_shader = RID()


var main: Main
var hmd
var frames := 0
var flight: BenchPixels
var spoil := Spoil.new()
var kind := -1
var settle := 0
var before := [0, 0]


func _initialize() -> void:
	var request := FileAccess.open(Bench.ASKED, FileAccess.WRITE)
	request.store_string("--pixels=60")
	request.close()
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	var b := main.bench
	if frames == 4:
		b.start_if_asked()
		b.quit_after = false
		flight = b.pixels
		flight.stride = STRIDE
		spoil.effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE
		spoil.sections = main.renderer.zone_sections
		var effects := main.camera.compositor.compositor_effects
		effects.append(spoil)       # after ZoneSections: the damage is in what it has just made
		main.camera.compositor.compositor_effects = effects
	elif frames > 4 and b.running and flight.flights.size() == 1 and flight.flights[0].drawn > 0:
		_next(flight.flights[0])
	elif frames > 4 and not b.running:
		U.check("the watch is to be trusted", flight.failed == "", flight.failed)
		U.check("every kind of damage", kind == KINDS.size(), str(kind))
		RenderingServer.call_on_render_thread(spoil.free_shader)
		U.finish(self, hmd)
		return true
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false


func _next(f: BenchPixels.Flight) -> void:
	if settle > 0:
		# nothing spoiled meanwhile: the counts of the kind before are on their way
		settle -= 1
		if settle > 0:
			return
		if kind >= 0:
			var black: int = f.black_frames - before[0]
			var undrawn: int = f.undrawn_frames - before[1]
			U.check("%s: no black shape, no hole" % KINDS[kind][0], black == 0 and undrawn == 0 and spoil.spoiled >= PICTURES,
					"black in %d, undrawn in %d of %d pictures" % [black, undrawn, spoil.spoiled])
		kind += 1
		before = [f.black_frames, f.undrawn_frames]
		spoil.spoiled = 0
		if kind == KINDS.size():
			flight.minutes = 0.0
		else:
			spoil.kind = KINDS[kind]
		return
	if kind < 0 or spoil.spoiled >= PICTURES:
		spoil.kind = []
		settle = 8
