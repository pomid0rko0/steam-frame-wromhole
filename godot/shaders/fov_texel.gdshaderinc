// The place in the foveation texture, in texels, of the pixel q from g (foveation.gd's warp, an eye's rows (g, c) and (r0, m, ..)):
// the pixel r from g is at c + q F(r) / r
vec2 fov_texel(vec2 q, vec4 w0, vec4 w1) {
	float r = length(q);
	return w0.zw + (r > w1.x ? (w1.x + asinh(w1.y * (r - w1.x)) / w1.y) / r : 1.0) * q;
}
