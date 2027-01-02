// The spans of an eye's rays, for the bodies in the curved zone (zone_passes.gdshaderinc). After geo.gdshaderinc.
//
// All that an eye's rays meet of a body goes by their angle chi off its outward radial direction, so chi is cut into
// ZONE_BINS spans. They are at most ZONE_WIDE radians wide, but the nearer to the ray that winds round the throat's narrowest
// place for ever (zone_parts) the narrower: next to it the turn grows as the logarithm of the distance off it, so there each span
// has no more than the same share of that distance, ZONE_FINE, down to ZONE_LEAST radians, past which no image is as wide as a
// twentieth of a pixel (ZONE_BINS spans are enough for that of a picture twice as fine as the headset's). The place of chi among them is smooth, and a whole number where the rays part by the piece of the way
// they start on, and at pi.
const float ZONE_WIDE = 0.028;
const float ZONE_FINE = 0.3;
#define ZONE_LEAST (FOV_PIXEL / 20.0)
float zone_fold(float d) {
	float a = abs(d);
	return (d < 0.0 ? -1.0 : 1.0) * (a / ZONE_WIDE + log(1.0 + a / ZONE_LEAST) / ZONE_FINE);
}
float zone_unfold(float f) {
	float a = abs(f), d = min(a * ZONE_WIDE, ZONE_LEAST * (exp(min(ZONE_FINE * a, 20.0)) - 1.0));
	for (int i = 0; i < 5; i++) d = max(d - (zone_fold(d) - a) / (1.0 / ZONE_WIDE + 1.0 / (ZONE_FINE * (ZONE_LEAST + d))), 0.0);
	return f < 0.0 ? -d : d;
}

// The angles of an eye r off the centre: that of the ray that winds for ever, and where the rays that start on one piece of the way part from those that start on
// another: outward from inward, or out of the zone those that miss it from those that enter
// (By how much further out the eye is than those circles, eye.z and past the zone's edge ale: next to them the share of the two radii
// is 1 but for its last digits, and that was a tenth of a pixel off: rays that turn back in the span of those that pass)
vec2 zone_parts(float ale, vec3 eye) {
	vec2 circle = vec2(g_prof2.z, g_prof2.x), out_ = max(vec2(eye.z - (g_prof2.z - g_prof.x), ale - g_prof.w), vec2(0.0));
	return GEO_PI - vec2(geo_atan2(circle.x, sqrt(out_.x * (eye.x + circle.x))), geo_atan2(circle.y, sqrt(out_.y * (eye.x + circle.y))));
}

// Where the places of the rays before that parting begin and how many there are to one of zone_fold's; the same of
// those past it
vec4 zone_places(vec2 parts) {
	float f0 = zone_fold(-parts.x), f1 = zone_fold(parts.y - parts.x), f2 = zone_fold(GEO_PI - parts.x);
	float many = ceil(f1 - f0), k0 = many / (f1 - f0), k1 = ceil(f2 - f1) / (f2 - f1);
	return vec4(-k0 * f0, k0, many - k1 * f1, k1);
}

// chi at a place of span bin
float zone_chi(float place, uint bin, vec2 parts, vec4 k) {
	bool before = float(bin) + 0.5 < k.x + k.y * zone_fold(parts.y - parts.x);
	vec2 at = before ? k.xy : k.zw;
	return clamp(parts.x + zone_unfold((place - at.x) / at.y), before ? 0.0 : parts.y, before ? parts.y : GEO_PI);
}

// The spans next to the ray that winds for ever, the narrowest: the angles where they begin, where they are parted and where they end, and those spans' numbers, << 8 and << 16. Parted they are where rays begin on another piece of
// the way, if that is among them. Each is a share of how far off that ray it is, and so there are some thirty of less than two pixels. What is next to the eye they all show alike, and there a body has one stretch for each side
// of them (ZONE_CORE). Of each span by itself a place was so narrow that its corners, which go past the ring that it is a piece of (zone_face_corner), were a hundred of its widths off: and by what goes across it, three float32
// numbers next to each other, tens of pixels
const int CORE_SPANS = 16;      // to either side
vec4 zone_core(vec2 parts, vec4 k) {
	int at = clamp(int(k.x), 0, ZONE_BINS - 1), from = max(at - CORE_SPANS, 0), to = min(at + CORE_SPANS, ZONE_BINS), edge = clamp(int(k.x + k.y * zone_fold(parts.y - parts.x) + 0.5), from, to);
	return vec4(zone_chi(float(from), uint(from), parts, k), zone_chi(float(edge), uint(max(edge, 1) - 1), parts, k), zone_chi(float(to), uint(to) - 1u, parts, k), float(from | edge << 8 | to << 16));
}
