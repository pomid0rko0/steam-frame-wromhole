extends SubViewport
## The pair of pictures the headset gets, before the runtime's distortion and reprojection.
## Someone may be wearing it, and a full pair is 37 MB. Taken all at once, it held the main
## thread for 16 ms in one frame on the Frame, and cost the GPU 6.2 ms instead of 2.3 (at
## 578 MHz). So a request only copies the picture within its frame. Each later draw takes PART
## bytes of the copy. The memory and the pipelines are ready since startup.
##
## This viewport shows nothing. Godot draws it right after its elder sibling with the eyes and
## before it hands the picture to OpenXR, only on request. Copying in a compositor effect on the
## eyes' own camera would split the render pass of Mobile, some 1 ms of the above, and draw them
## with other pipelines than on the frames around. The OpenXR swapchain has no TRANSFER_SRC, but it
## can be sampled (so does Godot's own mirror of it in a window).

const Frame := preload("res://scene/frame.gd")
## Per draw, one block of Godot's staging memory. A full pair takes 143 draws, 1 s at 144 Hz.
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
const PACK := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0) uniform sampler2DArray pair;
layout(set = 0, binding = 1, std430) writeonly buffer Out { uint rgba[]; };
layout(push_constant, std430) uniform Part { ivec2 size; int first; int count; };
void main() {
	int i = int(gl_GlobalInvocationID.x);
	if (i >= count) return;
	int at = first + i;
	rgba[i] = packUnorm4x8(texelFetch(pair, ivec3(at % size.x, at / size.x % size.y, at / (size.x * size.y)), 0));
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
	var width: int
	var frame: Frame    # its eyes, once this draw has drawn them
	var done: Callable
	var drawn := false  # the eyes, in the draw of the request
	var size: Vector2i
	var asked := 0      # bytes
	var parts: Array[PackedByteArray] = []

	func bytes() -> int:
		return size.x * size.y * 8

	func fail(error: String) -> void:
		done.call_deferred([], error)


var last_ms := 0        # when a part last arrived
var _source: RID        # the viewport with the eyes
var _witness := Shutter.new(func() -> void: _waiting.drawn = true)    # on their camera
var _targets := XRInterfaceExtension.new()    # only asked for the texture behind a render target
var _waiting: Shot
var _shot: Shot         # copied, not read to its end
var _tasks: Array[int] = []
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
	if _shot:
		RenderingServer.call_on_render_thread(_read)


func _allocate(eyes: Vector2i) -> void:
	var rd := RenderingServer.get_rendering_device()
	if _shot:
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
	var shot := _shot
	var n := mini(PART, shot.bytes() - shot.asked)
	var rd := RenderingServer.get_rendering_device()
	var out := RDUniform.new()
	out.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	out.binding = 1
	out.add_id(_buffer)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _pack_pipe)
	rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_pack, 0, [_sampled(_pair), out]), 0)
	rd.compute_list_set_push_constant(list, PackedInt32Array([shot.size.x, shot.size.y, shot.asked / 4, n / 4]).to_byte_array(), 16)
	rd.compute_list_dispatch(list, ceili(n / 256.0), 1, 1)
	rd.compute_list_end()
	shot.asked += n
	if shot.asked == shot.bytes():
		_shot = null
	if rd.buffer_get_data_async(_buffer, _arrived.bind(shot), 0, n) != OK:
		_shot = null
		shot.fail("Could not read the picture")


func _arrived(part: PackedByteArray, shot: Shot) -> void:
	last_ms = Time.get_ticks_msec()
	shot.parts.append(part)
	if shot.parts.size() * PART >= shot.bytes():
		_encode.call_deferred(shot)


## Never wait here for the pictures of a client that has gone.
func _encode(shot: Shot) -> void:
	for i in range(_tasks.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_tasks[i]):
			WorkerThreadPool.wait_for_task_completion(_tasks.pop_at(i))
	_tasks.append(WorkerThreadPool.add_task(_pngs.bind(shot.parts, shot.size, shot.done), false, "scene: encode eyes"))


static func _pngs(parts: Array[PackedByteArray], eye: Vector2i, done: Callable) -> void:
	var bytes := PackedByteArray()
	for part in parts:
		bytes.append_array(part)
	parts.clear()    # or the 37 MB stay until the next request
	var pair := []
	var n := eye.x * eye.y * 4
	if bytes.size() != 2 * n:
		done.call_deferred([], "Short picture")
		return
	for i in 2:
		var img := Image.create_from_data(eye.x, eye.y, false, Image.FORMAT_RGBA8, bytes.slice(i * n, (i + 1) * n))
		img.convert(Image.FORMAT_RGB8)
		# Compare the actual pixels independently of the PNG encoder.
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(img.get_data())
		pair.append({"png": Marshalls.raw_to_base64(img.save_png_to_buffer()),
			"rgb8_sha256": digest.finish().hex_encode(), "size": [eye.x, eye.y]})
	done.call_deferred(pair, "")


func release() -> void:
	_waiting = null
	_shot = null
	for task in _tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_tasks.clear()
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	var rd := RenderingServer.get_rendering_device()
	for r in [_pair, _buffer, _sampler, _copy, _pack]:
		if r.is_valid():
			rd.free_rid(r)
