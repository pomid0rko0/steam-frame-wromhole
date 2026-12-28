shader_type spatial;
// Black over the whole view, as much of it as dark says (Renderer.set_dark).
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform float dark = 0.0;

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = dark;
}
