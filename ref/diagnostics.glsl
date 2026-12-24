// Only ref/test_gpu.py includes this, before the unmodified geometry sources.
#define REF_GEOMETRY

// Turnip (Mesa's ir3_nir_trig.py) reduces the argument of built-in sin and cos.
// The addition of 1/2 puts small angles on a grid about 4e-7 rad apart.
// The GLSL preprocessor sees identifiers, including calls with whitespace or comments
// before '('. Leave the renderer's own polynomial geo_sincos alone.
float turnip_angle(float x) { return fma(6.28318531, fract(fma(x, 0.159154943, 0.5)), -3.14159265); }
float turnip_sin(float x) { return sin(turnip_angle(x)); }
float turnip_cos(float x) { return cos(turnip_angle(x)); }
#define sin turnip_sin
#define cos turnip_cos

// Adreno's bilinear weights are multiples of 1/256 (geo.py, G_table).
int ref_samples = 0;
vec2 ref_sample(vec2 uv) {
	ref_samples++;
	vec2 sz = vec2(textureSize(g_tab, 0));
	vec2 p = uv * sz - 0.5;
	vec2 i = floor(p);
	vec2 f = floor((p - i) * 256.0 + 0.5) / 256.0;
	ivec2 a = clamp(ivec2(i), ivec2(0), ivec2(sz) - 1), b = clamp(ivec2(i) + 1, ivec2(0), ivec2(sz) - 1);
	return mix(mix(texelFetch(g_tab, a, 0), texelFetch(g_tab, ivec2(b.x, a.y), 0), f.x),
			mix(texelFetch(g_tab, ivec2(a.x, b.y), 0), texelFetch(g_tab, b, 0), f.x), f.y).rg;
}

int ref_rays = 0, ref_injected = 0;
void ref_trial(int i, inout vec2 sweep) {
	ref_rays++;
#ifdef REF_NAN
	// Keep the same deterministic quarter of the rays, including retries.
	uint v = gl_GlobalInvocationID.x * 16u + uint(i);
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	if (((w >> 22u) ^ w) % 4u == 0u) {
		sweep = vec2(uintBitsToFloat(0x7fc00000u));
		ref_injected++;
	}
#endif
}
