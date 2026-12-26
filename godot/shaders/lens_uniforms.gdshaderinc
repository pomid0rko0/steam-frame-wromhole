// The uniforms lens.gdshaderinc reads, for Godot's shaders (Renderer sets them whenever the bodies
// move).
uniform vec4 lens_body[4 * LENS_MAX];
uniform vec4 lens_cull[LENS_MAX];
uniform vec2 lens_n;
