class_name Foveation
extends CompositorEffect
## Compute the expensive background and tail before the opaque pass so the full-resolution
## meshes can keep their ordinary depth test. The compute shader and the quad share each
## eye's warp through a texture to avoid sampling with the previous frame's gaze.
## See docs/geometry.md, «Фовеация» for the mapping and tools/compare/fovea.py for the check.

# by level (1 weak .. 5 strongest; 0 is off): [r0, the r where a texel spans 2 pixels], in shares
# of half the picture's width
const LEVELS := [[0.30, 0.83], [0.25, 0.65], [0.22, 0.48], [0.175, 0.372], [0.123, 0.255]]
const GAZE_SLACK := 0.03            # share of half the picture's width
const MARGIN := 2                   # texels round the picture's warp: the filter reads one beyond it
const XT_N := int(preload("res://inputs.json").data.layout.GEO_XN)
const FLOOR_FILLS := 32768          # tiles of the floor taken from their first rays, at most (some 4 MB)
const FLOOR_ROWS := 8               # and each one's rows, foveation.gdshaderinc's
const LENS_WORDS := 3               # its LENS_WORDS
const LENS_WINDOWS := Renderer.LENS_MAX + 2   # its LENS_ALL: the bodies and the two suns
const LENS_WINDOW_BYTES := 32 + 8 * 128       # its LensWindow
const LENS_ROOM := 131072           # texels at the outlines of the bodies seen through the lens, in each of three lists at most (5 MB)
const FLOOR_BINS := 2048            # and its spans of the rays' angle off the eye's radial direction
# the GPU timestamps of these passes (RenderingDevice.capture_timestamp): before the eyes, after the
# way out's table, after the floor's texture
const TS_BEGIN := "foveation begin"
const TS_TABLE := "foveation table"
const TS_END := "foveation end"
const HIDERS := 2                   # bodies right before the eyes, at most: what they hide is not worked out (foveation.gdshaderinc's fov_hidden)
const HIDE_TEXELS := 3.0            # the texels inside such a body's outline worked out all the same: the filter's and their neighbours
const LENS_BYTES := (5 * Renderer.LENS_MAX + 1) * 16   # four rows per body, cull groups, counts
const TAIL_RANGES := 2 * (ZoneSections.TAIL_STRIPS + 1)
# Keeping the first four masks with the tile saves image traffic on Frame.
# The scratch image holds one more per 2×2 quad. Even a tile reached by
# every body must fit, so keep any excess in the list too.
const TILE_INLINE := maxi(4, Renderer.BODY_SLOTS - 16)
# Byte offsets in TailArgs: each list of quads has three dispatch words and a count. First the bodies
# along the cylinder, which are cheap and hide some of what is behind them.
const TAIL_PASSES := {"tail_view": -1, "tail_tiles": -1, "tail_quads": 0,
		"tail_cyl": 16, "tail_cubes_cyl": 32, "tail": 48, "tail_cubes": 64}
const TAIL_ARGS := 20
# --copies only. TailArgs after the dispatches: a row per kind of body,
# then a bit per image order per eye and slot. Only the rows need reading back.
const COPY_STRIDE := 48
const ORDER_WORDS := 256
const COPY_HEADER := TAIL_ARGS + 2 * COPY_STRIDE

signal toggled                      # turned on or off (Renderer draws with sample_mats while on)

var level := 0                      # 0: off, else LEVELS' index + 1
var show := false                   # the coarse texels tinted by their size
var probe := false                  # tests: where each texel's pixel is instead of its colour (the top)
var alone := false                  # tests: a ray for every texel of the floor in the zone, none taken from a tile's first
var hiding := true                  # tests: false works out what the bodies before the eyes hide too
var readable := false               # tests: the texture can be read back; set before the level
var count_copies := false           # Bench sets this before _build, never when timing
var gravity := false                # the gravity view's floor (floor_gravity.gdshader)
var sample_mats: Array[ShaderMaterial] = []   # the ones that read the texture (fov_sample.gdshaderinc)
var xr: XRInterface                 # the picture's size; on the desktop (none) target's
var target: Viewport
var gaze_on := false                # the eyes tracked (set_gaze)
var fovea := PackedFloat32Array()   # the last frame's warp, each eye: g's pixel (x, y), r0, m (the tests)
var fov_tex := Texture2DArrayRD.new()
var warp_tex := Texture2DRD.new()

var _rd: RenderingDevice
var _shaders := {}                  # "eyes", "table", "floor", "gravity" -> RID
var _pipes := {}
var _sets := {}
var _ubo: RID
var _eyes: RID                      # the eyes in the space, as their pass writes them, and as the others read them
var _eyes_in: RID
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
var _space := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # prof, prof2, tabx
var _floor := Vector4.ZERO          # (lift, beta, gravity's a, k)
var _gravtab: RID                   # gravity on the fillet
var _lens_bytes := PackedByteArray()   # the lens list as the buffer takes it; empty: sent
var _head := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # head_nl, head_p, head_fr[3]
var _hiders: Array = []             # set_hiders'
var _gaze := Vector3.FORWARD        # where the eyes look, in the head's space
var _recentre := true               # each eye's g where it looks at the next frame, slack or not
var _tell := false                  # the log's line at the next frame
var _centre: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   # each eye's g before rounding (render thread)
var _cut: RID                       # the tiles left to the floor's later passes (foveation.gdshaderinc's CutTiles)
var _floors: RID                    # what the first rays met of the floor there (its FloorFills)
var _lines: RID                     # what each texel's ray meets past the zone (its line_img), as big as _tex
var _lens_edges: RID                # the tiles and texels where the bodies seen through the lens end (its LensEdges)
var _windows: RID                   # where the eyes see the bodies past the zone (its LensWindows)
var _room := Vector4.ZERO           # tiles, parabolas, texels there: what they hold; tiles across
var _tail_set: RID                  # the tail's passes' set 1: ZoneSections' cull image and bodies' rows, and ours (render_tail)
var _tail_key := []                 # what it was made with
var _tail_args: RID                 # TAIL_QUADS' and TAIL's indirect dispatches (foveation.gdshaderinc's TailArgs)
var _tail_data: RID                 # the bodies' views, the tiles and the quads listed (its TailData)
var _tail_picks: RID                # each texel's bodies for TAIL (its pick_img): rg32ui, a layer per eye, every tile's texels
var _tail_tiles := Vector2i.ZERO    # the tiles across and down they were made for
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	enabled = false


## The space and its table (Renderer.upload_space): the shaders' g_prof, g_prof2, g_tabx, g_tab,
## the floor (g_lift, g_beta, g_grav) and gravity's table on the fillet.
func set_space(prof: Vector4, prof2: Vector4, tabx: Vector4, tab: Texture2D, floor_: Vector4, grav: Texture2D) -> void:
	_mutex.lock()
	_space = PackedFloat32Array([prof.x, prof.y, prof.z, prof.w, prof2.x, prof2.y, prof2.z, prof2.w,
			tabx.x, tabx.y, tabx.z, tabx.w])
	var t := RenderingServer.texture_get_rd_texture(tab.get_rid())
	var g := RenderingServer.texture_get_rd_texture(grav.get_rid())
	if t != _tab or g != _gravtab:
		_tab = t
		_gravtab = g
		_sets.clear()
	_floor = floor_
	_mutex.unlock()


## The lens list as Renderer has it: lens_body's rows, lens_cull's and lens_n.
func set_lens(rows: PackedVector4Array, cull: PackedVector4Array, counts: Vector2) -> void:
	# PackedVector4Array already has the shader's vec4 stride (four floats).
	var bytes := rows.to_byte_array()
	bytes.append_array(cull.to_byte_array())
	bytes.append_array(PackedFloat32Array([counts.x, counts.y, 0.0, 0.0]).to_byte_array())
	_mutex.lock()
	_lens_bytes = bytes
	_mutex.unlock()


## Each frame: the head as Renderer.set_head has it.
func set_head(l: float, n: Vector3, hf: PackedVector4Array, head_pos: Vector3) -> void:
	var h := PackedFloat32Array([n.x, n.y, n.z, l, head_pos.x, head_pos.y, head_pos.z, 0.0])
	for v in hf:
		h.append_array([v.x, v.y, v.z, v.w])
	_mutex.lock()
	_head = h
	_mutex.unlock()


## Each frame: the bodies right before the eyes, HIDERS at most, each [from the head to its centre, its three axes (the room's
## axes), half size or radius, whether it is a ball], drawn by a mesh over the floor's quad and hidden by nothing the quad shows.
func set_hiders(bodies: Array) -> void:
	_mutex.lock()
	_hiders = bodies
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
	var was := enabled
	enabled = level > 0
	if enabled != was:
		toggled.emit()
	resize()


## The picture's size changed (Menu.set_eye), or the level: the warp follows, and the texture is
## made again if its size changes.
func resize() -> void:
	if level == 0:
		return
	var size := Vector2i.ONE
	if xr:
		size = Vector2i(xr.get_render_target_size())
	elif target:
		size = Vector2i(target.get_visible_rect().size)
	var half := 0.5 * size.x
	var lv: Array = LEVELS[level - 1]
	_mutex.lock()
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
	for r in [_tex, _warp, _lines]:
		if r.is_valid() and _rd.texture_is_valid(r):
			_rd.free_rid(r)
	for r in [_cut, _floors, _lens_edges]:
		if r.is_valid():
			_rd.free_rid(r)
	var tiles := 2 * ceili(n.x / 8.0) * ceili(n.y / 8.0)
	_room = Vector4(tiles, mini(tiles, FLOOR_FILLS), LENS_ROOM, ceili(n.x / 8.0))
	_lens_edges = _rd.storage_buffer_create(64 + 4 * (LENS_WORDS * tiles + 9 * LENS_ROOM), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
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
	if readable:
		f.usage_bits |= RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	_tex = _rd.texture_create(f, RDTextureView.new())
	f.format = RenderingDevice.DATA_FORMAT_R32_UINT
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_lines = _rd.texture_create(f, RDTextureView.new())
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
	for t in [fov_tex, warp_tex]:
		t.texture_rd_rid = RID()        # each has a texture of its own (RenderingServer's) over ours
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	if _rd == null:
		return
	_mutex.lock()
	# a shader takes its pipelines and uniform sets with it
	for r: RID in _shaders.values() + [_ubo, _eyes, _eyes_in, _tex, _xt, _warp, _sampler, _lens, _cut, _floors, _lens_edges, _lines, _windows, _tail_args, _tail_data, _tail_picks]:
		if r.is_valid():
			_rd.free_rid(r)
	_shaders.clear()
	_pipes.clear()
	_sets.clear()
	_tex = RID()
	_mutex.unlock()


## The compute pipelines: the eyes, the way out's rows and the rays clear of the floor in the zone, then the floor,
## plain or coloured by gravity, everywhere and then in the tiles where it may be met in the curved zone.
func _build() -> void:
	var geo: String = (load("res://shaders/geo.gdshaderinc") as ShaderInclude).code
	var look: String = (load("res://shaders/look.gdshaderinc") as ShaderInclude).code
	var lens: String = (load("res://shaders/lens.gdshaderinc") as ShaderInclude).code
	var zone: String = (load("res://shaders/zone.gdshaderinc") as ShaderInclude).code
	var tail: String = (load("res://shaders/zone_tail.gdshaderinc") as ShaderInclude).code
	var way: String = (load("res://shaders/zone_way.gdshaderinc") as ShaderInclude).code
	var body: String = (load("res://shaders/foveation.gdshaderinc") as ShaderInclude).code
	var layout: String = preload("res://shaders/layout.gdshaderinc").code
	# The cylinder programs share the search but don't carry the fillets' code and registers.
	var defs := {"eyes": "#define EYES\n", "table": "#define TABLE\n", "floor": "", "gravity": "#define GRAVITY\n",
			"floor_clear": "#define FLOOR_CLEAR\n", "gravity_clear": "#define GRAVITY\n#define FLOOR_CLEAR\n",
			"floor_in_zone": "#define FLOOR_IN_ZONE\n", "gravity_in_zone": "#define GRAVITY\n#define FLOOR_IN_ZONE\n",
			"floor_probe": "#define FLOOR_IN_ZONE\n#define FLOOR_PROBE\n", "gravity_probe": "#define GRAVITY\n#define FLOOR_IN_ZONE\n#define FLOOR_PROBE\n",
			"floor_fill": "#define FLOOR_FILL\n", "gravity_fill": "#define GRAVITY\n#define FLOOR_FILL\n", "zone_floor": "#define ZONE_FLOOR\n",
			"lens_windows": "#define LENS_WINDOWS\n", "lens_tiles": "#define LENS_TILES\n", "lens_pairs": "#define LENS_PAIRS\n", "lens_rings": "#define LENS_RINGS\n", "lens_sides": "#define LENS_SIDES\n",
			"floor_edges": "#define LENS_EDGES\n", "gravity_edges": "#define GRAVITY\n#define LENS_EDGES\n",
			"floor_edges_in_zone": "#define LENS_EDGES\n#define FLOOR_IN_ZONE\n", "gravity_edges_in_zone": "#define GRAVITY\n#define LENS_EDGES\n#define FLOOR_IN_ZONE\n",
			"tail_view": "#define TAIL_VIEW\n", "tail_tiles": "#define TAIL_TILES\n", "tail_quads": "#define TAIL_QUADS\n",
			"tail": "#define TAIL\n#define TAIL_CUBES 0\n", "tail_cubes": "#define TAIL\n#define TAIL_CUBES 1\n"}
	for kind: String in ["tail", "tail_cubes"]:
		defs[kind + "_cyl"] = defs[kind] + "#define TAIL_CYLINDER\n"
	for kind: String in defs:
		var src := RDShaderSource.new()
		var inc := geo + "\n" + look + "\n" + (way if kind == "zone_floor" else lens) + ("\n" + zone + "\n" + tail if kind.begins_with("tail") else "")
		if kind.begins_with("tail"):
			defs[kind] += "#define TILE_INLINE %du\n" % TILE_INLINE
			if count_copies:
				defs[kind] += "#define COPY_STRIDE %du\n#define ORDER_WORDS %du\n" % [COPY_STRIDE, ORDER_WORDS]
		src.source_compute = "#version 450\n" + defs[kind] + layout + "\n" + body.replace("#include_geo_and_look", inc)
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("foveation (%s): %s" % [kind, spirv.compile_error_compute])
			return
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
		if kind.trim_suffix("_clear").trim_suffix("_in_zone") in ["floor", "gravity"]:
			# with show and probe (the shader's MARKS): made now, or turning them on would stop a frame
			var on := RDPipelineSpecializationConstant.new()
			on.constant_id = 0
			on.value = true
			_pipes[kind + "_marks"] = _rd.compute_pipeline_create(_shaders[kind], [on])
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(s)
	_ubo = _rd.uniform_buffer_create(464 + 2 * HIDERS * 64)
	_eyes = _rd.storage_buffer_create(192)
	_eyes_in = _rd.uniform_buffer_create(192)
	var x := RDTextureFormat.new()
	x.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	x.width = XT_N
	x.height = 6
	x.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_xt = _rd.texture_create(x, RDTextureView.new())
	_lens = _rd.uniform_buffer_create(LENS_BYTES)
	_windows = _rd.storage_buffer_create(2 * LENS_WINDOWS * LENS_WINDOW_BYTES)


func _uniform_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	for b in 12:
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
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if kind == "eyes" else RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_eyes if kind == "eyes" else _eyes_in)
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
			9:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_lens_edges)
			10:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_lines)
			11:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_windows)
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, _shaders[kind], 0)
	return _sets[kind]


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or level == 0 or not _tex.is_valid() or not _tab.is_valid() or not _gravtab.is_valid():
		return
	if not _pipes.has("floor"):
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var data := render_data.get_render_scene_data()
	if buffers == null or data == null:
		return
	var views := mini(buffers.get_view_count(), 2)
	var pic := Vector2(buffers.get_internal_size())
	var cam := data.get_cam_transform()
	var corr := Projection.create_depth_correction(false)   # PROJECTION_MATRIX as the shaders have it
	_mutex.lock()
	var p := PackedFloat32Array(_space)
	p.append_array(_head)
	var floor_ := _floor
	var in_zone := absf(floor_.x) < _space[4]    # the floor reaches the curved zone (WormholeSpace.floor_in_zone)
	var gaze := _gaze
	var hiders := _hiders if hiding and not probe else []
	var head_pos := Vector3(_head[4], _head[5], _head[6])
	var lens := _lens_bytes
	_lens_bytes = PackedByteArray()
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
	p.append_array([floor_.x, floor_.y, floor_.z, floor_.w])
	for c in [cam.basis.x, cam.basis.y, cam.basis.z]:
		p.append_array([c.x, c.y, c.z, 0.0])
	p.append_array([cam.origin.x, cam.origin.y, cam.origin.z, 1.0])
	var off := PackedFloat32Array()
	var w0 := PackedFloat32Array()
	var w1 := PackedFloat32Array()
	var rows := PackedFloat32Array()
	var used := PackedFloat32Array()
	var hide := PackedFloat32Array()
	for v in 2:
		var vv := mini(v, views - 1)
		var proj := corr * data.get_view_projection(vv)
		# the ray matrix uses only projection rows x, y and w, as in geo_view_rays
		var ray := Basis(Vector3(proj.x.x, proj.x.y, proj.x.w), Vector3(proj.y.x, proj.y.y, proj.y.w),
				Vector3(proj.z.x, proj.z.y, proj.z.w)).inverse()
		for c in [ray.x, ray.y, ray.z]:
			p.append_array([c.x, c.y, c.z, 0.0])
		p.append_array([0.0, 0.0, 0.0, 1.0])
		var eo := data.get_view_eye_offset(vv)
		off.append_array([eo.x, eo.y, eo.z, 0.0])
		hide.append_array(_hide_rows(hiders, head_pos, cam, eo, ray, pic))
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
		rows.append_array([g.x, g.y, c.x, c.y, r0, m, _n.x, _n.y, pic.x, pic.y, 0.0, 0.0])
	p.append_array(off)
	p.append_array(w0)
	p.append_array(w1)
	p.append_array([pic.x, pic.y, 1.0 if show else 0.0, 1.0 if probe else (-1.0 if alone else 0.0)])
	p.append_array([_room.x, _room.y, _room.z, _room.w])
	p.append_array(hide)
	var bytes := p.to_byte_array()
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
	# the shader's lists: LIST_ROW groups a row, no rows
	var none := PackedInt32Array([256, 0, 1, 0, 256, 0, 1, 0, 256, 0, 1, 0]).to_byte_array()
	_rd.buffer_update(_cut, 0, none.size(), none)
	_rd.buffer_update(_lens_edges, 0, 64, none + none)
	_rd.texture_update(_warp, 0, rows.to_byte_array())
	fovea = used
	if tell:
		_tell_level(data.get_view_projection(0), pic)
	# a timestamp orders the GPU's work: what was recorded before it runs before it, what after, after
	_rd.capture_timestamp(TS_BEGIN)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["eyes"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("eyes"), 0)
	_rd.compute_list_dispatch(cl, 1, 1, 1)
	_rd.compute_list_end()
	_rd.buffer_copy(_eyes, _eyes_in, 0, 0, 192)
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["table"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("table"), 0)
	_rd.compute_list_dispatch(cl, ceili(XT_N / 64.0), 2 * views, 1)
	if in_zone:
		_rd.compute_list_bind_compute_pipeline(cl, _pipes["zone_floor"])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set("zone_floor"), 0)
		_rd.compute_list_dispatch(cl, ceili(FLOOR_BINS / 63.0), 1, views)
	# (along with them, as nothing here waits for it)
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["lens_windows"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("lens_windows"), 0)
	_rd.compute_list_dispatch(cl, LENS_WINDOWS, views, 1)
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_TABLE)
	cl = _rd.compute_list_begin()
	var kind := "gravity" if gravity else "floor"
	# a program of its own for a zone wholly above the floor, as at the start: it asks nothing about the floor there and
	# leaves no tile to the passes after it
	var clear := floor_.x >= _space[4]
	var first := kind + "_clear" if clear else kind
	var marks := "_marks" if show or probe else ""
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[first + marks])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(first), 0)
	for v in views:
		var eye := PackedInt32Array([v, 0, 0, 0]).to_byte_array()
		_rd.compute_list_set_push_constant(cl, eye, eye.size())
		_rd.compute_list_dispatch(cl, ceili(_n.x / 8.0), ceili(_n.y / 8.0), 1)
	_rd.compute_list_end()
	if not clear:
		_dispatch(kind + "_probe", _cut, 0)
		_dispatch(kind + "_in_zone", _cut, 16, marks)
		_dispatch(kind + "_fill", _cut, 32)
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["lens_tiles"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("lens_tiles"), 0)
	_rd.compute_list_dispatch(cl, ceili(_room.x / 128.0), 1, views)
	_rd.compute_list_end()
	_dispatch("lens_pairs", _lens_edges, 0)
	# at once: each writes texels of its own
	cl = _rd.compute_list_begin()
	var lists := ["lens_rings", "lens_sides", kind + ("_edges" if clear else "_edges_in_zone")]
	for i in lists.size():
		_rd.compute_list_bind_compute_pipeline(cl, _pipes[lists[i]])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set(lists[i]), 0)
		_rd.compute_list_dispatch_indirect(cl, _lens_edges, 16 * (i + 1))
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_END)


## fov_hidden's rows for an eye: ray from clip to its direction, as the shader has it.
func _hide_rows(hiders: Array, head_pos: Vector3, cam: Transform3D, eye: Vector3, ray: Basis, pic: Vector2) -> PackedFloat32Array:
	var rows := PackedFloat32Array()
	var pixel := 2.0 * maxf(ray.x.length() / pic.x, ray.y.length() / pic.y)     # at most, in radians
	for h: Array in hiders:
		var c: Vector3 = (head_pos + h[0] - cam * eye) * cam.basis      # (its transpose: the camera's axes)
		var size: float = h[4]
		var deep := size                # how far the body reaches along the camera's axis, and at most
		var reach := size
		if not h[5]:
			deep = size * (absf(h[1].dot(cam.basis.z)) + absf(h[2].dot(cam.basis.z)) + absf(h[3].dot(cam.basis.z)))
			reach = sqrt(3.0) * size
		# one that the near plane cuts shows what is behind it
		if -c.z - deep < 1.5 * Main.NEAR:
			continue
		for k in 3:
			var a: Vector3 = h[1 + k] * cam.basis / size
			rows.append_array([a.x, a.y, a.z, -a.dot(c)])
		rows.append_array([HIDE_TEXELS * pixel * (c.length() + reach) / size, 1.0 if h[5] else 0.0, 1.0, 0.0])
	rows.resize(HIDERS * 16)
	return rows


## A pass over the tiles or texels another listed.
func _dispatch(kind: String, args: RID, offset: int, marks := "") -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind + marks])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	_rd.compute_list_dispatch_indirect(cl, args, offset)
	_rd.compute_list_end()


## The tail of the zone's bodies' images into the texture (foveation.gdshaderinc: TAIL_VIEW, TAIL_TILES,
## TAIL_QUADS, TAIL), from ZoneSections' render callback once its IMAGES pass has worked out where each body's
## tail can be seen: cull (its IMAGES' out), bodies (its rows' uniform buffer), the zone's balls and
## cubes, and whether to draw strips. After this frame's texture (this effect's callback runs before ZoneSections'); nothing while
## off or probing.
func render_tail(cull: RID, bodies: RID, counts: Vector2i, views: int, strips: bool) -> void:
	if level == 0 or probe or not _tex.is_valid() or not _pipes.has("tail") or counts == Vector2i.ZERO:
		return
	var tiles := Vector2i(ceili(_n.x / 8.0), ceili(_n.y / 8.0))
	if _tail_tiles != tiles:
		for r in [_tail_args, _tail_data, _tail_picks]:
			if r.is_valid():
				_rd.free_rid(r)
		# TAIL_QUADS' and TAIL's dispatches, and foveation.gdshaderinc's TailData: the bodies' views
		# of both eyes and the bodies' axes (BODY_SLOTS of them, three vec4 and FOV_TAIL_RANGES vec2
		# each), their order (three words a body and two), then a header and the first masks per tile
		# (FOV_TILE_WORDS), and all quads for each of TAIL's four passes. The first texel of each quad
		# holds another mask until TAIL_QUADS writes its bodies.
		var words := COPY_HEADER + 2 * Renderer.BODY_SLOTS * ORDER_WORDS if count_copies else TAIL_ARGS
		_tail_args = _rd.storage_buffer_create(4 * words, PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
		_tail_data = _rd.storage_buffer_create(8 * 2 * Renderer.BODY_SLOTS * (2 * 3 + TAIL_RANGES)
				+ 4 * (3 * Renderer.BODY_SLOTS + 2) + 4 * 2 * tiles.x * tiles.y * (1 + TILE_INLINE + 4 * 16))
		var f := RDTextureFormat.new()
		f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
		f.format = RenderingDevice.DATA_FORMAT_R32G32_UINT
		f.width = 8 * tiles.x
		f.height = 8 * tiles.y
		f.array_layers = 2
		f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		_tail_picks = _rd.texture_create(f, RDTextureView.new())
		_tail_tiles = tiles
	assert(Renderer.BODY_SLOTS <= 32)   # a bit a body of a kind in a texel's word
	var key := [cull, bodies, _tail_args, _tail_data, _tail_picks]
	if _tail_key != key or not _tail_set.is_valid() or not _rd.uniform_set_is_valid(_tail_set):
		var us: Array[RDUniform] = []
		for b in 5:
			var u := RDUniform.new()
			u.binding = b
			u.uniform_type = [RenderingDevice.UNIFORM_TYPE_IMAGE, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,
					RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,
					RenderingDevice.UNIFORM_TYPE_IMAGE][b]
			u.add_id([cull, bodies, _tail_args, _tail_data, _tail_picks][b])
			us.append(u)
		_tail_set = _rd.uniform_set_create(us, _shaders["tail"], 1)
		_tail_key = key
	var pc := PackedInt32Array([counts.x, counts.y, int(strips), 0]).to_byte_array()
	for pipe: String in TAIL_PASSES:
		if (pipe == "tail" or pipe == "tail_cyl") and counts.x == 0:
			continue
		if (pipe == "tail_cubes" or pipe == "tail_cubes_cyl") and counts.y == 0:
			continue
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipes[pipe])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set(pipe), 0)
		_rd.compute_list_bind_uniform_set(cl, _tail_set, 1)
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		match pipe:
			"tail_view":
				_rd.compute_list_dispatch(cl, 1, 1, views)
			"tail_tiles":
				_rd.compute_list_dispatch(cl, ceili(tiles.x * tiles.y / 64.0), 1, views)
			_:
				_rd.compute_list_dispatch_indirect(cl, _tail_args, TAIL_PASSES[pipe])
		_rd.compute_list_end()
		_rd.capture_timestamp(ZoneSections.TS_PASS + pipe)


## On the render thread, after a frame with the tail on. A readback stalls the GPU.
func copy_counts() -> PackedInt32Array:
	if not count_copies or not _tail_args.is_valid():
		return PackedInt32Array()
	return _rd.buffer_get_data(_tail_args, 0, 4 * COPY_HEADER).to_int32_array()


static func _warp_at(r: float, r0: float, m: float) -> float:
	return r if r <= r0 else r0 + asinh(m * (r - r0)) / m


## The log's line: the level in degrees on this headset, along the first eye's picture's width
## from the middle of its projection (Projection's x scale: a share k of half the width is atan(k /
## scale) off its axis).
func _tell_level(proj: Projection, pic: Vector2) -> void:
	var lv: Array = LEVELS[level - 1]
	var sx := proj.x.x
	var across := rad_to_deg(atan((1.0 + proj.z.x) / sx) + atan((1.0 - proj.z.x) / sx))
	Journal.line("foveation: %s, the fovea %.0f deg round where the eyes look, a texel 2 pixels across %.0f deg from it; the picture %.0f deg and %d pixels across; the texture %dx%d texels of %dx%d pixels"
			% [Menu.FOV_LOG[level], rad_to_deg(atan(lv[0] / sx)), rad_to_deg(atan(lv[1] / sx)), across, int(pic.x),
			_n.x, _n.y, int(pic.x), int(pic.y)])
