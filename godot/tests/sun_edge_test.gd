extends SceneTree
## The sun just beside the curved zone is a whole disc, wherever the zone's edge goes through its tiles. Its texels there are drawn by the pass for the zone's bodies and
## suns (foveation.gdshaderinc: NEAR, RINGS, BODIES), among them those whose rays miss the zone: seen straight, as the sky is. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/sun_edge_test.gd
## The eye on A's floor, the throat over it so far off that the edge of its zone and the sun are at one place in the sky, and the eyes look at that or well past it.

const U := preload("res://tests/util.gd")
const SIZE := 720                          # an eye's pixels across
const SUN := Vector3(0.4472, -0.5367, 0.7155)              # A's (look.gdshaderinc)
const RADIUS := 3.0                        # degrees
const PLACES := [[5.0, 8.0], [9.0, 12.0], [12.0, 17.0], [14.0, 20.0]]     # the centre over the floor, how far off it is from the eye, m
const LOOKS := [Vector2(0.0, 0.0), Vector2(30.0, -10.0), Vector2(-30.0, -10.0), Vector2(10.0, -30.0)]    # degrees right and up of the sun
const MARGIN := 1.3                        # degrees: a texel's size away from where the eyes look, and so far a pixel mixes in what is next to it
const WHITE := 250                         # of 255: the sun's every channel, and nothing of the sky's

var main: Main
var hmd


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	_run()


func _run() -> void:
	for i in 8:
		await process_frame
	main.menu.visible = false
	main.hold = true
	main.renderer.show_scene(false)
	main.set_gravity_view(0)
	var sun := SUN.normalized()
	for level: int in [0, Menu.DEFAULT_FOVEATION]:
		main.foveation.set_level(level)
		for place: Array in PLACES:
			main.set_lift(place[0])
			var bad := []
			var looked := 0
			for turn: float in [1.0, -1.0]:
				# from the eye to the centre: up by z of it, and as far from the sun as the zone's edge is from there
				var far: float = place[1]
				var up: float = (place[0] - U.HEAD_0.y) / far
				var level_ := sqrt(1.0 - up * up)
				var c := (sqrt(1.0 - pow(main.space.Rout / far, 2.0)) - up * sun.z) / (level_ * Vector2(sun.x, sun.y).length())
				if absf(c) > 1.0:
					continue
				var way := atan2(sun.y, sun.x) + turn * acos(c)
				var to := Vector3(level_ * cos(way), level_ * sin(way), up)
				for look: Vector2 in LOOKS:
					var got: Array = await _seen(to, far, sun, look)
					looked += got[0]
					if got[1] > 0:
						bad.append("%d of %d pixels, looking %s degrees off it" % [got[1], got[0], look])
			U.check("foveation %d, the centre %.0f m over the floor and %.0f m off: the sun by the zone is whole" % [level, place[0], place[1]], looked > 400 and bad.is_empty(),
					"%d pixels of it; %s" % [looked, "; ".join(bad)])
	U.finish(self, hmd)


## The throat's centre far metres off along to, the head turned to the sun and look degrees past it: how many pixels of both eyes show the sun well clear of its own
## edge and of the zone's, and how many of them do not.
func _seen(to: Vector3, far: float, sun: Vector3, look: Vector2) -> Array:
	var right := sun.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var ahead := sun.rotated(right, deg_to_rad(look.y)).rotated(Vector3(0.0, 0.0, 1.0), -deg_to_rad(look.x))
	right = ahead.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var axes := [right, right.cross(ahead), -ahead]
	var out := -to
	var tangent := axes.map(func(a: Vector3) -> Vector4:
		var along := a.dot(out)
		var across := a - along * out
		return Vector4(along, across.x, across.y, across.z))
	main.place_head(main.space.L + far - main.space.Rout, out, tangent, 0.0)
	for i in 4:
		await process_frame
	var edge := asin(main.space.Rout / far) + deg_to_rad(MARGIN)
	var near := cos(deg_to_rad(RADIUS - MARGIN))
	var n := 0
	var lost := 0
	for v in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
		img.convert(Image.FORMAT_RGB8)
		var px := img.get_data()
		for y in SIZE:
			for x in SIZE:
				var u := lerpf(U.FRUSTUM_0.x, U.FRUSTUM_0.y, (x + 0.5) / SIZE)
				var w := lerpf(U.FRUSTUM_0.w, U.FRUSTUM_0.z, (y + 0.5) / SIZE)
				var d: Vector3 = (u * axes[0] + w * axes[1] - axes[2]).normalized()
				if d.dot(sun) < near or d.angle_to(to) < edge:
					continue
				n += 1
				var i := 3 * (y * SIZE + x)
				lost += int(mini(px[i], mini(px[i + 1], px[i + 2])) < WHITE)
	return [n, lost]
