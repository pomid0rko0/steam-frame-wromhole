class_name Foveation
extends CompositorEffect
## Compute the floor, the sky and the flat universes' bodies seen through the curved zone before the
## opaque pass, into a texture the floor's quad then samples (floor_sample.gdshader), full size or
## coarser away from the gaze; and for the bodies in the zone the cells of their pictures (zone_passes.gdshaderinc). The compute shader and the quad share each eye's warp through a
## texture to avoid sampling with the previous frame's gaze.
## See docs/geometry.md, «Фовеация» for the mapping and tools/compare/fovea.py for the check.

# by level (1 weak .. 5 strongest; 0 is off: a texel a pixel everywhere): [r0, the r where a texel spans 2 pixels], in shares
# of half the picture's width
const LEVELS := [[0.30, 0.83], [0.25, 0.65], [0.22, 0.48], [0.175, 0.372], [0.123, 0.255]]
const GAZE_SLACK := 0.03            # share of half the picture's width
const MARGIN := 2                   # texels round the picture's warp: the filter reads one beyond it
const XT_N := int(preload("res://inputs.json").data.layout.GEO_XN)
const FLOOR_FILLS := 32768          # tiles of the floor taken from their first rays, at most (some 4 MB)
const FLOOR_ROWS := 8               # and each one's rows, foveation.gdshaderinc's
const FLOOR_BINS := 2048            # and its spans of the rays' angle off the eye's radial direction
# the GPU timestamps of these passes (RenderingDevice.capture_timestamp): before them, after the way out's
# table, after the floor's texture, after the bodies in the zone; and after each of the bodies'
# passes, this and its name: what each costs (frame_rate.gd, bench.gd)
const TS_BEGIN := "foveation begin"
const TS_TABLE := "foveation table"
const TS_FLOOR := "foveation floor"
const TS_END := "foveation end"
const TS_PASS := "zone pass "
const LENS_BYTES := (5 * Renderer.LENS_MAX + 1) * 16   # four rows per body, cull groups, counts
const ZONE_BYTES := (int(LAYOUT.ZONE_BODY) * Renderer.BODY_SLOTS + 1) * 16  # the bodies in the zone: their rows, counts
const ZONE_BINS := int(LAYOUT.ZONE_BINS)
const LAYOUT: Dictionary = preload("res://inputs.json").data.layout

var level := 0                      # 0: off, else LEVELS' index + 1
var show := false                   # the coarse texels tinted by their size
var mark := false                   # tests: blue where the ray goes through the curved zone, else black
var probe := false                  # tests: where each texel's pixel is instead of its colour (the top)
var alone := false                  # tests: a ray for every texel to the floor in the zone, and no body's cell left out
var worked_out := Callable()        # tests: called on the render thread when the bodies' ways are worked out ("ways"), and when what the drawing reads of them is ("cells")
var gravity := false                # the gravity view's floor (foveation.gdshaderinc's GRAVITY)
var sample_mats: Array[ShaderMaterial] = []   # the ones that read the texture (fov_sample.gdshaderinc)
var eyes: SpaceEyes                 # its rows are this frame's: it runs before this
var xr: XRInterface                 # the picture's size; on the desktop (none) target's
var target: Viewport
var gaze_on := false                # the eyes tracked (set_gaze)
var fovea := PackedFloat32Array()   # the last frame's warp, each eye: g's pixel (x, y), r0, m (the tests)
var fov_tex := Texture2DArrayRD.new()
var warp_tex := Texture2DRD.new()
var cells_tex := Texture2DRD.new()  # the bodies' cells, for zone_bodies.gdshader, and the ways they are of
var ways_tex := Texture2DRD.new()
var halves_tex := Texture2DRD.new()

var _rd: RenderingDevice
var _shaders := {}                  # "ends", "table", "floor", "gravity" -> RID
var _pipes := {}
var _sets := {}
var _ubo: RID
var _ends: RID                      # the ends of each eye's rows of the way out, as their pass writes them, and as the others read them
var _ends_in: RID
var _tex: RID                       # the colours, rgba16f, a layer per eye
var _xt: RID                        # the way out's rows (foveation.gdshaderinc, xt_img): XT_N x 6, rgba32f
var _warp: RID                      # a row per eye: (g, c), (r0, m, the texels across, down), (the picture's pixels across, down)
var _sampler: RID
var _tab: RID                       # the sweep table's RD texture
var _lens: RID                      # the lens list (lens.gdshaderinc), a uniform buffer
var _n := Vector2i.ZERO             # texels across and down
var _size := Vector2i.ZERO          # the picture's pixels it was made for
var _r0 := 0.0                      # pixels
var _m := 1.0                       # per pixel
var _space := PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO])   # WormholeSpace.numbers
var _tabx := Vector4.ZERO           # the sweep table's axes
var _gravtab: RID                   # gravity on the fillet
var _grav: Texture2D                # its texture: no material has it, so it would go with set_tables' caller
var _lens_bytes := PackedByteArray()   # the lens list as the buffer takes it; empty: sent
var _lens_cull := PackedVector4Array()  # and its bodies, four to four rows: their x, y, z and reaches
var _gaze := Vector3.FORWARD        # where the eyes look, in the head's space
var _recentre := true               # each eye's g where it looks at the next frame, slack or not
var _tell := false                  # the log's line at the next frame
var _centre: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   # each eye's g before rounding (render thread)
var _cut: RID                       # the tiles left to the floor's later passes (foveation.gdshaderinc's CutTiles)
var _floors: RID                    # what the first rays met of the floor there (its FloorFills)
var _room := Vector4.ZERO           # tiles, parabolas, stretches: what the buffers hold
var _zone: RID                      # the bodies in the zone (zone_passes.gdshaderinc's ZoneBodies)
var _rays: RID                      # the rays' ways (its ZoneRays)
var _nears: RID                     # where they come near the bodies (its ZoneNears)
var _near_ways: RID                 # how three rays of each go there (its ZoneWays),
var _ways: RID                      # and by those any, two textures (its ways_img, halves_img)
var _halves: RID
var _cells: RID                     # and what that shows (its cells_img)
var _cells_n: RID                   # of so many cells (its ZoneCount)
var _cells_cmd: RID                 # their mesh's draw command (set_cells)
var _stamp := 0                     # the frame's, 1 .. 2^20: what a cell of an older one has not
var _zone_bytes := PackedByteArray()   # the bodies as the buffer takes them; empty: sent
var _zone_n := 0                    # how many
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE


## The throat's tables: g_tabx and g_tab (WormholeSpace.sweep_table), g_gravtab (gravity_table).
func set_tables(tabx: Vector4, tab: Texture2D, grav: Texture2D) -> void:
	_mutex.lock()
	_tabx = tabx
	_tab = RenderingServer.texture_get_rd_texture(tab.get_rid())
	_grav = grav
	_gravtab = RenderingServer.texture_get_rd_texture(grav.get_rid())
	_sets.clear()
	_mutex.unlock()


## Its numbers (WormholeSpace.numbers).
func set_space(numbers: PackedVector4Array) -> void:
	_mutex.lock()
	_space = numbers
	_mutex.unlock()


## The lens list as Renderer has it: lens_body's rows, lens_cull's and lens_n.
func set_lens(rows: PackedVector4Array, cull: PackedVector4Array, counts: Vector2) -> void:
	# PackedVector4Array already has the shader's vec4 stride (four floats).
	var bytes := rows.to_byte_array()
	bytes.append_array(cull.to_byte_array())
	bytes.append_array(PackedFloat32Array([counts.x, counts.y, 0.0, 0.0]).to_byte_array())
	_mutex.lock()
	_lens_bytes = bytes
	_lens_cull = cull.slice(0, 4 * ceili((counts.x + counts.y) / 4.0))
	_mutex.unlock()


## The bodies in the zone: rows as ZoneBodies takes them, (balls, cubes).
func set_zone(rows: PackedVector4Array, counts: Vector2i) -> void:
	var bytes := rows.to_byte_array()
	bytes.append_array(PackedInt32Array([counts.x, counts.y, 0, 0]).to_byte_array())
	_mutex.lock()
	_zone_bytes = bytes
	_zone_n = counts.x + counts.y
	_mutex.unlock()


## Each frame: where the eyes look, a direction in the head's space (the XR camera's); on: tracked.
func set_gaze(dir: Vector3, on: bool) -> void:
	gaze_on = on
	_mutex.lock()
	_gaze = dir
	_mutex.unlock()


## Gaze alone does not determine the warp. Resume at the unrounded centres
## so the next gaze sample sees the same slack. Called on the render thread.
func restore_centres(centres: Array[Vector2]) -> void:
	_centre.assign(centres)
	_recentre = false


## The level: 0 off, 1.. LEVELS'.
func set_level(p_level: int) -> void:
	level = clampi(p_level, 0, LEVELS.size())
	resize()


## The picture's size changed (Menu.set_eye, the desktop's window), or the level: the warp follows, and the texture is
## made again if its size changes.
func resize() -> void:
	if RenderingServer.get_rendering_device() == null:
		return                      # --headless: nothing is drawn
	var size := Vector2i.ONE
	if xr:
		size = Vector2i(xr.get_render_target_size())
	elif target:
		size = Vector2i(target.get_visible_rect().size)
	var half := 0.5 * size.x
	_mutex.lock()
	_r0 = 1e6
	_m = 1.0
	if level > 0:
		var lv: Array = LEVELS[level - 1]
		_r0 = lv[0] * half
		_m = sqrt(3.0) / ((lv[1] - lv[0]) * half)
	_recentre = true
	_tell = true
	_mutex.unlock()
	# Concavity makes a centred gaze the widest case. Keep one allocation as the gaze moves.
	var n := Vector2i(ceili(2.0 * warp(0.5 * size.x)), ceili(2.0 * warp(0.5 * size.y))) + Vector2i.ONE * (2 * MARGIN + 2)
	if n != _n:
		_make(n)
	_size = size


## F: a pixel r pixels from where the eye looks is F(r) texels from its texel.
func warp(r: float) -> float:
	return r if r <= _r0 else _r0 + asinh(_m * (r - _r0)) / _m


func _make(n: Vector2i) -> void:
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
		_build()
	fov_tex.texture_rd_rid = RID()
	warp_tex.texture_rd_rid = RID()
	_mutex.lock()
	for r in [_tex, _warp]:
		if r.is_valid() and _rd.texture_is_valid(r):
			_rd.free_rid(r)
	for r in [_cut, _floors]:
		if r.is_valid():
			_rd.free_rid(r)
	var tiles := 2 * ceili(n.x / 8.0) * ceili(n.y / 8.0)
	_room = Vector4(tiles, mini(tiles, FLOOR_FILLS), int(LAYOUT.WAY_ROOM), 0.0)
	_cut = _rd.storage_buffer_create(48 + 2 * 4 * tiles, PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_floors = _rd.storage_buffer_create(FLOOR_ROWS * 16 * int(_room.y))
	_n = n
	var f := RDTextureFormat.new()
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	f.width = n.x
	f.height = n.y
	f.array_layers = 2
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_tex = _rd.texture_create(f, RDTextureView.new())
	var w := RDTextureFormat.new()
	w.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	w.width = 3
	w.height = 2
	w.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var row := [0.0, 0.0, MARGIN, MARGIN, _r0, _m, n.x, n.y, 1.0, 1.0, 0.0, 0.0]
	_warp = _rd.texture_create(w, RDTextureView.new(), [PackedFloat32Array(row + row).to_byte_array()])
	_sets.clear()
	_mutex.unlock()
	fov_tex.texture_rd_rid = _tex
	warp_tex.texture_rd_rid = _warp
	for m in sample_mats:
		m.set_shader_parameter("fov_tex", fov_tex)
		m.set_shader_parameter("fov_warp", warp_tex)


## Everything this made on the GPU, as the app exits: nothing else frees it. It draws nothing after.
func release() -> void:
	enabled = false
	for t in [fov_tex, warp_tex, cells_tex, ways_tex, halves_tex]:
		t.texture_rd_rid = RID()        # each has a texture of its own (RenderingServer's) over ours
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	if _rd == null:
		return
	_mutex.lock()
	# a shader takes its pipelines and uniform sets with it
	for r: RID in _shaders.values() + [_ubo, _ends, _ends_in, _tex, _xt, _warp, _sampler, _lens, _cut, _floors, _zone, _rays, _nears, _near_ways, _ways, _cells, _halves, _cells_n]:
		if r.is_valid():
			_rd.free_rid(r)
	_shaders.clear()
	_pipes.clear()
	_sets.clear()
	_tex = RID()
	_mutex.unlock()


## The compute pipelines: the way out's rows and the rays clear of the floor in the zone, then the floor,
## plain or coloured by gravity, everywhere and then in the tiles where it may be met in the curved zone.
func _build() -> void:
	var defs := {"ends": "#define ENDS\n", "table": "#define TABLE\n", "floor": "", "gravity": "#define GRAVITY\n",
			"floor_clear": "#define FLOOR_CLEAR\n", "gravity_clear": "#define GRAVITY\n#define FLOOR_CLEAR\n",
			"floor_in_zone": "#define FLOOR_IN_ZONE\n", "gravity_in_zone": "#define GRAVITY\n#define FLOOR_IN_ZONE\n",
			"floor_probe": "#define FLOOR_IN_ZONE\n#define FLOOR_PROBE\n", "gravity_probe": "#define GRAVITY\n#define FLOOR_IN_ZONE\n#define FLOOR_PROBE\n",
			"floor_fill": "#define FLOOR_FILL\n", "gravity_fill": "#define GRAVITY\n#define FLOOR_FILL\n", "zone_floor": "#define ZONE_FLOOR\n",
			"bodies_rays": "#define ZONE_RAYS\n", "bodies_near": "#define ZONE_NEAR\n", "bodies_ways": "#define ZONE_WAYS\n", "bodies_cells": "#define ZONE_CELLS\n"}
	for kind: String in defs:
		if not _compile(kind, defs[kind]):
			return
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(s)
	_ubo = _rd.uniform_buffer_create(480)
	_ends = _rd.storage_buffer_create(64)
	_ends_in = _rd.uniform_buffer_create(64)
	var x := RDTextureFormat.new()
	x.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	x.width = XT_N
	x.height = 6
	x.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_xt = _rd.texture_create(x, RDTextureView.new())
	_lens = _rd.uniform_buffer_create(LENS_BYTES)
	_zone = _rd.storage_buffer_create(ZONE_BYTES)
	_rays = _rd.storage_buffer_create(2 * 3 * ZONE_BINS * int(LAYOUT.ZONE_RAY) * 16)
	_nears = _rd.storage_buffer_create(16 + 32 * int(LAYOUT.WAY_ROOM), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_cells_n = _rd.storage_buffer_create(4)
	_near_ways = _rd.storage_buffer_create(int(LAYOUT.ZONE_WAYS_ROWS) * 16 * int(LAYOUT.WAY_ROOM))
	var rows := int(LAYOUT.WAY_ROOM) / int(LAYOUT.ZONE_ROW)
	_ways = _table(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, Vector2i(int(LAYOUT.ZONE_WAY) * int(LAYOUT.ZONE_ROW), rows))
	_halves = _table(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, Vector2i(int(LAYOUT.ZONE_WAY_HALF) * int(LAYOUT.ZONE_ROW), rows))
	_cells = _table(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, Vector2i(int(LAYOUT.CELL_ROW), int(LAYOUT.CELL_ROOM) / int(LAYOUT.CELL_ROW)))
	# (the memory may be that of another game's cells: started again in one process, it would draw those with its frames' stamps)
	_rd.texture_clear(_cells, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	ways_tex.texture_rd_rid = _ways
	halves_tex.texture_rd_rid = _halves
	cells_tex.texture_rd_rid = _cells


## A texture that the bodies' passes write and their shader reads.
func _table(format: RenderingDevice.DataFormat, size: Vector2i) -> RID:
	var f := RDTextureFormat.new()
	f.format = format
	f.width = size.x
	f.height = size.y
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return _rd.texture_create(f, RDTextureView.new())


## A program of the compute shader's and its pipelines. false: the shader does not compile.
func _compile(kind: String, defs: String) -> bool:
	var code := func(file: String) -> String: return (load("res://shaders/%s.gdshaderinc" % file) as ShaderInclude).code + "\n"
	var body: String = code.call("foveation")
	var inc: String = code.call("geo") + code.call("look")
	if kind.begins_with("bodies"):
		defs += "#define ZONE_PASS\n"
		var zone: String = code.call("zone_way") + code.call("zone_spans")
		body = body.replace("#include_zone_passes\n", code.call("zone_passes").replace("#include_zone\n", zone))
	else:
		inc += code.call({"zone_floor": "zone_way", "ends": "zone_spans"}.get(kind, "lens"))
	var src := RDShaderSource.new()
	src.source_compute = "#version 450\n#extension GL_EXT_control_flow_attributes : enable\n" + defs + code.call("layout") + body.replace("#include_geo_and_look", inc)
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		push_error("foveation (%s): %s" % [kind, spirv.compile_error_compute])
		return false
	_shaders[kind] = _rd.shader_create_from_spirv(spirv)
	_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	if kind.trim_suffix("_clear").trim_suffix("_in_zone") in ["floor", "gravity"]:
		# with show, mark and probe (the shader's MARKS): made now, or turning them on would stop a frame
		var on := RDPipelineSpecializationConstant.new()
		on.constant_id = 0
		on.value = true
		_pipes[kind + "_marks"] = _rd.compute_pipeline_create(_shaders[kind], [on])
	return true


## The draw command of the mesh of the bodies' cells (Renderer), whose instances ZONE_CELLS counts.
func set_cells(cmd: RID) -> void:
	_mutex.lock()
	_cells_cmd = cmd
	_sets.erase("bodies_cells")
	_mutex.unlock()


func _uniform_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	var bindings := range(9)
	if kind.begins_with("bodies"):
		bindings.append_array([9, 10, 11, 17])
		if kind == "bodies_cells":
			bindings.append_array(range(12, 17))
	for b: int in bindings:
		var u := RDUniform.new()
		u.binding = b
		match b:
			0:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				u.add_id(_sampler)
				u.add_id(_tab)
			1:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_lens)
			2:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_ubo)
			3:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if kind == "ends" else RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_ends if kind == "ends" else _ends_in)
			4:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_tex)
			5:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_xt)
			6:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				u.add_id(_sampler)
				u.add_id(_gravtab)
			7:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_cut)
			8:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_floors)
			12, 13, 14:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id({12: _ways, 13: _halves, 14: _cells}[b])
			_:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id({9: _zone, 10: _rays, 11: _nears, 15: _cells_cmd, 16: _cells_n, 17: _near_ways}[b])
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, _shaders[kind], 0)
	return _sets[kind]


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _tex.is_valid() or not _tab.is_valid() or not _gravtab.is_valid():
		return
	if not _pipes.has("bodies_cells"):
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var data := render_data.get_render_scene_data()
	if buffers == null or data == null:
		return
	var views := mini(buffers.get_view_count(), 2)
	var pic := Vector2(buffers.get_internal_size())
	var corr := Projection.create_depth_correction(false)   # PROJECTION_MATRIX as the shaders have it
	_mutex.lock()
	var p := _space.to_byte_array().to_float32_array()
	p.append_array([_tabx.x, _tabx.y, _tabx.z, _tabx.w])
	var lift := _space[2].x
	var in_zone := absf(lift) < _space[1].x    # the floor reaches the curved zone (WormholeSpace.floor_in_zone)
	var gaze := _gaze
	var lens := _lens_bytes
	_lens_bytes = PackedByteArray()
	var things := _lens_cull
	var zone := _zone_bytes
	_zone_bytes = PackedByteArray()
	var bodies := 0 if probe else _zone_n
	var r0 := _r0
	var m := _m
	var slack := GAZE_SLACK * 0.5 * _size.x
	var recentre := _recentre
	_recentre = false
	var tell := _tell
	_tell = false
	_mutex.unlock()
	if not lens.is_empty():
		_rd.buffer_update(_lens, 0, lens.size(), lens)
	if not zone.is_empty():
		_rd.buffer_update(_zone, 0, zone.size(), zone)
	p.append_array(eyes.rows)
	_stamp = _stamp % (1 << 20) + 1
	var w0 := PackedFloat32Array()
	var w1 := PackedFloat32Array()
	var rows := PackedFloat32Array()
	var used := PackedFloat32Array()
	for v in 2:
		var vv := mini(v, views - 1)
		var proj := corr * data.get_view_projection(vv)
		# the ray matrix uses only projection rows x, y and w, as in geo_view_rays
		var ray := Basis(Vector3(proj.x.x, proj.x.y, proj.x.w), Vector3(proj.y.x, proj.y.y, proj.y.w),
				Vector3(proj.z.x, proj.z.y, proj.z.w)).inverse()
		for c in [ray.x, ray.y, ray.z]:
			p.append_array([c.x, c.y, c.z, 0.0])
		p.append_array([0.0, 0.0, 0.0, 1.0])
		# where the eye looks, in pixels from the picture's corner at clip (-1, -1): the gaze's
		# direction (a point at infinity), or the middle if that is not before the eye
		var cg := proj * Vector4(gaze.x, gaze.y, gaze.z, 0.0)
		var at := 0.5 * pic
		if cg.w > 1e-6:
			at = (Vector2(cg.x, cg.y) / cg.w * 0.5 + Vector2(0.5, 0.5)) * pic
		at = at.clamp(Vector2.ZERO, pic)
		# Ignore tracker jitter to keep coarse texels from shimmering in peripheral vision.
		var d := at - _centre[v]
		if recentre:
			_centre[v] = at
		elif d.length() > slack:
			_centre[v] += d * (1.0 - slack / d.length())
		# Align pixel and texel centres in the fovea. An even offset on both axes also
		# preserves the 2 x 2 quads used to filter the floor pattern by its derivatives.
		var g := _centre[v].round().clamp(Vector2.ZERO, pic)
		var c := Vector2(MARGIN + ceilf(_warp_at(g.x, r0, m)), MARGIN + ceilf(_warp_at(g.y, r0, m)))
		c += Vector2(posmod(int(c.x - g.x), 2), posmod(int(c.y - g.y), 2))
		used.append_array([g.x, g.y, r0, m])
		w0.append_array([g.x, g.y, c.x, c.y])
		w1.append_array([r0, m, _n.x, _n.y])
		rows.append_array([g.x, g.y, c.x, c.y, r0, m, _n.x, _n.y, pic.x, pic.y, _stamp, _open(eyes.rows.slice(20 * vv, 20 * vv + 20), lift, things)])
	p.append_array(w0)
	p.append_array(w1)
	p.append_array([pic.x, pic.y, 2.0 if mark else (1.0 if show else 0.0), 1.0 if probe else (-1.0 if alone else 0.0)])
	p.append_array([_room.x, _room.y, _room.z, _room.w])
	p.append_array([_stamp, float(level > 0), 0.0, 0.0])
	var bytes := p.to_byte_array()
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
	# the shader's lists: LIST_ROW groups a row, no rows
	var none := PackedInt32Array([256, 0, 1, 0, 256, 0, 1, 0, 256, 0, 1, 0]).to_byte_array()
	_rd.buffer_update(_cut, 0, none.size(), none)
	if _cells_cmd.is_valid():
		_rd.buffer_clear(_cells_cmd, 4, 4)
	if bodies > 0:
		_rd.buffer_update(_nears, 0, 16, none)
		_rd.buffer_clear(_cells_n, 0, 4)
	_rd.texture_update(_warp, 0, rows.to_byte_array())
	fovea = used
	if tell:
		_tell_level(data.get_view_projection(0), pic)
	# a timestamp orders the GPU's work: what was recorded before it runs before it, what after, after
	_rd.capture_timestamp(TS_BEGIN)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["ends"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("ends"), 0)
	_rd.compute_list_dispatch(cl, 1, 1, 1)
	_rd.compute_list_end()
	_rd.buffer_copy(_ends, _ends_in, 0, 0, 64)
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["table"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("table"), 0)
	_rd.compute_list_dispatch(cl, ceili(XT_N / 64.0), 2 * views, 1)
	if in_zone:
		_rd.compute_list_bind_compute_pipeline(cl, _pipes["zone_floor"])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set("zone_floor"), 0)
		_rd.compute_list_dispatch(cl, ceili(FLOOR_BINS / 63.0), 1, views)
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_TABLE)
	cl = _rd.compute_list_begin()
	var kind := "gravity" if gravity else "floor"
	# a program of its own for a zone wholly above the floor, as at the start: it asks nothing about the floor there and
	# leaves no tile to the passes after it
	var clear := lift >= _space[1].x
	var first := kind + "_clear" if clear else kind
	var marks := "_marks" if show or probe or mark else ""
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[first + marks])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(first), 0)
	for v in views:
		var eye := PackedInt32Array([v, 0, 0, 0]).to_byte_array()
		_rd.compute_list_set_push_constant(cl, eye, eye.size())
		_rd.compute_list_dispatch(cl, ceili(_n.x / 8.0), ceili(_n.y / 8.0), 1)
	_rd.compute_list_end()
	if not clear:
		_dispatch(kind + "_probe", 0)
		_dispatch(kind + "_in_zone", 16, marks)
		_dispatch(kind + "_fill", 32)
	_rd.capture_timestamp(TS_FLOOR)
	if bodies > 0 and _cells_cmd.is_valid():
		_bodies("bodies_rays", Vector3i(ceili(3 * ZONE_BINS / 64.0), views, 1))
		_bodies("bodies_near", Vector3i(ceili(ZONE_BINS / 64.0), bodies, 5 * views))
		_bodies("bodies_ways")
		if worked_out.is_valid():
			worked_out.call("ways")
		_bodies("bodies_cells")
		if worked_out.is_valid():
			worked_out.call("cells")
	_rd.capture_timestamp(TS_END)


## A pass over the tiles another listed (foveation.gdshaderinc's CutTiles).
func _dispatch(kind: String, offset: int, marks := "") -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind + marks])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	_rd.compute_list_dispatch_indirect(cl, _cut, offset)
	_rd.compute_list_end()


## A pass of the bodies in the zone (zone_passes.gdshaderinc): of so many groups, or for the stretches ZONE_NEAR listed.
func _bodies(kind: String, groups := Vector3i.ZERO) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	if groups == Vector3i.ZERO:
		_rd.compute_list_dispatch_indirect(cl, _nears, 0)
	else:
		_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_PASS + kind.trim_prefix("bodies_"))


## From an eye (its row of SpaceEyes) on what the floor's texture shows is all further than this: the floor is as far below it at the
## least, and a way is no shorter than the straight line in R^4 to a body out of the zone (things, _lens_cull).
static func _open(eye: PackedFloat32Array, lift: float, things: PackedVector4Array) -> float:
	var at := eye[16] * Vector3(eye[1], eye[2], eye[3])
	var near := at.z + lift
	for g in range(0, things.size(), 4):
		var x := things[g] - at.x * Vector4.ONE
		var y := things[g + 1] - at.y * Vector4.ONE
		var z := things[g + 2] - at.z * Vector4.ONE
		var reach := things[g + 3] + near * Vector4.ONE
		var nearer := reach * reach - (x * x + y * y + z * z)
		if nearer[nearer.max_axis_index()] > 0.0:
			for k in 4:
				near = minf(near, Vector3(x[k], y[k], z[k]).length() - things[g + 3][k])
	return near


static func _warp_at(r: float, r0: float, m: float) -> float:
	return r if r <= r0 else r0 + asinh(m * (r - r0)) / m


## The log's line: the level in degrees on this headset, along the first eye's picture's width
## from the middle of its projection (Projection's x scale: a share k of half the width is atan(k /
## scale) off its axis).
func _tell_level(proj: Projection, pic: Vector2) -> void:
	if level == 0:
		Journal.line("foveation: off, %dx%d pixels" % [int(pic.x), int(pic.y)])
		return
	var lv: Array = LEVELS[level - 1]
	var sx := proj.x.x
	var across := rad_to_deg(atan((1.0 + proj.z.x) / sx) + atan((1.0 - proj.z.x) / sx))
	Journal.line("foveation: %s, the fovea %.0f deg round where the eyes look, a texel 2 pixels across %.0f deg from it; the picture %.0f deg and %d pixels across; the texture %dx%d texels of %dx%d pixels"
			% [Menu.FOV_LOG[level], rad_to_deg(atan(lv[0] / sx)), rad_to_deg(atan(lv[1] / sx)), across, int(pic.x),
			_n.x, _n.y, int(pic.x), int(pic.y)])
