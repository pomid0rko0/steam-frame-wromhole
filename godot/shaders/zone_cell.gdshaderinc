// A cell of the picture of a body in the curved zone (zone_passes.gdshaderinc, ZONE_CELLS): its corners, and where the way of a pixel's ray enters the body.
// For zone_bodies.gdshader; ref/test_bodies.py takes it too.

// The ray through corner j of cell m of the stretch with the last two rows of ways_img of, reach: along the eye's direction, to the body's side of it, and the third way,
// of any length. A cell is a piece of a ring, but its edges round are straight: so the outer one goes past the ring, and touches it half way
vec3 zone_corner(int j, float m, vec4 of, vec4 reach) {
	bool upper = j > 1;
	float chi = of.x + of.y * (upper ? reach.y : reach.x), other = of.z > 31.5 ? -1.0 : 1.0;
	vec2 sc = geo_sincos(chi), at = geo_sincos(reach.z * (2.0 * (m + float(j & 1)) / of.w - 1.0));
	if (upper == (sc.y > 0.0)) sc.x /= geo_cos(reach.z / of.w);
	return vec3(sc.y, sc.x * vec2(other * at.y, at.x));
}

// The way next to the body goes from its centre, by its own axes, through a0 + t (a1 + t (a2 + t a3)), and is then m.x + t m.w metres on; its
// piece of the way starts m.y metres on and ends m.z. size: a ball's radius, a cube's half side below nought. True if the ray meets
// // piece of the way starts m.y metres on and ends m.z. size: a ball's radius, a cube's half side below nought; within: the eye is in it. True if the ray meets
// the body there: at p, going along d, way metres on; or if it is in the body from the eye on, where it leaves it.
// The way bends little over a body. So a straight line does at first, touching it at t = 0, and then one that touches it where the first
// enters: that is off by the bend times the square of how far the first is off, less than a hundredth of a pixel.
bool zone_meets(float size, bool within, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, out vec4 p, out vec4 d, out float way) {
	float t = 0.0, half_ = abs(size), in_, out_;
	for (int i = 0; i < 3; i++) {
		p = a0 + t * (a1 + t * (a2 + t * a3));
		d = a1 + t * (2.0 * a2 + 3.0 * t * a3);
		if (size < 0.0) {
			// a cube is between two planes across each of its axes, and so along the normal of the space
			vec4 g = 1.0 / (d + 1.7e-7), c = -p * g, w = half_ * abs(g), far = c + w;
			c -= w;
			in_ = max(max(c.x, c.y), max(c.z, c.w));
			out_ = min(min(far.x, far.y), min(far.z, far.w));
		} else {
			float g = 1.0 / dot(d, d), b = -dot(p, d) * g, q = b * b - (dot(p, p) - half_ * half_) * g, r = sqrt(max(q, 0.0));
			in_ = b - r;
			out_ = q < 0.0 ? in_ - 1.0 : b + r;
		}
		if (i == 0) {
			t = clamp(in_, -1.2, 1.2);
			continue;
		}
		if (in_ > out_) return false;
		if (i == 2) in_ = out_;
		else if (within && t + in_ < 1.0 && (m.x + (t + in_) * m.w < 0.0 || t + in_ < -1.0)) {
			t = clamp(t + out_, -1.2, 1.2);
			continue;
		}
		break;
	}
	p += in_ * d;
	t += in_;
	way = m.x + t * m.w;
	// (the next piece goes on from there: a hair past the end the two are one line)
	float past = min(5e-3, 0.02 * g_prof.y) + 1e-4;
	return way >= max(m.y - past, 0.0) && way <= m.z + past && abs(t) < 1.1;
}

// The same of a way that comes by again every turn round the cylinder, by winds metres along it (w: that direction by the body's axes): the first turn that
// meets the body. 0: it does not wind
bool zone_cell(float size, bool within, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, float winds, vec4 w, out vec4 p, out vec4 d, out float way) {
	float each = abs(winds), n = 0.0, more = 1.0, at = 0.0, reach = 1.8 * abs(size), len = 0.0;
	if (each > 0.0) {
		at = dot(a0, w) * sign(winds);
		len = sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds);
		n = max(ceil((-reach - at) / each), ceil((m.y - m.x - m.w) / len));
		// (next to the ray that winds for ever it hardly moves along: the turns that meet the body are many, and a third of its reach apart is enough)
		more = max(floor(0.3 * reach / each), 1.0);
	}
	for (int i = 0; i < 8; i++) {
		if (zone_meets(size, within, a0 + n * winds * w, a1, a2, a3, m + vec4(n * len, 0.0, 0.0, 0.0), p, d, way)) return true;
		n += more;
		if (each == 0.0 || at + n * each > reach) return false;
	}
	return false;
}

// The same for a pixel's ray. t: its direction off the eye's, by the body's axes, and along: along that (in all of any length). span: the cosine and the sine of the
// span's middle, one over half its width, and how far the body's centre is off the eye's direction. The stretch's records (zone_passes.gdshaderinc) q0, q1, q2 and in half
// floats h0 to h7, and spin. The body: size, by its axes the eye's direction en, the centre's part off that, side, and w
bool zone_pixel(vec4 t, float along, vec4 span, vec4 spin, vec4 q0, vec4 q1, vec4 q2, vec4 h0, vec4 h1, vec4 h2, vec4 h3, vec4 h4, vec4 h5, vec4 h6, vec4 h7,
		float size, bool within, vec4 en, vec4 side, vec4 w, out vec4 p, out vec4 d, out float way) {
	float off2 = dot(t, t), off = sqrt(off2), sn = (off * span.x - along * span.y) * inversesqrt(off2 + along * along), x = sn * (1.0 + 0.166666667 * sn * sn) * span.z;
	// (the edge goes past the ring)
	if (abs(x) > 1.0002) return false;
	if (spin.w > 0.0) {
		// how far its ray has turned past the stretch's part of the turn, less whole turns
		float turned = spin.x + x * (spin.y + x * spin.z);
		x = (turned - 6.28318530717959 * floor(turned / 6.28318530717959 + 0.5)) * spin.w;
		if (abs(x) > 1.0) return false;
	}
	t *= 1.0 / max(off, 1e-20);
	vec4 at = q0 + x * (q1 + x * q2), b1 = h0 + x * (h1 + x * h2), b2 = h3 + x * h4;
	float from = at.w + h6.x + x * (h6.y + x * h6.z), to = at.w + h7.x + x * (h7.y + x * h7.z);
	vec4 a0 = at.x * en + at.y * t + (span.w * t - side) + at.z * w;
	return zone_cell(size, within, a0, b1.x * en + b1.y * t + b1.z * w, b2.x * en + b2.y * t + b2.z * w, h5.x * en + h5.y * t + h5.z * w, vec4(at.w, from, to, b1.w), mix(h6.w, h7.w, 0.5 * x + 0.5), w, p, d, way);
}
