"""What a pixel shows of balls and cubes in the curved zone: foveation's own passes for them (godot/shaders/zone_passes.gdshaderinc) and the
calculation of its pixels (zone_cell.gdshaderinc), on a GPU, float32, against rays integrated by DOP853 (ref/geo.py) in float64 and the
bodies' own definition: a ball's points by their distance from its centre in R^4, a cube's by its 4D box (BallWorld).

Each case shoots a ray from an eye anywhere, on the cylinder, on a fillet, at a join or out in a flat
world, takes a point of it, and puts a body near that point: so the body can stand on any piece of the
way or across two of them, and the image can be any the ray makes on its way. The reference samples
the whole way and takes the first way in, or the way out of a body the eye is in, as one in ten is. The app's answer is of the cells the ray's
pixel is in, as the GPU would draw them. It may be that of a ray up to APART off, a third of a pixel, and what grazes a body so may meet it or not.

And which cells are drawn loses nothing: many rays at a body, from eyes and to bodies anywhere, show the same by those as by the cells of everything that comes near it
(Foveation.Shows.CELLS), in a wide picture and in a narrow one; and what the floor is said to hide the reference's ray goes under the floor before it.
Where a body could have a slit the rays are not left to chance: they are asked for where two pieces of the way meet, where two spans of the picture do, and along the sides of cubes.
   python3 ref/test_bodies.py [--seed N] [--cases N] [--part K/N] [rho0,R,cylinder ...]
One part of N is for CI (.github/workflows/ci.yml): the parts together are all of it (shared_out)."""
import collections
import concurrent.futures
import math
import os
import re
import sys
import time
import in_flake  # noqa: F401
import numpy as np
import moderngl
import app
from scipy import integrate, optimize
from geo import Space, plane_rhs
from inputs import APP, LAYOUT
import test_gpu as tg

# what foveation.gd puts before its passes
APP = (tg.SHADERS.parent / 'foveation.gd').read_text()
APP = [f'#define {k} {v}' for k, v in re.findall(r'^const (CLEAR_BINS|FILL_ROWS|LISTS|HIDDEN_SIDE|HIDDEN_REACH) := ([\d.]+)', APP, re.M)] \
    + [f'#define {name} {k:.1f}' for k, name in enumerate(re.search(r'enum Shows \{(.*?)\}', APP)[1].split(', '))]
LOOK = {k: np.array([float(x) for x in v.split(',')]) for k, v in re.findall(r'const (?:float|vec3) LOOK_(\w+) = (?:vec3\()?([-\d., ]+)\)?;', (tg.SHADERS / 'look.gdshaderinc').read_text())}

# Throats (rho0, R, the cylinder's length), metres. Length below 0: the fillets meet at a crease.
SHAPES = [(3, 1, 8), (3, 1, 0), (3, 1, 80), (3, 1, -1.2), (3, 0.25, 8), (3, 0.03, 2), (0.3, 1, 4), (1, 3.5, 3),
          (6, 3, 0), (0.1, 0.05, 0.3), (0.5, 8, 1), (4, 0.5, -0.5)]
ANY = 8                      # and as many drawn anew for each seed (any_shape)
GRAZE = 1e-4                 # m
ULPS = 3e-6                  # of the throat's size: float32's last digits of a place there, and as many times more as a
                             # ray may wind round a neck narrower than its bend (sqrt(R / rho0) or so), which it sums
TURN = 4e-7                  # and of a ray's whole turn round the throat
APART = 2.5e-4               # rad: a third of the headset's pixel
ON_BODY = 1.2e-4             # m: what a pixel shows is on the body to that (zone_cell's ZONE_ON, and float32)
WITH_ROOM = 1.0              # m: a throat no narrower has room for all the cells of any body here (docs/geometry.md, «Куски картинки»); a narrower one says how many it had none for
MAX_FINE = 0.03              # of a throat's rays so many at most may be of images finer than a third of a pixel
MAX_NEAR = 0.06              # of those that meet a body so many at most may have their answer from another ray that near (rays_near): in a throat as narrow as an arm up to 0.045
MAX_PAIRS_NEAR = 2           # and so many rays of a throat's pairs, of some ten thousands: one in millions does
LIGHT = 0.02                 # rad: the light's direction there, and the space's normal: at a body's outline a fiftieth of its light, less elsewhere
POINT, LENGTH = 1e-3, 1e-3    # m, and a share of the way or of the throat: the length to the way in
RAY = 80.0                   # m: the reference follows a ray this far
DEEP, DEEP_SHARE = 1000.0, 0.05      # m: and one in so many of those that wind round a cylinder, past many turns, which the pixel looks through by strides (zone_cell)
STEP = 4e-3                  # m: its samples

# Issue #147's cubes, on the app's throat (docs/issues/147 on the branch docs/issue-media, repro.gd's
# log): the axis 1e-4 rad off a corner, 1e-3 rad off a face's point, 1e-4 rad off a corner, through a
# corner. C, E1, E2, E3, the half size, the eye's direction from the centre
ISSUE_147 = (
    ((2.969605684, 0.238620833, 0.352848709, 1.871206522), (-0.035447560, 0.193725392, 0.167319223, -0.966032267),
     (-0.105392635, 0.931379139, 0.257130325, 0.235178977), (-0.088295490, -0.297786236, 0.944486499, 0.107110150), 0.25,
     (0.999947369, 0.009940772, 0.002540309)),
    ((2.955003500, -0.376517773, 0.355231017, -1.541054130), (0.118200965, 0.947049677, 0.020540997, 0.297831506),
     (-0.063462868, -0.289088637, 0.221506521, 0.929158270), (-0.108506903, 0.061425351, 0.967725158, -0.219000593), 0.3,
     (0.999943316, -0.010646766, 0.000235083)),
    ((2.970422268, 0.376555264, -0.186543465, -0.707098782), (0.125366583, -0.978970706, 0.020129848, 0.159669697),
     (-0.000038873, 0.158904359, 0.320144147, 0.933947086), (-0.062486708, 0.024717567, -0.945111692, 0.319763064), 0.3,
     (0.999962211, 0.008213704, 0.002850926)),
    ((2.980897903, 0.333923757, 0.052381247, 1.610111237), (-0.007974274, 0.001796874, 0.442342788, -0.896808863),
     (-0.104284145, 0.964974403, -0.217015311, -0.104180135), (-0.041899271, 0.237553492, 0.870018721, 0.429977298), 0.25,
     (0.999943137, 0.010663752, -0.000186108)))
# Issue #77's: they had holes from inside of the throat's mouth, on the same throat. No third axis
ISSUE_77 = (
    ((3.825427532, 0.126773179, 0.310519129, 4.987133503), (-0.952965200, 0.252516150, 0.071734212, -0.151482910),
     (-0.001319289, -0.271783829, 0.962295294, 0.010938071), 0.3, (0.999943137, 0.010500097, -0.001873189)),
    ((3.162171841, 0.266375750, -0.217581943, -4.573539257), (0.057305478, -0.979798853, 0.183892965, 0.053792402),
     (-0.545241892, 0.061447907, 0.265407622, 0.792776287), 0.3, (0.999981880, 0.005873521, 0.001342451)),
    ((2.997621775, -0.115188979, -0.047679130, -4.020637035), (-0.024356324, 0.001287194, -0.849148095, 0.527591348),
     (0.009431856, 0.007397504, -0.527897537, -0.849223495), 0.15, (0.999943137, 0.010616901, 0.001019187)),
    ((3.228721857, -0.189335331, 0.229207382, 4.652695656), (0.350977123, -0.781755149, -0.274709344, 0.436129332),
     (0.057520363, 0.337173551, -0.939089060, -0.033425182), 0.3, (0.999978960, -0.006129923, -0.002123313)))
# Issue #118's, across the crease of SHAPES' fourth throat
ISSUE_118 = (
    ((-2.687423827590832, 1.8713893268675648, -0.0527926389511016, 0.08899094690332376),
     (0.6824651377251298, 0.517394151710637, 0.4302364806047505, -0.2853790432429965),
     (0.42333274624132555, -0.1890413210257455, -0.753438971887423, -0.4662429415506912),
     (-0.036988973656039606, 0.7246200462808986, -0.4970812892662616, 0.4758863269911547),
     0.3, (-0.8811198091426747, 0.465938256039439, -0.08080484821656753)),
    ((1.2442230994397867, -1.7667059579712394, 2.7125886441559977, -0.24678549401028504),
     (0.679789202619272, -0.10759394042014066, 0.5590724026780249, -0.4623291387647356),
     (-0.4533855821803089, 0.609322291742924, 0.6501323023956487, -0.02226764554026039),
     (0.5439745335434949, 0.7373740117532996, -0.3027557218320953, 0.2621263942164329),
     0.3, (-0.42762311102811695, 0.5423461027535014, -0.7231868221578178)),
    ((2.007598269839251, -2.1694359828370553, 1.455134121448123, 0.10879879665360992),
     (-0.7355464079983753, 0.23713386778616533, 0.5104148373621691, -0.3771149748153895),
     (-0.2438106960511684, 0.08023323617549966, -0.7948619863324609, -0.5498303329095863),
     (-0.46341801178264197, -0.8494516072021121, -0.1029589565421848, 0.23038048234370104),
     0.3, (-0.5864788537320075, 0.645062996044689, -0.48983291565496095)),
)
TURNS, TURN_RAYS, TURN_BODIES = 40, 3000, 8        # past so many turns along the cylinder, rays to a body and bodies to a throat whose first turn is known exactly (turn_checks)
SKEW = 0.5                   # rad: how far askew the pixels lie of the way off the eye's direction
FINE = 2e-7                  # rad: to either side of a ray, for how fast its point goes
COLOUR = 0.004               # one of 255
MIXED = 0.014                # and of its light where a cube's dark edge is mixed over the pixel: a twentieth of that wider or narrower, a step of the screen's (zone_spread has it by the stretch)
WHOLE, WHOLE_RAYS = 0.1, 600      # eyes with a body to the cases, and rays to each, for what the cells lose
UNSEEN = 15e3                # m: past that a body is thinner than any pixel (zone_passes.gdshaderinc has no more of a way)
PAIRS, PAIR_RAYS = 60, 600   # so many pictures a throat of two bodies, one before the other, and rays at either (pair_checks)
RULE_EACH = 15                # one in so many pairs shows that the rule for an image more takes right ones and no others
HELD_RAYS = 24                # so many rays all over each body of held_places, and as many along the borders of the places it is drawn by
THROAT_COST = 3.0            # of a throat's checks to those of a fault, in time (shared_out)
CHORD = 1e-3                  # m: how far off the space a face by the eye may be between its corners (held_against)
PICTURE_RAYS = 400           # at each body right ahead (picture_checks)
IN_RAYS, IN_ASKED = 2000, 12   # at each body by the eye, and so many of them at the most of the exact way (in_checks)
OUT_RAYS = 1000              # from each eye just under a surface (out_checks)
SIDES, SIDE_RAYS = 120, 1000  # so many cubes a throat that a ray runs along a side of, and rays by that side, up to three pixels off
JOINTS = 200                 # so many places of each where two pieces of the way meet
# So many turns a pixel may try of a body before the eye, and of one that the eye is in (that is by steps of a fifth of its size, or of half that, from end to end). Of 80 throats two had a ray that tried 31 and 35, past a
# gap in where its way is in a cube's corner, and the rest up to 15. All is far from where a pixel gives up and shows nothing (ZONE_TRIES): a shape of throat that takes more fails here, before a picture has a hole
MOST_TRIES = 64, 40
# What the shaders hold for broken (ZONE_SOUND), and the most they list at once (ZONE_MANY): no throat's own numbers come near either, as past it a body would lose a piece
ZONE_SOUND, ZONE_MANY = (float(re.search(rf'const float {name} = ([\d.e]+);', (tg.SHADERS / file).read_text())[1]) for name, file in (('ZONE_SOUND', 'zone_cell.gdshaderinc'), ('ZONE_MANY', 'zone_passes.gdshaderinc')))
MAX_SLITS = 1e-3             # of the rays there so many at most may be in neither piece, in a throat narrower than WITH_ROOM, with bodies as wide as it is. In a wider one none
JOINT_WAYS = 6               # and so many of a body's rays that enter it there have the ways compared by which each of the two asks (Pixels.curves): they may be apart by no more than what a
                             # piece is asked for past its end (docs/geometry.md, «Стыки участков»)
NEAR_AXIS = 40               # rays to each of them from either side, by its size next to the eye's direction

# The pixel of a ray in each cell of the picture, as the GPU draws it (zone_bodies.gdshaderinc): a cell is two flat triangles, over which its corners' numbers go
# evenly in space. Out: (is the ray in it and meets the body there, 1, or 2 if its texture may show the floor before it, and 8 for each turn it tried and 4 if the eye is in it; or not, and a quarter of that below nought; the way there, its colour), where, how the light goes there, the space's normal (R^4)
PIXEL = f'const float PIXEL = {3.0 * APART};' + '''
layout(local_size_x = 64) in;
layout(binding = 12) uniform sampler2D ways_tex;
layout(binding = 13) uniform sampler2D halves_tex;
layout(binding = 14) uniform sampler2D cells_tex;
layout(binding = 1, std430) writeonly buffer Out { vec4 o[]; };
// a ray (along the eye's outward direction, then across, R^3) in each of so many cells; or so many pairs of a ray and a cell
uniform vec4 the_ray;
uniform int cells, pairs, eye;          // (eye: whose cells)
uniform bool cubes;                     // the cells are of one
uniform int known_cells;                // so many of them know their turn, and the rest are of the other list (zone_cell_at)
layout(binding = 2, std430) readonly buffer Rays { vec4 rays_in[]; };
layout(binding = 4, std430) readonly buffer Pairs { uvec2 pair[]; };
vec4 row(int k) { return texelFetch(ways_tex, ivec2(ZONE_WAY * (k >> 8 & 0xffffff) % (ZONE_WAY * ZONE_ROW) + (k & 255), (k >> 8) / ZONE_ROW), 0); }
vec4 half_row(int k) { return texelFetch(halves_tex, ivec2(ZONE_WAY_HALF * (k >> 8 & 0xffffff) % (ZONE_WAY_HALF * ZONE_ROW) + (k & 255), (k >> 8) / ZONE_ROW), 0); }
void main() {
	int at_ = int(gl_GlobalInvocationID.x), m = pairs > 0 ? int(pair[at_].y) : at_;
	if (at_ >= max(cells, pairs)) return;
	vec4 ray = pairs > 0 ? rays_in[pair[at_].x] : the_ray;
	for (int k = 0; k < 4; k++) o[4 * at_ + k] = vec4(0.0);
	vec4 cell = texelFetch(cells_tex, zone_cell_at(m < known_cells ? m : m - known_cells, (cubes ? 1 : 0) + (m < known_cells ? 0 : 2)), 0);
	int n = zone_cell_stretch(cell) << 8, which = int(row(n + 3).z);
	if ((which >> 4 & 1) != eye) return;
	int i = ZONE_BODY * (which & 15);
	vec3 en = EYE(0, uint(eye)).yzw;
	vec4 aside = geo_aside(zb.body[i].xyz, en);
	float side = aside.w, other = (which & 32) != 0 ? -1.0 : 1.0;
	vec3 t = aside.xyz, u = cross(en, t);
	vec3 to = vec3(ray.x, dot(ray.yzw, t), dot(ray.yzw, u)), d[4];
	for (int j = 0; j < 4; j++) d[j] = zone_corner(j, cell, row(n + 3), row(n + 4), zone_past(PIXEL));
	mat4 axes = zone_axes(zb.body[i + 1].x < 0.0, mat4(zb.body[i + 2], zb.body[i + 3], zb.body[i + 4], zb.body[i + 5]), en, t);
	uvec4 slope = zone_pack_slope(row(n + 6), vec4(0.0)), en_w = zone_pack_unit(vec4(en, 0.0) * axes, vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w));
	float size = zb.body[i + 1].x;
	vec4 from = EYE_FROM(uint(eye), zb.body[i]);
	bool within = size > 0.0 ? dot(from, from) < size * size : all(lessThan(abs(from * axes), vec4(-size)));
	// (a GPU rounds the corners to a 256th of a pixel, so for sure it draws only what is so far within its four edges)
	for (int k = 0; k < 4; k++) {
		// (two corners are one where a cell comes to the eye's direction)
		ivec4 of_ = ivec4[4](ivec4(0, 1, 2, 3), ivec4(2, 3, 0, 1), ivec4(0, 2, 1, 3), ivec4(1, 3, 0, 2))[k];
		dvec3 edge = cross(dvec3(d[of_.x]), dvec3(d[of_.y]));
		// (and that one is rounded alike for all cells that have it: an edge from there is off by less the nearer to it. To float32's last digits it is there: pi itself is 9e-8 off)
		vec3 off = vec3(length(d[of_.x].yz), length(d[of_.y].yz), length(to.yz)) / max(abs(vec3(d[of_.x].x, d[of_.y].x, to.x)), 1e-9);
		// (between two such there is no edge. Straight back, where a sine of float32's pi is not nought, this one was asked for a 256th of a pixel too)
		if (max(off.x, off.y) < 3e-7) continue;
		float rounded = min(off.x, off.y) < 3e-7 ? min(off.z / max(off.x, off.y), 1.0) : 1.0;
		if (dot(edge, dvec3(to)) * sign(dot(edge, dvec3(d[of_.z]) + dvec3(d[of_.w]))) < rounded * PIXEL / 256.0 * length(edge)) return;
	}
	vec4 of_cell = zone_cell_ends(cell);
	float narrow = min(row(n + 3).y * (of_cell.y - of_cell.x), row(n + 4).z * (of_cell.w - of_cell.z) * abs(sin(row(n + 3).x)));
	for (int k = 0; k < 2; k++) {
		mat3 at = k == 0 ? mat3(d[0], d[1], d[2]) : mat3(d[2], d[1], d[3]);         // (Renderer._cells_mesh)
		if (!(abs(determinant(dmat3(at))) > 1e-30LF)) continue;
		vec3 b = vec3(inverse(dmat3(at)) * dvec3(to));
		float sum = b.x + b.y + b.z;
		// (a thousandth of a pixel past its edge is in it: float32 has not more digits of an angle)
		if (!(sum > 0.0) || any(lessThan(b, vec3(-sum * (1e-5 + 1e-6 / narrow))))) continue;
		vec3 D = at * (b / sum);
		vec4 p, dp, spread;
		vec3 goes_at;
		float way, turn, place;
		zone_tries = 0;
		if (!zone_pixel(other * vec4(D.y * t + D.z * u, 0.0) * axes, D.x, vec4(geo_sincos(row(n + 3).x).yx, 1.0 / row(n + 3).y, side), zone_most(zone_past(PIXEL), row(n + 3).y), zone_cell_spin(cell, row(n + 3), row(n + 5)), row(n), row(n + 1), row(n + 2),
				zone_slope(slope, zone_slope_most(row(n + 6))), half_row(n), half_row(n + 1), half_row(n + 2), half_row(n + 3), half_row(n + 4), half_row(n + 5),
				zb.body[i + 1].x, within, zone_first_unit(en_w), vec4(side * t, 0.0) * axes, vec4(zb.body[i].xyz, 0.0) * axes, zb.body[i].w, zone_second_unit(en_w), PIXEL, p, dp, way, turn, place, spread, goes_at)) { o[4 * at_].x = -float(2 * zone_tries + int(within)); return; }
		vec4 N = zone_normal(p, vec4(zb.body[i].xyz, 0.0) * axes, zb.body[i].w, zone_second_unit(en_w));
		// (its colour as zone_bodies.gdshaderinc has it)
		vec4 along_t = other * vec4(D.y * t + D.z * u, 0.0) * axes, up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z);
		vec3 goes_by = zone_spread(row(n + 4), row(n + 5), half_row(n), half_row(n + 1));
		vec3 colour = zone_colour(vec3(1.0), zb.body[i + 1].x, p, dp, vec4(zb.body[i].xyz, 0.0) * axes, zb.body[i].w, up, zone_second_unit(en_w), zone_pack_unit(look_sun4(1e6) * axes, look_sun4(-1e6) * axes),
				zone_first_unit(en_w), along_t / length(along_t), zone_goes(goes_at, goes_by, place, turn, spread), PIXEL);
		// (2: its texture may show the floor before it)
		vec3 P = zb.body[i].xyz + (axes * p).xyz;
		vec3 T = normalize(D.y * t + D.z * u);
		int floor_ = zone_floor(g_lift, en.z, T.z, vec2(dot(P, en), dot(P, T)), zone_round(g_lift, EYE(4, uint(eye)).x, en.z, row(n + 3)), turn);
		if (floor_ == 2) { o[4 * at_].x = -float(2 * zone_tries + int(within)); return; }
		o[4 * at_] = vec4((floor_ == 1 ? 2.0 : 1.0) + 4.0 * float(2 * zone_tries + int(within)), way, uintBitsToFloat(packHalf2x16(colour.xy)), colour.z);
		o[4 * at_ + 1] = zb.body[i] + axes * p;
		o[4 * at_ + 2] = axes * dp;
		o[4 * at_ + 3] = axes * N;
		return;
	}
}
'''

# The same of the places without cells (zone_middles.gdshaderinc): a middle's or an edge's two triangles, each corner by its own ray, and what the pixels make of what goes evenly between them
edge_of = PIXEL[PIXEL.index('\t// (a GPU rounds the corners'):PIXEL.index('\tvec4 of_cell = ')]
FACE = PIXEL[:PIXEL.index('void main() {')].replace('layout(binding = 14) uniform sampler2D cells_tex', 'layout(binding = 15) uniform sampler2D faces_tex') + '''
vec3 D3(vec4 to, vec3 t, vec3 u) { return vec3(to.x, dot(to.yzw, t), dot(to.yzw, u)); }
void main() {
	int at_ = int(gl_GlobalInvocationID.x);
	if (at_ >= pairs) return;
	int m = int(pair[at_].y), list = m / MIDDLE_ROOM;
	for (int k = 0; k < 4; k++) o[4 * at_ + k] = vec4(0.0);
	vec4 record = texelFetch(faces_tex, ivec2(m % CELL_ROW, m / CELL_ROW), 0);
	int n = zone_cell_stretch(record) << 8, which = int(row(n + 3).z);
	if ((which >> 4 & 1) != eye) return;
	int i = ZONE_BODY * (which & 15);
	bool cube = list == 1 || list == 2;
	vec3 en = EYE(0, uint(eye)).yzw, f1 = WALLS_FROM(en);
	vec4 aside = geo_aside(zb.body[i].xyz, en);
	float side = aside.w, size = abs(zb.body[i + 1].x);
	vec3 t = aside.xyz, u = cross(en, t), to = D3(rays_in[pair[at_].x], t, u), d[4];
	mat4 axes = cube ? mat4(zb.body[i + 2], zb.body[i + 3], zb.body[i + 4], zb.body[i + 5]) : mat4(1.0);
	vec4 from = EYE_FROM(uint(eye), zb.body[i]) * axes;
	bool within = zone_face_inside(from, size, cube);
	ZoneFaceWay a[4];
	vec4 p_[4], dp_[4];
	float far[4];
	for (int j = 0; j < 4; j++) {
		vec2 at, sc;
		float chi = zone_face_corner(j, record, row(n + 3), zone_past(PIXEL), sc, at);
		vec3 round_ = at.y * f1 + at.x * cross(en, f1);
		d[j] = D3(vec4(sc.y, sc.x * round_), t, u);
		a[j] = zone_face_way(record, ZoneFaceRows(row(n), row(n + 1), row(n + 2), row(n + 3), row(n + 5), row(n + 6), half_row(n), half_row(n + 1), half_row(n + 2), half_row(n + 3), half_row(n + 4), half_row(n + 5)), chi, round_, axes, en, t, side);
		far[j] = length(from);
		if (list < 2) {
			float s = zone_face_through(record, a[j], size, cube, within);
			p_[j] = a[j].a0 + s * (a[j].a1 + s * (a[j].a2 + s * a[j].a3));
			dp_[j] = a[j].a1 + s * (2.0 * a[j].a2 + 3.0 * s * a[j].a3);
			far[j] = a[j].metres.x + s * a[j].metres.y;
		}
	}
''' + edge_of + '''	float narrow = min(row(n + 3).y, PER_WALL / floor(record.z / 8.0) * abs(sin(row(n + 3).x)));
	for (int k = 0; k < 2; k++) {
		ivec3 v = k == 0 ? ivec3(0, 1, 2) : ivec3(2, 1, 3);
		dmat3 at = dmat3(far[v.x] * d[v.x], far[v.y] * d[v.y], far[v.z] * d[v.z]);
		// (two corners are one where a place comes to the eye's direction, and then one of the two triangles is none)
		if (!(abs(determinant(at)) > 1e-7LF * length(at[0]) * length(at[1]) * length(at[2]) * length(d[v.x] - d[v.y]))) continue;
		// (where the pixel's ray and those of the next two go through the triangle's plane)
		dvec3 next[3] = dvec3[3](dvec3(to), dvec3(to) + PIXEL * dvec3(normalize(cross(to, vec3(0.3, 0.5, 0.8)))), dvec3(0.0));
		next[2] = dvec3(to) + PIXEL * dvec3(normalize(cross(to, vec3(next[1] - next[0]))));
		vec3 b[3];
		double sum = 0.0;
		for (int q = 0; q < 3; q++) {
			dvec3 b_ = inverse(at) * next[q];
			double all_ = b_.x + b_.y + b_.z;
			b[q] = vec3(b_ / all_);
			if (q == 0) sum = all_;
		}
		if (!(sum > 0.0) || any(lessThan(b[0], vec3(-(1e-5 + 1e-6 / narrow))))) continue;
		#define MIX(of, q) (b[q].x * (of(v.x)) + b[q].y * (of(v.y)) + b[q].z * (of(v.z)))
		vec4 p, dp, N;
		vec3 lit, colour = vec3(0.0);
		float way, l;
		if (list < 2) {
			#define P_(j) p_[j]
			#define DP_(j) dp_[j]
			p = MIX(P_, 0);
			dp = MIX(DP_, 0);
			way = float(1.0 / sum);
			if (!cube) p *= size / length(p);
			int axis = int(record.z) & 3;
			vec4 face4 = vec4(0.0);
			face4[axis] = (int(record.z) & 4) != 0 ? 1.0 : -1.0;
			vec3 lits[3];
			for (int j = 0; j < 3; j++) lits[j] = zone_face_lit(cube ? face4 : p_[v[j]] / size, p_[v[j]], dp_[v[j]], axes, zb.body[i], l);
			lit = mat3(lits[0], lits[1], lits[2]) * b[0];
			if (cube) {
				vec2 on = zone_face_along(p.xyz, axis) / size;
				colour = zone_face_dark(on, zone_face_along(MIX(P_, 1).xyz, axis) / size - on, zone_face_along(MIX(P_, 2).xyz, axis) / size - on) * look_body(vec3(1.0), lit.x, lit.y, lit.z, l);
			} else colour = look_body(vec3(1.0), lit.x, lit.y, lit.z, l);
		} else {
			#define A0(j) a[j].a0
			#define A1(j) a[j].a1
			#define A2(j) a[j].a2
			#define A3(j) a[j].a3
			#define ALONG(q) (MIX(A0, q) + s * (MIX(A1, q) + s * (MIX(A2, q) + s * MIX(A3, q))))
			#define AM(j) a[j].metres
			vec4 a0 = MIX(A0, 0), a1 = MIX(A1, 0), a2 = MIX(A2, 0), a3 = MIX(A3, 0), n4 = vec4(0.0);
			vec2 metres = MIX(AM, 0);
			float s, dark = 1.0;
			int axis;
			if (!(cube ? zone_face_meets(a0.xyz, a1.xyz, a2.xyz, a3.xyz, metres, from, size, s, axis) : zone_face_meets_ball(a0, a1, a2, a3, metres, from, size, s))) return;
			if (!zone_face_here(s, a0, a1, a2, a3, axes, zb.body[i], half_row(n + 5).xyz, (metres.x + s * metres.y) * PIXEL, size, cube, within)) return;
			p = ALONG(0);
			dp = a1 + s * (2.0 * a2 + 3.0 * s * a3);
			way = metres.x + s * metres.y;
			if (cube) {
				n4[axis] = p[axis] < 0.0 ? -1.0 : 1.0;
				dark = zone_face_dark(zone_face_along(p.xyz, axis) / size, zone_face_goes((ALONG(1) - p).xyz, dp.xyz, axis) / size, zone_face_goes((ALONG(2) - p).xyz, dp.xyz, axis) / size);
			} else n4 = p / size;
			lit = zone_face_lit(n4, p, dp, axes, zb.body[i], l);
			colour = dark * look_body(vec3(1.0), lit.x, lit.y, lit.z, l);
		}
		N = zone_normal(p, vec4(zb.body[i].xyz, 0.0) * axes, zb.body[i].w, vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w));
		o[4 * at_] = vec4(1.0, way, uintBitsToFloat(packHalf2x16(colour.xy)), colour.z);
		o[4 * at_ + 1] = zb.body[i] + axes * p;
		o[4 * at_ + 2] = axes * dp;
		o[4 * at_ + 3] = axes * N;
		return;
	}
}
'''

# The same, but what it says is the way a cell's pixel has next to the body on its first turn: the powers 0 to 3 of t, from the throat's middle (R^4); or if rest how many metres on it is and by t, how far along
# the throat each turn takes it, and 1
CURVE = PIXEL.replace('void main() {', 'uniform bool rest;\nvoid main() {').replace('if (!zone_pixel(', 'zone_pixel(').replace('place, spread, goes_at)) { o[4 * at_].x = -float(2 * zone_tries + int(within)); return; }', '''place, spread, goes_at);
		if (zone_turns.w < 0.5) return;
		mat4 at_all = axes * zone_curve;
		at_all[0] += zb.body[i];
		if (rest) at_all[0] = zone_turns;
		for (int j = 0; j < 4; j++) o[4 * at_ + j] = at_all[j];
		return;''')
KEEP = '\nmat4 zone_curve = mat4(0.0);\nvec4 zone_turns = vec4(0.0);\nbool zone_cell(', '\tzone_curve = mat4(a0, a1, a2, a3);\n\tzone_turns = vec4(m.x, m.w, winds, 1.0);\n\treturn false;\n'


def sweep_table(ctx, uploads):
    height, width, channels = uploads['g_tab'].shape
    tex = ctx.texture((width, height), channels, dtype='f4', data=uploads['g_tab'].tobytes())
    tex.filter = (moderngl.NEAREST, moderngl.NEAREST)
    tex.repeat_x = tex.repeat_y = False
    return tex


class Pixels:
    """Foveation's own passes for one eye and one body at a time, as foveation.gd puts them together and binds them, and what a pixel shows of that."""
    BINS, STRETCHES = LAYOUT['ZONE_BINS'], LAYOUT['WAY_ROOM']
    whole = False       # each ray asked of every cell and every place there is, as the GPU does, and not of those that it is in by numbers of this file's own (picture_checks)

    def __init__(self, ctx, uploads, spoilt=None):
        """spoilt: in which file what to put in place of what, for a check to find."""
        self.ctx, self.tex = ctx, sweep_table(ctx, uploads)
        code = {name: (tg.SHADERS / f'{name}.gdshaderinc').read_text() for name in ('layout', 'foveation', 'geo', 'look', 'zone_way', 'zone_spans', 'zone_passes', 'zone_cell', 'zone_face')}
        if spoilt:
            where, *changes = spoilt
            for of, instead in zip(changes[::2], changes[1::2]):
                assert code[where].count(of) == 1, of
                code[where] = code[where].replace(of, instead)
        diagnostic = (tg.Path(tg.__file__).with_name('diagnostics.glsl')).read_text()

        def program(defines, main=None):
            passes = code['zone_passes']
            if main:
                passes = passes[:passes.index('#if defined(ZONE_RAYS)\nlayout')] + code['zone_cell'] + main
            text = code['foveation'].replace('#include_zone_passes', passes.replace('#include_zone\n', code['zone_way'] + '\n' + code['zone_spans'] + '\n'))
            text = text.replace('#include_geo_and_look', code['geo'] + '\n' + code['look'] + ('\n' + code['zone_spans'] if 'ENDS' in defines else ''))
            src = '\n'.join(('#version 450', defines, code['layout'], '#define REF_PASSES', *APP, diagnostic, text))
            return ctx.compute_shader(tg.godot_literals(src).replace('set = 0, ', ''))
        self.ends_of = program('#define ENDS')
        self.rays, self.near, self.ways, self.walls, self.cut, self.cells, self.cubes_by, self.balls_by = (program(f'#define ZONE_PASS\n#define ZONE_{name}') for name in ('RAYS', 'NEAR', 'WAYS', 'WALLS', 'CUT', 'CELLS', 'PLACES\n#define ZONE_OF_CUBES', 'PLACES'))
        # (and how many turns a pixel tries)
        loop = 'for (int i = 0; i < ZONE_TRIES; i++) {'
        assert code['zone_cell'].count(loop) == 1
        code['zone_cell'] = 'int zone_tries = 0;\n' + code['zone_cell'].replace(loop, loop + ' zone_tries++;')
        self.pixel = program('#define ZONE_PASS', PIXEL)
        whole = code['zone_cell']
        start = whole.index('\nbool zone_cell(')
        body = whole.index('{\n', start) + 2
        code['zone_cell'] = whole[:start] + KEEP[0] + whole[start + len('\nbool zone_cell('):body] + KEEP[1] + whole[body:]
        self.curve = program('#define ZONE_PASS', CURVE)
        code['zone_cell'] = whole + '\n' + code['zone_face']
        self.face = program('#define ZONE_PASS', FACE)
        code['zone_cell'] = whole
        # the same with every turn round the cylinder asked for, one after another, for as long as anything is known of the way
        for of, instead in (('else if (last - n > 2.0) {', 'else if (false) {'), ('apart = max(floor(', 'apart = 1.0 + 0.0 * max(floor('), ('i < ZONE_TRIES;', 'i < 1000000;'), ('room = g_prof.z - m.z * sign(winds) - at;', f'room = min(g_prof.z - m.z * sign(winds) - at, ({DEEP:.1f} - m.x) * each / sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds));')):
            assert of in code['zone_cell']
            code['zone_cell'] = code['zone_cell'].replace(of, instead)
        self.every = program('#define ZONE_PASS', PIXEL)
        self.space = np.zeros((5, 4), 'f4')
        self.space[0], self.space[1], self.space[4] = uploads['g_prof'], uploads['g_prof2'], uploads['g_tabx']
        self.space[2, 0] = 1e9          # no floor: what that hides tests/tiles_test.gd checks
        slots = LAYOUT['BODY_SLOTS']
        self.params = ctx.buffer(reserve=30 * 16)
        self.ends, self.bodies = ctx.buffer(reserve=96), ctx.buffer(reserve=16 * (LAYOUT['ZONE_BODY'] * slots + 1))
        self.largest = np.zeros(2)      # of the numbers of a stretch, all together, and how many one span listed at once: in shares of ZONE_SOUND and ZONE_MANY
        self.tries = [0, 0]             # the most turns any pixel tried, of a body before the eye and of one that the eye is in
        self.full = [0, 0]              # how many bodies had no room for their cells and were not asked: as the app draws them, and with none left out
        self.off_joint = []             # (apart_at_joint, of all bodies)
        self.eye = 0                    # which of the two it is; the other is far off, so numbers of the wrong one are found out
        self.of_rays, self.nears = ctx.buffer(reserve=16 * 12 * LAYOUT['ZONE_RAY'] * self.BINS), ctx.buffer(reserve=16 + 32 * self.STRETCHES)
        self.cmd, self.cubes_cmd, self.count, self.near_ways = ctx.buffer(reserve=20), ctx.buffer(reserve=20), ctx.buffer(reserve=64), ctx.buffer(reserve=16 * LAYOUT['ZONE_WAYS_ROWS'] * self.STRETCHES)
        self.turns_cmd, self.faces_cmd = [ctx.buffer(reserve=20) for _ in range(2)], [ctx.buffer(reserve=20) for _ in range(4)]
        self.places = ctx.buffer(reserve=16 + 16 * LAYOUT['ZONE_RUNS'] * self.STRETCHES)
        self.held = ctx.buffer(reserve=32 + 8 * self.STRETCHES)
        self.by_faces = 0               # so many pixels were of a middle or of a near cube's edges
        self.hidden_by = ctx.buffer(reserve=8 * (self.BINS + 2) * LAYOUT['WALL_ROUND'] * LAYOUT['WALL_ACROSS'])
        self.out = ctx.buffer(reserve=64 * LAYOUT['CELL_ROOM'])
        self.rays_in, self.pair = ctx.buffer(reserve=16 * 65536), ctx.buffer(reserve=8 * LAYOUT['CELL_ROOM'])
        rows, across = LAYOUT['WAY_ROOM'] // LAYOUT['ZONE_ROW'], LAYOUT['ZONE_ROW']
        self.tables = [ctx.texture(size, 4, dtype=to) for size, to in (((LAYOUT['ZONE_WAY'] * across, rows), 'f4'), ((LAYOUT['ZONE_WAY_HALF'] * across, rows), 'f2'),
                                                                        ((LAYOUT['CELL_ROW'], LAYOUT['CELL_ROOM'] // LAYOUT['CELL_ROW']), 'f4'),
                                                                        ((LAYOUT['CELL_ROW'], 4 * LAYOUT['MIDDLE_ROOM'] // LAYOUT['CELL_ROW']), 'f4'))]
        for t in self.tables:
            t.filter = (moderngl.NEAREST, moderngl.NEAREST)

    def work_out(self, S, el, en, C, axes, size, cube, cam, wide, lift=1e9, alone=False, also=(), walls=True):
        """How many cells the body has for an eye with that picture (cam: its axes by the outward direction and two across), and how many stretches. also: more bodies, (C, axes, size, cube) each:
        the balls come before the cubes. walls: whether what is behind a body is left out."""
        # (each Pixels has a context of its own, and the one made last is the current one: asked in that, this one's buffers and tables were those of another throat)
        self.ctx.__enter__()
        bodies = sorted([(C, axes, size, cube), *also], key=lambda b: bool(b[3]))
        for k, (C_, axes_, size_, cube_) in enumerate(bodies):
            self.bodies.write(np.r_[C_, [-size_ if cube_ else size_, 1, 1, 1], np.ravel(axes_)].astype('f4').tobytes(), offset=16 * LAYOUT['ZONE_BODY'] * k)
        cubes = sum(bool(b[3]) for b in bodies)
        # (which way a body is from the eye's direction float32 has as well as it has where that is: of one a tenth of a millimetre off it to a hundredth of a radian)
        beside = [np.linalg.norm(np.asarray(b[0][:3], float) - (np.asarray(b[0][:3], float) @ en) * np.asarray(en, float)) for b in bodies]
        self.turned = max(1e-6 * max(float(np.linalg.norm(b[0][:3])), 1.0) / max(v, 1e-9) for b, v in zip(bodies, beside))
        self.bodies.write(np.array([len(bodies) - cubes, cubes, 0, 0], 'i4').tobytes(), offset=16 * LAYOUT['ZONE_BODY'] * LAYOUT['BODY_SLOTS'])
        a, b = tg.frame_of(np.asarray(en, float))
        T = np.array([[1, 0, 0, 0], np.r_[0, a], np.r_[0, b]], float)
        ray = np.array([[wide, 0, 0, 0], [0, wide, 0, 0], [0, 0, -1, 0], [0, 0, 0, 1]], float)
        ale = abs(el)
        root = math.sin(0.5 * float(S.theta(ale)))
        eye = np.r_[[np.r_[el, en]], cam @ T, [[float(S.r(ale)), root, float(S.r(ale)) - S.rho0, 0]]]
        off = S.L + 30.0
        other = np.r_[[np.r_[-math.copysign(off, el), en]], cam @ T, [[float(S.r(off)), math.sqrt(0.5), float(S.r(off)) - S.rho0, 0]]]
        params = np.zeros((30, 4), 'f4')
        params[:5] = self.space
        params[2, 0] = lift          # (1e9: no floor)
        params[5:15] = np.r_[other, eye] if self.eye else np.r_[eye, other]
        params[15:23] = np.r_[ray, ray]
        params[27] = 2 * wide / (3 * APART), 100, 0, 1 if alone else 0
        self.stamp = self.stamp + 1 if hasattr(self, 'stamp') else 1
        params[28] = 1, 1, self.STRETCHES, self.stamp
        # (nothing of the floor's texture is nearer than the floor: foveation.gd's _open)
        params[29, :2] = [float(S.r(abs(e))) * en[2] + lift for e in (el, off)][::-1 if self.eye else 1]
        self.params.write(params.tobytes())
        for listed in (self.nears, self.places):
            listed.write(np.array([256, 0, 1, 0], 'u4').tobytes())
        self.held.write(np.array([256, 0, 1, 0] * 2, 'u4').tobytes())
        self.count.write(np.zeros(16, 'u4').tobytes())
        for cmd in (self.cmd, self.cubes_cmd, *self.turns_cmd, *self.faces_cmd):
            cmd.write(np.array([192, 0, 0, 0, 0], 'u4').tobytes())
        self.tex.use(0)
        self.params.bind_to_uniform_block(2)
        self.ends.bind_to_storage_buffer(3)
        self.ends_of.run(1)
        self.ctx.memory_barrier()
        self.ends.bind_to_uniform_block(3)
        for buffer, at in ((self.bodies, 10), (self.of_rays, 11), (self.nears, 12), (self.cmd, 16), (self.count, 17), (self.near_ways, 18), (self.cubes_cmd, 19), (self.hidden_by, 20), *zip(self.turns_cmd, (21, 22)), *zip(self.faces_cmd, (24, 25, 26, 28)), (self.places, 29), (self.held, 30)):
            buffer.bind_to_storage_buffer(at)
        for t, at in zip(self.tables, (13, 14, 15, 23)):
            t.bind_to_image(at, False, True)
        self.rays.run(math.ceil(3 * self.BINS / 64), 1 + self.eye, 1)
        self.ctx.memory_barrier()
        self.near.run(math.ceil(self.BINS / 64), len(bodies), 5 * (1 + self.eye))
        for p in (self.ways, *((self.cubes_by, self.balls_by, self.walls) if walls else ()), self.cut, self.cells):
            self.ctx.memory_barrier()
            if p in (self.cubes_by, self.balls_by):
                p.run_indirect(self.held, 16 * (p is self.balls_by))
            else:
                p.run_indirect(self.places if p is self.cells else self.nears)
        self.ctx.memory_barrier()
        for t, at in zip(self.tables, (12, 13, 14, 15)):
            t.use(at)
        for buffer, at in ((self.out, 1), (self.rays_in, 2), (self.pair, 4)):
            buffer.bind_to_storage_buffer(at)
        counted = np.frombuffer(self.count.read(), 'u4')
        n, self.listed, self.faced = int(counted[:2].sum()), counted[2:6].astype(int), counted[8:12].astype(int)
        self.take(cube)
        self.most, stretches = max(getattr(self, 'most', 0), n), int(np.frombuffer(self.nears.read(16), 'u4')[3])
        self.fits, self.stretches = int(counted[:2].max()) <= LAYOUT['CELL_ROOM'] // 2 and stretches <= self.STRETCHES, min(stretches, self.STRETCHES)
        self.full[int(alone)] += not self.fits
        return n, stretches

    def ask(self, S, row, rng):
        """The case's (el, en), its ray, C, a cube's two axes, size, is it a cube: (met, 0, the way, 0), the point, the light's direction, the normal; the same with every turn asked; and how many cells there are."""
        row = np.asarray(row, 'f4')
        el, en, D, C, E, size, cube = float(row[0]), row[1:4], row[4:8].astype(float), row[8:12], row[12:20].reshape(2, 4), float(row[20]), row[21] > 0.5
        if cube:
            N = tg.normal4(S, C.astype(float))
            axes = np.r_[E, [cross4(E[0].astype(float), E[1].astype(float), N), N]]
        else:
            axes = np.eye(4)
        # a camera that has the ray somewhere in its picture
        a, b = tg.frame_of(en.astype(float))
        d = np.array([[1, 0, 0, 0], np.r_[0, a], np.r_[0, b]], float) @ D / np.linalg.norm(D)
        wide = 1.4
        to = tg.unit(np.r_[rng.uniform(-0.98, 0.98, 2) * wide, -1.0])
        turned = lambda v, w: np.array([w, np.cross(v, w), v])
        cam = turned(to, tg.frame_of(to)[0]).T @ turned(d, tg.unit(np.cross(rng.normal(size=3), d)))
        n = min(self.work_out(S, el, en, C, axes, size, cube, cam, wide)[0], LAYOUT['CELL_ROOM'])
        out = []
        for pixel in (self.pixel, self.every):
            pixel['the_ray'], pixel['cells'], pixel['pairs'], pixel['eye'] = (math.copysign(1.0, el) * D[0], *D[1:]), n, 0, self.eye
            met = np.zeros((4, 4))
            if n:
                pixel.run(math.ceil(n / 64))
                self.ctx.memory_barrier()
                o = np.frombuffer(self.out.read(64 * n), 'f4').reshape(n, 4, 4)
                if pixel is self.pixel:
                    self.tried(o)
                o = o[o[:, 0, 0] > 0.5]
                if len(o):
                    met = o[np.argmin(o[:, 0, 1])].astype(float)
                    met[0] = 1, met[0, 2], met[0, 1], met[0, 3]          # (the colour's two halves, the way, its blue)
            # (no turn is looked for in the places without cells: both have them)
            faces = self.records()
            if len(faces):
                self.rays_in.write(np.array([math.copysign(1.0, el) * D[0], *D[1:]], 'f4').tobytes())
                _, o = self.of_faces(np.c_[np.zeros(len(faces), int), faces[:, 0].astype(int)])
                if len(o) and (met[0, 0] < 0.5 or o[:, 0, 1].min() < met[0, 2]):
                    met = o[np.argmin(o[:, 0, 1])].astype(float)
                    met[0] = 1, met[0, 2], met[0, 1], met[0, 3]
                    self.by_faces += 1
            out.append(met)
        return *out, n

    def tried(self, o):
        said = np.where(o[:, 0, 0] < 0, -o[:, 0, 0], o[:, 0, 0] // 4).astype(int)
        for within in (0, 1):
            self.tries[within] = max([self.tries[within], *(said[said % 2 == within] // 2)])

    def take(self, cube):
        """From here on the cells are the balls' or the cubes': those of both of its lists, one after the other."""
        self.cube = bool(cube)
        for pixel in (self.pixel, self.every, self.curve):
            pixel['cubes'], pixel['known_cells'] = self.cube, int(self.listed[int(self.cube)])

    def drawn(self, n, stretches):
        """The cells there are, each its stretch, between which of the span's rays and from where to where round it is (zone_cell_ends), and their stretches' rows 3 and 4 of ways_img."""
        rows = math.ceil(max(stretches, 1) / LAYOUT['ZONE_ROW'])
        if not hasattr(self, 'reads'):
            self.reads = [self.ctx.framebuffer([self.tables[k]]) for k in (0, 2)]
        W = np.frombuffer(self.reads[0].read((0, 0, self.tables[0].width, rows), components=4, dtype='f4', alignment=1), 'f4').reshape(-1, LAYOUT['ZONE_WAY'], 4)
        # (zone_cell_at)
        across, half, lists = LAYOUT['CELL_ROW'], LAYOUT['CELL_ROOM'] // 2 // LAYOUT['CELL_ROW'], []
        for which, many in enumerate(self.listed[int(self.cube)::2]):
            down = math.ceil(max(many, 1) / across)
            box = (0, half * which + (half - down if self.cube else 0), across, down)
            lists.append(np.frombuffer(self.reads[1].read(box, components=4, dtype='f4', alignment=1), 'f4').reshape(-1, 4)[::-1 if self.cube else 1][:many])
        cells = np.concatenate(lists)[:n]
        k = cells[:, 0].astype(int) % LAYOUT['WAY_ROOM']
        if len(k):
            parts = np.frombuffer(self.nears.read(16 + 32 * min(stretches, self.STRETCHES)), 'u4')[4:].reshape(-1, 8)[:, 7] >> 16
            self.largest = np.maximum(self.largest, [np.abs(W[np.unique(k)].astype(float)).sum((1, 2)).max() / ZONE_SOUND, parts.max() / ZONE_MANY])
        cells = cells.astype(float)
        last, to = np.floor(cells[:, 1] / 4096), np.floor(cells[:, 3] / 4096)
        ends = np.c_[(cells[:, 3] - 4096 * to) / 2047.5, to / 2047.5, (cells[:, 1] - 4096 * last) / 2048, (last + 1) / 2048] - 1
        return np.c_[k, ends], W[k, 3].astype(float), W[k, 4].astype(float), self.records(W)

    def records(self, W=None):
        """The places without cells, of the balls or of the cubes (take): which each is, between which angles off the eye's direction, and from where to where round it, in places of the walls, and whose."""
        room, across, out = LAYOUT['MIDDLE_ROOM'], LAYOUT['CELL_ROW'], []
        if not hasattr(self, 'face_reads'):
            self.face_reads = self.ctx.framebuffer([self.tables[3]])
        for which in (1, 2) if self.cube else (0, 3):
            many = min(int(self.faced[which]), room)
            box = (0, which * room // across, across, math.ceil(max(many, 1) / across))
            r = np.frombuffer(self.face_reads.read(box, components=4, dtype='f4', alignment=1), 'f4').reshape(-1, 4)[:many].astype(float)
            # (one that had no room is not there: its stretch has cells)
            there = r[:, 3] == self.stamp
            out.append(np.c_[which * room + np.arange(many), r[:, 0] % LAYOUT['WAY_ROOM'], r[:, 1], r[:, 1] + 1 / np.maximum(np.floor(r[:, 2] / 8), 1)][there])
        out = np.concatenate(out)
        if W is None:
            return out
        of = W[out[:, 1].astype(int), 3].astype(float)
        return np.c_[out[:, 0], of[:, 0] - of[:, 1], of[:, 0] + of[:, 1], out[:, 2:], of[:, 2].astype(int) & 15]

    def of_faces(self, pairs):
        """What the middles and the edges show of the rays (rays_in has them), a pair of a ray and a place each: (ray, as the pixels' program says it)."""
        out = []
        for k in range(0, len(pairs), LAYOUT['CELL_ROOM']):
            some = pairs[k:k + LAYOUT['CELL_ROOM']]
            self.pair.write(some.astype('u4').tobytes())
            self.face['pairs'], self.face['eye'] = len(some), self.eye
            self.face.run(math.ceil(len(some) / 64))
            self.ctx.memory_barrier()
            o = np.frombuffer(self.out.read(64 * len(some)), 'f4').reshape(-1, 4, 4)
            on = o[:, 0, 0] > 0.5
            out.append((some[on, 0], o[on]))
        return (np.concatenate([i for i, _ in out]), np.concatenate([o for _, o in out])) if out else (np.zeros(0, int), np.zeros((0, 4, 4), 'f4'))

    def cells_of(self, chi, ang, en, t, u, cells):
        """The rays chi off the outward direction and ang round it from the body's side t to u, for the pixels' program; and which cells each may be in, pairs."""
        cell, of, reach = cells[:3]
        self.rays_in.write(np.c_[np.cos(chi), np.sin(chi)[:, None] * (np.cos(ang)[:, None] * t + np.sin(ang)[:, None] * u)].astype('f4').tobytes())
        if self.whole:
            return np.stack(np.meshgrid(np.arange(len(chi)), np.arange(len(cell)), indexing='ij'), -1).reshape(-1, 2)
        # those between whose rays of the span it is, and then of those the ones round where it is; a hair more, as only the pixels' program knows for sure
        lo, hi, order = of[:, 0] + of[:, 1] * cell[:, 1] - 1e-4, of[:, 0] + of[:, 1] * cell[:, 2] + 1e-4, np.argsort(chi)
        first, last = np.searchsorted(chi[order], lo, 'left'), np.searchsorted(chi[order], hi, 'right')
        many, hair, pairs = np.maximum(last - first, 0), np.minimum(1e-4 / np.maximum(np.sin(chi), 1e-3) + self.turned, 0.2), []
        x = np.arctan2(np.sin(ang), np.outer([1, -1], np.cos(ang)))
        for some in np.array_split(np.arange(len(cell)), 1 + int(many.sum() / 2e6)):
            c = np.repeat(some, many[some])
            i = order[np.arange(len(c)) - np.repeat(np.cumsum(many[some]) - many[some], many[some]) + first[c]]
            at = x[((of[c, 2].astype(int) & 32) > 0).astype(int), i]
            in_ = (at > reach[c, 2] * cell[c, 3] - hair[i]) & (at < reach[c, 2] * cell[c, 4] + hair[i])
            pairs.append(np.c_[i[in_], c[in_]])
        return np.concatenate(pairs)

    def curves(self, chi, ang, en, t, u, cells):
        """The ways next to the body by which the pixels of those rays ask: (ray, piece, the four powers of t, metres on, that by t, how far along the throat a turn takes it) each."""
        pairs, out = self.cells_of(chi, ang, en, t, u, cells), []
        for rest in (False, True):
            self.pair.write(pairs.astype('u4').tobytes())
            self.curve['cells'], self.curve['pairs'], self.curve['eye'], self.curve['rest'] = 0, len(pairs), self.eye, rest
            self.curve.run(math.ceil(len(pairs) / 64))
            self.ctx.memory_barrier()
            out.append(np.frombuffer(self.out.read(64 * len(pairs)), 'f4').reshape(-1, 4, 4).astype(float))
        piece = np.frombuffer(self.nears.read(16 + 32 * self.stretches), 'u4')[4::8] >> 4 & 7
        return [(i, int(piece[int(cells[0][c, 0])]), out[0][k], *out[1][k, 0, :3]) for k, (i, c) in enumerate(pairs) if out[1][k, 0, 3] > 0.5]

    def shown(self, chi, ang, en, t, u, cells):
        """How far on the body is in the picture along each of the rays (cells_of); inf: not there. And the points."""
        # (in a narrow throat a ray has thousands of stretches to be compared with: so many rays at once, or that takes gigabytes)
        if len(chi) > 200:
            parts = []
            for k in range(0, len(chi), 200):
                parts.append((*self.shown(chi[k:k + 200], ang[k:k + 200], en, t, u, cells), self.floor))
            way, point, self.floor = (np.concatenate(p) for p in zip(*parts))
            return way, point
        pairs = self.cells_of(chi, ang, en, t, u, cells)
        way, point, self.floor = np.full(len(chi), np.inf), np.zeros((len(chi), 4)), np.zeros(len(chi), bool)
        for k in range(0, len(pairs), LAYOUT['CELL_ROOM']):
            some = pairs[k:k + LAYOUT['CELL_ROOM']]
            self.pair.write(some.astype('u4').tobytes())
            self.pixel['cells'], self.pixel['pairs'], self.pixel['eye'] = 0, len(some), self.eye
            self.pixel.run(math.ceil(len(some) / 64))
            self.ctx.memory_barrier()
            o = np.frombuffer(self.out.read(64 * len(some)), 'f4').reshape(-1, 4, 4)
            self.tried(o)
            on = o[:, 0, 0] > 0.5
            i, o = some[on, 0], o[on]
            first = np.lexsort((o[:, 0, 1], i))
            i, at = np.unique(i[first], return_index=True)
            o = o[first[at]]
            nearer = o[:, 0, 1] < way[i]
            way[i[nearer]], point[i[nearer]], self.floor[i[nearer]] = o[nearer, 0, 1], o[nearer, 1], o[nearer, 0, 0] % 4 > 1.5
        # and of the places without cells
        faces = cells[3]
        if len(faces):
            f1 = tg.unit(np.cross(en, (0.0, 0.0, 1.0) if abs(en[2]) < 0.9 else (1.0, 0.0, 0.0)))
            v = np.cos(ang)[:, None] * t + np.sin(ang)[:, None] * u
            round_ = np.arctan2(v @ np.cross(en, f1), v @ f1) * LAYOUT['WALL_ROUND'] / (2 * math.pi)
            hair = np.minimum(1e-3 / np.maximum(np.sin(chi), 1e-3), 0.2)[:, None]
            # (a place's outer edge goes past its ring: zone_face_corner)
            in_ = (chi[:, None] > faces[:, 1] - 2e-3) & (chi[:, None] < faces[:, 2] + 2e-3) & ((round_[:, None] - faces[:, 3] + hair) % LAYOUT['WALL_ROUND'] < faces[:, 4] - faces[:, 3] + 2 * hair) | self.whole
            i, o = self.of_faces(np.c_[np.nonzero(in_)[0], faces[np.nonzero(in_)[1], 0]].astype(int))
            first = np.lexsort((o[:, 0, 1], i))
            i, at = np.unique(i[first], return_index=True)
            o = o[first[at]]
            nearer = o[:, 0, 1] < way[i]
            self.by_faces += int(nearer.sum())
            way[i[nearer]], point[i[nearer]], self.floor[i[nearer]] = o[nearer, 0, 1], o[nearer, 1], False
        return way, point


def cross4(a, b, c):
    """Orthogonal to the three."""
    return np.array([(-1) ** i * np.linalg.det(np.delete([a, b, c], i, 1)) for i in range(4)])


def any_shape(rng):
    """Each size on its own, between a throat no wider than a fist and one as wide as the scene."""
    size = lambda lo, hi: round(float(np.exp(rng.uniform(np.log(lo), np.log(hi)))), 3)
    return size(0.05, 10), size(0.03, 10), 0.0 if rng.uniform() < 0.2 else size(0.1, 100)


def space(shape):
    """The shape the GPU has: its sizes rounded to float32, as its bodies and eyes are."""
    rho0, R, Lc = (float(np.float32(x)) for x in (shape[0], shape[1], 0.5 * shape[2]))
    return Space(rho0, R + Lc, R)


def outside(ball, X, C, E, size):
    """How far the points X are out of the body (below 0 in it)."""
    d = X - C
    return np.linalg.norm(d, axis=-1) - size if ball else np.max(np.abs(d @ np.array(E).T), -1) - size


def embed(S, l, phi, en, t):
    return np.concatenate([S.r(l)[..., None] * (np.cos(phi)[..., None] * en + np.sin(phi)[..., None] * t), S.w(l)[..., None]], -1)


def eye_places(S):
    out = [(S.L - 0.05, 0.1), (S.L + 0.5, 0.3), (S.L + 5, 1), (-0.5 * (S.Lc + S.L), 0.3 * (S.L - S.Lc)), (0.5 * (S.Lc + S.L), 0.3 * (S.L - S.Lc)),
           (25.0, 0.1), (-S.L - 2, 1), (S.L + 16, 12)]        # the last: a long throat from afar shows what is deep in it by rays almost along it
    if S.Lc > 0:
        out += [(0, S.Lc), (0, S.Lc), (S.Lc, 0.01), (-S.Lc, 0.02)]
    return out


class Way:
    """A ray by pieces: DOP853 on the fillets, straight lines out in the flat worlds and the closed form on the
    cylinder, where steps fit for a throat of centimetres would take minutes a ray."""

    def __init__(self, S, el, alpha, length, fine=1):
        self.S, self.b, self.pieces = S, float(S.r(abs(el))) * math.sin(alpha), []
        side = 1.0 if el >= 0 else -1.0
        l, vl, phi, s = el, side * math.cos(alpha), 0.0, 0.0
        eps = 1e-12 * max(S.L, 1.0)
        for _ in range(8):
            out = 1.0 if l >= 0 else -1.0
            if s >= length:
                break
            if abs(l) >= S.L - eps and (abs(l) > S.L + eps or out * vl >= 0):          # flat: to the zone, or away
                r, rd = float(S.r(l)), out * vl
                ends = length - s
                if rd < 0 and self.b < S.Rout:
                    ends = min(ends, -r * rd - math.sqrt(S.Rout ** 2 - self.b ** 2))
                piece = lambda t, r=r, rd=rd, out=out, phi=phi: self.flat(t, r, rd, out, phi)
            elif abs(l) <= S.Lc + eps and S.Lc > 0 and (abs(l) < S.Lc - eps or out * vl <= 0):       # the cylinder
                ends = length - s
                if vl != 0:
                    ends = min(ends, (S.Lc - l * math.copysign(1, vl)) / abs(vl))
                piece = lambda t, l=l, vl=vl, phi=phi: np.array([l + vl * t, np.full_like(t, vl), phi + self.b / S.rho0 ** 2 * t])
            else:
                if S.Lc == 0 and abs(l) < eps:
                    out = math.copysign(1.0, vl)
                    l = out * eps
                stop = [lambda _s, y: abs(y[0]) - S.L, lambda _s, y: abs(y[0]) - S.Lc if S.Lc > 0 else out * y[0]]
                stop[0].terminal, stop[0].direction, stop[1].terminal, stop[1].direction = True, 1, True, -1
                sol = integrate.solve_ivp(lambda _s, y: plane_rhs(S, _s, y, self.b, vl), (0, length - s), [l, vl, phi], method='DOP853',
                                          rtol=1e-11 / fine ** 2, atol=1e-13, events=stop, dense_output=True,
                                          max_step=min(0.3 * S.R, 0.3 * max(S.rho0, 0.1 * S.R)) / fine)
                ends, piece = float(sol.t[-1]), sol.sol
            self.pieces.append((s, piece))
            l, vl, phi = (float(x) for x in piece(np.array(ends)))
            for edge in (S.L, S.Lc):
                if abs(abs(l) - edge) < 1e-6 * max(edge, S.R):
                    l = math.copysign(edge, l)
            s += ends
        self.t = np.array([0.0, min(s, length)])

    def flat(self, t, r, rd, out, phi):
        x, y = r + rd * t, self.b / r * t
        r1 = np.hypot(x, y)
        return np.array([out * (r1 - self.S.Rout + self.S.L), out * (x * rd + y * self.b / r) / r1, phi + np.arctan2(y, x)])

    def sol(self, s):
        s = np.asarray(s, float)
        out = np.empty((3,) + s.shape)
        starts = [p[0] for p in self.pieces]
        which = np.clip(np.searchsorted(starts, s, side='right') - 1, 0, None)
        for k, (s0, piece) in enumerate(self.pieces):
            at = which == k
            if at.any():
                out[:, at] = piece(s[at] - s0)
        return out


def way_of(S, el, alpha, en, t, fine=1, length=RAY):
    """The reference's ray and its samples: (solution, lengths, l, turns, points of R^4)."""
    sol = Way(S, el, alpha, length, fine)
    s1 = float(sol.t[-1])
    s = np.linspace(0, s1, int(s1 / STEP) + 2)
    l, _, phi = sol.sol(s)
    return sol, s, l, phi, embed(S, l, phi, en, t)


def case(S, rng):
    """An eye, a ray and a body near a point of its way, as float32 has them, and the way (s, points)."""
    places = eye_places(S)
    while True:
        el = float(np.float32(tg.eye_at(places, rng)))
        if abs(el) < 1e-3:
            continue
        re = float(S.r(abs(el)))
        side = 1.0 if el >= 0 else -1.0
        en, t = tg.frame(rng)
        kind = rng.integers(3)
        # (off the direction that winds for ever by as much as leaves so many turns within the cylinder)
        deep = S.Lc > 0 and abs(el) < S.Lc and rng.uniform() < DEEP_SHARE
        alpha = 0.5 * math.pi + rng.choice([-1, 1]) * min(S.Lc / DEEP * math.exp(rng.uniform(0.0, 3.0)), 0.3) if deep else tg.launch_rmin(S, re, rng) if kind == 0 else tg.launch(rng, kind == 1)
        if alpha is None:
            continue
        f32 = lambda v: np.asarray(v, 'f4').astype(float)
        en = f32(en)
        D = f32(np.r_[side * np.cos(alpha), np.sin(alpha) * t])
        n_ = np.linalg.norm(D)
        sa = np.linalg.norm(D[1:]) / n_
        if sa < 1e-6:
            continue
        t = D[1:] / np.linalg.norm(D[1:])
        t = tg.unit(t - (t @ en) * en)
        alpha = math.atan2(sa, side * D[0] / n_)
        sol, s, l, phi, X = way_of(S, el, alpha, en, t, length=DEEP if deep else RAY)
        s1 = float(s[-1])
        # the body near a point of the way
        at = rng.uniform(0.1, max(0.9 * s1 if deep else min(s1, 60.0), 0.2)) if deep or rng.uniform() < 0.5 else rng.uniform(0.1, min(s1, 6.0))
        inside = rng.uniform() < 0.1
        if inside:
            at = 0.0
        k = min(int(at / s1 * (len(s) - 1)), len(s) - 1)
        ball = rng.uniform() < 0.5
        # (a ball twice as wide as the throat has all of the sphere there within it, and so it stops the throat up. At just that the sphere's far side only touches it, and
        # which ray comes out there is up to the last digits: so a hair less)
        size = float(np.float32(min(rng.uniform(0.04, 0.4), 1.9 * S.rho0) if ball else min(rng.uniform(0.05, 0.3), 1.9 * S.rho0 / math.sqrt(3.0))))
        w = 1.2 * size
        lb = float(l[k] + rng.uniform(-w, w))
        nb = np.cos(phi[k]) * en + np.sin(phi[k]) * t
        nb = tg.unit(nb + rng.uniform(-w, w, 3) / float(S.r(abs(lb))))
        C = f32(np.r_[float(S.r(abs(lb))) * nb, float(S.w(lb))])
        dr, dw = float(S.dr(lb)), float(S.dw(lb))
        a1 = tg.unit(np.cross(nb, rng.normal(size=3)))
        T = [np.r_[dr * nb, dw], np.r_[a1, 0.0], np.r_[np.cross(nb, a1), 0.0]]
        Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
        E = [f32(sum(Q[i, j] * T[j] for j in range(3))) for i in range(3)]
        E.append(tg.normal4(S, C))
        g = outside(ball, X, C, E, size)
        if g[0] > -0.01 if inside else g[0] < 0.01:
            continue
        # from within a body wider than the throat a ray may wind for tens of metres: past its steps it sees the body all the same
        if inside and not (g[s < 20] > 0).any():
            continue
        row = np.r_[el, en, D, C, E[0], E[1], size, 0.0 if ball else 1.0, 0.0, 0.0]
        return row, sol, s, g, (en, t, ball, C, E, size, el, alpha)


def near_axis(S, rng, cubes):
    """Cubes that once were drawn wrong, by an edge or a corner next to the direction all of an eye's planes go through: rays by that."""
    for *axes, half, en in cubes:
        C, E1, E2, en = (np.asarray(v, 'f4').astype(float) for v in (*axes[:3], en))
        en = tg.unit(en)
        E = [E1, E2, cross4(E1, E2, tg.normal4(S, C)), tg.normal4(S, C)]
        E[2] = E[2] / np.linalg.norm(E[2])
        for k in range(2 * NEAR_AXIS):
            el = float(np.float32(tg.l_of(S, C) + (-1.0 if k % 2 else 1.0) * rng.uniform(1.0, 2.5)))
            t = tg.frame(rng)[1]
            t = tg.unit(t - (t @ en) * en)
            off = rng.uniform(0.0, 0.8) * half * rng.uniform()
            alpha = off if el < tg.l_of(S, C) else math.pi - off
            side = 1.0 if el >= 0 else -1.0
            alpha = alpha if side > 0 else math.pi - alpha
            sol, s, l, phi, X = way_of(S, el, alpha, en, t)
            g = outside(False, X, C, E, half)
            if g[0] < 0.01:
                continue
            D = np.r_[side * np.cos(alpha), np.sin(alpha) * t]
            yield np.r_[el, en, D, C, E[0], E[1], half, 1.0, 0.0, 0.0], sol, s, g, (en, t, False, C, E, half, el, alpha)


def aside(S, el, alpha, en, t, s, y, X):
    """How far off the ray's points those are of the rays APART from it, at the same places of the way."""
    out = S.r(y[0]) * np.abs(np.sin(y[2])) * APART / max(math.sin(alpha), 1e-3)          # turned round the radial direction
    for d in (-APART, APART):
        sol = Way(S, el, float(np.clip(alpha + d, 0, np.pi)), max(float(s[-1]), RAY))
        yd = sol.sol(np.minimum(s, sol.t[-1]))
        out = np.maximum(out, np.linalg.norm(embed(S, yd[0], yd[2], en, t) - X, axis=1))
    return out


def judge(S, sol, s, g, body, o, loose, place=None):
    """What is wrong with the GPU's answer o, or None; whether it met; how far off its ray and its body its
    point is, and its length off that point's. The point must be on the ray and on the body within loose (at each of s) and float32's
    last digits, with no place before it where the reference's ray is deeper in the body than the two together.
    Its length only orders bodies in depth: a share of it, or of the throat (geo_G's linear part). place: the point as it is held against the ray (on_space), if that is not the answer's own."""
    en, t, ball, C, E, size = body[:6]
    y = sol.sol(s)
    slack = GRAZE + ULPS * S.Rout * max(math.sqrt(S.R / S.rho0), 1.0) + TURN * np.abs(y[2]) * S.r(y[0]) + loose
    if g[0] < 0:            # from within it is the way out
        g = -g
    deep = np.nonzero(g < -2 * slack)[0]
    entry = s[deep[0]] if len(deep) else np.inf
    way = o[0, 2]
    if o[0, 0] < 0.5 or way > s[-1]:          # past the reference's end nothing is known
        return (f'missed, met at {entry:.5f} m, {-g[deep].min():.2e} m deep' if len(deep) else None), False, None
    # the ray's place nearest the point
    far = POINT + LENGTH * max(way, S.Rout) + float(np.interp(way, s, slack))
    for _ in range(4):
        x = np.linspace(max(way - far, 0.0), min(way + far, s[-1]), 65)
        y = sol.sol(x)
        d = np.linalg.norm((o[1] if place is None else place) - embed(S, y[0], y[2], en, t), axis=1)
        k = int(np.argmin(d))
        way, far = x[k], far / 16
    near = float(np.interp(way, s, slack))
    ep, el = float(d[k]), abs(float(o[0, 2]) - way)
    off = abs(float(outside(ball, o[1].astype(float), C, E, size)))
    if way > entry + STEP:
        return f'met at {way:.5f} m, should be {entry:.5f}', True, None
    if not (ep <= near and off <= ON_BODY + ULPS * S.Rout and el <= POINT + LENGTH * max(way, S.Rout) + near):      # nor a NaN
        return f'met at {way:.5f} m, {ep:.2e} m off the ray ({near:.1e} may be), {off:.2e} m off the body, {el:.2e} m in length', True, (ep / near, off, el, way)
    return None, True, (ep / near, off, el, way)


def shades(S, sol, way, en, t, o):
    """How far off is what its light is worked out by: the direction there, the normal. (At a crease and next to a bend sharper than a step it turns all at once. The direction by what of it is along the space, as the light has it: a piece that shows a
    place some millimetres past the zone's edge (zone_here) goes off across it by then. What that makes of the colour, colours asks.)"""
    y = sol.sol(way + np.array([-1e-4, 0.0, 1e-4]))
    X = embed(S, y[0], y[2], en, t)
    to, N = (tg.unit(o[2]) if S.Lc == 0 and abs(y[0][1]) < 1e-3 else tg.unit(X[2] - X[0])), tg.normal4(S, o[1])
    goes = tg.unit(o[2])
    return np.array([np.linalg.norm(goes - goes @ N * N - to), min(np.linalg.norm(o[3] - N), np.linalg.norm(o[3] + N))])


def colours(S, el, alpha, en, t, ball, C, E, size, o):
    """The body's colour at the answer's point by the look's own numbers and the space's (look.gdshaderinc, body.gdshaderinc), and the answer's."""
    X, d = o[1], tg.unit(o[2])
    l, N = tg.l_of(S, X), tg.normal4(S, X)
    k = np.clip((l + min(1.5, S.L)) / (2 * min(1.5, S.L)), 0, 1)
    k = k * k * (3 - 2 * k)
    dark, darks, across = 1.0, [1.0], False
    if ball:
        n = (X - C) / size
    else:
        box = np.array([(X - C) @ e for e in E[:3]]) / size
        f = int(np.argmax(np.abs(box)))
        n = np.sign(box[f]) * E[f]
        # how far across the face its point goes over a pixel, as fast as it does there
        wide = np.zeros(3)
        for ask in (SKEW, SKEW + 0.5 * math.pi):
            to = []
            for h in (FINE, -FINE):
                turn = h * math.sin(ask) / max(math.sin(alpha), 1e-9)
                y = Way(S, el, float(np.clip(alpha + h * math.cos(ask), 0, math.pi)), float(o[0, 2]) + 0.1).sol(np.array([float(o[0, 2])]))
                to.append(embed(S, y[0], y[2], en, math.cos(turn) * t + math.sin(turn) * np.cross(en, t))[0])
            step = (to[0] - to[1]) * (1.5 * APART / FINE)
            step = step - d * (step @ n) / (d @ n)
            wide += [(step @ e / size) ** 2 for e in E[:3]]
        wide = 1.27 * np.sqrt(wide)         # (a square's mean width: zone_colour)
        # (where that is more than the face the image is finer than a pixel, which shows any of the face. And next to the ray that winds for ever the images of all turns take less
        # than a third of a pixel: spans are a hundred times finer still there, and how fast a point goes is only as good as it is known over one)
        re, narrow = float(S.r(abs(el))), S.rho0 if S.Lc > 0 else S.rmin
        # (And within a hundredth of a pixel of the axis, on one pixel of the picture at most, how far across it a point is is less than the way there is known to)
        across = max(np.delete(wide, f)) > 2.0 or math.sin(alpha) < 0.03 * APART or abs(alpha - (math.pi - math.asin(min(narrow / re, 1.0)))) < APART
        darks = [min(0.45 + 0.55 * float(np.clip((1 - abs(box[j]) - 0.04) / max(by * wide[j], 1e-5) + 0.5, 0, 1)) for j in range(3) if j != f) for by in (1.0, 1.05)]
        dark = darks[0]
    flat = lambda v: tg.unit(v - (v @ N) * N)
    n, sun, up = flat(n), flat(k * np.r_[LOOK['SUN_A'], 0] + (1 - k) * np.r_[LOOK['SUN_B'] * (-1, 1, 1), 0]), flat(np.array([0, 0, 1.0, 0]))
    zenith, horizon = (0.45 * (k * LOOK[v + '_A'] + (1 - k) * LOOK[v + '_B']) for v in ('ZENITH', 'HORIZON'))
    want = (horizon + (zenith - horizon) * (0.5 + 0.5 * (n @ up)) + 0.75 * LOOK['SUN'] * max(n @ sun, 0.0) + 0.25 * (1 - np.clip(-(n @ d), 0, 1)) ** 3)
    got = np.r_[np.array([o[0, 1]], 'f4').view('f2').astype(float), o[0, 3]]
    # (mixed is what a pixel a twentieth wider mixes too: MIXED)
    return (np.clip(got @ want / (want @ want), 0.45, 1.0) if across else dark) * want, got, any(0.45 < v < 1.0 for v in darks)


def nearest(S, sol, o, en, t):
    """How near the ray comes to the answer's point about its length, and where."""
    x = np.linspace(max(o[0, 2] - 0.1, 0.0), sol.t[-1], 2001)
    y = sol.sol(x)
    d = np.linalg.norm(o[1] - embed(S, y[0], y[2], en, t), axis=1)
    return float(np.min(d)), float(x[np.argmin(d)])


def launches(S, el, alpha, en, t, o):
    """Rays launched up to APART from alpha: all over that, or if it met something the one of them that comes the nearest to that."""
    near = np.clip(alpha + np.r_[0.0, np.outer([1.0, -1.0], APART * np.geomspace(1e-3, 1.0, 96)).ravel()], 0, np.pi)
    if o[0, 0] < 0.5:
        yield from near
        return

    def off(a):
        return nearest(S, Way(S, el, a, float(o[0, 2]) + 0.1), o, en, t)[0]

    d = [off(a) for a in near]
    order = np.argsort(near)
    k = int(np.flatnonzero(order == np.argmin(d))[0])
    lo, hi = near[order[max(k - 1, 0)]] - alpha, near[order[min(k + 1, len(near) - 1)]] - alpha
    # (by how far off alpha: it stops at the eighth digit of what it is given, and next to the photon sphere that would be millimetres)
    yield alpha + optimize.minimize_scalar(lambda d: off(alpha + d), bounds=(lo, hi), method='bounded', options=dict(xatol=1e-14)).x
    yield near[order[k]]


def rays_near(S, body, o, length):
    """Next to the photon sphere the rays that near go far apart: then the answer may be any of them's, and has to be one's. What judge says of each with its way and samples; the reference's own error grows there too, so
    it goes in finer steps."""
    en, t, ball, C, E, size, el, alpha = body
    # (How near along the span, a itself says. Round the eye's direction all of a ray stays in its plane, so that the point is out of it says how far off that way the one is that goes through it. What the point is
    # off besides is along the space's normal, as next to a narrow bend's start, and is not to be seen)
    aside_, may = abs(o[1, :3] @ np.cross(en, t)), abs(o[1, :3] @ t) * APART / max(math.sin(alpha), 1e-3) + ON_BODY + ULPS * S.Rout
    for a in launches(S, el, alpha, en, t, o):
        sol, s, _, _, X = way_of(S, el, a, en, t, 8, length)
        if o[0, 0] > 0.5 and aside_ > may:
            yield sol, s, (f'{aside_:.2e} m out of the ray\'s plane ({may:.1e} may be)', True, None)
            continue
        y = sol.sol(s)
        # (and no more than the rays that near really are apart there: to a body at the eye's own side a pixel is less than round the throat)
        apart = aside(S, el, a, en, t, s, y, X)
        loose = np.minimum(apart, np.minimum(S.r(y[0]) * APART / max(math.sin(alpha), 1e-3), 0.1 * size))
        place, more = on_space(S, o, 3.0 * float(np.interp(o[0, 2], s, apart)))
        yield sol, s, judge(S, sol, s, outside(ball, X, C, E, size), body, o, loose + more, place)


def finer(S, s, g, apart, loose, body, o):
    """Images of the body finer than a third of a pixel, one next to another: the rays that near go further apart than it is wide before they come to it. Which of them a pixel shows, and whether it is one or what is between them, is up to it,
    but it is the body's surface."""
    _, _, ball, C, E, size = body[:6]
    return bool(np.any((np.abs(g) < 2 * loose) & (apart > size)) and np.max(apart[s <= max(o[0, 2], s[np.argmax(np.abs(g) < 2 * loose)])]) > size
                and (o[0, 0] < 0.5 or abs(float(outside(ball, o[1].astype(float), C, E, size))) < ON_BODY + ULPS * S.Rout))


def on_space(S, o, wide):
    """The answer's point, on the space, and how far off its ray it may be besides. A piece of the way shows what is no more than so far past its end (zone_here: by how far apart two pixels' rays are there, wide), and goes on straight there: across
    the space that is y^2 / 2R off it, which is not to be seen, and past a crease, where the space itself turns, as much as y to any side. And from ray to ray of a stretch the place goes round the throat by a parabola, to a quarter of a pixel
    (docs/geometry.md, «Стыки участков»). A point that is off it by more than both stays where it is."""
    if o[0, 0] < 0.5:
        return o[1], 0.0
    l, past = tg.l_of(S, o[1]), 0.3 * wide + 1e-4
    at, turns = np.r_[float(S.r(abs(l))) * tg.unit(o[1, :3]), float(S.w(l))], S.th0 > 0 and abs(l) <= past
    may = max(past if turns else max(past ** 2 / (2 * S.R), 0.1 * wide), 0.25 * 3 * APART * o[0, 2]) + ULPS * S.Rout
    return (o[1] if np.linalg.norm(at - o[1]) > may else at), past if turns else 0.0


class Cases:
    """So many cases of a check. One that turns out to be none (the eye in the body, the ray past it) is drawn again after them, and a check that comes to too few says so: one that asks nothing finds nothing wrong either."""
    asked = collections.Counter()       # of each check, for the line of result

    def __init__(self, what, wanted):
        self.what, self.wanted, self.made = what, wanted, 0

    def __iter__(self):
        for j in range(20 * self.wanted):
            if j >= self.wanted and self.made >= self.wanted:
                break
            yield j

    def one(self):
        self.made += 1
        Cases.asked[self.what] += 1

    def few(self):
        return [] if self.made >= self.wanted else [f'{self.what}: {self.made} cases of the {self.wanted} that there should be']


def body_at(S, rng, l, n):
    """The middle of a body there, and a cube's axes, turned any way."""
    f32 = lambda v: np.asarray(v, 'f4').astype(float)
    C, a = f32(np.r_[float(S.r(abs(l))) * n, float(S.w(l))]), tg.unit(np.cross(n, rng.normal(size=3)))
    T = [np.r_[float(S.dr(l)) * n, float(S.dw(l))], np.r_[a, 0.0], np.r_[np.cross(n, a), 0.0]]
    Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
    return C, np.array([*(f32(sum(Q[i, j] * T[j] for j in range(3))) for i in range(3)), tg.normal4(S, C)])


def beside_checks(S, passes):
    """The two lots of side_checks that had a ray lost: one that goes out by a side from under it, past the near face, and comes back to the side as the space bends it."""
    return [x for lot in (43, 59) for x in side_checks(S, passes, np.random.default_rng(lot), 60)[0]]


# Single rays that were shown where they are not, and what there was to them: (the throat, el, en, C, the cube's four axes, half its side; the ray: off the outward direction, and to where round it)
KEPT = {
    # the eye a twentieth of a millimetre over a face, where a fillet begins, and the throat bends the ray into it: back behind the eye that way bends into it too
    'over a face': (SHAPES[6], 2.008984088897705, (-0.4738902151584625, 0.5908764600753784, -0.6529112458229065), (-0.01133650727570057, 0.14880716800689697, -0.27136847376823425, 2.138932228088379), (-0.6478723287582397, -0.40008965134620667, -0.08953651785850525, -0.6420069932937622, -0.6289533376693726, 0.6657038331031799, 0.3642538785934448, 0.16904205083847046, -0.4282115697860718, -0.4127364456653595, -0.32608872652053833, 0.7348126769065857, -0.03625002130866051, 0.47583115100860596, -0.8677375912666321, -0.1389322280883789), 0.15000000596046448, 1.588107371801502, (0.4339479443047151, -0.4884707571789063, -0.7570241127082837)),
    # the eye in the cube, a seventh of a millimetre past the cylinder's end, and a ray next to the one that winds for ever: it stays by that end for longer than those of the three that its stretch goes by
    'past the end': (SHAPES[0], 4.000138282775879, (-0.7455666661262512, -0.0946931391954422, 0.6596692800521851), (-2.3208348751068115, -0.13098622858524323, 1.9045685529708862, 4.1011738777160645), (0.6093754768371582, -0.035543762147426605, 0.6731263399124146, -0.41749143600463867, 0.09815365821123123, 0.8325116634368896, 0.2542573809623718, 0.482331246137619, 0.16940948367118835, -0.5511629581451416, 0.29103007912635803, 0.7634273767471313, -0.7683278918266296, -0.043363865464925766, 0.6305201649665833, -0.10117387026548386), 0.15000000596046448, 1.571077944255045, (-0.06747085877014458, 0.9954930413171331, 0.06664299706684523)),
    # the eye in the cube a millimetre from a corner, and a ray along one side that comes out next to where that and the next one meet: of the two the farther was taken
    'out by an edge': (SHAPES[8], 1.158434271812439, (-0.3576344847679138, 0.5245903134346008, 0.772594690322876), (-2.2975220680236816, 3.2403552532196045, 4.917040824890137, 1.3502894639968872), (-0.09172935038805008, 0.6686460375785828, -0.6756758689880371, -0.29658111929893494, -0.294395387172699, -0.5844395160675049, -0.22097715735435486, -0.7231395840644836, -0.8941867351531982, -0.042336367070674896, -0.1100718230009079, 0.431881844997406, -0.3245723247528076, 0.45776692032814026, 0.6946333050727844, -0.45009645819664), 0.15000000596046448, 0.40930027568000105, (0.4257579484356878, 0.8279203256568015, -0.36507273754711383)),
    # the eye a fiftieth of a millimetre under a face and 0.4 mm past the cylinder's end, and a ray a pixel off right across its direction: of the three of its stretch the one that is right across was taken to begin on the cylinder
    'right across': (SHAPES[0], 4.000419616699219, (-0.8680198192596436, 0.2806870937347412, -0.40958070755004883), (-2.5671489238739014, 1.0052324533462524, -1.1829005479812622, 3.8914988040924072), (-0.034513648599386215, 0.7232707142829895, 0.6895397305488586, -0.014941046945750713, -0.08144277334213257, -0.10650108009576797, 0.0862434133887291, -0.9872115850448608, 0.5098288655281067, 0.5943568348884583, -0.6013521552085876, -0.15871387720108032, -0.855716327495786, 0.33507749209928067, -0.39430019166313046, 0.0), 0.15000000596046448, 1.570454843, (-0.34102164182944117, 0.2625472176780168, 0.9026478849896195)),
    # the eye 6 mm from one face and a millimetre under the next side's plane, in the middle of its part of the way: where it had been under that plane for long was taken for a place where it comes to it
    'under a side': (SHAPES[10], 0.6000000238418579, (0.6883853077888489, 0.06975600868463516, -0.7219831943511963), (0.18315201997756958, -0.12787766754627228, -0.4480268061161041, 0.5999974012374878), (0.8596616387367249, -0.1006191149353981, 0.3846273720264435, -0.32081061601638794, -0.3550385534763336, -0.5787511467933655, 0.030297057703137398, -0.7335371971130371, 0.033265288919210434, -0.767909824848175, 0.2244112342596054, 0.5990387797355652, 0.3658181584154139, -0.25541609014175737, -0.8948650479214213, -0.012499675149588663), 0.15000000596046448, 1.327182024, (-0.7156081309834417, -0.09723316733227688, -0.6917013097747831)),
    # the eye a fiftieth of a millimetre under a cube's edge, on the cylinder, and a ray that comes out of it 6 mm past the cylinder's end: back from there the fillet's way goes by the eye half a millimetre out of the cube
    'past a joint': ((8.523, 0.608, 0.704), -0.23162847757339478, (-0.38006606698036194, -0.9198083281517029, 0.09748024493455887), (-3.1666440963745117, -7.886000633239746, 0.6583105325698853, -0.37660273909568787), (0.0035785967484116554, -0.04649201035499573, -0.016006287187337875, -0.9987840056419373, 0.8146147727966309, -0.3635815978050232, -0.4510856866836548, 0.027071943506598473, -0.4456336498260498, 0.1050732284784317, -0.8889938592910767, 0.007759116590023041, -0.37121503075540613, -0.9244493155883303, 0.07717152833004574, 0.04046503508876977), 0.15000000596046448, 0.554662897, (0.9233909437602139, -0.3834433127627016, -0.017898889915113902)),
    # the eye a millimetre over the plane of a face and a millimetre off the cube's corner, and a ray that comes to that face 13 cm on: it was open there, some pixels wide
    'a face aslant': ((0.477, 7.786, 1.034), 0.5179646015167236, (0.7047553658485413, 0.518738329410553, 0.4839736223220825), (0.2549249827861786, 0.34265196323394775, 0.2200125902891159, 0.7477226257324219), (0.6820768117904663, -0.6748633980751038, 0.25267907977104187, -0.12443417310714722, 0.4017331898212433, 0.07102890312671661, -0.5278810262680054, 0.7449207901954651, -0.30341461300849915, -0.1767948567867279, 0.6692922115325928, 0.6547755599021912, 0.5303972146588568, 0.7129220718595201, 0.4577584503638307, -0.02963300960348433), 0.15000000596046448, 0.95139943, (-0.7088971632139414, 0.4879674133260335, 0.5092667605142184)),
    # a ray that clips a cube's edge by half a millimetre, 30 cm on, to the eye's direction's other side
    'a strip': (SHAPES[6], -3.5706963539123535, (-0.018812349066138268, -0.8197349905967712, -0.5724340081214905), (-0.007423629052937031, -1.3227171897888184, -0.8455473184585571, -3.0), (0.06909419596195221, -0.6813386678695679, -0.7286999821662903, 0.0, -0.8030590415000916, -0.47135862708091736, 0.3645782172679901, 0.0, 0.5918802618980408, -0.5599988102912903, 0.5797232985496521, 0.0, 0.0, 0.0, 0.0, 1.0), 0.05000000074505806, 0.123182867, (0.9402965440674935, 0.18009701371237227, -0.2888036145812153)),
    # the same: a millimetre off a corner, and a face met 13 cm on, where its rays showed what is a quarter of a metre behind
    'aslant in the plain throat': (SHAPES[1], -0.6173056364059448, (0.5970219373703003, 0.38499802350997925, -0.7038049101829529), (1.683194875717163, 1.2933261394500732, -2.2721080780029297, -0.4547700583934784), (0.5284509658813477, 0.5742332339286804, 0.36211827397346497, -0.5097706913948059, -0.25188490748405457, 0.47167062759399414, 0.5375247597694397, 0.6520336866378784, -0.65181565284729, 0.5572755932807922, -0.39548730850219727, -0.32889223098754883, 0.4821099463325631, 0.37044159572735674, -0.6507897091125905, 0.4547700279430611), 0.15000000596046448, 2.788537931, (-0.790996203262932, 0.4287806924571843, -0.4364311219844784)),
    # the eye in the cube, and a ray that comes to two of its sides' planes one soon after the other: by less than the third power the farther one was the nearer
    'two ways out': (SHAPES[8], 3.506559133529663, (-0.1170319989323616, -0.9806791543960571, -0.15675434470176697), (-0.7373498678207397, -7.711928367614746, -1.220523476600647, 2.7677693367004395), (-0.6890422105789185, 0.6794102787971497, -0.03211488202214241, -0.2501823306083679, -0.7099652290344238, -0.6118237972259521, 0.22704915702342987, 0.2647068202495575, 0.1409066915512085, 0.1420048475265503, 0.9715002775192261, -0.12715014815330505, -0.0362704605968562, -0.379352063641179, -0.06003791496758512, -0.9225897865604279), 0.15000000596046448, 1.1930718270882663, (0.7459452217976974, -0.19100333667281594, 0.6380309223282938)),
    # the eye a hair off the cube, and a ray that goes by it: of its stretch one ray began at the eye and the next before it, and it was shown right at the eye
    'beside a cube': (SHAPES[4], -4.013715744018555, (-0.8976989984512329, -0.1318226158618927, 0.42042750120162964), (-2.75099515914917, -0.24067361652851105, 1.1722208261489868, -3.9130780696868896), (0.3601946532726288, -0.0840158611536026, 0.8280636072158813, -0.42132148146629333, 0.030672376975417137, 0.8998289704322815, 0.2567303478717804, 0.3513639271259308, 0.16862070560455322, -0.42049166560173035, 0.3093900978565216, 0.8360810875892639, -0.9169983955218376, -0.08022453964235259, 0.39074027927710253, 0.0), 0.15000000596046448, 2.400123613629273, (0.35100045864248525, 0.3628319053251516, 0.8632216779135639)),
    # the eye a millimetre off a cube's corner, on a fillet, and a ray that goes by the cube all along: where a body that the space bends round was left to what is for a straight way, it was shown 35 cm on
    'past a corner': (SHAPES[0], 5.066418647766113, (-0.39549684524536133, 0.8873001337051392, 0.2372356355190277), (-1.2722898721694946, 2.9871628284454346, 0.7016800045967102, 4.734858512878418), (0.36328044533729553, 0.21529462933540344, -0.8978351354598999, -0.1247703805565834, -0.41724446415901184, -0.7117995023727417, -0.27057838439941406, -0.49601998925209045, -0.7914889454841614, 0.27388104796409607, -0.31647223234176636, 0.4453984200954437, -0.25976834759285206, 0.6099005964834764, 0.14326472238769, -0.734858413109054), 0.15000000596046448, 2.8815637852908154, (0.3056826689153144, -0.11640738695753486, 0.9449907091664753)),
    # the eye a quarter of a millimetre under a side's plane, and a ray that goes up through that before it comes to the cube and back to it where the cube has ended: by less than the third power it came back half a metre on, to the cube's last hair
    'back to a side': (SHAPES[0], 2.0952749252319336, (0.9370466470718384, -0.15128886699676514, 0.3147304356098175), (2.931269645690918, -0.3730451762676239, 0.5181659460067749, 2.0886359214782715), (-0.06968895345926285, -0.10920915007591248, 0.3156076967716217, 0.9400045871734619, 0.18131710588932037, 0.1614874005317688, -0.9094523191452026, 0.3375535309314728, -0.08696529269218445, -0.9728990793228149, -0.20845948159694672, -0.04948762059211731, 0.9770898818969727, -0.12434838712215424, 0.1727219820022583, 0.0), 0.15813679993152618, 1.2277485487202324, (0.33505230162250677, 0.13553385178573082, -0.9324004130108179)),
    # a ball in front of the eye seen round the whole throat, a little before the ray is at the eye's direction again
    'a ball a turn on': (SHAPES[0], -2.490133047103882, (0.2859309573623856, -0.7668382417951264, -0.5746325769936722), (0.5713683366775513, -2.3142056465148926, -1.8215352296829224, -2.543774366378784), (), 0.2423572987318039, 1.565657312071651, (0.80799057404698, 0.5153237937988588, -0.2856442189087374)),
    # a ball that the ray goes by for ten turns round a narrow throat, each a third of a millimetre nearer, and then into it by a fiftieth of a millimetre, and deeper on each turn after
    'a ball deeper by turns': ((0.097, 1.476, 7.017), 1.7334390878677368, (0.7698266579803983, -0.2562498772804437, 0.5845536049469615), (-0.09479081630706787, 0.018718229606747627, 0.008563308045268059, 1.7618831396102905), (), 0.06188110634684563, 1.5682086255361831, (0.44873071638068385, 0.8685972552481893, -0.21018932501863735)),
    # next to the ray that winds for ever, the eye and the cube on a fillet: of the three rays of its stretch each came up to the cube's height after another turn, and it was shown 40 cm too soon
    'a cube after some turns': ((0.477, 7.786, 1.034), -0.8963227868080139, (-0.3668806254863739, 0.7811732888221741, -0.505140483379364), (-0.1751132756471634, 0.36752617359161377, -0.24934811890125275, -0.5963214039802551), (-0.5257400870323181, -0.49755603075027466, -0.3754442036151886, -0.5788583755493164, -0.5793164372444153, 0.24122662842273712, 0.7590163350105286, -0.17348313331604004, -0.503447413444519, -0.31882748007774353, -0.10083124041557312, 0.7966949343681335, -0.366784039756174, 0.769803055581438, -0.522272854632, 0.010187694153465333), 0.05000000074505806, 1.766230750237018, (0.9271896539011266, 0.351199258062199, -0.13030132483733275)),
    # the eye in the cube a hair under a side by the zone's edge, and a ray that runs along that side: of the two pieces that meet there the one has it come out past its end, and the next before its beginning
    'out along a side': (SHAPES[8], 4.7616963386535645, (0.4808777868747711, -0.4857133626937866, -0.7299582958221436), (4.626655578613281, -4.40559196472168, -6.63062047958374, 3.0), (0.44691571593284607, 0.4142915904521942, 0.7928611636161804, 0.0, 0.23068708181381226, -0.9096953868865967, 0.34530821442604065, -0.0, -0.8643204569816589, -0.028579166159033775, 0.5021288990974426, 0.0, 0.0, 0.0, 0.0, -1.0), 0.25, 2.0090027229769314, (0.776781595089411, -0.15012139992578954, 0.6116158319658769)),
    # the same where a cell of the picture shows it: 7 mm from the eye, by the cylinder's end
    'out along a side by a cell': (SHAPES[0], 4.005141258239746, (0.07235239446163177, -0.8496886491775513, -0.5222971439361572), (0.049546170979738235, -2.5553712844848633, -1.6075910329818726, 4.195978164672852), (0.7734636068344116, 0.13605782389640808, 0.03946957364678383, -0.6178061962127686, 0.3084436357021332, 0.38474687933921814, -0.7605904340744019, 0.42229679226875305, 0.5534958839416504, -0.3804081678390503, 0.38387301564216614, 0.6336982250213623, 0.01609111577272415, -0.8299082517623901, -0.5220975279808044, -0.19597826898097992), 0.25, 2.358859663078241, (-0.8038185619923137, 0.2603407653767362, -0.5348816698631335)),
}


# A ray that was said to be clear of a floor that it goes under before it comes to the body: floor_asked's S, and from el on
KEPT_ROUND = ((0.051, 4.368, 0.0), 6.906024932861328, (0.38914892077445984, -0.7601259350776672, 0.5203572511672974), (0.06194131448864937, -0.1278081089258194, 0.03588978573679924, 0.9083467721939087), (), 0.09690000116825104, 0.04890098050236702, 3.1128867484806593, (-0.6261772032375507, 0.19602584575992327, 0.754636319510273))


def kept_check(S, passes, which):
    """What is wrong with that ray of KEPT and those half a pixel and a pixel to each side: where each comes into the body, or out of it from an eye within."""
    return asked_again(S, passes, which, *KEPT[which][1:])


def asked_again(S, passes, which, *kept):
    el, en, C, E, size, chi, across = (np.array(v) if isinstance(v, tuple) else v for v in kept)
    off, cube = C[:3] - (C[:3] @ en) * en, E.size > 0
    t, E = tg.unit(off), E.reshape(4, 4) if cube else np.eye(4)
    u, by = np.cross(en, t), 1.5 * APART * np.array([[0, 0], [1, 0], [-1, 0], [0, 1], [0, -1], [2, 0], [-2, 0]])
    chis, angs = chi + by[:, 0], math.atan2(across @ u, across @ t) + by[:, 1] / math.sin(chi)
    look = np.r_[math.copysign(1.0, el) * math.cos(chi), math.sin(chi) * (np.array(tg.frame_of(en)) @ across)]
    got = passes.shown(chis, angs, en, t, u, passes.drawn(*passes.work_out(S, el, en, C, E, size, cube, np.array([*tg.frame_of(look), -look]), 1.0)))
    wrong = []
    for c, a, met, point in zip(chis, angs, *got):
        # (as far on as it takes to come there, and by less than a graze of a pixel's is deep)
        for far in (0.6, 6.0, 60.0):
            x = np.linspace(0.0, far, 60001)
            y = Way(S, el, float(c), far + 0.1).sol(x)
            g = outside(not cube, embed(S, y[0], y[2], en, math.cos(a) * t + math.sin(a) * u), C, E, size)
            turns = g < 0 if g[0] > 0 else g > 0
            if turns.any():
                break
        enters = x[np.argmax(turns)] if turns.any() else math.inf
        # (along a side a tenth of a pixel aside is some millimetres on. And one that is lost altogether goes deeper than that into it, or out of it, on that turn or a later one)
        aside = abs(np.interp(met, x, g)) < 0.3 * APART * met if np.isfinite(met) else np.max(g * np.sign(-g[0]), initial=0.0) < max(GRAZE, 0.3 * APART * min(enters, x[-1]))
        if met != enters and not abs(met - enters) < 1e-3 + 2 * x[1] and not aside:
            wrong.append(f'{which}: chi {c:.9f}, shown at {met:.4f}, should be at {enters:.4f}')
        why = held_against(S, el, float(c), en, math.cos(a) * t + math.sin(a) * u, not cube, C, E, size, met, point)
        if why:
            wrong.append(f'{which}: chi {c:.9f}, {why}')
    return wrong


def floor_asked(S, passes, which, el, en, C, E, size, lift, chi, across):
    """Whether what that ray shows, or one of a pixel round it, is said to be clear of a floor that its way goes under before."""
    en, C, across, E = (np.array(v) for v in (en, C, across, E))
    off, cube = C[:3] - (C[:3] @ en) * en, E.size > 0
    t, E = tg.unit(off), E.reshape(4, 4) if cube else np.eye(4)
    u, by = np.cross(en, t), 1.5 * APART * np.array([[0, 0], [1, 0], [-1, 0], [0, 1], [0, -1], [2, 0], [-2, 0]])
    chis, angs = chi + by[:, 0], math.atan2(across @ u, across @ t) + by[:, 1] / math.sin(chi)
    look = np.r_[math.copysign(1.0, el) * math.cos(chi), math.sin(chi) * (np.array(tg.frame_of(en)) @ across)]
    got, _ = passes.shown(chis, angs, en, t, u, passes.drawn(*passes.work_out(S, el, en, C, E, size, cube, np.array([*tg.frame_of(look), -look]), 1.0, lift=lift)))
    wrong = []
    for c, a, met, may in zip(chis, angs, got, passes.floor.copy()):
        if np.isfinite(met) and not may:
            y = Way(S, el, float(c), float(met)).sol(np.linspace(0.0, float(met), 20001))
            low = float(np.min(S.r(y[0]) * (np.cos(y[2]) * en[2] + np.sin(y[2]) * (math.cos(a) * t + math.sin(a) * u)[2]))) + lift
            if low < -0.01:
                wrong.append(f'{which}: chi {c:.9f}: said to be clear of the floor for {met:.3f} m, and goes {-low:.4f} m under it')
    return wrong


def eye_and_body(S, rng):
    """An eye anywhere, in a body one time in ten, and a body anywhere in the zone, or by the eye, or where the cylinder ends."""
    f32 = lambda v: np.asarray(v, 'f4').astype(float)
    while True:
        el = float(np.float32(tg.eye_at(eye_places(S), rng)))
        en, ball, inside = f32(tg.frame(rng)[0]), rng.uniform() < 0.5, rng.uniform() < 0.1
        size = float(np.float32(min(math.exp(rng.uniform(math.log(0.04), math.log(0.6))), 1.9 * S.rho0 / (1.0 if ball else math.sqrt(3.0)))))
        kind = rng.integers(3)
        lb = el + rng.uniform(-0.5, 0.5) * size if inside else rng.uniform(-S.L - size, S.L + size) if kind == 0 else el + rng.normal() * (1.0 + size) if kind == 1 \
            else rng.choice([-1, 1]) * (S.Lc + rng.uniform(-0.3, 1.0) * max(S.L - S.Lc, 0.3))
        nb = en + rng.uniform(-0.5, 0.5, 3) * size / float(S.r(abs(el))) if inside else tg.frame(rng)[0] if rng.uniform() < 0.6 else en + rng.normal(size=3) * rng.choice([0.02, 0.3])
        if abs(el) < 1e-3 or abs(lb) > S.L + size:
            continue
        nb = tg.unit(nb)
        (C, E), eye = body_at(S, rng, lb, nb), np.r_[float(S.r(abs(el))) * en, float(S.w(el))]
        g = float(outside(ball, eye[None], C, E, size)[0])
        off = C[:3] - (C[:3] @ en) * en
        if (g < -0.01) == inside and abs(g) > 0.01 and np.linalg.norm(off) > 1e-5:
            t = tg.unit(off)
            return el, en, C, np.eye(4) if ball else E, size, not ball, t, np.cross(en, t)


def between_pieces(S, shown, chi, ang, point, way, size, edges, rng):
    """Rays that enter the body where one piece of the way ends and the next begins, at a fillet's either end: which of two such pieces shows it there says each by itself, so a ray may be
    in neither. By halves between two rays, one that enters it before that place and one after it, and then from a millionth of a radian off to a pixel. A ray is lost if
    those next to it on two sides meet the body and it does not. The rays asked, those lost, how far on it is next to them; and the rays at those places."""
    met, asked, missed, joints = np.flatnonzero(np.isfinite(way)), 0, [], [np.zeros((0, 2))]
    for past in (lambda p: np.abs(p[:, 3]) - S.Lc if S.Lc > 0 else p[:, 3], lambda p: np.linalg.norm(p[:, :3], axis=1) - S.Rout):
        over = past(point)
        # (next to each other off the eye's direction: so all but always of one of its images)
        near = met[np.argsort(chi[met])]
        a, b = np.concatenate([(near[:-k], near[k:]) for k in range(1, 6)], 1) if len(near) > 5 else np.zeros((2, 0), int)
        k = np.flatnonzero((over[a] < 0) != (over[b] < 0))
        k = rng.permutation(k)[:JOINTS]
        a, b = np.where(over[a[k]] < 0, a[k], b[k]), np.where(over[a[k]] < 0, b[k], a[k])
        on, off = np.c_[chi[a], ang[a]], np.c_[chi[b], ang[b]]
        for _ in range(24):
            half = 0.5 * (on + off)
            now, at = shown(*half.T)
            keep = np.isfinite(now)
            asked += len(half)
            missed.append(half[~keep])
            on, off, half, at = on[keep], off[keep], half[keep], at[keep]
            under = (past(at) < 0)[:, None]
            on, off = np.where(under, half, on), np.where(under, off, half)
            if not len(on):
                break
        if not len(on):
            continue
        joints += [on, off]
        by = np.outer([-1.0, 1.0], np.geomspace(1e-6, 3 * APART, 12)).ravel()
        at = np.c_[(on[:, :1] + by).ravel(), np.repeat(on[:, 1], len(by))]
        at = at[(at[:, 0] > 1e-3) & (at[:, 0] < math.pi - 1e-3)]
        asked += len(at)
        missed.append(at[~np.isfinite(shown(*at.T)[0])])
    # And where two spans of the picture meet (edges: at what chi)
    if len(met) and len(edges):
        i = rng.choice(met, 2 * JOINTS)
        edge = np.sort(edges)[np.clip(np.searchsorted(np.sort(edges), chi[i]), 0, len(edges) - 1)] + rng.uniform(-1, 1, len(i)) * 3 * APART / 128
        at = np.c_[edge, ang[i]]
        asked += len(at)
        missed.append(at[~np.isfinite(shown(*at.T)[0])])
    at = np.concatenate(missed) if missed else np.zeros((0, 2))
    at = at[(at[:, 0] > 1e-3) & (at[:, 0] < math.pi - 1e-3)]
    joints = np.concatenate(joints)
    if not len(at):
        return asked, at, at[:, 0], joints
    # A tenth of a pixel to two sides of it the body is there, and on one turn of the way (ten turns on rays that much apart go metres further one than the other).
    # Not all round it: what is lost is a slit, along where the pieces meet
    near = 0.3 * APART
    ways = np.array([shown(at[:, 0] + dx * near, at[:, 1] + dy * near / np.sin(at[:, 0]))[0] for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))])
    with np.errstate(invalid='ignore'):
        one = [np.abs(a - b) < np.minimum(np.maximum(size, 0.02 * a), math.pi * S.rho0) for a, b in (ways[:2], ways[2:])]
    lost = one[0] | one[1]
    return asked, at[lost], np.nanmax(np.where(np.isfinite(ways), ways, np.nan)[:, lost], axis=0) if lost.any() else at[:0, 0], joints


def apart_at_joint(S, el, chi, way, point, curves):
    """How far apart two pieces have a ray across the way and along the profile next to where they meet, that is at the point where it is shown to enter a body, way metres on (curves: those of Pixels.curves of each
    piece). In shares of what zone_here asks either for past its end; and how far apart two pixels' rays are there. None if it is not there that the two meet."""
    off, t = [], np.linspace(-1.1, 1.1, 4401)[:, None]
    for kind, piece in curves.items():
        best = np.inf, None, None, kind
        for a, m, per, winds in piece:
            turn = math.hypot(2 * math.pi * S.rho0, winds)
            n = round((way - m) / turn) if winds else 0
            for turns in (n - 1, n, n + 1) if winds else (0,):
                at = a[0] + np.array([0.0, 0.0, 0.0, turns * winds]) + t * (a[1] + t * (a[2] + t * a[3])) - point
                k = int(np.einsum('ij,ij->i', at, at).argmin())
                goes = tg.unit(a[1] + t[k] * (2 * a[2] + 3 * t[k] * a[3]))
                # (not where it goes by there on another turn, or before it went through the throat)
                if np.linalg.norm(at[k]) < best[0] and abs(m + turns * turn * (winds != 0) + t[k, 0] * per - way) < 0.01 * way + 0.5 * math.pi * S.rho0:
                    best = float(np.linalg.norm(at[k])), at[k] - at[k] @ goes * goes, goes, kind
        off.append(best)
    # (the two that go by there: to a piece at the throat's other end it is metres)
    off = sorted(off, key=lambda q: q[0])[:2]
    step = min(1e-6, 0.1 * chi, 0.1 * (math.pi - chi))
    beside = [embed(S, y[0], y[2], np.array([1.0, 0.0, 0.0]), np.array([0.0, 1.0, 0.0]))[0] for y in (Way(S, el, chi + d, way).sol(np.array([way])) for d in (-step, step))]
    wide = 3 * APART * float(np.linalg.norm(beside[1] - beside[0])) / (2 * step)
    l = abs(tg.l_of(S, point))
    joint, past, by, over = S.L, abs(l - S.L), np.r_[tg.unit(point[:3]), 0.0], 0.3 * wide + 1e-4
    over = max(over, math.sqrt(0.2 * S.R * wide))
    if abs(l - S.Lc) < past:
        joint, past, by = S.Lc, abs(l - S.Lc), np.array([0.0, 0.0, 0.0, 1.0])
        over = min(0.3 * wide + 1e-4, (0.6 * S.R * S.rho0 * off[0][2][3] ** 2 * wide) ** (1 / 3) + 1e-4)
    if past > 1e-4:
        return None
    if len(off) > 1 and off[1][0] < 0.1 * way + over:
        return abs((off[0][1] - off[1][1]) @ by) / over, wide
    # One piece alone has it. So it has to be of a ray that but touches where two meet, or starts next to there: from here both ways on it leaves what the piece is asked for past its end, if it does, to that
    # piece's own side. (Where the throat has no cylinder the two are to both sides of its middle)
    x = np.linspace(max(way - math.pi * S.rho0, 0.0), way + math.pi * S.rho0, 20001)
    l, kind = Way(S, el, chi, x[-1]).sol(x)[0], off[0][3]
    y, own = (np.abs(l) - joint, (kind in (0, 4)) if joint == S.L else kind != 2) if joint > 0.0 else (l * math.copysign(1.0, el), kind < 2)
    here = int(np.abs(x - way).argmin())
    leaves = [side[np.abs(side) > over][:1] for side in (y[here::-1], y[here:])]
    return None if off[0][0] < 0.1 * way + over and all((v > 0.0) == own for q in leaves for v in q) else (math.inf, wide)


def places_by(way, size):
    """Samples of a way next to where it comes to a body, way metres on: hundreds of kilometres of it before that have room in no memory."""
    wide = min(2 * size + 0.5 + 0.02 * way, 1000.0)
    return np.linspace(max(way - wide, 0.0), way + wide, int(2 * wide / STEP) + 2)


def loses(S, passes, rng):
    """What the drawn cells of a body lose of it, a line each; how many rays met it."""
    el, en, C, axes, size, cube, t, u = eye_and_body(S, rng)
    out, room, side = [], LAYOUT['CELL_ROOM'], math.copysign(1.0, el)
    of = lambda chi, ang: np.c_[side * np.cos(chi), np.sin(chi)[:, None] * ((np.cos(ang)[:, None] * t + np.sin(ang)[:, None] * u) @ np.array(tg.frame_of(en)).T)]
    def camera(to):
        a, b = tg.frame_of(to)
        return np.array([a, b, -to])
    def picture(cam, wide, **how):
        n, stretches = passes.work_out(S, el, en, C, axes, size, cube, cam, wide, **how)
        return passes.drawn(min(n, room), stretches), passes.fits
    def within(chi, ang, cam, wide):
        d = of(chi, ang) @ cam.T
        return (d[:, 2] < 0) & (np.abs(d[:, :2]).max(1) < -0.999 * wide * d[:, 2])
    where = f'eye l {el:.4f} body l {tg.l_of(S, C):.4f} {"cube" if cube else "ball"} {size:.3f}'
    cam, wide = camera(tg.unit(rng.normal(size=3))), 8.0
    every, fits = picture(cam, wide, alone=True)
    if not fits or not len(every[0]):
        return out, 0
    # rays anywhere in those cells, and by the body's outline: between one that meets it and one that does not
    # (a GPU's threads leave the cells in another order each time)
    k = np.lexsort((*every[0][:, 1:].T, *every[2].T, *every[1].T))[rng.integers(len(every[0]), size=WHOLE_RAYS)]
    chi = every[1][k, 0] + every[1][k, 1] * rng.uniform(every[0][k, 1], every[0][k, 2])
    ang = every[2][k, 2] * rng.uniform(every[0][k, 3], every[0][k, 4])
    ang = np.where((every[1][k, 2].astype(int) & 32) > 0, math.pi - ang, ang)
    way, point = passes.shown(chi, ang, en, t, u, every)
    joints, holes, far, at_joint = between_pieces(S, lambda chi, ang: passes.shown(chi, ang, en, t, u, every), chi, ang, point, way, size,
                                                  np.unique(np.concatenate([every[1][:, 0] - every[1][:, 1], every[1][:, 0] + every[1][:, 1]])), rng)
    # (past the picture's edge a span may have no cells)
    seen = within(*holes.T, cam, wide)
    holes, far = holes[seen], far[seen]
    passes.joints = getattr(passes, 'joints', 0) + joints
    at_joint = at_joint[np.unique(np.linspace(0, len(at_joint) - 1, JOINT_WAYS).astype(int))] if len(at_joint) else at_joint
    curves = passes.curves(*at_joint.T, en, t, u, every) if len(at_joint) else []
    ways, points = passes.shown(*at_joint.T, en, t, u, every) if len(at_joint) else ((), ())
    for j, ((c, a), far_, p) in enumerate(zip(at_joint, ways, points)):
        of_pieces = {}
        for ray, k, *curve in curves:
            if ray == j:
                of_pieces.setdefault(k, []).append(curve)
        two = apart_at_joint(S, el, float(c), float(far_), p, of_pieces) if np.isfinite(far_) else None
        # (An image thinner than a pixel may be there or not. And within a tenth of a pixel of the ray that winds for ever others go along the throat by next to nothing where the cylinder ends, and
        # nothing is left there of what a piece is asked for: whether those are in one of the pieces between_pieces has asked)
        winds = math.asin(min(float(S.r(0.0)) / float(S.r(abs(el))), 1.0))
        if not two or two[1] > 2 * size or min(abs(c - winds), abs(math.pi - c - winds)) < 0.3 * APART:
            continue
        passes.off_joint = passes.off_joint + [two[0]]
        if two[0] > 1.0:
            out.append(f'{where}: where two pieces of the way meet, {far_:.3f} m on, they have it {two[0]:.2f} of what either is asked for past there apart: chi {c:.10f} round {a:.7f}')
    for j in rng.permutation(len(holes))[:8]:
        # (some go by a side by a hundredth of a millimetre, and next to the ray that winds for ever an image may be finer than what is between it and those next to it)
        to, deep, there_ = math.cos(holes[j, 1]) * t + math.sin(holes[j, 1]) * u, np.inf, []
        for by in (0.0, -0.3 * APART, 0.3 * APART):
            by_ = places_by(float(far[j]), size)
            sol = Way(S, el, float(np.clip(holes[j, 0] + by, 0.0, math.pi)), by_[-1])
            y = sol.sol(by_)
            deep = min(deep, -float(np.min(outside(not cube, embed(S, y[0], y[2], en, to), C, axes, size))))
            y = sol.sol(np.array([float(far[j])]))
            there_.append(embed(S, y[0], y[2], en, to)[0])
        # Half a pixel deep, by how far apart two pixels' rays are there: of a ray that goes in by less the place may be off by as much, and it is at the body's edge. (And in a body thinner than that none is)
        if deep > max(GRAZE, 0.5 * 5.0 * float(np.linalg.norm(there_[2] - there_[1]))):
            passes.slits = getattr(passes, 'slits', 0) + len(holes)
            if S.rho0 < WITH_ROOM:
                break
            out.append(f'{where}: {len(holes)} rays of {joints} may be in no piece of the way, and this one and those next to it go {deep:.4f} m into it: chi {holes[j, 0]:.10f} round {holes[j, 1]:.7f}')
            break
    met = np.flatnonzero(np.isfinite(way))
    if len(met):
        i, far, to = rng.choice(met, WHOLE_RAYS), 10 ** rng.uniform(-3, -0.5, WHOLE_RAYS), rng.uniform(0, 2 * np.pi, WHOLE_RAYS)
        on, off = np.c_[chi[i], ang[i]], np.c_[np.clip(chi[i] + far * np.cos(to), 1e-4, math.pi - 1e-4), ang[i] + far * np.sin(to) / np.maximum(np.sin(chi[i]), 0.05)]
        missed = ~np.isfinite(passes.shown(*off.T, en, t, u, every)[0])
        on, off = on[missed], off[missed]
        for _ in range(7):
            half = 0.5 * (on + off)
            hit = np.isfinite(passes.shown(*half.T, en, t, u, every)[0])[:, None]
            on, off = np.where(hit, half, on), np.where(hit, off, half)
        chi, ang = np.r_[chi, on[:, 0]], np.r_[ang, on[:, 1]]
    seen = within(chi, ang, cam, wide)
    chi, ang = chi[seen], ang[seen]
    way = passes.shown(chi, ang, en, t, u, every)[0]
    # (an image as fine as a third of a pixel may be there or not: what all four rays round it show has to be)
    whole = np.isfinite(way)
    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        whole &= np.abs(passes.shown(np.clip(chi + dx * APART, 1e-6, math.pi - 1e-6), ang + dy * APART / np.maximum(np.sin(chi), 1e-3), en, t, u, every)[0] - np.where(np.isfinite(way), way, 0.0)) < 0.3
    # (with no room for all of them another set is left out each time: in a throat narrower than WITH_ROOM, and in a wider one that is wrong by itself, shape_checks)
    cells, fits = picture(cam, wide)
    if not fits:
        return out, 0
    drawn, point = passes.shown(chi, ang, en, t, u, cells)
    lost = np.flatnonzero(whole & (drawn > np.where(np.isfinite(way), way, 0.0) * 1.001 + 0.05))
    # (with no cell left out there are stretches that end short of the body too, and next to it they may show it sooner than it is: so it has to be there)
    # (And where two spans meet both have the rays by that, each as its own last one: next to the ray that parts those to one universe from those to the other these may be an image each. So it is not lost if
    # it is drawn as a ray a hundredth of a pixel from it has it)
    def there(some, got):
        for j in some[np.unique(np.linspace(0, len(some) - 1, 8).astype(int))] if len(some) else ():
            to, x = math.cos(ang[j]) * t + math.sin(ang[j]) * u, places_by(float(way[j]), size)
            x = x[x < float(way[j]) * 1.001 + 0.05]
            y = Way(S, el, float(chi[j]), x[-1]).sol(x)
            if np.min(outside(not cube, embed(S, y[0], y[2], en, to), C, axes, size)) >= -GRAZE:
                continue
            next_to = []
            for by in (-0.03 * APART, 0.03 * APART) if np.isfinite(got[j]) else ():
                x = places_by(float(got[j]), size)
                y = Way(S, el, float(chi[j]) + by, x[-1]).sol(x)
                g = outside(not cube, embed(S, y[0], y[2], en, to), C, axes, size)
                next_to.append(x[int(np.argmax(g < 0))] if (g < 0).any() else math.inf)
            if not any(abs(v - got[j]) < 1e-3 * got[j] + 0.05 for v in next_to):
                yield j
    for j in there(lost, drawn):
        out.append(f'{where}: {len(lost)} rays of {int(whole.sum())} lost, chi {chi[j]:.10f} round {ang[j]:.7f}: met at {way[j]:.4f}, drawn {drawn[j]:.4f}')
        break
    # (nor is anything there sooner: between what the body by itself is known to show and what it is drawn with)
    for j in np.flatnonzero(whole & np.isfinite(way) & (drawn < np.where(np.isfinite(way), way, 0.0) * 0.999 - 0.05))[:1]:
        out.append(f'{where}: chi {chi[j]:.10f} round {ang[j]:.7f}: met at {way[j]:.4f}, and drawn sooner, at {drawn[j]:.4f}')
    if whole.any():
        # in a narrow picture
        look = camera(tg.unit(of(chi, ang)[rng.choice(np.flatnonzero(whole))] + 0.2 * rng.normal(size=3)))
        cells, fits = picture(look, 0.5)
        now = passes.shown(chi, ang, en, t, u, cells)[0]
        lost = np.flatnonzero(fits & whole & within(chi, ang, look, 0.5) & np.isfinite(drawn) & ~np.isfinite(now))
        for j in there(lost, now):
            out.append(f'{where}: {len(lost)} rays lost in a narrow picture, chi {chi[j]:.10f} round {ang[j]:.7f}, {way[j]:.4f} m on')
            break
        # with a floor
        lift = float(np.float32(rng.uniform(-S.rho0, S.rho0) if rng.uniform() < 0.7 else rng.uniform(-S.Rout, S.Rout)))
        if lift + float(S.r(abs(el))) * en[2] > 0.02:
            cells, fits = picture(cam, wide, lift=lift)
            if not fits:
                return out, int(whole.sum())
            now = passes.shown(chi, ang, en, t, u, cells)[0]
            hidden = np.flatnonzero(whole & (drawn < RAY) & (point[:, 2] + lift > 0.0) & (now > drawn + 0.05))
            def lowest(j, far):
                """How low the rays go that come to the ray's point, of it and those a third of a pixel off. (Next to the one that winds for ever they may part, and go to another universe.)"""
                low = []
                for a in (chi[j], chi[j] - APART, chi[j] + APART):
                    sol = Way(S, el, float(np.clip(a, 0, math.pi)), far)
                    y = sol.sol(np.linspace(0.0, sol.t[-1], int(sol.t[-1] / STEP) + 2))
                    to = math.cos(ang[j]) * t + math.sin(ang[j]) * u
                    if np.linalg.norm(embed(S, y[0][-1:], y[2][-1:], en, to)[0] - point[j]) < size:
                        low.append(float(np.min(S.r(y[0]) * (np.cos(y[2]) * en[2] + np.sin(y[2]) * to[2]))) + lift)
                return low
            # what is said not to come to the floor before the body does not (zone_floor), but for a hair: then its texture is not asked
            clear = np.flatnonzero(np.isfinite(now) & (now < RAY) & (point[:, 2] + lift > 0.0) & ~passes.floor)
            for j in rng.permutation(clear)[:5]:
                low = lowest(j, float(now[j]))
                if low and max(low) < -0.01:
                    out.append(f'{where}: lift {lift:.4f}, chi {chi[j]:.10f} round {ang[j]:.7f}: said to be clear of the floor for {now[j]:.3f} m, and the ray goes {-max(low):.4f} m under it')
            reach_ = size * (math.sqrt(3.0) if cube else 1.0)
            # (In a throat narrower than WITH_ROOM a body so large for how it bends that a stretch is for a whole fillet, ZONE_THROUGH, may have the way next to it on two turns at once: of such a one the texture tells,
            # as of all bodies before, and here they are only counted.)
            # and what surely comes under it, by the throat's least r on the way round, is not drawn: its texture is not asked, with foveation that is coarse. (Turned less than half a turn past the lowest, or more than once)
            for j in rng.permutation(np.flatnonzero(np.isfinite(now) & (point[:, 2] + lift > 0.0)))[:5]:
                passes.over_asked = getattr(passes, 'over_asked', 0) + 1
                to = math.cos(ang[j]) * t + math.sin(ang[j]) * u
                up, sol = math.hypot(en[2], to[2]), Way(S, el, float(chi[j]), float(now[j]))
                round_, lowest_at = abs(float(sol.sol(np.array([float(now[j])]))[2][0])), math.atan2(-to[2], -en[2]) % (2.0 * math.pi)
                if not (S.rho0 * up > lift + 0.01 * S.rho0 and round_ > lowest_at + 0.05):
                    continue
                passes.over_floor = getattr(passes, 'over_floor', 0) + 1
                if S.rho0 >= WITH_ROOM or reach_ * (1.0 / max(S.R, 1e-9) + 1.0 / S.rho0) < 1.0:
                    out.append(f'{where}: lift {lift:.4f}, chi {chi[j]:.10f} round {ang[j]:.7f}: drawn {now[j]:.3f} m on, and the ray goes {S.rho0 * up - lift:.4f} m under the floor and more, turned by {lowest_at:.3f} of {round_:.3f}')
            for j in rng.permutation(hidden)[:3]:
                low = lowest(j, float(drawn[j]))
                if low and min(low) > 1e-3:
                    out.append(f'{where}: lift {lift:.4f}, chi {chi[j]:.10f} round {ang[j]:.7f}: not drawn for the floor, and the ray keeps {min(low):.4f} m over it')
    return out, int(whole.sum())


def first_turns(S, el, en, chi, d, C, E, size, cube, most=np.inf):
    """How far on rays chi off the outward direction, in planes to d, first come into a body along the cylinder: exactly, as there a way is a circle and a line. inf: never
    before the cylinder's end, nor within most metres. All its turns that are near enough along it are gone through."""
    reach, side = size * (math.sqrt(3.0) if cube else 1.0), math.copysign(1.0, el)
    slope, out = side * np.cos(chi), np.full(len(chi), np.inf)          # along the cylinder a metre of the way
    turn = np.sin(chi) / S.rho0
    a, b = d @ C[:3], en @ C[:3]
    at, wide = np.arctan2(a, b), math.pi if reach >= S.rho0 else 1.2 * 2 * math.asin(min(reach / (2 * S.rho0), 1.0)) + 0.05
    with np.errstate(divide='ignore', invalid='ignore'):
        ends = np.sort(np.c_[(C[3] - reach - el) / slope, (C[3] + reach - el) / slope], 1)
        last = np.minimum(np.where(slope > 0, (S.Lc - el) / slope, (-S.Lc - el) / slope), most)
    ends = np.clip(np.nan_to_num(ends, nan=0.0), 0.0, last[:, None])

    def apart(s, k):
        c, z = np.cos(s * turn[k, None]), np.sin(s * turn[k, None])
        X = np.concatenate([S.rho0 * (c[..., None] * en + z[..., None] * d[k][:, None]), (el + slope[k, None] * s)[..., None]], -1)
        return outside(not cube, X, C, E, size)
    n = np.ceil((ends[:, 0] * turn - at - wide) / (2 * math.pi))
    while True:
        mid = (at + 2 * math.pi * n) / turn
        k = np.flatnonzero(~np.isfinite(out) & (mid - wide / turn < ends[:, 1]) & (ends[:, 1] > ends[:, 0]))
        if not len(k):
            break
        s, hi = np.maximum(mid[k] - wide / turn[k], np.maximum(ends[k, 0], 0.0)), np.minimum(mid[k] + wide / turn[k], ends[k, 1])
        # (it comes nearer by no more than it goes: steps of what is left go past nothing longer than the least of them)
        on = np.flatnonzero(s < hi)
        while len(on):
            g = apart(s[on, None], k[on])[:, 0]
            out[k[on[g <= 0]]] = s[on[g <= 0]]
            on, g = on[g > 0], g[g > 0]
            s[on] += np.maximum(g, 1e-6)
            on = on[s[on] < hi[on]]
        n[k] += 1
    return out


def pair_checks(S, passes, rng, pairs):
    """Two bodies in one picture, one on a ray's way to the other: each ray shows the one it comes to first, as in the pictures of either by itself. (What is surely behind a body is not drawn: ZONE_WALLS. But what is
    before it is, and what is beside.) What is wrong, a line each, and how many rays were asked."""
    wrong, asked = [], 0
    for j in range(pairs):
        passes.eye = j & 1
        el, en, C, axes, size, cube, t, u = eye_and_body(S, rng)
        side, (a, b) = math.copysign(1.0, el), tg.frame_of(en)
        to = tg.unit(rng.normal(size=3))
        cam, wide = np.array([*tg.frame_of(to), -to]), 8.0

        def picture(bodies):
            """How far on each of some rays comes to a body, and to which (directions: chi off the outward one, and the unit vectors across it). Of one with no walls: a wrong one hides its own body too."""
            n, stretches = passes.work_out(S, el, en, *bodies[0], cam, wide, also=bodies[1:], walls=len(bodies) > 1)
            fits = passes.fits
            order, cells = sorted(bodies, key=lambda q: bool(q[3])), {}
            for kind in {bool(q[3]) for q in bodies}:
                passes.take(kind)
                cells[kind] = passes.drawn(n, stretches)

            def ask(chi, across):
                out = []
                for k, (C_, _, _, kind) in enumerate(order):
                    cell, of, reach, faces = cells[kind]
                    # (a cell's number is its place in the list: those of the other are left there, and no ray is in them)
                    own = (of[:, 2].astype(int) & 15) == k
                    cell, faces = np.where(own[:, None], cell, [0.0, 2.0, -2.0, 2.0, -2.0]), faces[faces[:, 5] == k]
                    off = C_[:3] - (C_[:3] @ en) * en
                    t_ = tg.unit(off) if np.linalg.norm(off) > 1e-6 else t
                    u_ = np.cross(en, t_)
                    passes.take(kind)
                    out.append(passes.shown(chi, np.arctan2(across @ u_, across @ t_), en, t_, u_, (cell, of, reach, faces)) if own.any() or len(faces) else (np.full(len(chi), np.inf), np.zeros((len(chi), 4))))
                way, point = (np.array(v) for v in zip(*out))
                first = np.argmin(way, axis=0), np.arange(len(chi))
                ask.point = point[first]
                return way[first]
            return ask, cells, fits
        one = (C, axes, size, cube)
        ask, cells, fits = picture([one])
        cell, of, reach = cells[bool(cube)][:3]
        if not fits or not len(cell):
            continue

        def somewhere(C_, cell, of, reach):
            """Rays from all over the picture of a body by itself."""
            k = np.lexsort((*cell[:, 1:].T, *reach.T, *of.T))[rng.integers(len(cell), size=PAIR_RAYS)]
            chi, ang = of[k, 0] + of[k, 1] * rng.uniform(cell[k, 1], cell[k, 2]), reach[k, 2] * rng.uniform(cell[k, 3], cell[k, 4])
            ang = np.where((of[k, 2].astype(int) & 32) > 0, math.pi - ang, ang)
            off = C_[:3] - (C_[:3] @ en) * en
            t_ = tg.unit(off) if np.linalg.norm(off) > 1e-6 else t
            return chi, np.cos(ang)[:, None] * t_ + np.sin(ang)[:, None] * np.cross(en, t_)
        chi, across = somewhere(C, cell, of, reach)
        met = np.flatnonzero(ask(chi, across) < RAY)
        if not len(met):
            continue
        # the other on the way of one of those rays, before it comes to this one or after.
        i = rng.choice(met)
        way = float(ask(chi[i:i + 1], across[i:i + 1])[0]) * rng.choice([rng.uniform(0.1, 0.9), 1.0 + rng.uniform(0.0, 0.5)])
        y = Way(S, el, float(chi[i]), way + 0.01).sol(np.array([way]))
        at = embed(S, y[0], y[2], en, across[i])[0]
        small = float(np.float32(min(math.exp(rng.uniform(math.log(0.04), math.log(0.4))), S.rho0 / 2)))
        l = float(tg.l_of(S, at))
        if abs(l) > S.L + small:
            continue
        kind = bool(rng.uniform() < 0.5)
        C2, axes2 = body_at(S, rng, l, tg.unit(tg.unit(at[:3]) + rng.normal(size=3) * 0.3 * small / float(S.r(abs(l)))))
        two = (C2, axes2 if kind else np.eye(4), small, kind)
        second, cells, fits = picture([two])
        if not fits or not len(cells[kind][0]):
            continue
        look = tg.unit(np.array([side * math.cos(chi[i]), math.sin(chi[i]) * (across[i] @ a), math.sin(chi[i]) * (across[i] @ b)]))
        # rays of the first, next to the one that the second is on, and of the second: what hides it may be a body that those do not come to at all
        near = rng.normal(size=(PAIR_RAYS, 2)) * 10 ** rng.uniform(-3, -0.3, (PAIR_RAYS, 1))
        chi = np.r_[chi, np.clip(chi[i] + near[:, 0], 1e-3, math.pi - 1e-3)]
        turned = math.atan2(across[i] @ u, across[i] @ t) + near[:, 1] / max(math.sin(chi[i]), 0.05)
        across = np.r_[across, np.cos(turned)[:, None] * t + np.sin(turned)[:, None] * u]
        chi, across = (np.r_[v, w] for v, w in zip((chi, across), somewhere(C2, *cells[kind][:3])))
        d = np.c_[side * np.cos(chi), np.sin(chi)[:, None] * (across @ np.array([a, b]).T)] @ cam.T
        seen = (d[:, 2] < 0) & (np.abs(d[:, :2]).max(1) < -0.999 * wide * d[:, 2])
        chi, across = chi[seen], across[seen]
        if not len(chi):
            continue

        def whole(chi, across):
            """The nearer of the two by themselves; nan where a third of a pixel off it is another image."""
            passes_ = []
            for q in (one, two):
                f = picture([q])[0]
                v, n_ = f(chi, across), np.cross(en, across)
                for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
                    turn = dy * APART / np.maximum(np.sin(chi), 1e-3)
                    w = f(np.clip(chi + dx * APART, 1e-6, math.pi - 1e-6), np.cos(turn)[:, None] * across + np.sin(turn)[:, None] * n_)
                    with np.errstate(invalid='ignore'):
                        v = np.where((v == w) | (np.abs(v - w) < 0.3), v, np.nan)
                passes_.append(v)
            return np.where(np.isnan(passes_[0]) | np.isnan(passes_[1]), np.nan, np.minimum(*passes_))
        want = whole(chi, across)
        both, _, fits = picture([one, two])
        if not fits:
            continue
        # (some kilometres on a body is not to be seen, and float32 has it there or not)
        want, got = (np.where(v > UNSEEN, np.inf, v) for v in (want, both(chi, across)))
        with np.errstate(invalid='ignore'):
            lost = np.flatnonzero(~np.isnan(want) & ((got > want * 1.001 + 0.05) | (got < want * 0.999 - 0.05)))
        # (A wall makes a cell narrower, and its rays others by float32's last digits. Next to the ray that winds for ever that is another place on the cylinder, and an image finer than a thousandth of a pixel may
        # show in the one and not in the other: so what is sooner than by themselves is wrong if it is no ray's that near, as a body's by itself is, rays_near. What is hidden stays wrong)
        def no_image(i, off=0.0, short=0.0, aside=0.0):
            way_, side_ = float(got[i]) * (1.0 - short) - 10.0 * short, aside * np.r_[np.cross(en, across[i]), 0.0]
            o = np.array([[1.0, 0.0, way_, 0.0], both.point[i] + side_], float)
            return all(again[0] for C_, E_, size_, cube_ in (one, two) for _, _, again in rays_near(S, (en, across[i], not cube_, C_, E_, size_, el, float(chi[i]) + off), o, way_ + 1.0))
        all_, lost = len(lost), np.array([i for i in lost if got[i] > want[i] or no_image(i)], int)
        passes.pairs_near = getattr(passes, 'pairs_near', 0) + all_ - len(lost)
        asked += int((~np.isnan(want) & np.isfinite(want)).sum())
        # And the rule itself: a right image it has to take, and the very same one not for a ray's a pixel off, nor by a way a hundredth and a decimetre shorter, nor half a centimetre and a pixel aside
        right = np.flatnonzero(~np.isnan(want) & (got > 1.0) & (got < RAY) & (np.abs(got - want) <= 1e-3 * got))
        if j % RULE_EACH == 0 and len(right):
            i = np.random.default_rng(j).choice(right)        # (by itself: the pairs stay what they were)
            off, pixel = math.copysign(3.0 * APART, math.pi / 2 - chi[i]), abs(both.point[i][:3] @ across[i]) * 3.0 * APART / max(math.sin(chi[i]), 1e-3)
            if no_image(i) or not (no_image(i, off=off) and no_image(i, short=0.01) and no_image(i, aside=5e-3 + pixel)):
                wrong.append(f'eye l {el:.4f}, chi {chi[i]:.10f}, an image {got[i]:.4f} m on: the rule of the rays that near {"refuses it" if no_image(i) else "takes it for another ray, way or place too"}')
        if len(lost):
            i = lost[0]
            wrong.append(f'eye l {el:.4f}, a {"cube" if cube else "ball"} {size:.3f} at l {tg.l_of(S, C):.4f} and a {"cube" if kind else "ball"} {small:.3f} at l {l:.4f}: {len(lost)} rays, chi {chi[i]:.10f}: '
                         f'the nearer by itself is met at {want[i]:.4f}, and the two together show one at {got[i]:.4f}')
    return wrong, asked


def held_places(S, rng):
    """Bodies next to the eye, each where something of how they are drawn without a search (docs/geometry.md, «Середины») begins or ends: (where, el, en, C, axes, size, is it a cube). The eye to either side of where two
    pieces of the way meet, and of the zone's edge, by parts of a millimetre and by more, with the body before that, over it and past it; the eye at a cube's face, edge and corner and at a ball, in it and out; and the body in the very
    direction that all is counted from."""
    f32 = lambda v: np.asarray(v, 'f4').astype(float)

    def sized(j):
        cube = bool(j & 1)
        return cube, float(np.float32(min([0.25, 0.15, 0.075, 0.05][j % 4], 0.9 * S.rho0 / (math.sqrt(3.0) if cube else 1.0))))

    def turned(v, el, n, a, b):
        t, u = tg.frame_of(n)
        return tg.unit(n + (a * t + b * u) / float(S.r(abs(el))))
    j = 0
    for joint in (S.Lc, S.L):
        for by in (-0.1, -2e-3, -1e-4, 1e-4, 2e-3, 0.1):
            for along in (-0.27, 0.0, 0.27):
                j += 1
                (cube, size), end = sized(j), 1.0 if j % 3 else -1.0
                el, en, ang = float(np.float32(end * (joint + by * min(S.R, 1.0)))), f32(tg.frame(rng)[0]), rng.uniform(0, 2 * math.pi)
                away = (size * (1.8 if cube else 1.1) if along == 0.0 else rng.uniform(0.02, 0.15))
                C, E = body_at(S, rng, el + end * along * max(size / 0.15, 1.0), turned(None, el, en, away * math.cos(ang), away * math.sin(ang)))
                yield f'{"zone edge" if joint == S.L else "cylinder end" if S.Lc > 0 else "middle"} {1e3 * by:+.1f} mm, body {along:+.2f} m', el, en, C, E if cube else np.eye(4), size, cube
    # the eye at the throat's very middle, where a wearer stands to look both ways: outward is to A there, as the shaders have it, and half a millimetre to either side
    for el in (0.0, 5e-4, -5e-4):
        for along in (-0.27, 0.0, 0.27):
            j += 1
            (cube, size), el, en, ang = sized(j), float(np.float32(el)), f32(tg.frame(rng)[0]), rng.uniform(0, 2 * math.pi)
            away = size * (1.8 if cube else 1.1) if along == 0.0 else rng.uniform(0.02, 0.15)
            C, E = body_at(S, rng, el + along * max(size / 0.15, 1.0), turned(None, el, en, away * math.cos(ang), away * math.sin(ang)))
            yield f'eye {1e3 * el:+.1f} mm from the middle, body {along:+.2f} m', el, en, C, E if cube else np.eye(4), size, cube
    for where in ('ball', 'face', 'edge', 'corner'):
        for by in (-1e-3, -5e-5, -2e-5, 2e-5, 5e-5, 1e-3):
            cube, size = where != 'ball', sized(2 if where == 'ball' else 1)[1]
            to = rng.uniform(-0.8, 0.8, 3)
            on = (size + by) * tg.unit(to) if where == 'ball' else np.where(np.arange(3) < {'face': 1, 'edge': 2, 'corner': 3}[where], np.sign(to) * (size + by), to * size)
            for _ in range(200):
                el, en, lot = float(np.float32(tg.eye_at(eye_places(S), rng))), f32(tg.frame(rng)[0]), int(rng.integers(1 << 30))
                if not 1e-3 < abs(el) < S.L - min(size, 0.5 * S.L):
                    continue
                eye = np.r_[float(S.r(abs(el))) * en, float(S.w(el))]

                def off(v):
                    C, E = body_at(S, np.random.default_rng(lot), el + v[0], turned(None, el, en, v[1], v[2]))
                    p = eye - C
                    q = E[:3] @ p
                    # (a ball is round by all four, and its centre is a millimetre or so off the eye's own flat space)
                    return q - (tg.unit(on) * math.sqrt(max((size + by) ** 2 - (p @ p - q @ q), 0.0)) if where == 'ball' else on)
                # (by steps of a millimetre: the body is where float32 has it, and for less than that nothing moved, and there was no such body. To those last digits is as near as it comes)
                v, close = np.zeros(3), False
                for _ in range(20):
                    close = np.abs(off(v)).max() < 2e-6
                    if close or np.abs(v).max() > 1.0:
                        break
                    v = v - np.linalg.lstsq(np.array([(off(v + d) - off(v - d)) / 2e-3 for d in 1e-3 * np.eye(3)]).T, off(v), rcond=None)[0]
                if close:
                    break
            else:
                raise ValueError(f'no eye {by} m off a {where} of a body of {size} in the throat {S.rho0} / {S.R} / {2 * S.Lc}')
            C, E = body_at(S, np.random.default_rng(lot), el + v[0], turned(None, el, en, v[1], v[2]))
            yield f'eye {1e3 * by:+.2f} mm off a {"ball" if where == "ball" else "cube's " + where}', el, en, C, E if cube else np.eye(4), size, cube
    if S.Lc > 0 and S.rho0 < 0.35:
        # (one as wide as the throat is met so soon either way round it)
        for _ in range(4):
            el, en, ang = float(np.float32(rng.uniform(-0.5, 0.5) * S.Lc)), f32(tg.frame(rng)[0]), rng.uniform(2.0, 2.9)
            C, _ = body_at(S, rng, el + rng.normal() * 0.3 * S.rho0, math.cos(ang) * en + math.sin(ang) * tg.frame_of(en)[0])
            yield 'ball that stops up the throat', el, en, C, np.eye(4), float(np.float32(1.9 * S.rho0)), False
    for side in (0.0, 1e-4, 1e-2):
        for along in (-0.3, 0.3):
            j += 1
            cube, size = sized(j)
            el, en = float(np.float32(rng.uniform(-0.8, 0.8) * S.L)), f32(tg.frame(rng)[0])
            C, E = body_at(S, rng, el + along * max(size / 0.15, 1.0), turned(None, el, en, side, 0.0))
            yield f'body {1e3 * side:.1f} mm off the eye\'s direction, {along:+.1f} m', el, en, C, E if cube else np.eye(4), size, cube


def comes_out(way, point, out, x, X, free):
    """Whether a way out of a body shown there is right of a ray that is at X so many metres on, x, and so far out of it, free, and comes out of it at out. By the place: how many metres on that is only orders bodies in depth. To what held_checks has it, and there a tenth of a millimetre is for how far round a ray has gone:
    that is by a table. But at the eye itself none of it, or an eye under the surface is over it. And of a piece that the way goes over into some micrometres past the eye that place has half floats' last digit, 2^-12 of a part of a decimetre: an
    eye taken for one over the surface comes out at once, and that is none of it."""
    if not math.isfinite(way):
        return False
    n = int(np.argmin(np.linalg.norm(X - point, axis=1)))
    got, off, goes, to = x[n], abs(float(free[n])), tg.unit(X[min(n + 1, len(X) - 1)] - X[max(n - 1, 0)]), point - X[n]
    return float(np.linalg.norm(to - to @ goes * goes)) < GRAZE + 1.5 * APART * got and (abs(got - out) < 1e-4 or off < 1e-5 + min(GRAZE, 1e-3 * got) + 1.5 * APART * got or got > 0.5 * out and off < 2.5e-5)


def joint_checks(S, passes, rng):
    """From an eye in a body that lies over where two pieces of the way meet, rays that come out of it right there, and a millionth of a radian and more to both sides: each of the two pieces leaves what is past its end, or had left the body before it
    begins, to the other, and a ray that both leave is a hole. (Of rays all ways one in thousands comes out so near.)"""
    wrong, cases = [], Cases('ways out where two pieces meet', 0)
    for joint in (S.Lc, S.L):
        if joint <= 0.0:
            continue
        for k in range(8):
            cube, size = bool(k & 1), float(np.float32(min((0.25, 0.15, 0.05)[k % 3], 0.5 * S.rho0)))
            side, en = (1.0 if k & 2 else -1.0), np.asarray(tg.frame(rng)[0], 'f4').astype(float)
            for _ in range(200):
                el = float(np.float32(side * max(joint + rng.uniform(-0.5, 0.5) * size, 2e-3)))
                C, E = body_at(S, rng, el + rng.uniform(-0.5, 0.5) * size, tg.unit(en + 0.5 * size * rng.uniform(-1, 1, 3) / float(S.r(abs(el)))))
                E, eye = E if cube else np.eye(4), np.r_[float(S.r(abs(el))) * en, float(S.w(el))]
                if outside(not cube, eye, C, E, size) < -2e-5:
                    break
            off = C[:3] - (C[:3] @ en) * en
            t = tg.unit(off - off @ tg.unit(en) * tg.unit(en))
            u, x = np.cross(en, t), np.r_[np.linspace(0, 2e-4, 101), np.linspace(2e-4, 6 * size, 6001)[1:]]

            def out_of(c, a):
                y = Way(S, el, float(c), 6 * size + 0.1).sol(x)
                X = embed(S, y[0], y[2], en, math.cos(a) * t + math.sin(a) * u)
                free = outside(not cube, X, C, E, size)
                n = int(np.argmax(free > 0)) if (free > 0).any() else None
                return (X, free), (math.inf, math.inf) if n is None else (float(x[n]), side * float(y[0][n]) - joint)
            passes.eye = k & 4 and 1
            for a in rng.uniform(-math.pi, math.pi, 6):
                rays = []
                grid = rng.uniform(0.0, 0.1) + np.linspace(0.05, math.pi - 0.15, 14)
                past = [out_of(c, a)[1][1] for c in grid]
                for n in np.flatnonzero(np.isfinite(past[:-1]) & np.isfinite(past[1:]) & (np.sign(past[:-1]) != np.sign(past[1:])))[:1]:
                    lo, hi = grid[n], grid[n + 1]
                    for _ in range(22):
                        mid = 0.5 * (lo + hi)
                        lo, hi = (mid, hi) if np.sign(out_of(mid, a)[1][1]) == np.sign(past[n]) else (lo, mid)
                    # (a body's edge may be there, and then it is that and no joint)
                    if abs(out_of(lo, a)[1][1]) < 1e-3 and abs(out_of(hi, a)[1][1]) < 1e-3:
                        rays += [(0.5 * (lo + hi) + by, a) for by in (0.0, 1e-6, -1e-6, 1e-5, -1e-5, 1e-4, -1e-4, 5e-4, -5e-4)]
                if not rays:
                    continue
                some, across = np.array(rays), math.cos(a) * t + math.sin(a) * u
                to = np.r_[side * math.cos(some[0, 0]), [math.sin(some[0, 0]) * (across @ v) for v in tg.frame_of(en)]]
                n, stretches = passes.work_out(S, el, en, C, E, size, cube, np.array([*tg.frame_of(to), -to]), 2.0)
                if not passes.fits:
                    continue
                for (c, a), g, point in zip(some, *passes.shown(*some.T, en, t, u, passes.drawn(n, stretches))):
                    cases.one()
                    (X, free), (out, past) = out_of(c, a)
                    if not comes_out(g, point, out, x, X, free):
                        wrong.append(f'the joint at {joint:.3f}: eye l {el:.4f} {"cube" if cube else "ball"} {size:.3f}: comes out at {g:.5f} m, should at {out:.5f}, {1e6 * past:.1f} um past it, chi {c:.9f} round {a:.7f}')
    cases.wanted = 200 * ((S.Lc > 0) + 1)
    return wrong + (cases.few() if S.rho0 >= WITH_ROOM else [])


def out_checks(S, passes, rng, only=''):
    """From an eye some hundredths of a millimetre under a body's surface, rays all ways: each comes out where it has to, and none at the eye, as one does that the pixel has on the surface's other side. Of a thousand of them that
    are lost held_checks asks a few. Where a straight line from the eye comes out is where the ray does but for how the space bends it, and one that is farther off it than that may be is asked of the exact way."""
    wrong, cases = [], Cases('eyes just under a surface' + only, 0)
    for k, (where, el, en, C, E, size, cube) in enumerate(held_places(S, rng)):
        if not where.startswith('eye -0.0') or only not in where:
            continue
        # (nor one that is out of it by the fourth: where the throat has an edge a cube's two planes across the space do not take in all of it)
        if outside(not cube, np.r_[float(S.r(abs(el))) * en, float(S.w(el))], C, E, size) > -5e-6:
            continue
        cases.wanted += 2
        passes.eye = k & 1
        side, eye = math.copysign(1.0, el), np.r_[float(S.r(abs(el))) * en, float(S.w(el))]
        off = C[:3] - (C[:3] @ en) * en
        off -= off @ tg.unit(en) * tg.unit(en)
        t = tg.unit(off)
        u, out_ = np.cross(en, t), np.r_[float(S.dr(el)) * en, float(S.dw(el))] * side
        d = rng.normal(size=(OUT_RAYS, 3))
        d /= np.linalg.norm(d, axis=1)[:, None]
        chi, ang = np.clip(np.arccos(np.clip(d[:, 0], -1, 1)), 2e-3, math.pi - 2e-3), np.arctan2(d[:, 2], d[:, 1])
        for look in (1, -1):
            to = np.array([look * side, 0.0, 0.0])
            n, stretches = passes.work_out(S, el, en, C, E, size, cube, np.array([*tg.frame_of(to), -to]), 8.0)
            seen = np.cos(chi) * look > 0.13
            if not passes.fits:
                cases.wanted -= S.rho0 < WITH_ROOM
                continue
            # (that way look 0.44 of them)
            assert seen.sum() > 0.35 * OUT_RAYS
            cases.one()
            c, a = chi[seen], ang[seen]
            got, point = passes.shown(c, a, en, t, u, passes.drawn(n, stretches))
            goes = np.cos(c)[:, None] * out_ + np.sin(c)[:, None] * (np.cos(a)[:, None] * np.r_[t, 0.0] + np.sin(a)[:, None] * np.r_[u, 0.0])
            if cube:
                at, by = E @ (eye - C), goes @ E.T
                comes = np.min(np.where(np.abs(by) > 1e-9, (np.sign(by) * size - at) / by, math.inf), 1)
            else:
                b = goes @ (eye - C)
                comes = np.sqrt(np.maximum(b * b - ((eye - C) @ (eye - C) - size ** 2), 0.0)) - b
            for q in np.flatnonzero(~(np.abs(got - comes) < 2e-4 + 0.05 * comes)):
                sol, x = Way(S, el, float(c[q]), 12 * size + 0.1), np.r_[np.linspace(0, 2e-4, 401), np.linspace(2e-4, 12 * size, 36001)[1:]]
                y = sol.sol(x)
                X = embed(S, y[0], y[2], en, math.cos(a[q]) * t + math.sin(a[q]) * u)
                free = outside(not cube, X, C, E, size)
                # (round a throat as wide as the body it may be in it for long)
                out = float(x[np.argmax(free > 0)]) if (free > 0).any() else math.inf
                if not comes_out(got[q], point[q], out, x, X, free):
                    wrong.append(f'{where}: eye l {el:.4f} {"cube" if cube else "ball"} {size:.3f}: comes out at {got[q]:.5f} m, should at {out:.5f}, chi {c[q]:.9g} round {a[q]:.7f}')
    return wrong + cases.few()


def in_checks(S, passes, rng, only=''):
    """From every eye of held_places that is out of the body, rays all over the picture of it: where each comes in, or that it goes by. Where a straight line from the eye does so is where the ray does but for how the space bends it;
    of those that are farther off that than it may be so many are asked of the exact way, IN_ASKED. (held_checks asks as few of each eye in all: one ray in tens of thousands that was shown by the wrong side it found by chance)"""
    wrong, cases = [], Cases('eyes by a body' + only, 0)
    for k, (where, el, en, C, E, size, cube) in enumerate(held_places(S, rng)):
        eye = np.r_[float(S.r(abs(el))) * en, float(S.w(el))]
        if only not in where or outside(not cube, eye, C, E, size) < 5e-6:
            continue
        cases.wanted += 1
        passes.eye = k & 1
        side = math.copysign(1.0, el)
        off = C[:3] - (C[:3] @ en) * en
        off -= off @ tg.unit(en) * tg.unit(en)
        t = tg.unit(off) if np.linalg.norm(off) > 1e-6 else tg.unit(np.cross(en, (0.0, 0.0, 1.0) if abs(en[2]) < 0.9 else (1.0, 0.0, 0.0)))
        u, out_ = np.cross(en, t), np.r_[float(S.dr(el)) * en, float(S.dw(el))] * side
        # at places all over the body, and some past it: from a hair off it that is half of all ways there are
        at = C + (rng.uniform(-1.15, 1.15, (IN_RAYS, 3)) * size) @ np.asarray(E)[:3] if cube else C + 1.1 * size * rng.uniform(size=(IN_RAYS, 1)) ** (1 / 3) * (lambda v: v / np.linalg.norm(v, axis=1)[:, None])(rng.normal(size=(IN_RAYS, 4)))
        d = at - eye
        d = np.c_[d @ out_, d[:, :3] @ t, d[:, :3] @ u]
        d /= np.linalg.norm(d, axis=1)[:, None]
        chi, ang = np.clip(np.arccos(np.clip(d[:, 0], -1, 1)), 2e-3, math.pi - 2e-3), np.arctan2(d[:, 2], d[:, 1])
        to = tg.unit(np.array([side, 1, 1]) * np.r_[d.mean(0)[0], d.mean(0)[1] * np.array([v @ t for v in tg.frame_of(en)]) + d.mean(0)[2] * np.array([v @ u for v in tg.frame_of(en)])])
        cam = np.array([*tg.frame_of(to), -to])
        n, stretches = passes.work_out(S, el, en, C, E, size, cube, cam, 8.0)
        if not passes.fits:
            cases.wanted -= S.rho0 < WITH_ROOM
            continue
        v = np.c_[side * np.cos(chi), np.sin(chi)[:, None] * (np.c_[np.cos(ang), np.sin(ang)] @ (np.array([t, u]) @ np.array(tg.frame_of(en)).T))] @ cam.T
        seen = (v[:, 2] < 0) & (np.abs(v[:, :2]).max(1) < -7.9 * v[:, 2])
        chi, ang = chi[seen], ang[seen]
        cases.one()
        got, point = passes.shown(chi, ang, en, t, u, passes.drawn(n, stretches))
        goes = np.cos(chi)[:, None] * out_ + np.sin(chi)[:, None] * (np.cos(ang)[:, None] * np.r_[t, 0.0] + np.sin(ang)[:, None] * np.r_[u, 0.0])
        if cube:
            p, by = E[:3] @ (eye - C), goes @ np.asarray(E)[:3].T
            by = np.where(np.abs(by) < 1e-12, 1e-12, by)
            first, last = np.max(np.minimum((size - p) / by, (-size - p) / by), 1), np.min(np.maximum((size - p) / by, (-size - p) / by), 1)
        else:
            b, c = goes @ (eye - C), (eye - C) @ (eye - C) - size ** 2
            root = np.sqrt(np.maximum(b * b - c, 0.0))
            first, last = np.where(b * b > c, -b - root, 1.0), np.where(b * b > c, -b + root, 0.0)
        comes = np.where((first < last) & (last > 0), np.maximum(first, 0.0), math.inf)
        ask = np.flatnonzero(~((got == comes) | (np.abs(np.minimum(got, 1e9) - np.minimum(comes, 1e9)) < 2e-4 + 0.02 * np.minimum(comes, 1.0))))
        for q in rng.permutation(ask)[:IN_ASKED]:
            why = held_against(S, el, float(chi[q]), en, math.cos(ang[q]) * t + math.sin(ang[q]) * u, not cube, C, E, size, got[q], point[q])
            if why:
                wrong.append(f'{where}: eye l {el:.4f} {"cube" if cube else "ball"} {size:.3f} at l {tg.l_of(S, C):.4f}: {why}, chi {chi[q]:.9f} round {ang[q]:.7f}')
    return wrong + cases.few()


def picture_checks(S, passes, rng):
    """The picture itself of a body right in the eye's direction, a tenth of a millimetre off it: which way it is from there float32 knows to a hundredth of a radian, and all its cells are laid out by that. Rays all over it, and as many next to
    where two cells meet round; each asked of every cell and place, none chosen for it. Every one that goes into the body shows it."""
    wrong, cases = [], Cases('pictures of a body right ahead', 0)
    for k, (where, el, en, C, E, size, cube) in enumerate(held_places(S, rng)):
        if "off the eye's direction" not in where:
            continue
        cases.wanted += 1
        passes.eye = k & 1
        side, eye = math.copysign(1.0, el), np.r_[float(S.r(abs(el))) * en, float(S.w(el))]
        off = C[:3] - (C[:3] @ en) * en
        off -= off @ tg.unit(en) * tg.unit(en)
        t, out_ = tg.unit(off), np.r_[float(S.dr(el)) * en, float(S.dw(el))] * side
        u, to = np.cross(en, t), np.array([(C - eye) @ out_, (C - eye)[:3] @ t, (C - eye)[:3] @ np.cross(en, t)])
        look = tg.unit(np.r_[to[0] * side, [to[1] * (v @ t) + to[2] * (v @ u) for v in tg.frame_of(en)]])
        n, stretches = passes.work_out(S, el, en, C, E, size, cube, np.array([*tg.frame_of(look), -look]), 8.0)
        if not passes.fits:
            cases.wanted -= S.rho0 < WITH_ROOM
            continue
        cases.one()
        cells = passes.drawn(n, stretches)
        d = C - eye + rng.uniform(-1, 1, (PICTURE_RAYS, 4)) @ np.asarray(E) * size * (1.0 if cube else 0.6)
        d = np.c_[d @ out_, d[:, :3] @ t, d[:, :3] @ u]
        chi, ang = np.arccos(d[:, 0] / np.linalg.norm(d, axis=1)), np.arctan2(d[:, 2], d[:, 1])
        ends = np.concatenate([np.where((cells[1][:, 2].astype(int) & 32) > 0, math.pi - cells[2][:, 2] * v, cells[2][:, 2] * v) for v in cells[0][:, 3:5].T])
        if len(ends):
            ang[::2] = rng.choice(np.unique(ends), size=len(ang[::2])) + rng.normal(size=len(ang[::2])) * 3e-3
        chi = np.clip(chi, 2e-3, math.pi - 2e-3)
        passes.whole = True
        try:
            way, point = passes.shown(chi, ang, en, t, u, cells)
        finally:
            passes.whole = False
        for q in rng.permutation(np.flatnonzero(~np.isfinite(way)))[:2 * IN_ASKED]:
            why = held_against(S, el, float(chi[q]), en, math.cos(ang[q]) * t + math.sin(ang[q]) * u, not cube, C, E, size, math.inf, point[q])
            if why:
                wrong.append(f'the picture, {where}: eye l {el:.4f} {"cube" if cube else "ball"} {size:.3f}: {why}, chi {chi[q]:.9f} round {ang[q]:.7f}')
                break
    return wrong + cases.few()


def held_against(S, el, chi, en, across, ball, C, E, size, way, point):
    """What is wrong with a ray that shows a body by the eye there, or shows none (way: inf), by what every other ray here is held against."""
    sol, s, *_, X = way_of(S, el, chi, en, across)
    g, body, o = outside(ball, X, C, E, size), (en, across, ball, C, E, size, el, chi), np.zeros((4, 4))
    if math.isfinite(way):
        o[0], o[1] = (1, 0, way, 0), point
    y = sol.sol(s)
    apart = aside(S, el, chi, en, across, s, y, X)
    loose = np.minimum(apart, 0.3 * size)
    place = None
    if math.isfinite(way):
        # (a face by the eye is drawn flat between corners that may be a hand's breadth apart along the way, and the space is round: half way it is off it by that squared over 8 of its radius, as a chord is. Nothing of that is to be seen: what is
        # across the picture is held to what it was. The picture's own ray is there, and the light goes by how far along the throat that is)
        on = np.r_[float(S.r(abs(tg.l_of(S, point)))) * tg.unit(point[:3]), float(S.w(tg.l_of(S, point)))]
        place = on if np.linalg.norm(on - point) < CHORD else None
    why = judge(S, sol, s, g, body, o, loose, place)[0]
    return why if why and all(again[0] for *_, again in rays_near(S, body, o, RAY)) and not finer(S, s, g, apart, loose, body, o) else ''


def held_checks(S, passes, rng, only=''):
    """Bodies next to the eye (held_places) against the exact ways of rays all over them, and along the borders of the places that they are drawn by. What is wrong, a line each; how many rays were asked; and how many of them
    such a place showed. only: the bodies with that in their name."""
    wrong, asked, before = [], 0, 0
    cases, of = Cases('bodies by the eye' + only, 0), 0
    for k, (where, el, en, C, E, size, cube) in enumerate(held_places(S, rng)):
        if only not in where:
            continue
        of += 1
        # (nor an eye that float32 has on either side of the body's surface)
        if abs(float(outside(not cube, np.r_[float(S.r(abs(el))) * en, float(S.w(el))], C, E, size))) < 5e-6:
            continue
        passes.eye = k & 1
        side, eye, N = math.copysign(1.0, el), np.r_[float(S.r(abs(el))) * en, float(S.w(el))], tg.normal4(S, np.r_[float(S.r(abs(el))) * en, float(S.w(el))])
        # (twice: float32's en is not quite one long, and a tenth of a millimetre off it that is some thousandths of a right angle)
        off = C[:3] - (C[:3] @ en) * en
        off -= off @ tg.unit(en) * tg.unit(en)
        t = tg.unit(off) if np.linalg.norm(off) > 1e-6 else tg.unit(np.cross(en, (0.0, 0.0, 1.0) if abs(en[2]) < 0.9 else (1.0, 0.0, 0.0)))
        u, out_ = np.cross(en, t), np.r_[float(S.dr(el)) * en, float(S.dw(el))] * side
        to = C - eye
        to = np.array([to @ out_, to[:3] @ t, to[:3] @ u])
        far = float(np.linalg.norm(to))
        # rays all over it, and to its sides
        d = tg.unit(rng.normal(size=(HELD_RAYS, 3))) if far < size else to / far + rng.normal(size=(HELD_RAYS, 3)) * 0.8 * min(size * (1.7 if cube else 1.0) / far, 2.0)
        look = tg.unit(tg.unit(to) + 0.5 * rng.normal(size=3))
        FR = np.array([[1, 0, 0], *(np.r_[0.0, v @ t, v @ u] for v in tg.frame_of(en))])
        look = FR @ look * [side, 1, 1]
        cam = np.array([*tg.frame_of(look), -look])
        n, stretches = passes.work_out(S, el, en, C, E, size, cube, cam, 8.0)
        if not passes.fits:
            of -= S.rho0 < WITH_ROOM
            continue
        cells = passes.drawn(n, stretches)
        faces = cells[3]
        d = d / np.linalg.norm(d, axis=1)[:, None]
        chi, ang = np.arccos(np.clip(d[:, 0], -1, 1)), np.arctan2(d[:, 2], d[:, 1])
        if len(faces):
            # and next to where one place ends and the next begins
            f1 = tg.unit(np.cross(en, (0.0, 0.0, 1.0) if abs(en[2]) < 0.9 else (1.0, 0.0, 0.0)))
            # (in an order that is not the GPU's, or each run asks others)
            order, pixel = np.lexsort(faces[:, 1:5].T), 3 * APART
            thin = order[(faces[order, 2] - faces[order, 1]) < pixel]
            m = faces[np.r_[order[rng.integers(len(order), size=HELD_RAYS // 2)], (thin if len(thin) else order)[rng.integers(len(thin) or len(order), size=HELD_RAYS - HELD_RAYS // 2)]]]
            x, y = rng.uniform(size=(2, HELD_RAYS))
            edge = rng.uniform(size=HELD_RAYS) < 0.5
            c = np.where(edge, np.where(x < 0.5, m[:, 1], m[:, 2]) + rng.normal(size=HELD_RAYS) * 0.5 * pixel, m[:, 1] + x * (m[:, 2] - m[:, 1]))
            c = np.clip(c, 2e-3, math.pi - 2e-3)
            a = np.where(edge, m[:, 3] + y * (m[:, 4] - m[:, 3]), np.where(y < 0.5, m[:, 3], m[:, 4])) * 2 * math.pi / LAYOUT['WALL_ROUND'] + ~edge * rng.normal(size=HELD_RAYS) * 0.5 * pixel / np.sin(c)
            v = np.cos(a)[:, None] * f1 + np.sin(a)[:, None] * np.cross(en, f1)
            chi, ang = np.r_[chi, c], np.r_[ang, np.arctan2(v @ u, v @ t)]
        chi = np.clip(chi, 2e-3, math.pi - 2e-3)
        v = np.c_[side * np.cos(chi), np.sin(chi)[:, None] * (np.c_[np.cos(ang), np.sin(ang)] @ (np.array([t, u]) @ np.array(tg.frame_of(en)).T))] @ cam.T
        seen = (v[:, 2] < 0) & (np.abs(v[:, :2]).max(1) < -7.9 * v[:, 2])
        chi, ang = chi[seen], ang[seen]
        faced = passes.by_faces
        way, point = passes.shown(chi, ang, en, t, u, cells)
        asked, before = asked + len(chi), before + passes.by_faces - faced
        if len(chi):
            cases.one()
        most, lost = far + 3 * size + 0.1, []
        for q in range(len(chi)):
            sol = Way(S, el, float(chi[q]), most)
            x = np.linspace(0.0, float(sol.t[-1]), int(float(sol.t[-1]) / 1e-3) + 2)
            y, across = sol.sol(x), math.cos(ang[q]) * t + math.sin(ang[q]) * u
            g = outside(not cube, embed(S, y[0], y[2], en, across), C, E, size)
            free, half = (-g if g[0] < 0 else g), GRAZE + 1.5 * APART * x
            deep = np.flatnonzero(free < -half)
            comes, got = x[deep[0]] if len(deep) else math.inf, way[q] if way[q] < x[-1] - 0.01 else math.inf
            on = math.isfinite(got) and np.min((np.abs(g) - half)[np.abs(x - got) < 3e-3 + 1e-3 * got], initial=math.inf) <= 0
            if (comes >= x[-1] - 0.02 if not math.isfinite(got) else on and comes > got - 4e-3 - 1e-3 * got):
                continue
            why = held_against(S, el, float(chi[q]), en, across, not cube, C, E, size, way[q], point[q])
            if why:
                lost.append(f'{why}, chi {chi[q]:.9f} round {ang[q]:.7f}')
        if lost:
            wrong.append(f'{where}: eye l {el:.4f} {"cube" if cube else "ball"} {size:.3f} at l {tg.l_of(S, C):.4f}: {len(lost)} rays of {len(chi)} {lost[0]}')
    # (but one in twenty: an eye that is by chance on a surface, as far as float32 knows)
    cases.wanted = math.ceil(0.95 * of)
    return wrong + cases.few(), asked, before


def seeded_case(S, passes, i, k, seed=0):
    """What is wrong with the ray of shape_checks' case k of the throat i by that seed: where it is met, and as what colour."""
    rng = np.random.default_rng([i, seed])
    for _ in range(k):
        case(S, rng)
    row, sol, s, g, body = case(S, rng)
    passes.eye = k & 1
    o, *_ = passes.ask(S, row, rng)
    en, t, ball, C, E, size, el, alpha = body
    y = sol.sol(s)
    why = judge(S, sol, s, g, body, o, np.minimum(aside(S, el, alpha, en, t, s, y, embed(S, y[0], y[2], en, t)), 0.3 * size))[0]
    if not why and o[0, 0] > 0.5:
        want, got, mixed = colours(S, el, alpha, en, t, ball, C, E, size, o)
        if np.abs(want - got).max() > COLOUR + mixed * MIXED * want.max():
            why = f'its colour {np.round(got, 4)}, not {np.round(want, 4)}'
    return [why] if why else []


# A ball as wide as the throat, and a ray that only just touches it, two fifths of the way round: farther on than the ball's centre is from the eye straight across. (el, en, C, its radius; the ray: off the outward direction, and round it)
ACROSS = (2.1620006561279297, (-0.6368424245328543, 0.3761142462144251, -0.6730303114345375), (0.044832371175289154, 0.03138815239071846, 0.005462820641696453, 2.28122878074646), 0.054999999701976776, 1.011043168845845, 5.484001521797845)


def across_check(S, passes, rng):
    """What is wrong with that ray."""
    el, en, C, size, chi, ang = (np.array(v) if isinstance(v, tuple) else v for v in ACROSS)
    t = tg.unit(C[:3] - (C[:3] @ en) * en)
    u = np.cross(en, t)
    across = math.cos(ang) * t + math.sin(ang) * u
    look = np.r_[math.copysign(1.0, el) * math.cos(chi), math.sin(chi) * (np.array(tg.frame_of(en)) @ across)]
    n, stretches = passes.work_out(S, el, en, C, np.eye(4), size, False, np.array([*tg.frame_of(look), -look]), 8.0)
    got = passes.shown(np.array([chi]), np.array([ang]), en, t, u, passes.drawn(n, stretches))[0][0]
    want = first_turns(S, el, en, np.array([chi]), across[None], C, np.eye(4), size, False)[0]
    return [] if abs(got - want) < 1e-3 else [f'a ray that touches a ball as wide as the throat is met at {got:.4f}, exactly {want:.4f}']


def within_checks(S, passes, rng, bodies):
    """A small ball before an eye that is in a larger one, and so before where its rays come out of that: what hides it, a line each."""
    wrong, cases = [], Cases('balls before an eye in another', bodies)
    for j in cases:
        passes.eye = j & 1
        # (on a fillet: there its way is in parts, and the first may end before the small one)
        el = float(np.float32((S.Lc + rng.uniform(0.02, 0.98) * (S.L - S.Lc)) * rng.choice([-1, 1])))
        en, size = np.asarray(tg.frame(rng)[0], 'f4').astype(float), float(np.float32(min(0.13, 0.5 * S.rho0)))
        a, b = tg.frame_of(en)
        C, _ = body_at(S, rng, el + 0.3 * rng.uniform(-1, 1) * size, tg.unit(en + 0.3 * size * rng.uniform(-1, 1) * a / float(S.r(abs(el)))))
        chi, ang = rng.uniform(0.2, math.pi - 0.2), rng.uniform(0, 2 * math.pi)
        across = math.cos(ang) * a + math.sin(ang) * b
        y = Way(S, el, chi, size).sol(np.array([0.8 * size]))
        small, l = float(np.float32(0.1 * size)), float(y[0][0])
        C2, _ = body_at(S, rng, l, tg.unit(math.cos(y[2][0]) * en + math.sin(y[2][0]) * across))
        look = np.r_[math.copysign(1.0, el) * math.cos(chi), math.sin(chi) * np.array([math.cos(ang), math.sin(ang)])]
        n, stretches = passes.work_out(S, el, en, C, np.eye(4), size, False, np.array([*tg.frame_of(look), -look]), 1.5, also=[(C2, np.eye(4), small, False)])
        cell, of, reach, faces = passes.drawn(n, stretches)
        got = math.inf
        for k, c in enumerate((C, C2)):
            off = c[:3] - (c[:3] @ en) * en
            t = tg.unit(off)
            own = (of[:, 2].astype(int) & 15) == k
            it = np.where(own[:, None], cell, [0.0, 2.0, -2.0, 2.0, -2.0]), of, reach, faces[faces[:, 5] == k]
            got = min(got, float(passes.shown(np.array([chi]), np.array([math.atan2(across @ np.cross(en, t), across @ t)]), en, t, np.cross(en, t), it)[0][0]))
        cases.one()
        if got > 0.8 * size:
            wrong.append(f'eye l {el:.4f} in a ball of {size:.3f}: a ball of {small:.3f} before its eyes, {0.8 * size:.4f} on, is not shown, but what is {got:.4f} on')
    return wrong + cases.few()


def far_checks(S, passes, rng, bodies):
    """Balls some hundred metres from the throat right on the way of a ray that goes round it first: there the rays of one stretch go by tens of metres to either side, and the one shows the ball where it comes into it. A line each."""
    wrong, cases = [], Cases('far balls', bodies)
    for j in cases:
        passes.eye = j & 1
        el = float(np.float32(rng.choice([-1, 1]) * (S.Lc + rng.uniform(0.0, 0.9) ** 3 * (S.L - S.Lc))))
        en, t = tg.frame(rng)
        en, size, far = np.asarray(en, 'f4').astype(float), float(np.float32(min(0.2, 0.5 * S.rho0))), S.L + math.exp(rng.uniform(math.log(200), math.log(800)))
        # (off the ray that winds for ever by half a hundredth to a thirtieth, on the side of it that turns back)
        out = math.pi - math.asin(min(S.rho0 / float(S.r(abs(el))), 1.0)) - math.exp(rng.uniform(math.log(5e-3), math.log(3e-2)))
        D = np.asarray(np.r_[math.copysign(1.0, el) * math.cos(out), math.sin(out) * t], 'f4').astype(float)
        chi, t = math.atan2(np.linalg.norm(D[1:]), math.copysign(1.0, el) * D[0]), tg.unit(D[1:] - (D[1:] @ en) * en)
        sol, s, l, phi, X = way_of(S, el, chi, en, t, length=2.0 * far)
        k = int(np.argmax(np.abs(l) >= far))
        if abs(l[k]) < far:
            continue
        n = math.cos(phi[k]) * en + math.sin(phi[k]) * t
        C, E = body_at(S, rng, float(l[k]), tg.unit(n + 0.3 * size * rng.uniform(-1, 1, 3) / float(S.r(abs(float(l[k]))))))
        o, *_ = passes.ask(S, np.r_[el, en, D, C, E[0], E[1], size, 0.0, 0.0, 0.0], rng)
        # (float32 has the ray's angle to some last digits, 2e-6, a four hundredth of a pixel: that far off it goes by the ball's middle by as much as a third of the ball)
        on, enters = np.linspace(s[k] - 2.0 * size, s[k] + size, 3001), []
        for off in np.linspace(-2e-6, 2e-6, 9):
            y = Way(S, el, chi + off, float(on[-1]) + 1.0).sol(on)
            into = np.flatnonzero(outside(True, embed(S, y[0], y[2], en, t), C, E, size) < 0)
            enters.append(on[into[0]] if len(into) else math.inf)
        if not math.isfinite(enters[4]):
            continue
        cases.one()
        met = o[0, 2] if o[0, 0] > 0.5 else math.inf
        # (and a twentieth of the ball along the way is what its parabola may be off: zone_passes, kappa; with float32's last digits of the way)
        near = 0.05 * size + 1e-5 * float(on[0])
        if not min(enters) - near < met <= max(enters) + near:
            wrong.append(f'eye l {el:.4f} chi {chi:.7f}, a ball of {size:.3f} at l {l[k]:.1f}, turned {phi[k]:.2f}: met at {met:.4f}, should be {enters[4]:.4f}')
    return wrong + cases.few()


def touch_checks(S, passes, rng, bodies):
    """Small balls in the zone where an eye that is out of it, near or far, has rays turn back: from the first that comes so far on how far they turn by there goes as a root, and no three of them say where between them. A line each."""
    wrong, f32, cases = [], lambda v: np.asarray(v, 'f4').astype(float), Cases('balls where rays turn back', bodies)
    for j in cases:
        passes.eye = j & 1
        el, (en, t) = float(np.float32(rng.choice([-1, 1]) * (S.L + math.exp(rng.uniform(math.log(0.3), math.log(80.0)))))), tg.frame(rng)
        en, r0, size = f32(en), float(S.r(abs(el))), float(np.float32(min(rng.uniform(0.03, 0.12), 0.5 * S.rho0)))
        t, mid, far = tg.unit(t - (t @ en) * en), math.pi - math.asin((S.rho0 + (S.Rout - S.rho0) * rng.uniform(0.1, 1.0)) / r0), abs(el) - S.L + 2 * S.Rout + 6
        sol = Way(S, el, mid, far)
        y = sol.sol(np.linspace(0.0, min(far, float(sol.t[-1])), 8001))
        k = int(np.argmin(np.abs(y[0])))
        way, (C, E) = float(np.linspace(0.0, min(far, float(sol.t[-1])), 8001)[k]), body_at(S, rng, float(y[0][k]), math.cos(y[2][k]) * en + math.sin(y[2][k]) * t)
        off = C[:3] - (C[:3] @ en) * en
        t0 = tg.unit(off)
        u0, side = np.cross(en, t0), float(np.linalg.norm(off))
        chi, ang = mid + rng.uniform(-1.1, 1.1, 24) * size / r0, rng.normal(size=24) * 0.5 * size / max(side, size)
        look = np.r_[math.copysign(1.0, el) * math.cos(mid), math.sin(mid) * (np.array(tg.frame_of(en)) @ t0)]
        n, stretches = passes.work_out(S, el, en, C, E, size, False, np.array([*tg.frame_of(look), -look]), 1.0)
        got, x = passes.shown(chi, ang, en, t0, u0, passes.drawn(n, stretches))[0], np.linspace(max(way - 1.5, 0.0), way + 1.5, 3001)
        met = 0
        for q in range(len(chi)):
            ray = Way(S, el, float(chi[q]), way + 1.5)
            y = ray.sol(np.minimum(x, float(ray.t[-1])))
            g = outside(True, embed(S, y[0], y[2], en, math.cos(ang[q]) * t0 + math.sin(ang[q]) * u0), C, E, size)
            # (deeper than half a pixel)
            deep = np.flatnonzero(g < -1.5 * APART * way - 1e-4)
            met += len(deep) > 0
            if len(deep) and not got[q] < x[deep[0]] + 0.02:
                wrong.append(f'eye l {el:.4f} chi {chi[q]:.6f}, a ball of {size:.3f} at l {float(tg.l_of(S, C)):.3f}: a ray {-g.min():.4f} m deep in it meets it at {got[q]:.3f}, should at {x[deep[0]]:.3f}')
                break
        # (a few rays at least that go into it)
        if met >= 3:
            cases.one()
    return wrong + cases.few()


def corner_checks(S, passes, rng, bodies):
    """Cubes wider than half the throat's radius with a corner turned round it. There the throat bends away from the cube by more than half its side, and so the cube has no such corner: what a ray shows of it is not there. A line each."""
    wrong, f32, cases = [], lambda v: np.asarray(v, 'f4').astype(float), Cases('corners a cube has not', bodies)
    for j in cases:
        passes.eye = j & 1
        half, el, en = float(np.float32(rng.uniform(0.505, 0.57) * S.rho0)), float(np.float32(rng.uniform(-0.4, 0.4) * S.Lc)), f32(tg.frame(rng)[0])
        t, round_, along = tg.frame_of(en)[0], rng.choice([-1, 1]) * rng.uniform(0.0, 1.0), rng.choice([-1, 1]) * rng.uniform(0.6, 1.9) * half
        n, about = math.cos(round_) * en + math.sin(round_) * t, math.cos(round_) * t - math.sin(round_) * en
        C, d = f32(np.r_[S.rho0 * n, float(S.w(el + along))]), tg.unit(np.ones(3))
        b = tg.unit(np.cross(d, rng.normal(size=3)))
        E = np.array([*f32(np.array([d, b, np.cross(d, b)]).T @ np.array([np.r_[about, 0.0], np.r_[np.cross(n, about), 0.0], [0.0, 0.0, 0.0, 1.0]])), tg.normal4(S, C)])
        if outside(False, np.r_[S.rho0 * en, float(S.w(el))], C, E, half) < 0.01:
            continue
        # by the unrolled cylinder: rays to that corner and next to it
        sides, z = rng.choice([-1, 1], 200), along + 0.06 * S.rho0 * rng.normal(size=200)
        turn = round_ + sides * np.arcsin(np.minimum(math.sqrt(3.0) * half / S.rho0 * rng.uniform(0.8, 1.0, 200), 0.999))
        chi, ang = np.arctan2(np.abs(turn) * S.rho0, z * math.copysign(1.0, el)), np.where(turn > 0, 0.0, math.pi) + 0.06 * rng.normal(size=200)
        across = lambda ang: np.cos(ang)[:, None] * t + np.sin(ang)[:, None] * np.cross(en, t)
        to, mid = across(ang), float(np.median(chi))
        look = np.r_[math.copysign(1.0, el) * math.cos(mid), math.sin(mid) * (np.array(tg.frame_of(en)) @ np.median(to, 0))]
        t0 = tg.unit(C[:3] - (C[:3] @ en) * en)
        u0 = np.cross(en, t0)
        count, stretches = passes.work_out(S, el, en, C, E, half, True, np.array([*tg.frame_of(look), -look]), 8.0)
        got = passes.shown(chi, np.arctan2(to @ u0, to @ t0), en, t0, u0, passes.drawn(count, stretches))[0]
        # (the ray itself and those a third of a pixel to each side)
        want = np.array([first_turns(S, el, en, np.clip(chi + a * APART, 1e-3, math.pi - 1e-3), across(ang + b * APART / np.sin(chi)), C, E, half, True) for a, b in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1))])
        # (rays there are that would meet it, had it that corner: by three axes of its four)
        if (np.isinf(want).all(0) & np.isfinite(first_turns(S, el, en, chi, to, C, np.r_[E[:3], np.zeros((1, 4))], half, True))).any():
            cases.one()
        none = np.flatnonzero((got < 2.0) & ~(np.min(np.where(np.isnan(want), np.inf, want), 0) < got + 0.01))
        wrong += [f'eye l {el:.4f}, a cube of {half:.3f} in a throat of {S.rho0:.3f}: met {got[q]:.4f} on, where it has no corner' for q in none[:1]]
    return wrong + cases.few()


# What held_checks and the rest were written for, each put back as it was: (what, in which throat, in which file, what, instead (and more such pairs), by which check)
SPOILT = [
    ('walls by corners that are not in the body at one place of the way', SHAPES[0], 'zone_passes', 'all_ = vec2(max(one.x, two.x), min(one.y, two.y)), both = vec2(max(all_.x, before.x), min(all_.y, before.y));',
     'all_ = vec2(max(one.x, two.x), min(one.y, two.y)), both = vec2(max(all_.x, before.x), max(all_.y, before.y));', lambda S, passes, rng: pair_checks(S, passes, rng, 10)[0]),
    ('a body by the eye whose image the other way round the throat is left out', SHAPES[0], 'zone_passes', ' || abs(turn2 - first) > 1.0);', ');', lambda S, passes, rng: turn_checks(S, passes, rng, 10, True)[0]),
    ('a body by the eye past a fillet as if its rays went straight', SHAPES[0], 'zone_passes', 'return bends * least * least < 2.0 * size && ', 'return ', ' && bends * far_way * far_way < 2.0 * size', '',
     lambda S, passes, rng: kept_check(S, passes, 'past a corner')),
    ('a cube that the cylinder ends under as if all of it were on that', SHAPES[5], 'zone_passes', '(over_end ? all_bend : bends) * size < 0.5', 'bends * size < 0.5', lambda S, passes, rng: side_checks(S, passes, rng, 40)[0] + held_checks(S, passes, rng)[0]),
    ('a near body shown past its piece of the way', SHAPES[0], 'zone_face', '	if (later == 0.0) return true;\n', '	return true;\n', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
    ('places narrower than their corners go past them', SHAPES[0], 'zone_passes', 'half_ < 0.125 * PER_WALL * PER_WALL * mid_.x * abs(mid_.y) || ', '', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
    ('a span at the edge of the zone lost by its first ray', SHAPES[0], 'geo', 'g.span = sigma < g_prof2.y ? 0.5 - g.ul : under;', 'g.span = 0.5 - g.ul;', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
    ('cells of two runs made one', SHAPES[0], 'zone_passes', ' && item - begins_at[of] + 2u * half_way <= places_of[of]', '', lambda S, passes, rng: [x for _ in range(100) for x in loses(S, passes, rng)[0]]),
    ('a ball that stops up the throat seen from a quarter of a turn on', (0.055, 3.38, 6.606), 'zone_passes', 'on.y = max(on.y, goes_round);', 'on.y *= 1.0;', lambda S, passes, rng: seeded_case(S, passes, 13, 503)),
    ('a later turn of a body by the eye left out where the way just comes round to it', SHAPES[0], 'zone_passes', 'first + each + less <= ends.y &&', 'first + 1.3 * each + less <= ends.y &&', lambda S, passes, rng: turn_checks(S, passes, rng, 10, True)[0]),
    ('a first turn no longer than the straight line where the throat bends it', (0.055, 3.38, 6.606), 'zone_passes', 'const float HELD_WITHIN = 0.25;', 'const float HELD_WITHIN = 4.0;', across_check),
    ('what is seen from within a body hidden before it ends', (2.385, 0.706, 28.026), 'zone_passes', ' : gone_by) : max(e0', ' : min(max(e0.metres.x + e0.metres.y, e1.metres.x + e1.metres.y), gone_by)) : max(e0',
     lambda S, passes, rng: within_checks(S, passes, rng, 20)),
    ('a cube wider than half the throat drawn by its faces alone', SHAPES[6], 'zone_passes', '(over_end ? all_bend : bends) * size < 0.5;', '(over_end ? all_bend : bends) * size < 0.6;',
     lambda S, passes, rng: corner_checks(S, passes, rng, 40)),
    ('a ball where rays turn back left out by the three that say where', SHAPES[10], 'zone_passes', '(short_of ? turns : 0.0)', '0.0', lambda S, passes, rng: touch_checks(S, passes, rng, 40)),
    ('a far stretch whose parabola takes a ball along the way', SHAPES[0], 'zone_passes', 'exp2(log2(c * kappa * (0.77 * tau + 0.25 * kappa) / (0.05 * q.reach) + 1e-9) / 3.0)', '1.0',
     lambda S, passes, rng: far_checks(S, passes, rng, 20)),
    ('a place empty but for how the space bends a ray', SHAPES[6], 'zone_passes', '+ 0.5 * bend_ * 3.0 * real * real;', '- 0.03 * real;', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
    ('a place empty though one of its corners has not come to the plane that another is past', SHAPES[6], 'zone_passes', 'late = max(here.late, sides.late);', 'late = min(here.late, sides.late);', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
    # (either of the two parts of the way next to that place shows it: each has to be wrong as it was)
    ('a ray back to a side by less than the third power of its way', SHAPES[0], 'zone_face', 'AT(from), b1', 'a0 + from * (a1 + 0.75 * a3 + from * a2), b1', 'for (int m = 0; m < 2; m++) s -= (near[axis]', 'for (int m = 0; m < 0; m++) s -= (near[axis]',
     lambda S, passes, rng: kept_check(S, passes, 'back to a side')),
    ('a face that the way bends into behind the eye', SHAPES[6], 'zone_cell', 'clamp((max(within ? m.y : 0.0, 0.0) - m.x) / m.w, -1.2, 1.2);', '-1.2;', lambda S, passes, rng: kept_check(S, passes, 'over a face')),
    ('a stretch next to the ray that winds for ever ended where its three rays end', SHAPES[0], 'zone_passes', 'lens.y = 6e4;', 'lens.y *= 1.0;', lambda S, passes, rng: kept_check(S, passes, 'past the end')),
    ('the eye in a body known by half floats from the middle of its way there', SHAPES[8], 'zone_passes', 'if (from_eye) on = vec2(0.0, far_side);', 'if (from_eye && leg && (code & ZONE_CORE) != 0u) on = vec2(0.0, far_side);', 'if (from_eye && part == 0.0) {', 'if (from_eye && part < 0.0) {',
     lambda S, passes, rng: [x for r in range(3) for x in out_checks(S, passes, np.random.default_rng([8, r, 10]))]),
    ('the eye in a body where the powers of its way begin', SHAPES[8], 'zone_passes', 'a0 = vec4(z.eye.x, 0.0, z.eye.z, 0.0);', 'a0 += a2 - a1 - a3;', lambda S, passes, rng: out_checks(S, passes, np.random.default_rng([8, 1, 10]))),
    ('the way out of a ball looked for from behind the eye', SHAPES[8], 'zone_passes', 'if (a.w == 0.0) enters = 0.0;', '', lambda S, passes, rng: out_checks(S, passes, np.random.default_rng([8, 1, 10]))),
    ('a side come out by where the ray is nearest to it', SHAPES[3], 'zone_face', 'lessThan(min(there * GOES(s3), abs(there) - size + 1e-5), vec3(0.0))', 'bvec3(false)', lambda S, passes, rng: out_checks(S, passes, rng, 'cube')),
    ('a ray right across the eye\'s direction begun on the other piece', SHAPES[0], 'zone_passes', 'span = vec2(mix(span.x, span.y, clamp(0.5 * float(j), hair.x, hair.y)));', 'span = vec2(mix(span.x, span.y, 0.5 * float(j)));',
     lambda S, passes, rng: kept_check(S, passes, 'right across')),
    ('the nearer way out of two by less than the third power', SHAPES[8], 'zone_face', 'lessThan(s3, vec3(2.2)));', 'bvec3(false));', lambda S, passes, rng: kept_check(S, passes, 'two ways out')),
    ('a dark edge as wide as the middle ray of its stretch has it', SHAPES[6], 'zone_cell', 'goes = q1.xyz + 2.0 * x * q2.xyz;', 'goes = q1.xyz;', lambda S, passes, rng: seeded_case(S, passes, 6, 352, 9)),
    ('rays of one stretch of a fillet each from another turn', (0.477, 7.786, 1.034), 'zone_passes', '(leg && (code & ZONE_CORE) != 0u || zone_round_eye(i, to_eye_, hair', '(false || zone_round_eye(i, to_eye_, hair', lambda S, passes, rng: kept_check(S, passes, 'a cube after some turns')),
    ('a body come to as far round as its stretch is for, and not a whole turn on', KEPT_ROUND[0], 'zone_passes', 'if (more.x <= more.y) comes', 'if (false) comes', lambda S, passes, rng: floor_asked(S, passes, 'a whole turn on', *KEPT_ROUND[1:])),
    ('a whole turn on the cylinder taken for none', SHAPES[0], 'zone_passes', '(!winds || first_ || known && first_turn + float(nth) < 0.5) && max(', 'max(', lambda S, passes, rng: kept_check(S, passes, 'a ball a turn on')),
    ('a piece of the way that bends back to its own side before it begins', SHAPES[3], 'zone_passes', '|| leg && z.passes && g_prof2.w > 0.0 ? 2.0', '? 2.0', lambda S, passes, rng: seeded_case(S, passes, 3, 467, 20)),
    ("a ball's rim by how its way goes off the space", (0.128, 0.614, 0.112), 'zone_cell', 'ZONE_CUBE(size) ? 0.0 : n_off * dot(d, N)', '0.0', lambda S, passes, rng: seeded_case(S, passes, 16, 375, 28)),
    ('three rays of a stretch that are not agreed on whether it begins at the eye', SHAPES[4], 'zone_passes', 'zone_round_eye(i, to_eye_, hair_off));', 'zone_round_eye(i, to_eye_, far_side / parts / 1024.0));', lambda S, passes, rng: kept_check(S, passes, 'beside a cube')),
    ('two cells of a body right ahead that end short of the line between them', SHAPES[1], 'zone_cell', 'float side = min(past / max(sc.x, 1e-9), 0.1);', 'float side = -40.0 * min(past / max(sc.x, 1e-9), 0.1);', picture_checks),
    ('a way out of a body that is before a piece of the way begins left to nobody', SHAPES[8], 'zone_face', 'return s <= 1.1 && (inside ||', 'return s <= 1.1 && !inside && (false ||', lambda S, passes, rng: kept_check(S, passes, 'out along a side')),
    ('the same by a cell of the picture', SHAPES[0], 'zone_cell', 'last || within && began ||', 'last ||', 'near || within && began;', 'near;', lambda S, passes, rng: kept_check(S, passes, 'out along a side by a cell')),
    ("a ray that but touches the zone left to a piece that begins too far on", SHAPES[4], 'zone_cell', 'past_out < max(over, sqrt(0.2 * g_prof.y * wide))', 'past_out < over', lambda S, passes, rng: joint_checks(S, passes, np.random.default_rng([4, 0, 13]))),
    ('the outer rays of a span taken to lie at its ends, which they keep off', SHAPES[7], 'zone_passes', 'abs(span.x - parted) < 4e-6 ? by : 2e-4, 1.0 - (abs(span.y - parted) < 4e-6 ? by : 2e-4)', 'by, 1.0 - by', lambda S, passes, rng: seeded_case(S, passes, 7, 560, 28)),
    ('a face aslant by the third power half way on alone', (0.477, 7.786, 1.034), 'zone_face', 'vec3 again = geo_comes(near * b0 - size, near * b1, near * (a2 + clamp(to3, 0.0, 1.1) * a3));', 'vec3 again = to3;', lambda S, passes, rng: kept_check(S, passes, 'a face aslant')),
    ('a face aslant by the third power half way on alone, in the plain throat', SHAPES[1], 'zone_face', 'vec3 again = geo_comes(near * b0 - size, near * b1, near * (a2 + clamp(to3, 0.0, 1.1) * a3));', 'vec3 again = to3;', lambda S, passes, rng: kept_check(S, passes, 'aslant in the plain throat')),
    ("the edge of a cube to the other side of the eye's direction by the half of the plane that its rays are not on", SHAPES[6], 'zone_passes', '? other : (across_.x > 0.0', '? 1.0 : (across_.x > 0.0', lambda S, passes, rng: kept_check(S, passes, 'a strip')),
    ("a ball's turns searched with what a cube's bend may bring", (0.097, 1.476, 7.017), 'zone_cell', 'ZONE_CUBE(size) && i < ZONE_PLACES ?', 'i < ZONE_PLACES ?', lambda S, passes, rng: kept_check(S, passes, 'a ball deeper by turns')),
    ('the second lot of turns on which a ray is in a cube taken for the first', SHAPES[6], 'zone_cell', 'apart <= (ZONE_CUBE(size) && i < ZONE_PLACES ? 0.25 * each * each * (bow_low + bow_up) : 0.0)', 'apart <= 0.0',
     lambda S, passes, rng: turn_checks(S, passes, np.random.default_rng([6, 10, 4]), math.ceil(TURN_BODIES), True)[0]),
    ('a side that a ray is under to begin with as if it came to it later', SHAPES[10], 'zone_face', 'bvec3(vec3(equal(then, from + to3)) * vec3(greaterThan(to3, vec3(-0.5))))', 'equal(then, from + to3)', lambda S, passes, rng: kept_check(S, passes, 'under a side')),
    ('a cube by the eye open at its back a turn on', SHAPES[0], 'zone_passes', ') < GEO_PI ? other : (across_.x > 0.0 ? 1.0 : (across_.y < 0.0 ? -1.0 : 0.0));', ') < 1e9 ? other : 0.0;', lambda S, passes, rng: turn_checks(S, passes, np.random.default_rng([0, 3, 29]), 40, True)[0]),
    ('a near cube over a crease as if it were not there', SHAPES[11], 'zone_passes', 'g_prof2.w > 0.0 && abs(q.C.w) < q.reach;', 'false;', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
]


# And what decides the cost alone: the picture is right whatever it is
SAME = [
    ('how many places without cells have room', SHAPES[0], 'zone_passes', 'at + many > uint(MIDDLE_ROOM)', 'at + many > 40u', lambda S, passes, rng: held_checks(S, passes, rng)[0]),
    ('from how far round on a body by the eye has one stretch for all rays next to the one that winds', SHAPES[0], 'zone_passes', 'theta, wide + 0.1);', 'theta, wide);', lambda S, passes, rng: held_checks(S, passes, rng)[0] + turn_checks(S, passes, rng, 20, True)[0]),
    ('the same from farther on', SHAPES[0], 'zone_passes', 'theta, wide + 0.1);', 'theta, wide + 1.0);', lambda S, passes, rng: held_checks(S, passes, rng)[0] + turn_checks(S, passes, rng, 20, True)[0]),
    ('how near a body has a first turn of its own', SHAPES[0], 'zone_passes', 'const float HELD_WITHIN = 0.25;', 'const float HELD_WITHIN = 0.0;',
     lambda S, passes, rng: held_checks(S, passes, rng)[0] + turn_checks(S, passes, rng, 40, True)[0]),
    ('how coarsely a later turn is asked', SHAPES[0], 'zone_passes', 'ceil(log2(max(2.5 * wide, 1.0)))', '0.0', lambda S, passes, rng: turn_checks(S, passes, rng, 40, True)[0]),
    ('how finely a later turn is asked', SHAPES[0], 'zone_passes', '(code & ZONE_LATER) != 0u ? 0.0 : 0.5 * log2(', '0.5 * log2(', lambda S, passes, rng: turn_checks(S, passes, rng, 40, True)[0]),
]


def finds_spoilt(k, seed):
    """Whether the check named there finds the passes spoilt as SPOILT[k] has it, or past those nothing wrong in them as SAME has it."""
    what, shape, *spoilt, check = (SPOILT + SAME)[k]
    began = time.time()
    uploads = app.uploads([(shape[0], shape[1] + 0.5 * shape[2], shape[1])])[0]
    passes = Pixels(moderngl.create_standalone_context(backend='egl', require=430), uploads, spoilt)
    S, rng = space(shape), np.random.default_rng([seed, 3, k])
    if k >= len(SPOILT):
        wrong = check(S, passes, rng)
        print(f'{"FAIL" if wrong else "PASS"} {what} changes nothing but the cost', f'; {time.time() - began:.0f} s', *wrong[:3], sep='\n    ' if wrong else '', flush=True)
        return len(wrong)
    lots = next((n for n in range(1, 31) if check(S, passes, rng)), 0)
    # (and the same is silent of the passes as they are: one that always speaks finds nothing)
    passes, rng = Pixels(moderngl.create_standalone_context(backend='egl', require=430), uploads), np.random.default_rng([seed, 3, k])
    wrong = [x for _ in range(lots) for x in check(S, passes, rng)]
    print(f'{"PASS" if lots and not wrong else "FAIL"} {what}: {"found" if lots else "not found"}, {time.time() - began:.0f} s' + (f', but so it is without that: {wrong[0]}' if wrong else ''), flush=True)
    return int(not lots or bool(wrong))


def side_checks(S, passes, rng, cubes):
    """Rays that run along a side of a cube by the eye, a pixel or so within it: which side they come in by, and whether they do, is up to how they bend. By the exact way: a ray half a pixel deep in the cube
    has to be shown, and between where it comes in and where it leaves."""
    wrong, asked = [], 0
    cases = Cases('sides of cubes', cubes)
    for j in cases:
        passes.eye = j & 1
        el = float(np.float32(tg.eye_at(eye_places(S), rng)))
        en, size, way = np.asarray(tg.frame(rng)[0], 'f4').astype(float), float(np.float32(min(rng.uniform(0.08, 0.3), S.rho0 / math.sqrt(3.0)))), rng.uniform(0.3, 1.2)
        t, chi = tg.unit(np.cross(en, rng.normal(size=3))), rng.uniform(0.05, math.pi - 0.05)
        y = Way(S, el, chi, way + 0.01).sol(np.array([way, way + 1e-4]))
        at, on = embed(S, y[0], y[2], en, t)
        along, N = tg.unit(on - at), tg.normal4(S, at)
        along = tg.unit(along - along @ N * N)
        side = rng.normal(size=4)
        for v in (N, along):
            side -= side @ v * v
        side = tg.unit(side)
        # the side is by that way's place there, and as steep as it is, but for some pixels
        N_, turn = 3 * APART * way, rng.normal() * 3 * APART * way / size
        side, along = side * math.cos(turn) + along * math.sin(turn), along * math.cos(turn) - side * math.sin(turn)
        C = (at - (size - rng.uniform(-1, 3) * N_) * side + rng.uniform(-0.6, 0.6) * size * along).astype('f4').astype(float)
        C = np.r_[C[:3], C[3]]
        # (back into the space)
        l = tg.l_of(S, C)
        C = np.r_[float(S.r(abs(l))) * tg.unit(C[:3]), float(S.w(l))].astype('f4').astype(float)
        N = tg.normal4(S, C)
        E = []
        for v in (side, along):
            for q in (N, *E):
                v = v - v @ q * q
            E.append(tg.unit(v))
        E = np.asarray([*E, cross4(E[0], E[1], N), N], 'f4').astype(float)
        if float(outside(False, embed(S, np.array([el]), np.zeros(1), en, t), C, E, size)[0]) < 0.02:
            continue
        off = C[:3] - (C[:3] @ en) * en
        if np.linalg.norm(off) < 1e-3:
            continue
        a, b = tg.frame_of(en)
        look = np.r_[math.copysign(1.0, el) * math.cos(chi), math.sin(chi) * (t @ a), math.sin(chi) * (t @ b)]
        t0 = tg.unit(off)
        u, ang = np.cross(en, t0), math.atan2(t @ np.cross(en, t0), t @ t0)
        # (as wide as the headset's picture, and a picture some wider: how many parts a way next to the cube has goes by that)
        n, stretches = passes.work_out(S, el, en, C, E, size, True, np.array([*tg.frame_of(look), -look]), rng.uniform(1.0, 1.6), alone=bool(j & 2))
        if not passes.fits:
            continue
        cells = passes.drawn(n, stretches)
        # (the side is seen as a line along the cube's third axis: rays by that, all as long as it is)
        third = E[2][:3] - E[2][:3] @ en * en
        across, out_ = np.cross(en, t) @ third, t @ third * math.cos(chi) - E[2][:3] @ en * math.sin(chi)
        s_ = rng.uniform(-1, 1, SIDE_RAYS) * size / way
        chis = np.clip(chi + s_ * out_ + rng.uniform(-9, 9, SIDE_RAYS) * APART, 2e-3, math.pi - 2e-3)
        angs = ang + (s_ * across + rng.uniform(-9, 9, SIDE_RAYS) * APART) / math.sin(chi)
        shown, points = passes.shown(chis, angs, en, t0, u, cells)
        asked += SIDE_RAYS
        cases.one()
        # which of those not shown have the cube next to them on two sides, and some of those that are
        beside = sum(np.isfinite(passes.shown(chis + dx * 2 * APART, angs + dy * 2 * APART / np.sin(chis), en, t0, u, cells)[0]).astype(int) for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
        ask = np.r_[np.flatnonzero(~np.isfinite(shown) & (beside > 1))[:12], np.flatnonzero(np.isfinite(shown))[:2]]
        for c, a, got, point in zip(chis[ask], angs[ask], shown[ask], points[ask]):
            # (what is shown farther on is another image of it, and none here)
            got = got if got < way + 3 * size else math.inf
            sol = Way(S, el, float(c), way + 3 * size)
            x = np.linspace(0.0, sol.t[-1], int(sol.t[-1] / 1e-3) + 2)
            y = sol.sol(x)
            g = outside(False, embed(S, y[0], y[2], en, math.cos(a) * t0 + math.sin(a) * u), C, E, size)
            half = 1.5 * APART * way
            if -g.min() > max(GRAZE, half) and not np.isfinite(got):
                why = f'goes {-g.min() * 1e3:.3f} mm into it, {-g.min() / (2 * half):.2f} of a pixel, for {np.count_nonzero(g < 0) * 1e-3:.3f} m, and is not shown'
            elif np.isfinite(got) and np.min(g[np.abs(x - got) < 3e-3], initial=g[np.abs(x - got).argmin()]) > max(GRAZE, half):
                why = f'is shown {got:.4f} m on, where it is {g[np.abs(x - got).argmin()] * 1e3:.3f} mm off it'
            else:
                continue
            # (but next to the ray that winds for ever all of the cube may be less than a third of a pixel. That alone: what is half a pixel deep has to be shown, and by what other checks here allow for, a ray that near and how far off that may be
            # besides, it might be a pixel and more)
            o = np.zeros((4, 4))
            if np.isfinite(got):
                o[0], o[1] = (1, 0, got, 0), point
            X = embed(S, y[0], y[2], en, math.cos(a) * t0 + math.sin(a) * u)
            off = aside(S, el, float(c), en, math.cos(a) * t0 + math.sin(a) * u, x, y, X)
            if finer(S, x, g, off, np.minimum(off, 0.3 * size), (en, t0, False, C, E, size, el, float(c)), o):
                continue
            wrong.append(f'eye l {el:.4f} body l {l:.4f} cube {size:.3f}, a ray along its side: {why}: chi {c:.10f} round {a:.7f}')
            break
    return wrong + cases.few(), asked


def turn_checks(S, passes, rng, bodies, by_eye=False):
    """The first turn that meets a body (zone_first) against that: rays at bodies along the cylinder, up to TURNS turns off; by_eye: a hand's breadth or two from the eye, and as the app draws them. A ray whose answer is another is wrong if none
    of those a third of a pixel round it has that one."""
    wrong, asked, wound = [], 0, 0
    cases = Cases('turns to a near body' if by_eye else 'turns to a body', bodies)
    for j in cases:
        passes.eye = j & 1
        el, en, size, cube = float(np.float32(rng.uniform(-1, 1) * S.Lc)), np.asarray(tg.frame(rng)[0], 'f4').astype(float), 0.0, rng.uniform() < 0.5
        en = tg.unit(en)
        size = float(np.float32(min(math.exp(rng.uniform(math.log(0.04), math.log(0.4))), S.rho0 / (math.sqrt(3.0) if cube else 1.0))))
        lb = float(np.float32(np.clip(el + rng.normal() * (0.2 if by_eye else rng.choice([0.3, 3.0])), -S.Lc, S.Lc)))
        nb = tg.unit(np.asarray(en + 0.25 * rng.normal(size=3) / S.rho0 if by_eye else tg.frame(rng)[0], 'f4').astype(float))
        C = np.r_[S.rho0 * nb, lb].astype('f4').astype(float)
        a1 = tg.unit(np.cross(nb, rng.normal(size=3)))
        B, Q = [np.array([0, 0, 0, 1.0]), np.r_[a1, 0], np.r_[np.cross(nb, a1), 0]], np.linalg.qr(rng.normal(size=(3, 3)))[0]
        E = [np.asarray(sum(Q[a, b] * B[b] for b in range(3)), 'f4').astype(float) for a in range(3)] + [np.r_[nb, 0.0]]
        off, eye = C[:3] - (C[:3] @ en) * en, np.r_[S.rho0 * en, el]
        if float(outside(not cube, eye[None], C, E, size)[0]) < 0.02 or np.linalg.norm(off) < 1e-3:
            continue
        t = tg.unit(off)
        u, reach, m = np.cross(en, t), size * (math.sqrt(3.0) if cube else 1.0), TURN_RAYS
        # the way round to it and some turns more, either way round, and off its middle by up to its size
        round_ = math.atan2(C[:3] @ t, C[:3] @ en)
        far = np.where(rng.uniform(size=m) < 0.5, round_, 2 * math.pi - round_) + 2 * math.pi * np.floor(TURNS * rng.uniform(size=m) ** 3)
        chi = np.arctan2(S.rho0 * far, math.copysign(1.0, el) * (lb - el + rng.uniform(-1.2, 1.2, m) * reach))
        ang = np.where(np.mod(far, 2 * math.pi) <= math.pi, 0.0, math.pi) + rng.normal(size=m) * min(reach / np.linalg.norm(off), 1.5)
        # (each off the axis it is worked out by, and none that comes to the cylinder's end before)
        FR, look = np.array(tg.frame_of(en)), tg.unit(rng.normal(size=3))
        n, stretches = passes.work_out(S, el, en, C, np.array(E) if cube else np.eye(4), size, cube, np.array([*tg.frame_of(look), -look]), 8.0, alone=not by_eye)
        if not passes.fits:
            continue
        cells = passes.drawn(n, stretches)
        dirs = lambda ang: np.cos(ang)[:, None] * t + np.sin(ang)[:, None] * u
        v = np.c_[math.copysign(1.0, el) * np.cos(chi), np.sin(chi)[:, None] * (dirs(ang) @ FR.T)] @ np.array([*tg.frame_of(look), -look]).T
        seen = (v[:, 2] < 0) & (np.abs(v[:, :2]).max(1) < -7.9 * v[:, 2]) & (chi > 1e-3) & (chi < math.pi - 1e-3)
        # (one that stays by the body for ten thousand turns goes hundreds of kilometres round it)
        seen &= np.abs(np.cos(chi)) * 2 * math.pi * S.rho0 * 1e4 > reach
        chi, ang = chi[seen], ang[seen]
        (got, at), want = passes.shown(chi, ang, en, t, u, cells), first_turns(S, el, en, chi, dirs(ang), C, E, size, cube)
        # (past the cylinder's end it is not this check's; by the place, for after a thousand turns the length is known to some metres)
        end = np.where(np.cos(chi) * math.copysign(1.0, el) > 0, S.Lc - el, S.Lc + el) / np.maximum(np.abs(np.cos(chi)), 1e-12)
        got = np.where((got < end) & (np.abs(at[:, 3]) <= S.Lc + 1e-6), got, np.inf)
        asked += len(chi)
        if np.isfinite(want).any():
            cases.one()
        wound += int((np.isfinite(want) & (want * np.sin(chi) > 2 * math.pi * S.rho0)).sum())
        def near(a, b, chi):       # on the same turn: how near by on that says shape_checks. Far round and almost across the cylinder a third of a pixel is a turn or more
            both, sn = np.isfinite(a) & np.isfinite(b), np.sin(chi)
            a, b = np.where(both, a, np.isfinite(a) * 1e9), np.where(both, b, np.isfinite(b) * 1e9)
            return np.abs(a - b) < np.where(both, np.maximum(APART * b / np.maximum(np.abs(np.cos(chi)), 1e-9), math.pi * S.rho0 / sn), 1.0)
        k = np.flatnonzero(~near(got, want, chi) & (np.abs(got - end) > 2 * size) & (np.abs(want - end) > 2 * size))
        # (the farther it is the closer by the ray that has it: past a hundred turns a thousandth of a pixel is one turn more or less)
        round8 = [(1, 0), (-1, 0), (0, 1), (0, -1), (.7, .7), (-.7, -.7), (.7, -.7), (-.7, .7)]
        for sizes, block in (([1.0], 10000), (np.geomspace(1e-3, 1.0, 100), 100)):
            dx, dy = APART * np.array([(x * by, y * by) for by in sizes for x, y in round8]).T
            left = []
            for some in (k[q:q + block] for q in range(0, len(k), block)):
                chis, angs = chi[some, None] + dx, ang[some, None] + dy / np.sin(chi[some, None])
                far = np.repeat(np.where(np.isfinite(got[some]), 1.1 * got[some], 10 * want[some]), len(dx))      # m: as far as says whether it has it
                has = first_turns(S, el, en, chis.ravel(), dirs(angs.ravel()), C, E, size, cube, far).reshape(chis.shape)
                left.append(some[~near(got[some, None], has, chis).any(1)])
            k = np.concatenate(left) if left else k

        def grazes(j):
            """Where it is shown it is in the body, and on each turn before that on which it goes into it another ray no farther than APART from it goes by: what grazes a body so may meet it or not, the rule of
            all here. (Where it is shown that is to what every place is on its body, ON_BODY: round the throat and back at the eye's side the rays next to it come together again, and go by as it does.) (By a ray of some hundred metres that is along a side of it turn after turn no one ray went by on all of them)"""
            each, along = 2 * math.pi * S.rho0 / math.sin(chi[j]), math.copysign(1.0, el) * math.cos(chi[j])

            def deep(s, x=0.0, y=0.0):
                c, a = chi[j] + APART * x, ang[j] + APART * y / math.sin(chi[j])
                return float(np.min(outside(not cube, embed(S, el + math.copysign(1.0, el) * math.cos(c) * s, math.sin(c) * s / S.rho0, en, dirs(np.array([a]))[0]), C, E, size)))
            if np.isfinite(got[j]) and min(deep(got[j:j + 1], x, y) for x, y in [(0, 0), *round8]) > ON_BODY:
                return False
            for n in range(3000):
                s = want[j] + n * each + np.linspace(-1.0, 2.5, 3001) * reach
                s = s[(s > 0) & (s < got[j] - 1e-3)]
                if not len(s) or not np.isfinite(want[j]) or abs(el + along * s[0] - C[3]) > 3 * reach + abs(along) * each:
                    return True
                if all(deep(s, x, y) < 0.0 for x, y in [(0, 0), *round8]):
                    return False
            return False
        k = np.array([j for j in k if not grazes(j)], int)
        if os.environ.get('KEEP_TURNS') and len(k):
            import json
            print(json.dumps(dict(el=el, en=list(en), C=list(C), E=[list(e) for e in E] if cube else [], size=size, chi=float(chi[k[0]]), ang=float(ang[k[0]]), look=list(look))), file=open(os.environ['KEEP_TURNS'], 'a'))
        for j in k[:3]:
            wrong.append(f'eye l {el:.4f} {"cube" if cube else "ball"} {size:.3f} at l {lb:.4f}: {len(k)} rays of {len(chi)} come to it at another turn, chi {chi[j]:.9f} round {ang[j]:.7f}: met at {got[j]:.4f}, exactly {want[j]:.4f}')
    return wrong + cases.few(), asked, wound


def shape_checks(i, shape, cases, seed, uploads):
    S = space(shape)
    rng = np.random.default_rng([i, seed])
    data = [case(S, rng) for _ in range(cases)]
    for of, cubes in ((SHAPES[0], ISSUE_147 + ISSUE_77), (SHAPES[3], ISSUE_118)):
        if tuple(shape) == of:
            data.extend(near_axis(S, rng, cubes))
    ctx = moderngl.create_standalone_context(backend='egl', require=430)
    passes = Pixels(ctx, uploads)
    t0 = time.time()
    wrong, met, err, ill, fine, most, share, light, tint = [], 0, np.zeros(3), 0, 0, 0, [], np.zeros(2), []
    for k, (row, sol, s, g, body) in enumerate(data):
        passes.eye = k & 1
        o, every, n = passes.ask(S, row, rng)
        if not passes.fits:
            continue
        most = max(most, passes.most)
        en, t, ball, C, E, size, el, alpha = body
        y = sol.sol(s)
        apart = aside(S, el, alpha, en, t, s, y, embed(S, y[0], y[2], en, t))
        loose = np.minimum(apart, 0.3 * size)
        why, m, e = judge(S, sol, s, g, body, o, loose)
        if why:
            for sol, s, again in rays_near(S, body, o, max(float(s[-1]), RAY)):
                if not again[0]:
                    ill += 1
                    why, m, e = again
                    break
            if why and finer(S, s, g, apart, loose, body, o):
                fine += 1
                why, e = None, None
        met += m
        got, all_ = (a[0, 2] if a[0, 0] > 0.5 and a[0, 2] < DEEP else np.inf for a in (o, every))
        # (past what the reference follows, that is: before, it says itself whether the answer is late. It may be sooner: the turns asked one by one start from one place of the way. And some turns more or less that move along by a hair of it are the same to it)
        if not why and all_ > float(s[-1]) and got > all_ + POINT + LENGTH * all_ and not abs(got - all_) * abs(math.cos(alpha)) < 0.01 * size:
            why = f'met at {got:.5f} m, by every turn at {all_:.5f}'
        if m and e and not why:
            off = shades(S, sol, e[3], en, t, o)
            if off[0] > LIGHT:          # rays that near may go there another way each: then it is one of theirs, but for how far those of a third of a pixel differ
                a = next(launches(S, el, alpha, en, t, o))
                near = [Way(S, el, float(np.clip(a + d, 0, np.pi)), float(o[0, 2]) + 0.1) for d in (0.0, -APART, APART)]
                own, *others = (shades(S, w, nearest(S, w, o, en, t)[1], en, t, o) for w in near)
                off = min(off, own, key=lambda v: v[0])
                off[0] = max(off[0] - max(abs(v[0] - own[0]) for v in others), 0.0)
            light = np.maximum(light, off)
            if not (off <= LIGHT).all():
                why = f'met at {o[0, 2]:.5f} m, the light there {off[0]:.1e} rad off, the normal {off[1]:.1e}'
        # (of either eye's)
        if m and not why and (ball or k // 2 % 4 == 0):
            want, got_, mixed = colours(S, el, alpha, en, t, ball, C, E, size, o)
            tint.append(float(np.abs(want - got_).max()))
            if tint[-1] > COLOUR + mixed * MIXED * want.max():
                why = f'met at {o[0, 2]:.5f} m, its colour there {np.round(got_, 3)}, not {np.round(want, 3)}'
        if e:
            err = np.maximum(err, e[:3])
            share.append(e[0])
        if why:
            wrong.append(f'{k} {"ball" if ball else "cube"} size {size:.3f} eye l {el:.4f} body l {tg.l_of(S, row[8:12]):.4f} {"from within " if g[0] < 0 else ""}alpha {alpha:.5f}: {why}')
    rays, lost = 0, []
    for j in range(math.ceil(WHOLE * cases)):
        passes.eye = j & 1
        said, n = loses(S, passes, rng)
        rays, lost = rays + n, lost + said
    wrong += lost
    along, sides = side_checks(S, passes, np.random.default_rng([i, seed, 1]), math.ceil(SIDES * cases / 600))
    wrong += along
    paired, pairs = pair_checks(S, passes, np.random.default_rng([i, seed, 2]), math.ceil(PAIRS * cases / 600))
    wrong += paired + within_checks(S, passes, np.random.default_rng([i, seed, 6]), 20) + far_checks(S, passes, np.random.default_rng([i, seed, 7]), 20) + touch_checks(S, passes, np.random.default_rng([i, seed, 9]), 30)
    if tuple(shape) == SHAPES[0]:
        wrong += beside_checks(S, passes)
    if tuple(shape) == SHAPES[6]:
        wrong += seeded_case(S, passes, 6, 352, 9)
    for which, (there, *_) in KEPT.items():
        if tuple(shape) == there:
            wrong += kept_check(S, passes, which)
        elif tuple(shape) == SHAPES[0] and there not in SHAPES:
            own = app.uploads([(there[0], there[1] + 0.5 * there[2], there[1])])[0]
            wrong += kept_check(space(there), Pixels(moderngl.create_standalone_context(backend='egl', require=430), own), which)
    if tuple(shape) == SHAPES[6]:
        wrong += corner_checks(S, passes, np.random.default_rng([i, seed, 8]), 60)
    if tuple(shape) == (0.055, 3.38, 6.606):
        wrong += across_check(S, passes, rng)
    wrong += out_checks(S, passes, np.random.default_rng([i, seed, 10])) + in_checks(S, passes, np.random.default_rng([i, seed, 11])) + picture_checks(S, passes, np.random.default_rng([i, seed, 12])) + joint_checks(S, passes, np.random.default_rng([i, seed, 13]))
    held, held_rays, by_places = held_checks(S, passes, np.random.default_rng([i, seed, 5]))
    wrong += held
    turned = ([], 0, 0)
    if S.Lc > 0:
        turned = turn_checks(S, passes, rng, math.ceil(TURN_BODIES * cases / 600))
        wrong += turned[0] + turn_checks(S, passes, np.random.default_rng([i, seed, 4]), math.ceil(TURN_BODIES * cases / 600), True)[0]
    if passes.full[0] and S.rho0 >= WITH_ROOM:
        wrong.append(f'{passes.full[0]} bodies had no room')
    if passes.tries[0] > MOST_TRIES[0] or passes.tries[1] > MOST_TRIES[1]:
        wrong.append(f'a pixel tried {passes.tries} turns, of {MOST_TRIES}')
    if passes.largest.max() > 0.5:
        wrong.append(f'the numbers of a stretch come to {passes.largest[0]:.2f} of what is held for broken, and what a span lists to {passes.largest[1]:.2f} of the most')
    slits, joints = getattr(passes, 'slits', 0), getattr(passes, 'joints', 0)
    if slits > MAX_SLITS * joints:
        wrong.append(f'{slits} rays of {joints} where two pieces of the way meet are in neither')
    over, over_asked = getattr(passes, 'over_floor', 0), getattr(passes, 'over_asked', 0)
    if ill > MAX_NEAR * max(met, 1):
        wrong.append(f'{ill} of {met} rays have the answer of another one: a body is not where it has to be')
    if getattr(passes, 'pairs_near', 0) > MAX_PAIRS_NEAR:
        wrong.append(f'{passes.pairs_near} rays at two bodies have an image more, of another ray')
    if fine > MAX_FINE * len(data):
        wrong.append(f'{fine} rays of images finer than a third of a pixel')
    print(('FAIL ' if wrong else 'PASS ') + f'rho0 {shape[0]:g}, R {shape[1]:g}, cylinder {shape[2]:g} m  {len(data)} rays, {met} meet a body; off the ray half of them by {np.median(share):.2f} '
          f'of a third of a pixel, one in a hundred by {np.percentile(share, 99):.2f}, {err[0]:.2f} at most; {err[1]:.1e} m off the body, {err[2]:.1e} m in length at most; {ill} are of another ray that near, {fine} of images finer than that; its colour {max(tint, default=0):.4f} off, the light {light[0]:.1e} rad off, the normal {light[1]:.1e}; '
          f'up to {most} cells a body, up to {passes.tries[0]} turns tried, or {passes.tries[1]} from within it, {passes.largest[0]:.1e} of what is held for broken in a stretch and {passes.largest[1]:.2f} of the most a span lists; {rays} rays at bodies, {over} of {over_asked} surely under the floor, of {len(lost)} bodies the cells lose some, {passes.full[0]} had no room, and {passes.full[1]} with none left out; {joints} where two pieces of the way meet, {slits} of them in neither, the two apart by {np.median(passes.off_joint or [0]):.4f} of what each is asked for past there, {max(passes.off_joint, default=0):.3f} at most of {len(passes.off_joint)}; {sides} rays along the side of a cube; {pairs} rays at two bodies, one before the other, {getattr(passes, 'pairs_near', 0)} of another ray that near; {turned[1]} rays along the cylinder, {turned[2]} of them past a turn; {len(wrong)} wrong; {time.time() - t0:.0f} s' + ''.join('\n    ' + w for w in wrong[:12]), flush=True)
    return len(wrong)


def shared_out(throats, faults, parts):
    """All there is to do, ('throat', i) and ('fault', k), dealt out to so many machines: the long ones first, each to the one that has the least to do. Every one is in one part exactly."""
    todo, share = [('throat', i) for i in range(throats)] + [('fault', k) for k in range(faults)], [[] for _ in range(parts)]
    for what in todo:
        min(share, key=lambda have: sum(THROAT_COST if kind == 'throat' else 1 for kind, _ in have)).append(what)
    assert sorted(what for have in share for what in have) == sorted(todo) and all(share), 'not each of them in one part'
    return share


def main(args):
    seed, cases, part, parts, began = 0, 600, 1, 1, time.time()
    while args[:1] in (['--seed'], ['--cases'], ['--part']):
        if args[0] == '--seed':
            seed = int(args[1])
        elif args[0] == '--part':
            part, parts = (int(v) for v in args[1].split('/'))
            assert 1 <= part <= parts, args[1]
        else:
            cases = int(args[1])
        args = args[2:]
    rng = np.random.default_rng(seed)
    shapes = [tuple(float(x) for x in a.split(',')) for a in args] or SHAPES + [any_shape(rng) for _ in range(ANY)]
    faults = 0 if args else len(SPOILT + SAME)
    mine = shared_out(len(shapes), faults, parts)[part - 1]
    own = [i for kind, i in mine if kind == 'throat']
    throats = [(shapes[i][0], shapes[i][1] + 0.5 * shapes[i][2], shapes[i][1]) for i in own]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:          # the app makes a table in some seconds
        uploads = sum(pool.map(app.uploads, [throats[k:k + 3] for k in range(0, len(throats), 3)]), [])
    # (a process for each: what a context of the GPU's has is there until its process ends, 0.4 GB, and one that did seven had 3)
    with concurrent.futures.ProcessPoolExecutor(int(os.environ.get('JOBS', len(os.sched_getaffinity(0)))), max_tasks_per_child=1) as pool:
        found = [pool.submit(shape_checks, i, shapes[i], cases, seed, up) for i, up in zip(own, uploads)] + [pool.submit(finds_spoilt, k, seed) for kind, k in mine if kind == 'fault']
        fails = sum(f.result() for f in found)
    print(f'FAILURES: {fails}; {len(own)} of {len(shapes)} throats and {len(mine) - len(own)} of {faults} faults to find, part {part} of {parts}, {time.time() - began:.0f} s')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main(sys.argv[1:]) else 0)
