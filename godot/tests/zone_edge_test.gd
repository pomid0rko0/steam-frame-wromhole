extends SceneTree
## A body out in a flat universe is a mesh for an eye out of the curved zone and the floor's pass draws it for one in it. For an
## eye on the very edge, to float32's last digits, one of the two has to draw it: where each left it to the other the
## eye lost every such body for a frame, and the other eye saw them. Then the same with the mesh's l of the eye SHORT of the
## pass's: on this GPU the two agree, on another they may not.
##   godot --path . --resolution 160x90 -s res://tests/zone_edge_test.gd

const U := preload("res://tests/util.gd")
# the cylinder's length (m): the longer, the coarser l's last digit; whether the mesh's l is SHORT
const CASES := [[0.0, false], [8.0, false], [20.19, false], [80.0, false], [8.0, true], [80.0, true]]
const STEPS := 24                           # of half that digit, each way
const HELD := 3                             # frames each
const SHORT := "* (1.0 - 2.4e-7)"           # two of float32's last digits
const EYE_OUT := "if (abs(el) >= g_prof.w - EDGE"   # body.gdshaderinc's, DIRECT

var main: Main
var hmd
var frames := 0
var step := -1
var lost := {}                              # case -> [[steps the left eye saw no ball at, no cube, not the scene's own], the right's]


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(128, 128))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames < 8:
		return false
	main.menu.visible = false
	main.hold = true
	if (frames - 8) % HELD != 0:
		return false
	var each := 4 * STEPS + 2       # both eyes
	if step >= 0:
		_judge(step / each, step % each)
	step += 1
	if step == CASES.size() * each:
		for c: Array in CASES:
			for v in 2:
				U.check("cylinder %.2f m, the %s eye on the edge%s: sees the ball and the cube" % [c[0], ["left", "right"][v], ", nearer for the mesh" if c[1] else ""],
						lost[c][v].is_empty(), "not at %s half digits off it" % [lost[c][v]])
		U.finish(self, hmd)
		return true
	if step % each == 0:
		var c: Array = CASES[step / each]
		main.set_length(c[0])
		lost[c] = [[], []]
		if c[1] and not main.renderer.ball_mat.shader.code.contains(SHORT):
			for m: ShaderMaterial in [main.renderer.ball_mat, main.renderer.cube_mat]:
				_shorten(m)
	_put(step % each / (2 * STEPS + 1), step % each % (2 * STEPS + 1) - STEPS)
	return false


## The mesh's program, the eye's l SHORT where it tells which side of the edge the eye is on.
func _shorten(m: ShaderMaterial) -> void:
	const INCLUDE := '#include "res://shaders/body.gdshaderinc"'
	var body: String = (load("res://shaders/body.gdshaderinc") as ShaderInclude).code
	U.check("the mesh tells the side of the edge once", body.count(EYE_OUT) == 1 and m.shader.code.count(INCLUDE) == 1)
	var sh := Shader.new()
	sh.code = m.shader.code.replace(INCLUDE, body.replace(EYE_OUT, EYE_OUT.replace("abs(el)", "abs(el) " + SHORT)))
	m.shader = sh


## Eye v off the edge by so many halves of l's last digit there, looking out, a ball and a cube before it. Off the throat's axis,
## each time elsewhere: how the eye's distance from the centre is rounded hangs on the direction.
func _put(v: int, halves: int) -> void:
	var sp := main.space
	main.place_head(sp.L, Vector3.RIGHT, Main.ON_AXIS, 180.0)
	main.held_head = []             # else main puts the head back there
	main.viewer.move(Vector4(0.0, 0.0, 0.9 * sin(halves), 0.9 * cos(1.7 * halves)))
	BenchPixels.to_edge(main, v, 1.0, halves)
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var at: Array = [-0.3, 0.3].map(func(aside: float) -> Array: return BenchPixels._from_head(sp, hp, hp[2], head.basis * Vector3(aside, 0.0, -1.4)))
	var n: Vector3 = at[1][1]
	var a := BenchPixels._across(n)
	var cube := BenchPixels._cube_turned(sp, at[1][0], n, a, n.cross(a), Basis(), Color.BLUE, 0.15)
	main.renderer.set_objects([sp.embed(at[0][0], at[0][1])], [Vector4(1.0, 0.0, 0.0, 0.2)], [cube[0]], [cube[1], cube[2]], [cube[3]])


func _judge(length: int, k: int) -> void:
	var v := k / (2 * STEPS + 1)
	var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
	img.convert(Image.FORMAT_RGB8)
	var px := img.get_data()
	var red := 0
	var blue := 0
	for i in range(0, px.size(), 3):
		red += int(px[i] > 40 and px[i + 1] + px[i + 2] < 10)
		blue += int(px[i + 2] > 40 and px[i] + px[i + 1] < 10)
	if mini(red, blue) < 60:
		lost[CASES[length]][v].append(k % (2 * STEPS + 1) - STEPS)
