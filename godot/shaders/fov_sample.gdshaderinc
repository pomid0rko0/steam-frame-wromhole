// Foveation's texture (foveation.gd) read at a pixel, by the same warp it was made with
// (docs/geometry.md, «Фовеация»): the colour of what the floor's quad shows there, and in the alpha
// the light's way to it in metres (FOV_SKY, 65000, for the sky).
uniform sampler2DArray fov_tex : filter_linear, repeat_disable;
uniform sampler2D fov_warp : filter_nearest, repeat_disable;   // per eye (a row): (g, c), (r0, m, texels across, down), (pixels across, down) (foveation.gd)

// where in the texture, in texels, the pixel q from g is (q in pixels from the picture's corner at clip
// (-1, -1)), w0 and w1 its eye's first two texels of fov_warp: at c + q F(r) / r, r = |q|
vec2 fov_place(vec2 q, vec4 w0, vec4 w1) {
	float r = length(q);
	float k = r > w1.x ? (w1.x + asinh(w1.y * (r - w1.x)) / w1.y) / r : 1.0;
	return w0.zw + k * q;
}
