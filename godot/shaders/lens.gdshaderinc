// What a ray meets, and its colour (after geo.gdshaderinc and look.gdshaderinc), for the passes of foveation.gdshaderinc that work out
// what the floor's quad shows: docs/geometry.md, «Как рисуется кадр». First, with FLOOR_IN_ZONE, the floor on the ray's way to the curved zone and
// in it (geo_floor); without it the includer gives lens_seen only rays clear of it there. After its way across the zone (geo_exit_ray, geo_exit_way, geo_exit_at) the
// ray is a straight line in universe A or B; along it the floor (R^4's z = -lift), the sky, and, if
// it came through the curved zone, the bodies out in the flat universes (Renderer's lens list: those
// seen straight from an eye outside are drawn as meshes, in front of this, and those in the zone by
// passes of their own, zone_passes.gdshaderinc). The includer declares:
//   lens_body[4 LENS_MAX]: per body, A's first then B's, in R^4's xyz of its universe:
//     (centre, kind: 0 a sphere, 1 a box, 2 a box with dark edges (a toy cube), 3 an upright
//      cylinder), (E1, s1), (E2, s2), (colour, s3): a box's axes E1, E2 (E3 = E1 x E2) and half
//      sizes; a sphere's radius s1; a cylinder's radius s1 and half height s3 along E3
//   lens_cull[LENS_MAX]: the bodies' centres and reaches (the distance from the centre within
//     which the body lies: Renderer._lens_ball) four bodies to four rows: bodies 4g .. 4g + 3's x,
//     their y, their z, their reaches. lens_trace tests four bounding spheres at a time.
//   lens_n = (A's count, B's count)
// It may know which bodies its rays can meet: LENS_LISTED, true if lens_some has them, a bit each (of the ray's own universe only), and LENS_NONE, true if
// there are none. The search takes the headset as long as all the rest of a ray.
#ifndef LENS_LISTED
#define LENS_LISTED false
#endif
#ifndef LENS_NONE
#define LENS_NONE false
#endif
uint lens_some = 0u;

// what a ray meets: kind 0 the sky, 1 the floor, 2 a body
struct LensSeen {
	int kind;
	float sheet;     // the universe: +1 A, -1 B
	float ab;        // the floor's share of universe A's colours there (look_side)
	vec4 a;          // the floor's pattern where the ray meets it or would (look_ground_at's)
	float way;       // m along the ray from the eye
	vec3 d;          // the ray's direction there (R^4's xyz)
	vec3 p;          // the point (R^4's xyz)
	vec3 n;          // a body's outward normal
	vec3 albedo;
	vec3 box;        // a toy cube's point in its own [-1, 1]^3, else 0
};

// the first of a body's crossings with the straight ray o + t d (unit d) past t = 0, before tmax:
// its t, or tmax. Only t: the loop over the bodies (lens_trace) carries nothing else from one to
// the next, and the normal of the one it met is worked out once after it (lens_normal), so the
// loop holds few registers.
float lens_sphere(vec3 o, vec3 d, vec3 c, float r, float tmax) {
	vec3 oc = o - c;
	float bq = dot(oc, d);
	float disc = bq * bq - (dot(oc, oc) - r * r);
	if (disc < 0.0) return tmax;
	float t = -bq - sqrt(disc);
	return t <= 0.0 || t >= tmax ? tmax : t;
}

float lens_box(vec3 o, vec3 d, vec3 c, vec3 e1, vec3 e2, vec3 s, float tmax) {
	vec3 e3 = cross(e1, e2);
	vec3 oc = o - c;
	vec3 lo = vec3(dot(oc, e1), dot(oc, e2), dot(oc, e3));
	vec3 ld = vec3(dot(d, e1), dot(d, e2), dot(d, e3));
	vec3 inv = 1.0 / ld;
	vec3 t1 = (-s - lo) * inv, t2 = (s - lo) * inv;
	float t = max(max(min(t1.x, t2.x), min(t1.y, t2.y)), min(t1.z, t2.z));
	float tout = min(min(max(t1.x, t2.x), max(t1.y, t2.y)), max(t1.z, t2.z));
	return t > tout || t <= 0.0 || t >= tmax ? tmax : t;
}

float lens_cylinder(vec3 o, vec3 d, vec3 c, vec3 e1, vec3 e2, float r, float hh, float tmax) {
	vec3 e3 = cross(e1, e2);
	vec3 oc = o - c;
	vec3 lo = vec3(dot(oc, e1), dot(oc, e2), dot(oc, e3));
	vec3 ld = vec3(dot(d, e1), dot(d, e2), dot(d, e3));
	float best = tmax;
	float A = dot(ld.xy, ld.xy);
	if (A > 1e-12) {
		float B = dot(lo.xy, ld.xy);
		float disc = B * B - A * (dot(lo.xy, lo.xy) - r * r);
		if (disc >= 0.0) {
			float t = (-B - sqrt(disc)) / A;
			if (t > 0.0 && t < best && abs(lo.z + t * ld.z) <= hh) best = t;
		}
	}
	if (abs(ld.z) > 1e-12) {
		float t = ((lo.z > 0.0 ? hh : -hh) - lo.z) / ld.z;
		vec2 q = lo.xy + t * ld.xy;
		if (t > 0.0 && t < best && dot(q, q) <= r * r) best = t;
	}
	return best;
}

// body i's, whatever kind it is
float lens_meet(int i, vec3 o, vec3 d, float tmax) {
	vec4 r0 = lens_body[4 * i], r1 = lens_body[4 * i + 1], r2 = lens_body[4 * i + 2], r3 = lens_body[4 * i + 3];
	int kind = int(r0.w + 0.5);
	if (kind == 0) return lens_sphere(o, d, r0.xyz, r1.w, tmax);
	if (kind == 3) return lens_cylinder(o, d, r0.xyz, r1.xyz, r2.xyz, r1.w, r3.w, tmax);
	return lens_box(o, d, r0.xyz, r1.xyz, r2.xyz, vec3(r1.w, r2.w, r3.w), tmax);
}

// the outward normal at a point p on body i of the lens list (lens_trace found it there), and a
// toy cube's point in its own [-1, 1]^3 (else 0): a box's face and a cylinder's side or cap are
// the ones p is on, the nearest by its own coordinates
vec3 lens_normal(int i, vec3 p, out vec3 box) {
	vec4 r0 = lens_body[4 * i], r1 = lens_body[4 * i + 1], r2 = lens_body[4 * i + 2], r3 = lens_body[4 * i + 3];
	int kind = int(r0.w + 0.5);
	box = vec3(0.0);
	vec3 q = p - r0.xyz;
	if (kind == 0) return q / r1.w;
	vec3 e3 = cross(r1.xyz, r2.xyz);
	vec3 lq = vec3(dot(q, r1.xyz), dot(q, r2.xyz), dot(q, e3));
	if (kind == 3) {
		float rho = length(lq.xy);
		if (abs(r3.w - abs(lq.z)) < abs(r1.w - rho)) return sign(lq.z) * e3;
		vec2 u = lq.xy / max(rho, 1e-12);
		return u.x * r1.xyz + u.y * r2.xyz;
	}
	vec3 s = vec3(r1.w, r2.w, r3.w);
	vec3 a = abs(lq) / s;
	vec3 ax = a.x >= a.y && a.x >= a.z ? vec3(1.0, 0.0, 0.0) : (a.y >= a.z ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0));
	vec3 sg = sign(lq) * ax;
	if (kind == 2) box = lq / s;
	return sg.x * r1.xyz + sg.y * r2.xyz + sg.z * e3;
}

// the straight ray from pos along dir (unit) in universe sheet, way metres from the eye so far:
// the floor or the sky, and with bodies (it came through the zone) the nearest body before them
LensSeen lens_trace(vec3 pos, vec3 dir, float sheet, float way, bool bodies) {
	LensSeen s;
	s.kind = 0;
	s.sheet = sheet;
	s.ab = sheet > 0.0 ? 1.0 : 0.0;
	s.way = way;
	s.d = dir;
	s.p = pos;
	s.n = vec3(0.0, 0.0, 1.0);
	s.albedo = vec3(0.0);
	s.box = vec3(0.0);
	float lift = g_lift;
	float tmax = 1e30;
	if (dir.z < 0.0) {
		tmax = (-lift - pos.z) / dir.z;
		s.kind = 1;
	}
	int hit = -1;
	if (bodies && LENS_LISTED) {
		for (uint left = lens_some; left != 0u; left &= left - 1u) {
			int i = int(findLSB(left));
			float t = lens_meet(i, pos, dir, tmax);
			if (t < tmax) {
				tmax = t;
				hit = i;
			}
		}
	} else if (bodies && !LENS_NONE) {
		// Keep a body only if the forward ray reaches its bounding sphere.
		// For v = centre - pos and h = max(v . dir, 0), the nearest point
		// has squared distance v.v - h*h / (dir.dir). Also admit lens_sphere's
		// unit-dir estimate. Leave room for roundoff in both dot products.
		float a = max(0.0, min(dot(dir, dir), 1.0) - 4e-6);
		int i0 = sheet > 0.0 ? 0 : int(lens_n.x);
		int i1 = i0 + int(sheet > 0.0 ? lens_n.x : lens_n.y);
		for (int g = i0 >> 2; 4 * g < i1; g++) {
			vec4 x = lens_cull[4 * g], y = lens_cull[4 * g + 1], z = lens_cull[4 * g + 2], r = lens_cull[4 * g + 3];
			x -= pos.x;
			y -= pos.y;
			z -= pos.z;
			vec4 h = max(x * dir.x + y * dir.y + z * dir.z, vec4(0.0));
			uvec4 on = uvec4(greaterThanEqual(h * h, a * (x * x + y * y + z * z - r * r)));
			uint lo = uint(clamp(i0 - 4 * g, 0, 4)), hi = uint(clamp(i1 - 4 * g, 0, 4));
			uint near = (on.x | (on.y * 2u) | (on.z * 4u) | (on.w * 8u)) & ((1u << hi) - 1u) & ~((1u << lo) - 1u);
			while (near != 0u) {
				int i = 4 * g + int(findLSB(near));
				near &= near - 1u;
				float t = lens_meet(i, pos, dir, tmax);
				if (t < tmax) {
					tmax = t;
					hit = i;
				}
			}
		}
	}
	if (s.kind > 0 || hit >= 0) {
		s.p = pos + tmax * dir;
		s.way = way + tmax;
	}
	if (hit >= 0) {
		s.kind = 2;
		s.n = lens_normal(hit, s.p, s.box);
		s.albedo = lens_body[4 * hit + 3].rgb;
	}
	// the floor's pattern on the line, whether or not something is in front: its neighbours' are smooth
	// across a body's edge. Far off (no floor ahead) the point under the horizon's haze.
	float tf = dir.z < -1e-6 ? (-lift - pos.z) / dir.z : 1e5;
	s.a = look_ground_at(pos.xy + tf * dir.xy, sheet);
	return s;
}

// Whether a ray from an eye out of the curved zone that misses its ball (geo_exit_ray false) passes so
// near it that the bodies on its straight line are looked for too (lens_trace's bodies), ang
// (radians) of a pixel's or texel's neighbourhood off it reaching into the ball: there the bodies
// seen straight are this quad's, not their meshes' (body.gdshaderinc drops a fragment whose line of
// sight goes through the ball), and the filtered texels or a pixel's neighbours must have them on
// both sides of its edge, or a light seam goes round the zone where a body crosses it. Seen from the
// zone's edge the ball fills half of the view, and the ray on the far side of its edge leads away from
// it: so by angles, which hold there too. el, re: the eye's l and r; D: the ray (geo_exit_ray's).
bool lens_near(float el, float re, vec4 D, float ang) {
	// off the way to the centre: the ray's cosine, then the cosine and sine of a ray that grazes the ball
	float to = (el < 0.0 ? D.x : -D.x) * inversesqrt(max(dot(D, D), 1e-12));
	float c0 = sqrt(max((re - g_prof2.x) * (re + g_prof2.x), 0.0)) / re, s0 = g_prof2.x / re;
	return to > c0 - ang * (s0 + 0.5 * ang);        // cos(a0 + ang) or a little under it
}

// The floor in the zone where geo_floor met it
LensSeen lens_floor(GeoFloor f, vec3 en, vec3 t) {
	vec2 sc = geo_sincos(f.psi);
	LensSeen s;
	s.kind = 1;
	s.sheet = f.l < 0.0 ? -1.0 : 1.0;
	s.ab = look_side(f.l);
	s.way = f.way;
	s.d = vec3(0.0);
	s.p = f.r * (sc.y * en + sc.x * t);
	s.n = vec3(0.0, 0.0, 1.0);
	s.albedo = vec3(0.0);
	s.box = vec3(0.0);
	s.a = look_ground_in(s.p.xy, f.wd, f.l);
	return s;
}

// What the ray of the eye at (el, en) meets: the ray as geo_exit_ray gives it (lensed: its result;
// ca, sa, t, b, gap, sigma), eye as geo_exit_ray has it, w its way across the zone if lensed (geo_exit_way's),
// near: a ray that misses the zone looks for the bodies on its line too (lens_near). First the floor before the ray leaves the
// zone (geo_floor): on its straight way to the zone it is the flat floor's (the ray as one that misses the zone).
LensSeen lens_seen(float el, vec3 eye, vec3 en, vec3 t, float ca, float sa, float b, float gap, float sigma, bool lensed, vec3 w, bool near) {
	float sheet = el < 0.0 ? -1.0 : 1.0, way = 0.0;
	vec3 pos = eye.x * en, dir = ca * en + sa * t;
	if (lensed) {
#ifdef FLOOR_IN_ZONE
		GeoFloor f;
		int met = geo_floor(el, eye, en, t, ca, sa, b, gap, sigma, w.x, f);
		if (met == 1) return lens_floor(f, en, t);
		lensed = met == 0;
#endif
		near = false;
	}
	if (lensed) {
		if (w.z > 0.5) sheet = -sheet;
		geo_exit_at(en, t, b, w.x, pos, dir);
		way = w.y;
	} else if (near) {
		// Continue the exit point across the silhouette. At a tangent it
		// is the closest point on the line, from the eye on. In front of it the
		// meshes already give a full-resolution image, even across the rim.
		float along = max(-dot(pos, dir), 0.0);
		if (pos.z + along * dir.z >= -g_lift) {
			pos += along * dir;
			way = along;
		} else near = false;
	}
	return lens_trace(pos, dir, sheet, way, lensed || near);
}

// The colour of the sky or the floor (dx, dy: its pattern's differences to the neighbours', s.a's)
vec3 lens_ground(LensSeen s, vec4 dx, vec4 dy, float px) {
	if (s.kind == 1) return look_ground(s.a, dx, dy, px, s.ab, s.way);
	vec3 d = normalize(s.d);
	return look_sky(vec3(s.sheet * d.x, d.yz), s.sheet);
}

// And of a body (edge: a toy cube's dark edges, the distance to its face's nearest
// edge in box units and that distance's footprint)
vec3 lens_body_colour(LensSeen s, vec2 edge) {
	vec4 sun = look_sun4(100.0 * s.sheet);
	float nl = dot(s.n, sun.xyz);
	vec3 col = look_body(s.albedo, nl, s.n.z, -dot(s.n, s.d), 100.0 * s.sheet);
	if (edge.x >= 0.0) col *= mix(0.45, 1.0, clamp((edge.x - 0.04) / max(edge.y, 1e-5) + 0.5, 0.0, 1.0));
	return col;
}

