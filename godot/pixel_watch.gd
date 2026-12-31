class_name PixelWatch
extends CompositorEffect
## Counts the pixels of every finished picture that no part of the scene can have: black ones, and those
## nothing was drawn on. A colour that is not a number comes out of a unorm target black, and an
## undrawn pixel keeps the clear colour, black in the game: here it is NOTHING, so the two are told
## apart. The scene's own darkest colours (a cube's edge in the shade, the arrows' outline) are far over BLACK.
## Also the pixels of a body's colour, one channel alone (RayJudge says why that is no other thing's), against the truth: where no
## body is near the pixel's ray they are STRAY, a colour where nothing of it is. That is what the shapes of issue #77 were. Asked are
## all those with one beside them of another colour, as any such shape has, and of the rest one in EVERY. And of
## the others, one in EVERY: where the ray goes well into a body that nothing can hide, a HOLE.
## A body in the curved zone is found by a ray of each pixel's own (zone_bodies.gdshaderinc), so the picture says all of it. Those of the flat universes
## seen through the zone are found by a ray a texel, and the picture is made of those spread over its pixels (Foveation): of one false texel
## it has a smear of no pure colour. So the texels are judged themselves, before that, and then the picture.
## And at the points asked for (marks), whether what is there is MARK: a body whoever drives the scene knows is seen there.
##
## Two ways, for the driver draws them apart (scene/eyes.gd):
##   WHOLE: the tone-mapped picture, read from a small viewport drawn after the headset's in the same frame.
##     The headset's render pass stays one, as in the game. Its pictures go to a texture of our own
##     (OwnTarget), and the runtime gets none.
##   SPLIT: the 3D scene's colour, read by an effect on the headset's camera, which splits its pass in two.
##     The headset shows the pictures, with the compositor and the runtime at their work.
##
## What the lenses never show is black on purpose (main.vis_mask). learn takes the pixels black now for that:
## from then on they are not counted, nor are those within EDGE of them: the area's edge falls a pixel aside
## as the head's pose trembles. Nor is a mark looked for there.
##
## The first bad picture is kept on the GPU (every SHRINK-th pixel) until it is read back, whatever is
## drawn meanwhile: a flash that lasts one frame is seen, not only counted.

enum { WHOLE, SPLIT }
const NOTHING := Color(1.0, 0.0, 1.0)
const MARK := Color(1.0, 0.0, 0.0)  # as a body's colour: whatever light falls on it, the picture has no green and no blue there
const BODY := Color(0.0, 0.0, 1.0)  # and every other body's
const PURE_LINEAR := 30.0        # so many times the other channels a body's own is, in linear colour
const MARKS := 5                # points an eye
const NO_MARK := Vector2(-1.0, -1.0)
const BLACK := 10.0 / 255.0     # as shown (sRGB)
const EDGE := 2                 # pixels
const SHRINK := 4
const EVERY := 16               # pixels to one asked where all about are alike; the next picture asks others
# So far off a body, in pixels, what is one ray may show it: a pixel one in the zone, a texel one out of it
const NEAR_RAY := 0.5
# And a pixel one out of the zone, which is of more texels than one, and has a body's pure colour between two that do, where its edge bends in: so
# many of the texels there more
const NEAR_PIXEL := 1.5
const NEAR_TEXELS := 0.5
# And within one in the zone it has to be there from so far off its edge on, pixels
const DEEP := 0.5
const WIDE := 0.1                # m: a pixel this wide where its ray is nearest to a body is not judged, unless the ray goes through one
enum { ID, SEEN, BLACK_L, BLACK_R, UNDRAWN_L, UNDRAWN_R, ASKED_L, ASKED_R, MISSING_L, MISSING_R, BODY_L, BODY_R, STRAY_L, STRAY_R, LOOSE_L, LOOSE_R,
		INSIDE_L, INSIDE_R, HOLE_L, HOLE_R, FAR_ZONE, FAR_OUT, X0_L, X0_R, Y0_L, Y0_R, X1_L, X1_R, Y1_L, Y1_R, TOLD, COUNTS }
const TELL := 400                # of the pixels STRAY or HOLE in a picture so many are told of, whichever come first: four floats each after COUNTS
const SHADER := """
#version 450
#define %s
const int EDGE = %d;
const int MARKS = %d;
const int EVERY = %d;
const float NEAR_RAY = %f, NEAR_PIXEL = %f, NEAR_TEXELS = %f, DEEP = %f;
const int TELL = %d;
const float WIDE = %f;
#ifdef GATE
layout(local_size_x = 1) in;
#else
layout(local_size_x = 8, local_size_y = 8) in;
#endif
layout(set = 0, binding = 0) uniform sampler2DArray eyes;   // the picture; TEXELS: foveation's texture
layout(set = 0, binding = 1, std430) buffer Counts { uint id, seen, black[2], undrawn[2], asked[2], missing[2], body[2], stray[2], loose[2], inside[2], hole[2], far[2], x0[2], y0[2], x1[2], y1[2], told; float tell[]; } c;     // tell: the pixel; the eye, 2 more for a texel, 4 for a HOLE; how far off a body is, pixels. far: of a body in the zone, of one out of it
layout(set = 0, binding = 2, std430) buffer Kept { uint id, w, h, pad; uint rgba[]; } k;
#ifndef KEEP
layout(set = 0, binding = 3, std430) buffer Args { uint x, y, z, held; } a;
layout(set = 0, binding = 4, std430) buffer Known { uint bits[]; } known;
#endif
#ifdef TEXELS
layout(set = 0, binding = 6) uniform sampler2D warp;
#endif
layout(push_constant, std430) uniform Push { ivec2 size; uint id, enough; float dark, light; int learn; float pure; vec2 marks[2 * MARKS]; } p;   // learn: 2 if a body of MARK is in the picture
#ifndef KEEP
// whether the lenses hide pixel q of eye z
bool covered(ivec2 q, int z) {
	int pixel = (z * p.size.y + q.y) * p.size.x + q.x;
	return (known.bits[pixel >> 5] & (1u << (pixel & 31))) != 0u;
}
// or one within EDGE of it
bool hidden(ivec2 at, int z) {
	for (int i = -EDGE; i <= EDGE; i++) for (int j = -EDGE; j <= EDGE; j++)
		if (covered(clamp(at + ivec2(i, j), ivec2(0), p.size - 1), z)) return true;
	return false;
}
#endif
#ifdef TEXELS
// Whether the picture shows anything of the texel at on, rim pixels wide: it colours the pixels round it up to that far off. The others nobody
// works out (Foveation.set_hidden): whatever the memory held is still in them
bool shown(vec2 on, float rim, int z) {
	for (int i = 0; i < 9; i++) {
		ivec2 q = ivec2(floor(on + rim * vec2(i %% 3 - 1, i / 3 - 1)));
		if (all(greaterThanEqual(q, ivec2(0))) && all(lessThan(q, p.size)) && !covered(q, z)) return true;
	}
	return false;
}
#endif
#ifdef JUDGE
#ifdef TEXELS
#define LIGHT 1.0
#else
#define LIGHT p.light
#endif
// whether it is a body's colour
bool coloured(vec3 v) { return v.b > p.dark && v.b > p.pure * max(v.r, v.g) || p.learn == 2 && v.r > p.dark && v.r > p.pure * max(v.g, v.b); }
void tell(vec2 on, int what, float off) {
#ifdef TEXELS
	what += 2;
#endif
	uint n = atomicAdd(c.told, 1u);
	if (n >= uint(TELL)) return;
	c.tell[4u * n] = on.x;
	c.tell[4u * n + 1u] = on.y;
	c.tell[4u * n + 2u] = float(what);
	c.tell[4u * n + 3u] = off;
}
#endif
void main() {
	ivec3 at = ivec3(gl_GlobalInvocationID);
#if defined(COUNT)
	if (gl_LocalInvocationIndex == 0u) {
		ivec2 n = min(p.size - at.xy, ivec2(8));
		if (min(n.x, n.y) > 0) atomicAdd(c.seen, uint(n.x * n.y));
	}
	if (any(greaterThanEqual(at.xy, p.size))) return;
	vec3 v = p.light * texelFetch(eyes, at, 0).rgb;
	if (max(v.r, max(v.g, v.b)) < p.dark) {
		if (p.learn == 1) {
			int pixel = (at.z * p.size.y + at.y) * p.size.x + at.x;
			atomicOr(known.bits[pixel >> 5], 1u << (pixel & 31));
		} else if (hidden(at.xy, at.z)) {
			return;
		}
		atomicAdd(c.black[at.z], 1u);
		atomicMin(c.x0[at.z], uint(at.x));
		atomicMin(c.y0[at.z], uint(at.y));
		atomicMax(c.x1[at.z], uint(at.x));
		atomicMax(c.y1[at.z], uint(at.y));
	} else if (v.r > 0.99 && v.g < 0.01 && v.b > 0.99) {
		atomicAdd(c.undrawn[at.z], 1u);
	}
#elif defined(JUDGE)
	int z = at.z;
	vec4 fovea = z == 0 ? truth.fovea[0] : truth.fovea[1];
#ifdef TEXELS
	// back through the warp (docs/geometry.md, «Фовеация»): the pixel its ray is of
	vec2 n = texelFetch(warp, ivec2(1, z), 0).zw, off_ = vec2(at.xy) + 0.5 - texelFetch(warp, ivec2(0, z), 0).zw;
	if (any(greaterThanEqual(vec2(at.xy), n))) return;
	float rho = length(off_);
	vec2 on = fovea.xy + off_ * (rho > fovea.z ? (fovea.z + sinh(fovea.w * (rho - fovea.z)) / fovea.w) / rho : 1.0);
	float far_ = fovea.w * max(distance(on, fovea.xy) - fovea.z, 0.0);
	vec3 v = LIGHT * texelFetch(eyes, at, 0).rgb;
#else
	if (any(greaterThanEqual(at.xy, p.size))) return;
	vec2 on = vec2(at.xy) + 0.5;
	vec3 v = LIGHT * texelFetch(eyes, at, 0).rgb;
#endif
	bool mine = coloured(v);
#ifdef TEXELS
	if (!mine || !shown(on, sqrt(1.0 + far_ * far_), z)) return;
#endif
	// all along the edges of a colour, and one in EVERY within it and out of it
	if ((uint(at.x + 5 * at.y) + p.id) %% uint(EVERY) != 0u) {
		// scratch: and every pixel that is not a body's within three of one that is, so that a hole of one pixel is asked for wherever it is
		ivec2 last = textureSize(eyes, 0).xy - 1;
		bool alike = true;
		for (int m = 1; m <= (mine ? 1 : 3) && alike; m++) for (int i = 0; i < 4 && alike; i++) {
			ivec2 q = clamp(at.xy + m * (i < 2 ? ivec2(2 * i - 1, 0) : ivec2(0, 2 * i - 5)), ivec2(0), last);
			alike = coloured(LIGHT * texelFetch(eyes, ivec3(q, z), 0).rgb) == mine;
		}
		if (alike) return;
	}
	vec2 clip = 2.0 * on / vec2(p.size) - 1.0;
	vec3 rx = z == 0 ? truth.ray[0].xyz : truth.ray[3].xyz, ry = z == 0 ? truth.ray[1].xyz : truth.ray[4].xyz, r1 = z == 0 ? truth.ray[2].xyz : truth.ray[5].xyz;
	vec3 to = clip.x * rx + clip.y * ry + r1, d = normalize(to);
	float pixel = distance(d, normalize(to + 2.0 / float(p.size.x) * rx)), past = fovea.w * max(distance(on, fovea.xy) - fovea.z, 0.0);
#ifdef TEXELS
	vec2 near_ = vec2(NEAR_RAY);
#else
	vec2 near_ = vec2(NEAR_RAY, NEAR_PIXEL + NEAR_TEXELS * (sqrt(1.0 + past * past) - 1.0));
#endif
	bool whole = rj_follow(z, d, mine ? max(near_.x, near_.y) * pixel : 0.0);
	if (mine) {
		atomicAdd(c.body[z], 1u);
#ifdef TEXELS
		rj_off.x = RJ_NONE;     // (none in the zone is in that texture)
#endif
		vec2 off = rj_off / pixel, share = off / near_;
		int of = share.x <= share.y ? 0 : 1;
		float by = of == 0 ? off.x : off.y, wide = of == 0 ? rj_wide.x : rj_wide.y;
		bool there = min(share.x, share.y) <= 1.0;
		// (where a pixel is as wide as the bodies are, no body is a pixel wide: by the ray that winds round the throat for ever)
		if (!whole && !there || there && by > 0.0 && wide * pixel > WIDE) atomicAdd(c.loose[z], 1u);
		else if (there) atomicMax(c.far[of], uint(1000.0 * by));
		else {
			atomicAdd(c.stray[z], 1u);
			tell(on, z, min(min(off.x, off.y), 1e6));
		}
	}
#ifndef TEXELS
	if (rj_deep > DEEP * pixel) {
		atomicAdd(c.inside[z], 1u);
		// (black there is counted already)
		if (!mine && !hidden(at.xy, z)) {
			atomicAdd(c.hole[z], 1u);
			tell(on, z + 4, rj_deep / pixel);
		}
	}
#endif
#elif defined(GATE)
	c.id = p.id;
	for (int i = 0; i < 2 * MARKS; i++) {
		vec2 uv = p.marks[i];
		if (uv.x < 0.0) continue;
		int z = i / MARKS;
		ivec2 q = min(ivec2(uv * vec2(p.size)), p.size - 1);
		if (hidden(q, z)) continue;
		vec3 v = p.light * texelFetch(eyes, ivec3(q, z), 0).rgb;
		c.asked[z]++;
		if (!(v.r > p.dark && v.r > p.pure * max(v.g, v.b))) c.missing[z]++;
	}
	bool keep = a.held == 0u && c.black[0] + c.black[1] + c.undrawn[0] + c.undrawn[1] + c.missing[0] + c.missing[1] + c.stray[0] + c.stray[1] + c.hole[0] + c.hole[1] >= p.enough;
	a.x = keep ? (k.w + 7u) / 8u : 0u;
	a.y = keep ? (k.h + 7u) / 8u : 0u;
	a.z = keep ? 2u : 0u;
	if (keep) {
		a.held = 1u;
		k.id = p.id;
	}
#else
	if (at.x >= int(k.w) || at.y >= int(k.h)) return;
	vec3 v = p.light * texelFetch(eyes, ivec3(min(at.xy * %d, p.size - 1), at.z), 0).rgb;
	k.rgba[(at.z * int(k.h) + at.y) * int(k.w) + at.x] = packUnorm4x8(vec4(v, 1.0));
#endif
}
"""

var id := 0                     # the frame's, by whoever drives the scene
var learn := false              # the pixels black now belong to the lenses' hidden area
var enough := 1                 # bad pixels in both eyes together that make a picture worth keeping
var marks := PackedVector2Array()   # the frame's: MARKS points of the left eye's picture, then of the right's, (0, 0) its top
								# left corner, (1, 1) the other, where MARK has to be; NO_MARK: none. Empty: none at all
var judge: RayJudge              # what is true of the pictures, null: the bodies' pixels are not asked
var report: Callable            # (counts: PackedInt32Array, by the enum), on the main thread, each frame watched
var picture: Callable           # (id: int, [left, right]: Image), on the main thread, each picture kept

var _way := -1
var _view: Viewport             # the headset's
var _camera: Camera3D           # and its camera (SPLIT)
var _own: SubViewport           # the small one (WHOLE)
var _target: OwnTarget
var _headset: XRInterface
var _resized := 0               # frames since _target took over
var _rd: RenderingDevice
var _shaders := {}
var _pipes := {}
var _sampler: RID
var _counts: RID
var _args: RID                  # the copy's indirect dispatch, and whether a picture is held
var _kept: RID
var _known: RID                 # a bit a pixel
var _size := Vector2i.ZERO
var _linear := false            # what is read is linear, else as shown
var _light := 1.0               # what is read by this is the colour
var _last: Variant = null       # the number of the last picture given to picture
var _wanted := false            # the held picture is to be read back, by the next callback: RenderingDevice
                                # loses a read asked for inside another's answer


## Starts watching view (the headset's, main.xr_view) one way. host: above view in the tree or after it
## among its siblings, so that the small viewport under it is drawn later in the same frame.
func watch(way: int, view: Viewport, camera: Camera3D, host: Node) -> void:
	stop()
	_way = way
	_view = view
	_camera = camera
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	enabled = true
	_size = Vector2i.ZERO
	_last = null
	_wanted = false
	RenderingServer.set_default_clear_color(NOTHING)
	if way == SPLIT:
		var effects := camera.compositor.compositor_effects
		effects.append(self)
		camera.compositor.compositor_effects = effects
		return
	_headset = XRServer.primary_interface
	_target = OwnTarget.new(_headset)
	XRServer.add_interface(_target)
	XRServer.primary_interface = _target
	_resized = 0
	_own = SubViewport.new()
	_own.size = Vector2i(8, 8)
	_own.own_world_3d = true
	_own.world_3d = World3D.new()
	_own.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var small := Camera3D.new()
	small.compositor = Compositor.new()
	small.compositor.compositor_effects = [self]
	_own.add_child(small)
	host.add_child(_own)


## Every frame, on the main thread. A viewport drawn into the runtime's images keeps a texture of the size
## it had before them: a change of size makes it anew.
func step() -> void:
	if _way != WHOLE or _resized > 3:
		return
	_resized += 1
	var size := Vector2i(_headset.get_render_target_size())
	(_view as SubViewport).size = size - Vector2i(2, 2) if _resized == 2 else size


func stop() -> void:
	if _way < 0:
		return
	enabled = false
	RenderingServer.set_default_clear_color(ProjectSettings.get_setting("rendering/environment/defaults/default_clear_color"))
	if _way == SPLIT:
		_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
				func(e: CompositorEffect) -> bool: return e != self)
	else:
		_own.queue_free()
		_own = null
		XRServer.primary_interface = _headset
		XRServer.remove_interface(_target)
		_target = null
	_way = -1


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _rd == null:
		return
	for r: RID in _shaders.values() + [_sampler, _counts, _args, _kept, _known]:
		if r.is_valid():
			_rd.free_rid(r)


func _build() -> bool:
	_rd = RenderingServer.get_rendering_device()
	for kind in ["COUNT", "GATE", "KEEP", "JUDGE", "TEXELS"]:
		var src := RDShaderSource.new()
		src.source_compute = SHADER % ["JUDGE\n#define TEXELS" if kind == "TEXELS" else kind, EDGE, MARKS, EVERY, NEAR_RAY, NEAR_PIXEL, NEAR_TEXELS, DEEP, TELL, WIDE, SHRINK]
		if kind in ["JUDGE", "TEXELS"]:
			var code := func(file: String) -> String: return (load("res://shaders/%s.gdshaderinc" % file) as ShaderInclude).code
			src.source_compute = src.source_compute.replace("void main() {", code.call("layout") + "\n" + code.call("ray_judge") + "\nvoid main() {")
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("pixel watch: " + spirv.compile_error_compute)
			enabled = false
			return false
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	_sampler = _rd.sampler_create(RDSamplerState.new())
	_counts = _rd.storage_buffer_create(4 * (COUNTS + 4 * TELL))
	var none := PackedByteArray()
	none.resize(16)
	_args = _rd.storage_buffer_create(16, none, RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	return true


func _resize(size: Vector2i, format: int) -> void:
	for r in [_kept, _known]:
		if r.is_valid():
			_rd.free_rid(r)
	var small := (size + Vector2i.ONE * (SHRINK - 1)) / SHRINK
	var bytes := PackedInt32Array([0, small.x, small.y, 0]).to_byte_array()
	bytes.resize(16 + 8 * small.x * small.y)
	_kept = _rd.storage_buffer_create(bytes.size(), bytes)
	var bits := PackedByteArray()
	bits.resize(4 * ceili(2 * size.x * size.y / 32.0))
	_known = _rd.storage_buffer_create(bits.size(), bits)
	_release()
	_size = size
	Journal.line("pixel watch: %s, %d x %d an eye, format %d" % ["the whole pass" if _way == WHOLE else "a split pass", size.x, size.y, format])


func _release() -> void:
	_rd.buffer_update(_args, 12, 4, PackedInt32Array([0]).to_byte_array())


func _render_callback(_type: int, data: RenderData) -> void:
	if _pipes.is_empty() and not _build():
		return
	var tex: RID
	if _way == WHOLE:
		tex = RenderingServer.texture_get_rd_texture(RenderingServer.viewport_get_texture(_view.get_viewport_rid()))
	else:
		tex = (data.get_render_scene_buffers() as RenderSceneBuffersRD).get_color_texture()
	if not tex.is_valid():
		return
	var f := _rd.texture_get_format(tex)
	if f.array_layers != 2:
		return
	var size := Vector2i(f.width, f.height)
	if size != _size:
		_resize(size, f.format)
	_linear = _way == SPLIT
	# the mobile renderer packs 0 to 2 into its 10-bit colour
	_light = 2.0 if _way == SPLIT and f.format == RenderingDevice.DATA_FORMAT_A2B10G10R10_UNORM_PACK32 else 1.0
	var clear := PackedInt32Array()
	clear.resize(COUNTS)
	for i in range(X0_L, X1_L):
		clear[i] = 0x7fffffff
	_rd.buffer_update(_counts, 0, 4 * COUNTS, clear.to_byte_array())
	var push := PackedInt32Array([size.x, size.y, id, enough, 0, 0, 0, 0]).to_byte_array()
	push.encode_float(16, Color(BLACK, 0.0, 0.0).srgb_to_linear().r if _linear else BLACK)
	push.encode_float(20, _light)
	push.encode_s32(24, 1 if learn else (0 if marks.is_empty() else 2))
	push.encode_float(28, PURE_LINEAR if _linear else 5.0)     # MARK's red by its green and blue at least; the reddest toy's is 16, as shown 4
	var points := marks.duplicate()
	while points.size() < 2 * MARKS:
		points.append(NO_MARK)
	push.append_array(points.to_byte_array())
	_pass("COUNT", tex, push, [_counts, _kept, _args, _known], Vector3i(ceili(size.x / 8.0), ceili(size.y / 8.0), 2))
	if judge and judge.truth.is_valid() and not learn:
		var buffers: Array[RID] = [_counts, _kept, _args, _known, judge.truth]
		_pass("JUDGE", tex, push, buffers, Vector3i(ceili(size.x / 8.0), ceili(size.y / 8.0), 2))
		var fov := judge.foveation()
		# (linear, whatever the picture is)
		var by := push.duplicate()
		by.encode_float(16, Color(BLACK, 0.0, 0.0).srgb_to_linear().r)
		by.encode_float(28, PURE_LINEAR)
		_pass("TEXELS", fov._tex, by, buffers, Vector3i(ceili(fov._n.x / 8.0), ceili(fov._n.y / 8.0), 2), fov._warp)
	_pass("GATE", tex, push, [_counts, _kept, _args, _known], Vector3i.ONE)
	_pass("KEEP", tex, push, [_counts, _kept], Vector3i.ZERO)
	_rd.buffer_get_data_async(_counts, _read)
	if _wanted:
		_wanted = false
		_rd.buffer_get_data_async(_kept, _taken)
		_release()


## groups zero: as many as GATE wrote.
func _pass(kind: String, tex: RID, push: PackedByteArray, buffers: Array[RID], groups: Vector3i, warp := RID()) -> void:
	var eyes := RDUniform.new()
	eyes.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	eyes.add_id(_sampler)
	eyes.add_id(tex)
	var us: Array[RDUniform] = [eyes]
	for r in buffers:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = us.size()
		u.add_id(r)
		us.append(u)
	if warp.is_valid():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u.binding = us.size()
		u.add_id(_sampler)
		u.add_id(warp)
		us.append(u)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[kind], 0, us), 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	if groups == Vector3i.ZERO:
		_rd.compute_list_dispatch_indirect(cl, _args, 0)
	else:
		_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()


func _read(bytes: PackedByteArray) -> void:
	var n := bytes.to_int32_array()
	report.call_deferred(n)
	if n[BLACK_L] + n[BLACK_R] + n[UNDRAWN_L] + n[UNDRAWN_R] + n[MISSING_L] + n[MISSING_R] + n[STRAY_L] + n[STRAY_R] + n[HOLE_L] + n[HOLE_R] >= enough:
		_wanted = true


func _taken(bytes: PackedByteArray) -> void:
	var number := bytes.decode_s32(0)
	if number == _last:
		return                      # asked for again by counts that were on their way
	_last = number
	var w := bytes.decode_u32(4)
	var h := bytes.decode_u32(8)
	var pair: Array[Image] = []
	for e in 2:
		var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes.slice(16 + 4 * w * h * e, 16 + 4 * w * h * (e + 1)))
		img.convert(Image.FORMAT_RGB8)
		if _linear:
			img.linear_to_srgb()
		pair.append(img)
	picture.call_deferred(number, pair)
