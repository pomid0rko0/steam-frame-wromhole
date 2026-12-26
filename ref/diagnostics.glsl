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
