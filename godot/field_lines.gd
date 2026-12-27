class_name FieldLines
extends CompositorEffect
## The gravity view's field lines, drawn along each eye's rays over the texture Foveation has filled
## (shaders/field_lines.gdshaderinc). The effect after it in the camera's list.

# the GPU timestamps of this pass (RenderingDevice.capture_timestamp), before and after it: its part of
# the frame's GPU time (frame_rate.gd)
const TS_BEGIN := "field lines begin"
const TS_END := "field lines end"
# Sizes for the video's throat: on a wider one all of them grow with it (unit)
const TOP := 2.0                    # m over the curved zone's top, where the lines start
const REACH := 3.0                  # m beyond the zone's radius along chart y, as far as they go
const STEP := 1.0                   # m between their starts, across (chart y)
const MOST := 7                     # of them either side of the one on the axis: unit's Rout + REACH
const NODES := 256                  # field_lines.gdshaderinc's LINE_NODES
const LEG_ROWS := 257               # and its LEG_ROWS and LEG_FIELD, LEG_COLUMNS and CORNER_ROWS
const LEG_COLUMNS := 2 * Foveation.TAB_N + 1
const CORNER_BYTES := 9 * 16

var fov: Foveation                  # its texture, eyes and warp

var _rd: RenderingDevice
var _shaders := {}                  # "line_legs", "line_arcs", "line_rays", "line_tiles", "line_texels" -> RID
var _pipes := {}
var _sets := {}                     # set 1 of each
var _ubo: RID                       # Lines
var _arcs: RID                      # LineArcs
var _rays: RID                      # LineRays
var _tiles: RID                     # LineTiles
var _legs: RID                      # LineLegs
var _tiles_for := Vector2i.ZERO     # the texture's tiles they were made for
var _lines := PackedFloat32Array()  # Lines as the buffer takes it; empty: sent, and its tables worked out
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	enabled = false                  # until they are shown (Renderer)
	_rd = RenderingServer.get_rendering_device()
	if _rd:
		_build()


## How much bigger the lines are than on the video's throat.
static func unit(sp: WormholeSpace) -> float:
	return maxf(1.0, sp.Rout / (Main.THROAT_RADIUS + Main.FILLET))


## How many lines there are either side of the one on the axis.
static func count(sp: WormholeSpace) -> int:
	return int((sp.Rout / unit(sp) + REACH) / STEP)


## r sqrt(f') sin a, which keeps along a line, of the one that starts y metres off the axis (docs/gravity.md, «Показ»).
static func level(sp: WormholeSpace, y: float) -> float:
	var r := Vector2(y, sp.Rout + TOP * unit(sp)).length()
	return y * sqrt(1.0 - 2.0 * sp.grav_beta / (r * r * r))


## The throat's shape or height changed: the lines are the new space's from the next frame on.
func set_space(sp: WormholeSpace) -> void:
	var c := unit(sp)
	var n := count(sp)
	# |l| the line next to the axis turns back at, round the throat (a = 90 degrees), and a hair more than its arrows reach
	var turn := 0.0
	var beyond := sp.L + 2.0 * c
	var want := 2.0 * log(level(sp, STEP * c))
	for _it in 24:
		var m := 0.5 * (turn + beyond)
		var g := sp.gravity_rate(m)
		if g[0] + log(maxf(g[1] * sp.r(m), 1e-300)) < want:
			turn = m
		else:
			beyond = m
	var out := PackedFloat32Array([c, sp.Rout + TOP * c if sp.Rout + TOP * c + sp.lift > 0.0 else -1e9, n,
			clampf(turn - 0.2 * c, 0.0, sp.Lc)])
	for i in MOST + 1:
		out.append(level(sp, i * STEP * c) if i <= n else 1e9)
	_mutex.lock()
	_lines = out
	_mutex.unlock()


func _build() -> void:
	for kind: String in ["line_legs", "line_arcs", "line_rays", "line_tiles", "line_texels"]:
		if not _compile(kind):
			return
	_ubo = _rd.uniform_buffer_create(48)
	_arcs = _rd.storage_buffer_create(4 * NODES * MOST)
	_legs = _rd.storage_buffer_create(8 * (LEG_ROWS + (LEG_ROWS + 1) * LEG_COLUMNS))


func _compile(kind: String) -> bool:
	var inc := func(name: String) -> String: return (load("res://shaders/%s.gdshaderinc" % name) as ShaderInclude).code
	# foveation.gdshaderinc up to its first pass
	var shared: String = inc.call("foveation").get_slice("\n#ifdef EYES\nlayout(local_size", 0)
	shared = shared.replace("#include_geo_and_look", inc.call("geo") + "\n" + inc.call("look") + "\n" + inc.call("zone_rays"))
	var src := RDShaderSource.new()
	# GRAVITY: the field in look.gdshaderinc. ZONE_FILL: the texture to read and to write
	src.source_compute = "#version 450\n#define %s\n#define GRAVITY\n#define ZONE_FILL\n" % kind.to_upper() + inc.call("layout") + "\n" + shared + "\n" + inc.call("field_lines")
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		push_error("field_lines (%s): %s" % [kind, spirv.compile_error_compute])
		return false
	_shaders[kind] = _rd.shader_create_from_spirv(spirv)
	_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	return true


func _own_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	for b in 5:
		var u := RDUniform.new()
		u.binding = b
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER if b == 0 else RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.add_id([_ubo, _arcs, _tiles, _rays, _legs][b])
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, _shaders[kind], 1)
	return _sets[kind]


func _render_callback(type: int, render_data: RenderData) -> void:
	# the tests' pictures (mark, probe) have no lines
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _pipes.has("line_texels") or not fov.ready() or fov.mark or fov.probe:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var n := Vector2i((Vector2(fov.texels()) / 8.0).ceil())
	if n != _tiles_for:
		for b in [_rays, _tiles]:
			if b.is_valid():
				_rd.free_rid(b)
		_tiles = _rd.storage_buffer_create(16 + 2 * 4 * n.x * n.y, PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
		_rays = _rd.storage_buffer_create(2 * CORNER_BYTES * (n.x + 1) * (n.y + 1))
		_tiles_for = n
		_sets.clear()
	_mutex.lock()
	var lines := _lines
	_lines = PackedFloat32Array()
	_mutex.unlock()
	if not lines.is_empty():
		_rd.buffer_update(_ubo, 0, 48, lines.to_byte_array())
	# the shader's LIST_ADD: LIST_ROW groups a row, no rows
	_rd.buffer_update(_tiles, 0, 16, PackedInt32Array([256, 0, 1, 0]).to_byte_array())
	_rd.capture_timestamp(TS_BEGIN)
	if not lines.is_empty():
		_pass("line_legs", Vector3i(LEG_COLUMNS + 1, 1, 1))
		_pass("line_arcs", Vector3i(MOST, 1, 1))
	var views := mini(buffers.get_view_count(), 2)
	if fov.alone:
		if _pipes.has("line_alone") or _compile("line_alone"):
			_pass("line_alone", Vector3i(n.x, n.y, views))
		return
	_pass("line_rays", Vector3i(ceili((n.x + 1) / 16.0), ceili((n.y + 1) / 8.0), views))
	_pass("line_tiles", Vector3i(ceili(n.x * n.y / 64.0), 1, views))
	_pass("line_texels", Vector3i.ZERO)
	_rd.capture_timestamp(TS_END)


## A pass of its own compute list: the device puts a barrier between those that share a buffer. No groups: as many as
## the tiles' list says.
func _pass(kind: String, groups: Vector3i) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, fov.uniform_set(kind, _shaders[kind]), 0)
	_rd.compute_list_bind_uniform_set(cl, _own_set(kind), 1)
	if groups == Vector3i.ZERO:
		_rd.compute_list_dispatch_indirect(cl, _tiles, 0)
	else:
		_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()
