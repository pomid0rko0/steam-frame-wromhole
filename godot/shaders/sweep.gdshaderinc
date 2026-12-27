// The sweep table (geo.gdshaderinc, geo_G; docs/geometry.md, «Интеграл без шагов») for the throat's
// shape, worked out anew whenever that changes: a compute shader's body for foveation.gd, which puts the
// header and layout.gdshaderinc before it. An invocation a column, down all its rows.
//
// G = the integral of (F(u) - F(u_lo)) dW over the fillet from u_lo, F geo_F's, dW = du / sqrt(u (u -
// sigma)), by Gauss's four points a row in v = sqrt((u - u_lo) / (1/2 - u_lo)). Texel (column, row): G's
// turn and length, then half the difference of the turn in the columns and in the rows on either side,
// the cubic's slopes, nought at the axes' ends and at b = r_min, where G turns. So each invocation
// carries its neighbours' columns too, and a row is stored once the next is known.
//
// float32 keeps the sums to about 1e-7 rad: F - F(u_lo) is worked out with the difference taken
// before rounding, and the sums carry their rounding along (add).
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0, std140) uniform Shape {
	vec4 prof;          // g_prof
	vec4 prof2;         // g_prof2
	vec4 tabx;          // g_tabx
} sh;
layout(set = 0, binding = 1, rgba32f) uniform restrict writeonly image2D tab_img;

float sweep_axis(float t) { return t * t * (2.0 - t * t); }

void add(inout vec3 sum, inout vec3 lost, vec3 x) {
	precise vec3 y = x - lost;
	precise vec3 s = sum + y;
	precise vec3 e = (s - sum) - y;
	lost = e;
	sum = s;
}

void main() {
	int i = int(gl_GlobalInvocationID.x);
	if (i > 2 * GEO_GN) return;
	const float n = float(GEO_GN);
	float rho0 = sh.prof.x, R = sh.prof.y, u0 = sh.prof2.y;
	// this column and its neighbours: sigma - u0 (geo_G_column's inverse)
	vec3 t = clamp((vec3(i - 1, i, i + 1) - n) / n, -1.0, 1.0);
	vec3 q = t * t * (2.0 - t * t);
	vec3 off = q * q * mix(vec3(1.0 / sh.tabx.y), vec3(-1.0 / sh.tabx.x), lessThan(t, vec3(0.0)));
	vec3 below = max(-off, vec3(0.0));              // u_lo - sigma
	vec3 lo = u0 + max(off, vec3(0.0));
	vec3 span = mix(vec3(0.5 - u0), (0.5 - u0) * (1.0 - q) * (1.0 + q), greaterThan(off, vec3(0.0)));
	vec3 b = rho0 + 2.0 * R * (u0 + off);
	vec3 r0 = rho0 + 2.0 * R * lo;
	vec3 K0 = (1.0 - lo) * (r0 + b);
	vec3 c0 = sqrt(0.5 * R / K0);
	vec3 turn = vec3(0.0), way = vec3(0.0), turn_lost = vec3(0.0), way_lost = vec3(0.0);
	vec3 turn1 = vec3(0.0);     // a row before, and its way
	float way1 = 0.0, turn2 = 0.0;
	for (int j = 0; j <= GEO_GN; j++) {
		if (j > 0) {
			float va = sweep_axis(float(j - 1) / n), vb = sweep_axis(float(j) / n);
			vec3 dt = vec3(0.0), dw = vec3(0.0);
			for (int k = 0; k < 4; k++) {
				float x = k < 2 ? (k == 0 ? -0.8611363115940526 : -0.33998104358485626) : (k == 2 ? 0.33998104358485626 : 0.8611363115940526);
				float w = k == 1 || k == 2 ? 0.6521451548625461 : 0.34785484513745385;
				float v = 0.5 * (va + vb + (vb - va) * x);
				vec3 du = span * v * v;
				vec3 r = r0 + 2.0 * R * du;
				vec3 K = (1.0 - lo - du) * (r + b);
				// r^2 = r0^2 + du rr, K = K0 + du kk
				vec3 rr = 4.0 * R * (r0 + R * du), kk = 2.0 * R * (1.0 - lo) - (r + b);
				vec3 A = r0 / r * sqrt(K0 / K), B = r / r0 * sqrt(K0 / K);      // F over F(u_lo)
				vec3 weight = w * (vb - va) * v * span / sqrt(max((lo + du) * (below + du), 1e-10 * 1e-10 * 1e-10));
				dt -= weight * du * (rr * K + r0 * r0 * kk) / (r * r * K * (A + 1.0));
				dw += weight * du * (rr * K0 - r0 * r0 * kk) / (r0 * r0 * K * (B + 1.0));
			}
			add(turn, turn_lost, dt * b / r0 * c0);
			add(way, way_lost, dw * r0 * c0);
		}
		// the row before: its slope down the rows from the one before it to this one
		if (j > 0) {
			bool edge = i == 0 || i == GEO_GN || i == 2 * GEO_GN;
			imageStore(tab_img, ivec2(i, j - 1), vec4(turn1.y, way1, edge ? 0.0 : 0.5 * (turn1.z - turn1.x), j == 1 ? 0.0 : 0.5 * (turn.y - turn2)));
		}
		if (j == GEO_GN) {
			bool edge = i == 0 || i == GEO_GN || i == 2 * GEO_GN;
			imageStore(tab_img, ivec2(i, j), vec4(turn.y, way.y, edge ? 0.0 : 0.5 * (turn.z - turn.x), 0.0));
		}
		turn2 = turn1.y;
		turn1 = turn;
		way1 = way.y;
	}
}
