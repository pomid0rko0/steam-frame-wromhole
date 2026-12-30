shader_type spatial;
// A hand's pointing beam (Renderer.set_beam; docs/geometry.md, «Силовые линии и луч прицела»): a line
// through up to BEAM_POINTS points of R^4 (beam_p, beam_n of them), unlit, in beam_col, below the
// floor hidden. It is drawn as a flat ribbon that faces the eye, beam_r[i] to either side at point i.
// A tube would not do: seen through the throat its far side can stand round the axis through the eye
// and the centre, where every point is a ring, and the tube fills the whole throat.
// Only the first image of each point (geo_see), the one that goes on from the hand: the others are
// more lines across the picture that lead from nowhere to nowhere. Hands._beam ends the beam where
// this image stops going one way.
// Its ends are round, so in each eye it is seen as a capsule of that radius would be.
// The mesh (Renderer._beam_mesh): two vertices a point, VERTEX.x the point, VERTEX.y the side, and two more
// past either end, VERTEX.z -1 or 1.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#define BEAM
#include "res://shaders/behind.gdshaderinc"

const int BEAM_POINTS = 80;      // Renderer.BEAM_POINTS
uniform vec4 beam_p[BEAM_POINTS];
uniform float beam_r[BEAM_POINTS];
uniform int beam_n = 0;
uniform vec3 beam_col : source_color = vec3(1.0);

varying float v_h;              // m above the floor
varying float v_way;            // the light's way to the eye
varying vec2 v_end;             // past an end and across, in half widths

void vertex() {
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(int(VIEW_INDEX), el, en, ex, ey, ez);
	int last = max(beam_n - 1, 0);
	int i = clamp(int(VERTEX.x + 0.5), 0, last);
	// where the eye sees the point before, the one after and this one: their directions along the
	// camera's axes, and the light's way (one search in the code, run three times)
	vec3 d, before, after;
	float len;
	for (int k = 0; k < 3; k++) {
		vec3 pn;
		vec4 arrive;
		float fell;
		float pl = geo_l_of(beam_p[k == 0 ? max(i - 1, 0) : (k == 1 ? min(i + 1, last) : i)], pn);
		vec4 D = geo_see(el, en, pl, pn, len, arrive, fell);
		d = vec3(dot(D, ex), dot(D, ey), dot(D, ez));
		if (k == 0) before = d;
		if (k == 1) after = d;
	}
	// the ribbon's width across the line of sight and the line's own way in the picture
	vec3 across = cross(d, after - before);
	across *= inversesqrt(max(dot(across, across), GEO_TINY20));
	v_end = VERTEX.zy;
	POSITION = PROJECTION_MATRIX * vec4(EYE_OFFSET + len * d + beam_r[i] * (VERTEX.y * across + VERTEX.z * cross(across, d)), 1.0);
	v_h = beam_p[i].z + g_lift;
	v_way = len;
	BEHIND_VERTEX
}

void fragment() {
	if (v_h < 0.0 || dot(v_end, v_end) > 1.0 && v_end.x != 0.0 || BEHIND(v_way)) discard;
	ALBEDO = beam_col;
}
