class_name ZoneSections
extends CompositorEffect
## Prepare per-eye data before the opaque pass. All images of a body share section
## nodes for that eye, so compute them once. The path table also amortizes the ray
## search across vertices. Inside the cylinder the unrolled path is cheaper directly.
## See docs/geometry.md, «Предметы в кривой зоне» for the method and
## shaders/zone_sections.gdshaderinc for the pass inputs and texture layouts.
##
## Keep the eyes in sync with the vertex shaders by using the render camera (geo_eye).
## The indirect draw lists split meshes into runs of columns so the front of a ring can
## fill the view without paying to draw the back. Precomputing field-line vertices
## also avoids repeating their path search during tile binning.

const BODY_ROWS := 4 * Renderer.BODY_SLOTS
# the GPU timestamps of this pass (RenderingDevice.capture_timestamp), before and after it: the
# nodes' and tables' part of the frame's GPU time (frame_rate.gd)
const TS_BEGIN := "zone nodes begin"
const TS_END := "zone nodes end"
# and after each of its passes, this and the pass's name ("lines", "line_lists", "images", "ball", the
# cube's passes, "cube", "paths", "sizes", "ribbons", "lists", Foveation.TAIL_PASSES): what each costs
# (frame_rate.gd, bench.gd)
const TS_PASS := "zone pass "
const CULL_PX := 0.25               # an image thinner across than this share of a pixel is not drawn
const LAYOUT: Dictionary = preload("res://inputs.json").data.layout
const PLAN_ROWS := 4                # plan_img's rows a cube
const CUBE_SPANS := int(LAYOUT.ZC_SPANS)
const PLAN_W := (1 + int(LAYOUT.ZC_ITEMS) / 4) * CUBE_SPANS   # part counts then four items per texel
const COL_W := int(LAYOUT.ZC_ITEMS) / 2                      # two items per column texel
const CUBE_PASSES := ["cube_edges", "cube_spans", "cube_columns"]
const PATH_N := Vector2i(int(LAYOUT.ZONE_PL), int(LAYOUT.ZONE_PQ))   # nodes along l and q
const TAIL_STRIPS := int(LAYOUT.TAIL_STRIPS)     # the tail's strips a side at most before the band
const TAIL_TEXELS := 5 + TAIL_STRIPS + 1   # cull_tex's texels after a body's images': the tail's view of it (IMAGES)

var tex := Texture2DArrayRD.new()   # the nodes (zone_sections.gdshaderinc's out), for the zone's materials
var cull_tex := Texture2DArrayRD.new()   # which images are drawn (IMAGES' out), for them too
var path_tex := Texture2DArrayRD.new()   # the bodies' tables of the ways from the eyes (PATHS' out), for them too
var list_tex := Texture2DRD.new()   # the zone meshes' lists and the bodies' rows (LISTS' out), for them too
const PIECES := 8                   # subdivisions across the full set of columns (SIZES)
var ribbon_tex := Texture2DArrayRD.new()   # a cube's thin image's ribbon: row indices for both ends and the nearest node (RIBBONS)
var line_tex := Texture2DRD.new()   # the field lines' vertices in the views (LINES' out: a vertex a texel, a row a chunk), for their material
var line_data_tex := Texture2DRD.new()   # and their colours and ways inside (Renderer.line_chunks' data: a row a chunk)
var line_list_tex := Texture2DRD.new()   # and the chunks' images drawn (LINE_LISTS' out: texel k (chunk, image))

var _rd: RenderingDevice
var _shaders := {}                  # "ball", "cube" -> RID
var _pipes := {}
var _sets := {}
var _ubo: RID                       # Params
var _bodies: RID                    # Bodies
var _tex: RID
var _cull: RID                      # images, the tail, then the visible pieces per image, a layer per eye
var _path: RID                      # (PATH_N.y + 1) x slots * PATH_N.x, a layer per eye
var _plan: RID                      # the cube passes' plan (PLAN_ROWS rows a cube, a layer per eye)
var _col: RID                       # the cubes' columns' corners (COL_W x cubes * (columns + 1), a layer per eye)
var _sampler: RID
var _tab: RID                       # the sweep table's RD texture (geo.gdshaderinc's g_tab, for PATHS)
var _grid := Vector4.ZERO           # columns, the fine mesh's rows, the coarse mesh's, a slot's rows
var _space := PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO])   # WormholeSpace.numbers
var _tabx := Vector4.ZERO           # the sweep table's axes
var _head := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # head_nl, head_p, head_fr[3]
var _bodies_bytes := PackedByteArray()   # set_bodies' rows as the buffer takes them; empty: sent
var _counts := Vector2i.ZERO        # balls and cubes in the zone
var _list: RID                      # list_tex's (a row a list, then the bodies' rows)
var _cmds: Array[RID] = []          # the zone meshes' draw commands (Renderer: set_commands)
var _list_set: RID                  # LISTS' set 1: _list and _cmds
var _sizes_set: RID                 # SIZES' set 1: the bodies' tables (_path) to sample
var _ribbon: RID                    # ribbon_tex's: (columns + 1) x images * cubes, a layer per eye
var _ribbon_set: RID                # RIBBONS' set 1: _path to sample, _ribbon
var _line_in: RID                   # the field lines' vertices (set_lines)
var _line_out: RID                  # line_tex's
var _line_set: RID                  # LINES' set 1: the two
var _line_data: RID                 # line_data_tex's
var _line_list: RID                 # line_list_tex's
var _line_cmd: RID                  # the lines' draw command (Renderer's MultiMesh)
var _line_list_set: RID             # LINE_LISTS' set 1: _line_out, _line_list, _line_cmd
var _line_n := 0                    # their chunks
var _line_images := 0               # their images
var _lines_on := false              # shown: LINES runs
var _mutex := Mutex.new()
# the tail of the bodies' images under foveation (Foveation.render_tail): Renderer's foveation, whether
# the tail is drawn (Renderer.tail_shown) and how (tail_strips)
var foveation: Foveation
var tail_on := true
var tail_strips := true


## Mesh instances each span the same number of column intervals. A thin mesh samples
## every other or every fourth column, so it needs fewer instances (LISTS).
static func pieces(k: int) -> int:
	return int(PIECES * Renderer.ZONE_LODS[k][1] / Renderer.ZONE_AZIMUTHS[Renderer.ZONE_LODS[k][0]])


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	enabled = true


## The meshes (Renderer._zone_mesh): columns, the fine and the coarse mesh's rows (the same for
## balls and cubes). Once, before the first frame.
func setup(columns: int, fine_rows: int, coarse_rows: int) -> void:
	var slot_rows := fine_rows + coarse_rows + 2
	assert(columns <= 64 and columns % PIECES == 0 and slot_rows <= 64)
	assert(2 + TAIL_STRIPS <= 64)   # IMAGES group zero, before the ball columns
	_grid = Vector4(columns, fine_rows, coarse_rows, slot_rows)
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	_build()
	var f := RDTextureFormat.new()
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	f.width = 2 * (columns + 1)
	f.height = Renderer.BODY_SLOTS * (slot_rows + 2)   # the ball columns and bounds, after all nodes
	f.array_layers = 2
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_tex = _rd.texture_create(f, RDTextureView.new())
	tex.texture_rd_rid = _tex
	# no image drawn until the pass has said which: a texel of noughts is no body's
	var c := RDTextureFormat.new()
	c.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	c.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	c.width = maxi(2 * Renderer.ZONE_IMAGES + TAIL_TEXELS, 4 + Renderer.BODY_SLOTS)
	c.height = Renderer.BODY_SLOTS + 1   # last row: eye, view axes, then the cubes' third axes
	c.array_layers = 2
	c.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var zero := PackedByteArray()
	zero.resize(16 * c.width * c.height)
	_cull = _rd.texture_create(c, RDTextureView.new(), [zero, zero])
	cull_tex.texture_rd_rid = _cull
	var p := RDTextureFormat.new()
	p.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	p.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	p.width = PATH_N.y + 1
	p.height = Renderer.BODY_SLOTS * PATH_N.x
	p.array_layers = 2
	p.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_path = _rd.texture_create(p, RDTextureView.new())
	path_tex.texture_rd_rid = _path
	var rb := RDTextureFormat.new()
	rb.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	# Only coarse row indices, all exact in half precision even for a full pool of cubes.
	rb.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	rb.width = columns + 1
	rb.height = Renderer.BODY_SLOTS * Renderer.ZONE_IMAGES
	rb.array_layers = 2
	rb.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_ribbon = _rd.texture_create(rb, RDTextureView.new())
	ribbon_tex.texture_rd_rid = _ribbon
	var li := RDTextureFormat.new()
	li.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	li.width = maxi(Renderer.BODY_SLOTS * Renderer.ZONE_IMAGES * PIECES, BODY_ROWS)
	li.height = Renderer.ZONE_LODS.size() + 1
	li.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_list = _rd.texture_create(li, RDTextureView.new())
	list_tex.texture_rd_rid = _list
	for k in 2:
		var q := RDTextureFormat.new()
		q.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
		q.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
		q.width = maxi(PLAN_W, 2 * (columns + 1)) if k == 0 else COL_W
		q.height = Renderer.BODY_SLOTS * (PLAN_ROWS if k == 0 else columns + 1)
		q.array_layers = 2
		q.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		var rid := _rd.texture_create(q, RDTextureView.new())
		if k == 0:
			_plan = rid
		else:
			_col = rid


## The throat's sweep table and its numbers, as Foveation takes them.
func set_tables(tabx: Vector4, tab: Texture2D) -> void:
	_mutex.lock()
	_tabx = tabx
	_tab = RenderingServer.texture_get_rd_texture(tab.get_rid())
	_sets.clear()
	_mutex.unlock()


func set_space(numbers: PackedVector4Array) -> void:
	_mutex.lock()
	_space = numbers
	_mutex.unlock()


## Each frame: the head as Renderer.set_head has it.
func set_head(l: float, n: Vector3, hf: PackedVector4Array, head_pos: Vector3) -> void:
	var h := PackedFloat32Array([n.x, n.y, n.z, l, head_pos.x, head_pos.y, head_pos.z, 0.0])
	for v in hf:
		h.append_array([v.x, v.y, v.z, v.w])
	_mutex.lock()
	_head = h
	_mutex.unlock()


## The gravity view's field lines in chunks (Renderer.line_chunks: n chunks of LINE_CV vertices,
## each vertex's point and its data for the vertex shader), drawn in images images by the draw
## command cmd (its MultiMesh's: Renderer.line_mesh, drawn indirect), whose instance count
## LINE_LISTS writes; for LINES, LINE_LISTS and their textures. On the main thread, when they are
## built.
func set_lines(chunks: Dictionary, images: int, cmd: RID) -> void:
	if _rd == null:
		return
	var n: int = chunks.n
	var cv: int = Renderer.LINE_CV
	var rows := maxi(n, 1)     # one row per chunk, including storage for an empty list
	var verts := rows * cv
	var fin: PackedFloat32Array = chunks.in
	fin.resize(4 * verts)
	var fdata: PackedFloat32Array = chunks.data
	fdata.resize(12 * verts)
	var t := RDTextureFormat.new()
	t.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	t.width = 2 * images * cv
	t.height = rows
	t.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var d := RDTextureFormat.new()
	d.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	d.width = 3 * cv
	d.height = rows
	d.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var li := RDTextureFormat.new()
	li.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	li.width = images
	li.height = rows
	li.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var bytes := fin.to_byte_array()
	var line_in := _rd.storage_buffer_create(bytes.size(), bytes)
	var line_out := _rd.texture_create(t, RDTextureView.new())
	var line_data := _rd.texture_create(d, RDTextureView.new(), [fdata.to_byte_array()])
	var line_list := _rd.texture_create(li, RDTextureView.new())
	_mutex.lock()
	var old := [_line_out, _line_data, _line_list, _line_in]
	_line_in = line_in
	_line_out = line_out
	_line_data = line_data
	_line_list = line_list
	_line_cmd = cmd
	_line_set = RID()
	_line_list_set = RID()
	_line_n = n
	_line_images = images
	_mutex.unlock()
	# the textures before: each Texture2DRD's own (RenderingServer's) goes with it, then the buffer
	line_tex.texture_rd_rid = line_out
	line_data_tex.texture_rd_rid = line_data
	line_list_tex.texture_rd_rid = line_list
	for r: RID in old.slice(0, 3):
		if r.is_valid() and _rd.texture_is_valid(r):
			_rd.free_rid(r)
	if old[3].is_valid():
		_rd.free_rid(old[3])


## Whether the field lines are shown (LINES runs only then).
func set_lines_shown(on: bool) -> void:
	_mutex.lock()
	_lines_on = on
	_mutex.unlock()


## The zone meshes' draw commands (RenderingServer.multimesh_get_command_buffer_rd_rid: Renderer's
## ZONE_LODS, once for the general program and once for the cylinder). LISTS assigns each list
## to one program only. Both eyes and all nodes drawn must be inside to use the cylinder.
func set_commands(cmds: Array[RID]) -> void:
	_mutex.lock()
	_cmds = cmds
	_list_set = RID()
	_mutex.unlock()


## The bodies in the zone (Renderer.set_objects), four rows a slot: centre C, axes E1, E2 (R^4), and
## (radius or half size, colour). The first counts.x are balls, then counts.y cubes.
func set_bodies(rows: PackedVector4Array, counts: Vector2i) -> void:
	var bytes := rows.to_byte_array()
	_mutex.lock()
	_bodies_bytes = bytes
	_counts = counts
	_mutex.unlock()


func _build() -> void:
	var geo: String = (load("res://shaders/geo.gdshaderinc") as ShaderInclude).code
	var zone: String = (load("res://shaders/zone.gdshaderinc") as ShaderInclude).code
	var cube: String = (load("res://shaders/zone_cube.gdshaderinc") as ShaderInclude).code
	var tail: String = (load("res://shaders/zone_tail.gdshaderinc") as ShaderInclude).code
	var body: String = (load("res://shaders/zone_sections.gdshaderinc") as ShaderInclude).code
	var layout: String = preload("res://shaders/layout.gdshaderinc").code
	body = body.replace("#include_zone_params", (load("res://shaders/zone_params.gdshaderinc") as ShaderInclude).code)
	body = body.replace("#include_geo_and_zone", geo + "\n" + zone + "\n" + cube + "\n" + tail)
	# Give LISTS the grouping the renderer uses, including the meshes with fewer columns.
	var groups := PackedStringArray()
	for k in Renderer.ZONE_LODS.size():
		assert(pieces(k) > 0 and PIECES % pieces(k) == 0)
		groups.append(str(int(PIECES / pieces(k))))
	var defs := "#define ZS_PIECES %d\n#define ZS_GROUPS int[](%s)\n" % [PIECES, ", ".join(groups)]
	defs += "#define PLAN_ROWS %d\n" % PLAN_ROWS
	for kind in ["ball", "cube", "images", "sizes", "ribbons", "lists", "paths", "lines", "line_lists"] + CUBE_PASSES:
		var src := RDShaderSource.new()
		src.source_compute = "#version 450\n#define %s\n" % kind.to_upper() + defs + layout + "\n" + body
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("zone_sections (%s): %s" % [kind, spirv.compile_error_compute])
			return
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	# PATHS reads the sweep table between its texels, as the materials do (geo_uniforms.gdshaderinc): by the
	# nearest one the ways to a body near the zone's edge are off by over 2 mrad, two pixels in the headset
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(s)
	_ubo = _rd.uniform_buffer_create(416)
	_bodies = _rd.uniform_buffer_create(16 * BODY_ROWS)


## Everything this made on the GPU, as the app exits (Foveation.release).
func release() -> void:
	enabled = false
	for t in [tex, cull_tex, path_tex, list_tex, ribbon_tex, line_tex, line_data_tex, line_list_tex]:
		t.texture_rd_rid = RID()
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	if _rd == null:
		return
	_mutex.lock()
	for r: RID in _shaders.values() + [_ubo, _bodies, _tex, _cull, _path, _plan, _col, _sampler, _list, _ribbon,
			_line_in, _line_out, _line_data, _line_list]:
		if r.is_valid():
			_rd.free_rid(r)
	_shaders.clear()
	_pipes.clear()
	_sets.clear()
	_mutex.unlock()


func _uniform_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	for b in 8:
		var u := RDUniform.new()
		u.binding = b
		match b:
			0:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				u.add_id(_sampler)
				u.add_id(_tab)
			1:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_ubo)
			2:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_bodies)
			3:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_tex)
			4:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_cull)
			5:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_path)
			6:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_plan)
			7:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_col)
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, _shaders[kind], 0)
	return _sets[kind]


## SIZES' set 1: the bodies' tables to sample, as the vertex shader does.
func _sizes_set_rid() -> RID:
	if _sizes_set.is_valid() and _rd.uniform_set_is_valid(_sizes_set):
		return _sizes_set
	var u := RDUniform.new()
	u.binding = 0
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.add_id(_sampler)
	u.add_id(_path)
	_sizes_set = _rd.uniform_set_create([u], _shaders["sizes"], 1)
	return _sizes_set


## RIBBONS' set 1: the bodies' tables to sample, as the vertex shader does, and its out.
func _ribbon_set_rid() -> RID:
	if _ribbon_set.is_valid() and _rd.uniform_set_is_valid(_ribbon_set):
		return _ribbon_set
	var u := RDUniform.new()
	u.binding = 0
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.add_id(_sampler)
	u.add_id(_path)
	var o := RDUniform.new()
	o.binding = 1
	o.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	o.add_id(_ribbon)
	_ribbon_set = _rd.uniform_set_create([u, o], _shaders["ribbons"], 1)
	return _ribbon_set


## LINES' set 1 (the lines' vertices and its out), made when they change.
func _line_set_rid() -> RID:
	if _line_set.is_valid() and _rd.uniform_set_is_valid(_line_set):
		return _line_set
	var a := RDUniform.new()
	a.binding = 0
	a.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	a.add_id(_line_in)
	var b := RDUniform.new()
	b.binding = 1
	b.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	b.add_id(_line_out)
	_line_set = _rd.uniform_set_create([a, b], _shaders["lines"], 1)
	return _line_set


## LINE_LISTS' set 1 (the lines' places in the view, its list and the draw command), made when they change.
func _line_list_set_rid() -> RID:
	if _line_list_set.is_valid() and _rd.uniform_set_is_valid(_line_list_set):
		return _line_list_set
	var us: Array[RDUniform] = []
	for b in 3:
		var u := RDUniform.new()
		u.binding = b
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if b == 2 else RenderingDevice.UNIFORM_TYPE_IMAGE
		u.add_id([_line_out, _line_list, _line_cmd][b])
		us.append(u)
	_line_list_set = _rd.uniform_set_create(us, _shaders["line_lists"], 1)
	return _line_list_set


## LISTS' set 1 (its list image and the draw commands), made when the commands are there; false if not.
func _lists_set() -> bool:
	if _list_set.is_valid() and _rd.uniform_set_is_valid(_list_set):
		return true
	_mutex.lock()
	var cmds := _cmds.duplicate()
	_mutex.unlock()
	if cmds.size() != 2 * Renderer.ZONE_LODS.size() or cmds.any(func(r: RID) -> bool: return not r.is_valid()):
		return false
	var us: Array[RDUniform] = []
	var u := RDUniform.new()
	u.binding = 0
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.add_id(_list)
	us.append(u)
	for k in cmds.size():
		var b := RDUniform.new()
		b.binding = 1 + k
		b.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		b.add_id(cmds[k])
		us.append(b)
	_list_set = _rd.uniform_set_create(us, _shaders["lists"], 1)
	return _list_set.is_valid()


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _tex.is_valid() or not _tab.is_valid() or not _pipes.has("cube_columns"):
		return
	_mutex.lock()
	var counts := _counts
	var bodies := _bodies_bytes
	_bodies_bytes = PackedByteArray()
	var p := _space.to_byte_array().to_float32_array()
	p.append_array([_tabx.x, _tabx.y, _tabx.z, _tabx.w])
	p.append_array(_head)
	var lines := _lines_on and _line_out.is_valid() and _line_cmd.is_valid()
	var line_n := _line_n
	var line_images := _line_images
	_mutex.unlock()
	if counts != Vector2i.ZERO and not bodies.is_empty():
		_rd.buffer_update(_bodies, 0, bodies.size(), bodies)
	if counts == Vector2i.ZERO and not lines:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var data := render_data.get_render_scene_data()
	if buffers == null or data == null:
		return
	var views := mini(buffers.get_view_count(), 2)
	var cam := data.get_cam_transform()
	for c in [cam.basis.x, cam.basis.y, cam.basis.z]:
		p.append_array([c.x, c.y, c.z, 0.0])
	p.append_array([cam.origin.x, cam.origin.y, cam.origin.z, 1.0])
	for v in 2:
		var eo := data.get_view_eye_offset(mini(v, views - 1))
		p.append_array([eo.x, eo.y, eo.z, 0.0])
	# a pixel's angle at the middle of each eye's picture: the frustum's tangents across over its pixels
	var size := Vector2(buffers.get_internal_size())
	var px := PackedFloat32Array()
	for v in 2:
		var proj := data.get_view_projection(mini(v, views - 1))
		px.append(minf(absf(2.0 / (proj.x.x * size.x)), absf(2.0 / (proj.y.y * size.y))))   # y may be flipped
	p.append_array([px[0], px[1], CULL_PX, 0.0])
	for v in 2:
		var proj := data.get_view_projection(mini(v, views - 1))
		for c in [proj.x, proj.y, proj.z, proj.w]:
			p.append_array([c.x, c.y, c.z, c.w])
	p.append_array([size.x, size.y, 0.0, 0.0])
	var bytes := p.to_byte_array()
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
	var columns := int(_grid.x) + 1
	_rd.capture_timestamp(TS_BEGIN)
	var pcb := PackedFloat32Array([_grid.x, _grid.y, _grid.z, _grid.w]).to_byte_array()
	if lines:
		# An empty field still writes zero to the indirect draw count.
		if line_n > 0:
			var npc := pcb.duplicate()
			npc.append_array(PackedInt32Array([line_n * Renderer.LINE_CV, 0, 0, 0]).to_byte_array())
			_pass("lines", npc, int(ceil(line_n * Renderer.LINE_CV / 64.0)), line_images, views)
		var mpc := PackedFloat32Array([views, 0.0, 0.0, 0.0]).to_byte_array()
		mpc.append_array(PackedInt32Array([line_n, line_images, 0, 0]).to_byte_array())
		_pass("line_lists", mpc, 1, 1, 1)
	if counts == Vector2i.ZERO:
		_rd.capture_timestamp(TS_END)
		return
	var ipc := pcb.duplicate()
	ipc.append_array(PackedInt32Array([counts.x, counts.y, 0, 0]).to_byte_array())
	# Group zero prepares the strips and ball columns independently of the image searches.
	_pass("images", ipc, 1 + int(ceil(Renderer.ZONE_IMAGES / 32.0)), counts.x + counts.y, views)
	if counts.x > 0:
		_pass("ball", ipc, columns, counts.x, views)
	# a cube's passes, each on the one before (zone_sections.gdshaderinc), then its nodes
	if counts.y > 0:
		_pass("cube_edges", ipc, 1, counts.y, views)
		_pass("cube_spans", ipc, CUBE_SPANS, counts.y, views)
		_pass("cube_columns", ipc, int(ceil((_grid.x + 1.0) * COL_W / 64.0)), counts.y, views)
		_pass("cube", ipc, columns, counts.y, views)
	# the tables, as far as the images just found drawn need them
	_pass("paths", ipc, ceili(PATH_N.x * PATH_N.y / 64.0), counts.x + counts.y, views)
	# each image's mesh by its size, the meshes' lists and instance counts
	_pass("sizes", ipc, Renderer.ZONE_IMAGES, counts.x + counts.y, views)
	if counts.y > 0:
		_pass("ribbons", ipc, Renderer.ZONE_IMAGES, counts.y, views)
	var lpc := PackedFloat32Array([views, _grid.x, 0.0, 0.0]).to_byte_array()
	lpc.append_array(PackedInt32Array([counts.x, counts.y, 0, 0]).to_byte_array())
	_pass("lists", lpc, 1, 1, 1)
	# the tail, per texel of foveation's texture while it is on (Renderer draws it per pixel while off)
	if foveation and tail_on and foveation.level > 0:
		foveation.render_tail(_cull, _bodies, counts, views, tail_strips)
	_rd.capture_timestamp(TS_END)


## A pass of its own compute list (the device puts a barrier between those that share a texture),
## and the GPU's time after it (TS_PASS).
func _pass(kind: String, push: PackedByteArray, x: int, y: int, z: int) -> void:
	if kind == "lists" and not _lists_set():
		return
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	if kind == "lists":
		_rd.compute_list_bind_uniform_set(cl, _list_set, 1)
	elif kind == "sizes":
		_rd.compute_list_bind_uniform_set(cl, _sizes_set_rid(), 1)
	elif kind == "ribbons":
		_rd.compute_list_bind_uniform_set(cl, _ribbon_set_rid(), 1)
	elif kind == "lines":
		_rd.compute_list_bind_uniform_set(cl, _line_set_rid(), 1)
	elif kind == "line_lists":
		_rd.compute_list_bind_uniform_set(cl, _line_list_set_rid(), 1)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, x, y, z)
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_PASS + kind)
