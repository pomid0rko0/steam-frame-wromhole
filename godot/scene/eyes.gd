extends CompositorEffect
## A requested pair from the actual XR viewport, after transparent geometry and before the
## runtime's distortion and reprojection. The OpenXR swapchain doesn't have TRANSFER_SRC.
## Read the mobile renderer's colour with a sampler and download both layers in ONE buffer.
## A post-transparent effect splits Mobile's render pass. Prepare that pass and its
## pipelines during renderer startup. A cold draw can use different shaders while
## Godot compiles them (visible at the edges of cubes). Only read back on demand.

const SHADER := """
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2DArray eyes;
layout(set = 0, binding = 1, std430) writeonly buffer Out { uint rgba[]; };
layout(push_constant, std430) uniform Size { ivec2 size; float light; float pad; };
void main() {
	ivec3 p = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(p.xy, size))) return;
	// Mobile packs 0..2 linear into UNORM. Default linear tonemap, then sRGB.
	vec3 c = light * textureLod(eyes, vec3((vec2(p.xy) + 0.5) / vec2(size), p.z), 0.0).rgb;
	vec3 rgb = mix(1.055 * pow(max(c, vec3(0)), vec3(1.0 / 2.4)) - 0.055,
		12.92 * c, lessThanEqual(c, vec3(0.0031308)));
	rgba[(p.z * size.y + p.y) * size.x + p.x] = packUnorm4x8(vec4(rgb, 1));
}
"""

var _shader: RID
var _pipe: RID
var _sampler: RID
var _buffer: RID
var _bytes := 0
var _width := 0
var _done: Callable


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	enabled = true


## A single frame. A width of zero gives the native pixels.
func request(width: int, done: Callable) -> void:
	_width = width
	_done = done
	enabled = true


func _render_callback(_type: int, data: RenderData) -> void:
	# One draw at startup, then one per request. No split pass on idle frames.
	enabled = false
	var done := _done
	_done = Callable()
	var rd := RenderingServer.get_rendering_device()
	if not _shader.is_valid():
		var src := RDShaderSource.new()
		src.source_compute = SHADER
		var spirv := rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error(spirv.compile_error_compute)
			if done.is_valid():
				done.call_deferred([], spirv.compile_error_compute)
			return
		_shader = rd.shader_create_from_spirv(spirv)
		_pipe = rd.compute_pipeline_create(_shader)
		var s := RDSamplerState.new()
		s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		_sampler = rd.sampler_create(s)
	if not done.is_valid():
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null or buffers.get_view_count() != 2:
		done.call_deferred([], "No stereo viewport")
		return
	var size := buffers.get_internal_size()
	if _width > 0 and _width < size.x:
		size = Vector2i(_width, maxi(1, roundi(float(_width) * size.y / size.x)))
	var n := size.x * size.y * 8
	if n != _bytes:
		if _buffer.is_valid():
			rd.free_rid(_buffer)
		_buffer = rd.storage_buffer_create(n)
		_bytes = n
	var tex := buffers.get_color_texture()
	var source := RDUniform.new()
	source.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	source.binding = 0
	source.add_id(_sampler)
	source.add_id(tex)
	var dest := RDUniform.new()
	dest.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	dest.binding = 1
	dest.add_id(_buffer)
	var set0 := UniformSetCacheRD.get_cache(_shader, 0, [source, dest])
	var constants := PackedInt32Array([size.x, size.y, 0, 0]).to_byte_array()
	constants.encode_float(8, 2.0 if rd.texture_get_format(tex).format == RenderingDevice.DATA_FORMAT_A2B10G10R10_UNORM_PACK32 else 1.0)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, set0, 0)
	rd.compute_list_set_push_constant(cl, constants, 16)
	rd.compute_list_dispatch(cl, ceili(size.x / 8.0), ceili(size.y / 8.0), 2)
	rd.compute_list_end()
	if rd.buffer_get_data_async(_buffer, _read.bind(size, done)) != OK:
		done.call_deferred([], "Could not read the eye buffer")


func _read(bytes: PackedByteArray, size: Vector2i, done: Callable) -> void:
	if bytes.size() != size.x * size.y * 8:
		done.call_deferred([], "Short eye buffer")
		return
	_encode.call_deferred(bytes, size, done)


var task := -1


func _encode(bytes: PackedByteArray, size: Vector2i, done: Callable) -> void:
	join()
	task = WorkerThreadPool.add_task(_pngs.bind(bytes, size, done), false, "scene: encode eyes")


static func _pngs(bytes: PackedByteArray, size: Vector2i, done: Callable) -> void:
	var pair := []
	var n := size.x * size.y * 4
	for i in 2:
		var img := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, bytes.slice(i * n, (i + 1) * n))
		img.convert(Image.FORMAT_RGB8)
		# Compare the actual pixels independently of the PNG encoder.
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(img.get_data())
		pair.append({"png": Marshalls.raw_to_base64(img.save_png_to_buffer()),
			"rgb8_sha256": digest.finish().hex_encode(), "size": [size.x, size.y]})
	done.call_deferred(pair, "")


func join() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1


func release() -> void:
	join()
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	var rd := RenderingServer.get_rendering_device()
	for r in [_shader, _sampler, _buffer]:
		if r.is_valid():
			rd.free_rid(r)
