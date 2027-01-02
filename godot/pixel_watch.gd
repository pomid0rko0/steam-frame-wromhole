class_name PixelWatch
extends CompositorEffect
## Counts the pixels of every finished picture that no part of the scene can have: black ones, and those
## nothing was drawn on. A colour that is not a number comes out of a unorm target black, and an
## undrawn pixel keeps the clear colour, black in the game: here it is NOTHING, so the two are told
## apart. The scene's own darkest colours (a cube's edge in the shade, the arrows' outline) are far over BLACK.
## Also the pixels of a body's colour, one channel alone (RayJudge says why that is no other thing's), against the truth: where no
## body is near the pixel's ray they are STRAY, a colour where nothing of it is. That is what the shapes of issue #77 were. Asked are
## all those with one beside them of another colour, as any such shape has, and of the rest one in EVERY. And of
## the others, those within AROUND of one and one in EVERY: where the ray goes well into a body that nothing can hide, a HOLE.
## A body in the curved zone is found by a ray of each pixel's own (zone_bodies.gdshaderinc), so the picture says all of it. Those of the flat universes
## seen through the zone are found by a ray a texel, and the picture is made of those spread over its pixels (Foveation): of one false texel
## it has a smear of no pure colour. So the texels are judged themselves, before that, and then the picture.
## Their rays are nearly all that the watch costs: the picture itself takes a hundredth of it. So the pixels to ask are written down first (PICK), and then
## their rays are followed side by side (FOLLOW), none waiting for its neighbours'; and no more than RAYS in a picture, in passes of PASS. All of a picture's in one pass
## held the GPU for as long as they took, and no one knew for how long: a driver may take that for a hang.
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
const STAMP := "watch "          # the GPU timestamps before each pass and after the last: this and its name
const PUSH_FROM := 32 + 16 * MARKS      # where Push has from
const NO_MARK := Vector2(-1.0, -1.0)
const BLACK := 10.0 / 255.0     # as shown (sRGB)
const EDGE := 2                 # pixels
const SHRINK := 4
const EVERY := 256              # pixels to one asked where all about are alike; the next picture asks others
const LATTICE := 137            # those of a picture are where x and LATTICE times y add up to the same: by this they are the farthest from one another
const AROUND := 1               # pixels: of those of no body all are asked so near to one that is, so that a hole of one pixel is
const RAYS := 1 << 17           # so many a picture at the most: those along a colour's edge, of which one may be all there is of a false shape, before all others. If there are more, as many of them, spread
                                # evenly. (One picture in a hundred has more than that along edges, half have less than a seventh of it)
const PASS := 1 << 12           # and so many at once
const PASSES := RAYS / PASS
# How much work a pass may be. The headset's driver looks every 250 ms whether the GPU has gone on with its job (Linux, drivers/gpu/drm/msm: DRM_MSM_HANGCHECK_DEFAULT_PERIOD, halved where it sees that), and a job
# that has not is taken for hung. In that time the twelve cores of its Adreno 750 have at the least, at 231 MHz, so many clocks. And what 64 rays that go side by side cost a core, by its compiler's code
# (tools/adreno_stats.sh) and the prices measured for #74, 60 clocks a read of a vector and one an operation in so long a program: a question how far a place is off a body (ray_judge.gdshaderinc, rj_outside) up to
# 200 operations, and no fewer than 22 of them after six reads for a cube, one after one for a ball; a step of the way three reads and 60 operations for each of BODY_SLOTS bodies and some 200 operations besides
const CLOCKS := 0.25 * 231e6 * 12.0
const ASK := 220.0
const STEP := 4000.0
const ROOM := 1 << 20           # so many are written down at the most, half of each sort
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
		INSIDE_L, INSIDE_R, HOLE_L, HOLE_R, FAR_ZONE, FAR_OUT, X0_L, X0_R, Y0_L, Y0_R, X1_L, X1_R, Y1_L, Y1_R, PICKED, FOLLOWED, TOLD, WORK }
const COUNTS := WORK + 2 * PASSES     # WORK: of each pass the questions and the steps, of every 64 rays side by side those of the one with the most: the others wait for it
const TELL := 12                # of the pixels STRAY or HOLE in a picture so many are told of, whichever come first: four floats each after COUNTS
const SHADER := """
#version 450
#define %s
const int EDGE = %d;
const int MARKS = %d;
const int EVERY = %d;
const float NEAR_RAY = %f, NEAR_PIXEL = %f, NEAR_TEXELS = %f, DEEP = %f;
const int TELL = %d;
const float WIDE = %f;
const int AROUND = %d, LATTICE = %d;
const uint RAYS = %du, PASS = %du, ROOM = %du, PASSES = (RAYS + PASS - 1u) / PASS;
#if defined(GATE) || defined(SHARE)
layout(local_size_x = 1) in;
#elif defined(FOLLOW)
layout(local_size_x = 64) in;
#else
layout(local_size_x = 8, local_size_y = 8) in;
#endif
layout(set = 0, binding = 0) uniform sampler2DArray eyes;   // the picture; TEXELS: foveation's texture
layout(set = 0, binding = 1, std430) buffer Counts { uint id, seen, black[2], undrawn[2], asked[2], missing[2], body[2], stray[2], loose[2], inside[2], hole[2], far[2], x0[2], y0[2], x1[2], y1[2], picked, followed, told, work[2u * PASSES]; float tell[]; } c;     // tell: the pixel; the eye, 2 more for a texel, 4 for a HOLE; how far off a body is, pixels. far: of a body in the zone, of one out of it
layout(set = 0, binding = 2, std430) buffer Kept { uint id, w, h, pad; uint rgba[]; } k;
#ifndef KEEP
layout(set = 0, binding = 3, std430) buffer Args { uint x, y, z, held; } a;
layout(set = 0, binding = 4, std430) buffer Known { uint bits[]; } known;
#endif
#if defined(TEXELS) || defined(FOLLOW)
layout(set = 0, binding = 6) uniform sampler2D warp;
#endif
#if defined(PICK) || defined(SHARE) || defined(FOLLOW)
layout(set = 0, binding = 7, std430) buffer List { uint n[2], some[2], at[]; } list;      // how many there are to ask and how many are, of those along a colour's edge, from the first on, and of the others, from the last back; each: x, y << 14, the eye << 28, a body's colour << 29, a texel << 30
#endif
#ifdef SHARE
layout(set = 0, binding = 8, std430) buffer Go { uvec4 of[]; } go;      // FOLLOW's dispatches
#endif
layout(push_constant, std430) uniform Push { ivec2 size; uint id, enough; float dark, light; int learn; float pure; vec2 marks[2 * MARKS]; uvec4 from; } p;   // learn: 2 if a body of MARK is in the picture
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
#if defined(TEXELS) || defined(FOLLOW)
// Back through the warp (docs/geometry.md, «Фовеация»): the pixel the ray of a texel is of, if it has one
bool texel_on(ivec2 at, int z, out vec2 on) {
	vec4 fovea = z == 0 ? truth.fovea[0] : truth.fovea[1];
	vec2 n = texelFetch(warp, ivec2(1, z), 0).zw, off_ = vec2(at) + 0.5 - texelFetch(warp, ivec2(0, z), 0).zw;
	float rho = length(off_);
	on = fovea.xy + off_ * (rho > fovea.z ? (fovea.z + sinh(fovea.w * (rho - fovea.z)) / fovea.w) / rho : 1.0);
	return all(lessThan(vec2(at), n));
}
#endif
#if defined(TEXELS) || defined(PICK) || defined(FOLLOW)
// how much farther from the fovea's edge than texels are as wide as pixels, in those
float past_(vec2 on, int z) {
	vec4 fovea = z == 0 ? truth.fovea[0] : truth.fovea[1];
	return fovea.w * max(distance(on, fovea.xy) - fovea.z, 0.0);
}
#endif
#ifdef PICK
#ifdef TEXELS
#define LIGHT 1.0
#else
#define LIGHT p.light
#endif
// whether it is a body's colour
bool coloured(ivec3 at) {
	vec3 v = LIGHT * texelFetch(eyes, at, 0).rgb;
	return v.b > p.dark && v.b > p.pure * max(v.r, v.g) || p.learn == 2 && v.r > p.dark && v.r > p.pure * max(v.g, v.b);
}
#endif
#ifdef FOLLOW
void tell(vec2 on, int what, float off) {
	uint n = atomicAdd(c.told, 1u);
	if (n >= uint(TELL)) return;
	c.tell[4u * n] = on.x;
	c.tell[4u * n + 1u] = on.y;
	c.tell[4u * n + 2u] = float(what);
	c.tell[4u * n + 3u] = off;
}
shared uint most_asks, most_steps;
void follow() {
	uint n = p.from.x + gl_GlobalInvocationID.x, sort_ = 0u;
	if (n >= list.some[0]) {
		n -= list.some[0];
		sort_ = 1u;
	}
	uint some = list.some[sort_], all_ = min(list.n[sort_], ROOM / 2u);
	if (n >= some) return;
	if (some < all_) n = min(uint(float(n) * (float(all_) / float(some))), all_ - 1u);
	uint what = list.at[sort_ == 0u ? n : ROOM - 1u - n];
	int z = int(what >> 28 & 1u);
	ivec3 at = ivec3(what & 16383u, what >> 14 & 16383u, z);
	bool mine = (what >> 29 & 1u) != 0u, texel = (what >> 30 & 1u) != 0u;
	vec2 on = vec2(at.xy) + 0.5;
	if (texel) texel_on(at.xy, z, on);
	vec2 clip = 2.0 * on / vec2(p.size) - 1.0;
	vec3 rx = z == 0 ? truth.ray[0].xyz : truth.ray[3].xyz, ry = z == 0 ? truth.ray[1].xyz : truth.ray[4].xyz, r1 = z == 0 ? truth.ray[2].xyz : truth.ray[5].xyz;
	vec3 to = clip.x * rx + clip.y * ry + r1, d = normalize(to);
	float pixel = distance(d, normalize(to + 2.0 / float(p.size.x) * rx)), past = past_(on, z);
	vec2 near_ = vec2(NEAR_RAY, texel ? NEAR_RAY : NEAR_PIXEL + NEAR_TEXELS * (sqrt(1.0 + past * past) - 1.0));
	bool whole = rj_follow(z, d, mine ? max(near_.x, near_.y) * pixel : 0.0, DEEP * pixel);
	if (mine) {
		atomicAdd(c.body[z], 1u);
		if (texel) rj_off.x = RJ_NONE;      // (none in the zone is in that texture)
		vec2 off = rj_off / pixel, share = off / near_;
		int of = share.x <= share.y ? 0 : 1;
		float by = of == 0 ? off.x : off.y, wide = of == 0 ? rj_wide.x : rj_wide.y;
		bool there = min(share.x, share.y) <= 1.0;
		// (where a pixel is as wide as the bodies are, no body is a pixel wide: by the ray that winds round the throat for ever)
		if (!whole && !there || there && by > 0.0 && wide * pixel > WIDE) atomicAdd(c.loose[z], 1u);
		else if (there) atomicMax(c.far[of], uint(1000.0 * by));
		else {
			atomicAdd(c.stray[z], 1u);
			tell(on, z + (texel ? 2 : 0), min(min(off.x, off.y), 1e6));
		}
	}
	if (!texel && rj_deep > DEEP * pixel) {
		atomicAdd(c.inside[z], 1u);
		// (black there is counted already)
		if (!mine && !hidden(at.xy, z)) {
			atomicAdd(c.hole[z], 1u);
			tell(on, z + 4, rj_deep / pixel);
		}
	}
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
#elif defined(PICK)
	int z = at.z;
#ifdef TEXELS
	vec2 on;
	if (!texel_on(at.xy, z, on)) return;
	float far_ = past_(on, z);
#else
	if (any(greaterThanEqual(at.xy, p.size))) return;
#endif
	bool mine = coloured(at);
#ifdef TEXELS
	if (!mine || !shown(on, sqrt(1.0 + far_ * far_), z)) return;
#endif
	// all along the edges of a colour, and one in EVERY within it and out of it
	bool one = (uint(at.x + LATTICE * at.y) + p.id) %% uint(EVERY) == 0u, alike = true;
	ivec2 last = textureSize(eyes, 0).xy - 1;
	for (int i = 0; i < 4 * (mine ? 1 : AROUND) && alike; i++) {
		int side = i & 3, far = (i >> 2) + 1;
		ivec2 q = clamp(at.xy + far * (side < 2 ? ivec2(2 * side - 1, 0) : ivec2(0, 2 * side - 5)), ivec2(0), last);
		alike = coloured(ivec3(q, z)) == mine;
	}
	if (alike && !one) return;
	uint sort_ = mine && !alike ? 0u : 1u, n = atomicAdd(list.n[sort_], 1u);
	if (n < ROOM / 2u) list.at[sort_ == 0u ? n : ROOM - 1u - n] = uint(at.x) | uint(at.y) << 14 | uint(z) << 28 | (mine ? 1u << 29 : 0u)
#ifdef TEXELS
			| 1u << 30
#endif
			;
#elif defined(SHARE)
	list.some[0] = min(min(list.n[0], ROOM / 2u), RAYS);
	list.some[1] = min(min(list.n[1], ROOM / 2u), RAYS - list.some[0]);
	uint all_ = list.some[0] + list.some[1];
	c.picked = list.n[0] + list.n[1];
	c.followed = all_;
	for (uint i = 0u; i < PASSES; i++) go.of[i] = uvec4((clamp(int(all_) - int(i * PASS), 0, int(PASS)) + 63) / 64, 1u, 1u, 0u);
#elif defined(FOLLOW)
	if (gl_LocalInvocationIndex == 0u) most_asks = most_steps = 0u;
	barrier();
	rj_work = rj_pieces = 0;
	follow();
	atomicMax(most_asks, uint(rj_work));
	atomicMax(most_steps, uint(rj_pieces));
	barrier();
	if (gl_LocalInvocationIndex == 0u) {
		atomicAdd(c.work[2u * (p.from.x / PASS)], most_asks);
		atomicAdd(c.work[2u * (p.from.x / PASS) + 1u], most_steps);
	}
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

var longest := 0.0              # GPU ms, the most that one of its passes took since the watch began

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
var _list: RID                  # the pixels to ask (PICK), and how many passes follow their rays
var _go: RID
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
	longest = 0.0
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
	for r: RID in _shaders.values() + [_sampler, _counts, _args, _list, _go, _kept, _known]:
		if r.is_valid():
			_rd.free_rid(r)


func _build() -> bool:
	_rd = RenderingServer.get_rendering_device()
	for kind in ["COUNT", "GATE", "KEEP", "PICK", "TEXELS", "SHARE", "FOLLOW"]:
		var src := RDShaderSource.new()
		src.source_compute = SHADER % ["PICK\n#define TEXELS" if kind == "TEXELS" else kind, EDGE, MARKS, EVERY, NEAR_RAY, NEAR_PIXEL, NEAR_TEXELS, DEEP, TELL, WIDE,
				AROUND, LATTICE, RAYS, PASS, ROOM, SHRINK]
		if kind in ["PICK", "TEXELS", "FOLLOW"]:
			var code := func(file: String) -> String: return (load("res://shaders/%s.gdshaderinc" % file) as ShaderInclude).code
			# (before the first of the functions that read it)
			src.source_compute = src.source_compute.replace("#ifndef KEEP\n// whether the lenses", code.call("layout") + "\n" + code.call("ray_judge") + "\n#ifndef KEEP\n// whether the lenses")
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
	_list = _rd.storage_buffer_create(16 + 4 * ROOM)
	_go = _rd.storage_buffer_create(16 * ceili(RAYS / float(PASS)), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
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
	_time()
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
	push.append_array(PackedInt32Array([0, 0, 0, 0]).to_byte_array())
	var by := Vector3i(ceili(size.x / 8.0), ceili(size.y / 8.0), 2)
	var all := {0: tex, 1: _counts, 2: _kept, 3: _args, 4: _known}
	_pass("COUNT", push, all, by)
	if judge and judge.truth.is_valid() and not learn:
		var fov := judge.foveation()
		_rd.buffer_clear(_list, 0, 16)
		var true_ := all.merged({5: judge.truth, 6: fov._warp, 7: _list, 8: _go})
		_pass("PICK", push, true_, by)
		# (linear, whatever the picture is)
		var texels := push.duplicate()
		texels.encode_float(16, Color(BLACK, 0.0, 0.0).srgb_to_linear().r)
		texels.encode_float(28, PURE_LINEAR)
		_pass("TEXELS", texels, true_.merged({0: fov._tex}, true), Vector3i(ceili(fov._n.x / 8.0), ceili(fov._n.y / 8.0), 2))
		_pass("SHARE", push, true_, Vector3i.ONE)
		for from in range(0, RAYS, PASS):
			push.encode_u32(PUSH_FROM, from)
			_pass("FOLLOW", push, true_, Vector3i.ZERO, _go, 16 * (from / PASS))
	_pass("GATE", push, all, Vector3i.ONE)
	_pass("KEEP", push, {0: tex, 1: _counts, 2: _kept}, Vector3i.ZERO, _args)
	_rd.capture_timestamp(STAMP + "done")
	_rd.buffer_get_data_async(_counts, _read)
	if _wanted:
		_wanted = false
		_rd.buffer_get_data_async(_kept, _taken)
		_release()


## A core's clocks that each pass following rays takes the headset, by what the picture's counts say of its work.
static func clocks(n: PackedInt32Array) -> Array:
	return range(PASSES).map(func(i: int) -> float: return ASK * n[WORK + 2 * i] + STEP * n[WORK + 2 * i + 1])


## How long the passes of the last picture took that the GPU has finished.
func _time() -> void:
	var since := 0
	for i in _rd.get_captured_timestamps_count():
		var now := _rd.get_captured_timestamp_gpu_time(i)
		if since > 0:
			longest = maxf(longest, (now - since) / 1e6)
		var of := _rd.get_captured_timestamp_name(i)
		since = now if of.begins_with(STAMP) and of != STAMP + "done" else 0


## given: what is at each binding. groups zero: as many as are written at at in by.
func _pass(kind: String, push: PackedByteArray, given: Dictionary, groups: Vector3i, by := RID(), at := 0) -> void:
	var us: Array[RDUniform] = []
	for binding: int in given:
		var u := RDUniform.new()
		u.binding = binding
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE if binding in [0, 6] else RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		if binding in [0, 6]:
			u.add_id(_sampler)
		u.add_id(given[binding])
		us.append(u)
	_rd.capture_timestamp(STAMP + kind)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[kind], 0, us), 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	if groups == Vector3i.ZERO:
		_rd.compute_list_dispatch_indirect(cl, by, at)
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
