class_name FieldLines
extends CompositorEffect
## Where the gravity view's field lines are in each eye's view, before the opaque pass: each vertex's
## path search once a frame, not again in every tile the GPU bins it into, and the chunks' images that
## show, for one indirect draw. The eyes are the render camera's, as the vertex shaders' (geo_eye).

# the GPU timestamps of this pass (RenderingDevice.capture_timestamp), before and after it: its part of
# the frame's GPU time (frame_rate.gd)
const TS_BEGIN := "field lines begin"
const TS_END := "field lines end"
const CULL_PX := 0.25               # a triangle thinner than this share of a pixel is not drawn

var line_tex := Texture2DRD.new()   # the vertices in the views (LINES' out: a vertex a texel, a row a chunk), for their material
var line_data_tex := Texture2DRD.new()   # and their colours and ways inside (Renderer.line_chunks' data: a row a chunk)
var line_list_tex := Texture2DRD.new()   # and the chunks' images drawn (LINE_LISTS' out: texel k (chunk, image))

var _rd: RenderingDevice
var _shaders := {}                  # "lines", "line_lists" -> RID
var _pipes := {}
var _sets := {}
var _ubo: RID                       # Params
var _sampler: RID
var _tab: RID                       # the sweep table's RD texture
var _space := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # prof, prof2, tabx
var _floor := Vector2.ZERO          # (lift, beta)
var _head := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # head_nl, head_p, head_fr[3]
var _line_in: RID                   # the vertices (set_lines)
var _line_out: RID                  # line_tex's
var _line_set: RID                  # LINES' set 1: the two
var _line_data: RID                 # line_data_tex's
var _line_list: RID                 # line_list_tex's
var _line_cmd: RID                  # their draw command (Renderer's MultiMesh)
var _line_list_set: RID             # LINE_LISTS' set 1: _line_out, _line_list, _line_cmd
var _line_n := 0                    # their chunks
var _line_images := 0               # their images
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	enabled = false                  # until they are shown (Renderer._arrows_shown)


## The space and its table (Renderer.upload_space), as Foveation.set_space takes them.
func set_space(prof: Vector4, prof2: Vector4, tabx: Vector4, tab: Texture2D, floor_: Vector2) -> void:
	_mutex.lock()
	_space = PackedFloat32Array([prof.x, prof.y, prof.z, prof.w, prof2.x, prof2.y, prof2.z, prof2.w,
			tabx.x, tabx.y, tabx.z, tabx.w])
	var t := RenderingServer.texture_get_rd_texture(tab.get_rid())
	if t != _tab:
		_tab = t
		_sets.clear()
	_floor = floor_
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
		_rd = RenderingServer.get_rendering_device()
		if _rd == null:
			return                  # --headless: nothing is drawn
		_build()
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


func _build() -> void:
	var geo: String = (load("res://shaders/geo.gdshaderinc") as ShaderInclude).code
	var body: String = (load("res://shaders/field_lines.gdshaderinc") as ShaderInclude).code
	var layout: String = preload("res://shaders/layout.gdshaderinc").code
	for kind: String in ["lines", "line_lists"]:
		var src := RDShaderSource.new()
		src.source_compute = "#version 450\n#define %s\n" % kind.to_upper() + layout + "\n" + body.replace("#include_geo", geo)
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("field_lines (%s): %s" % [kind, spirv.compile_error_compute])
			return
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	_sampler = _rd.sampler_create(RDSamplerState.new())
	_ubo = _rd.uniform_buffer_create(384)


## Everything this made on the GPU, as the app exits (Foveation.release).
func release() -> void:
	enabled = false
	for t in [line_tex, line_data_tex, line_list_tex]:
		t.texture_rd_rid = RID()
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	if _rd == null:
		return
	_mutex.lock()
	for r: RID in _shaders.values() + [_ubo, _sampler, _line_in, _line_out, _line_data, _line_list]:
		if r.is_valid():
			_rd.free_rid(r)
	_shaders.clear()
	_pipes.clear()
	_sets.clear()
	_mutex.unlock()


func _uniform_set(kind: String) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var t := RDUniform.new()
	t.binding = 0
	t.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	t.add_id(_sampler)
	t.add_id(_tab)
	var u := RDUniform.new()
	u.binding = 1
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u.add_id(_ubo)
	_sets[kind] = _rd.uniform_set_create([t, u], _shaders[kind], 0)
	return _sets[kind]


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


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _tab.is_valid() or not _pipes.has("line_lists"):
		return
	_mutex.lock()
	var p := PackedFloat32Array(_space)
	p.append_array(_head)
	var ready := _line_out.is_valid() and _line_cmd.is_valid()
	var n := _line_n
	var images := _line_images
	_mutex.unlock()
	if not ready:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var data := render_data.get_render_scene_data()
	if buffers == null or data == null:
		return
	var views := mini(buffers.get_view_count(), 2)
	var cam := data.get_cam_transform()
	p.append_array([_floor.x, _floor.y, 0.0, 0.0])
	for c in [cam.basis.x, cam.basis.y, cam.basis.z]:
		p.append_array([c.x, c.y, c.z, 0.0])
	p.append_array([cam.origin.x, cam.origin.y, cam.origin.z, 1.0])
	for v in 2:
		var eo := data.get_view_eye_offset(mini(v, views - 1))
		p.append_array([eo.x, eo.y, eo.z, 0.0])
	for v in 2:
		var proj := data.get_view_projection(mini(v, views - 1))
		for c in [proj.x, proj.y, proj.z, proj.w]:
			p.append_array([c.x, c.y, c.z, c.w])
	var size := buffers.get_internal_size()
	p.append_array([size.x, size.y, CULL_PX, 0.0])
	var bytes := p.to_byte_array()
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
	_rd.capture_timestamp(TS_BEGIN)
	# An empty field still writes zero to the indirect draw count.
	if n > 0:
		_pass("lines", _line_set_rid(), Vector3i(n * Renderer.LINE_CV, 0, 0), Vector3i(ceili(n * Renderer.LINE_CV / 64.0), images, views))
	_pass("line_lists", _line_list_set_rid(), Vector3i(n, images, views), Vector3i.ONE)
	_rd.capture_timestamp(TS_END)


## A pass of its own compute list: the device puts a barrier between those that share a texture.
func _pass(kind: String, set1: RID, counts: Vector3i, groups: Vector3i) -> void:
	var push := PackedInt32Array([counts.x, counts.y, counts.z, 0]).to_byte_array()
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	_rd.compute_list_bind_uniform_set(cl, set1, 1)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()
