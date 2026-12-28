// Camera projection shared by ray-traced surfaces.
uniform float view_far = 4000.0;   // m, Main.FAR

// Multiply (clip.x, clip.y, 1) by this matrix for the ray from the eye in camera space.
// It points to where P gives w = 1. Only P's rows x, y and w matter, whatever the depth row.
mat3 geo_view_rays(mat4 P) {
	return inverse(mat3(P[0].xyw, P[1].xyw, P[2].xyw));
}

// Meshes stand at the distance travelled by the light. Beyond half the
// far plane continue in inverse distance to keep even long paths ordered.
float view_depth(mat4 P, vec3 eye_offset, vec3 d, float way) {
	float lc = min(way, 0.5 * view_far);
	vec4 c = P * vec4(eye_offset + lc * d, 1.0);
	return c.z / c.w * (lc / max(way, 1e-6));
}
