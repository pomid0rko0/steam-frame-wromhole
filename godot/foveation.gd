class_name Foveation
extends CompositorEffect
## Compute the floor, the sky, what is seen through the curved zone and the bodies in it before the
## opaque pass, into a texture the floor's quad then samples (floor_sample.gdshader), full size or
## coarser away from the gaze. The compute shader and the quad share each eye's warp through a
## texture to avoid sampling with the previous frame's gaze.
## See docs/geometry.md, «Фовеация» for the mapping and tools/compare/fovea.py for the check.

# by level (1 weak .. 5 strongest; 0 is off: a texel a pixel everywhere): [r0, the r where a texel spans 2 pixels], in shares
# of half the picture's width
const LEVELS := [[0.30, 0.83], [0.25, 0.65], [0.22, 0.48], [0.175, 0.372], [0.123, 0.255]]
const GAZE_SLACK := 0.03            # share of half the picture's width
const MARGIN := 2                   # texels round the picture's warp: the filter reads one beyond it
const XT_N := int(preload("res://inputs.json").data.layout.GEO_XN)
const TAB_N := int(preload("res://inputs.json").data.layout.GEO_GN)
# the GPU timestamps of these passes (RenderingDevice.capture_timestamp): before the eyes, after the
# way out's table, after the floor's texture, after the bodies in the zone
const SUBGROUPS := "#extension GL_KHR_shader_subgroup_basic : require\n#extension GL_KHR_shader_subgroup_ballot : require\n#extension GL_KHR_shader_subgroup_arithmetic : require\n"
const PROBES := 11                  # foveation.gdshaderinc's
const PROBED := 32768               # tiles whose first rays have a place, at most (some 17 MB)
const TS_BEGIN := "foveation begin"
const TS_TABLE := "foveation table"
const TS_FLOOR := "foveation floor"
const TS_END := "foveation end"
# within the last: after each of the bodies' passes but the last
const TS_ZONE := ["foveation zone tiles", "foveation zone probe", "foveation zone fill", "foveation zone along", "foveation zone small", "foveation zone limit"]
const LENS_BYTES := (5 * Renderer.LENS_MAX + 1) * 16   # four rows per body, cull groups, counts
const ZONE_BYTES := (4 * Renderer.BODY_SLOTS + 1) * 16  # four rows per body, counts
const ORDER_BYTES := (Renderer.BODY_SLOTS * 7 + 1) * 16   # the bodies in the order of the throat (its ZoneOrder)


var level := 0                      # 0: off, else LEVELS' index + 1
var show := false                   # the coarse texels tinted by their size
var mark := false                   # tests: blue where the ray goes through the curved zone, else black
var probe := false                  # tests: where each texel's pixel is instead of its colour (the top)
var gravity := false                # the gravity view's floor (foveation.gdshaderinc's GRAVITY)
var sample_mat: ShaderMaterial      # the floor's quad's (floor_sample.gdshader): it samples the texture
var xr: XRInterface                 # the picture's size; on the desktop (none) target's
var target: Viewport
var gaze_on := false                # the eyes tracked (set_gaze)
var fovea := PackedFloat32Array()   # the last frame's warp, each eye: g's pixel (x, y), r0, m (the tests)
var fov_tex := Texture2DArrayRD.new()
var warp_tex := Texture2DRD.new()
var tab_tex := Texture2DRD.new()    # the sweep table, for the materials and FieldLines

var _rd: RenderingDevice
var _shaders := {}                  # "eyes", "table", "floor", "gravity" -> RID
var _pipes := {}
var _sweep_set: RID
var _sets := {}
var _ubo: RID
var _eyes: RID                      # the eyes in the space, as their pass writes them, and as the others read them
var _eyes_in: RID
var _tex: RID                       # the colours, rgba16f, a layer per eye
var _xt: RID                        # the way out's rows (foveation.gdshaderinc, xt_img): XT_N x 4, rgba32f
var _warp: RID                      # a row per eye: (g, c), (r0, m, the texels across, down), (the picture's pixels across, down)
var _sampler: RID
var _tab: RID                       # the sweep table (sweep.gdshaderinc), rgba32f
var _swept := false                 # it is this space's
var _shape: RID                     # the sweep's uniform buffer: prof, prof2, tabx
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
var _gaze := Vector3.FORWARD        # where the eyes look, in the head's space
var _recentre := true               # each eye's g where it looks at the next frame, slack or not
var _tell := false                  # the log's line at the next frame
var _centre: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   # each eye's g before rounding (render thread)
var _floors: RID                    # what the first rays met of the floor there (its FloorProbes)
var _cut: RID                       # the tiles left to the floor's second pass (foveation.gdshaderinc's CutTiles)
var _zone: RID                      # the bodies in the zone (foveation.gdshaderinc's ZoneBodies)
var _order: RID                     # the bodies in order, as their pass writes them, and as the others read them (its ZoneOrder)
var _order_in: RID
var _zone_tiles: RID                # and the tiles that may show them (its ZoneTiles)
var _zone_bytes := PackedByteArray()   # the bodies as the buffer takes them; empty: sent
var _zone_n := 0                    # how many
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE


## The space (Renderer.upload_space): the shaders' g_prof, g_prof2, g_tabx, the floor (g_lift, g_beta,
## g_grav) and gravity's table on the fillet. A new shape of the fillets needs a new sweep table
## (sweep.gdshaderinc): worked out before the next picture, on the GPU, so the shape can change with
## every frame.
func set_space(prof: Vector4, prof2: Vector4, tabx: Vector4, floor_: Vector4, grav: Texture2D) -> void:
	_mutex.lock()
	var was := _space
	_space = PackedFloat32Array([prof.x, prof.y, prof.z, prof.w, prof2.x, prof2.y, prof2.z, prof2.w,
			tabx.x, tabx.y, tabx.z, tabx.w])
	for k in [0, 1, 5]:             # rho0, R, u0
		_swept = _swept and was[k] == _space[k]
	var g := RenderingServer.texture_get_rd_texture(grav.get_rid())
	if g != _gravtab:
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


## The bodies in the zone: rows as ZoneBodies takes them, (balls, cubes).
func set_zone(rows: PackedVector4Array, counts: Vector2i) -> void:
	var bytes := rows.to_byte_array()
	bytes.append_array(PackedInt32Array([counts.x, counts.y, 0, 0]).to_byte_array())
	_mutex.lock()
	_zone_bytes = bytes
	_zone_n = counts.x + counts.y
	_mutex.unlock()


## Each frame: the head as Renderer.set_head has it.
func set_head(l: float, n: Vector3, hf: PackedVector4Array, head_pos: Vector3) -> void:
	var h := PackedFloat32Array([n.x, n.y, n.z, l, head_pos.x, head_pos.y, head_pos.z, 0.0])
	for v in hf:
		h.append_array([v.x, v.y, v.z, v.w])
	_mutex.lock()
	_head = h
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
		_r0 = LEVELS[level - 1][0] * half
		_m = sqrt(3.0) / ((LEVELS[level - 1][1] - LEVELS[level - 1][0]) * half)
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
	for r in [_cut, _floors, _zone_tiles]:
		if r.is_valid():
			_rd.free_rid(r)
	var tiles := 2 * ceili(n.x / 8.0) * ceili(n.y / 8.0)
	_floors = _rd.storage_buffer_create(PROBES * 32 * mini(tiles, PROBED))
	_cut = _rd.storage_buffer_create(32 + 4 * tiles, PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_zone_tiles = _rd.storage_buffer_create(96 + 16 * (8 * tiles + 2 * ceili(n.x / 32.0) * ceili(n.y / 32.0)), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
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
	sample_mat.set_shader_parameter("fov_tex", fov_tex)
	sample_mat.set_shader_parameter("fov_warp", warp_tex)


## The compute pipelines: the eyes, the way out's rows, then the floor, plain or coloured by gravity,
## everywhere and then in the tiles where it may be met in the curved zone, and the bodies there.
func _build() -> void:
	assert(Renderer.BODY_SLOTS <= 16)   # 16 bits a piece of the way in a tile (foveation.gdshaderinc, ZoneTiles)
	var geo: String = (load("res://shaders/geo.gdshaderinc") as ShaderInclude).code
	var look: String = (load("res://shaders/look.gdshaderinc") as ShaderInclude).code
	var lens: String = (load("res://shaders/lens.gdshaderinc") as ShaderInclude).code
	var zone: String = (load("res://shaders/zone_rays.gdshaderinc") as ShaderInclude).code
	var body: String = (load("res://shaders/foveation.gdshaderinc") as ShaderInclude).code
	var layout: String = preload("res://shaders/layout.gdshaderinc").code
	var defs := {"eyes": "#define EYES\n", "table": "#define TABLE\n", "floor": "", "gravity": "#define GRAVITY\n",
			"floor_in_zone": "#define FLOOR_IN_ZONE\n", "gravity_in_zone": "#define GRAVITY\n#define FLOOR_IN_ZONE\n",
			"floor_probe": "#define FLOOR_IN_ZONE\n#define FLOOR_PROBE\n", "gravity_probe": "#define GRAVITY\n#define FLOOR_IN_ZONE\n#define FLOOR_PROBE\n",
			"zone_blocks": "#define ZONE_TILES\n#define ZONE_BLOCKS\n", "zone_tiles": "#define ZONE_TILES\n", "zone_probe": "#define ZONE_PROBE\n#define ZONE_FAST\n", "zone_fill": "#define ZONE_FILL\n#define ZONE_FAST\n", "zone_bodies": "#define ZONE_BODIES\n#define ZONE_STEPPED\n",
			"zone_bodies_small": "#define ZONE_BODIES\n#define ZONE_FAST\n",
			"zone_bodies_limit": "#define ZONE_BODIES\n#define ZONE_FAST\n#define ZONE_LIMIT\n",
			"zone_bodies_along": "#define ZONE_BODIES\n#define ZONE_FAST\n#define ZONE_CYLINDER\n"}
	defs["sweep"] = ""
	for kind: String in defs:
		var src := RDShaderSource.new()
		var inc := geo + "\n" + look + "\n" + (zone if kind.begins_with("zone") or kind == "eyes" else lens)
		src.source_compute = "#version 450\n" + SUBGROUPS + defs[kind] + layout + "\n" + body.replace("#include_geo_and_look", inc)
		if kind == "sweep":
			src.source_compute = "#version 450\n" + layout + "\n" + (load("res://shaders/sweep.gdshaderinc") as ShaderInclude).code
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("foveation (%s): %s" % [kind, spirv.compile_error_compute])
			return
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(s)
	_ubo = _rd.uniform_buffer_create(448)
	_eyes = _rd.storage_buffer_create(192)
	_eyes_in = _rd.uniform_buffer_create(192)
	var x := RDTextureFormat.new()
	x.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	x.width = XT_N
	x.height = 4
	x.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_xt = _rd.texture_create(x, RDTextureView.new())
	x.width = 2 * TAB_N + 1
	x.height = TAB_N + 1
	x.usage_bits |= RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_tab = _rd.texture_create(x, RDTextureView.new())
	tab_tex.texture_rd_rid = _tab
	_shape = _rd.uniform_buffer_create(48)
	var a := RDUniform.new()
	a.binding = 0
	a.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	a.add_id(_shape)
	var t := RDUniform.new()
	t.binding = 1
	t.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	t.add_id(_tab)
	_sweep_set = _rd.uniform_set_create([a, t], _shaders["sweep"], 0)
	_lens = _rd.uniform_buffer_create(LENS_BYTES)
	_zone = _rd.uniform_buffer_create(ZONE_BYTES)
	_order = _rd.storage_buffer_create(ORDER_BYTES)
	_order_in = _rd.uniform_buffer_create(ORDER_BYTES)


func _uniform_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	for b: int in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12]:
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
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_zone)
			9:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_zone_tiles)
			11:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_floors)
			12:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if kind == "eyes" else RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_order if kind == "eyes" else _order_in)
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, _shaders[kind], 0)
	return _sets[kind]


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _tex.is_valid() or not _tab.is_valid() or not _gravtab.is_valid():
		return
	if not _pipes.has("zone_bodies"):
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
	var swept := _swept
	_swept = true
	p.append_array(_head)
	var floor_ := _floor
	var gaze := _gaze
	var lens := _lens_bytes
	_lens_bytes = PackedByteArray()
	var zone := _zone_bytes
	_zone_bytes = PackedByteArray()
	var zone_n := _zone_n
	var r0 := _r0
	var m := _m
	var slack := GAZE_SLACK * 0.5 * _size.x
	var recentre := _recentre
	_recentre = false
	var tell := _tell
	_tell = false
	_mutex.unlock()
	if not swept:
		_rd.buffer_update(_shape, 0, 48, p.slice(0, 12).to_byte_array())
	if not lens.is_empty():
		_rd.buffer_update(_lens, 0, lens.size(), lens)
	if not zone.is_empty():
		_rd.buffer_update(_zone, 0, zone.size(), zone)
	p.append_array([floor_.x, floor_.y, floor_.z, floor_.w])
	for c in [cam.basis.x, cam.basis.y, cam.basis.z]:
		p.append_array([c.x, c.y, c.z, 0.0])
	p.append_array([cam.origin.x, cam.origin.y, cam.origin.z, 1.0])
	var off := PackedFloat32Array()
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
		var eo := data.get_view_eye_offset(vv)
		off.append_array([eo.x, eo.y, eo.z, 0.0])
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
	p.append_array([pic.x, pic.y, 2.0 if mark else (1.0 if show else 0.0), 1.0 if probe else 0.0])
	var bytes := p.to_byte_array()
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
	var none := PackedInt32Array([256, 0, 1, 0]).to_byte_array()      # the shader's LIST_ROW a row, no rows
	_rd.buffer_update(_cut, 0, none.size(), none)
	_rd.buffer_update(_zone_tiles, 0, 96, none + none + none + none + PackedInt32Array([0, 1, 1, 0]).to_byte_array() + none)
	_rd.buffer_clear(_order, ORDER_BYTES - 16, 16)
	var groups := PackedInt32Array([0, 1, 1, 0]).to_byte_array()
	_rd.buffer_update(_cut, 16, groups.size(), groups)
	_rd.texture_update(_warp, 0, rows.to_byte_array())
	fovea = used
	if tell:
		_tell_level(data.get_view_projection(0), pic)
	# a timestamp orders the GPU's work: what was recorded before it runs before it, what after, after
	_rd.capture_timestamp(TS_BEGIN)
	var cl := _rd.compute_list_begin()
	if not swept:
		_rd.compute_list_bind_compute_pipeline(cl, _pipes["sweep"])
		_rd.compute_list_bind_uniform_set(cl, _sweep_set, 0)
		_rd.compute_list_dispatch(cl, ceili((2 * TAB_N + 1) / 64.0), 1, 1)
		_rd.compute_list_add_barrier(cl)
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["eyes"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("eyes"), 0)
	_rd.compute_list_dispatch(cl, 1, 1, 1)
	_rd.compute_list_end()
	_rd.buffer_copy(_eyes, _eyes_in, 0, 0, 192)
	_rd.buffer_copy(_order, _order_in, 0, 0, ORDER_BYTES)
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["table"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("table"), 0)
	_rd.compute_list_dispatch(cl, ceili(XT_N / 64.0), 2 * views, 1)
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_TABLE)
	cl = _rd.compute_list_begin()
	var kind := "gravity" if gravity else "floor"
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	_rd.compute_list_dispatch(cl, ceili(_n.x / 8.0), ceili(_n.y / 8.0), views)
	_rd.compute_list_end()
	_dispatch(kind + "_probe", _cut, 16)
	_dispatch(kind + "_in_zone", _cut, 0)
	_rd.capture_timestamp(TS_FLOOR)
	if zone_n > 0:
		cl = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipes["zone_blocks"])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set("zone_blocks"), 0)
		_rd.compute_list_dispatch(cl, ceili(ceili(_n.x / 32.0) * ceili(_n.y / 32.0) / 64.0), 1, views)
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _pipes["zone_tiles"])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set("zone_tiles"), 0)
		_rd.compute_list_dispatch(cl, ceili(ceili(_n.x / 8.0) * ceili(_n.y / 8.0) / 64.0), 1, views)
		_rd.compute_list_end()
		_rd.capture_timestamp(TS_ZONE[0])
		_dispatch("zone_probe", _zone_tiles, 64)
		_rd.capture_timestamp(TS_ZONE[1])
		_dispatch("zone_fill", _zone_tiles, 80)
		_rd.capture_timestamp(TS_ZONE[2])
		_dispatch("zone_bodies_along", _zone_tiles, 0)
		_rd.capture_timestamp(TS_ZONE[3])
		_dispatch("zone_bodies_small", _zone_tiles, 16)
		_rd.capture_timestamp(TS_ZONE[4])
		_dispatch("zone_bodies_limit", _zone_tiles, 32)
		_rd.capture_timestamp(TS_ZONE[5])
		_dispatch("zone_bodies", _zone_tiles, 48)
	_rd.capture_timestamp(TS_END)


## A pass over the tiles another listed.
func _dispatch(kind: String, args: RID, offset: int) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	_rd.compute_list_dispatch_indirect(cl, args, offset)
	_rd.compute_list_end()


static func _warp_at(r: float, r0: float, m: float) -> float:
	return r if r <= r0 else r0 + asinh(m * (r - r0)) / m


## The log's line: the level in degrees on this headset, along the first eye's picture's width
## from the middle of its projection (Projection's x scale: a share k of half the width is atan(k /
## scale) off its axis).
func _tell_level(proj: Projection, pic: Vector2) -> void:
	if level == 0:
		print("foveation: off, %dx%d pixels" % [int(pic.x), int(pic.y)])
		return
	var lv: Array = LEVELS[level - 1]
	var sx := proj.x.x
	var across := rad_to_deg(atan((1.0 + proj.z.x) / sx) + atan((1.0 - proj.z.x) / sx))
	print("foveation: %s, the fovea %.0f deg round where the eyes look, a texel 2 pixels across %.0f deg from it; the picture %.0f deg and %d pixels across; the texture %dx%d texels of %dx%d pixels"
			% [Menu.FOV_LOG[level], rad_to_deg(atan(lv[0] / sx)), rad_to_deg(atan(lv[1] / sx)), across, int(pic.x),
			_n.x, _n.y, int(pic.x), int(pic.y)])
