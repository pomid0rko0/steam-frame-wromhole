// Where the way of a pixel's ray enters a body in the curved zone, by a cell of the body's picture (zone_passes.gdshaderinc,
// ZONE_CELLS). For zone_bodies.gdshader; ref/test_bodies.py takes it too.

// The way next to the body goes from its centre, by its own axes, through a0 + t (a1 + t (a2 + t a3)), and is then m.x + t m.w metres on; its
// piece of the way starts m.y metres on and ends m.z. size: a ball's radius, a cube's half side below nought. True if the ray meets
// the body there: at p, going along d, way metres on. Of a body the eye is in, where it leaves it.
// The way bends little over a body. So a straight line does at first, touching it at t = 0, and then one that touches it where the first
// enters: that is off by the bend times the square of how far the first is off, less than a hundredth of a pixel.
bool zone_meets(float size, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, out vec4 p, out vec4 d, out float way) {
	float t, in_, out_, half_ = abs(size);
	if (size < 0.0) {
		// a cube is between two planes across each of its axes, and so along the normal of the space
		vec4 g = 1.0 / (a1 + 1.7e-7), c = -a0 * g - half_ * abs(g);
		t = clamp(max(max(c.x, c.y), max(c.z, c.w)), -1.2, 1.2);
		p = a0 + t * (a1 + t * (a2 + t * a3));
		d = a1 + t * (2.0 * a2 + 3.0 * t * a3);
		g = 1.0 / (d + 1.7e-7);
		c = -p * g;
		vec4 w = half_ * abs(g), far = c + w;
		c -= w;
		in_ = max(max(c.x, c.y), max(c.z, c.w));
		out_ = min(min(far.x, far.y), min(far.z, far.w));
		if (in_ > out_) return false;
	} else {
		float g = 1.0 / dot(a1, a1), b = -dot(a0, a1) * g;
		t = clamp(b - sqrt(max(b * b - (dot(a0, a0) - half_ * half_) * g, 0.0)), -1.2, 1.2);
		p = a0 + t * (a1 + t * (a2 + t * a3));
		d = a1 + t * (2.0 * a2 + 3.0 * t * a3);
		g = 1.0 / dot(d, d);
		b = -dot(p, d) * g;
		float q = b * b - (dot(p, p) - half_ * half_) * g;
		if (q < 0.0) return false;
		q = sqrt(q);
		in_ = b - q;
		out_ = b + q;
	}
	if (m.x + (t + in_) * m.w < 0.0) in_ = out_;
	p += in_ * d;
	t += in_;
	way = m.x + t * m.w;
	// (the next piece goes on from there: a hair past the end the two are one line)
	float past = min(5e-3, 0.02 * g_prof.y) + 1e-4;
	return way >= max(m.y - past, 0.0) && way <= m.z + past && abs(t) < 1.1;
}

// The same of a way that comes by again every turn round the cylinder, by winds metres along it (w: that direction by the body's axes): the first turn that
// meets the body. 0: it does not wind
bool zone_cell(float size, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, float winds, vec4 w, out vec4 p, out vec4 d, out float way) {
	float each = abs(winds), n = 0.0, more = 1.0, at = 0.0, reach = 1.8 * abs(size), len = 0.0;
	if (each > 0.0) {
		at = dot(a0, w) * sign(winds);
		len = sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds);
		n = max(ceil((-reach - at) / each), ceil((m.y - m.x - m.w) / len));
		// (next to the ray that winds for ever it hardly moves along: the turns that meet the body are many, and a third of its reach apart is enough)
		more = max(floor(0.3 * reach / each), 1.0);
	}
	for (int i = 0; i < 8; i++) {
		if (zone_meets(size, a0 + n * winds * w, a1, a2, a3, m + vec4(n * len, 0.0, 0.0, 0.0), p, d, way)) return true;
		n += more;
		if (each == 0.0 || at + n * each > reach) return false;
	}
	return false;
}
