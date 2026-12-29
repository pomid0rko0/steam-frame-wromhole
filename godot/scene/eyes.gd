extends SubViewport
## The pair of pictures the headset gets, before the runtime's distortion and reprojection, as PNG.
## Someone may be wearing it, and a full pair is 28 MB. Taken all at once, it held the main thread
## for 16 ms in one frame on the Frame, and cost the GPU 6.2 ms instead of 2.3 (at 578 MHz). So a
## request only copies the picture within its frame. Each later draw takes PART bytes of the copy
## while a worker compresses the ones before, and waits if it falls behind. Putting the pair together first, on a
## worker too, still cost the headset frames: the kernel and the memory bus are everybody's, and
## tens of megabytes of new memory at once made the frame later by up to 14 ms and its GPU part
## longer. The GPU's memory and the pipelines are ready since startup.
##
## This viewport shows nothing. Godot draws it right after its elder sibling with the eyes and
## before it hands the picture to OpenXR, only on request. Copying in a compositor effect on the
## eyes' own camera would split the render pass of Mobile, some 1 ms of the above, and draw them
## with other pipelines than on the frames around. The OpenXR swapchain has no TRANSFER_SRC, but it
## can be sampled (so does Godot's own mirror of it in a window).

const Frame := preload("res://scene/frame.gd")
## Per draw, one block of Godot's staging memory. A full pair takes 108 draws, 0.75 s at 144 Hz.
const PART := 262144
const CORNERS := """
#version 450
void main() {
	gl_Position = vec4(4 * (gl_VertexIndex & 1) - 1, 2 * (gl_VertexIndex & 2) - 1, 0, 1);
}
"""
const COPY := """
#version 450
layout(set = 0, binding = 0) uniform sampler2DArray eyes;
layout(push_constant, std430) uniform Eye { vec2 size; float layer; float pad; };
layout(location = 0) out vec4 color;
void main() {
	color = vec4(textureLod(eyes, vec3(gl_FragCoord.xy / size, layer), 0.0).rgb, 1);
}
"""
## The scanlines of a PNG, each after the number of its filter. 4 is Paeth's: a byte less the
## likeliest of its neighbours to the left, above and in the corner (www.w3.org/TR/png-3/#9Filters).
const PACK := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0) uniform sampler2DArray pair;
layout(set = 0, binding = 1, std430) writeonly buffer Out { uint lines[]; };
layout(push_constant, std430) uniform Part { ivec2 size; int first; int count; };    // bytes, all of one eye
ivec3 pixel(ivec2 p) {
	int eye = first / (size.y * (3 * size.x + 1));
	return p.x < 0 || p.y < 0 ? ivec3(0) : ivec3(round(texelFetch(pair, ivec3(p, eye), 0).rgb * 255.0));
}
int line_byte(int i) {
	int x = i % (3 * size.x + 1) - 1;
	ivec2 p = ivec2(x / 3, i / (3 * size.x + 1) % size.y);
	if (x < 0) return 4;
	ivec3 left = pixel(p - ivec2(1, 0)), above = pixel(p - ivec2(0, 1)), corner = pixel(p - 1);
	ivec3 a = abs(above - corner), b = abs(left - corner), c = abs(left + above - 2 * corner);
	ivec3 near = mix(mix(corner, above, lessThanEqual(b, c)), left, lessThanEqual(a, min(b, c)));
	ivec3 rest = (pixel(p) - near) & 255;
	return x % 3 == 0 ? rest.r : x % 3 == 1 ? rest.g : rest.b;
}
void main() {
	int i = 4 * int(gl_GlobalInvocationID.x);
	if (i >= count) return;
	uint word = 0u;
	for (int k = 0; k < 4; k++) word |= uint(line_byte(first + i + k)) << (8 * k);
	lines[i / 4] = word;
}
"""


## Says that its camera's viewport is being drawn, on the render thread. Before the opaque pass,
## where the eyes' camera has effects of the game anyway, so the pass stays whole.
class Shutter extends CompositorEffect:
	var then: Callable

	func _init(callback: Callable) -> void:
		then = callback
		effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE

	func _render_callback(_type: int, _data: RenderData) -> void:
		then.call()


## A request. A later one leaves it incomplete if its client has gone.
class Shot:
	const TEXT := 196608    # bytes of PNG in a piece of the answer. A multiple of 3: base64 goes on after it
	var width: int
	var frame: Frame    # its eyes, once this draw has drawn them
	var done: Callable
	var drawn := false  # the eyes, in the draw of the request
	var size: Vector2i
	var asked := 0      # bytes of both eyes' scanlines
	var parts: Array[PackedByteArray] = []    # of them, arrived and not compressed
	var pair := []      # what done gets
	var _left := 0      # bytes to come for the last of the pair
	var _deflate: StreamPeerGZIP
	var _digest: HashingContext
	var _png: PackedByteArray    # not in the answer yet

	## Of one eye.
	func bytes() -> int:
		return size.y * (3 * size.x + 1)

	func fail(error: String) -> void:
		done.call_deferred([], error)

	## On a worker, one call at a time.
	func compress(some: Array[PackedByteArray]) -> void:
		for part in some:
			if _left == 0:
				_left = bytes()
				_deflate = StreamPeerGZIP.new()
				_deflate.start_compression(true, 2 * PART)
				_digest = HashingContext.new()
				_digest.start(HashingContext.HASH_SHA256)
				pair.append({"png": [] as Array[PackedByteArray], "size": [size.x, size.y]})
				_png = PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
				_chunk("IHDR", _big(size.x) + _big(size.y) + PackedByteArray([8, 2, 0, 0, 0]))
			_left -= part.size()
			if part.size() == bytes():
				# finish() has no more room than the largest part had, too little for one this small.
				_chunk("IDAT", part.compress(FileAccess.COMPRESSION_DEFLATE))
			elif _deflate.put_data(part) != OK or (_left == 0 and _deflate.finish() != OK):
				fail("Could not compress the picture")
				return
			elif _deflate.get_available_bytes() > 0:
				_chunk("IDAT", _deflate.get_data(_deflate.get_available_bytes())[1])
			# The scanlines follow from the pixels alone, whatever the compression.
			_digest.update(part)
			if _left == 0:
				_chunk("IEND", PackedByteArray())
				pair[-1].pixels_sha256 = _digest.finish().hex_encode()
			while _png.size() >= TEXT or (_left == 0 and not _png.is_empty()):
				pair[-1].png.append(Marshalls.raw_to_base64(_png.slice(0, TEXT)).to_ascii_buffer())
				_png = _png.slice(TEXT)
			if _left == 0 and pair.size() == 2:
				done.call_deferred(pair, "")

	func _chunk(type: String, data: PackedByteArray) -> void:
		var body := type.to_ascii_buffer() + data
		# Godot has no CRC32 of its own, but gzip ends with one.
		var gz := body.compress(FileAccess.COMPRESSION_GZIP)
		_png.append_array(_big(data.size()) + body + _big(gz.decode_u32(gz.size() - 8)))

	static func _big(v: int) -> PackedByteArray:
		return PackedByteArray([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255])


var last_ms := 0        # when a part last arrived
var _source: RID        # the viewport with the eyes
var _witness := Shutter.new(func() -> void: _waiting.drawn = true)    # on their camera
var _targets := XRInterfaceExtension.new()    # only asked for the texture behind a render target
var _waiting: Shot
var _shot: Shot         # the last one copied
var _task := -1         # compresses its parts, or those of the one before
## Whose the readbacks under way are, in order. Not bound to their callback: at exit Godot frees
## that after GDScript, and a Shot in it would crash.
var _due: Array[Shot] = []
var _copy: RID
var _copy_pipe: RID
var _pack: RID
var _pack_pipe: RID
var _sampler: RID
var _buffer: RID
var _pair: RID
var _pair_size: Vector2i
var _layers: Array[RID] = []    # framebuffers


func _init(eyes: Viewport) -> void:
	_source = eyes.get_viewport_rid()
	_witness.enabled = false
	eyes.get_camera_3d().compositor.compositor_effects += [_witness] as Array[CompositorEffect]
	size = Vector2i(2, 2)
	own_world_3d = true
	gui_disable_input = true
	render_target_update_mode = UPDATE_ONCE    # Godot's own pipelines, too
	var camera := Camera3D.new()
	camera.compositor = Compositor.new()
	camera.compositor.compositor_effects = [Shutter.new(_take)]
	add_child(camera)
	RenderingServer.call_on_render_thread(_prepare)


func _prepare() -> void:
	var rd := RenderingServer.get_rendering_device()
	_copy = _compile(rd, {RenderingDevice.SHADER_STAGE_VERTEX: CORNERS, RenderingDevice.SHADER_STAGE_FRAGMENT: COPY})
	_pack = _compile(rd, {RenderingDevice.SHADER_STAGE_COMPUTE: PACK})
	_pack_pipe = rd.compute_pipeline_create(_pack)
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_sampler = rd.sampler_create(s)
	_buffer = rd.storage_buffer_create(PART)


func _compile(rd: RenderingDevice, stages: Dictionary) -> RID:
	var src := RDShaderSource.new()
	for stage in stages:
		src.set_stage_source(stage, stages[stage])
	var spirv := rd.shader_compile_spirv_from_source(src)
	for stage in stages:
		if spirv.get_stage_compile_error(stage) != "":
			push_error(spirv.get_stage_compile_error(stage))
	return rd.shader_create_from_spirv(spirv)


## Before each draw. Memory for the copy, at startup and when the eyes change their size.
func fit(eyes: Vector2i) -> void:
	if eyes != _pair_size:
		_pair_size = eyes
		RenderingServer.call_on_render_thread(_allocate.bind(eyes))


## After each draw, once the headset has its frame: the next part of the pair under way.
func pull() -> void:
	if _shot and _shot.asked < 2 * _shot.bytes() and _shot.parts.size() < 2:
		RenderingServer.call_on_render_thread(_read)
	if not _shot:
		return
	if _task >= 0:
		# Never wait here, not even for the pictures of a client that has gone.
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if not _shot.parts.is_empty():
		_task = WorkerThreadPool.add_task(_shot.compress.bind(_shot.parts), false, "scene: encode eyes")
		_shot.parts = []
	elif _shot.pair.size() == 2 and _shot._left == 0:
		_shot = null


func _allocate(eyes: Vector2i) -> void:
	var rd := RenderingServer.get_rendering_device()
	if _shot and _shot.asked < 2 * _shot.bytes():
		_shot.fail("The eyes have changed their size")
		_shot = null
	if _pair.is_valid():
		rd.free_rid(_pair)    # with its framebuffers
	var f := RDTextureFormat.new()
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	f.width = eyes.x
	f.height = eyes.y
	f.array_layers = 2
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_pair = rd.texture_create(f, RDTextureView.new())
	_layers.clear()
	for i in 2:
		_layers.append(rd.framebuffer_create([rd.texture_create_shared_from_slice(RDTextureView.new(), _pair, i, 0)]))
		# The kernel finds and clears the memory only when the GPU first needs it.
		rd.draw_list_begin(_layers[i], RenderingDevice.DRAW_CLEAR_COLOR_0, [Color.BLACK])
		rd.draw_list_end()
	if not _copy_pipe.is_valid():
		var blend := RDPipelineColorBlendState.new()
		blend.attachments = [RDPipelineColorBlendStateAttachment.new()]
		_copy_pipe = rd.render_pipeline_create(_copy, rd.framebuffer_get_format(_layers[0]), RenderingDevice.INVALID_FORMAT_ID,
				RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(), RDPipelineMultisampleState.new(),
				RDPipelineDepthStencilState.new(), blend)


## The picture of the coming draw, whose eyes go into frame. A width of zero gives the native pixels.
func request(width: int, frame: Frame, done: Callable) -> void:
	_waiting = Shot.new()
	_waiting.width = width
	_waiting.frame = frame
	_waiting.done = done
	_witness.enabled = true
	render_target_update_mode = UPDATE_ONCE


func _take() -> void:
	var shot := _waiting
	_waiting = null
	if not shot:
		return
	_witness.enabled = false
	# In a hidden session Godot leaves the eyes out of the draw, and only them. Their texture is
	# then the last one shown, which belongs to the runtime.
	if not shot.drawn:
		shot.fail("The headset shows no picture now: its session is hidden or it stands by. state and history still work.")
		return
	var rd := RenderingServer.get_rendering_device()
	var eyes := _targets.get_render_target_texture(RenderingServer.viewport_get_render_target(_source))
	if shot.frame.eyes.size() != 2 or not eyes.is_valid() or rd.texture_get_format(eyes).array_layers != 2:
		shot.fail("No stereo picture in this frame")
		return
	shot.size = _pair_size
	if shot.width > 0 and shot.width < shot.size.x:
		shot.size = Vector2i(shot.width, maxi(1, roundi(float(shot.width) * shot.size.y / shot.size.x)))
	var source := UniformSetCacheRD.get_cache(_copy, 0, [_sampled(eyes)])
	for i in 2:
		var list := rd.draw_list_begin(_layers[i], RenderingDevice.DRAW_IGNORE_COLOR_0, [], 1.0, 0, Rect2(Vector2.ZERO, shot.size))
		rd.draw_list_bind_render_pipeline(list, _copy_pipe)
		rd.draw_list_bind_uniform_set(list, source, 0)
		rd.draw_list_set_push_constant(list, PackedFloat32Array([shot.size.x, shot.size.y, i, 0]).to_byte_array(), 16)
		rd.draw_list_draw(list, false, 1, 3)
		rd.draw_list_end()
	_shot = shot


func _sampled(texture: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = 0
	u.add_id(_sampler)
	u.add_id(texture)
	return u


func _read() -> void:
	var n := mini(PART, _shot.bytes() - _shot.asked % _shot.bytes())    # no further than this eye
	var rd := RenderingServer.get_rendering_device()
	var out := RDUniform.new()
	out.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	out.binding = 1
	out.add_id(_buffer)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _pack_pipe)
	rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_pack, 0, [_sampled(_pair), out]), 0)
	rd.compute_list_set_push_constant(list, PackedInt32Array([_shot.size.x, _shot.size.y, _shot.asked, n]).to_byte_array(), 16)
	rd.compute_list_dispatch(list, ceili(n / 256.0), 1, 1)
	rd.compute_list_end()
	_shot.asked += n
	if rd.buffer_get_data_async(_buffer, _arrived, 0, n) == OK:
		_due.append(_shot)
	else:
		_shot.fail("Could not read the picture")
		_shot = null


func _arrived(part: PackedByteArray) -> void:
	last_ms = Time.get_ticks_msec()
	_due.pop_front().parts.append(part)


func release() -> void:
	_waiting = null
	_shot = null
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	var rd := RenderingServer.get_rendering_device()
	for r in [_pair, _buffer, _sampler, _copy, _pack]:
		if r.is_valid():
			rd.free_rid(r)
