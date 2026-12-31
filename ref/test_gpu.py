"""The shaders' geometry (godot/shaders/geo.gdshaderinc and zone.gdshaderinc) on a GPU, float32,
against float64: headless (EGL), as a compute shader, with the uniforms and the table the app itself
gives its shaders (app.py; what is in them: test_app.py), for PROFILES below: standard throats
and, for the floor, three other pairs of radii on the app's cylinder.
Every built-in sin and cos goes through the headset driver's range reduction
(diagnostics.glsl). The table is read by texelFetch and interpolated by the shader itself.
  sweep and length from a ray's origin: against quadrature of the integrals (ref/geo.py, exact);
  which way the eye sees a point, the first image (geo_see): rays shot by DOP853 from an eye to a
    point within its first half turn, the GPU given the point must find that ray (angle) and its
    length, no ray of its search coming out not finite; half of them launched within a hair to a
    third of a radian of the tangent, eyes also at the cylinder's end;
  every image (geo_see_image, the bodies' vertices): points along long rays shot by DOP853, eyes in
    and out of the zone, a third of them launched near the tangent and a third with b next to r_min,
    a tenth radial; a quarter of the points on the line through the eye and the centre (a turn of a
    whole number of pi, alpha 0 or pi exactly: the zone's meshes put vertices there);
    the image a point is of is the ray's turn in its plane up to there (j = 0, 1, 2... as turns
    alpha, 2 pi - alpha, 2 pi + alpha...), and the GPU given that image must find that ray
    (direction as a tangent vector at the eye) and its length; on the app's throat up to j >= 7;
  both also with a quarter of the search's rays made NaN: every vertex still a number, never the
    stand-in (the angular error under fault injection is diagnostic only);
  the paths by a body's table (zone_path_see, the zone bodies' vertices): eyes as above, bodies of
    the toys' sizes about the eye, across the cylinder's and the zone's ends and anywhere in the
    zone, the table's nodes worked out as the table's pass does (zone_path_frame, zone_path_at,
    zone_path_node); points along shot rays within the body's l, every image up to the last
    Renderer.ZONE_IMAGES draws: the direction within PATH_DIRECTION, the length as above, the
    direction the light comes in at the point (the lighting's) within PATH_ARRIVE;
  a ray's way out of the curved zone (geo_exit_rest and geo_exit_cyl, the nodes of the eye's table): rays from eyes in the flat universes
    and in the zone, half near the tangent and a quarter with b next to r_min on either side, against
    ref/geo.py's leave (the sweeps by quadrature; itself checked against DOP853 on some of them):
    whether it enters the zone, the universe it leaves into, where (the exit point's direction from
    the centre), its direction there and its length; then where that line meets the floor (z =
    -lift, as lens.gdshaderinc finds it) within gpu.floor_seen, beyond which the haze leaves nothing of
    it. Where the exit is ill-posed (the reference's own exit moves by more than half a limit, or
    into the other universe, as the launch turns by ALPHA_TOL: next to b = r_min and the photon
    sphere, a ray grazing the zone's ball), the GPU's exit must be the reference's for a launch
    within ALPHA_TOL (found by bisection on the turn);
  the same by the eye's table (geo_xt, each texel's of the background), on the same rays: its texels about
    each ray worked out as the table's pass does, the ray by the line between them;
  where a line of a half-surface leaves a body in the zone (zone_edge_ball, zone_edge_cube): lines
    in every direction from inner points of balls and cubes on the cylinder, the fillet, across the
    zone's edge and out of it, half-surfaces in every azimuth: the point on the body's surface
    (chord, a cube's largest slab) and on its line, the line's first way out (as float64 finds it,
    sampled and bisected);
  the zone bodies' meshes whole (balls zone_ball_vertex, cubes zone_cube.gdshaderinc's passes;
    MESHES), for eyes' axes through and beside the bodies: every vertex on its body; a ball's first
    and last columns' sections at its tips; a cube: every triangle (of area in the picture, not
    dropped) on one face of it (ON_FACE: none across an edge, the face's lighting another's), and
    every face covered (COVER points at random on each, each in a triangle on it in its own
    coordinates, or at a knot's two columns in (theta, alpha) round the axis within DIRECTION of
    one: no gap); and built round an axis no further than ZC_PUSH off the eye's; also for cubes
    the axis passes through or next to a corner, an edge or a face of (within a hundredth of a
    radian, and exactly), issue #147's four and issue #77's four; and that its axis is found to go through
    a cube wherever it does (zone_cube_axis);
    for all section part lengths, each row's two items, its fraction between them and its gap flag;
  the floor in the zone (geo_floor): first contact along DOP853 rays from both worlds, also
    shooting backwards from known tangencies on sharp and broad fillets, and from the floor's point nearest the centre; no
    ray that meets it is one of those an eye's row (zone_way.gdshaderinc) tells to be clear of it;
    and where on the throat a point of it is (geo_l_at);
  balls and cubes seen straight (geo_flat_vertex): positions in both flat sheets, including
    the winding in B, against the full frame of the body in float64;
  the gravity view's lines on the floor (look_grav_floor), at lengths from 0 to 80 m, the one where the field outside is 1 g everywhere among
    them, on every throat here, at heights with the floor under the throat, through it and over it, near and out to the horizon: each is where gravity crosses its level and as wide in
    pixels as any other, and there is nothing else;
  projection onto a ball (geo_onto, the chord): every vertex at chord distance radius, on the space.
See docs/geometry.md, «Точность» for coverage and exceptions. SKIP means inapplicable,
XFAIL a measured discrepancy on a particular input (ref/crease.py). FAIL and XPASS (an
unexpected fix) both exit nonzero.
Every number of godot/shaders as Godot writes it into the GLSL it compiles (14 decimals): the same
float32; the GPU here is given them so written.
Each throat's checks run in pieces, each in a process of its own (a GPU context and random draws
of its own, seeded by the throat and the piece), as many at once as there are cores, the longest
first; their lines come throat by throat. Exit status 1 on any failure.
   python3 ref/test_gpu.py [numbers profile images paths exit zone tail floor gravity]   (all, or those
                                                                             checks; -check: all but it)
With --seed N before them other random draws. A check has to hold on any of them. The known errors
at the crease are recorded on the default ones."""
from concurrent.futures import ProcessPoolExecutor
import copy
from functools import partial
import math
from itertools import product
import multiprocessing
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import in_flake  # noqa: F401 (first: into the flake's shell)
import numpy as np
import moderngl
from scipy import optimize
import app
import crease
from geo import Space, shoot, plane_rhs, app_profile, app_lift, leave
from gravity import Gravity
from inputs import APP, GODOT, LAYOUT, check_layout
from scipy import integrate

SHADERS = GODOT / 'shaders'
# Godot writes a shader's numbers into the GLSL it compiles as String::num does: 14 decimals, fewer
# above 10 (a smaller number comes out 0). Here the shaders' numbers are written so too, and the check
# 'numbers' wants every number of godot/shaders to stay the same float32 so written. Consume each
# comment or include path as one token: neither its numbers nor comment markers inside it count.
TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|"[^"\n]*"|'
                   r'(?<![\w.])(?P<number>(?:\d+\.\d*|\.\d+)(?:[eE][-+]?\d+)?|\d+[eE][-+]?\d+)(?![\w.])', re.S)


def godot_number(text):
    v = float(text)
    t = '%.*f' % (max(14 - (int(np.floor(np.log10(abs(v)))) if abs(v) > 10 else 0), 0), v)
    t = t.rstrip('0') if '.' in t else t + '.'
    return t + '0' if t.endswith('.') else t


def godot_literals(src):
    return TOKEN.sub(lambda m: godot_number(m[0]) if m['number'] else m[0], src)


# The long one is no whole number: float32 holds 41 itself, and what other lengths lose to rounding
# would not show.
STANDARD = {'the app': app_profile(), 'h = R': (3.0, 1.0, 1.0), 'crease, h < R': crease.PROFILE,
            'long, h = 40.685': (3.0, 40.685, 1.0)}
# Hold the cylinder length and random draws fixed while varying both radii.
PROFILES = STANDARD | {f'r = {r}, R = {R}': (r, R + APP['half_length_m'] - APP['fillet_radius_m'], R)
                       for r, R in [(4, 0.5), (1.5, 3.5), (0.8, 8)]}
LIFT = app_lift()           # the floor at z = -LIFT
# the limits: radians of sweep (with a share of the sweep for long rays round the photon sphere),
# radians of direction (the headset's pixel is about 1e-3: half a pixel 5e-4), metres; a ray's length
# only orders bodies in depth and hazes the floor: a share of it
SWEEP_ABS, SWEEP_REL = 5e-5, 1e-5
DIRECTION = 5e-4
LENGTH_REL = 1e-2
SPREAD = 0.1            # of how fast a ray's turn changes with b the eye's table may be off: a tenth of a texel at an arc's edge
SPREAD_EDGE = 2e-3      # radians, two pixels: nearer to where that has no bound it may be off by as much as two texels are wide
FLOOR_ABS, FLOOR_REL = 1e-3, 2e-3     # metres where a pixel's ray meets the floor, and a share of its way
ALPHA_TOL = 1e-5             # radians of launch (a hundredth of a pixel): an ill-posed exit is the GPU's
CHORD = 5e-5                 # metres off a body's surface (a ball's chord, a cube's slab)
IMAGE_S = 100.0              # m: the longest ray the images' points are taken along
IMAGE_J = 7                  # the app's throat: images up to at least this one
PATH_DIRECTION = 1e-4        # radians: a body's table (a tenth of the headset's pixel)
# radians: the direction light comes in at a body's point by its table (the lighting's only: its rim
# goes as (1 - n . ray)^3, 3/4 of a step of the ray at most, 2/255 of the colour at this)
PATH_ARRIVE = 1e-2
# a body's table's nodes (zone.gdshaderinc) and the images drawn of a body in the zone (renderer.gd)
ZONE_PL, ZONE_PQ = LAYOUT['ZONE_PL'], LAYOUT['ZONE_PQ']
ZONE_IMAGES = LAYOUT['ZONE_IMAGES']
TAIL_STRIPS = LAYOUT['TAIL_STRIPS']

HEADER = '''#version 430
layout(local_size_x=64) in;
uniform vec4 g_prof; uniform vec4 g_prof2; uniform vec4 g_tabx; uniform sampler2D g_tab; uniform float g_lift;
uniform float g_beta;
uniform sampler2DArray g_paths;     // a body's table (mode 12), slot 0, one eye
layout(std430, binding=0) buffer In { vec4 inp[]; };
layout(std430, binding=1) buffer Out { vec4 outp[]; };
uniform int mode;
uniform int in_per;         // vec4s in and out per case
uniform int out_per;
'''

KERNEL = '''
// a ray's way across the zone as the eye's table's nodes have it: (its turn, its length, 1 if it goes on into the other universe), as geo_xt_way gives it by the table
vec3 exit_way(float le, vec3 eye, float b, float sigma, float gap, bool outward) {
	return vec3(geo_exit_rest(le, eye, b, sigma, gap, outward) + geo_exit_mc(le, outward) * geo_exit_cyl(b, sigma), !outward && sigma < g_prof2.y ? 1.0 : 0.0);
}
void main() {
	int i = int(gl_GlobalInvocationID.x);
	int I = in_per * i, O = out_per * i;
	vec4 a = inp[I], c = inp[I + 1];
	if (mode == 0) {            // a = (b, |l|, b - rho0, r - b): (psi, len) from the origin
		vec2 sweep = geo_from_origin(a.x, geo_sigma(a.z), a.y, a.w);
		outp[O] = vec4(sweep, 0.0, 0.0);
	} else if (mode == 1) {     // Read constants from the compiled shader, including constant expressions.
		outp[O] = vec4(LOOK_HAZE, ZC_PUSH, ZC_ITEMS, ZC_PARTS);
		outp[O + 1] = vec4(sin (a.x), cos /* built-in */ (a.y), GEO_ITERS, GEO_SPARE);
		#include_layout_probe
	} else if (mode == 2) {     // a = (eye l, n), c = (point l, n): direction, search as in mode 6
		float len, fell; vec4 arr;
		vec4 d = geo_see(a.x, a.yzw, c.x, c.yzw, len, arr, fell);
		outp[O] = vec4(d.x, length(d.yzw), len, 0.0);
		outp[O + 1] = vec4(0.0, fell, ref_rays, ref_injected);
	} else if (mode == 5 || mode == 10) {   // a = (eye l, n), c = a ray (tangent vector there): (hit, sheet, way,
		// the way to the floor or -1), pos, dir, the floor's point; the eye's numbers as SpaceEyes
		// works them out, the floor along the line out as lens.gdshaderinc finds it. 10: the way across
		// by the eye's table (geo_xt), its texels k and k + 1 worked out here as foveation's table pass
		// works them out; and 1 in the floor's point's .w if the ray's cell is good (geo_xt_good), and in pos's how much more it turns a metre of b on (geo_xt_spread)
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		float ca, sa, b, gap, sigma;
		vec3 t;
		bool hit = geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma);
		float sheet = a.x < 0.0 ? -1.0 : 1.0, way = 0.0, took = 0.0, spread = 0.0;
		vec3 pos = eye.x * a.yzw, dir = ca * a.yzw + sa * t;
		if (hit) {
			bool outw = ca >= 0.0;
			vec3 w;
			if (mode == 5) {
				w = exit_way(al, eye, b, sigma, gap, outw);
			} else {
				vec2 xr = geo_xt_range(al, eye);
				int k;
				float x = geo_xt_place(al, b, gap, sigma, xr, k);
				vec4 ta = geo_xt_texel(al, eye, outw, xr, k), tc = geo_xt_texel(al, eye, outw, xr, k + 1);
				took = ta.w;
				w = geo_xt_way(ta, tc, x, al, b, sigma, outw);
				spread = geo_xt_spread(ta, tc, al, b, gap, sigma, outw);
			}
			if (w.z > 0.5) sheet = -sheet;
			geo_exit_at(a.yzw, t, b, w.x, pos, dir);
			way = w.y;
		}
		float ft = dir.z < 0.0 ? (-g_lift - pos.z) / dir.z : -1.0;
		outp[O] = vec4(hit ? 1.0 : 0.0, sheet, way, ft < 0.0 ? -1.0 : way + ft);
		outp[O + 1] = vec4(pos, spread);
		outp[O + 2] = vec4(dir, 0.0);
		outp[O + 3] = vec4(pos.xy + max(ft, 0.0) * dir.xy, 0.0, took);
	} else if (mode == 6) {     // a = (eye l, n), c = (point l, n), (t, alpha), (image): the direction, (len, fell)
		vec4 e = inp[I + 2];
		float len, fell; vec4 arr;
		vec4 d = geo_see_image(a.x, a.yzw, c.x, c.yzw, e.xyz, e.w, int(inp[I + 3].x), len, arr, fell);
		outp[O] = d;
		outp[O + 1] = vec4(len, fell, ref_rays, ref_injected);
	} else if (mode == 11) {    // a = (eye l, n), c = a table's frame, (node i, k): the node
		vec2 at = zone_path_at(c, int(inp[I + 2].x), int(inp[I + 2].y));
		outp[O] = zone_path_node(a.x, a.yzw, at.x, at.y);
	} else if (mode == 12) {    // a = (eye l, n), c = (point l, n), (t, alpha), (image): by g_paths, the direction, (len, fell), arrive
		vec4 e = inp[I + 2];
		float len, fell; vec4 arr;
		vec4 d = zone_path_see(g_paths, 0, 0, a.x, a.yzw, c.x, c.yzw, e.xyz, e.w, int(inp[I + 3].x), len, arr, fell);
		outp[O] = d;
		outp[O + 1] = vec4(len, fell, 0.0, 0.0);
		outp[O + 2] = arr;
	} else if (mode == 13) {    // a = a body's centre, c = (reach, psi_max): its table's frame
		outp[O] = zone_path_frame(a, c.x, c.y);
	} else if (mode == 15) {    // a = (eye l, n), c = a ray there, C, E1, E2, (size, 1 a cube, psi_min): the
		// tail's first way into the body (zone_tail.gdshaderinc): (hit, y, psi, len), its point, (its
		// stretch, the band's least and greatest angle off the inward radial, 1 if a tail ray), (the
		// ray's sigma as the GPU has it)
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		vec4 e = inp[I + 5];
		TailRay z;
		TailBody q = tail_body(e.y > 0.5, inp[I + 2], inp[I + 3], inp[I + 4], e.x);
		bool ray = tail_ray(a.x, eye, a.yzw, c, e.z, true, z);
		float y = 0.0, ang = 0.0, psi = 0.0;
		int on = 0;
		bool hit = ray && tail_meet(z, q, e.z, -1e9, 1e9, true, y, ang, psi, on);
		vec4 P = vec4(0.0), arr = vec4(0.0);
		float len = 0.0;
		if (hit) tail_hit(z, y, ang, on, P, arr, len);
		vec2 band = tail_band(a.x, eye, q, e.z);
		outp[O] = vec4(hit ? 1.0 : 0.0, y, psi, len);
		outp[O + 1] = P;
		outp[O + 2] = vec4(float(on), band, ray ? 1.0 : 0.0);
		outp[O + 3] = vec4(z.sigma, 0.0, 0.0, 0.0);
	} else if (mode == 16) {    // as mode 15, and (the first copy, the last, 1 if past the zone too): the
		// tail looked for among those copies only (a strip's, the band's past the strips: tail_meet),
		// (hit, y, psi, len); the body's strips (tail_strips): (n0 each side, 1 if on, 1 if outward),
		// (the sectors' half width, how many strips are drawn each side: tail_apart, 0), then strip k's
		// (side 0's least and greatest, side 1's), k from 0 to TAIL_STRIPS, as zone_sections' IMAGES
		// and PATHS passes work them out
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		vec4 e = inp[I + 5], g = inp[I + 6];
		TailRay z;
		TailBody q = tail_body(e.y > 0.5, inp[I + 2], inp[I + 3], inp[I + 4], e.x);
		bool far = g.z > 0.5;
		bool ray = tail_ray(a.x, eye, a.yzw, c, e.z, far, z);
		float y = 0.0, ang = 0.0, psi = 0.0;
		int on = 0;
		bool hit = ray && tail_meet(z, q, e.z, g.x, g.y, far, y, ang, psi, on);
		vec4 P = vec4(0.0), arr = vec4(0.0);
		float len = 0.0;
		if (hit) tail_hit(z, y, ang, on, P, arr, len);
		outp[O] = vec4(hit ? 1.0 : 0.0, y, psi, len);
		vec3 u;
		float half_w = tail_sector(a.yzw, q, u);
		TailStrips ts = tail_strips(a.x, eye, a.yzw, q, half_w, e.z);
		outp[O + 1] = vec4(ts.n0, ts.on ? 1.0 : 0.0, ts.outward ? 1.0 : 0.0);
		vec2 sa[TAIL_STRIPS + 1], sb[TAIL_STRIPS + 1];
		for (int k = 0; k <= TAIL_STRIPS; k++) {
			vec4 v = ts.on ? vec4(tail_strip(ts, eye, 0, float(k)), half_w < GEO_PI ? tail_strip(ts, eye, 1, float(k)) : vec2(0.0)) : vec4(0.0);
			outp[O + 3 + k] = v;
			sa[k] = v.xy;
			sb[k] = v.zw;
		}
		outp[O + 2] = vec4(half_w, float(tail_apart(sa)), float(tail_apart(sb)), 0.0);
	} else if (mode == 19) {    // a = (eye l, n), c = a ray there: the floor before the ray leaves the zone
		// (geo_floor): (0 none, 1 in the zone, 2 before it; psi, l, way), (r, wd, exit sheet or 0, turn)
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		float ca, sa, b, gap, sigma;
		vec3 t;
		bool hit = geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma);
		GeoFloor f;
		f.psi = 0.0; f.l = 0.0; f.way = 0.0; f.r = 0.0; f.wd = 0.0;
		int code = 0;
		float turn = 0.0, sheet = 0.0;
		if (hit) {
			vec3 way = exit_way(al, eye, b, sigma, gap, ca >= 0.0);
			turn = way.x;
			sheet = (a.x < 0.0 ? -1.0 : 1.0) * (way.z > 0.5 ? -1.0 : 1.0);
			code = geo_floor(a.x, eye, a.yzw, t, ca, sa, b, gap, sigma, turn, f);
		}
		outp[O] = vec4(float(code), f.psi, f.l, f.way);
		outp[O + 1] = vec4(f.r, f.wd, sheet, turn);
	} else if (mode == 20) {    // a = (eye l, n), c = a ray there: (geo_floor's code, 1 if the eye's row (foveation's
		// CLEAR) has it clear of the floor all through the zone; the way, the ray's plane's z)
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		float ca, sa, b, gap, sigma;
		vec3 t;
		outp[O] = vec4(-1.0);
		if (geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma)) {
			GeoFloor f;
			int code = geo_floor(a.x, eye, a.yzw, t, ca, sa, b, gap, sigma, exit_way(al, eye, b, sigma, gap, ca >= 0.0).x, f);
			float wide = GEO_PI / CLEAR_BINS.0, k = floor(geo_atan2(sa, ca) / wide);
			vec2 clear = zone_span_clear(zone_chi_clear(a.x, eye, a.yzw, k * wide, 0, 1), zone_chi_clear(a.x, eye, a.yzw, min((k + 1.0) * wide, GEO_PI), 0, 1), a.w);
			outp[O] = vec4(float(code), t.z > clear.x && t.z < clear.y ? 1.0 : 0.0, f.way, t.z);
		}
	} else if (mode == 22) {    // a = (r, wd): the |l| there (geo_l_at)
		outp[O] = vec4(geo_l_at(a.x, a.y));
	} else if (mode == 9) {     // a = (u, v), c = (en, size), C: a ball's node (l, alpha), t
		vec3 t;
		vec4 col = zone_ball_column(a.x, c.xyz, inp[I + 2], c.w, t);
		vec2 p = zone_ball_vertex(a.y, col, c.xyz, t, inp[I + 2], c.w);
		outp[O] = vec4(p, 0.0, 0.0);
		outp[O + 1] = vec4(t, 0.0);
	} else if (mode == 14) {    // a = (column, columns, rows), c = (en, size), C, E1, E2, E3: a cube's column,
		// each of its nodes (l, alpha, 1 if killed, 1 if not a number), (t, its span), as zone_sections'
		// cube passes work them out, here all in one invocation; then (the axis it is built round, the
		// column's side of a knot: zc_side), the column's t
		vec4 C = inp[I + 2];
		ZCube q = zc_cube(C, inp[I + 3], inp[I + 4], inp[I + 5], geo_normal(C), c.w, c.xyz);
		vec4 near[12];
		vec2 ends[12];
		for (int e = 0; e < 12; e++) near[e] = zc_edge_near(q, e, ends[e]);
		ZAxis ax = zc_axis(q, near, ends);
		bool turned = ax.en != q.en;
		q = zc_cube(C, inp[I + 3], inp[I + 4], inp[I + 5], geo_normal(C), c.w, ax.en);
		ZPieces pcs;
		for (int e = 0; e < 12; e++) {
			vec3 pu[ZC_PIECES], pt[ZC_PIECES];
			vec2 en_;
			if (turned) near[e] = zc_edge_near(q, e, en_);
			pcs.n[e] = zc_pieces(q, e, near[e], pu, pt);
			for (int k = 0; k < ZC_PIECES; k++) {
				pcs.u[e * ZC_PIECES + k] = pu[k];
				pcs.t[e * ZC_PIECES + k] = pt[k];
			}
		}
		float th0 = ax.rnd ? 0.0 : geo_atan2(dot(C.xyz, q.a2), dot(C.xyz, q.a1));
		float kn[ZC_KNOTS];
		int nk = zc_knots(pcs, ax.rnd, th0, kn);
		vec3 col = zc_column(a.x, a.y, kn, nk, ax.rnd, th0);
		ZSeq sq = zc_sequence(q, pcs, ax, col.y);
		vec3 m;
		vec3 t = zc_t(q, col.x, m);
		vec2 pos[ZC_ITEMS];
		int ne = 0;
		for (int j = 0; j < ZC_PARTS; j++) {
			if (j < sq.k) ne += sq.n[j];
		}
		for (int j = 0; j < ZC_ITEMS; j++) pos[j] = j < ne ? zc_item(q, pcs, ax, sq.id[j], col.x, t, m) : vec2(0.0);
		for (int r = 0; r <= int(a.z); r++) {
			bool kill;
			float f;
			int j = zc_row(r, int(a.z), ivec4(sq.k, sq.n[0], sq.n[1], sq.n[2]), f, kill);
			vec2 p = zc_between(q, pos[j], pos[j + 1], f, sq.k == 0 ? -1 : sq.face[j], t, m);
			vec3 own = t;
			bool none = !geo_finite(p.x + p.y);
			if (!none) p = zc_on_cube(q, p, t, own);
			outp[O + 2 * r] = vec4(p, kill ? 1.0 : 0.0, none ? 1.0 : 0.0);
			outp[O + 2 * r + 1] = vec4(own, col.z);
		}
		float th_prev = a.x > 0.0 ? zc_column(a.x - 1.0, a.y, kn, nk, ax.rnd, th0).x : 0.0;
		float th_next = a.x < a.y ? zc_column(a.x + 1.0, a.y, kn, nk, ax.rnd, th0).x : 0.0;
		outp[O + 2 * int(a.z) + 2] = vec4(ax.en, zc_side(a.x, a.y, ax.rnd, th_prev, col.x, th_next));
		outp[O + 2 * int(a.z) + 3] = vec4(t, 0.0);
	} else if (mode == 7 || mode == 8) {    // a = (l0, al0, dl, dal), c = (en, size), t, C, E1, E2, E3: (l, alpha)
		vec4 e = inp[I + 2], C = inp[I + 3];
		vec2 p = mode == 7 ? zone_edge_ball(a.x, a.y, a.z, a.w, c.xyz, e.xyz, C, c.w)
				: zone_edge_cube(a.x, a.y, a.z, a.w, c.xyz, e.xyz, C, inp[I + 4], inp[I + 5], inp[I + 6], c.w);
		outp[O] = vec4(p, 0.0, 0.0);
	} else if (mode == 17) {    // a = centre, c = (mesh vertex, size), E1, E2: a flat body's vertex
		vec4 E3;
		outp[O] = geo_flat_vertex(a, inp[I + 2], inp[I + 3], c.xyz, c.w, E3);
	} else if (mode == 18) {    // a = section's part counts, c = row, rows
		float f;
		bool kill;
		int j = zc_row(int(c.x), int(c.y), ivec4(a), f, kill);
		outp[O] = vec4(float(j), f, float(kill), 0.0);
	} else if (mode == 21) {    // a = a cube's centre, c = (en, size), E1, E2, E3: the axis's point deepest in it and where it goes in and
		// out, as zc_axis asks for them
		vec3 nn, a1 = normalize(cross(c.xyz, abs(c.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
		float ce = dot(a.xyz, c.xyz);
		float al0 = ce >= 0.0 ? 0.0 : GEO_PI;
		vec2 deep = zone_cube_axis(geo_l_of(vec4(ce * c.xyz, a.w), nn), al0, c.xyz, a1, a, inp[I + 2], inp[I + 3], inp[I + 4], c.w);
		outp[O] = vec4(deep, zone_edge_cube(deep.x, al0, 1.0, 0.0, c.xyz, a1, a, inp[I + 2], inp[I + 3], inp[I + 4], c.w).x,
				zone_edge_cube(deep.x, al0, -1.0, 0.0, c.xyz, a1, a, inp[I + 2], inp[I + 3], inp[I + 4], c.w).x);
	} else if (mode == 4) {     // a = a ball's centre, c = (direction in its tangent frame, radius): projected point
		vec4 N = geo_normal(a);
		vec4 e1 = vec4(0.0, 0.0, 0.0, 1.0) - N.w * N;
		if (length(e1) < 0.5) e1 = vec4(0.0, 1.0, 0.0, 0.0) - N.y * N;
		e1 = normalize(e1);
		vec4 e2 = vec4(0.0, 1.0, 0.0, 0.0) - N.y * N; e2 -= dot(e2, e1) * e1;
		if (length(e2) < 0.5) { e2 = vec4(1.0, 0.0, 0.0, 0.0) - N.x * N; e2 -= dot(e2, e1) * e1; }
		e2 = normalize(e2);
		vec4 x = c.w * (c.x * e1 + c.y * e2 + c.z * -geo_cross4(e1, e2, N));
		vec4 P = geo_onto(a + x, N);
		for (int k = 0; k < 2; k++) {
			float cc = dot(P - a, N);
			P = geo_onto(a + x * (sqrt(max(c.w * c.w - cc * cc, 0.0)) / c.w), N);
		}
		outp[O] = P;
	}
}'''


def shader_source(*, faults=False, shaders=SHADERS):
    files = ('layout', 'geo', 'look', 'zone', 'zone_cube', 'zone_tail', 'zone_way')
    geometry = '\n'.join((shaders / f'{name}.gdshaderinc').read_text() for name in files)
    diagnostic = Path(__file__).with_name('diagnostics.glsl').read_text()
    # Ask for every name in the CPU layout. Only the shader supplies the values.
    probe = '\n'.join(f'outp[O + {2 + i // 4}][{i % 4}] = float({name});' for i, name in enumerate(LAYOUT))
    bins = re.search(r'const CLEAR_BINS := (\d+)', (SHADERS.parent / 'foveation.gd').read_text())[1]
    kernel = KERNEL.replace('#include_layout_probe', probe).replace('CLEAR_BINS', bins)
    return '\n'.join((HEADER, '#define REF_NAN' if faults else '', diagnostic, godot_literals(geometry), kernel))


class Gpu:
    """The shaders of throat S with uploads, what the app gives them for it (app.uploads)."""
    def __init__(self, ctx, S, uploads, *, faults=False, shaders=SHADERS):
        self.ctx = ctx
        p = self.prog = ctx.compute_shader(shader_source(faults=faults, shaders=shaders))
        p['g_tab'] = 0
        p['g_paths'] = 1           # a unit of its own: two samplers of different types on one unit stop the run
        for name in ('g_prof', 'g_prof2', 'g_lift', 'g_tabx'):
            p[name] = uploads[name]
        height, width, channels = uploads['g_tab'].shape
        self.tex = ctx.texture((width, height), channels, dtype='f4', data=uploads['g_tab'].tobytes())
        self.tex.filter = (moderngl.NEAREST, moderngl.NEAREST)
        self.tex.repeat_x = self.tex.repeat_y = False
        self._probe()

    def _probe(self):
        # For Turnip, 1e-8 rad disappears on adding 1/2, and 2^26 / (2 pi)
        # has no fractional bits left, so the two reduced angles are 0 and -pi.
        values = self.run(1, [[1e-8, 2**26, 0, 0, 0, 0, 0, 0]], out_per=2 + (len(LAYOUT) + 3) // 4)
        limits, trig = values[:2]
        if not np.array_equal(trig[:2], [0, -1]):
            raise RuntimeError(f'Turnip sin/cos reduction inactive: got {trig[:2]}, expected [0, -1]')
        compiled = dict(zip(LAYOUT, values[2:].ravel().tolist()))
        if compiled != LAYOUT:
            raise RuntimeError(f'compiled layout {compiled} differs from inputs.json {LAYOUT}; run python3 ref/inputs.py')
        check_layout(LAYOUT)
        # Where haze leaves less than half an 8-bit step of the floor's colour, its position is invisible.
        self.floor_seen = float(limits[0]) * np.log(2 * 255)
        self.zc_push = float(limits[1])
        self.zc_items, self.zc_parts = map(int, limits[2:])
        self.iters, self.spare = map(int, trig[2:])

    def run(self, mode, rows, in_per=2, out_per=1, paths=None):
        """paths: a body's table, (ZONE_PL, ZONE_PQ + 1, 4) float32, as g_paths (mode 12)."""
        if mode not in range(23):
            raise ValueError(f'unknown GPU mode {mode!r}')
        if paths is not None:
            self.paths = self.ctx.texture_array((ZONE_PQ + 1, ZONE_PL, 1), 4, dtype='f4', data=np.ascontiguousarray(paths, 'f4').tobytes())
            self.paths.filter = (moderngl.NEAREST, moderngl.NEAREST)
            self.paths.use(1)
        rows = np.asarray(rows, 'f4').reshape(-1, 4 * in_per)
        n = len(rows)
        rows = np.vstack([rows, np.zeros(((-n) % 64, 4 * in_per), 'f4')])
        bi = self.ctx.buffer(rows.tobytes())
        bo = self.ctx.buffer(reserve=len(rows) * 16 * out_per)
        bi.bind_to_storage_buffer(0)
        bo.bind_to_storage_buffer(1)
        self.tex.use(0)
        self.prog['mode'] = mode
        self.prog['in_per'] = in_per
        self.prog['out_per'] = out_per
        self.prog.run(len(rows) // 64)
        return np.frombuffer(bo.read(), 'f4').reshape(-1, 4)[:n * out_per]


def unit(v):
    return v / np.linalg.norm(v)


def angle(a, b):
    """The angle between two vectors (any length), exact for small ones."""
    a, b = np.asarray(a, float), np.asarray(b, float)
    c = a @ b
    if len(a) == 3:
        s = np.linalg.norm(np.cross(a, b))
    else:
        s = np.sqrt(max((a @ a) * (b @ b) - c * c, 0.0))
    return float(np.arctan2(s, c))


def frame(rng):
    """A random unit en and a unit t orthogonal to it."""
    en = unit(rng.normal(size=3))
    t = rng.normal(size=3)
    return en, unit(t - np.dot(t, en) * en)


def check(name, ok, detail):
    print(('PASS ' if ok else 'FAIL ') + name + '  ' + detail, flush=True)
    return ok


def check_samples(name, metrics, errors, inputs, known, issue, describe, detail=''):
    """Apply the ordinary limits first. Only the recorded input AND metric can be an XFAIL.
    A missing example, a larger error or an unexpected fix all require reviewing the baseline."""
    labels, limits = zip(*metrics)
    errors = np.asarray(errors, float)
    if not len(errors):
        print(f'FAIL {name}: no samples')
        return 1
    bad = ~np.isfinite(errors) | (errors > limits)
    link = f'https://github.com/pomid0rko0/steam-frame-wromhole/issues/{issue}'
    expected = np.zeros_like(errors)
    fails = 0
    for i, (key, *measurements) in known.items():
        if i >= len(errors) or crease.fingerprint(inputs(i)) != key:
            print(f'FAIL {name}: sample {i} missing or changed  {link}')
            fails += 1
        else:
            expected[i] = measurements
    recorded = expected > 0
    fixed = recorded & ~bad
    # Round deltas so a sub-microradian drift has the same effect on either
    # side of a rounding boundary. Counts are integers and stay exact.
    grew = np.round(errors - expected, 6) > 0
    worse = bad & (~recorded | ~np.isfinite(errors) | grew)
    known_bad = bad & ~worse
    clean = ~(bad | recorded).any(axis=1)
    if clean.any():
        maxima = ', '.join(f'{label} {x:.3g}' for label, x in zip(labels, errors[clean].max(axis=0)))
        print(f'PASS {name}: {clean.sum()}/{len(errors)} samples within limits  max {maxima}{detail}')
    if known_bad.any():
        print(f'XFAIL {name}: {known_bad.any(axis=1).sum()}/{len(errors)} samples  {link}')
        for j, (label, limit) in enumerate(metrics):
            idx = np.flatnonzero(known_bad[:, j])
            if len(idx):
                k = idx[errors[idx, j].argmax()]
                print(f'    {label}: {len(idx)} affected, worst {errors[k, j]:.12g} '
                      f'(limit {limit:g}, recorded {expected[k, j]:.12g}, sample {k})')
                if len(idx) > 1:
                    for start in range(0, len(idx), 6):
                        print('      ' + ', '.join(f'{i}={errors[i, j]:.8g}' for i in idx[start:start + 6]))
    for status, mask in [('FAIL', worse), ('XPASS', fixed)]:
        indices = np.flatnonzero(mask.any(axis=1))
        if not len(indices):
            continue
        fails += 1
        ref = f'  {link}' if (recorded & mask).any() else ''
        print(f'{status} {name}: {len(indices)}/{len(errors)} samples{ref}')
        for i in indices[:8]:
            what = []
            for j in np.flatnonzero(mask[i]):
                baseline = f', recorded {expected[i, j]:.12g}' if recorded[i, j] else ''
                what.append(f'{labels[j]} {errors[i, j]:.12g} (limit {limits[j]:g}{baseline})')
            print(f'    sample {i}, {", ".join(what)}  {describe(i)}')
    return fails


def search_trials(gpu, trials, clean=None):
    """Compare the counts and the solver's own 'fell' to the expected injections,
    including early exits, retries and paths with no search."""
    fell, rays, injected = trials.T
    if not (np.isfinite(trials).all() and (rays >= 0).all() and (rays > 0).any()
            and (rays <= gpu.iters + gpu.spare).all() and np.isin(fell, (0, 0.5, 1)).all()):
        raise RuntimeError('missing or invalid ray search counter')
    if clean is None:
        if injected.any():
            raise RuntimeError('unexpected NaN injection in the clean shader')
    else:
        # PCG hash in diagnostics.glsl, computed here for the attempted rays only.
        i = np.arange(gpu.iters + gpu.spare, dtype=np.uint32)
        v = 16 * np.arange(len(rays), dtype=np.uint32)[:, None] + i
        s = v * 747796405 + 2891336453
        w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737
        expected = (((w >> 22) ^ w) % 4 == 0) & (i < rays[:, None])
        if not np.array_equal(clean > 0, rays > 0):
            raise RuntimeError('NaN injection changed which points entered the search')
        if (not injected.any() or not np.array_equal(injected, expected.sum(axis=1))
                or not np.array_equal(fell > 0, injected > 0)):
            raise RuntimeError('the solver did not report the expected NaN injections')
        print(f'    NaN injection: {int(injected.sum())} of {int(rays.sum())} trials, {(fell > 0).sum()} searches affected')
    return rays, fell


def sweep_check(name, S, gpu, rng):
    # sweep and length from the origin; b as float32 has it, b - rho0 and r - b as the shaders
    # carry them, exact (geo_dr, geo_sigma); any number of turns
    rows, ref = [], []
    while len(rows) < 1500:
        b = float(np.float32(rng.uniform(0, S.Rout * 1.3)))
        lo = 0.0 if b < S.rmin else S.l_turn(b)
        l = lo + rng.uniform(0, 1) ** 2 * 12
        e = S.sweep(b, l)
        if not np.all(np.isfinite(e)):
            continue
        rows.append([b, l, b - S.rho0, float(S.r(l)) - b, 0, 0, 0, 0]); ref.append(e)
    o = gpu.run(0, rows)[:, :2]; ref = np.array(ref)
    err = np.abs(o[:, 0] - ref[:, 0]) / (SWEEP_ABS + SWEEP_REL * np.abs(ref[:, 0]))
    lerr = np.abs(o[:, 1] - ref[:, 1]) / (1e-3 + LENGTH_REL * ref[:, 1])
    return int(not check(f'{name}: sweep from the origin', err.max() <= 1 and lerr.max() <= 1,
                         f'worst {err.max():.2f} of the limit, length {lerr.max():.2f} (1500 rays, turns up to {ref[:, 0].max():.0f} rad)'))


def profile_checks(name, S, gpu, gpu_nan, rng):
    fails = sweep_check(name, S, gpu, rng)
    # which way the eye sees a point, the first image
    rows, cases = [], []
    places = eye_places(S)
    while len(rows) < 1200:
        el = eye_at(places, rng)
        alpha = launch(rng, len(rows) % 2)
        s = rng.choice([rng.uniform(0.05, 0.6), rng.uniform(0.6, 4), rng.uniform(4, 30)])
        sol = shoot(S, el, alpha, smax=s)
        lp, vl, phi = sol.y[:, -1]
        if phi > 0.93 * np.pi:
            continue
        en, t = frame(rng)
        rows.append([el, *en, lp, *(np.cos(phi) * en + np.sin(phi) * t)]); cases.append((el, alpha, s, phi))
    result = gpu.run(2, rows, out_per=2)
    o = result[0::2]
    derr, lerr = [], []
    for (el, alpha, s, phi), g in zip(cases, o):
        derr.append(abs(np.arctan2(g[1], g[0] * (1 if el >= 0 else -1)) - alpha))
        lerr.append(abs(g[2] - s) / (1e-3 + LENGTH_REL * s))
    rays, bad = search_trials(gpu, result[1::2, 1:])
    fell = np.count_nonzero(bad)
    searched = rays[rays > 0]
    fails += not check(f'{name}: which way the eye sees a point (geo_see)', max(derr) <= DIRECTION and max(lerr) <= 1 and fell == 0,
                       f'direction off by {max(derr):.1e} rad at most (median {np.median(derr):.0e}), length {max(lerr):.2f} of the limit, {fell} with a ray not finite (1200 points; '
                       f'{len(searched)} searched, in {searched.mean():.1f} rays on average, {int(searched.max())} at most)')
    result = gpu_nan.run(2, rows, out_per=2)
    o = result[0::2]
    derr = np.array([abs(np.arctan2(g[1], g[0] * (1 if el >= 0 else -1)) - alpha) for (el, alpha, s, phi), g in zip(cases, o)])
    _, bad = search_trials(gpu_nan, result[1::2, 1:], rays)
    stand_in = np.count_nonzero(bad == 1)
    nan = int((~np.isfinite(o[:, :3]).all(1)).sum())
    fails += not check(f'{name}: the same, a quarter of the search\'s rays made NaN', nan == 0 and stand_in == 0,
                       f'{nan} not a number, {stand_in} by the stand-in; direction then off by {np.nanmax(derr):.1e} rad at most (median {np.nanmedian(derr):.0e})')
    # A ball projected onto the space along its normal, including in the curved zone.
    # Keep the draws used by flat_checks when this whole check was off. Fill the
    # old |l| < 0.5 gap separately, including on the smooth h = R throat.
    if S.th0 > 0:
        rng = copy.deepcopy(rng)
    extra_rng = rng.spawn(1)[0]
    target = crease.matches(S)
    rows = [crease.BALL] if target else []
    for k in range(400):
        l = rng.uniform(-S.L - 2, S.L + 2)
        r = extra_rng if S.Lc == 0 and abs(l) < 0.5 else rng
        n = unit(r.normal(size=3)); n[2] = abs(n[2])
        C = np.r_[float(S.r(l)) * n, float(S.w(l))]
        m = unit(r.normal(size=3))
        radius = r.uniform(0.05, 0.4)
        rows.append([*C, *m, radius])
    label = f'{name}: a ball projected by geo_onto'
    # Measure the actual point in float64, without asking the shader for its own SDF.
    P = gpu.run(4, rows).astype(float)
    rows = np.array(rows)
    chord = np.abs(np.linalg.norm(P - rows[:, :4], axis=1) - rows[:, 7])
    l = np.array([l_of(S, p) for p in P])
    surface = np.hypot(np.linalg.norm(P[:, :3], axis=1) - S.r(l), P[:, 3] - S.w(l))
    fails += check_samples(label, [('chord m', CHORD), ('surface m', CHORD)], np.c_[chord, surface],
                           lambda i: rows[i], crease.PROJECTION if target else {}, 118,
                           lambda i: f'centre, direction, radius {rows[i]}')
    return fails


def flat_checks(name, S, gpu, rng):
    """The renderer sends only two axes. Keep all three for the reference, with B mirrored."""
    rows, expected = [], []
    for side in (-1, 1):
        for cube in (False, True):
            for i in range(100):
                axes, _ = np.linalg.qr(rng.normal(size=(3, 3)))
                axes[:, 0] *= side * np.sign(np.linalg.det(axes))
                v = rng.choice([-1., 1.], 3) if cube else unit(rng.normal(size=3))
                size = rng.uniform(0.05, 0.4)
                reach = size * np.sqrt(3) if cube else size
                # Include bodies just touching the boundary of the curved zone.
                C = unit(rng.normal(size=3)) * (S.Rout + reach + (rng.uniform(0, 10) if i % 2 else 0))
                rows.append([*C, side * S.h, *v, size, *axes[0], 0., *axes[1], 0.])
                expected.append([*(C + size * (v @ axes)), side * S.h])
    out = gpu.run(17, rows, in_per=4)
    err = np.linalg.norm(out - expected, axis=1).max()
    return int(not check(f'{name}: direct ball and cube vertices in A and B', err <= CHORD,
                         f'position off by {err:.1e} m at most ({len(rows)} vertices)'))


def eye_places(S):
    """Where the eye stands, (l, spread): on the cylinder if there is one, and at its end; without one,
    off l = 0, the photon sphere's point or the crease (an eye a hair from either is not checked);
    the fillet, its end, the flat universes."""
    places = [(0.0, 0.1), (0.5, 0.1), (S.Lc - 0.1, 0.1), (S.Lc, 0.01), (-S.Lc, 0.01)] if S.Lc > 0 else [(0.3, 0.1), (-0.4, 0.1)]
    return places + [(0.5 * (S.Lc + S.L), 0.1), (S.L - 0.05, 0.1), (S.L + 0.5, 0.1), (S.L + 5, 0.1),
                     (-0.5 * (S.Lc + S.L), 0.1), (-(S.L + 1), 0.1), (25.0, 0.1)]


def eye_at(places, rng):
    c, w = places[rng.integers(len(places))]
    return c + rng.uniform(-w, w)


def launch(rng, near_tangent):
    """A launch angle from the outward radial direction: any, or within 1e-6 to 0.3 rad of the tangent."""
    if near_tangent:
        return 0.5 * np.pi + rng.choice([-1, 1]) * 10 ** rng.uniform(-6, -0.5)
    return rng.uniform(0, np.pi)


def launch_rmin(S, re, rng):
    """A launch angle whose b is 1e-7 to 1e-1 of r_min off it, either side, out (a third) or in; None
    from an eye at r_min."""
    b = S.rmin * (1 + rng.choice([-1, 1]) * 10 ** rng.uniform(-7, -1))
    if b >= re:
        return None
    a = np.arcsin(b / re)
    return a if rng.uniform() < 1 / 3 else np.pi - a


def image_of(phi):
    """The image a turn phi >= 0 in the plane reaches: (j, alpha, the plane's side: +1 toward t, -1)."""
    k = np.floor(phi / (2 * np.pi))
    a = phi - 2 * np.pi * k
    return (int(2 * k), a, 1.0) if a <= np.pi else (int(2 * k) + 1, 2 * np.pi - a, -1.0)


def image_checks(name, S, gpu, gpu_nan, rng):
    """Every image: points along long shot rays, each of the image its turn makes it."""
    fails = 0
    places = eye_places(S)

    def far(s, y):
        return abs(y[0]) - (S.L + 30.0)
    far.terminal, far.direction = True, 1
    rows, cases = [], []
    shots = 0
    while len(rows) < 1200:
        el = float(np.float32(eye_at(places, rng)))
        side = 1.0 if el >= 0 else -1.0
        kind = shots % 3
        radial = shots % 10 == 9
        shots += 1
        alpha = launch_rmin(S, float(S.r(el)), rng) if kind == 2 else launch(rng, kind == 1)
        if alpha is None:
            alpha = launch(rng, True)
        if radial:
            alpha = float(rng.choice([0.0, np.pi]))
        sol = shoot(S, el, alpha, smax=IMAGE_S, events=[far], max_step=0.2)
        s_end = sol.t[-1]
        if s_end < 0.2:
            continue
        en, t = frame(rng)
        D = np.r_[side * np.cos(alpha), np.sin(alpha) * t]
        phi0, phi1 = sol.sol(0.05)[2], sol.y[2, -1]
        j0, j1 = image_of(phi0)[0], image_of(phi1)[0]
        for j in rng.permutation(np.arange(j0, j1 + 1))[:6] if not radial else [0] * 4:
            k, odd = divmod(int(j), 2)
            lo, hi = max(2 * np.pi * k + np.pi * odd, phi0), min(2 * np.pi * k + np.pi * (odd + 1), phi1)
            edge = rng.uniform() < 0.25 and lo > phi0     # a point on the axis: a turn of a whole number of pi
            if hi - lo > 1e-9:
                target = lo if edge else rng.uniform(lo, hi)
                s = optimize.brentq(lambda s: sol.sol(s)[2] - target, 0.05, s_end, xtol=1e-13)
            else:
                s = rng.uniform(0.05, s_end)
            lp, vl, phi = sol.sol(s)
            jj, a, sg = image_of(phi)
            if edge or radial:
                a = 0.0 if a < 0.5 * np.pi else np.pi
            ti = sg * t
            rows.append([el, *en, lp, *(np.cos(a) * en + np.sin(a) * ti), *ti, a, jj, 0, 0, 0])
            cases.append((D, s, jj))
    o = gpu.run(6, rows, in_per=4, out_per=2)
    js = np.array([c[2] for c in cases])
    derr = np.array([angle(g, D) for (D, s, j), g in zip(cases, o[0::2])])
    lerr = np.array([abs(g[0] - s) / (1e-3 + LENGTH_REL * s) for (D, s, j), g in zip(cases, o[1::2])])
    rays, bad = search_trials(gpu, o[1::2, 1:])
    fell = np.count_nonzero(bad)
    searched = rays[rays > 0]
    enough = name != 'the app' or (js >= IMAGE_J).sum() >= 20
    worst = int(np.argmax(derr))
    fails += not check(f'{name}: every image (geo_see_image)', derr.max() <= DIRECTION and lerr.max() <= 1 and fell == 0 and enough,
                       f'direction off by {derr.max():.1e} rad at most (median {np.median(derr):.0e}; the worst image {js[worst]}), length {lerr.max():.2f} of the limit, '
                       f'{fell} with a ray not finite ({len(rows)} points along {shots} rays, images 0 to {js.max()}: {(js >= 2).sum()} past the first turn, '
                       f'{(js >= IMAGE_J).sum()} from the {IMAGE_J}th; {len(searched)} searched, in {searched.mean():.1f} rays on average, {int(searched.max())} at most)')
    for k in [k for k in np.argsort(-np.maximum(derr / DIRECTION, lerr)) if derr[k] > DIRECTION or lerr[k] > 1][:8]:
        r, (D, s, j), g = rows[k], cases[k], o[2 * k:2 * k + 2]
        print(f'    point {k}: eye l {r[0]!r}, n {tuple(r[1:4])}; point l {r[4]!r}, n {tuple(r[5:8])}; t {tuple(r[8:11])}, alpha {r[11]!r}, image {j}: '
              f'GPU direction {tuple(g[0])}, length {g[1][0]!r}; the shot ray\'s {tuple(D)}, {s!r} ({derr[k]:.1e} rad off, length {lerr[k]:.2f} of the limit)')
    o = gpu_nan.run(6, rows, in_per=4, out_per=2)
    derr = np.array([angle(g, D) for (D, s, j), g in zip(cases, o[0::2])])
    _, bad = search_trials(gpu_nan, o[1::2, 1:], rays)
    stand_in = np.count_nonzero(bad == 1)
    nan = int((~(np.isfinite(o[0::2]).all(1) & np.isfinite(o[1::2, 0]))).sum())
    fails += not check(f'{name}: the same, a quarter of the search\'s rays made NaN', nan == 0 and stand_in == 0,
                       f'{nan} not a number, {stand_in} by the stand-in; direction then off by {np.nanmax(derr):.1e} rad at most (median {np.nanmedian(derr):.0e})')
    return fails


def path_bodies(S, rng, psi_max):
    """Body tables to check, each with points (launch, distance, state) from the ODE."""
    places = eye_places(S)

    def far(s, y):
        return abs(y[0]) - (S.L + 30.0)
    far.terminal, far.direction = True, 1

    def trace(el, alpha):
        sol = shoot(S, el, alpha, smax=IMAGE_S, events=[far], max_step=0.2)
        if not sol.success:
            raise RuntimeError(f'path from {el} at {alpha}: {sol.message}')
        return sol

    if crease.matches(S):
        for el, lc, reach, en, t, m, rays in crease.RAYS:
            points = [(a, s, trace(el, a).sol(s)) for a, s in rays]
            yield el, lc, reach, np.array(en), np.array(t), np.array(m), points

    while True:
        el = float(np.float32(eye_at(places, rng)))
        # the body: before the eye (held, or at the eyes), across an end of the cylinder or of the
        # zone, anywhere in it or reaching into it; the toys' sizes (a ball's radius, 1.8 a cube's half)
        u = rng.uniform()
        if u < 0.35:
            lc = el + rng.uniform(-1.0, 1.0)
        elif u < 0.6:
            lc = rng.choice([-1, 1]) * rng.choice([S.Lc, S.L]) + rng.uniform(-0.3, 0.3)
        else:
            lc = rng.uniform(-(S.L + 0.6), S.L + 0.6)
        reach = float(rng.choice([0.04, 0.1, 0.2, 0.25, 0.35, 0.4, 1.8 * 0.1, 1.8 * 0.15, 1.8 * 0.3]))
        en, t = frame(rng)
        m = unit(rng.normal(size=3))
        l0, l1 = lc - (1.1 * reach + 0.01), lc + (1.1 * reach + 0.01)     # the l the table holds (zone_path_frame)
        points = []
        for shot in range(12):
            kind = shot % 3
            alpha = launch_rmin(S, float(S.r(el)), rng) if kind == 2 else launch(rng, kind == 1)
            if alpha is None:
                alpha = launch(rng, False)
            sol = trace(el, alpha)
            s = np.linspace(0.05, sol.t[-1], 6000)      # from 5 cm, as image_checks
            y = sol.sol(s)
            inb = np.nonzero((y[0] >= l0) & (y[0] <= l1) & (y[2] <= psi_max))[0]
            if len(inb) == 0:
                continue
            for q in rng.choice(inb, min(6, len(inb)), replace=False):
                points.append((alpha, s[q], y[:, q]))
        if points:
            yield el, lc, reach, en, t, m, points


def path_checks(name, S, gpu, rng):
    """A body's table of the ways from an eye (zone_path_see): bodies about eyes as image_checks puts
    them, points along shot rays through each, every image up to the last drawn."""
    psi_max = np.pi * ZONE_IMAGES
    rows, cases = [], []
    for bodies, (el, lc, reach, en, t, m, points) in enumerate(path_bodies(S, rng, psi_max), 1):
        side = 1.0 if el >= 0 else -1.0
        C = np.r_[float(S.r(lc)) * m, float(S.w(lc))]
        f = gpu.run(13, [[*C, reach, psi_max, 0, 0]])[0].astype(float)
        nodes = [[el, *en, *f, i, k, 0, 0] for i in range(ZONE_PL) for k in range(ZONE_PQ)]
        tab = np.zeros((ZONE_PL, ZONE_PQ + 1, 4), 'f4')
        tab[:, :ZONE_PQ] = gpu.run(11, nodes, in_per=3).reshape(ZONE_PL, ZONE_PQ, 4)
        tab[0, ZONE_PQ] = f
        brows, bcases = [], []
        for alpha, s, (lp, vl, phi) in points:
            D = np.r_[side * np.cos(alpha), np.sin(alpha) * t]
            b = float(S.r(el)) * np.sin(alpha)
            jj, a, sg = image_of(phi)
            ti = sg * t
            brows.append([el, *en, lp, *(np.cos(a) * en + np.sin(a) * ti), *ti, a, jj, 0, 0, 0])
            # the way it comes in: dl/ds along d/dl, b / r toward growing angle (R^4)
            pn = np.cos(phi) * en + np.sin(phi) * t
            tau = np.cos(phi) * t - np.sin(phi) * en
            A = np.r_[vl * float(S.dr(lp)) * pn + b / float(S.r(lp)) * tau, vl * float(S.dw(lp))]
            bcases.append((D, s, jj, A))
        o = gpu.run(12, brows, in_per=4, out_per=3, paths=tab)
        for r, c, d, g, ar in zip(brows, bcases, o[0::3], o[1::3], o[2::3]):
            rows.append([*r, *C, reach])
            cases.append((*c, d, g, reach, lc, ar))
        if len(rows) >= 1500:
            break
    derr = np.array([angle(d, D) if d.any() else np.inf for D, s, j, A, d, g, reach, lc, ar in cases])
    lerr = np.array([abs(g[0] - s) / (1e-3 + LENGTH_REL * s) for D, s, j, A, d, g, reach, lc, ar in cases])
    aerr = np.array([angle(ar, A) if ar.any() else np.inf for D, s, j, A, d, g, reach, lc, ar in cases])
    js = np.array([c[2] for c in cases])
    near = np.array([c[1] for c in cases]) < 1.0

    def describe(i):
        r, (D, s, j, A, d, g, reach, lc, ar) = rows[i], cases[i]
        return (f'eye l {r[0]:.7g}, body l {lc:.7g}, reach {reach}, point l {r[4]:.7g}, alpha {r[11]:.7g}, image {j}: '
                f'GPU {d}, length {g[0]:.7g}, arrives {ar}; shot {D}, length {s:.7g}, arrives {A}')

    return check_samples(f"{name}: the paths by a body's table (zone_path_see)",
                         [('direction rad', PATH_DIRECTION), ('length / limit', 1), ('arrival rad', PATH_ARRIVE)],
                         np.c_[derr, lerr, aerr], lambda i: rows[i], crease.PATHS if crease.matches(S) else {},
                         145, describe, f' ({len(rows)} points of {bodies} bodies, {near.sum()} nearer than 1 m, '
                         f'images 0 to {js.max()}: {(js >= 2).sum()} past the first turn)')


class Exit:
    """A pixel's ray as the GPU got it (float32), and the reference's way out of the zone for it and
    for the launches turned by d in its plane."""

    def __init__(self, S, row):
        self.S = S
        self.el = float(row[0])
        self.side = 1.0 if self.el >= 0 else -1.0
        self.en = unit(row[1:4].astype(float))
        u = row[5:8].astype(float)
        self.t = unit(u - (u @ self.en) * self.en)
        ca, sa = self.side * np.longdouble(row[4]), np.sqrt(np.sum(np.square(row[5:8].astype(np.longdouble))))
        h = np.sqrt(ca * ca + sa * sa)
        self.ca, self.sa = ca / h, sa / h
        self.re = float(S.r(abs(self.el)))
        self.known = {}

    def at(self, d=0.0):
        """The way out for the launch turned by d: (hit, sheet), psi, way, pos, dir (R^4's xyz). Worked
        out once: both of the GPU's ways out are judged by it."""
        if d not in self.known:
            self.known[d] = self.leave(d)
        return self.known[d]

    def leave(self, d):
        """The launch in extended precision (ref/geo.py's leave)."""
        S, en, t = self.S, self.en, self.t
        d = np.longdouble(d)
        c, s = np.cos(d), np.sin(d)
        ca, sa = self.ca * c - self.sa * s, self.sa * c + self.ca * s
        with np.errstate(divide='ignore', invalid='ignore'):    # at b = r_min itself: not finite
            res = leave(S, self.el, ca, sa)
        ca, sa = float(ca), float(sa)
        if res is None:
            return (False, self.side), 0.0, 0.0, self.re * en, ca * en + sa * t
        sheet, psi, way = res
        b = self.re * sa
        nx = np.cos(psi) * en + np.sin(psi) * t
        tx = np.cos(psi) * t - np.sin(psi) * en
        return (True, sheet), psi, way, S.Rout * nx, (np.sqrt(max((S.Rout - b) * (S.Rout + b), 0.0)) * nx + b * tx) / S.Rout


def floor_of(pos, dir_, way):
    """Where the straight line from pos along dir meets the floor: (xy, its way from the eye), or None."""
    if dir_[2] >= 0:
        return None
    t = (-LIFT - pos[2]) / dir_[2]
    if t < 0:
        return None
    return pos[:2] + t * dir_[:2], way + t


def compare(ref, g, floor_seen):
    """The GPU's way out g = (hit, sheet, way, floor's way), pos, dir, floor's xy against the reference's
    ((hit, sheet), psi, way, pos, dir): (same universe, pos's angle, dir's angle, way's share of the
    limit, floor: None if both see the sky or the floor beyond floor_seen, its share of the limit if
    both the floor, 'horizon' for floor and sky crossed as near the horizon as the GPU's direction is
    off, else 'flip'))."""
    key, psi, way, pos, dir_ = ref
    same = key == (g[0][0] > 0.5, float(g[0][1]))
    pa, da = angle(g[1][:3], pos), angle(g[2][:3], dir_)
    werr = abs(g[0][2] - way) / (1e-3 + LENGTH_REL * way)
    fr = floor_of(pos, dir_, way)
    if (fr is None) != (g[0][3] < 0):
        fl = 'horizon' if abs(dir_[2]) <= da + 1e-7 else 'flip'
    elif fr is None or (fr[1] > floor_seen and g[0][3] > floor_seen):
        fl = None
    else:
        fl = float(np.linalg.norm(g[3][:2] - fr[0]) / (FLOOR_ABS + FLOOR_REL * fr[1]))
    return same, pa, da, werr, fl


def exit_ok(c):
    same, pa, da, werr, fl = c
    return same and pa <= DIRECTION and da <= DIRECTION and werr <= 1


def floor_ok(c):
    return c[4] != 'flip' and (not isinstance(c[4], float) or c[4] <= 1)


def passes(c):
    return exit_ok(c) and floor_ok(c)


def launch_intervals(X, gkey):
    """Intervals of launch into a given universe. The turn is continuous and monotone on each."""
    grid = np.linspace(-ALPHA_TOL, ALPHA_TOL, 17)
    keys = [X.at(d)[0] for d in grid]
    # the stretches of launches into the GPU's universe, their ends bisected to where it changes
    stretches = []
    k = 0
    while k < len(grid):
        if keys[k] != gkey:
            k += 1
            continue
        m = k
        while m + 1 < len(grid) and keys[m + 1] == gkey:
            m += 1
        ends = []
        for inner, outer in ((k, k - 1), (m, m + 1)):
            a = grid[inner]
            if 0 <= outer < len(grid):
                b = grid[outer]
                for _ in range(60):
                    mid = 0.5 * (a + b)
                    if X.at(mid)[0] == gkey:
                        a = mid
                    else:
                        b = mid
                # where the universe changes the turn has no bound (b = r_min): back to where the
                # reference's numbers are finite
                for f in np.logspace(-15, 0, 46):
                    d = a + (grid[inner] - a) * f
                    if np.isfinite(X.at(d)[1] + X.at(d)[2]):
                        a = d
                        break
            ends.append(a)
        stretches.append(ends)
        k = m + 1
    return stretches


def backward(X, g, floor_seen):
    """An ill-posed ray: the launch within ALPHA_TOL whose way out is the GPU's (its universe, then
    its turn: the GPU's exit point's angle in the plane plus whole turns, bisected on each stretch of
    launches into that universe, where the turn is monotonic; the whole turns picked by the way when
    there are many). Returns (|d|, the comparison) or None."""
    gkey = (g[0][0] > 0.5, float(g[0][1]))
    stretches = launch_intervals(X, gkey)
    psig = np.arctan2(g[1][:3] @ X.t, g[1][:3] @ X.en) % (2 * np.pi)
    best = None
    for d0, d1 in stretches:
        p0, p1 = X.at(d0)[1], X.at(d1)[1]
        lo, hi = min(p0, p1), max(p0, p1)
        k0, k1 = int(np.ceil((lo - DIRECTION - psig) / (2 * np.pi))), int(np.floor((hi + DIRECTION - psig) / (2 * np.pi)))
        if k1 < k0:
            continue
        if k1 - k0 > 6:
            # many whole turns: those the way allows
            w0, w1 = X.at(d0)[2], X.at(d1)[2]
            wg = g[0][2]
            if (w0 - wg) * (w1 - wg) < 0:
                dw = optimize.brentq(lambda d: X.at(d)[2] - wg, d0, d1, xtol=1e-18, rtol=1e-15)
            else:
                dw = d0 if abs(w0 - wg) < abs(w1 - wg) else d1
            kw = int(round((X.at(dw)[1] - psig) / (2 * np.pi)))
            k0, k1 = max(k0, kw - 3), min(k1, kw + 3)
        for kk in range(k0, k1 + 1):
            target = psig + 2 * np.pi * kk
            if (p0 - target) * (p1 - target) < 0:
                d = optimize.brentq(lambda d: X.at(d)[1] - target, d0, d1, xtol=1e-18, rtol=1e-15)
            else:
                d = d0 if abs(p0 - target) < abs(p1 - target) else d1
            c = compare(X.at(d), g, floor_seen)
            if passes(c) and (best is None or abs(d) < best[0]):
                best = (abs(d), c)
    return best


def exit_checks(name, S, gpu, rng):
    """Each pixel's ray out of the curved zone, and the floor along it: by itself, then the same rays
    by the eye's table."""
    places = eye_places(S)
    rows = []
    while len(rows) < 2000:
        el = eye_at(places, rng)
        side = 1.0 if el >= 0 else -1.0
        re = float(S.r(el))
        en, t = frame(rng)
        if re * en[2] < -LIFT + 0.1:         # an eye under the floor: none
            continue
        kind = len(rows) % 4
        alpha = launch_rmin(S, re, rng) if kind == 3 else launch(rng, kind < 2)
        if alpha is None:
            alpha = launch(rng, False)
        rows.append([el, *en, side * np.cos(alpha), *(np.sin(alpha) * t)])
    rows = np.asarray(rows, 'f4')
    rays = [Exit(S, row) for row in rows]
    refdiff = reference_vs_dop853(S, rows[:300])
    return sum(exit_way_checks(name, S, gpu, rows, rays, refdiff, table) for table in (False, True)) + beside_checks(name, S, gpu, rng)


def beside_checks(name, S, gpu, rng):
    """The eye's table where it holds the least: an eye on the fillet within a centimetre of the cylinder's end (of the photon sphere, or the crease), and rays along the sphere
    it is on. There the turn grows as a root from the last ray that comes in and as a logarithm to the photon sphere, both within a few of the row's cells (GEO_XB)."""
    rows = []
    while len(rows) < 400:
        side = rng.choice([-1.0, 1.0])
        en, t = frame(rng)
        alpha = np.pi / 2 + rng.choice([-1, 1]) * 10 ** rng.uniform(-6, -3)
        rows.append([side * (S.Lc + rng.uniform(0, 0.01)), *en, side * np.cos(alpha), *(np.sin(alpha) * t)])
    rows = np.asarray(rows, 'f4')
    o = gpu.run(10, rows, out_per=4)
    off, wrong = [], 0
    for k, row in enumerate(rows):
        g, X = o[4 * k:4 * k + 4], Exit(S, row)
        way = 0.0 if exit_ok(compare(X.at(), g, gpu.floor_seen)) else backward(X, g, gpu.floor_seen)
        wrong += way is None
        off.append(way[0] if isinstance(way, tuple) else way or 0.0)
    poor = int(sum(o[4 * k + 3][3] < 0.5 for k in range(len(rows))))
    return not check(f"{name}: the way out along the eye's own sphere by the cylinder's end, by the eye's table", not wrong,
                     f'{wrong} wrong of {len(rows)} rays, {poor} of them in cells not good; right for a launch within {max(off):.1e} rad')


def spread_off(X, spread):
    """How far off geo_xt_spread is for a ray: of the angle w it leaves the zone's surroundings by, how much more that is for the next ray (docs/geometry.md,
    «Предметы за зоной»), against the reference's rays a little to either side; as a share of that or of what it is with no throat, 1. And whether the ray is within
    SPREAD_EDGE of the photon sphere or of the ones along the sphere of the eye, where that changes within a texel. None where it is another a few float32 steps on."""
    def slope(d):
        a, b = X.at(-d), X.at(d)
        return (b[1] - a[1]) / (2 * d) if a[0] == b[0] and a[0][0] else np.nan
    near, far, cos = slope(1e-6), slope(4e-6), abs(float(X.ca))
    if not abs(near - far) <= 0.01 * max(abs(near), 1.0):
        return None
    return abs(spread * X.re * float(X.ca) - near) / max(abs(near), 1.0), min(cos, abs(X.re * float(X.sa) - X.S.rmin) / (X.re * cos)) < SPREAD_EDGE


def exit_way_checks(name, S, gpu, rows, rays, refdiff, table):
    """table: by the eye's table (geo_xt, our own foveation's floor)."""
    o = gpu.run(10 if table else 5, rows, out_per=4)
    gs = [o[4 * k:4 * k + 4] for k in range(len(rows))]
    took = int(sum(g[3][3] > 0.5 for g in gs))
    worst = dict(pa=0.0, da=0.0, werr=0.0, fl=0.0, back=0.0)
    wrong, wrong_floor, ill, enter, other, horizon, floors, spreads = [], [], 0, 0, 0, 0, 0, []
    for k, (row, g, X) in enumerate(zip(rows, gs, rays)):
        ref = X.at()
        enter += ref[0][0]
        other += ref[0][0] and ref[0][1] != X.side
        # ill-posed: the reference's own way out moves by half a limit within ALPHA_TOL of the launch
        lim_w = 1e-3 + LENGTH_REL * ref[2]
        around = [X.at(d) for d in (-ALPHA_TOL, ALPHA_TOL)]
        if all(a[0] == ref[0] and abs(a[1] - ref[1]) <= 0.5 * DIRECTION and abs(a[2] - ref[2]) <= 0.5 * lim_w for a in around):
            c = compare(ref, g, gpu.floor_seen)
            if table and ref[0][0] and g[3][3] > 0.5 and (off := spread_off(X, g[1][3])) is not None:
                spreads.append((*off, k))
            if exit_ok(c):
                worst['pa'] = max(worst['pa'], c[1]); worst['da'] = max(worst['da'], c[2]); worst['werr'] = max(worst['werr'], c[3])
            else:
                wrong.append((k, row, g, ref, c))
        else:
            ill += 1
            bw = backward(X, g, gpu.floor_seen)
            if bw is None:
                wrong.append((k, row, g, ref, compare(ref, g, gpu.floor_seen)))
                continue
            worst['back'] = max(worst['back'], bw[0])
            c = bw[1]
        if not floor_ok(c):
            wrong_floor.append((k, row, g, ref, c))
        elif isinstance(c[4], float):
            worst['fl'] = max(worst['fl'], c[4]); floors += 1
        horizon += c[4] == 'horizon'
    what = 'by the eye\'s table (geo_xt)' if table else '(geo_exit_rest)'
    # about half of the rays go in, and nine tenths of those through the table's good cells
    enough = enter >= len(rows) // 2 and floors >= len(rows) // 4 and (not table or took >= 0.8 * enter)
    fails = not check(f'{name}: the way out of the zone {what}', not wrong and refdiff <= 1e-6 and enough,
                      f'exit point off by {worst["pa"]:.1e} rad, direction by {worst["da"]:.1e} rad, length {worst["werr"]:.2f} of the limit at most; '
                      f'{len(wrong)} wrong ({len(rows)} rays, {enter} into the zone, {other} of them out into the other universe; '
                      f'{ill} ill-posed, each the reference\'s for a launch within {worst["back"]:.0e} rad; the reference off DOP853 by {refdiff:.0e}'
                      + (f'; {took} of those into the zone in good cells)' if table else ')'))
    if table:
        # The arcs' edges are blurred by it (foveation.gdshaderinc's RINGS). It is the difference of two nodes next to one another, so float32's steps in them show in it: on throats
        # with a bend as sharp as an eighth of the radius or ten times it, which the app has none of, one ray in hundreds is off by 0.14, and next to where it has no bound by more
        app_like = name in STANDARD
        limit = SPREAD if app_like else 2 * SPREAD
        off, edge, at = np.array(spreads).T
        edge = edge > 0
        least = lambda q: int(at[q][off[q].argmax()])
        fails += not check(f'{name}: how much more a ray turns than the next one, by the table (geo_xt_spread)', (~edge).sum() >= len(rows) // 8 and edge.sum() >= 10
                           and off[~edge].max() <= limit and (not app_like or off[edge].max() <= 2.0),
                           f'off by {off[~edge].max():.3f} at most, {np.median(off):.4f} in the middle, of {limit} ({(~edge).sum()} rays into the zone; ray {least(~edge)}); '
                           f'and by {off[edge].max():.2f} of 2 within {SPREAD_EDGE:.0e} rad of where it has no bound ({edge.sum()} rays; ray {least(edge)})')
    for k, row, g, ref, c in (wrong + wrong_floor)[:8]:
        print(f'    ray {k}: eye l {row[0]!r}, n {tuple(row[1:4])}, D {tuple(row[4:8])}: GPU (hit, sheet, way, floor way) {tuple(g[0])}, pos {tuple(g[1][:3])}, dir {tuple(g[2][:3])}; '
              f'reference {ref[0]}, psi {ref[1]:.6f}, way {ref[2]:.6f}, pos {tuple(np.round(ref[3], 6))}, dir {tuple(np.round(ref[4], 6))}; '
              f'(same universe, pos, dir, way, floor) {c}')
    fails += not check(f'{name}: where the way out {"by the table " if table else ""}meets the floor', not wrong and not wrong_floor,
                       f'{worst["fl"]:.2f} of the limit at most ({floors} rays onto the floor within {gpu.floor_seen:.0f} m, where it shows; {len(wrong_floor)} wrong; '
                       f'{horizon} floor for sky or back within the direction\'s error of the horizon)')
    return fails


def floor_lifts(S):
    """The floor's places against the throat the floor's checks take: through each fillet below the
    throat, through the throat's lower half, its middle and its upper half, through the fillets above
    it (the throat's centre under the floor)."""
    return (S.rho0 + 0.5 * S.R, 0.6 * S.rho0, 0.0, -0.5 * S.rho0, -(S.rho0 + 0.4 * S.R))


def floor_reference(S, X, lift, d=0.0):
    """What the ray X (an Exit), its launch turned by d, meets before it leaves the zone, the floor at
    z = -lift: (0, ...) nothing, (1, psi, l, way) the floor in the zone, (2, ...) the flat floor on its
    straight way to the zone; None if it never enters the zone. By DOP853 in the ray's plane with the
    floor as an event, up to where leave says it goes out, FLOOR_RAY at most: (-1, ...) for a ray
    still over the floor in the zone that far (many turns round the throat, next to the photon sphere);
    and FLOOR_PAST on from there: (0, psi, l, way) with way > 0 for the flat floor met that soon after
    the zone (which side of the zone's edge the floor is met on is nothing seen: floor_checks)."""
    c, s = np.cos(d), np.sin(d)
    ca, sa = float(X.ca * c - X.sa * s), float(X.sa * c + X.ca * s)
    with np.errstate(divide='ignore', invalid='ignore'):
        res = leave(S, X.el, ca, sa)
    if res is None:
        return None
    far = not np.isfinite(res[2]) or res[2] > FLOOR_RAY
    zc, zs = X.en[2], X.t[2]

    def under(_s, y):
        l = y[0]
        return float(S.r(l)) * (zc * math.cos(y[2]) + zs * math.sin(y[2])) + lift
    under.terminal = True
    under.direction = -1
    sol = shoot(S, X.el, math.atan2(sa, ca), FLOOR_RAY if far else float(res[2]) + FLOOR_PAST, events=[under])
    if sol.t_events[0].size == 0:
        return (-1 if far else 0, 0.0, 0.0, 0.0)
    l, _, phi = sol.y_events[0][0]
    way = float(sol.t_events[0][0])
    if abs(l) >= S.L:
        # out in a flat universe: on the straight way to the zone (from an eye outside, sqrt(re^2 -
        # b^2) - sqrt(Rout^2 - b^2) long), or past the zone, within FLOOR_PAST of where it left it
        bb = X.re * sa
        before = abs(X.el) >= S.L and way <= np.sqrt(X.re ** 2 - bb ** 2) - np.sqrt(S.Rout ** 2 - bb ** 2)
        return (2 if before else 0, phi, l, way)
    return (1, phi, l, way)


def floor_after_turns(S, X, lift, d):
    """floor_reference's for a ray still over the floor in the zone FLOOR_RAY on, that goes round the cylinder many
    times: there its height is a sine wave of l, so if the floor is lower than its whole turn it is met on
    the fillets alone. The last leg by DOP853 back from where the ray leaves the zone (leave, by
    quadrature). None if this does not tell: no cylinder, the floor in it, or met on the first leg."""
    (hit, sheet), turn, way = X.at(d)[:3]
    zc, zs = X.en[2], X.t[2]
    if not hit or S.Lc <= 0 or S.rho0 * math.hypot(zc, zs) >= lift:
        return None
    c, s_ = np.cos(d), np.sin(d)
    ca, sa = float(X.ca * c - X.sa * s_), float(X.sa * c + X.ca * s_)

    def height(l, phi):
        return S.r(l) * (zc * np.cos(phi) + zs * np.sin(phi)) + lift

    def cylinder(_s, y):
        return abs(y[0]) - S.Lc
    cylinder.terminal, cylinder.direction = True, -1
    legs = []
    for l0, alpha in ((X.el, math.atan2(sa, ca)), (sheet * S.L, math.pi - math.asin(X.re * sa / S.Rout))):
        leg = shoot(S, l0, alpha, FLOOR_RAY, events=[cylinder])
        s = np.linspace(0.0, leg.t[-1], 4000)
        legs.append((leg, s, leg.sol(s)))
    if abs(X.el) > S.Lc and (height(legs[0][2][0], legs[0][2][2]) < 0).any():
        return None
    leg, s, (l, _, phi) = legs[1]
    under = np.flatnonzero(height(l, turn - phi) < 0)
    if len(under) == 0:
        return (0, 0.0, 0.0, 0.0)
    k = under[-1]               # the last back from the exit is the first on the way there
    at = s[k] if k + 1 == len(s) else optimize.brentq(lambda t: height(leg.sol(t)[0], turn - leg.sol(t)[2]), s[k], s[k + 1])
    l, _, phi = leg.sol(at)
    return (1, turn - phi, l, way - at)


def floor_backward(X, lift, off, sheet, turn):
    """At the photon sphere use the same test as for exits. Invert the
    unwrapped turn on each continuous interval within ALPHA_TOL, then
    integrate that launch to the floor independently of the shader."""
    for a, b in launch_intervals(X, (True, sheet)):
        def error(d):
            return X.at(d)[1] - turn
        if error(a) * error(b) > 0:
            continue
        d = optimize.brentq(error, a, b, xtol=1e-18, rtol=1e-15)
        ref = floor_reference(X.S, X, lift, d)
        if ref is not None and ref[0] < 0:
            ref = floor_after_turns(X.S, X, lift, d)
        if ref is not None and ref[0] >= 0:
            e = off(ref)
            if e is not None and e[0] <= 1 and e[1] <= 1:
                return True
    return False


FLOOR_RAY = 400.0            # m: a ray still in the zone and over the floor this far is left out
FLOOR_PAST = 2.0             # m: the reference's ray goes on this far out of the zone, for the floor met at its edge
FLOOR_ILL = 2e-4             # m: a ray whose answer changes as the floor moves by this grazes it


def grazing_checks(name, S, gpu):
    """Start at a known minimum of z and shoot backwards. A double
    root gives no change of sign for a DOP853 event detector to find.
    A millimetre either side gives two simple roots or none nearby."""
    steps = 0.573
    mid = 0.5 * (S.L + S.Lc)
    # z'' changes sign at sin(alpha)^2 = r / Rout. Pick a ray
    # halfway to each end of that interval, in both directions.
    split = float(S.r(mid)) / S.Rout
    low, high = np.sqrt((1 - split) / 2), np.sqrt(1 - split / 2)
    places = [(mid, v) for v in (0., -low, low, -high, high)]
    if S.Lc > 0:
        places.append((S.Lc / 2, 0.))
    wrong = []
    total = 0
    worst = 0.0
    for l, speed in places:
        # A minimum on either half of the bend. The radial and angular
        # velocities cancel vertically, z'' changes sign at r³ = b² Rout.
        r = float(S.r(l))
        sa = np.sqrt(1 - speed * speed)
        b = r * sa
        dr = float(S.dr(l)) * speed
        x, y = np.sign(sa * sa * S.Rout - r) * np.array([sa, dr]) / np.hypot(sa, dr)
        back = shoot(S, l, np.arccos(-speed), steps)
        el, vl, psi = back.y[:, -1]
        tangent = b / S.r(el)
        for A in [1.0, 0.8]:
            up = np.array([0, np.sqrt(1 - A*A), A])
            axis = np.array([1, 0, 0])
            cn, ct = -x * up - y * axis, y * up - x * axis
            en = np.cos(psi) * cn - np.sin(psi) * ct
            t = np.sin(psi) * cn + np.cos(psi) * ct
            rows = [[side*el, *en, -side*vl, *(tangent * t)] for side in [1, -1]]
            for delta in [-0.001, 0.0, 0.001]:
                lift = A*r*x + delta
                gpu.prog['g_lift'] = lift
                result = gpu.run(19, rows, out_per=2)[::2]
                if delta < 0:
                    def height(s):
                        ll, _, phi = back.sol(s)
                        return lift - A*S.r(ll)*(x*np.cos(phi) + y*np.sin(phi))
                    distance = steps - optimize.brentq(height, 0.0, steps)
                else:
                    distance = steps
                for side, (code, angle, ll, way) in zip([1, -1], result):
                    total += 1
                    if delta > 0:
                        ok = code == 0 or way > steps
                    else:
                        lc, _, turn = back.sol(steps - distance)
                        error = max(abs(way - distance), np.hypot(ll - side*lc, float(S.r(lc)) * (angle - psi + turn)))
                        worst = max(worst, error)
                        ok = code == 1 and error <= FLOOR_ABS + distance * FLOOR_REL
                    if not ok:
                        wrong.append((side*l, speed, lift, A, distance, code, ll, way))
    gpu.prog['g_lift'] = LIFT
    return not check(f'{name}: grazing the floor and a millimetre either way', not wrong,
                     f'{total} rays, worst error {worst:.3g} m' + (f', wrong (l, speed, lift, A, expected way, code, l, way): {wrong}' if wrong else ''))


def clear_checks(name, S, gpu, rng):
    """Rays an eye's row of angles (zone_way.gdshaderinc) tells to be clear of the floor all through the zone, which
    foveation then does not look for: geo_floor must meet none there, and few others are left to it. At floors anywhere through the throat."""
    places = eye_places(S)
    n, lifts, wrong, clear, none = 6000, S.Rout * rng.uniform(-0.98, 0.98, 4), [], 0, 0
    for lift in lifts:
        lift = float(np.float32(lift))
        rows = []
        while len(rows) < n:
            el, en = float(np.float32(eye_at(places, rng))), unit(rng.normal(size=3))
            if float(S.r(abs(el))) * en[2] <= -lift + 1e-3:        # an eye under the floor: none
                continue
            d = unit(rng.normal(size=3)) if rng.uniform() < 0.5 else unit(np.r_[-np.sign(el) or 1.0, 0.4 * rng.normal(size=2)])
            p = unit(np.cross(en, rng.normal(size=3)))
            rows.append(np.r_[el, en, d[0], d[1] * p + d[2] * np.cross(en, p)])
        gpu.prog['g_lift'] = lift
        o = gpu.run(20, rows)
        gpu.prog['g_lift'] = LIFT
        wrong += [(lift, rows[k], o[k]) for k in np.nonzero((o[:, 0] == 1) & (o[:, 1] == 1))[0]]
        clear += int((o[:, 1] == 1).sum())
        none += int((o[:, 0] == 0).sum())
    ok = check(f'{name}: rays clear of the floor by their angles', not wrong and clear > 0.7 * none,
               f'{4 * n} rays, {none} do not meet it in the zone, {clear} told so, {len(wrong)} of them wrongly')
    for lift, row, g in wrong[:4]:
        print(f'    lift {lift!r}, eye l {row[0]!r}, n {tuple(row[1:4])}, D {tuple(row[4:8])}: {tuple(g)}')
    return int(not ok)


def nearest_checks(name, S, gpu, rng):
    """Rays that come down on the floor's point nearest the throat's centre, there straight under or over it, and a hair beside:
    past that r nothing of the floor is left, and a search that finds itself above it there by a rounding lets the ray
    through (as geo_floor did, one pixel in tens of millions). Shot backwards from the point."""
    steps, n, total, wrong = 1.5 * S.R + 0.5, 3000, 0, []
    for share in (0.15, 0.4, 0.7, 0.95):
        l = S.Lc + share * (S.L - S.Lc)
        for off in (0.0, 0.3, 0.9):
            lift = float(np.float32(-S.r(l)))
            back = shoot(S, l, off, steps)
            el, vl, psi = back.y[:, -1]
            if (S.r(back.y[0][1:]) * np.cos(back.y[2][1:]) <= S.r(l)).any():     # (it goes under the floor again on the way back)
                continue
            tangent = float(S.r(l)) * np.sin(off) / float(S.r(el))
            up, axis = np.array([0.0, 0.0, 1.0]), np.array([0.6, 0.8, 0.0])
            en = np.cos(psi) * up + np.sin(psi) * axis
            t = np.sin(psi) * up - np.cos(psi) * axis
            across = np.cross(en, t)
            hair = 10 ** rng.uniform(-8, -5, (n, 1)) * rng.choice((-1, 1), (n, 1))
            beside = 10 ** rng.uniform(-8, -5, (n, 1)) * rng.choice((-1, 0, 1), (n, 1))
            for side in (1, -1):
                way = np.c_[np.full(n, -side * vl), np.tile(tangent * t, (n, 1))]
                way = way + hair * np.r_[side * tangent, vl * t] + beside * np.r_[0.0, across]
                rows = np.c_[np.full(n, side * el), np.tile(en, (n, 1)), way]
                gpu.prog['g_lift'] = lift
                o = gpu.run(19, rows, out_per=2)[::2]
                gpu.prog['g_lift'] = LIFT
                total += n
                bad = (o[:, 0] != 1) | (np.abs(o[:, 3] - steps) > FLOOR_ABS + steps * FLOOR_REL)
                wrong += [(side * l, off, tuple(rows[k]), tuple(o[k])) for k in np.nonzero(bad)[0]]
    ok = check(f'{name}: down on the floor nearest the centre', not wrong and total >= 8 * n, f'{total} rays, {len(wrong)} pass it by')
    for w in wrong[:3]:
        print('    contact l %.4f, %.1f rad off the vertical, row %s: %s' % w)
    return int(not ok)


def place_checks(name, S, gpu, rng):
    """Where on the throat a point is, by its distance from the centre in xyz and how far its w is from its sheet's (geo_l_at):
    along the cylinder, the fillets and the sheets, also next to where they join."""
    joins = np.array([S.Lc, S.L])
    l = np.r_[rng.uniform(0, S.L + 5, 4000), (joins[:, None] + 10 ** rng.uniform(-6, -1, (2, 1000)) * rng.choice((-1, 1), (2, 1000))).ravel()]
    l = np.abs(l)
    h = float(S.w(S.L))
    rows = np.zeros((len(l), 8))
    rows[:, 0], rows[:, 1] = [float(S.r(x)) for x in l], [h - float(S.w(x)) for x in l]
    got = gpu.run(22, rows)[:, 0]
    off = np.abs(got - l)
    # of what l keeps in float32 and the two of them give it
    limit = 4e-6 * (1 + l + S.Rout)
    return int(not check(f'{name}: the place on the throat of a point of it (geo_l_at)', bool((off <= limit).all()),
                         f'{len(l)} points, off by {off.max():.1e} m, {(off / limit).max():.2f} of the limit at most'))


def floor_checks(name, S, gpu, rng):
    """The floor in the curved zone (geo_floor): rays from eyes over the floor, the floor at each of
    floor_lifts' heights: whether the ray meets it before it leaves the zone, and where (its point on
    the floor within the floor's limit, its way); met at the zone's edge, the point alone is held to
    (inside or just past the edge is the same floor's point). A ray whose way across the zone is
    ill-posed (next to the photon sphere) must have the reference's answer for a launch within
    ALPHA_TOL (floor_backward). A ray that grazes the floor (the reference's answer
    changes as the floor is moved FLOOR_ILL up or down, or as the launch turns by ALPHA_TOL) must be
    one of those answers."""
    places = eye_places(S)
    fails = 0
    for lift in floor_lifts(S):
        rows = []
        while len(rows) < 400:
            el = eye_at(places, rng)
            side = 1.0 if el >= 0 else -1.0
            re = float(S.r(el))
            en, t = frame(rng)
            if re * en[2] + lift < 0.05:        # an eye under the floor: none
                continue
            kind = len(rows) % 4
            alpha = launch_rmin(S, re, rng) if kind == 3 else launch(rng, kind == 0)
            if alpha is None:
                alpha = launch(rng, False)
            rows.append([el, *en, side * np.cos(alpha), *(np.sin(alpha) * t)])
        rows = np.asarray(rows, 'f4')
        gpu.prog['g_lift'] = lift
        o = gpu.run(19, rows, out_per=2)
        gpu.prog['g_lift'] = LIFT
        counts = {0: 0, 1: 0, 2: 0}
        wrong, ill, turned, left, worst, worst_way = [], 0, 0, 0, 0.0, 0.0
        for k, row in enumerate(rows):
            g = o[2 * k:2 * k + 2]
            X = Exit(S, row)
            ref = floor_reference(S, X, lift)
            if ref is None or ref[0] < 0:
                left += ref is not None
                if ref is None and g[1][2] != 0.0:
                    wrong.append((k, row, g, ref, 'enters'))
                continue

            def off(r):
                """The GPU's answer against the reference's r: None if another, else its error's share of the limit."""
                code = int(round(float(g[0][0])))
                lim = FLOOR_ABS + FLOOR_REL * r[3]
                if code == 0 and r[0] == 1 and S.L - abs(r[2]) <= lim:
                    return 0.0, 0.0     # the floor met at the zone's edge, a hair inside: the GPU's meets it past it
                if not (code == r[0] or (code == 1 and r[0] == 0 and r[3] > 0)):
                    return None
                if code != 1:
                    return 0.0, 0.0
                # the floor's point in the zone, or the reference's a hair past the zone's edge
                rr = float(S.r(r[2]))
                dpsi = (float(g[0][1]) - r[1] + np.pi) % (2 * np.pi) - np.pi
                dist = np.hypot(float(g[0][2]) - r[2], rr * dpsi)
                return dist / (FLOOR_ABS + FLOOR_REL * r[3]), abs(float(g[0][3]) - r[3]) / (1e-3 + LENGTH_REL * r[3])
            e = off(ref)
            if e is not None and e[0] <= 1 and e[1] <= 1:
                counts[ref[0]] += 1
                worst, worst_way = max(worst, e[0]), max(worst_way, e[1])
                continue
            # grazing: the floor a hair up or down, the launch a hair either way
            alts = [floor_reference(S, X, lift + dl) for dl in (-FLOOR_ILL, FLOOR_ILL)] + [floor_reference(S, X, lift, d) for d in (-ALPHA_TOL, ALPHA_TOL)]
            alts = [a for a in alts if a is not None and a[0] >= 0]
            if any(a[0] != ref[0] or (a[0] == 1 and np.hypot(a[2] - ref[2], float(S.r(ref[2])) * (a[1] - ref[1])) > 0.5 * (FLOOR_ABS + FLOOR_REL * ref[3])) for a in alts):
                es = [off(a) for a in alts]
                if any(x is not None and x[0] <= 1 and x[1] <= 1 for x in es):
                    ill += 1
                    continue
            # next to the photon sphere a ray's way across the zone moves with a hair of its launch (as
            # its way out: exit_checks): the GPU's answer must be the reference's for a launch within
            # ALPHA_TOL
            if floor_backward(X, lift, off, float(g[1][2]), float(g[1][3])):
                turned += 1
                continue
            wrong.append((k, row, g, ref, e))
        fails += not check(f'{name}: the floor in the zone at lift {lift:.2f} (geo_floor)', not wrong,
                           f'its point off by {worst:.2f} of the limit, the way by {worst_way:.2f} at most; {len(wrong)} wrong '
                           f'({len(rows)} rays: {counts[1]} meet it in the zone, {counts[2]} before the zone, {counts[0]} leave the zone; '
                           f'{ill} grazing it, {turned} the reference\'s for a launch within {ALPHA_TOL:.0e} rad, {left} still over it in the zone {FLOOR_RAY:.0f} m on left out)')
        for k, row, g, ref, e in wrong[:8]:
            print(f'    ray {k}: eye l {row[0]!r}, n {tuple(row[1:4])}, D {tuple(row[4:8])}: GPU (code, psi, l, way) {tuple(g[0])}, (r, wd, sheet, turn) {tuple(g[1])}; '
                  f'reference {ref}; {e}')
    return fails


def reference_vs_dop853(S, rows):
    """The exits by leave (sweeps) against rays integrated by DOP853 to |l| = L going out: the largest
    difference in turn (rad) and length (m), on the reference's well-posed rays into the zone."""
    def edge(s, y):
        return abs(y[0]) - S.L
    edge.terminal, edge.direction = True, 1
    worst, n = 0.0, 0
    for row in rows:
        X = Exit(S, row)
        ref = X.at()
        if not ref[0][0] or ref[2] > 100 or n >= 100:
            continue
        if abs(X.at(ALPHA_TOL)[1] - ref[1]) > 1e-3 or X.at(ALPHA_TOL)[0] != ref[0] or X.at(-ALPHA_TOL)[0] != ref[0]:
            continue
        sol = shoot(S, X.el, float(np.arctan2(X.sa, X.ca)), smax=ref[2] + 5, events=[edge], max_step=0.2)
        if not sol.t_events[0].size:
            return np.inf
        y = sol.y_events[0][0]
        if (1.0 if y[0] > 0 else -1.0) != ref[0][1]:
            return np.inf
        worst = max(worst, abs(y[2] - ref[1]), abs(sol.t_events[0][0] - ref[2]))
        n += 1
    return worst


def zone_point(S, l, a, en, t):
    """The point (l, alpha) of the half-surface toward t, R^4 (zone.gdshaderinc's zone_point)."""
    return np.r_[float(S.r(l)) * (np.cos(a) * en + np.sin(a) * t), float(S.w(l))]


def l_of(S, P):
    """l at the point of the space nearest P in R^4. Project in (rho, |w|),
    where the profile consists of a flat ray, a circular arc and possibly a cylinder."""
    rho, a = np.linalg.norm(P[:3]), abs(P[3])
    sw = 1.0 if P[3] >= 0 else -1.0
    Ka = S.h - S.R
    # Behind both straight sections, choose the nearer one.
    if rho >= S.Rout and S.h - a <= rho - S.rho0:
        return sw * (S.L + rho - S.Rout)
    if a <= Ka:
        return P[3]
    # The arc ends at the crease. An angle below th0 projects to l = 0,
    # never to a point on the opposite sheet.
    theta = np.arctan2(a - Ka, S.Rout - rho)
    return sw * (S.Lc + S.R * max(theta - S.th0, 0.0))


def zone_body(S, rng, extra_rng, ball, axis_share=0.2):
    """A ball or a cube on the cylinder, the fillet, across the zone's edge or out of it, and an eye's
    axis en through the centre (t, m: a half-surface's direction and its normal, toward the body's
    centre): (C, E, size, en, t, m, axis), and whether the body belongs to the extra sample."""
    where = rng.integers(4)
    size = rng.uniform(0.05, 0.5) if ball else rng.uniform(0.05, 0.4)
    if where == 0:          # the cylinder (or round the crease, the photon sphere)
        lc = rng.uniform(-1, 1) * max(S.Lc - 0.6, 0.5)
    elif where == 1:        # the fillet
        lc = rng.choice([-1, 1]) * rng.uniform(S.Lc, S.L)
    elif where == 2:        # across the zone's edge
        lc = rng.choice([-1, 1]) * (S.L + rng.uniform(-size, size))
    else:                   # out
        lc = rng.choice([-1, 1]) * rng.uniform(S.L + 1, S.L + 10)
    # Complete the formerly discarded draws on a separate stream so none of the
    # original bodies, near_axis_cube reproducers or coverage points are displaced.
    extra = S.th0 > 0 and abs(lc) < 2 * size
    if extra:
        rng = extra_rng
    en, t = frame(rng)
    m = np.cross(en, t)
    r_c = float(S.r(lc))
    axis = rng.uniform() < axis_share       # the eye's axis through the body: the half-surfaces round it
    ac = rng.choice([rng.uniform(0, 0.5), rng.uniform(np.pi - 0.5, np.pi)]) * size / r_c if axis else rng.uniform(0, np.pi)
    beta = rng.uniform(-0.8, 0.8) * size / r_c
    nc = np.cos(beta) * (np.cos(ac) * en + np.sin(ac) * t) + np.sin(beta) * m
    C = np.r_[r_c * nc, float(S.w(lc))]
    # a frame of the space's tangent space at C
    dr, dw = float(S.dr(lc)), float(S.dw(lc))
    a1 = unit(np.cross(nc, rng.normal(size=3)))
    T = [np.r_[dr * nc, dw], np.r_[a1, 0.0], np.r_[np.cross(nc, a1), 0.0]]
    Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
    E = [sum(Q[i, j] * T[j] for j in range(3)) for i in range(3)]
    return (C, E, size, en, t, m, axis), extra


def zone_checks(name, S, gpu, rng):
    """Where a line of a half-surface from an inner point leaves a ball or a cube."""
    fails = 0
    extra_rng = rng.spawn(1)[0]
    for ball in (True, False):
        rows = []
        regular = 0
        while regular < 60:
            body, extra = zone_body(S, rng, extra_rng, ball)
            C, E, size, en, t, m, axis = body
            if axis:
                ce = C[:3] @ en
                l0 = l_of(S, np.r_[ce * en, C[3]])
                al0, dsg = (0.0, 1.0) if ce >= 0 else (np.pi, -1.0)
            else:
                cq = C[:3] - (C[:3] @ m) * m
                al0 = np.arctan2(cq @ t, cq @ en)
                l0 = l_of(S, np.r_[cq, C[3]])
                dsg = 0.0
            X0 = zone_point(S, l0, al0, en, t)
            if outside(ball, X0, C, E, size) > -1e-3:
                continue
            r0 = float(S.r(l0))
            regular += int(not extra)
            for k in range(25):
                phi = (extra_rng if extra else rng).uniform(0, np.pi if axis else 2 * np.pi)
                dl, dal = np.cos(phi), (dsg if axis else 1.0) * np.sin(phi) / r0
                rows.append([l0, al0, dl, dal, *en, size, *t, 0.0, *C, *E[0], *E[1], *E[2]])
        rows = np.asarray(rows, 'f4')
        o = gpu.run(7 if ball else 8, rows, in_per=7)
        errors = []
        for row, g in zip(rows.astype(float), o):
            l0, al0, dl, dal = row[0:4]
            en, size, t = row[4:7], row[7], row[8:11]
            C, E = row[12:16], [row[16:20], row[20:24], row[24:28]]
            l, a = float(g[0]), float(g[1])
            r0 = float(S.r(l0))
            # the line's own first way out (float64), and the GPU's point against it in (l, r0 alpha)
            rho1 = first_out(S, ball, row)
            v = np.array([dl, r0 * dal])
            w = np.array([l - l0, r0 * (a - al0)])
            rho = (w @ v) / (v @ v)
            dist = abs(w[0] * v[1] - w[1] * v[0]) / np.linalg.norm(v)
            e = abs(outside(ball, zone_point(S, l, a, en, t), C, E, size))
            errors.append((e, dist, abs(rho - rho1)))
        body = 'ball' if ball else 'cube'
        known = crease.BALL_LINES if ball and crease.matches(S) else {}
        fails += check_samples(f'{name}: where a line leaves a {body} in the zone (zone_edge_{body})',
                               [('surface m', CHORD), ('line m', 1e-4), ('first exit m', 1e-3)],
                               errors, lambda i: rows[i], known, 118,
                               lambda i: f'{line_text(rows[i])}: GPU (l, alpha) {o[i, :2]}',
                               f' ({len(rows)} lines from {len(rows) // 25} inner points)')
    return fails


MESHES = ((64, 48), (64, 12))   # the zone bodies' meshes: Renderer's ZONE_AZIMUTHS, ZONE_ROUND, ZONE_ROUND_COARSE
ON_FACE = 2e-4                  # a share of a cube's half size: a vertex this near a face's plane is on it
ASIDE = 0.05                    # radians round the axis: a node of a cube's off its column (ZC_ASIDE), half a column's step
COVER = 400                     # points at random on each face of a cube that its mesh must cover
# issue #147's cubes, on the app's throat (docs/issues/147 on the branch docs/issue-media, repro.gd's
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

# cubes of the flight at the throat (issue #77) that lost up to three faces, for a picture: the axis goes through them
# by a corner or an edge where the space curves, and zone_cube_axis said that it does not
HOLLOW = (
    ((3.825427532, 0.126773179, 0.310519129, 4.987133503), (-0.952965200, 0.252516150, 0.071734212, -0.151482910),
     (-0.001319289, -0.271783829, 0.962295294, 0.010938071), 0.3, (0.999943137, 0.010500097, -0.001873189)),
    ((3.162171841, 0.266375750, -0.217581943, -4.573539257), (0.057305478, -0.979798853, 0.183892965, 0.053792402),
     (-0.545241892, 0.061447907, 0.265407622, 0.792776287), 0.3, (0.999981880, 0.005873521, 0.001342451)),
    ((2.997621775, -0.115188979, -0.047679130, -4.020637035), (-0.024356324, 0.001287194, -0.849148095, 0.527591348),
     (0.009431856, 0.007397504, -0.527897537, -0.849223495), 0.15, (0.999943137, 0.010616901, 0.001019187)),
    ((3.228721857, -0.189335331, 0.229207382, 4.652695656), (0.350977123, -0.781755149, -0.274709344, 0.436129332),
     (0.057520363, 0.337173551, -0.939089060, -0.033425182), 0.3, (0.999978960, -0.006129923, -0.002123313)))


def issue_cubes(cubes):
    """Fixed cubes in zone_body's form."""
    return [(np.array(C), [np.array(E1), np.array(E2), np.array(E3)], size, unit(np.array(en)), None, None, True)
            for C, E1, E2, E3, size, en in cubes]


def mesh_triangles(cols, rws):
    """Renderer._zone_mesh's triangles, each as its three nodes (column, row): [T, 3, 2]."""
    i, j = np.meshgrid(np.arange(cols), np.arange(rws), indexing='ij')
    i, j = i.ravel(), j.ravel()
    a = np.stack([np.stack([i, j], -1), np.stack([i + 1, j], -1), np.stack([i, j + 1], -1)], 1)
    b = np.stack([np.stack([i, j + 1], -1), np.stack([i + 1, j], -1), np.stack([i + 1, j + 1], -1)], 1)
    return np.concatenate([a, b])


def cube_mesh_faults(S, C, E, size, en, x, A, T, kill, rng):
    """A cube's mesh (its nodes' box coordinates x [cols + 1, rows + 1, 3] in half sizes, alpha A,
    their half-surfaces' t, the killed ones; round the axis en) against the cube: the triangles with
    area in the picture (not all on one half-surface, not all killed) not all on one face (ON_FACE);
    and of COVER points at random on each face how many no triangle on that face holds. First in the
    face's own coordinates, exact but for the two columns of a knot: there the section at one azimuth
    twice, as each span's rows have it, two polylines inscribed in one curve, apart in the box but on
    one line in the picture. So a point none holds there is looked for again in (theta, alpha) round
    the axis, where those two columns meet on that line: a fault only if no triangle of its face is
    within DIRECTION of it there (the angle from the axis, and sin alpha times the azimuth): what is
    left between a face's outline and its chords. Returns the triangles across, the points uncovered,
    those checked again, and the box points without an image on the space."""
    cols, rws = x.shape[0] - 1, x.shape[1] - 1
    TR = mesh_triangles(cols, rws)
    X = x[TR[..., 0], TR[..., 1]]
    Ts = T[TR[..., 0], TR[..., 1]]
    one = np.abs(Ts - Ts[:, :1]).max((1, 2)) < 1e-6
    fin = np.isfinite(X).all((1, 2))
    area = np.linalg.norm(np.cross(X[:, 1] - X[:, 0], X[:, 2] - X[:, 0]), axis=-1)
    live = ~one & ~kill[TR[..., 0], TR[..., 1]].all(1) & (~fin | (area >= 1e-9))
    on = np.stack([(np.abs(X[:, :, f // 2] - (1 if f % 2 else -1)) < ON_FACE).all(1) for f in range(6)], 1)
    across = int((live & (~fin | ~on.any(1))).sum())
    # (theta, alpha): the columns' azimuths in order, unwrapped
    a1 = unit(np.cross(en, [0, 0, 1.0] if abs(en[2]) < 0.9 else [1.0, 0, 0]))
    a2 = np.cross(en, a1)
    th = np.unwrap(np.arctan2(T[:, 0] @ a2, T[:, 0] @ a1))
    V = np.stack([np.broadcast_to(th[:, None], A.shape), A], -1)[TR[..., 0], TR[..., 1]]
    N = normal4(S, C)
    uncovered, again, missing = 0, 0, 0
    for f in range(6):
        a = f // 2
        ix = [(a + 1) % 3, (a + 2) % 3]
        sel = live & fin & on[:, f]
        p = rng.uniform(-1, 1, (COVER, 2))
        box = np.empty((COVER, 3))
        box[:, a] = 1 if f % 2 else -1
        box[:, ix] = p
        points, exists = onto(S, C + size * (box @ E), N)
        missing += int((~exists).sum())
        held = in_triangles(X[sel][:, :, ix], p)
        for point in points[exists & ~held]:
            n = unit(point[:3])
            tq = np.arctan2(n @ a2, n @ a1)
            tq += 2 * np.pi * np.round((th[0] - tq) / (2 * np.pi))
            aq = np.arccos(np.clip(n @ en, -1.0, 1.0))
            # the face's triangles there, the azimuth scaled to an angle at the point; the point the
            # nearest turn of its azimuth to each
            W = V[sel].copy()
            W[..., 0] = W[..., 0] - tq
            W[..., 0] -= 2 * np.pi * np.round(W[..., 0].mean(1, keepdims=True) / (2 * np.pi))
            W[..., 0] *= np.sin(aq)
            W[..., 1] -= aq
            d = triangles_distance(W)
            again += 1
            uncovered += d > DIRECTION
    return across, uncovered, again, missing


def knot_sides(T0):
    """Each column's side of a knot (zc_side) from its half-surface's t [cols + 1, 3]: +1 the first
    of two on one (t the same to the bit), -1 the second; round the axis (the first and last t a
    hair apart) the last +1 and the first -1."""
    cols = len(T0) - 1
    same = np.all(T0[1:] == T0[:-1], -1)
    rnd = np.abs(T0[0] - T0[cols]).max() < 1e-5
    side = np.zeros(cols + 1)
    for c in range(cols + 1):
        if c < cols and same[c]:
            side[c] = 1.0
        elif c > 0 and same[c - 1]:
            side[c] = -1.0
        elif rnd and c in (0, cols):
            side[c] = 1.0 if c == cols else -1.0
    return side


def in_triangles(T2, p):
    """Which of the points p [n, 2] some triangle of T2 [m, 3, 2] holds."""
    v0, v1, v2 = T2[None, :, 1] - T2[None, :, 0], T2[None, :, 2] - T2[None, :, 0], p[:, None, :] - T2[None, :, 0]
    den = v0[..., 0] * v1[..., 1] - v0[..., 1] * v1[..., 0]
    with np.errstate(divide='ignore', invalid='ignore'):
        u = (v2[..., 0] * v1[..., 1] - v2[..., 1] * v1[..., 0]) / den
        w = (v0[..., 0] * v2[..., 1] - v0[..., 1] * v2[..., 0]) / den
        return ((u >= -1e-6) & (w >= -1e-6) & (u + w <= 1 + 1e-6)).any(1)


def triangles_distance(W):
    """The distance from the origin to the nearest of the triangles W [m, 3, 2] (0 inside one)."""
    if len(W) == 0:
        return np.inf
    if in_triangles(W, np.zeros((1, 2)))[0]:
        return 0.0
    P0, P1 = W, np.roll(W, -1, axis=1)
    e = P1 - P0
    s = np.clip(-(P0 * e).sum(-1) / np.maximum((e * e).sum(-1), 1e-300), 0.0, 1.0)
    return float(np.linalg.norm(P0 + s[..., None] * e, axis=-1).min())


def near_axis_cube(S, rng):
    """A cube in the zone and an eye's axis en through or next to its corner, edge or face (to
    within a hundredth of a radian), or None if the target has no point on the space."""
    size = rng.choice([0.15, 0.25, 0.3])
    lc = rng.uniform(-S.L - 0.3, S.L + 0.3)
    nc = unit(rng.normal(size=3))
    C = np.r_[float(S.r(lc)) * nc, float(S.w(lc))]
    dr, dw = float(S.dr(lc)), float(S.dw(lc))
    a1 = unit(np.cross(nc, rng.normal(size=3)))
    T = [np.r_[dr * nc, dw], np.r_[a1, 0.0], np.r_[np.cross(nc, a1), 0.0]]
    Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
    E = [sum(Q[i, j] * T[j] for j in range(3)) for i in range(3)]
    x = rng.uniform(-1, 1, 3)
    kind = rng.integers(3)
    k = rng.integers(3)
    if kind == 0:
        x = np.sign(x)
    elif kind == 1:
        x = np.sign(x)
        x[k] = rng.uniform(-1, 1)
    else:
        x[k] = np.sign(x[k])
    # Draw the whole view even when its target has no preimage.
    jitter = rng.choice([0.0, 1e-4, 1e-3, 1e-2]) * rng.normal(size=3)
    side = 1 if rng.uniform() < 0.5 else -1
    t = rng.normal(size=3)
    P, exists = onto(S, C + size * (x @ np.array(E)), normal4(S, C))
    if not exists:
        return None
    en = side * unit(unit(P[:3]) + jitter)
    t = unit(t - (t @ en) * en)
    return C, E, size, en, t, np.cross(en, t), True


def cube_axis_checks(name, S, gpu, rng, n=40000):
    """The axis through cubes in the zone by a corner or an edge (zone_cube_axis): where it goes through one, however the
    space curves there, the search has to end inside, and from there both ends of the way through are on the cube's
    surface (zone_edge_cube). Else the mesh is not closed round the axis and the cube has faces missing or dented.
    Against the largest slab along the axis in float64."""
    label = f"{name}: the eye's axis through a cube (zone_cube_axis)"
    if crease.matches(S):
        print(f'SKIP {label}: at the crease the axis can come out of a cube and go in again (#118)')
        return 0
    size = rng.choice([0.1, 0.15, 0.25, 0.3, 0.4], n)        # the app has none over 0.3
    lc = rng.uniform(-S.L - 0.3, S.L + 0.3, n)
    Q = np.linalg.qr(rng.normal(size=(n, 3, 3)))[0]
    x = np.sign(rng.normal(size=(n, 3)))
    edge = rng.uniform(size=n) < 0.5
    x[edge, 0] = rng.uniform(-1, 1, edge.sum())
    off = np.einsum('nij,ni->nj', Q, x) * size[:, None]      # along l, and across the axis both ways
    r, dr, dw = S.r(lc), S.dr(lc), S.dw(lc)
    aside = (rng.choice([1e-3, 1e-2, 0.1], (n, 1)) * rng.normal(size=(n, 2)) - off[:, 1:]) / r[:, None]
    nc = np.c_[np.ones(n), aside]
    nc /= np.linalg.norm(nc, axis=1)[:, None]
    C = np.c_[r[:, None] * nc, S.w(lc)]
    a1 = np.cross(nc, [0.0, 0.0, 1.0])
    a1 /= np.linalg.norm(a1, axis=1)[:, None]
    zero = np.zeros((n, 1))
    T = np.stack([np.c_[dr[:, None] * nc, dw], np.c_[a1, zero], np.c_[np.cross(nc, a1), zero]], 1)
    E = np.einsum('nij,njk->nik', Q, T)
    en = np.array([1.0, 0.0, 0.0])

    def out(l):
        """The largest slab less the half size at l along the axis, l [n, m]."""
        P = np.zeros(l.shape + (4,))
        P[..., 0], P[..., 3] = S.r(l), S.w(l)
        return np.abs(np.einsum('nmk,nik->nmi', P - C[:, None], E)).max(-1) - size[:, None]

    at, reach = lc, 3.0 * size
    for _ in range(4):
        l = at[:, None] + reach[:, None] * np.linspace(-1, 1, 81)
        at, reach = l[np.arange(n), out(l).argmin(1)], reach / 40
    deepest = out(at[:, None])[:, 0]
    got = gpu.run(21, np.c_[C, np.tile(en, (n, 1)), size, E.reshape(n, 12)], in_per=5).astype(float)
    there = out(got[:, :1])[:, 0]
    # deeper than a corner is let near the axis (ZC_PUSH, seen along a slab)
    missed = (deepest < -2e-5) & ~(got[:, 1] < 0)
    wrong = ~(np.abs(there - got[:, 1]) <= 1e-5)
    inside = got[:, 1] < -2e-6
    # on the surface, and nowhere out of the cube before it
    ends = np.maximum(np.abs(out(got[:, 2:])).max(1), out(np.concatenate(
        [got[:, :1] + (got[:, k:k + 1] - got[:, :1]) * np.linspace(0, 1, 21) for k in (2, 3)], 1)).max(1))
    astray = inside & ~(ends <= CHORD)
    detail = f'{missed.sum()} cubes of {(deepest < -2e-5).sum()} it goes through missed, {wrong.sum()} depths wrong, {astray.sum()} of {inside.sum()} left not at the surface'
    if missed.any():
        i = np.flatnonzero(missed)[deepest[missed].argmin()]
        detail += f'; the worst {-deepest[i]:.4f} m deep, half size {size[i]}, l {lc[i]:.4f}'
    if astray.any():
        i = np.flatnonzero(astray)[ends[astray].argmax()]
        detail += f'; the worst end {ends[i]:.4f} m off, half size {size[i]}, l {lc[i]:.4f}, {-deepest[i]:.5f} m deep'
    return int(not check(label, not missed.any() and not wrong.any() and not astray.any(), detail))


def cube_rows(gpu):
    """Build the rows in order. Check the shader's inverse lookup, including skipped parts and gaps."""
    capacity, parts = gpu.zc_items, gpu.zc_parts
    inputs, want = [], []
    for k in range(parts + 1):
        for counts in product(range(2, capacity + 1), repeat=k):
            if sum(counts) > capacity:
                continue
            head = (k,) + counts + (0,) * (parts - k)
            for _, rows in MESHES:
                inputs.extend([*head, r, rows, 0, 0] for r in range(rows + 1))
                if not counts:
                    want.extend([(0, 0, False)] * (rows + 1))
                    continue
                used = counts
                while len(used) > 1 and sum(used) - len(used) + 3 * (len(used) - 1) > rows:
                    used = used[:-1]
                width = (rows - 3 * (len(used) - 1)) / (sum(used) - len(used))
                j = 0
                for c, n in enumerate(used):
                    if c:
                        want.extend([(j + c - 1, 0, True), (j + c - 1, 1, True)])
                    for s in range(n - 1):
                        length = int((j + 1) * width + .5) - int(j * width + .5)
                        for i in range(0 if s == 0 else 1, length + 1):
                            want.append((j + c, i / max(1, length), False))
                        j += 1
    got = gpu.run(18, inputs)[:, :3]
    bad = np.flatnonzero(~(np.abs(got - want) <= (0, np.finfo('f4').eps, 0)).all(axis=1))
    detail = f'{len(bad)} wrong of {len(inputs)} rows'
    if len(bad):
        i = bad[0]
        detail += f', first at {inputs[i][:6]}: got {got[i]}, expected {want[i]}'
    return int(not check('cube mesh row lookup', len(bad) == 0, detail))


def zone_mesh_checks(name, S, gpu, rng):
    """The zone bodies' meshes whole (balls: zone_ball_vertex; cubes: zone_cube.gdshaderinc's passes,
    mode 14), for eyes' axes through and beside them."""
    fails = cube_rows(gpu) if name == 'the app' else 0
    extra_rng = rng.spawn(1)[0]
    fails += cube_axis_checks(name, S, gpu, rng.spawn(1)[0])
    for ball in (True, False):
        bodies, extras = [], []
        while len(bodies) < 30:
            b, extra = zone_body(S, rng, extra_rng, ball, axis_share=0.4)
            (extras if extra else bodies).append(b)
        if not ball:
            targets = [near_axis_cube(S, rng) for _ in range(30)]
            near = [b for b in targets if b is not None]
            bodies.extend(near)
            if len(near) < len(targets):
                print(f'SKIP {name}: {len(targets) - len(near)}/{len(targets)} cube axis targets have no point on the space')
            if name == 'the app':
                bodies.extend(issue_cubes(ISSUE_147))
                bodies.extend(issue_cubes([(C, E1, E2, -cross4(E1, E2, normal4(S, np.array(C))), size, en) for C, E1, E2, size, en in HOLLOW]))
            if crease.matches(S):
                bodies.extend(issue_cubes(crease.ISSUE_118))
        regular = len(bodies)
        bodies.extend(extras)
        for cols, rws in MESHES:
            if ball:
                rows = [[i / cols, j / rws, 0, 0, *en, size, *C] for C, E, size, en, t, m, axis in bodies
                        for i in range(cols + 1) for j in range(rws + 1)]
                o = gpu.run(9, rows, in_per=3, out_per=2).astype(float).reshape(len(bodies), cols + 1, rws + 1, 2, 4)
                o[..., 0, 2:] = 0.0
            else:
                rows = [[i, cols, rws, 0, *en, size, *C, *E[0], *E[1], *E[2]] for C, E, size, en, t, m, axis in bodies
                        for i in range(cols + 1)]
                o = gpu.run(14, rows, in_per=6, out_per=2 * (rws + 1) + 2).astype(float).reshape(len(bodies), cols + 1, 2 * (rws + 1) + 2, 4)
                axes, sides, column_t = o[:, :, -2, :3], o[:, :, -2, 3], o[:, :, -1, :3]
                o = o[:, :, :-2].reshape(len(bodies), cols + 1, rws + 1, 2, 4)
            errors = []
            turned, again, missing = 0, 0, 0
            for k, (C, E, size, en, t0, m0, axis) in enumerate(bodies):
                L, A, T = o[k, :, :, 0, 0], o[k, :, :, 0, 1], o[k, :, :, 1, :3]
                if not ball:
                    # The mesh round its own axis (zc_axis) can move the cube by ZC_PUSH at most.
                    ax = axes[k, 0]
                    turn = angle(ax, en) * np.linalg.norm(C[:3])
                    turned += turn > 3e-7
                    en = ax
                kill, nan = o[k, :, :, 0, 2] > 0.5, o[k, :, :, 0, 3] > 0.5
                n = np.cos(A)[..., None] * en + np.sin(A)[..., None] * T
                P = np.concatenate([S.r(L)[..., None] * n, S.w(L)[..., None]], axis=-1)
                q = P - C
                E = np.array(E)
                sl = q @ E.T                                   # [cols + 1, rows + 1, 3]
                off = np.abs(np.linalg.norm(q, axis=-1) - size) if ball else np.abs(np.abs(sl).max(-1) - size)
                off = np.where(np.isfinite(off), off, np.inf)
                off = np.where(kill, 0.0, off)
                # a hair across the axis (alpha past 0 or pi): body.gdshaderinc draws on the axis,
                # where its image is on the ring
                alpha_out = int((((A < -1e-6) | (A > np.pi + 1e-6)) & ~kill).sum())
                if ball:
                    # off the axis, the first and last columns' sections are at the ball's tips
                    tip = 0.0
                    if np.linalg.norm(q[0, 0]) > 0 and not np.isclose(T[0, 0] @ T[-1, 0], 1.0):
                        for i in (0, cols):
                            tip = max(tip, np.linalg.norm(P[i] - P[i].mean(0), axis=-1).max() / size)
                    errors.append((off.max(), alpha_out, tip))
                    continue
                # a cube: every triangle on one face, every face covered
                a, u, ag, absent = cube_mesh_faults(S, C, E, size, en, sl / size, A, T, kill, rng if k < regular else extra_rng)
                again += ag
                missing += absent
                # a knot's two columns (one half-surface, its t to the bit; round the axis the last
                # and the first too) marked as zc_side's, no other
                mk = np.abs(knot_sides(column_t[k]) - sides[k]).sum() > 0
                # nor may a node be far round the axis from its column: the images past the first are rings
                # round it, and its triangles would stretch across the ring
                aside = np.where(kill | nan, 0.0, np.arccos(np.clip(np.einsum('crk,ck->cr', T, column_t[k]), -1.0, 1.0))).max()
                errors.append((off.max(), (off > CHORD).sum(), alpha_out, a, u, nan.sum(), mk, turn, aside))
            body = 'ball' if ball else 'cube'
            label = f"{name}: a {body}'s mesh in the zone, {cols} by {rws} ({'zone_ball_vertex' if ball else 'zone_cube.gdshaderinc'})"
            detail = f' ({len(bodies)} {body}s, {sum(b[6] for b in bodies)} about the axis'
            known = {}
            if ball:
                metrics = [('surface m', CHORD), ('outside half-surface', 0), ('tip / radius', 0.02)]
            else:
                metrics = [('surface m', CHORD), ('off-surface vertices', 0), ('outside half-surface', 0),
                           ('triangles across edges', 0), ('uncovered points', 0), ('NaN nodes', 0),
                           ('wrong knot marks', 0), ('axis shift m', 1.1 * gpu.zc_push), ('off its column rad', ASIDE)]
                if crease.matches(S):
                    known = crease.CUBES.get((cols, rws), {})
                if missing:
                    print(f'SKIP {label}: {missing}/{len(bodies) * 6 * COVER} face targets have no point on the space')
                detail += (f', {len(near)} near a corner, edge or face, {turned} turned, {COVER} targets per face, '
                           f'{again} checked in (theta, alpha)')
                if name == 'the app':
                    detail += f", issue #147's {len(ISSUE_147)}, issue #77's {len(HOLLOW)}"
                if crease.matches(S):
                    detail += f", issue #118's {len(crease.ISSUE_118)}"

            def inputs(i):
                C, E, size, en = bodies[i][:4]
                return [cols, rws, *C, *np.ravel(E), size, *en]

            fails += check_samples(label, metrics, errors, inputs, known, 118,
                                   lambda i: f'{body} mesh, C, E, size, en {np.asarray(inputs(i))}', detail + ')')
    return fails


def cross4(a, b, c):
    """geo_cross4: across all three."""
    M = np.array([a, b, c], float)
    return np.array([(-1) ** k * np.linalg.det(np.delete(M, k, 1)) for k in range(4)])


def normal4(S, C):
    """The space's normal at its point C (geo_normal)."""
    x = C[:3]
    rho, a, sw = np.linalg.norm(x), abs(C[3]), (1.0 if C[3] >= 0 else -1.0)
    Ka = S.h - S.R
    if rho >= S.Rout:
        return np.array([0, 0, 0, -sw])
    if a <= Ka:
        return np.r_[x / rho, 0.0]
    q = unit(np.array([rho - S.Rout, a - Ka]))
    return np.r_[-q[0] * x / rho, -q[1] * sw]


def onto(S, Q, N):
    """Intersect the lines Q + c N of a cube's box coordinates with the space.
    Return the surface reached from outside along the inward normal N and a
    mask of the lines which actually intersect. Q may be an array of points.

    In (rho, |w|) the squared distance to the quadrant behind the fillet is
    F = max(Rout - rho, 0)^2 + max(|w| - (h - R), 0)^2. The space is F = R^2.
    Along each normal in the box neighbourhood F is convex (docs/geometry.md).
    Bisect up to the first intersection or, if there is none, the minimum.
    This also handles the corner at w = 0 without stepping over it.
    """
    u = Q[..., :3] @ N[:3]
    v2 = N[:3] @ N[:3]
    r2 = np.sum(Q[..., :3] ** 2, axis=-1)
    lo, hi = -S.R, S.R
    for _ in range(52):
        c = (lo + hi) / 2
        rho = np.sqrt(r2 + c * (2 * u + c * v2))
        w = Q[..., 3] + c * N[3]
        dr = np.maximum(S.Rout - rho, 0)
        dw = np.maximum(np.abs(w) - (S.h - S.R), 0)
        outside = dr * dr + dw * dw > S.R ** 2
        falling = dr * (u + c * v2) > dw * np.sign(w) * N[3] * rho
        before = outside & falling
        lo, hi = np.where(before, c, lo), np.where(before, hi, c)
    P = Q + hi[..., None] * N
    rho = np.linalg.norm(P[..., :3], axis=-1)
    distance = np.hypot(np.maximum(S.Rout - rho, 0), np.maximum(np.abs(P[..., 3]) - (S.h - S.R), 0))
    # The bisection locates a root to roundoff, even at a tangent. The residual
    # distinguishes an intersection from a minimum above the surface.
    # On a smooth throat the box fits inside the fillet radius, so every
    # target must have an intersection. Never turn a broken reference into a skip.
    error = distance - S.R
    roundoff = 32 * np.spacing(S.Rout)
    exists = error <= roundoff
    if not np.isfinite(error).all() or (error < -roundoff).any() or (S.th0 == 0 and not exists.all()):
        raise ValueError('invalid reference projection')
    return P, exists


def line_text(row):
    return (f'(l0, al0, dl, dal) {tuple(float(x) for x in row[0:4])}, en {tuple(float(x) for x in row[4:7])}, size {float(row[7])!r}, '
            f't {tuple(float(x) for x in row[8:11])}, C {tuple(float(x) for x in row[12:16])}, '
            f'E1 {tuple(float(x) for x in row[16:20])}, E2 {tuple(float(x) for x in row[20:24])}, E3 {tuple(float(x) for x in row[24:28])}')


def zone_points(S, ls, als, en, t):
    """zone_point for arrays of (l, alpha): [n, 4]."""
    n = np.cos(als)[:, None] * en + np.sin(als)[:, None] * t
    return np.c_[S.r(ls)[:, None] * n, S.w(ls)]


def first_out(S, ball, row):
    """How far along its line (metres of (l, r0 alpha)) a zone check's line first leaves the body:
    sampled every 1/200 of the body's size, then bisected."""
    l0, al0, dl, dal = row[0:4]
    en, size, t = row[4:7], row[7], row[8:11]
    C, E = row[12:16], np.array([row[16:20], row[20:24], row[24:28]])

    def out(rhos):
        q = zone_points(S, l0 + rhos * dl, al0 + rhos * dal, en, t) - C
        return np.linalg.norm(q, axis=1) - size if ball else np.abs(q @ E.T).max(1) - size
    # A cube's slabs can run much further along the opposite sheet across a
    # crease. Extend the reference search without coarsening its samples.
    for start in range(0, 16, 8):
        rhos = np.linspace(start * size, (start + 8) * size, 1601)
        o = out(rhos)
        i = int(np.argmax(o > 0))
        if o[i] > 0:
            break
    else:
        return np.inf
    lo, hi = rhos[i - 1], rhos[i]
    for _ in range(50):
        mid = 0.5 * (lo + hi)
        if out(np.array([mid]))[0] > 0:
            hi = mid
        else:
            lo = mid
    return 0.5 * (lo + hi)


def outside(ball, X, C, E, size):
    """How far the body's definition puts X outside it, metres (a ball's chord less its radius, a cube's
    largest slab less its half size)."""
    q = X - C
    if ball:
        return np.linalg.norm(q) - size
    return max(abs(q @ E[0]), abs(q @ E[1]), abs(q @ E[2])) - size


# ---------- the tail of the bodies' images, per pixel (zone_tail.gdshaderinc) ----------
TAIL_CASES = 1500           # rays a throat: a fault one ray in a thousand has shows in nine runs of ten
TAIL_STEP = 2e-3             # m: the reference's samples along a ray where it may meet the body
TAIL_DEEP = 3000.0           # rad past psi_min: the deepest a case aims at (two fifths of them deep)
TAIL_GRAZE = 2e-4            # m: a ray this near a body's surface at its deepest grazes it (either answer)
TAIL_POINT = 1e-3            # m: the way in, off the reference's (its length, and its point in R^4)


def tail_gap(S, C, E, N, size, ball, en, t, l, ph):
    """How far out of a body (its centre C, axes E, the space's normal N) points of a ray's plane are:
    > 0 outside, its out_f below."""
    P = np.c_[S.r(l)[:, None] * (np.cos(ph)[:, None] * en + np.sin(ph)[:, None] * t), S.w(l)] - C
    if ball:
        return (P * P).sum(1) - size * size
    return np.max(np.abs(np.stack([P @ e for e in E + [N]], 1)), 1) - size


def tail_reference(S, el, alpha, en, t, out_f, psi_min, C, reach):
    """The first way into a body (out_f(l, phi) > 0 outside, at arrays of points of the ray's plane)
    at a turn of psi_min or more along the ray from the eye at el launched alpha off the outward
    radial: DOP853 off the throat's cylinder (ref/geo.py's plane equations), on it the closed form
    (uniform in l and in phi), to |l| = L + 12 or out past it. On the cylinder the ray is sampled
    only where it passes within reach (chord distance in R^4) of the body's centre C: in the body's
    slab of l, and round the circle where cos(phi - phi_C) is at least what that takes (the ray's
    point (rho0 n, l): |rho0 n - C_xyz|^2 = rho0^2 + |C_xyz|^2 - 2 rho0 A cos(phi - phi_C), A: C's
    part in the ray's plane), so a ray round the throat hundreds of times is cheap. Returns (s, l,
    phi) of the way in or None, and how deep the ray goes into the body there at most (or how near
    it comes, a miss: the least of out_f)."""
    b = float(S.r(abs(el))) * np.sin(alpha)
    side = 1.0 if el >= 0 else -1.0
    pieces = []                 # (s0, s1, f(s) -> (l, phi) arrays, its closed form on the cylinder or None)
    y = np.array([el, side * np.cos(alpha), 0.0])
    s0 = 0.0
    for _ in range(3):
        if abs(y[0]) < S.Lc - 1e-12:
            # the cylinder: to its end the ray's l goes toward
            vl = y[1]
            if abs(vl) < 1e-12:
                return None, 1.0
            ln = np.sign(vl) * S.Lc
            s1 = s0 + (ln - y[0]) / vl
            l0, p0, a = y[0], y[2], s0
            pieces.append((s0, s1, lambda s, l0=l0, p0=p0, a=a, vl=vl: (l0 + vl * (s - a), p0 + b / S.rho0 ** 2 * (s - a)),
                           (l0, p0, a, vl)))
            y = np.array([ln, vl, p0 + b / S.rho0 ** 2 * (s1 - s0)])
            s0 = s1
            continue
        # off it: to the cylinder (entering it) or out of the zone's neighbourhood
        def into(s, yy):
            return abs(yy[0]) - S.Lc
        into.terminal, into.direction = True, -1
        def out(s, yy):
            return abs(yy[0]) - (S.L + 12)
        out.terminal, out.direction = True, 1
        sol = integrate.solve_ivp(lambda s, yy: plane_rhs(S, s, yy, b, y[1]), (s0, s0 + 1000), y, method='DOP853',
                                  rtol=1e-11, atol=1e-12, events=[into, out] if S.Lc > 0 else [out],
                                  dense_output=True, max_step=0.05)
        pieces.append((s0, sol.t[-1], lambda s, sol=sol: (sol.sol(s)[0], sol.sol(s)[2]), None))
        if S.Lc > 0 and len(sol.t_events[0]):
            y = sol.y[:, -1].copy()
            y[0] = np.sign(y[0]) * S.Lc * (1 - 1e-12)
            s0 = sol.t[-1]
            continue
        break
    least = 1.0
    w = b / S.rho0 ** 2                  # the turn a metre along the ray on the cylinder
    A = float(np.hypot(C[:3] @ en, C[:3] @ t))
    pc = float(np.arctan2(C[:3] @ t, C[:3] @ en))
    kap = (S.rho0 ** 2 + C[:3] @ C[:3] - reach ** 2) / max(2 * S.rho0 * A, 1e-300)
    for s0, s1, f, cyl in pieces:
        if s1 <= s0:
            continue
        if cyl is None:
            ss = np.linspace(s0, s1, int((s1 - s0) / TAIL_STEP) + 2)
        else:
            l0, p0, a, vl = cyl
            if kap > 1.0:
                continue
            # the slab of l, then each pass round the circle within the window
            sa, sb = sorted(((C[3] - reach - l0) / vl + a, (C[3] + reach - l0) / vl + a))
            sa, sb = max(sa, s0), min(sb, s1)
            if sa >= sb:
                continue
            dl = float(np.arccos(np.clip(kap, -1.0, 1.0))) + 1e-3
            pa, pb = p0 + w * (sa - a), p0 + w * (sb - a)
            n0, n1 = int(np.ceil((pa - pc - dl) / (2 * np.pi))), int(np.floor((pb - pc + dl) / (2 * np.pi)))
            parts = []
            for n in range(n0, n1 + 1):
                ua = max(sa, a + (pc + 2 * np.pi * n - dl - p0) / w)
                ub = min(sb, a + (pc + 2 * np.pi * n + dl - p0) / w)
                if ua < ub:
                    parts.append(np.linspace(ua, ub, int((ub - ua) / TAIL_STEP) + 2))
            if not parts:
                continue
            ss = np.concatenate(parts)
        l, ph = f(ss)
        g = out_f(l, ph)
        ok = ph >= psi_min
        if ok.any():
            least = min(least, g[ok].min())
        ins = g <= 0
        for i in np.nonzero(~ins[:-1] & ins[1:])[0]:
            a, c = ss[i], ss[i + 1]
            for _ in range(50):
                m = 0.5 * (a + c)
                lm, pm = f(np.array([m]))
                if out_f(lm, pm)[0] <= 0:
                    c = m
                else:
                    a = m
            lm, pm = f(np.array([c]))
            if pm[0] >= psi_min:
                j = i + 1
                while j < len(g) and g[j] <= 0:
                    j += 1
                return (c, lm[0], pm[0]), g[i + 1:j].min()
    return None, least


def tail_checks(name, S, gpu, rng):
    """The tail per pixel (zone_tail.gdshaderinc, mode 15): rays from eyes in the cylinder, on the
    fillets and out, through the throat (inward, or from the cylinder either way along it) aimed at
    an image of a ball or a cube past psi_min (the image's ray, by ref/geo.py's sweeps, then moved
    across it by up to three of the body's widths there), the body in the cylinder, on the far fillet
    or across the far zone's edge; psi_min Renderer.ZONE_IMAGES pi, and 2 pi and 6 pi (more of the
    method on shorter rays). Everything as the GPU gets it (float32), and the reference's ray that
    one; a ray float32 can't tell from r_min's left out. Hit or miss as the reference's (where the
    ray goes deeper than TAIL_GRAZE into the body, or stays further off it), and a hit's way in
    within TAIL_POINT of the reference's, its point and its length, and past that by no more than
    ALPHA_TOL (a hundredth of a pixel) of its way's length: seen from the eye; deep in the tail,
    hundreds of turns and kilometres along, float32's last digit of the ray's turn a metre moves it
    by centimetres. For the ray of the impact b the GPU takes (by its sigma), which must be within
    ALPHA_TOL of the launch: next to the limit the turn grows so fast with b that float32's last
    digit of the launch, a sixteen-thousandth of a pixel, moves the way in by centimetres too. Of
    the cases two fifths aim deep in the tail, up to TAIL_DEEP past psi_min."""
    if S.Lc <= 0:
        print(f'SKIP {name}: tail  no cylinder (h <= R): the tail is no wider than the meshes leave', flush=True)
        return 0
    rows, refs = [], []
    t0 = time.time()
    tries = 0
    while len(rows) < TAIL_CASES and tries < 50 * TAIL_CASES:
        tries += 1
        ball = rng.uniform() < 0.5
        psi_min = rng.choice([2 * np.pi, 6 * np.pi, ZONE_IMAGES * np.pi])
        w = rng.integers(3)
        side = rng.choice([-1.0, 1.0])
        el = side * (rng.uniform(0, S.Lc - 0.05) if w == 0 else (rng.uniform(S.Lc + 0.01, S.L) if w == 1 else rng.uniform(S.L, S.L + 6)))
        le = abs(el)
        outward = le < S.Lc and rng.uniform() < 0.3
        dl = side if outward else -side
        size = rng.uniform(0.08, 0.4) if ball else rng.uniform(0.08, 0.3)
        wb = rng.integers(3)
        if wb == 0:
            far = dl * S.Lc
            lb = rng.uniform(min(el, far), max(el, far)) if le < S.Lc else rng.uniform(-S.Lc, S.Lc)
        elif wb == 1:
            lb = dl * rng.uniform(S.Lc, S.L)
        else:
            lb = dl * (S.L + rng.uniform(-size, size))
        # the tail's first few turns, or deep in it: up to hundreds of turns (log-uniform)
        target = psi_min + (rng.uniform(0, 4 * np.pi) if rng.uniform() < 0.6 else np.exp(rng.uniform(np.log(4 * np.pi), np.log(TAIL_DEEP))))
        def turn(bb):
            return abs(S.sweep(bb, el)[0] - S.sweep(bb, lb)[0])
        if turn(S.rho0 * (1 - 1e-12)) < target:
            continue
        b0 = optimize.brentq(lambda bb: turn(bb) - target, 1e-9, S.rho0 * (1 - 1e-12), xtol=1e-15, rtol=1e-15)
        en, t = frame(rng)
        m = np.cross(en, t)
        r_c = float(S.r(lb))
        beta = rng.uniform(-1.0, 1.0) * size / r_c
        ac = target % (2 * np.pi)
        nc = np.cos(beta) * (np.cos(ac) * en + np.sin(ac) * t) + np.sin(beta) * m
        C = np.r_[r_c * nc, float(S.w(lb))]
        dr, dw = float(S.dr(lb)), float(S.dw(lb))
        a1 = unit(np.cross(nc, rng.normal(size=3)))
        T = [np.r_[dr * nc, dw], np.r_[a1, 0.0], np.r_[np.cross(nc, a1), 0.0]]
        Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
        E = [sum(Q[i, j] * T[j] for j in range(3)) for i in range(3)]
        k = np.sqrt(S.rho0 ** 2 - b0 ** 2)
        b = min(b0 + rng.uniform(-1, 1) * 3 * size / max(target, 1) * k * k / S.rho0, S.rho0 * (1 - 1e-9))
        re = float(S.r(le))
        if b >= re:
            continue
        ab = np.arcsin(b / re)
        alpha = ab if outward else np.pi - ab
        f32 = lambda v: np.asarray(v, np.float32).astype(float)
        D = f32(np.r_[side * np.cos(alpha), np.sin(alpha) * t])
        en, el, C, E, size = f32(en), float(np.float32(el)), f32(C), [f32(e) for e in E], float(np.float32(size))
        ca, sa = side * D[0] / np.linalg.norm(D), np.linalg.norm(D[1:]) / np.linalg.norm(D)
        t = D[1:] / np.linalg.norm(D[1:])
        if abs(float(S.r(abs(el))) * sa - S.rho0) < 1e-6 * S.rho0:
            continue
        out_f = partial(tail_gap, S, C, E, normal4(S, C), size, ball, en, t)
        alpha = np.arctan2(sa, ca)
        rows.append(np.r_[el, en, D, C, E[0], E[1], size, 0.0 if ball else 1.0, psi_min, 0.0])
        refs.append((alpha, t, out_f, psi_min, ball, C, size))
    out = gpu.run(15, np.array(rows), in_per=6, out_per=4).reshape(-1, 4, 4)
    wrong, graze, hits, worst_len, worst_p, worst_a, onf, outside = [], 0, 0, 0.0, 0.0, 0.0, 0, []
    over, deepest = 0.0, 0.0
    asked = []
    for o, (alpha, t, out_f, psi_min, ball, C, size), row in zip(out, refs, rows):
        el, en = row[0], row[1:4]
        re = float(S.r(abs(el)))
        # the GPU's ray: its b by its sigma, launched the same way round
        bg = S.rho0 + 2 * S.R * float(o[3, 0])
        ag = np.arcsin(min(bg / re, 1.0))
        ag = ag if alpha < 0.5 * np.pi else np.pi - ag
        worst_a = np.max([worst_a, abs(ag - alpha)])       # np.max keeps a NaN, max drops it
        asked.append((S, el, ag, en, t, out_f, psi_min, C, size if ball else 2 * size))
    # nearly all of the piece's time, a tenth of a second a ray: on every core, as a throat's tail
    # takes several times the other pieces and would be left running alone. Not forked: the GPU's
    # context has threads.
    with ProcessPoolExecutor(mp_context=multiprocessing.get_context('forkserver')) as pool:
        found = list(pool.map(tail_reference, *zip(*asked), chunksize=10))
    for o, (alpha, t, out_f, psi_min, ball, C, size), row, (ref, depth) in zip(out, refs, rows, found):
        el, en = row[0], row[1:4]
        depth = abs(depth) / (2 * size) if ball else abs(depth)
        if ref is not None:
            # the ray within the body's band (off the inward radial) and its sectors round the axis
            # (its plane within its reach of the centre: a cube's 2 half sizes, a ball's radius)
            D = row[4:8]
            chi = np.arctan2(np.linalg.norm(D[1:]), -(1.0 if el >= 0 else -1.0) * D[0])
            reach = size if ball else 2 * size
            if not (o[2, 1] <= chi <= o[2, 2]) or abs(C[:3] @ np.cross(en, t)) > reach:
                outside.append(f'eye l {el:.3f} body l {l_of(S, C):.3f}: angle {chi:.5f} off the band [{o[2, 1]:.5f}, {o[2, 2]:.5f}]'
                               if not (o[2, 1] <= chi <= o[2, 2]) else f'eye l {el:.3f}: the plane off the body by more than its reach')
        hit = o[0, 0] > 0.5
        # a ray this near the body's surface at its deepest grazes it, either answer: TAIL_GRAZE, and a
        # hundredth of a pixel of its way seen from the eye
        grazes = depth < TAIL_GRAZE + ALPHA_TOL * (ref[0] if ref is not None else 0.0)
        if hit != (ref is not None):
            if grazes:
                graze += 1
            else:
                wrong.append(f'{"ball" if ball else "cube"} eye l {row[0]:.3f} body l {l_of(S, C):.3f}: '
                             f'{"met" if hit else "missed"}, the reference\'s ray {"missed" if hit else "met"} it')
            continue
        if not hit:
            continue
        hits += 1
        s, l, ph = ref
        if grazes and abs(o[0, 3] - s) > 0.5 * np.pi * S.rho0:
            # the reference's way in grazes the body at a pass the GPU's goes by: its next one is the GPU's
            graze += 1
            continue
        P = np.r_[float(S.r(l)) * (np.cos(ph) * en + np.sin(ph) * t), float(S.w(l))]
        worst_p = np.max([worst_p, np.linalg.norm(o[1] - P)])
        worst_len = np.max([worst_len, abs(o[0, 3] - s)])
        # seen from the eye: past the absolute TAIL_POINT, the angle the way in is off by over its way
        over = np.max([over, (np.max([np.linalg.norm(o[1] - P), abs(o[0, 3] - s)]) - TAIL_POINT) / s])
        deepest = max(deepest, s)
        onf += o[2, 0] > 0.5
    # the strips (tail_strips, tail_strip; foveation.gdshaderinc's TAIL_VIEW takes them): each way in the search
    # finds lies in its copy's strip while the strips before it and it stay apart from the next (as
    # TAIL_VIEW takes them, with its margins), else in the band past them; the search among
    # that one copy (or the band's copies on) finds the same way in, without the way past the zone
    met = [(o, row) for o, row in zip(out, rows) if o[0, 0] > 0.5]
    strip_bad, in_strip, in_band, no_strips = [], 0, 0, 0
    if met:
        per = 4 + TAIL_STRIPS
        info = gpu.run(16, np.array([np.r_[row, 0.0, 0.0, 0.0, 0.0] for o, row in met]), in_per=7, out_per=per).reshape(-1, per, 4)
        asks, cases = [], []
        for (o, row), f in zip(met, info):
            el, en, D, C = row[0], row[1:4], row[4:8], row[8:12]
            hd, half_w, st = f[1], float(f[2, 0]), f[3:]
            if hd[2] < 0.5:
                no_strips += 1
                continue
            t = D[1:] / np.linalg.norm(D[1:])
            c = C[:3] - (C[:3] @ en) * en
            side = 0 if half_w >= np.pi or c @ t >= 0 else 1
            psi_c = np.arctan2(C[:3] @ t, C[:3] @ en)
            n = round((float(o[0, 2]) - psi_c) / (2 * np.pi))
            n0 = float(hd[side])
            chi = np.arctan2(np.linalg.norm(D[1:]), -(1.0 if el >= 0 else -1.0) * D[0])
            ab = st[:, 2 * side:2 * side + 2]
            K = int(round(float(f[2, 1 + side])))
            k = n - n0
            where = f'eye l {el:.3f} body l {l_of(S, C):.3f}, copy {n:.0f} (strip {k:.0f} of {K}), angle {chi:.6f}'
            if k < 0:
                strip_bad.append(f'{where}: before the first strip')
                continue
            if k < K:
                in_strip += 1
                if not ab[int(k), 0] <= chi <= ab[int(k), 1]:
                    strip_bad.append(f'{where}: off its strip [{ab[int(k), 0]:.6f}, {ab[int(k), 1]:.6f}]')
                asks.append(np.r_[row, n, n, 0.0, 0.0])
            else:
                in_band += 1
                lo, hi = (ab[K, 0], np.pi) if hd[3] < 0.5 else (0.0, ab[K, 1])
                if not lo <= chi <= hi:
                    strip_bad.append(f'{where}: off the band past the strips [{lo:.6f}, {hi:.6f}]')
                asks.append(np.r_[row, n0 + K, 1e9, 0.0, 0.0])
            cases.append((o, where))
        if asks:
            again = gpu.run(16, np.array(asks), in_per=7, out_per=per).reshape(-1, per, 4)
            for f, (o, where) in zip(again, cases):
                r = f[0]
                if not (r[0] > 0.5 and abs(r[3] - o[0, 3]) <= TAIL_POINT + ALPHA_TOL * o[0, 3] and abs(r[2] - o[0, 2]) <= 1e-3):
                    strip_bad.append(f'{where}: its copies\' search {"met it at psi %.4f, length %.4f" % (r[2], r[3]) if r[0] > 0.5 else "missed it"}, '
                                     f'all copies\' at psi {o[0, 2]:.4f}, length {o[0, 3]:.4f}')
    fails = 0
    fails += not check(f'{name}: the tail, which rays meet a body past psi_min (zone_tail.gdshaderinc)',
                       not wrong and len(rows) == TAIL_CASES and hits >= TAIL_CASES // 5,
                       f'{len(rows)} rays, {hits} meet one ({onf} on the far fillet or out), {graze} grazing or ill-posed; '
                       f'{time.time() - t0:.0f} s' + ''.join('\n    ' + w for w in wrong[:10]))
    fails += not check(f'{name}: the tail, every ray that meets a body within its sectors of the view (tail_band, tail_sector)',
                       not outside, f'{len(outside)} not' + ''.join('\n    ' + w for w in outside[:10]))
    fails += not check(f'{name}: the tail, every way in within its copy\'s strip or the band past them, and found there (tail_strip)',
                       not strip_bad and min(in_strip, in_band) >= TAIL_CASES // 20, f'{in_strip} in strips, {in_band} in the band past them, {no_strips} of bodies without strips; '
                       f'{len(strip_bad)} not' + ''.join('\n    ' + w for w in strip_bad[:10]))
    fails += not check(f'{name}: the tail, the way in', over <= ALPHA_TOL and worst_a <= ALPHA_TOL,
                       f'off the reference\'s by {worst_p:.1e} m, its length by {worst_len:.1e} m at most, past {TAIL_POINT:.0e} m '
                       f'{over:.1e} rad of its way seen from the eye (limit {ALPHA_TOL:.0e}; ways up to {deepest:.0f} m); '
                       f'the GPU\'s ray {worst_a:.1e} rad off its launch (limit {ALPHA_TOL:.0e})')
    return fails


UNROLLED_CASES = 100000      # rays a throat at bodies all over the cylinder: a miss one in fifty thousand shows
UNROLLED_SIDES = 20000       # and into cubes by a face almost edge on, where the search once missed one in 200
UNROLLED_WINDOW = 801        # the exact reference's samples across a copy, then a bisection of the way in


def unrolled_rays(S, rng, n):
    """Rays along the throat's cylinder at bodies there, seven in ten at cubes: (mode 15's rows, which
    bodies reach over the cylinder's end). Eyes and bodies anywhere on it, from the first turn to
    thousands. A fifth of the bodies reach over its end, their centre on either side of it."""
    Lc, rho = S.Lc, S.rho0
    norm = lambda v: v / np.linalg.norm(v, axis=-1, keepdims=True)
    cube = rng.uniform(size=n) < 0.7
    size = np.where(cube, rng.uniform(0.08, 0.4, n), rng.uniform(0.04, 0.4, n))
    reach = np.where(cube, 2 * size, 1.02 * size) + 1e-3
    el, way = rng.uniform(-Lc + 0.01, Lc - 0.01, n), rng.choice([-1.0, 1.0], n)
    room = Lc - way * el - 2 * reach          # along the way past the eye, the whole body before the end
    over = rng.uniform(size=n) < 0.2
    lb = np.where(over, way * (Lc + rng.uniform(-1, 1, n) * size), el + way * (reach + rng.uniform(size=n) * np.maximum(room, 0)))
    psi_min = rng.choice([np.pi, 2 * np.pi, (ZONE_IMAGES - 1) * np.pi], n)
    deep = rng.uniform(size=n) < 0.4
    turn = psi_min + np.where(deep, np.exp(rng.uniform(np.log(4), np.log(TAIL_DEEP), n)), rng.uniform(0, 6 * np.pi, n))
    en = norm(rng.normal(size=(n, 3)))
    t = rng.normal(size=(n, 3))
    t = norm(t - (t * en).sum(1, keepdims=True) * en)
    # the centre near where the ray is after that turn, off its plane by up to the body's reach
    off = rng.uniform(-1, 1, n) * reach / rho
    rb = S.r(np.abs(lb))
    nc = norm(np.cos(off)[:, None] * (np.cos(turn)[:, None] * en + np.sin(turn)[:, None] * t) + np.sin(off)[:, None] * np.cross(en, t))
    C = np.c_[rb[:, None] * nc, S.w(lb)]
    a1 = norm(np.cross(nc, rng.normal(size=(n, 3))))
    Q = np.linalg.qr(rng.normal(size=(n, 3, 3)))[0]
    Q[rng.uniform(size=n) < 0.3] = np.eye(3)  # faces straight along the throat
    T = np.stack([np.c_[np.asarray(S.dr(lb))[:, None] * nc, S.dw(lb)], np.c_[a1, np.zeros(n)], np.c_[np.cross(nc, a1), np.zeros(n)]], 1)
    E = np.einsum('nij,njk->nik', Q, T)
    # aimed across the body and a little past it, in the turn and along l
    lam = (way * (lb - el) + rng.uniform(-1.3, 1.3, n) * reach) / (turn + rng.uniform(-1.3, 1.3, n) * reach / rho)
    ok = np.where(over, way * (lb - el) > 2 * reach, room > 0.05) & (lam > 1e-4)
    a = np.arctan2(rho, lam)
    D = np.c_[way * np.cos(a), np.sin(a)[:, None] * t]
    return np.c_[el, en, D, C, E[:, 0], E[:, 1], size, cube, psi_min, np.zeros(n)][ok], over[ok]


def unrolled_sides(S, rng, n):
    """Rays along the throat's cylinder that go into a cube there by a face almost edge on: mode 15's rows.
    The face is square to the way round the throat across the ray's plane, turned by up to EDGE radians,
    and the ray's plane crosses it. There a ray gains on the face a few centimetres a radian, and float32's
    last digit of a place on it is a microradian of the turn."""
    EDGE = 0.03
    Lc, rho = S.Lc, S.rho0
    norm = lambda v: v / np.linalg.norm(v, axis=-1, keepdims=True)
    size = rng.uniform(0.08, 0.4, n)
    el, way = rng.uniform(-Lc + 0.01, Lc - 0.01, n), rng.choice([-1.0, 1.0], n)
    room = Lc - way * el - 4 * size
    lb = el + way * (2 * size + rng.uniform(size=n) * np.maximum(room, 0))
    psi_min = rng.choice([np.pi, 2 * np.pi, (ZONE_IMAGES - 1) * np.pi], n)
    turn = psi_min + rng.uniform(0.5, 6 * np.pi, n)       # the whole cube past psi_min
    en, t = norm(rng.normal(size=(n, 3))), rng.normal(size=(n, 3))
    t = norm(t - (t * en).sum(1, keepdims=True) * en)
    m = np.cross(en, t)
    # the point aimed at: so far along the face across the throat, and along l, from its middle
    edge, across, along = rng.uniform(-EDGE, EDGE, n), rng.uniform(-1, 1, n) * size, rng.uniform(-1, 1, n) * size
    off = -(rng.choice([-1.0, 1.0], n) * size * np.cos(edge) + across * np.sin(edge)) / rho
    nc = np.cos(off)[:, None] * (np.cos(turn)[:, None] * en + np.sin(turn)[:, None] * t) + np.sin(off)[:, None] * m
    a = norm(m - (m * nc).sum(1, keepdims=True) * nc)
    a = np.cos(edge)[:, None] * a + np.sin(edge)[:, None] * np.cross(nc, a)
    lam = (way * (lb - el) + along) / (turn - across * np.cos(edge) / rho)
    ok = (room > 0.05) & (lam > 1e-4)
    alpha = np.arctan2(rho, lam)
    D = np.c_[way * np.cos(alpha), np.sin(alpha)[:, None] * t]
    L, zero = np.c_[np.zeros((n, 3)), np.ones(n)], np.zeros(n)
    return np.c_[el, en, D, rho * nc, lb, L, a, zero, size, np.ones(n), psi_min, zero][ok]


def unrolled_first(S, rows, over, sigma):
    """(the turn each ray first goes into its body at, past psi_min: inf at none, nan where that copy's way in
    isn't between the samples; the copy). On the unrolled cylinder the ray is a line, l = l_C + d + lam x at the
    angle x off the centre's. The body's own definition gives the stretch of l it takes up at each x, so
    the lines that meet it are those of one interval of d."""
    Lc, rho = S.Lc, S.rho0
    el, en, D, C, size, cube, psi_min = rows[:, 0], rows[:, 1:4], rows[:, 4:8], rows[:, 8:12], rows[:, 20], rows[:, 21] > 0.5, rows[:, 22]
    m, dot = len(rows), lambda a, b: (a * b).sum(-1)
    t = D[:, 1:] / np.linalg.norm(D[:, 1:], axis=1, keepdims=True)
    sa, way = (rho + 2 * S.R * sigma) / rho, np.sign(D[:, 0])
    lam = rho * np.sqrt(np.maximum((1 - sa) * (1 + sa), 0.0)) / sa
    axes = np.stack([rows[:, 12:16], rows[:, 16:20], np.array([normal4(S, c) for c in C])], 1)
    axes = np.concatenate([axes, np.linalg.svd(axes)[2][:, 3:]], 1)
    ce, ct, c2 = dot(C[:, :3], en), dot(C[:, :3], t), dot(C[:, :3], C[:, :3])
    psi_c, A = np.arctan2(ct, ce), np.hypot(ct, ce)
    r2 = np.where(cube, 2 * size, size) ** 2 - (c2 - A * A)
    X = np.arccos(np.clip(1 - r2 / (2 * rho * A), -1, 1)) * 1.0001
    # a cube's slab at x, away from the axis's own share of l: along en, along t, the centre's
    ae, at, ac = (np.einsum('mik,mk->mi', axes[:, :, :3], v)[..., None] for v in (en, t, C[:, :3]))
    along, half = (axes[:, :, 3] * way[:, None])[..., None], size[:, None, None]
    flat = np.abs(along) < 1e-12
    along = np.where(flat, 1.0, along)
    end = np.where(over, Lc - way * C[:, 3], np.inf)[:, None]      # only what is on the cylinder

    def stretch(x):
        """(least, greatest) way * (l - l_C) of the body at angles x [m, j]; least past greatest: nothing."""
        co, si = rho * np.cos(psi_c[:, None] + x), rho * np.sin(psi_c[:, None] + x)
        f = co[:, None] * ae + si[:, None] * at - ac
        u, v = (-half - f) / along, (half - f) / along
        inside = np.where(np.abs(f) <= half, -np.inf, np.inf)
        lo = np.where(flat, inside, np.minimum(u, v)).max(1)
        hi = np.where(flat, -inside, np.maximum(u, v)).min(1)
        ball = size[:, None] ** 2 - (rho * rho + c2[:, None] - 2 * (co * ce[:, None] + si * ct[:, None]))
        chord = np.where(ball >= 0, np.sqrt(np.maximum(ball, 0)), -np.inf)
        return np.where(cube[:, None], lo, -chord), np.minimum(np.where(cube[:, None], hi, chord), end)

    def least(pick):
        """The least pick(lo, hi, lam x) over the section, by samples ever closer round the least one."""
        middle, half, best = np.zeros(m), X.copy(), np.full(m, np.inf)
        for k in range(7):
            j = 129 if k == 0 else 17
            x = middle[:, None] + half[:, None] * np.linspace(-1, 1, j)
            lo, hi = stretch(x)
            v = np.where(lo <= hi, pick(lo, hi, lam[:, None] * x), np.inf)
            i = v.argmin(1)
            better = v[np.arange(m), i] < best
            best = np.where(better, v[np.arange(m), i], best)
            middle = np.where(better, x[np.arange(m), i], middle)
            half *= 2.2 / (j - 1)
        return best

    d0, d1 = least(lambda lo, hi, z: lo - z), -least(lambda lo, hi, z: z - hi)
    step, start = 2 * np.pi * lam, way * (el - C[:, 3]) + lam * psi_c
    first = psi_min - psi_c
    n = np.maximum(np.ceil((np.where(np.isfinite(d0), d0, 0) - start) / step), np.ceil((first - X) / (2 * np.pi)))
    d = start + step * n
    # the way into that copy: from out of it to in it, past psi_min
    a, b, found = np.maximum(-X, first - 2 * np.pi * n), X.copy(), None
    for k in range(6):
        x = a[:, None] + (b - a)[:, None] * np.linspace(0, 1, 129 if k == 0 else 17)
        lo, hi = stretch(x)
        z = d[:, None] + lam[:, None] * x
        in_ = (lo <= z) & (z <= hi)
        i = np.maximum(in_.argmax(1), 1)
        found = in_.any(1) & ~in_[:, 0] if k == 0 else found
        a, b = x[np.arange(m), i - 1], x[np.arange(m), i]
    meets = np.isfinite(d0) & (d <= d1) & (r2 > 0)
    return np.stack([np.where(meets, np.where(found, psi_c + 2 * np.pi * n + b, np.nan), np.inf), n])


def unrolled_checks(name, S, gpu, rng):
    """The search on the throat's cylinder (zone_tail.gdshaderinc, tail_cylinder) on many more rays than
    DOP853 could follow: unrolled_rays and unrolled_sides. Along the cylinder a ray is a line of the
    unrolled half-surface. Its first way in is unrolled_first's, in float64. Where the GPU's is another,
    or that one isn't known (nan), each copy is sampled across the line by the body's own definition, and
    if need be 250 times as densely. Of the bodies over the cylinder's end only their part on the
    cylinder is asked about. Limits as tail_checks'."""
    Lc, rho = S.Lc, S.rho0
    t0 = time.time()
    rows, over = unrolled_rays(S, rng, UNROLLED_CASES)
    sides = unrolled_sides(S, rng, UNROLLED_SIDES)
    rows, over = np.r_[rows, sides], np.r_[over, np.zeros(len(sides), bool)]
    out = gpu.run(15, rows, in_per=6, out_per=4).reshape(-1, 4, 4).astype(float)
    rows = np.asarray(rows, np.float32).astype(float)
    parts = [slice(i, i + 5000) for i in range(0, len(rows), 5000)]
    first, copy = np.concatenate([unrolled_first(S, rows[p], over[p], out[p, 3, 0]) for p in parts], 1)
    hit, psi = out[:, 0, 0] > 0.5, out[:, 0, 2]
    sa = (rho + 2 * S.R * out[:, 3, 0]) / rho
    # m: a hundredth of a pixel that far
    seen = ALPHA_TOL * psi * np.hypot(rho, rho * np.sqrt(np.maximum((1 - sa) * (1 + sa), 0)) / sa)
    with np.errstate(invalid='ignore'):
        off = np.abs(psi - first) * rho - seen
    agree = np.where(hit, off <= TAIL_POINT, first == np.inf)
    past = over & hit & (out[:, 2, 0] > 0.5) & (first == np.inf)     # met past the cylinder: not asked about
    rows, over, out, first, copy, agree, hit, off = (v[~past] for v in (rows, over, out, first, copy, agree, hit, off))
    hits, worst = int((agree & hit).sum()), float(np.max(off[agree & hit], initial=0.0))
    wrong, graze, thin, asked = [], 0, 0, np.nonzero(~agree)[0]
    for o, row, ends, n_first in zip(out[asked], rows[asked], over[asked], copy[asked]):
        el, en, D, C, size, cube, psi_min = row[0], row[1:4], row[4:8], row[8:12], row[20], row[21] > 0.5, row[22]
        t = D[1:] / np.linalg.norm(D[1:])
        sa = (rho + 2 * S.R * o[3, 0]) / rho      # the GPU's own ray, by its sigma
        lam = np.sign(D[0]) * rho * np.sqrt(max((1 - sa) * (1 + sa), 0.0)) / sa
        axes = np.array([row[12:16], row[16:20], normal4(S, C)])
        axes = np.vstack([axes, np.linalg.svd(axes)[2][3]])
        psi_c = np.arctan2(C[:3] @ t, C[:3] @ en)
        A2 = (C[:3] @ t) ** 2 + (C[:3] @ en) ** 2
        r = 2 * size if cube else size
        q2 = r * r - (C[:3] @ C[:3] - A2)
        def out_of(n, x):
            ph = psi_c + x
            P = np.c_[rho * (np.cos(ph)[:, None] * en + np.sin(ph)[:, None] * t), el + lam * (ph + 2 * np.pi * n)] - C
            g = np.abs(P @ axes.T).max(1) - size if cube else np.linalg.norm(P, axis=1) - size
            return np.where(np.abs(P[:, 3] + C[3]) > Lc, np.maximum(g, 1.0), g) if ends else g
        def entry(n, x):
            """The way into copy n past psi_min between the samples x: (psi, how deep it then goes)."""
            g, first = out_of(n, x), psi_min - psi_c - 2 * np.pi * n
            for i in np.nonzero((g[:-1] > 0) & (g[1:] <= 0) & (x[1:] >= first))[0]:
                a, c = x[i], x[i + 1]
                for _ in range(4):            # to 1e-9 rad, thirty points at a time
                    m = np.linspace(a, c, 32)
                    k = np.argmax(out_of(n, m) <= 0)
                    a, c = m[max(k - 1, 0)], m[k]
                if c >= first:
                    return psi_c + 2 * np.pi * n + c, -g[i + 1:][np.cumsum(g[i + 1:] > 0) == 0].min()
            return None
        ref = None
        if q2 > 0:
            d = np.arccos(max(1 - q2 / (2 * rho * np.sqrt(A2)), -1.0)) * 1.001 + 1e-3
            l0, dl = el + lam * psi_c - C[3], 2 * np.pi * lam
            n0, n1 = sorted(((-r - abs(lam) * d - l0) / dl, (r + abs(lam) * d - l0) / dl))
            n0 = max(np.ceil(n0), np.ceil((psi_min - psi_c - d) / (2 * np.pi)))
            x = np.linspace(-d, d, UNROLLED_WINDOW)
            for n in np.arange(n0, np.floor(n1) + 1):
                ref = entry(n, x)
                if ref:
                    break
        hit = o[0, 0] > 0.5
        if ends and hit and o[2, 0] > 0.5 and ref is None:
            continue                          # met past the cylinder
        seen = lambda psi: ALPHA_TOL * psi * np.hypot(rho, lam)
        if hit and (ref is None or (ref[0] - o[0, 2]) * rho > TAIL_POINT + seen(o[0, 2])):
            # in sooner than that: by a corner thinner than the samples, or only next to the body there
            n = round((o[0, 2] - psi_c) / (2 * np.pi))
            at = o[0, 2] - psi_c - 2 * np.pi * n
            close = entry(n, np.linspace(-d, d, 250 * UNROLLED_WINDOW)) if q2 > 0 else None
            if close is None or abs(close[0] - o[0, 2]) * rho > TAIL_POINT + seen(o[0, 2]):
                if out_of(n, np.array([at])).max() < TAIL_GRAZE + seen(o[0, 2]):
                    graze += 1
                    continue
            thin += close is not None
            ref = close or ref
        if not hit and ref is None and q2 > 0:
            ref = entry(n_first, np.linspace(-d, d, 250 * UNROLLED_WINDOW))
            thin += ref is not None
        if ref and not (hit and abs(o[0, 2] - ref[0]) < np.pi):
            n = round((ref[0] - psi_c) / (2 * np.pi))
            before = psi_min - psi_c - 2 * np.pi * n
            if before > -d and out_of(n, np.linspace(-d, before, UNROLLED_WINDOW)).min() < TAIL_GRAZE + seen(ref[0]):
                continue                      # in that copy, or next to it, before psi_min too: a nearer image's
        if ref and hit and abs(o[0, 2] - ref[0]) < np.pi:
            hits += 1
            worst = max(worst, abs(o[0, 2] - ref[0]) * rho - seen(ref[0]))
        elif ref and ref[1] < TAIL_GRAZE + seen(ref[0]):
            graze += 1
        elif ref or hit:
            wrong.append(f'{"cube" if cube else "ball"} of {size:.3f} m, eye l {el:.3f}, body l {C[3]:.3f}: '
                         + (f'met at psi {o[0, 2]:.4f}' if hit else 'missed') + ', the reference '
                         + (f'meets it at {ref[0]:.4f}, {ref[1]:.1e} m deep' if ref else 'misses it'))
    fails = not check(f'{name}: the tail along the cylinder, the first copy a ray meets (tail_cylinder)', not wrong,
                      f'{len(rows)} rays, {hits} meet one, {graze} grazing, {len(wrong)} wrong; {len(asked)} looked at closely, '
                      f'{thin} of them a corner thinner than the samples; {time.time() - t0:.0f} s' + ''.join('\n    ' + w for w in wrong[:10]))
    fails += not check(f'{name}: the tail along the cylinder, the way in', worst <= TAIL_POINT,
                       f'{worst:.1e} m off at most past {ALPHA_TOL:.0e} rad seen from the eye (limit {TAIL_POINT:.0e})')
    return fails


LINES = '''#version 430
#define GRAVITY
#define FLOOR_IN_ZONE
layout(local_size_x=64) in;
uniform vec4 g_prof; uniform vec4 g_prof2; uniform vec4 g_tabx; uniform sampler2D g_tab; uniform float g_lift;
uniform float g_beta; uniform vec4 g_grav; uniform sampler2D g_gravtab;
uniform float px;
layout(std430, binding=0) buffer In { vec4 inp[]; };        // a row of the picture's pixels along the floor: x, y and wd there (GeoFloor), the universe
layout(std430, binding=1) buffer Out { float outp[]; };     // what the lines leave of the floor's colour
// (the shaders)
vec4 place(uint i) {
	vec4 at = inp[i];
	float r = length(vec3(at.xy, g_lift));
	return r >= g_prof2.x ? look_ground_at(at.xy, at.w) : look_ground_in(at.xy, at.z, at.w * geo_l_at(r, at.z));
}
void main() {
	uint i = gl_GlobalInvocationID.x;
	vec4 a = place(i);
	outp[i] = look_grav_floor(a, abs(place(i ^ 1u).w - a.w), px).y;
}'''
LINE_LENGTHS = (0.0, 0.5, 1.0, 2.0, 2.25, 2.5, 3.0, 5.0, 8.0, 20.19, 40.0, 60.0, 79.37, 80.0)     # m, of the cylinder: the menu's from end to end
LINE_NEAR = (-1e-2, -1e-3, -1e-4, 1e-4, 1e-3, 1e-2)     # m off the length where the field outside is 1 g everywhere
LINE_LIFTS = (-5.64, -4.4, -2.0, 0.0, 1.0, 2.9, 2.98, 4.0, 4.4, 5.64, 20.0)      # m
# a row's pixels: m of l each, or 'out': what an eye over the floor 3 m from the throat's middle sees from there out to the horizon, past which the last is the
# sky's, or 'back': what one LINE_FROM m away sees of the floor up to the throat; how many of the picture's pixels each is; the universe
LINE_ROWS = ((0.001, 1.0, 1), (0.001, 3.0, -1), (0.02, 1.0, -1), (0.02, 3.0, 1), (0.04, 1.0, 1), ('out', 1.0, 1), ('out', 3.0, -1), ('back', 1.0, -1), ('back', 2.0, 1))
LINE_EYE, LINE_ANGLE, LINE_FROM = 1.3, 1.32e-3, 42.0    # m; of a metre ahead a picture's pixel (the headset's); m
LINE_FAR = 60.0                 # m of the floor past the zone
LINE_APART = 5                  # pixels: crossings as near to one another run together: a line reaches 1.7 to each side,
LINE_EDGE = 12                  # and those as near to the zone's edge, where the field may only touch 1 g
LINE_SPARSE = 0.12              # a line whose fellows are denser than one in so many pixels may begin to fade
LINE_END = 1.0                  # and nearer than that to its row's end a line is not whole in it (at the throat's middle it has its like on the other side)
# what a line takes of the floor's colour, in pixels: its darkness times its width (LOOK_LINE to each side, twice that at 1 g)
LINE_ONE, LINE_THIN = 0.9 * 2.4, 0.4 * 1.2
LINE_WIDTH = 0.05               # and of that it may be off, and more by half the share a pixel is of the way to the throat's centre: over a wide one the field bends, and the fading begins at its edge,
LINE_PLACE = 0.5                # and pixels off its place: a pixel that covers several of the picture's is wider than a line, which then has one or two of them


def line_throats():
    """The throats the lines are looked at on: the app's radii at each length, the first of them where the field outside is 1 g everywhere, and PROFILES."""
    rho0, _, R = app_profile()
    still = optimize.brentq(lambda length: Gravity(Space(rho0, 0.5 * length + R, R)).beta, 2.0, 3.0, xtol=1e-14)
    lengths = [still, *(still + d for d in LINE_NEAR), *LINE_LENGTHS]
    return [(rho0, 0.5 * length + R, R) for length in lengths] + list(PROFILES.values())


def line_checks():
    """The gravity view's lines along the floor, rows of pixels straight away from the throat's middle, against where gravity crosses their levels
    in float64 (ref/gravity.py): what they take of the floor's colour at each crossing, where, and between them."""
    ctx = moderngl.create_standalone_context(backend='egl', require=430)
    geometry = '\n'.join((SHADERS / f'{name}.gdshaderinc').read_text() for name in ('layout', 'geo', 'look'))
    head, kernel = LINES.split('// (the shaders)\n')
    prog = ctx.compute_shader(head + godot_literals(geometry) + kernel)
    throats = line_throats()
    given = app.uploads(throats)
    cases = [(Space(*t), up, up['g_beta']) for t, up in zip(throats, given)]
    cases.append((*cases[0][:2], 0.0))              # and with beta nought to the last digit
    seen, wrong, worst, together, rows, stray = {True: 0, False: 0}, [], [0.0] * 3, 0, 0, 0.0
    for S, up, beta in cases:
        G = Gravity(S)
        G.beta = G.beta if beta else 0.0
        prog['g_beta'] = beta
        for name in ('g_prof', 'g_prof2', 'g_grav'):
            prog[name] = up[name]
        table = ctx.texture(up['g_gravtab'].shape[1::-1], 4, dtype='f4', data=up['g_gravtab'].tobytes())
        table.repeat_x = table.repeat_y = False     # (its filter is linear, as the app's sampler)
        table.use(0)
        for lift in LINE_LIFTS:
            prog['g_lift'] = lift
            one, others = G.crossings(lift)
            inner = S.rho0 if S.Lc else S.rmin
            start = 0.0 if abs(lift) <= inner else S.L + abs(lift) - S.Rout if abs(lift) >= S.Rout else S.Lc + S.R * (np.arccos(1 - (abs(lift) - S.rho0) / S.R) - S.th0)
            for wide, px, sheet in LINE_ROWS:
                if isinstance(wide, str):
                    down = np.arange(1, int(1 / (px * LINE_ANGLE)) // 64 * 64 + 1) * px * LINE_ANGLE
                    if wide == 'out':
                        # from the zone's edge if that is farther; then the sky, at look_ground_at's 1e5 m
                        rho = max(3.0, np.sqrt(max(S.Rout**2 - lift**2, 0.0))) + np.r_[LINE_EYE / down[:0:-1], 1e5]
                        l = S.L + np.hypot(rho, lift) - S.Rout
                    else:
                        l = S.L + np.hypot(np.maximum(LINE_FROM - LINE_EYE / down, 0.0), lift) - S.Rout
                        l = l[l > max(start, S.L)]
                        l = l[:len(l) // 64 * 64]
                else:
                    l = np.arange(start + 0.5 * wide, S.L + LINE_FAR, wide)
                    l = l[:len(l) // 64 * 64]
                r = S.r(l)
                rho = np.sqrt(np.maximum((r - lift) * (r + lift), 0))
                bi = ctx.buffer(np.c_[0.8 * rho, 0.6 * rho, S.h - S.w(l), 0 * l + sheet].astype('f4').tobytes())
                bo = ctx.buffer(reserve=4 * len(l))
                bi.bind_to_storage_buffer(0)
                bo.bind_to_storage_buffer(1)
                prog['px'] = px
                prog.run(len(l) // 64)
                ink = 1 - np.frombuffer(bo.read(), 'f4').astype(float)
                if wide == 'out':
                    ink[-1] = 0.0           # the sky shows no floor
                bi.release()
                bo.release()
                rows += 1
                what = f'radii {S.rho0}, {S.R} m, length {2 * S.Lc:.6f} m, beta {beta:+.1e}, centre {lift} m, universe {"AB"[sheet < 0]}, ' \
                    + (f'an eye looking {wide}' if isinstance(wide, str) else f'{1000 * wide:.0f} mm a pixel') + f', a pixel of {px:.0f}'
                at, worth = np.r_[one, others], np.r_[0 * one + LINE_ONE, 0 * others + LINE_THIN] / px
                order = np.argsort(at)
                at, worth = at[order], worth[order]
                worth, at = worth[(at > l[0]) & (at < l[-2])], at[(at > l[0]) & (at < l[-2])]
                step, rho = np.interp(at, l, np.gradient(l)), np.sqrt(np.maximum(S.r(at)**2 - lift**2, 1e-12))
                # how dense a line's fellows are, or for that of 1 g how much of the way across its ring a pixel of the picture is
                crowd = np.where(worth == LINE_ONE / px, step / px * np.hypot(1, S.dr(at) * lift / rho) / (2 * rho), np.abs(G.floor_level(at + step, lift) - G.floor_level(at, lift)))
                bent = 0.5 * step / S.r(at)
                at = np.interp(at, l, np.arange(len(l)))            # in pixels
                edge = np.interp(S.L, l, np.arange(len(l)), left=(S.L - l[0]) / (l[1] - l[0]) if abs(lift) < S.Rout else -1e9)        # (over the zone the floor has none)
                gap = np.diff(np.r_[-np.inf, at, np.inf])
                alone = (np.minimum(gap[1:], gap[:-1]) > LINE_APART) & (at > (LINE_APART if l[0] < l[1] - l[0] else LINE_END)) & (at < len(l) - 1 - LINE_END) & (np.abs(at - edge) > LINE_EDGE)
                rest = ink.copy()
                t0, t3 = G.floor_level(l[[0, 3]], lift)
                turns = l[0] < l[1] - l[0] and abs(t0 - max(round(t0), 1)) < abs(t3 - t0)

                def taken(x, reach=3):
                    """What the lines take within reach pixels of the pixel x, and where; only once."""
                    i = np.arange(max(round(x) - reach, 0), max(min(round(x) + reach + 1, len(l)), 0))
                    here, rest[i] = rest[i], 0.0
                    return here.sum(), (here * i).sum() / max(here.sum(), 1e-9)
                for x, w, apart, dense, bend in zip(at, worth, alone, crowd, bent):
                    if apart and dense < LINE_SPARSE:         # (else it fades)
                        took, where = taken(x)
                        seen[w == LINE_ONE / px] += 1
                        far = isinstance(wide, str)
                        worst[far] = max(worst[far], abs(took / w - 1))
                        worst[2] = max(worst[2], abs(where - x))
                        if abs(took / w - 1) > LINE_WIDTH + bend or abs(where - x) > LINE_PLACE:
                            wrong.append(f'{what}: the line at l {np.interp(x, np.arange(len(l)), l):.4f} is {took / w:.2f} as wide as it must be, {where - x:+.2f} px off')
                # The rest run together, or fade. At the zone's edge the field may come so near to the 1 g outside that it is next to a crossing, and in the
                # throat's middle, where it turns back, to any level it is as near to as it changes over three pixels
                for x, w in [*zip(at[~alone], worth[~alone]), (edge, LINE_ONE / px), *[(0.0, LINE_THIN / px)] * int(turns)]:
                    together += 1
                    took = taken(x, LINE_EDGE // 2 if x == edge else 3)[0]
                    if took > 2 * worth[np.abs(at - x) <= LINE_EDGE].sum() + 2 * w:
                        wrong.append(f'{what}: the lines next to l {np.interp(x, np.arange(len(l)), l):.4f} are {took / w:.2f} as wide as one')
                for x, w in zip(at[alone & (crowd >= LINE_SPARSE)], worth[alone & (crowd >= LINE_SPARSE)]):
                    took = taken(x)[0]
                    if took > (1 + LINE_WIDTH) * w:
                        wrong.append(f'{what}: the line at l {np.interp(x, np.arange(len(l)), l):.4f} is {took / w:.2f} as wide as it must be')
                stray = max(stray, rest.sum() * px)
                if rest.sum() * px > LINE_THIN * LINE_WIDTH:
                    wrong.append(f'{what}: lines where gravity crosses no level, {(rest > 0.02).sum()} pixels, the first at l {l[np.argmax(rest > 0)]:.4f} (the zone ends at {S.L:.4f})')
    return int(not check('the gravity view\'s lines on the floor', not wrong and min(seen.values()) > 0,
                         f'{rows} rows of pixels, {seen[True]} crossings of 1 g and {seen[False]} of other levels, the lines within {100 * worst[0]:.1f}% of their width, '
                         f'from an eye far off {100 * worst[1]:.0f}%, and {worst[2]:.2f} px of their place, {together} places where they run together or may, {stray:.1e} px elsewhere; {len(wrong)} wrong' + ''.join('\n    ' + w for w in wrong[:20])))


def numbers_check():
    """Every number of the shaders the same float32 as Godot writes it into GLSL."""
    changed, count, files = [], 0, 0
    for path in sorted(SHADERS.iterdir()):
        if path.suffix not in ('.gdshader', '.gdshaderinc'):
            continue
        files += 1
        src = path.read_text()
        for m in TOKEN.finditer(src):
            if m['number']:
                count += 1
                if np.float32(float(m[0])) != np.float32(float(godot_number(m[0]))):
                    n = 1 + src.count('\n', 0, m.start())
                    changed.append(f'{path.name}:{n} {m[0]} -> {godot_number(m[0])}')
    return int(not check('the shaders\' numbers as Godot writes them', not changed and count > 0,
                         f'{count} numbers in {files} files, {len(changed)} changed' + ''.join(f'\n    {c}' for c in changed)))


CHECKS = ('numbers', 'profile', 'images', 'paths', 'exit', 'zone', 'tail', 'floor', 'gravity')
# the pieces run apart: (the check that asks for it, its name), the longest first
PIECES = (('zone', 'mesh'), ('zone', 'zone'), ('exit', 'exit'), ('paths', 'paths'), ('tail', 'tail'),
          ('profile', 'profile'), ('images', 'images'), ('floor', 'floor'))


class UsageError(ValueError):
    """A bad command line. Let numerical ValueErrors keep their traceback."""


def piece_checks(index, piece, path):
    """PROFILES' index-th throat's piece of the checks, on a GPU context of its own, with random draws
    of its own (seeded by the throat and the piece; the variations of the radii take the app's); path:
    what the app gives the shaders of PROFILES."""
    if index not in range(len(PROFILES)):
        raise UsageError(f'no profile {index} for {piece}')
    if piece not in {p for _, p in PIECES}:
        raise UsageError(f'unknown GPU piece {piece!r}')
    ctx = moderngl.create_standalone_context(backend='egl', require=430)
    name, prof = list(PROFILES.items())[index]
    seed = int(os.environ.get('REF_SEED', 0))
    rng = np.random.default_rng([index if name in STANDARD else 0, [p for _, p in PIECES].index(piece)] + [seed] * (seed > 0))
    S = Space(*prof)
    uploads = app.load(path)[index]
    gpu = Gpu(ctx, S, uploads)
    if piece == 'profile':
        return profile_checks(name, S, gpu, Gpu(ctx, S, uploads, faults=True), rng) + flat_checks(name, S, gpu, rng)
    if piece == 'images':
        return image_checks(name, S, gpu, Gpu(ctx, S, uploads, faults=True), rng)
    if piece == 'paths':
        return path_checks(name, S, gpu, rng)
    if piece == 'floor':
        return grazing_checks(name, S, gpu) + floor_checks(name, S, gpu, rng) + clear_checks(name, S, gpu, rng) \
            + nearest_checks(name, S, gpu, rng) + place_checks(name, S, gpu, rng)
    if piece == 'exit':
        return exit_checks(name, S, gpu, rng)
    if piece == 'zone':
        return zone_checks(name, S, gpu, rng)
    if piece == 'mesh':
        return zone_mesh_checks(name, S, gpu, rng)
    if piece == 'tail':
        return tail_checks(name, S, gpu, rng) + (unrolled_checks(name, S, gpu, rng) if S.Lc > 0 else 0)
    raise ValueError(f'unimplemented GPU piece {piece!r}')


def selected(args):
    """Run only named checks, or exclude names prefixed with a minus."""
    for arg in args:
        if arg.removeprefix('-') not in CHECKS:
            raise UsageError(f'unknown GPU check {arg!r}. Choose from {", ".join(CHECKS)}')
    include = {arg for arg in args if not arg.startswith('-')}
    exclude = {arg[1:] for arg in args if arg.startswith('-')}
    asked = (include or set(CHECKS)) - exclude
    if not asked:
        raise UsageError('no GPU checks selected')
    return asked


def main(checks=CHECKS):
    """The numbers and gravity's lines here, then the pieces, all on one run of the app."""
    fails = numbers_check() if 'numbers' in checks else 0
    if 'gravity' in checks:
        fails += line_checks()
    asked = {piece for check, piece in PIECES if check in checks}
    if asked:
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, 'uploads.json')
            app.save(PROFILES.values(), path)
            fails += pieces(asked, path)
    print(f'FAILURES: {fails}')
    return fails


def pieces(asked, path):
    """Each throat's each piece in a process of its own (this script with --piece), as many at once as
    there are cores, the longest first; their output kept in files and printed throat by throat,
    piece by piece in the checks' order."""
    fails = 0
    runs = [(i, piece) for _, piece in PIECES for i, name in enumerate(PROFILES if piece in ('exit', 'floor') else STANDARD)
            if piece in asked]
    width = max(1, len(os.sched_getaffinity(0)))
    procs, waiting, took = {}, list(runs), {}
    def start():
        i, piece = waiting.pop(0)
        took[i, piece] = time.monotonic()
        out = tempfile.TemporaryFile('w+')
        procs[i, piece] = (subprocess.Popen([sys.executable, __file__, '--piece', str(i), piece, path],
                                            stdout=out, stderr=subprocess.STDOUT, text=True), out)
    done = {}
    try:
        while waiting and len(procs) < width:
            start()
        while len(done) < len(runs):
            for key, (proc, out) in list(procs.items()):
                if key not in done and proc.poll() is not None:
                    done[key] = proc
                    took[key] = time.monotonic() - took[key]
                    if waiting:
                        start()
            if len(done) < len(runs):
                time.sleep(0.2)
    finally:
        for proc, _ in procs.values():
            proc.kill()     # stopped halfway: nothing else ends them
    reports = dict.fromkeys(('XFAIL', 'XPASS', 'SKIP'), 0)
    order = [piece for check in CHECKS for c, piece in reversed(PIECES) if c == check]
    for i, name in enumerate(PROFILES):
        for piece in order:
            if (i, piece) not in procs:
                continue
            proc, out = procs[i, piece]
            out.seek(0)
            text = out.read()
            for status in reports:
                reports[status] += len(re.findall(f'^{status} ', text, re.M))
            last = re.findall(r'^FAILURES: (\d+)$', text, re.M)
            print(re.sub(r'^FAILURES: \d+\n?', '', text, flags=re.M), end='', flush=True)
            # its verdict, the same by its exit status, and at least one line of a check
            if not last or proc.returncode != (int(last[-1]) > 0) or not re.search('^(PASS|FAIL|SKIP) ', text, re.M):
                print(f'FAIL {name}, {piece}: its checks ended with status {proc.returncode}, {last[-1] if last else "no"} failures', flush=True)
                fails += 1
            else:
                fails += int(last[-1])
    print(f'pieces on {width} cores, seconds each: ' + ', '.join(
        f'{list(PROFILES)[i]} {piece} {took[i, piece]:.0f}' for i, piece in runs))
    print('Reports: ' + ', '.join(f'{status} {count}' for status, count in reports.items()))
    return fails


def cli(args):
    if args[:1] == ['--seed']:
        if len(args) < 2 or not args[1].isdecimal():
            raise UsageError('expected --seed N')
        os.environ['REF_SEED'] = args[1]
        args = args[2:]
    if args[:1] == ['--piece']:
        if len(args) != 4 or not args[1].isdecimal():
            raise UsageError('expected --piece PROFILE_INDEX PIECE UPLOADS')
        f = int(piece_checks(int(args[1]), args[2], args[3]))
        print(f'FAILURES: {f}')
        return f
    return main(selected(args))


if __name__ == '__main__':
    try:
        sys.exit(1 if cli(sys.argv[1:]) else 0)
    except UsageError as e:
        print(f'test_gpu.py: {e}', file=sys.stderr)
        sys.exit(2)
