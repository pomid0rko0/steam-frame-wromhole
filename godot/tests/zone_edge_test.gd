extends SceneTree
## A body out in a flat universe is a mesh for an eye out of the curved zone and the floor's pass draws it for one in it. For an
## eye on the very edge, to float32's last digits, one of the two has to draw it: where each left it to the other the
## eye lost every such body for a frame, and the other eye saw them. Whether the two passes have the same l of the eye to the last digit is
## the GPU's matter as long as each works it out itself (issue #353): this asks of the one it runs on.
##   godot --path . --resolution 160x90 -s res://tests/zone_edge_test.gd

const U := preload("res://tests/util.gd")
const LENGTHS := [0.0, 8.0, 20.19, 80.0]    # the cylinder's (m): the longer, the coarser l's last digit
const STEPS := 24                           # of half that digit, each way
const HELD := 3                             # frames each

var main: Main
var hmd
var frames := 0
var step := -1
var lost := []                              # of each length [[steps the left eye saw no ball at, no cube, not the scene's own], the right's]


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
	if step == LENGTHS.size() * each:
		for k in LENGTHS.size():
			for v in 2:
				U.check("cylinder %.2f m, the %s eye on the edge: sees the ball and the cube" % [LENGTHS[k], ["left", "right"][v]],
						lost[k][v].is_empty(), "not at %s half digits off it" % [lost[k][v]])
		U.finish(self, hmd)
		return true
	if step % each == 0:
		main.set_length(LENGTHS[step / each])
		lost.append([[], []])
	_put(step % each / (2 * STEPS + 1), step % each % (2 * STEPS + 1) - STEPS)
	return false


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
		lost[length][v].append(k % (2 * STEPS + 1) - STEPS)
