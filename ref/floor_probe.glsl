// Vary only the choice of branch. Hold the other eye data fixed so that forcing
// an eye position must reproduce its ordinary distance on all three inward rays.
// b = 4.5 * 0.75 > rho0: no cylinder contribution depending on l. Ray 4 misses.
void main() {
	int i = int(gl_GlobalInvocationID.x);
	if (i >= 4) return;
	float l = i == 1 ? 4.5 : (i == 2 ? 1.0 : 6.0);
	vec4 D = vec4((i == 3 ? 1.0 : -1.0) * sqrt(1.0 - 0.75 * 0.75), 0.0, 0.75, 0.0);
	vec3 eye = vec3(4.5, 0.5, 1.5), t;
	float ca, sa, b, gap, sigma;
	bool enters = geo_exit_ray(l, eye, vec3(1, 0, 0), D, ca, sa, t, b, gap, sigma);
	float way = enters ? geo_exit_way(l, eye, b, sigma, gap, false).y : 0.0;

	// Down to the floor through a sphere, or up to the sky away from it. The
	// loose culling sphere admits both rays to the exact intersection test.
	lens_n = vec2(1, 0);
	lens_body[0] = vec4(1, 0, -2, 0);
	lens_body[1] = vec4(0, 0, 0, 0.25);
	lens_body[2] = lens_body[3] = vec4(0);
	lens_cull[0] = vec4(1);
	lens_cull[1] = vec4(0);
	lens_cull[2] = vec4(-2);
	lens_cull[3] = vec4(4);
	vec3 d = vec3(0, 0, i % 2 == 0 ? -1 : 1);
	LensSeen bare = lens_trace(vec3(1, 0, 0), d, 1.0, 0.0, false);
	LensSeen body = lens_trace(vec3(1, 0, 0), d, 1.0, 0.0, true);
	outp[i] = vec4(float(enters), way, bare.kind, body.kind);
}
