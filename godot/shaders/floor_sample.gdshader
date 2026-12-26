shader_type spatial;
// The floor's quad under foveation (foveation.gd): the floor, the sky and what is seen through the
// curved zone were worked out already, into fov_tex, a texel per pixel round where the eye looks
// and coarser away from it (foveation.gdshaderinc); each pixel only takes its colour from there,
// filtered, by the same warp, with the numbers fov_warp holds for its eye. A program of its own,
// not floor.gdshaderinc's with the lens in it: a pixel here holds a few registers, not the lens's
// (tools/adreno_stats.sh), so the GPU keeps more of them going at once. It runs for every pixel of
// both eyes, bodies aside, so under foveation each instruction in it weighs more than one of the
// compute shader's. So what is the same for the whole picture comes from constant places of
// fov_warp (the headset's compiler reads those once a draw), and what differs between the eyes
// comes from the corners: the pixel's place from g, q, is an affine function of its place in the
// picture, and c is a constant. A pixel costs one texture read, its colour. Where the quad stands
// and when it is drawn: floor.gdshaderinc's top (Renderer draws the quad with this while foveation is on).
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2DArray fov_tex : filter_linear, repeat_disable;
uniform sampler2D fov_warp : filter_nearest, repeat_disable;   // per eye (a row): (g, c), (r0, m, texels across, down), (pixels across, down) (foveation.gd)

varying vec2 v_q;               // the pixel's place from g, in pixels
varying flat vec2 v_c;          // this eye's c, in shares of the texture

void vertex() {
	// a quad over the whole view at the far plane (reversed depth: 0), so that any body's depth wins
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
	int v = int(VIEW_INDEX);
	vec4 gc = texelFetch(fov_warp, ivec2(0, v), 0);
	v_c = gc.zw / texelFetch(fov_warp, ivec2(1, 0), 0).zw;
	v_q = (VERTEX.xy * 0.5 + 0.5) * texelFetch(fov_warp, ivec2(2, 0), 0).xy - gc.xy;
}

void fragment() {
	// the pixel r from g: at c + (p - g) F(r) / r in the texture. In the fovea F(r) = r, which the
	// same formula gives at r = r0: with r no less than r0 it needs no branch
	vec4 w = texelFetch(fov_warp, ivec2(1, 0), 0);
	float r2 = max(dot(v_q, v_q), w.x * w.x);
	float ir = inversesqrt(r2);
	float x = w.y * (r2 * ir) - w.y * w.x;
	float k = (w.x + log2(x + sqrt(x * x + 1.0)) * (0.69314718 / w.y)) * ir;
	vec4 t = textureLod(fov_tex, vec3(v_c + v_q * (k * (1.0 / w.zw)), float(VIEW_INDEX)), 0.0);
#ifdef FOV_PROBE
	// tests/multiview_check.gd: the place the texture holds there (phases over 256 pixels,
	// foveation.gdshaderinc's FOV_PROBE) against this pixel's own: blue, and red by the larger
	// error, 0.5 px full
	vec2 e = vec2(atan(t.y, t.x), atan(t.w, t.z)) - 6.2831853 * FRAGCOORD.xy / 256.0;
	e = mod(e + 3.14159265, 6.2831853) - 3.14159265;
	t.rgb = vec3(min(max(abs(e.x), abs(e.y)) * 256.0 / 6.2831853 / 0.5, 1.0), 0.0, 1.0);
#endif
	ALBEDO = t.rgb;
}
