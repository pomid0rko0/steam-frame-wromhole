class_name FieldLines
extends CompositorEffect
## The gravity view's field lines (docs/gravity.md, «Показ»), drawn along each eye's rays over the texture that Foveation has filled and
## ZoneSections has put the bodies' tail into (shaders/field_lines.gdshaderinc). The effect after them in the camera's list.
## What is drawn over that texture asks it for the lines before it (shaders/behind.gdshaderinc).

const TS_BEGIN := "field lines begin"   # the GPU timestamps of these passes (RenderingDevice.capture_timestamp): frame_rate.gd
const TS_END := "field lines end"
const MOST := 32                    # of them at most on either side of the one on the axis: field_lines.gdshaderinc's LINE_MOST. The app's throat has 7
const NODES := 1024                 # field_lines.gdshaderinc's LINE_NODES
const TURNS := 8                    # its LINE_TURNS
const PASSES := ["line_arcs", "line_rays", "line_tiles", "line_texels"]

var foveation: Foveation            # its texture, eyes and warp

var _rd: RenderingDevice
var _shaders := {}                  # PASSES -> RID
var _pipes := {}
var _sets := {}                     # set 1 of each
var _arcs: RID                      # LineArcs
var _rays: RID                      # LineRays
var _tiles: RID                     # LineTiles
var _tiles_for := Vector2i.ZERO     # the texture's tiles across and down that these two are for
var _stale := true                  # the ways along the lines are another throat's
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	enabled = false                 # until they are shown (Renderer.set_gravity_view)


## The throat's length or height changed: the ways along the lines are to be worked out anew.
func set_space() -> void:
	_mutex.lock()
	_stale = true
	_mutex.unlock()


## Once, before the first frame: compiling a pipeline when the lines are first shown would stall it.
func setup() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd:                         # (--headless has none: nothing is drawn)
		_build()


func _build() -> void:
	var inc := func(name: String) -> String: return (load("res://shaders/%s.gdshaderinc" % name) as ShaderInclude).code
	var head := Foveation.pass_head(inc.call("geo") + "\n" + inc.call("look") + "\n" + inc.call("zone_way"))
	for kind: String in PASSES:
		var src := RDShaderSource.new()
		src.source_compute = "#version 450\n#define %s\n#define GRAVITY\n#define LINE_NODES %d\n#define LINE_TURNS %d\n#define LINE_MOST %d\n" % [kind.to_upper(), NODES, TURNS, MOST] + head + "\n" + inc.call("field_lines")
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("field_lines (%s): %s" % [kind, spirv.compile_error_compute])
			return
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	_arcs = _rd.storage_buffer_create(4 * NODES * MOST)


## Everything this made on the GPU, as the app exits (Foveation.release).
func release() -> void:
	enabled = false
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	if _rd == null:
		return
	for r: RID in _shaders.values() + [_arcs, _rays, _tiles]:
		if r.is_valid():
			_rd.free_rid(r)
	_shaders.clear()
	_pipes.clear()
	_sets.clear()


func _own_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	for b in 3:
		var u := RDUniform.new()
		u.binding = b
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.add_id([_arcs, _rays, _tiles][b])
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, _shaders[kind], 1)
	return _sets[kind]


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _pipes.has(PASSES[-1]) or not foveation.ready():
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var n := Vector2i((Vector2(foveation.texels()) / 8.0).ceil())
	if n != _tiles_for:
		for b in [_rays, _tiles]:
			if b.is_valid():
				_rd.free_rid(b)
		_rays = _rd.storage_buffer_create(2 * TURNS * 16 * (n.x + 1) * (n.y + 1))
		_tiles = _rd.storage_buffer_create(16 + 2 * 4 * n.x * n.y, PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
		_tiles_for = n
		_sets.clear()
	_mutex.lock()
	var stale := _stale
	_stale = false
	_mutex.unlock()
	# the shader's list: no groups, no tiles
	_rd.buffer_update(_tiles, 0, 16, PackedInt32Array([0, 1, 1, 0]).to_byte_array())
	_rd.capture_timestamp(TS_BEGIN)
	if stale:
		_pass("line_arcs", Vector3i(MOST, 1, 1))
	var views := mini(buffers.get_view_count(), 2)
	_pass("line_rays", Vector3i(ceili((n.x + 1) / 8.0), ceili((n.y + 1) / 8.0), views))
	_pass("line_tiles", Vector3i(ceili(n.x * n.y / 64.0), 1, views))
	_pass("line_texels", Vector3i.ZERO)
	_rd.capture_timestamp(TS_END)


## A pass of its own compute list: the device puts a barrier between those that share a buffer. No groups: as many as the tiles' list says.
func _pass(kind: String, groups: Vector3i) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, foveation.uniform_set(kind, _shaders[kind]), 0)
	_rd.compute_list_bind_uniform_set(cl, _own_set(kind), 1)
	if groups == Vector3i.ZERO:
		_rd.compute_list_dispatch_indirect(cl, _tiles, 0)
	else:
		_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()
