// Shared ray geometry for raster and compute shaders (docs/geometry.md, «Как рисуется кадр»).
// The caller supplies uniforms via geo_uniforms.gdshaderinc or its own declarations (ref/test_gpu.py).
//   g_prof  = (rho0, R, Lc, L)          the throat (WormholeSpace)
//   g_prof2 = (Rout, u0, rmin, th0)     u0 = sin^2(th0 / 2): where the fillet starts
//   g_tabx  = (2R/rmin, 1/(0.5-u0), (nb-1)/2, nv-1)   the table's axes (WormholeSpace.sweep_table)
//   g_tab   the table G(b, v): psi in .r, length in .g, angular slopes per texel in .ba
//   g_lift  the throat's centre above the floor (WormholeSpace.lift)
// A point is (l, n), n a unit vector of the shared angular sphere; a tangent vector is
// vec4(U_l, u) with u . n = 0 (WormholeSpace). A ray lies in the plane through the centre
// spanned by n and its direction; b is its impact parameter, and on the way from |l| = a1 to a2
// (no turning point between) its position angle turns by psi and it covers length len:
// geo_between. On the fillet they are closed forms plus the tabulated integral (ref/geo.py's top).
//
// Precision: float32. Where a ray starts or ends next to its turning point, r - b ("gap") goes in
// from what knows it exactly (the eye's from its angle), not from a difference of two lengths.

const float GEO_EPS = 1.1920928955078125e-7;
const float GEO_PI = 3.14159265358979;
// Godot writes a shader's numbers into the GLSL it compiles with 14 decimals: a smaller one would
// come out 0, so the tiny ones are products (ref/test_gpu.py checks every number of the shaders).
const float GEO_TINY = 1e-10 * 1e-10 * 1e-10;      // 1e-30
const float GEO_TINY20 = 1e-10 * 1e-10;            // 1e-20

// atan(y, x) in [-pi, pi]: a minimax polynomial in the octant's ratio (off by 4e-8 rad, 1.2e-7 in
// float32) and the octants. Mesa's own atan takes about three times the instructions on the
// headset (tools/adreno_stats.sh), and a floor pixel takes up to five. asin and acos go
// through it: Mesa's are polynomials good to only ~1e-4 rad.
float geo_atan2(float y, float x) {
	float ax = abs(x), ay = abs(y);
	float a = min(ax, ay) / max(max(ax, ay), GEO_TINY);
	float s = a * a;
	float r = a * (0.999999336 + s * (-0.333298608 + s * (0.199465655 + s * (-0.139086284 + s * (0.0964219381
			+ s * (-0.0559122717 + s * (0.0218629158 + s * -0.00405455466)))))));
	if (ay > ax) r = 0.5 * GEO_PI - r;
	if (x < 0.0) r = GEO_PI - r;
	return y < 0.0 ? -r : r;
}
float geo_asin(float x) { return geo_atan2(x, sqrt(max((1.0 - x) * (1.0 + x), 0.0))); }
float geo_acos(float x) { return geo_atan2(sqrt(max((1.0 - x) * (1.0 + x), 0.0)), x); }

// (sin x, cos x), not the GPU's own: Turnip (the headset's driver) takes every sin and cos through
// 2 pi fract(x / 2 pi + 1/2) - pi, which puts x on a grid of 4e-7 rad, so a small angle keeps none of
// its digits (ref/test_gpu.py takes the shaders' every sin and cos the same way). Here x less its
// nearest multiple of pi/2 (pi/2 in three parts, each product with it exact), then Cephes'
// polynomials on [-pi/4, pi/4]: a float32 step of the result off, at any x up to thousands.
vec2 geo_sincos(float x) {
	float k = round(x * 0.636619772);
	float r = ((x - k * 1.5703125) - k * 4.83751297e-4) - k * 7.54978995e-8;
	float s = r * r;
	float sn = r + r * s * (-0.166666546 + s * (0.00833216087 + s * -0.000195152959));
	float cs = 1.0 - 0.5 * s + s * s * (0.0416666418 + s * (-0.00138873165 + s * 2.44331571e-5));
	int q = int(k) & 3;
	vec2 v = (q & 1) == 0 ? vec2(sn, cs) : vec2(cs, -sn);
	return q >= 2 ? -v : v;
}
float geo_sin(float x) { return geo_sincos(x).x; }
float geo_cos(float x) { return geo_sincos(x).y; }

// x is a number, not NaN or infinite, by its bits: GLSL leaves comparisons with NaN to the
// compiler (the PC's let x < 1e30 hold for NaN), and isnan may be folded away
bool geo_finite(float x) { return (floatBitsToUint(x) & 0x7f800000u) != 0x7f800000u; }

// r(|l|) - rho0, without the difference: near the cylinder's end r and rho0 share their first seven
// digits, and what a ray does there hangs on the rest (sigma below and every test against r_min)
float geo_dr(float al) {
	if (al >= g_prof.w) return al - g_prof.w + (g_prof2.x - g_prof.x);
	float th = g_prof2.w + (max(al, g_prof.z) - g_prof.z) / g_prof.y;
	float s = geo_sin(0.5 * th);
	return 2.0 * g_prof.y * s * s;
}

float geo_r(float al) { return g_prof.x + geo_dr(al); }

// dr/dl and dw/dl at l (dr odd, dw even): the embedded d/dl is (dr n, dw)
vec2 geo_drdw(float l) {
	float al = abs(l);
	if (al >= g_prof.w) return vec2(sign(l), 0.0);
	if (al <= g_prof.z) return vec2(0.0, 1.0);
	float th = g_prof2.w + (al - g_prof.z) / g_prof.y;
	vec2 sc = geo_sincos(th);
	return vec2(sign(l) * sc.x, sc.y);
}

// u = sin^2(theta / 2) on the fillet
float geo_u(float al) {
	float th = g_prof2.w + (clamp(al, g_prof.z, g_prof.w) - g_prof.z) / g_prof.y;
	float s = geo_sin(0.5 * th);
	return s * s;
}

// The integrands for angle and length without the weight du / sqrt(u (u - sigma)).
vec2 geo_F(float b, float u) {
	float r = g_prof.x + 2.0 * g_prof.y * u;
	float c = sqrt(0.5 * g_prof.y) * inversesqrt((1.0 - u) * (r + b));
	return vec2(b / r, r) * c;
}

// The table samples each square root at q(t) = 1 - (1 - t²)².
// Interpolate its angular integral by the cubic with the tabulated
// endpoint slopes along each axis. Path length uses the linear part.
float geo_cubic(vec2 a, vec2 b, float t) {
	float h = b.x - a.x;
	return t * (1.0 - t) * mix(a.y - h, h - b.y, t);
}

// The table's column at sigma, from 0 to its last.
float geo_G_column(float sigma) {
	float s = sigma - g_prof2.y;
	float x = sqrt(abs(s) * (s < 0.0 ? g_tabx.x : g_tabx.y));
	return (1.0 + sign(s) * sqrt(1.0 - sqrt(max(1.0 - x, 0.0)))) * g_tabx.z;
}

// The whole fillet's: the last row.
vec2 geo_G_whole(float sigma) {
	float p = geo_G_column(sigma);
	int a = int(p), j = int(g_tabx.w);
	float f = p - float(a);
	vec4 l = texelFetch(g_tab, ivec2(a, j), 0);
	vec4 r = texelFetch(g_tab, ivec2(min(a + 1, textureSize(g_tab, 0).x - 1), j), 0);
	return mix(l.xy, r.xy, f) + vec2(geo_cubic(l.xz, r.xz, f), 0.0);
}

vec2 geo_G(float sigma, float v) {
	vec2 p = vec2(geo_G_column(sigma), sqrt(1.0 - sqrt(max(1.0 - v, 0.0))) * g_tabx.w);
	ivec2 a = ivec2(p);
	ivec2 b = min(a + ivec2(1), textureSize(g_tab, 0) - ivec2(1));
	vec2 f = fract(p);
	vec4 lo = texelFetch(g_tab, a, 0);
	vec4 hi = texelFetch(g_tab, b, 0);
	vec4 r = texelFetch(g_tab, ivec2(b.x, a.y), 0);
	vec4 u = texelFetch(g_tab, ivec2(a.x, b.y), 0);
	vec3 left = mix(lo.xyz, u.xyz, f.y);
	vec3 right = mix(r.xyz, hi.xyz, f.y);
	vec2 value = mix(left.xy, right.xy, f.x);
	value.x += geo_cubic(left.xz, right.xz, f.x)
			+ geo_cubic(mix(lo.xw, r.xw, f.x), mix(u.xw, hi.xw, f.x), f.y);
	return value;
}

// sigma = (b - rho0) / 2R from b - rho0, kept off the photon sphere's b = rho0 (h >= R), where the
// weight's integral diverges. Which side of r_min a ray is on is sigma's sign against u0: b itself
// can't tell b from rho0 within 2.4e-7 m, a ray's sigma knows it (geo_dr).
float geo_sigma(float gap_rho0) {
	float s = gap_rho0 / (2.0 * g_prof.y);
	return abs(s) < 1e-14 ? (s < 0.0 ? -1e-14 : 1e-14) : s;
}

// (psi, len) on the fillet from u1 to u2 (u_lo <= u1 <= u2 <= 1/2; d = u - sigma at each), lo: u1 is
// u_lo (no table there). W integrates the singular weight. The rest comes from the table.
// whole: u2 = 1/2 (the table's last row).
vec2 geo_fillet(float b, float sigma, float u1, float d1, float u2, float d2, bool lo, bool whole) {
	float ul = max(sigma, g_prof2.y);
	float span = 0.5 - ul;
	// At the lower end either root can resolve an interval the other
	// rounds away: sqrt(u) on entry, sqrt(u-sigma) on a radial turn.
	if (span <= 0.0 || (u2 <= u1 && d2 <= d1)) return vec2(0.0);
	vec2 f0 = geo_F(b, ul);
	float s1 = sqrt(u1), e1 = sqrt(max(d1, 0.0));
	float s2 = sqrt(u2), e2 = sqrt(max(d2, 0.0));
	float w = 2.0 * log((s2 + e2) / (s1 + e1));
	vec2 out_ = f0 * w;
	// One call for both, not geo_G_whole for the one: with LLVM's optimiser (flake.nix) Mesa 26.3.0's llvmpipe
	// compiles such a choice inside geo_see_to's loops wrong (the stereo test's field lines fly apart, or a frame never ends).
	out_ += geo_G(sigma, whole ? 1.0 : sqrt(max(u2 - ul, 0.0) / span));
	if (!lo) out_ -= geo_G(sigma, sqrt(max(u1 - ul, 0.0) / span));
	return out_;
}

// (psi, len) from |l| = a1 to a2 >= a1 with no turning point between, gap = r - b at each end;
// origin: a1 is the ray's origin (its turning point, gap1 = 0, or l = 0). The cylinder, the fillet
// and the flat part each in closed form or by the table, as differences that keep their precision
// when a1 and a2 are close.
vec2 geo_between(float b, float sigma, float a1, float gap1, float a2, float gap2, bool origin) {
	vec2 out_ = vec2(0.0);
	float Lc = g_prof.z, L = g_prof.w, R2 = 2.0 * g_prof.y;
	if (a1 < Lc) {
		// b < rho0 here: sqrt(rho0^2 - b^2) from sigma, exact near the photon sphere
		float k = sqrt(max(-R2 * sigma * (g_prof.x + b), 0.0));
		out_ += vec2(b / g_prof.x, g_prof.x) * ((min(a2, Lc) - a1) / max(k, 1e-12));
	}
	if (a2 > Lc && a1 < L) {
		// u at either end: a ray that turns on the fillet (sigma >= u0) has u = sigma + gap / 2R
		// there (r - b = 2R (u - sigma)), exact by the gap; from |l| u keeps only |l|'s float32 digits,
		// which on a long throat (|l| tens of metres) are fewer than a point next to the turn needs
		float ul = max(sigma, g_prof2.y);
		bool turns = sigma >= g_prof2.y;
		bool lo = origin || a1 <= Lc;
		float d1 = lo ? ul - sigma : gap1 / R2;
		float u1 = lo ? ul : (turns ? sigma + d1 : geo_u(a1));
		bool whole = a2 >= L;
		float d2 = whole ? (g_prof2.x - b) / R2 : gap2 / R2;
		float u2 = whole ? 0.5 : (turns ? sigma + d2 : geo_u(a2));
		out_ += geo_fillet(b, sigma, u1, d1, u2, d2, lo, whole);
	}
	if (a2 > L) {
		// r2 - r1 as the difference of the gaps: near a turning point the radii's own difference
		// keeps none of its digits
		float g1 = a1 <= L ? g_prof2.x - b : gap1;
		float r1 = b + g1, r2 = b + gap2;
		float q1 = sqrt(max(g1 * (r1 + b), 0.0));
		float q2 = sqrt(max(gap2 * (r2 + b), 0.0));
		float dq = (gap2 - g1) * (r2 + r1) / max(q1 + q2, GEO_TINY20);
		out_ += vec2(geo_atan2(b * dq, b * b + q1 * q2), dq);
	}
	return out_;
}

// where a ray of impact b starts counting: |l| of its turning point (b >= rmin) or 0
float geo_origin(float b, float sigma) {
	if (b >= g_prof2.x) return b - g_prof2.x + g_prof.w;
	if (sigma < g_prof2.y) return 0.0;
	return g_prof.z + g_prof.y * (2.0 * geo_asin(sqrt(clamp(sigma, 0.0, 0.5))) - g_prof2.w);
}

// (psi, len) from the ray's origin to |l| = a (gap = r - b there)
vec2 geo_from_origin(float b, float sigma, float a, float gap) {
	return geo_between(b, sigma, geo_origin(b, sigma), 0.0, a, gap, true);
}

// ---------------------------------------------------------------- seeing a point
// The geodesics along which the eye at (el, en) sees the point (pl, pn). Every one lies in a plane
// through the centre, and in it turns from en to pn by alpha + 2 pi k on one side or 2 pi (k + 1) -
// alpha on the other (alpha the angle between en and pn, k = 0, 1...): on the plane's surface,
// whose curvature is nowhere positive, one geodesic for each, the images of the point
// (docs/geometry.md). geo_see_to finds the one that leaves the eye toward t (a unit vector
// orthogonal to en, in the plane) and turns by target to reach the point (pn = cos target en + sin
// target t). Returns the launch direction as a tangent vector at the eye (.xyzw) and the length
// (out len); arrive: the direction it comes in at the point, as a vector of R^4; fell: 1/2 where a
// ray of the search came out not finite (passed over), 1 where none was finite and the stand-in
// below took the search's place (ref/test_gpu.py: never either). straight: the turn is alpha the
// short way (the first image), which the straight line takes where it can.
// Taken at once where a closed form is the geodesic (geo_see_segment, geo_see_unrolled). Else the
// ray is found among those that reach |l| = |pl| (below): GEO_ITERS rays, the first the one between
// the two families, then false position with halving (Illinois) in the family that holds the point,
// until a ray turns to within GEO_TOL of the target (how many it takes: ref/test_gpu.py).
const int GEO_ITERS = 12;
const int GEO_SPARE = 8;
const float GEO_TOL = 1e-5;

// The straight line on the throat's cylinder unrolled from the eye (side, |l| = le, r = re) to the
// point (lp on the eye's side), turned by delta toward t (scd: its sine and cosine). Where both are
// in the cylinder, the space there is the product of l and a sphere of radius rho0 and this is the
// geodesic (geo_see_to's families can't take a point at about the eye's l there: their rays circle
// the cylinder, their sweep grows without bound as they turn tangent, and the length comes out of a
// division by their dl/ds). Elsewhere geo_see_to's stand-in.
vec4 geo_see_unrolled(float side, float le, float lp, float re, vec3 en, vec3 t, float delta, vec2 scd, out float len, out vec4 arrive) {
	float dl0 = lp - le, arc0 = re * delta;
	len = sqrt(dl0 * dl0 + arc0 * arc0);
	float cl0 = dl0 / max(len, GEO_TINY20), sl0 = arc0 / max(len, GEO_TINY20);
	arrive = vec4(sl0 * (scd.y * t - scd.x * en), side * cl0);
	return vec4(side * cl0, sl0 * t);
}

// Whether the segment from x, a point of a flat universe (R^4's xyz), by d goes through the curved
// zone's ball. One that sets out away from the centre never does (as geo_exit_ray has it): x is out of
// the ball, though on its very edge these numbers may put it within.
bool geo_through_ball(vec3 x, vec3 d) {
	float ahead = -dot(x, d);
	vec3 m = x + min(ahead / max(dot(d, d), GEO_TINY20), 1.0) * d;
	return ahead > 0.0 && dot(m, m) < g_prof2.x * g_prof2.x;
}

// The eye (side, r = re, direction en) and the point (r = rp, pn) in the same flat universe: the
// segment between them (in R^4's xyz there) if it stays out of the curved zone, its direction at the eye, its length and the direction it comes
// in at (dir, len, arrive); else false.
bool geo_see_segment(float side, float re, vec3 en, float rp, vec3 pn, inout vec4 dir, inout float len, inout vec4 arrive) {
	vec3 xe = re * en;
	vec3 dv = rp * pn - xe;
	if (geo_through_ball(xe, dv)) return false;
	len = sqrt(max(dot(dv, dv), GEO_TINY20));
	vec3 u = dv / len;
	arrive = vec4(u, 0.0);
	float cu = dot(u, en);
	dir = vec4(side * cu, u - cu * en);
	return true;
}

vec4 geo_see_to(float el, vec3 en, float pl, vec3 pn, vec3 t, float target, bool straight, out float len, out vec4 arrive, out float fell) {
	// One way out, nothing skipped in the loop: what the wave's vertices do apart is only their
	// branches.
	float side = el < 0.0 ? -1.0 : 1.0;
	float le = abs(el);
	float lp = side * pl;           // the eye's side is +
	float alp = abs(lp);
	// r - rho0 at each, the eye's as the point's: their difference, which decides here, keeps its digits
	float dre = geo_dr(le), drp = geo_dr(alp);
	float re = g_prof.x + dre, rp = g_prof.x + drp;
	// Taken at once: with straight, both in the eye's flat universe and the segment between them
	// clear of the curved zone, the segment (geo_see_segment); both in the throat's cylinder, the line
	// on it unrolled (geo_see_unrolled, below).
	vec4 dir = vec4(0.0);
	len = 0.0;
	arrive = vec4(0.0);
	fell = 0.0;
	if (!(straight && le >= g_prof.w && lp >= g_prof.w && geo_see_segment(side, re, en, rp, pn, dir, len, arrive))) {
		float rmin = g_prof2.z;
		float dr0 = 2.0 * g_prof.y * g_prof2.y;             // r_min - rho0
		float delta = target;
		vec2 scd = geo_sincos(delta);
		bool found = false;
		if (le > g_prof.z || alp > g_prof.z) {
			// The rays that reach |l| = |lp|, by their launch angle from the radial direction
			// (outward for lp >= le, else inward): the first crossings, ang in [0, A1) (A1: the
			// tangent going out, else the ray grazing the point's sphere, or r_min for a point in
			// the cylinder or past l = 0), along which the turn psi grows from 0; then, where rays
			// turn back to the point, those that turn first, launched inward at a_min + e from e =
			// A1 - a_min down to the photon sphere's e = 0, along which it grows on without bound.
			// The ray between the two (eps = 0, e = cT) tells which holds the point. The first
			// crossings' psi goes as ang near 0, and near A1 (eps = A1 - ang) up to the ray
			// between's psi_t as eps, or without bound as a power of 1 / eps where that ray keeps
			// to the cylinder: searched in y = log(ang / eps) on log(psi / (psi_t - psi)) (log psi
			// without psi_t), near straight in y at both ends whichever. The turned ones' psi goes
			// as log 1 / e: searched in v = log(cT / e) on psi itself. Every angle near those ends
			// is carried as its complement, every b - rho0 as a product: float32 keeps them.
			bool outw = lp >= le;
			bool cross_ = (lp <= 0.0) || (drp <= dr0);
			float c1 = geo_atan2(sqrt(max((dre - dr0) * (re + rmin), 0.0)), rmin);   // pi/2 - asin(r_min / re)
			float a_min = 0.5 * GEO_PI - c1;
			float cA = 0.0, dA = dre;         // pi/2 - A1, and b - rho0 at A1
			if (!outw) {
				cA = cross_ ? c1 : geo_atan2(sqrt(max((dre - drp) * (re + rp), 0.0)), rp);
				dA = cross_ ? dr0 : drp;
			}
			float A1 = 0.5 * GEO_PI - cA;
			float cT = c1 - cA;               // the turned ones' span of e
			if (!outw && !cross_) {
				// asin(rp / re) - asin(rmin / re) without the difference of two angles near pi/2
				float cx = sqrt(max((dre - drp) * (re + rp), 0.0)) / re, cy = sqrt(max((dre - dr0) * (re + rmin), 0.0)) / re;
				cT = geo_asin((drp - dr0) * (rp + rmin) / (re * re) / max((rp * cy + rmin * cx) / re, GEO_TINY));
			}
			bool two = outw ? dre > dr0 : !cross_;
			const float WMAX = 24.0;          // the ends' distances down to 4e-11 of their span (the turned ones near r_min need 1e-7)
			int fam = two ? -1 : 0;           // -1: the ray between, 0: first crossings, 1: turned
			float lo = -WMAX, hi = WMAX, flo = 0.0, fhi = 0.0;
			bool have_lo = false, have_hi = false;
			float psit = 0.0, gt = 0.0;       // the ray between's psi, the target log(delta / (psi_t - delta))
			// the first crossings' first guess: the straight line on the cylinder unrolled
			float ang0 = clamp(geo_atan2(re * delta, abs(lp - le)), 1e-6 * A1, (1.0 - 1e-6) * A1);
			float x = log(ang0 / (A1 - ang0));
			int last = 0;
			float jeps = 0.0;                 // the ray between, or one beside it should it not be finite
			float best = 1e30;                // the kept ray's |val|
			int nbad = 0;                     // rays not finite: each buys one more, up to GEO_SPARE
			bool blind = false;               // the ray between not known: the family found by searching
			vec2 res = vec2(0.0);
			float dsa = 0.0, dca = 1.0;       // the found ray's launch direction: (along the outward radial, across)
			bool tlast = false;               // the found ray turned
			float b = 0.0, gp = 0.0;          // its impact and r - b at the point
			vec2 scA = geo_sincos(cA), sc1 = geo_sincos(c1);
			for (int i = 0; i < GEO_ITERS + GEO_SPARE; i++) {
				if (i >= GEO_ITERS + nbad) break;
				// the ray: sin and cos of its launch angle's complement, base + 2 g h (the first
				// crossings: cA + eps, the turned: c1 - e), from those of the base and of h (half
				// the step) by the sums; b - rho0 from the product
				bool turned = fam == 1;
				float ex = exp(-abs(x));
				float g = turned ? -1.0 : 1.0;
				float h = 0.5 * (turned ? cT * exp(-x) : (fam < 0 ? jeps : A1 * (x > 0.0 ? ex : 1.0) / (1.0 + ex)));
				vec2 sb = turned ? sc1 : scA;
				vec2 sh = geo_sincos(h);
				float sm = sb.x * sh.y + g * sb.y * sh.x;     // sin(base + g h)
				float cm = sb.y * sh.y - g * sb.x * sh.x;     // cos(base + g h)
				float ca = sm * sh.y + g * cm * sh.x;
				float sa = cm * sh.y - g * sm * sh.x;
				float bmr = (turned ? dr0 : dA) - g * 2.0 * re * sm * sh.x;
				float bp = re * sa;
				float sigma = geo_sigma(bmr);
				float gap_e = re * ca * ca / (1.0 + sa);     // re - b
				// rp - b: from the ray's own b - rho0 where the point is nearer the throat than the eye (next to
					// its turning point the difference of the eye's gaps keeps none of its digits)
					float gap_p = abs(drp) < abs(dre) ? drp - bmr : (drp - dre) + gap_e;
				// its sweep and length to the point: between the two |l| on one stretch, or from its
				// origin to each (turned, or through l = 0): one geo_between in the code, run once or twice
				bool twice = turned || (!outw && lp < 0.0);
				float org = twice ? geo_origin(bp, sigma) : 0.0;
				vec2 s = vec2(0.0);
				for (int k = 0; k < 2; k++) {
					if (k == 1 && !twice) break;
					bool to_p = twice ? k == 1 : outw;           // the stretch ends at the point
					s += geo_between(bp, sigma, twice ? org : (outw ? le : alp), twice ? 0.0 : (outw ? gap_e : gap_p),
							to_p ? alp : le, to_p ? gap_p : gap_e, twice);
				}
#ifdef REF_GEOMETRY
				// Count (and optionally spoil) the completed trial before the solver sees it.
				ref_trial(i, s);
#endif
				float val = s.x - delta;
				if (fam == 0) val = log(max(s.x, GEO_TINY)) - (two ? log(max(psit - s.x, GEO_TINY)) + gt : log(max(delta, GEO_TINY)));
				// A ray whose numbers came out not finite tells nothing: the bracket stays, the next
				// ray is a quarter of the way from it to the bracket's far end (the ray between: one
				// a little beside it), and the ray kept is the finite one nearest the point.
				bool ok = geo_finite(s.x + s.y + val + ca + sa);
				if (!ok) { fell = 0.5; nbad++; }
				if (ok && (fam < 0 || abs(val) <= best)) {
					best = fam < 0 ? 1e30 : abs(val);
					res = s;
					dca = (outw && !turned) ? ca : -ca;
					dsa = sa;
					tlast = turned;
					gp = gap_p;
					b = bp;
				}
				if (fam < 0 && !ok && i < 2) {
					jeps = jeps > 0.0 ? 30.0 * jeps : 1e-5 * A1;
				} else if (fam < 0) {
					// the ray between: the point among the first crossings if this one has turned
					// past it (if neither it nor the ones beside it is finite, they are searched as
					// if no ray turned)
					psit = s.x;
					gt = log(max(delta, GEO_TINY) / max(psit - delta, GEO_TINY));
					fam = ok && s.x <= delta ? 1 : 0;
					blind = two && !ok;
					two = ok;
					if (fam == 1) { lo = 0.0; flo = s.x - delta; have_lo = true; x = 0.5 * WMAX; }
				} else if (!ok) {
					x += 0.25 * ((x > 0.5 * (lo + hi) ? lo : hi) - x);
				} else {
					// this ray turns to within GEO_TOL of the point's angle (a relative share of it
					// among the first crossings): it is the one
					if (abs(val) <= GEO_TOL) break;
					// Illinois: the end kept twice in a row has its value halved. Until a ray each
					// side of the point is known, halve the bracket: neither end's value is
					// bounded.
					if (val > 0.0) { hi = x; fhi = val; if (last > 0) flo *= 0.5; last = 1; have_hi = true; }
					else { lo = x; flo = val; if (last < 0) fhi *= 0.5; last = -1; have_lo = true; }
					x = (have_lo && have_hi) ? (lo * fhi - hi * flo) / (fhi - flo) : 0.5 * (lo + hi);
					if (blind && fam == 0 && !have_hi && lo > 0.5 * WMAX) {
						// all the first crossings fall short of the point: it is among the turned
						fam = 1; lo = 0.0; hi = WMAX; have_lo = false; last = 0; x = 0.5 * WMAX;
					}
				}
			}
			// arriving: in the plane, (dl/ds, b / rp) in (radial, toward growing angle)
			float vr = sqrt(max(gp * (rp + b), 0.0)) / rp;
			bool arrive_out = outw || tlast;          // moving to growing |l| at the point (eye's side +)
			float dl = (arrive_out ? 1.0 : -1.0) * vr;
			vec2 dd = geo_drdw(pl);
			float dls = side * dl;                    // dl/ds in the true l
			vec3 tau = -scd.x * en + scd.y * t;       // toward growing angle at pn
			vec4 arr = vec4(dls * dd.x * pn + (b / rp) * tau, dls * dd.y);
			// the search's ray if any was finite. Its length with the turns it falls short of: a point
			// a hair from the cylinder's end many turns round is reached by a ray closer to r_min than
			// float32 tells (its direction that of r_min's to the last digit), and a turn more there is
			// r_min^2 / b of length, r_min
			float lens = res.y + (delta - res.x) * rmin;
			found = geo_finite(lens + dca + dsa + arr.x + arr.y + arr.z + arr.w) && lens > 0.0 && lens < 1e7;
			len = lens;
			arrive = arr;
			dir = vec4(side * dca, dsa * t);
			if (!found) fell = 1.0;
		}
		if (!found) {
			// both in the cylinder, or no ray of the search came out finite (which a GPU's
			// arithmetic must never make a hole of)
			dir = geo_see_unrolled(side, le, lp, re, en, t, delta, scd, len, arrive);
		}
	}
	return dir;
}

// The first image: the geodesic that turns by the angle between en and pn the short way.
vec4 geo_see(float el, vec3 en, float pl, vec3 pn, out float len, out vec4 arrive, out float fell) {
	float c = dot(en, pn);
	vec3 cr = cross(en, pn);
	float sd = length(cr);
	vec3 t = sd > 1e-9 ? (pn - c * en) / sd : (abs(en.z) < 0.9 ? normalize(cross(en, vec3(0.0, 0.0, 1.0))) : normalize(cross(en, vec3(1.0, 0.0, 0.0))));
	return geo_see_to(el, en, pl, pn, t, geo_atan2(sd, c), true, len, arrive, fell);
}

// ---------------------------------------------------------------- a ray's way out of the zone
// Outside the curved zone a ray is straight, and a straight ray that leaves the zone's ball never
// comes back. Up to its first hit (geo_floor, lens_seen), a ray goes straight from an eye outside until
// the ball (or for ever), turns in its plane through the centre across the zone, and leaves it
// straight into universe A or B (into the other one only with b < r_min): all its turns round the
// throat are in between, however many.

// b = r sin(a). Near the critical ray b - rho0 is tiny. Write it as
// (r - rho0) sin(a) - rho0 (1 - sin(a)): even for a distant eye both
// terms are at most about rho0, and both vanish at a tangent on the tube.
// Normalise the two weights together so b and gap partition the same r.
void geo_impact(vec3 eye, float ca, float sa, out float b, out float gap, out float sigma) {
	float one_minus_sa = ca * ca / (1.0 + sa);
	float scale = 1.0 / (sa + one_minus_sa);
	b = eye.x * sa * scale;
	gap = eye.x * one_minus_sa * scale;
	sigma = geo_sigma((eye.z * sa - g_prof.x * one_minus_sa) * scale);
}

// By how much the impact b of a ray is less than the zone's radius: below nought it goes by the zone. From an eye out of it, le = |l|, by what the ray's nearest place to the centre is nearer than the eye,
// gap, and the eye farther off than the zone. Next to the zone's edge the radii themselves are one number to float32's last digits: a ray that only touches the zone was then taken for one that goes
// by it, and with it all the span it is the first of (ZONE_RAYS), 24 mrad of every body's picture
float geo_under(float le, float b, float gap) { return le >= g_prof.w ? gap - (le - g_prof.w) : g_prof2.x - b; }

// The ray D (a tangent vector, any length) of the eye at (el, en), eye = (r, the root of u,
// r - rho0) there (geo_r, geo_u, geo_dr, worked out once per eye): the cosine and sine of its angle
// off the outward radial (ca, sa), its unit direction across it (t), its impact b, r - b at the eye (gap: exact for rays along
// the sphere of the eye) and sigma (geo_sigma); false if it never enters the zone (the eye outside).
bool geo_exit_ray(float el, vec3 eye, vec3 en, vec4 D, out float ca, out float sa, out vec3 t, out float b, out float gap, out float sigma) {
	float side = el < 0.0 ? -1.0 : 1.0;
	ca = side * D.x;                    // along the outward radial direction
	sa = length(D.yzw);
	t = sa > 1e-7 ? D.yzw / sa : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	float nrm = inversesqrt(ca * ca + sa * sa);
	ca *= nrm;
	sa *= nrm;
	geo_impact(eye, ca, sa, b, gap, sigma);
	return !(abs(el) >= g_prof.w && (ca >= 0.0 || geo_under(abs(el), b, gap) <= 0.0));
}

// A ray's turn and length per metre of l along the throat's cylinder: those of a ray that passes
// the throat (b < r_min) where there is a cylinder (h > R), next to r_min many turns a metre; else 0.
vec2 geo_exit_cyl(float b, float sigma) {
	float k = sqrt(max(-2.0 * g_prof.y * sigma * (g_prof.x + b), 0.0));
	return sigma < g_prof2.y ? vec2(b / g_prof.x, g_prof.x) / max(k, 1e-12) : vec2(0.0);
}

// The metres of the cylinder that a ray from the eye at |l| = le crosses on its way out, if it
// passes the throat: outward to the cylinder's end, inward through l = 0 to its other end.
float geo_exit_mc(float le, bool outward) {
	float Lc = g_prof.z;
	return outward ? max(Lc - le, 0.0) : Lc + min(le, Lc);
}

// A ray's way across the zone besides its way along the cylinder (geo_exit_cyl), from the eye at
// |l| = le (eye as geo_exit_ray has it) by its impact b, sigma and gap (geo_exit_ray) and whether it
// starts outward: its turn in its plane and its length. Outward it goes straight to the edge, inward through the origin (to the other universe if it passes the throat).
vec2 geo_exit_rest(float le, vec3 eye, float b, float sigma, float gap_e, bool outward) {
	float re = eye.x;
	float L = g_prof.w, Rout = g_prof2.x;
	float R2 = 2.0 * g_prof.y;
	// the fillet's closed forms
	float ul = max(sigma, g_prof2.y);
	float span = 0.5 - ul;
	vec2 f0 = geo_F(b, ul);
	float s0 = sqrt(ul), e0 = sqrt(ul - sigma);
	float Dw = s0 + e0;
	float sL = sqrt(max(0.5 - sigma, 0.0));
	float wL = 2.0 * log((0.70710678 + sL) / Dw);
	// on the fillet from the ray's origin (its turning point, or the cylinder's end) to the zone's edge
	vec2 SLf = f0 * wL + geo_G_whole(sigma);
	float Lc = g_prof.z;
	vec2 rest;
	if (le >= L) {
		// from the edge in to the origin and out again, and straight from the eye to the edge
		float qR = sqrt(max(geo_under(le, b, gap_e) * (Rout + b), 0.0));
		float q2 = sqrt(max(gap_e * (re + b), 0.0));
		float dq = (le - L) * (re + Rout) / max(qR + q2, GEO_TINY20);
		rest = 2.0 * SLf + vec2(geo_atan2(b * dq, b * b + qR * q2), dq);
	} else if (le > Lc) {
		// on the fillet from the origin to the eye
		float su = eye.y, eu = sqrt(gap_e / R2);
		float ue = su * su;
		float w = 2.0 * log((su + eu) / Dw);
		vec2 sef = f0 * w + geo_G(sigma, sqrt(max(ue - ul, 0.0) / span));
		// outward from the eye to the edge; inward to the origin and out to the edge
		rest = outward ? SLf - sef : SLf + sef;
	} else {
		rest = SLf;
	}
	return rest;
}

// Where the ray of impact b, across direction t of the eye at en, leaves the zone having turned by
// turn in its plane: the point (|pos| = Rout) and its direction there, in R^4's xyz.
void geo_exit_at(vec3 en, vec3 t, float b, float turn, out vec3 pos, out vec3 dir) {
	float Rout = g_prof2.x;
	float qR = sqrt(max((Rout - b) * (Rout + b), 0.0));
	vec2 sc = geo_sincos(turn);
	vec3 nx = sc.y * en + sc.x * t;
	vec3 tx = sc.y * t - sc.x * en;
	pos = Rout * nx;
	dir = (qR * nx + b * tx) / Rout;    // b = Rout sin of its angle off the outward radial
}

// ---------------------------------------------------------------- the way out by a table
// Foveation's passes (foveation.gdshaderinc) follow many rays out of the zone,
// from inside it every one. For one eye a ray's way
// across hangs only on its sigma and whether it starts outward (geo_exit_rest): so each frame a row
// per eye and start (outward, inward) holds it (besides its way along the cylinder, which a texel
// adds: geo_exit_cyl, cheap, and next to r_min many turns) at GEO_XN rays from b = 0 to b = b_max
// (r of an eye in the zone, Rout of one outside), evenly in
//   x = sign(d) ln(1 + |d| / GEO_XA) - ln(1 + g / GEO_XB),   d = sigma - u0,  g = (b_max - b) / 2R:
// crowded next to d = 0 (b = r_min: the photon sphere, or the crease), where the turn grows as
// ln |d|, a straight line in x, and next to b_max (a ray along the sphere of the eye, or grazing the
// zone's ball), where it bends as the root of g. A texel takes the way between its row's two nodes
// about it, linearly in x. Where the cell between them is good (geo_xt_good) the ray half way
// between is off that line by at most GEO_XTOL, a few times the way's own error in float32, which
// alone then fails no cell. The others are where the turn changes faster than the row can tell: next to
// the photon sphere, and along the sphere of an eye that stands on the fillet within a centimetre of the
// cylinder's end, where the two meet (three such rays in a hundred, but four in ten on a throat with a bend ten times its radius).
// The place such a ray leaves at may be off by a part of a turn, but it is the right one for a ray 1.5e-6 radians
// beside it, less than a five hundredth of the headset's pixel: ref/test_gpu.py (its limit is 1e-5). The latter
// goes as the root of GEO_XB: at 1e-7 it was over the limit on the broad bends. So no pass works a ray's way out by
// itself: that code, for next to no ray, made the passes too long for the headset's cache of instructions, and they
// took up to two thirds longer.
const float GEO_XA = 1e-8;
const float GEO_XB = 1e-10;
const float GEO_XTOL = 3e-5;           // radians of turn
const float GEO_XTOL_WAY = 1e-4;       // metres, and as a share of the length

float geo_xt_s(float d) { return sign(d) * log(1.0 + abs(d) / GEO_XA); }

// a ray's place along its eye's row, by its d and g
float geo_xt_x(float d, float g) { return geo_xt_s(d) - log(1.0 + g / GEO_XB); }

// a ray's g from its b and gap (geo_exit_ray), for the eye at |l| = le
float geo_xt_g(float le, float b, float gap) { return (le >= g_prof.w ? g_prof2.x - b : gap) / (2.0 * g_prof.y); }

// the eye's rows' ends: x at b = 0 and at b = b_max
vec2 geo_xt_range(float le, vec3 eye) {
	float R2 = 2.0 * g_prof.y;
	bool out_ = le >= g_prof.w;
	return vec2(geo_xt_x(-g_prof.x / R2 - g_prof2.y, (out_ ? g_prof2.x : eye.x) / R2),
			geo_xt_x((out_ ? g_prof.y : eye.z) / R2 - g_prof2.y, 0.0));
}

// Invert x directly. Here d = b - r_min and g = b_max - b are in metres,
// h = d + g. With k = B exp(-x) the two halves of the signed log give
//   d >= 0: (A + d) k = A (B + g)
//   d <= 0: (A - d) (B + g) = A k.
// Keep both small distances directly, including next to the ends of the row.
void geo_xt_ray(float le, vec3 eye, float x, out float sigma, out float gap, out float b) {
	bool outside = le >= g_prof.w;
	float R2 = 2.0 * g_prof.y;
	float A = R2 * GEO_XA, B = R2 * GEO_XB;
	float h = (outside ? g_prof.y : eye.z) - R2 * g_prof2.y;
	float k = B * exp(-x);
	float z = B + h;
	float d, g;
	if (k <= z) {
		d = A * (z - k) / (A + k);
		g = max((k * (A + h) - A * B) / (A + k), 0.0);
	} else {
		d = 2.0 * A * (z - k) / (A + z + sqrt((z - A) * (z - A) + 4.0 * A * k));
		g = h - d;
	}
	sigma = geo_sigma(d + R2 * g_prof2.y);
	b = max((outside ? g_prof2.x : eye.x) - g, 0.0);
	gap = (outside ? eye.x - g_prof2.x : 0.0) + g;
}

// the node at place k (0 .. GEO_XN - 1, a half for the ray between two) of the eye's row: its way
// across besides the cylinder's (geo_exit_rest), and its own x
vec3 geo_xt_node(float le, vec3 eye, bool outward, vec2 xr, float k) {
	float sigma, gap, b;
	geo_xt_ray(le, eye, mix(xr.x, xr.y, k / float(GEO_XN - 1)), sigma, gap, b);
	return vec3(geo_exit_rest(le, eye, b, sigma, gap, outward), geo_xt_x(sigma - g_prof2.y, geo_xt_g(le, b, gap)));
}

// whether a ray between nodes a and c of a row may take the line between them, m the node between
bool geo_xt_good(vec3 a, vec3 m, vec3 c) {
	vec2 line = mix(a.xy, c.xy, (m.z - a.z) / (c.z - a.z));
	return geo_finite(a.x + a.y + m.x + m.y + c.x + c.y + line.x + line.y) && c.z > a.z
			&& abs(m.x - line.x) <= GEO_XTOL && abs(m.y - line.y) <= GEO_XTOL_WAY * (1.0 + abs(m.y));
}

// texel k of the eye's row (the table's pass writes them): node k (geo_xt_node), and 1 if the cell
// from it to node k + 1 is good, else 0
vec4 geo_xt_texel(float le, vec3 eye, bool outward, vec2 xr, int k) {
	vec3 a = geo_xt_node(le, eye, outward, xr, float(k));
	if (k >= GEO_XN - 1) return vec4(a, 0.0);
	vec3 m = geo_xt_node(le, eye, outward, xr, float(k) + 0.5);
	vec3 c = geo_xt_node(le, eye, outward, xr, float(k + 1));
	return vec4(a, geo_xt_good(a, m, c) ? 1.0 : 0.0);
}

// a ray's place in its eye's row (b, gap and sigma from geo_exit_ray, xr from geo_xt_range): its x,
// and the node k at or before it
float geo_xt_place(float le, float b, float gap, float sigma, vec2 xr, out int k) {
	float x = geo_xt_x(sigma - g_prof2.y, geo_xt_g(le, b, gap));
	k = clamp(int((x - xr.x) / (xr.y - xr.x) * float(GEO_XN - 1)), 0, GEO_XN - 2);
	return x;
}

// a ray's way across from its row's texels k and k + 1 and its x (geo_xt_place): (its turn in its plane, its length, 1 if it goes on into the other universe, else 0). (Next to the
// crease of h < R nodes next to one another may round to one x)
vec3 geo_xt_way(vec4 a, vec4 c, float x, float le, float b, float sigma, bool outward) {
	return vec3(mix(a.xy, c.xy, clamp((x - a.z) / max(c.z - a.z, GEO_TINY20), 0.0, 1.0)) + geo_exit_mc(le, outward) * geo_exit_cyl(b, sigma),
			!outward && sigma < g_prof2.y ? 1.0 : 0.0);
}

// How much more the turn is for a ray whose b is a metre more (geo_xt_way's derivative, by the line it takes), next to the
// photon sphere without bound. A ray that starts outward never comes to that sphere: next to it its turn changes by less from a node to the next than float32 tells, and
// so its cells there are taken for no narrower than a pixel
float geo_xt_spread(vec4 a, vec4 c, float le, float b, float gap, float sigma, bool outward) {
	float R2 = 2.0 * g_prof.y, ends = 1.0 / ((outward ? 5e-5 : GEO_XA) + abs(sigma - g_prof2.y)) + 1.0 / (GEO_XB + geo_xt_g(le, b, gap));
	float k = -R2 * sigma * (g_prof.x + b);         // rho0^2 - b^2
	return (c.x - a.x) / max(c.z - a.z, GEO_TINY20) * ends / R2 + (sigma < g_prof2.y ? geo_exit_mc(le, outward) * g_prof.x * inversesqrt(max(k, 1e-12)) / max(k, 1e-12) : 0.0);
}

// ---------------------------------------------------------------- the floor in the zone
// A loop that a compute pass wants left one (foveation.gdshaderinc's): written out, the search for the least margin alone was 24 copies, and the passes that look
// for the floor a seventh longer. Godot's own shaders have no such word
#ifndef LOOP
#define LOOP
#endif
// In the ray plane the vertical is A (cos phi, sin phi). At radius r the
// ray stays above the floor as long as |psi - phi| < acos(d/r), d = -lift/A.
// Keep psi unwrapped until the first contact, including a complete turn.
// On a fillet use x = W/2 as in geo_fillet. The two components of a ray's
// way from its radial turn or the cylinder end grow smoothly in x even
// next to the photon sphere. The roots are sqrt(u), sqrt(u - sigma).
struct GeoLeg {
	float b, sigma, ul, span;
	vec2 f0;
	float Dw, xL;
};

// under: 1/2 less sigma, which the caller may know better than float32 does by the two (geo_under): a ray that only just comes into the zone had no way in it at all
GeoLeg geo_leg(float b, float sigma, float under) {
	GeoLeg g;
	g.b = b;
	g.sigma = sigma;
	g.ul = max(sigma, g_prof2.y);
	g.span = sigma < g_prof2.y ? 0.5 - g.ul : under;
	g.f0 = geo_F(b, g.ul);
	float s0 = sqrt(g.ul), e0 = sqrt(g.ul - sigma);
	g.Dw = s0 + e0;
	g.xL = log((0.70710678 + sqrt(max(under, 0.0))) / g.Dw);
	return g;
}

// x of the point of a leg whose roots of u and of u - sigma are se
float geo_leg_x(GeoLeg g, vec2 se) {
	return max(log((se.x + se.y) / g.Dw), 0.0);
}

// at x on a leg: (psi, len) from its origin, and the roots of u and u - sigma
// there. The root that starts from nought (u - sigma's at a turning point, u's at the cylinder's end)
// is Dw sinh x: the difference of Dw exp(x) and sigma over it keeps none of its digits next to the start.
void geo_leg_at(GeoLeg g, float x, out vec2 pl, out vec2 se) {
	float ex = exp(x);
	float ew = g.Dw * ex, q = g.sigma / ew;
	se = 0.5 * vec2(ew + q, ew - q);
	float x2 = x * x;
	float sh = g.Dw * (x < 0.3 ? x * (1.0 + x2 * (0.166666667 + x2 * (0.00833333333 + x2 * 0.000198412698))) : 0.5 * (ex - 1.0 / ex));
	bool turns = g.ul == g.sigma;
	if (turns) se.y = sh;
	else if (g.ul == 0.0) se.x = sh;
	float u = se.x * se.x;
	float v = (turns ? se.y : sqrt(max(u - g.ul, 0.0))) * inversesqrt(g.span);
	pl = g.f0 * (2.0 * x) + geo_G(g.sigma, v);
}

// Radius of the only possible interior minimum of either angular margin.
// |dpsi/dr| = b/(r sin(theta) sqrt(r²-b²)); |d acos(d/r)/dr| = |d|/(r sqrt(r²-d²)).
// The ray turns faster iff (Rout-r)² (1-b²/r²) > R² (1-b²/d²). The left
// side peaks at rc. For d<0 only the smaller root can be a minimum,
// for d>0 only the larger, for either direction of travel.
// With q = sqrt(r²-b²) both sides meet where (Rout-r) q = k r, and what is left of that bends one way all along q: Newton comes to
// the root from the end beyond it without ever passing it (three steps on the average, 13 where R is 320 rho0; in r itself it would creep
// away from r = b).
// Next to a stationary margin a thousandth of the way changes nothing. Below the tube's rho0 a d < 0 has no such root.
float geo_floor_extremum(float b, float d) {
	float R = g_prof.y, Rout = g_prof2.x;
	if (b >= abs(d)) return Rout;
	float rc = pow(b*b*Rout, 1.0/3.0);
	float k = R * sqrt((abs(d)-b)*(abs(d)+b)) / abs(d);
	float h = Rout - rc;
	if ((d < 0.0 && (rc <= abs(d) || abs(d) <= g_prof.x)) || h*h*h <= k*k*Rout) return Rout;
	float r = d < 0.0 ? abs(d) : Rout, q = sqrt((r-b)*(r+b)), by = r;
	LOOP for (int i = 0; i < 24 && abs(by) > 1e-3 * r; i++) {
		by = r * ((Rout-r)*q - k*r) / (q*(q+k) - (Rout-r)*r);
		q += by;
		r = sqrt(b*b + q*q);
	}
	return r;
}

float geo_leg_radius_x(GeoLeg g, float r) {
	if (r <= max(g.b, g_prof2.z)) return 0.0;
	vec2 se = sqrt((r - vec2(g_prof.x, g.b)) / (2.0 * g_prof.y));
	return min(geo_leg_x(g, se), g.xL);
}

// The end of the accessible angular interval. Evaluate the difference
// from pi using atan2, also where an entire latitude shrinks to a point.
float geo_floor_angle(float d, float r) {
	return geo_atan2(sqrt(max((r - d) * (r + d), 0.0)), d);
}

float geo_relative(float psi, float phi) {
	float a = psi - phi;
	return a - 2.0 * GEO_PI * round(a / (2.0 * GEO_PI));
}

// Result as a point of the space, the way from the eye, and the distance
// along w from the point's universe (zero on its flat sheet).
// wd: how far its w is from its sheet's, h - |w|. low: how near the ray came to the floor before that, in radians of the
// arc over it, where it turned away again (none: 1e9). It tells of a floor that a ray beside this one may meet first.
struct GeoFloor {
	float psi, l, way, r, wd, low;
};

// The fillet from xa to xb, above the floor at the start. In the portion
// where a contact is possible, check the minimum (if any) then the end.
// Within either bracket "still inside" can change to false only once.
bool geo_floor_leg(GeoLeg g, float d, float gap0, float phi, float xd, float xmid, float side, float dir,
		float xa, float xb, inout vec2 path, inout GeoFloor hit) {
	vec2 se, pl;
	geo_leg_at(g, xa, pl, se);
	vec2 origin = path - dir * pl;
	path = origin;                      // start of the cylinder or of the outgoing leg
	if (max(xa, xb) < xd) return false;
	xa = max(xa, xd);
	xb = max(xb, xd);
	if (xd > 0.0 && xa == xd) geo_leg_at(g, xa, pl, se);
	float phase = geo_relative(origin.x + dir * pl.x, phi) - dir * pl.x;
	// The first bracket ends at the extremum if that is on the way, the next at the leg's end. A bracket starts above the
	// floor, and one that ends above it is above it all the way.
	bool more = (xmid - xa) * (xmid - xb) < 0.0;
	float x0 = xa, x1 = more ? xmid : xb, x = x1;
	float m0 = max(geo_floor_angle(d, max(g_prof.x + 2.0 * g_prof.y * se.x * se.x, abs(d))) - abs(phase + dir * pl.x), 0.0);
	float m1 = 0.0, was = 1e9;
	bool end = true, last = false, look = true, met = false;
	LOOP for (int it = 0; it < 23 && look; it++) {
		geo_leg_at(g, x, pl, se);
		float u = se.x * se.x;
		float r = g_prof.x + 2.0 * g_prof.y * u;
		float a = phase + dir * pl.x;
		// r - |d| = (r0 - |d|) + 2R (u - u_lo). At a turn se.y
		// resolves the last difference even when u rounds to u_lo.
		float du = g.ul == g.sigma ? se.y * se.y : u - g.ul;
		// At xd r is |d| and q nought, not what they round to: the leg stops there because the ray cannot stay above the
		// floor past it. A ray that comes down on that very point would otherwise fall through (one pixel in tens of millions).
		float q = xd > 0.0 && x == xd ? 0.0 : sqrt(max((gap0 + 2.0 * g_prof.y * du) * (r + abs(d)), 0.0));
		float margin = geo_atan2(q, d) - abs(a);
		if (end) {
			// A stationary contact can round to two roots or none.
			// Compare its height in the precision of the ray plane
			// and the sweep. The first two terms bound the change
			// of r cos(a) all the way to a polar contact (q = 0).
			float da = abs(margin);
			// Roundoff in d, the radial increment and the angles
			// contributes on three scales: |d|, r - rho0 and q. The eye's
			// place on the fillet is a difference of its l and Lc.
			float tol = GEO_EPS * (abs(d) + 4.0 * (r - g_prof.x) + 8.0 * q + 2.0 * g_prof.z);
			if (da * (q + 0.5 * r * da) <= tol) margin = 0.0;
		}
		if (end && margin > 0.0) {
			if (more) hit.low = min(hit.low, margin);
			x0 = x;
			m0 = margin;
			x = x1 = xb;
			look = more;
			more = false;
		} else if (last || abs(margin) < 1e-6 || abs(x1-x0) < 1e-6 || it == 22) {
			vec2 point = origin + dir * pl;
			hit.psi = point.x;
			hit.way = point.y;
			hit.l = side * (g_prof.z + g_prof.y * (2.0 * geo_asin(min(se.x, 1.0)) - g_prof2.w));
			hit.r = r;
			float st = 2.0 * sqrt(max(u * (1.0 - u), 0.0));
			hit.wd = g_prof.y * (1.0 - 2.0*u) * (1.0 - 2.0*u) / (1.0 + st);
			met = true;
			look = false;
		} else {
			// Newton on the angular margin. Multiply both terms by q
			// to keep the rate finite at r = |d|. Bisect outside.
			end = false;
			if (margin > 0.0) {
				x0 = x;
				m0 = margin;
			} else {
				x1 = x;
				m1 = margin;
			}
			float dr = 4.0 * g_prof.y * se.x * se.y;
			float dpsi = 2.0 * geo_F(g.b, u).x;
			float slope = d * dr / r - sign(a) * dir * dpsi * q;
			// q grows as the root of x - xd: a line in y, x = xd + y^2, is nearer to the margin than one in x
			float dx = margin * q / slope, y = xd > 0.0 ? 1.0 - 0.5 * dx / (x - xd) : 0.0;
			float xn = y > 0.0 ? xd + (x - xd) * y * y : x - dx;
			bool newton = geo_finite(xn) && (xn - x0) * (xn - x1) < 0.0;
			// Next to a root that is not a double one Newton's error is about the step's square, and the margin then
			// only roundoff, which further steps would follow.
			last = newton && abs(margin) < 1e-3 && abs(xn - x) < min(3e-4, 0.2 * was);
			was = abs(xn - x);
			x = newton ? xn : mix(x0, x1, clamp(m0 / max(m0 - m1, 1e-9), 0.1, 0.9));
		}
	}
	return met;
}

// The straight way to the zone of a ray that enters it from outside (geo_exit_ray): its metres, then the metres from the point of the ray's line nearest
// the centre to the zone's edge and to the eye
vec3 geo_to_zone(float le, vec3 eye, float b, float gap) {
	float Rout = g_prof2.x;
	float qR = sqrt(max(geo_under(le, b, gap) * (Rout + b), 0.0));
	float qe = sqrt(max(gap * (eye.x + b), 0.0));
	return vec3((le - g_prof.w) * (eye.x + Rout) / max(qR + qe, GEO_TINY20), qR, qe);
}

// Whether it meets the floor on that way, to metres long
bool geo_floor_first(vec3 eye, vec3 en, vec3 t, float ca, float sa, float to) {
	return eye.x * en.z + to * (ca * en.z + sa * t.z) + g_lift <= 0.0;
}

// Whether a ray that enters the zone (geo_exit_ray) and turns by turn on its way across may meet the floor in there, without a search: 0 it does not,
// 2 it comes to the floor before the zone, 1 it may. path: (unwrapped sweep, distance) where it enters the zone. In its plane the part of it above the
// floor has r cos(psi - phi) > d. low: how near it came to the floor, as GeoFloor has it.
int geo_floor_may(float el, vec3 eye, vec3 en, vec3 t, float ca, float sa, float b, float gap, float turn, out float d, out float phi, out vec2 path, out float low) {
	float Rout = g_prof2.x;
	d = phi = 0.0;
	path = vec2(0.0);
	low = 1e9;
	if (g_lift > Rout) return 0;
	bool outside = abs(el) >= g_prof.w;
	if (outside) {
		vec3 to = geo_to_zone(abs(el), eye, b, gap);
		if (geo_floor_first(eye, en, t, ca, sa, to.x)) return 2;
		path = vec2(geo_atan2(b * to.x, b * b + to.y * to.z), to.x);
	}
	vec2 z = vec2(en.z, t.z);
	float m = en.x * t.y - en.y * t.x;
	float A = sqrt(dot(z,z) / max(dot(z,z) + m*m, GEO_TINY20));
	if (A == 0.0 || abs(g_lift) > Rout * A) return 0;
	d = -g_lift / A;
	phi = geo_atan2(t.z, en.z);
	// For d <= 0 the allowed arc is narrowest at the exit radius.
	// For 0 < d <= b neither end can turn as fast as the ray, so
	// an unwrapped turn still inside that arc at the exit is clear.
	if (d <= b) {
		float T = geo_floor_angle(d, Rout);
		float a = geo_relative(path.x, phi), at_exit = a + turn - path.x;
		if (a > -T && at_exit < T) {
			low = min(a + T, T - at_exit);
			return 0;
		}
		// Past both the throat's narrowest place and the ray's turning point the floor can only be met from r = D out,
		// after as many turns as it takes to get there and before. From there to the zone's edge the ray turns by
		// at most over: b / (r^2 r' sqrt(1 - b^2 / r^2)) a metre of r, all of it falling with r.
		float D = -d;
		if (D > max(b, g_prof2.z) && (outside || eye.x <= D)) {
			float c = (Rout - D) / g_prof.y;
			float over = (Rout - D) * b / (D * sqrt(max((1.0 - c) * (1.0 + c) * (D - b) * (D + b), GEO_TINY20)));
			float out_ = geo_relative(turn, phi);     // (turn: from the eye on)
			if (out_ < T && out_ - over > -T && (!outside || (a > -T && a + over < T))) {
				low = min(T - out_, out_ - over + T);
				return 0;
			}
		}
	}
	return 1;
}

// First contact of the ray before it leaves the zone, as geo_floor_may has it: 1 in the zone, at f; 0 none (then only f.low is told); 2 before the zone.
int geo_floor(float el, vec3 eye, vec3 en, vec3 t, float ca, float sa, float b, float gap, float sigma, float turn, out GeoFloor f) {
	float Lc = g_prof.z;
	float le = abs(el), side = el < 0.0 ? -1.0 : 1.0;
	f.psi = 0.0;
	f.l = el;
	f.way = 0.0;
	f.r = eye.x;
	f.wd = 0.0;
	float d, phi;
	vec2 path;                          // (unwrapped sweep, distance) at the next piece's start
	int may = geo_floor_may(el, eye, en, t, ca, sa, b, gap, turn, d, phi, path, f.low);
	if (may != 1) return may;
	// Keep the signed radial gap at the start of the fillet, before
	// adding rho0 rounds away its low bits. At equality the two angular
	// bounds meet: take the same pole on both legs and the cylinder.
	float r0 = max(b, g_prof2.z);
	float gap0 = (g_prof.x - abs(d)) + 2.0 * g_prof.y * max(sigma, g_prof2.y);
	if (abs(gap0) <= 4.0 * GEO_EPS * r0) {
		d = sign(d) * r0;
		gap0 = 0.0;
	}
	GeoLeg g = geo_leg(b, sigma, 0.5 - sigma);
	if (g.span <= 0.0) return 0;
	float xd = geo_leg_radius_x(g, abs(d));
	float xmid = geo_leg_radius_x(g, geo_floor_extremum(b, d));
	float xa = le >= g_prof.w ? g.xL : min(geo_leg_x(g, vec2(eye.y, sqrt(gap / (2.0*g_prof.y)))), g.xL);
	bool incoming = le > Lc && ca < 0.0;
	LOOP for (int leg = 0; leg < 2; leg++) {
		if (le <= Lc || (leg == 1 && sigma < g_prof2.y)) {
			// On the cylinder turn is uniform in distance. This includes
			// rays perpendicular to the axis: no division by axial speed.
			float l0 = le <= Lc ? le : Lc;
			float rm = g_prof2.z;
			float dr = 2.0 * g_prof.y * (g_prof2.y - sigma);
			float speed = le <= Lc ? ca : -sqrt(max(dr * (rm + b), 0.0)) / rm;
			float rate = b / (rm*rm);
			float span = speed >= 0.0 ? Lc - l0 : Lc + l0;
			float length_ = span / max(abs(speed), GEO_TINY20);
			if (abs(d) <= rm && rate > 0.0) {
				float delta = geo_floor_angle(d, rm) - geo_relative(path.x, phi);
				float s = max(delta, 0.0) / rate;
				if (s <= length_ || speed == 0.0) {
					f.psi = path.x + s * rate;
					f.way = path.y + s;
					f.l = side * (l0 + speed * s);
					f.r = rm;
					f.wd = g_prof.y * (1.0 - geo_sin(g_prof2.w)) + Lc - abs(f.l);
					return 1;
				}
			}
			// (the floor below the cylinder, or a plane too level to reach it)
			if (abs(d) > rm) f.low = min(f.low, abs(d) / rm - 1.0);
			if (speed == 0.0) return 0;
			path += vec2(rate, 1.0) * length_;
			if (speed < 0.0) side = -side;
			xa = 0.0;
		}
		if (geo_floor_leg(g, d, gap0, phi, xd, xmid, side, incoming ? -1.0 : 1.0,
				xa, incoming ? 0.0 : g.xL, path, f)) return 1;
		if (!incoming) break;
		incoming = false;
		xa = 0.0;
	}
	return 0;
}

// w of the space's sheets (WormholeSpace.h)
float geo_h() { return g_prof.z + g_prof.y * (1.0 - geo_sin(g_prof2.w)); }

// |l| of the space's point r from the throat's middle in xyz whose w is wd off its sheet's (GeoFloor.wd). On a fillet by both: by
// wd alone the digits go next to the sheet, by r next to the cylinder.
float geo_l_at(float r, float wd) {
	float R = g_prof.y, end = R * (1.0 - geo_sin(g_prof2.w));       // wd at the cylinder's ends
	if (r >= g_prof2.x) return g_prof.w + r - g_prof2.x;
	return wd >= end ? g_prof.z + end - wd : g_prof.z + R * (geo_atan2(1.0 - wd / R, 1.0 - (r - g_prof.x) / R) - g_prof2.w);
}

// ---------------------------------------------------------------- points of R^4
// The space as the hypersurface (r(l) n, w(l)) of R^4 (docs/geometry.md): its profile curve in the
// quarter plane (rho = |xyz|, a = |w|) is the tube rho = rho0, the fillet's arc round
// K = (Rout, Lc - R sin th0) and the sheet a = h. The signed distance to it (positive between the
// sheets and outside the tube) and its gradient (d/drho, d/dw).
vec3 geo_sdf(float rho, float w) {
	float a = abs(w);
	float sw = w < 0.0 ? -1.0 : 1.0;
	float R = g_prof.y;
	float Kr = g_prof2.x, Ka = g_prof.z - R * geo_sin(g_prof2.w);
	float dr = rho - Kr, da = a - Ka;
	if (dr <= 0.0 && da <= 0.0) return vec3(rho - g_prof.x, 1.0, 0.0);
	if (dr >= 0.0 && da >= 0.0) return vec3(Ka + R - a, 0.0, -sw);
	if (dr < 0.0) {
		float q = length(vec2(dr, da));
		return vec3(R - q, -dr / q, -da / q * sw);
	}
	float d1 = rho - g_prof.x, d2 = Ka + R - a;
	return d1 < d2 ? vec3(d1, 1.0, 0.0) : vec3(d2, 0.0, -sw);
}

// the unit normal of the space at its point P (WormholeSpace.normal4 up to sign)
vec4 geo_normal(vec4 P) {
	float rho = length(P.xyz);
	vec3 s = geo_sdf(rho, P.w);
	return normalize(vec4(s.y * P.xyz / rho, s.z));
}

// A vertex of a ball or cube wholly in one flat sheet (Renderer.ball_in_zone and cube_in_zone
// check that it is). The third axis keeps the winding of the eye's chart, mirrored in B.
vec4 geo_flat_vertex(vec4 C, vec4 E1, vec4 E2, vec3 v, float size, out vec4 E3) {
	E3 = vec4(sign(C.w) * cross(E1.xyz, E2.xyz), 0.0);
	vec3 x = size * (v.x * E1.xyz + v.y * E2.xyz + v.z * E3.xyz);
	return vec4(C.xyz + x, C.w);
}

// and an eye's at l = el, whose root of u is su
float geo_eye_w(float el, float su) {
	float le = abs(el);
	if (le <= g_prof.z) return el;
	return (el < 0.0 ? -1.0 : 1.0) * (le < g_prof.w ? g_prof.z + g_prof.y * (2.0 * su * sqrt(max(1.0 - su * su, 0.0)) - geo_sin(g_prof2.w)) : geo_h());
}

// (l, n) of the space's point P
float geo_l_of(vec4 P, out vec3 n) {
	float rho = length(P.xyz);
	n = P.xyz / rho;
	float a = abs(P.w);
	float sw = P.w < 0.0 ? -1.0 : 1.0;
	float R = g_prof.y;
	float Kr = g_prof2.x, Ka = g_prof.z - R * geo_sin(g_prof2.w);
	if (rho >= Kr) return sw * (g_prof.w + rho - Kr);
	if (a <= Ka) return P.w;
	return sw * (g_prof.z + R * (geo_atan2(a - Ka, Kr - rho) - g_prof2.w));
}

// To which side of the direction n c is, and how far off it (w). Less what it has along n twice: next to n the rest of the first time is as much as float32 leaves of c, and a tenth of a millimetre off it that side was not at a
// right angle to n by some thousandths
vec4 geo_aside(vec3 c, vec3 n) {
	vec3 off = c - dot(c, n) * n;
	off -= dot(off, n) * n;
	float side = length(off);
	return vec4(side > 1e-6 ? off / side : normalize(cross(n, abs(n.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), side);
}

const float GEO_NEVER = 9.0;
// When c0 + t (c1 + t c2) leaves the side of nought that it is on at t = 0; GEO_NEVER: it does not
vec3 geo_leaves(vec3 c0, vec3 c1, vec3 c2) {
	vec3 is = mix(vec3(1.0), vec3(-1.0), lessThan(c0, vec3(0.0))), D_ = c1 * c1 - 4.0 * c2 * c0, by = sqrt(max(D_, 0.0)) - is * c1;
	return mix(vec3(GEO_NEVER), min(2.0 * abs(c0) / max(by, vec3(1e-9)), vec3(GEO_NEVER)), greaterThan(min(D_, by), vec3(0.0)));
}
// When it comes from above nought to under it: -1 if it begins under it, GEO_NEVER if it does not come. again: and when one that begins under it, leaves it and comes back does; -1: none of that
vec3 geo_comes(vec3 c0, vec3 c1, vec3 c2, out vec3 again) {
	vec3 D_ = c1 * c1 - 4.0 * c2 * c0, root = sqrt(max(D_, 0.0)), by = root - c1;
	bvec3 under = lessThan(c0, vec3(0.0));
	again = mix(vec3(-1.0), (c1 + root) / max(-2.0 * c2, vec3(1e-9)), lessThan(max(max(c0, c2), -min(D_, c1)), vec3(0.0)));
	return mix(mix(vec3(GEO_NEVER), min(2.0 * c0 / max(by, vec3(1e-9)), vec3(GEO_NEVER)), greaterThan(min(D_, by), vec3(0.0))), vec3(-1.0), under);
}
