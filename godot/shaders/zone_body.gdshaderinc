// A body in the curved zone in the plane of a ray, and a step along the ray's way to it: for the search by the way itself
// (zone_rays.gdshaderinc) and by its stretches (zone_near.gdshaderinc). After geo.gdshaderinc.

const float ZONE_PI2 = 6.28318530717959;
const int ZONE_STEPS = 96;        // steps to a body on a copy of the cylinder or on a fillet (1 or 2 on average)
const float ZONE_TOL = 1e-5;      // m: a point this near a body's surface is on it, and
const float ZONE_ULPS = 6e-7;     // the last digits of its place on the way, by which it can step no nearer, or
const float ZONE_THIN_LEAST = 2e-4; // rad: a quarter of the headset's pixel. A thinner image is not looked for between the texels
const float ZONE_SEEN = 2e-5;     // so many radians from the eye, a fortieth of the headset's pixel
const float ZONE_REACH = 1.02;    // a ball's bounding ball over its radius (zone_reach)

// ---------------------------------------------------------------- the spans of the rays' angles
// All that an eye's rays meet of a body goes by their angle chi off its outward radial direction (zone_near.gdshaderinc),
// so chi is cut into ZONE_BINS spans, for each of which the ways near a body are worked out once a frame. They are at most
// ZONE_WIDE radians wide, but the nearer to the ray that winds round the throat's narrowest place for ever (zone_parts) the narrower:
// next to it the turn grows as the logarithm of the distance off it, so there each span has no more than the same share of that
// distance, ZONE_FINE, down to ZONE_LEAST radians, past which no image is as wide as a twentieth of a pixel. The place of chi
// among them is smooth, and a whole number where the rays part by the piece of the way they start on, and at pi.
const uint ZONE_BINS = 576u;
const float ZONE_WIDE = 8.1e-3;
const float ZONE_FINE = 0.115;
const float ZONE_LEAST = 4e-5;
float zone_fold(float d) {
	float a = abs(d);
	return (d < 0.0 ? -1.0 : 1.0) * (a / ZONE_WIDE + log(1.0 + a / ZONE_LEAST) / ZONE_FINE);
}
float zone_unfold(float f) {
	float a = abs(f), d = min(a * ZONE_WIDE, ZONE_LEAST * (exp(min(ZONE_FINE * a, 20.0)) - 1.0));
	for (int i = 0; i < 5; i++) d = max(d - (zone_fold(d) - a) / (1.0 / ZONE_WIDE + 1.0 / (ZONE_FINE * (ZONE_LEAST + d))), 0.0);
	return f < 0.0 ? -d : d;
}

// The angles of an eye r off the centre: that of the ray that winds for ever, and where the rays that start on one piece of the way part from those that start on
// another: outward from inward, or out of the zone those that miss it from those that enter
vec2 zone_parts(float r) {
	return GEO_PI - vec2(geo_asin(min(g_prof2.z / r, 1.0)), r > g_prof2.x ? geo_asin(g_prof2.x / r) : 0.5 * GEO_PI);
}

// Where the places of the rays before that parting begin and how many there are to one of zone_fold's; the same of
// those past it
vec4 zone_places(vec2 parts) {
	float f0 = zone_fold(-parts.x), f1 = zone_fold(parts.y - parts.x), f2 = zone_fold(GEO_PI - parts.x);
	float many = ceil(f1 - f0), k0 = many / (f1 - f0), k1 = ceil(f2 - f1) / (f2 - f1);
	return vec4(-k0 * f0, k0, many - k1 * f1, k1);
}

float zone_place(float chi, vec2 parts, vec4 k) {
	vec2 a = chi <= parts.y ? k.xy : k.zw;
	return clamp(a.x + a.y * zone_fold(chi - parts.x), 0.0, float(ZONE_BINS) - 0.5);
}

// chi at a place of span bin
float zone_chi(float place, uint bin, vec2 parts, vec4 k) {
	bool before = float(bin) + 0.5 < k.x + k.y * zone_fold(parts.y - parts.x);
	vec2 at = before ? k.xy : k.zw;
	return clamp(parts.x + zone_unfold((place - at.x) / at.y), before ? 0.0 : parts.y, before ? parts.y : GEO_PI);
}

// ---------------------------------------------------------------- a body
// How far from its centre in R^4 a body reaches: of a cube's 4D box [-s, s]^4 the space's points along the
// normal are no further off than it bends over the corners' sqrt(3) s; a ball's bounding ball is a hair wider than itself, so that a window's edge (where the ray leaves the
// bounding ball) is never on its surface, where float32 would put the window's start inside it (no way
// in there).
float zone_reach(bool cube, float size) {
	if (!cube) return ZONE_REACH * size;
	float R = min(g_prof.y, g_prof2.z), d = 1.7320508 * size;
	float t = min(d < R ? d * d / (R + sqrt((R - d) * (R + d))) : size, size);
	return 1.0001 * sqrt(d * d + t * t);
}

// A body as a ray's plane has it: a ball's centre there and how far it is off the plane; a cube's
// four slabs, |slab p - offset| < size.
struct ZoneBody {
	vec3 c;
	float off;
	mat4 slab;         // (its last column nought: Godot's shaders have no mat3x4)
	vec4 offset;
	float size;
	float ball;        // the radius of a ball round it (a ball's own)
	bool cube;
};

// E3, N: the cube's axis -E1 x E2 x N and the space's normal at C
ZoneBody zone_body(bool cube, vec4 C, vec4 E1, vec4 E2, vec4 E3, vec4 N, float size, vec3 en, vec3 t) {
	ZoneBody q;
	q.cube = cube;
	q.size = size;
	q.ball = cube ? zone_reach(true, size) : size;
	q.c = vec3(dot(C.xyz, en), dot(C.xyz, t), C.w);
	q.off = dot(C.xyz, cross(en, t));
	q.slab = mat4(vec4(dot(E1.xyz, en), dot(E2.xyz, en), dot(E3.xyz, en), dot(N.xyz, en)),
			vec4(dot(E1.xyz, t), dot(E2.xyz, t), dot(E3.xyz, t), dot(N.xyz, t)), vec4(E1.w, E2.w, E3.w, N.w), vec4(0.0));
	q.offset = vec4(dot(E1, C), dot(E2, C), dot(E3, C), dot(N, C));
	return q;
}

// How far on from the point p the body may be reached at the soonest, the way going along dp (unit): 0 on it or in
// it. No shape of the throat or the body lets a step pass a way in, and near one the steps are Newton's. The way is a
// geodesic, so it bends along the space's normal, by no more than bend; that lies across a point d away by at most
// d / near_ of itself, near_ the space's reach (the smaller of the fillet's and the throat's radii: Federer), and no
// further off in d's own direction than half as much. Hence, while d < near_,
// - the square of the distance from the body's centre changes as s^2 along it, or by a share of bend d^2 / (2 near_)
//   less. That is where it comes into a ball, or that it passes it, and that having passed it does not come back;
// - of a cube's four slabs |v| - size, linear in the point, those of its own axes change at a rate that changes by no
//   more than bend d / near_, and the normal's by bend: a root of g + dg s - b s^2 / 2, the furthest of the slabs'.
// Further off, and by a crease, whose reach is nought, all of that is bend. along: the body and all it covers moved
// by up to that much along w either way. tol: a point so near a surface is on it.
float zone_step(ZoneBody q, vec3 p, vec3 dp, float bend, float along, float tol) {
	vec3 d = p - q.c;
	float D = sqrt(dot(d, d) + q.off * q.off), dD = dot(d, dp) / max(D, GEO_TINY20), ball = q.ball + along, far = max(D, ball);
	float near_ = g_prof2.w > 0.0 ? 0.0 : min(g_prof.y, g_prof2.z);
	bool by = along == 0.0 && far < 0.7 * near_;
	float s = 0.0;
	if (D - ball > (q.cube ? 0.0 : tol)) {
		float c = (D - ball) * (D + ball), h = -D * dD;
		if (by) {
			float e = 0.5 * bend * D * D / near_, disc = h * h - (1.0 - e) * c;
			s = h <= 0.0 || disc < 0.0 ? max(2.0 * h / (1.0 + e), 0.0) + near_ - D : c / (h + sqrt(disc));
		} else {
			float r = sqrt(dD * dD + 2.0 * bend * (D - ball));
			s = dD < 0.0 ? 2.0 * (D - ball) / max(r - dD, GEO_TINY20) : (dD + r) / max(bend, GEO_TINY20);
		}
	}
	if (!q.cube) return s;
	vec4 v = q.slab * vec4(p, 0.0) - q.offset, dg = q.slab * vec4(dp, 0.0), b = vec4(vec3(by ? 1.1 * bend * far / near_ : bend), bend);
	dg = mix(dg, -dg, lessThan(v, vec4(0.0)));
	vec4 g = abs(v) - q.size - along * abs(q.slab[2]);
	vec4 r = sqrt(dg * dg + 2.0 * b * max(g, vec4(0.0)));
	vec4 t = mix((dg + r) / max(b, vec4(GEO_TINY20)), 2.0 * g / max(r - dg, vec4(GEO_TINY20)), lessThan(dg, vec4(0.0)));
	t = mix(vec4(0.0), t, greaterThan(g, vec4(tol)));
	float slabs = max(max(t.x, t.y), max(t.z, t.w));
	return max(s, by ? min(slabs, near_ - far) : slabs);
}

// The same from within the body to its surface: how far on from p the way stays in it at the least
float zone_step_out(ZoneBody q, vec3 p, vec3 dp, float bend) {
	if (q.cube) {
		// to either side of each slab
		vec4 v = q.slab * vec4(p, 0.0) - q.offset, dv = q.slab * vec4(dp, 0.0), g = max(q.size - v, vec4(0.0)), o = max(q.size + v, vec4(0.0));
		vec4 t = 2.0 * min(g / max(dv + sqrt(dv * dv + 2.0 * bend * g), vec4(1e-6)), o / max(sqrt(dv * dv + 2.0 * bend * o) - dv, vec4(1e-6)));
		return min(min(t.x, t.y), min(t.z, t.w));
	}
	vec3 d = p - q.c;
	float left = max(q.size * q.size - dot(d, d) - q.off * q.off, 0.0), on = dot(d, dp);
	return left / max(on + sqrt(on * on + (1.0 + q.size * bend) * left), 1e-6 * q.size);
}
const float ZONE_OUT = 1e-4;       // of the body's size: a step out no longer is there
