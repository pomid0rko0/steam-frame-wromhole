// Camera projection shared by ray-traced surfaces.
uniform float view_far = 4000.0;   // m, Main.FAR

// The ray from the eye seen at clip (x, y) by projection P, in the camera's space: to the point
// there that P puts at w = 1, so linear across the picture (a varying between corners is exact).
// Only P's rows x, y and w say it, whatever its depth row (near and far) is.
vec3 geo_view_ray(mat4 P, vec2 clip) {
	return inverse(mat3(P[0].xyw, P[1].xyw, P[2].xyw)) * vec3(clip, 1.0);
}

// Meshes stand at the distance travelled by the light. Beyond half the
// far plane continue in inverse distance to keep even long paths ordered.
float view_depth(mat4 P, vec3 eye_offset, vec3 d, float way) {
	float lc = min(way, 0.5 * view_far);
	vec4 c = P * vec4(eye_offset + lc * d, 1.0);
	return c.z / c.w * (lc / max(way, 1e-6));
}
