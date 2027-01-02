extends RefCounted
## Trial, not for main: three poses in the middle of a throat 8.14 m long with a cube of 30 cm in the hand, 37 to 39 cm before the eyes (issue #74), and that cube
## at the second one's place turned all the way round through its edges and through its corners. The first of a pose's cubes is the one in the hand.
## Places: l, n; a cube's axes along the space there (U_l, u).

const POSES := [
	{"name": "A", "length": 8.139528, "lift": 1.640, "l": -0.0386368, "n": Vector3(0.8011460, 0.5724202, -0.1746432),
		"axes": [Vector4(-0.9960606, -0.0256092, 0.0101255, -0.0842902), Vector4(-0.0884407, 0.3249601, -0.1723889, 0.9256680), Vector4(-0.0064381, -0.5019066, 0.8015701, 0.3248595)], "gaze": Vector3(-0.0290667, -0.1770632, -0.9837703),
		"balls": [[10.285911, Vector3(0.9716205, -0.1735037, -0.1607801), 0.250, Vector3(0.9200000, 0.2500000, 0.2000000)], 
			[10.285911, Vector3(0.9716205, 0.1735037, -0.1607801), 0.250, Vector3(0.2000000, 0.6000000, 0.9500000)], 
			[18.544190, Vector3(0.9970838, 0.0000000, -0.0763150), 0.350, Vector3(0.9800000, 0.8000000, 0.2000000)], 
			[-15.226678, Vector3(0.9958262, 0.0000000, -0.0912696), 0.400, Vector3(0.3000000, 0.8500000, 0.4000000)], 
			[16.095776, Vector3(-0.8572795, -0.5057918, -0.0961591), 0.250, Vector3(0.9500000, 0.5500000, 0.1500000)], 
			[-11.944072, Vector3(0.0000000, -0.9921316, -0.1252000), 0.350, Vector3(0.9500000, 0.9500000, 0.9700000)]],
		"cubes": [[0.070515, Vector3(0.8515860, 0.4287975, -0.3015528), 0.150, Vector3(0.9300000, 0.9300000, 0.8800000), [Vector4(-0.9519684, -0.1176941, 0.2761619, 0.0603240), Vector4(0.2136432, 0.0000381, 0.5619143, 0.7991301)]], 
			[5.594726, Vector3(0.7587092, -0.5563843, -0.3388169), 0.300, Vector3(0.3500000, 0.8000000, 0.7500000), [Vector4(0.9326516, 0.1699712, 0.0394872, 0.3157713), Vector4(-0.1245298, 0.5739075, 0.8082961, -0.0421892)]], 
			[-10.085085, Vector3(-0.0157324, -0.9862390, -0.1645763), 0.250, Vector3(0.6000000, 0.8500000, 0.3500000), [Vector4(0.0228466, 0.9996145, -0.0153118, -0.0037987), Vector4(0.9861069, -0.0227342, 0.0274370, -0.1622458)]], 
			[-15.298180, Vector3(0.9906127, 0.0951850, -0.0981137), 0.300, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(0.9182394, -0.0457170, 0.3829228, -0.0900925), Vector4(-0.3836798, -0.0845579, 0.9188160, 0.0376437)]], 
			[7.187814, Vector3(0.9349850, -0.2510391, -0.2505645), 0.250, Vector3(0.9500000, 0.4500000, 0.5500000), [Vector4(0.9677771, 0.0675365, 0.0096026, 0.2423926), Vector4(-0.2504824, 0.2344073, -0.0624253, 0.9372379)]], 
			[-5.064026, Vector3(-0.8118167, 0.3930992, -0.4317716), 0.150, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(-0.3866530, 0.3574194, -0.1755311, -0.8318291), Vector4(0.0310943, 0.4415529, 0.8965881, -0.0139238)]]]},
	{"name": "B", "length": 8.139528, "lift": 1.640, "l": -0.0481359, "n": Vector3(0.8031223, 0.5708990, -0.1704959),
		"axes": [Vector4(-0.9933426, -0.0503750, 0.0426726, -0.0944041), Vector4(-0.1082489, 0.2697370, -0.0951206, 0.9520904), Vector4(0.0394067, -0.5288656, 0.8143743, 0.2356751)], "gaze": Vector3(-0.0272161, -0.1423440, -0.9894431),
		"balls": [[10.285911, Vector3(0.9716205, -0.1735037, -0.1607801), 0.250, Vector3(0.9200000, 0.2500000, 0.2000000)], 
			[10.285911, Vector3(0.9716205, 0.1735037, -0.1607801), 0.250, Vector3(0.2000000, 0.6000000, 0.9500000)], 
			[18.544190, Vector3(0.9970838, 0.0000000, -0.0763150), 0.350, Vector3(0.9800000, 0.8000000, 0.2000000)], 
			[-15.226678, Vector3(0.9958262, 0.0000000, -0.0912696), 0.400, Vector3(0.3000000, 0.8500000, 0.4000000)], 
			[16.095776, Vector3(-0.8572795, -0.5057918, -0.0961591), 0.250, Vector3(0.9500000, 0.5500000, 0.1500000)], 
			[-11.944072, Vector3(0.0000000, -0.9921316, -0.1252000), 0.350, Vector3(0.9500000, 0.9500000, 0.9700000)]],
		"cubes": [[-0.030470, Vector3(0.8536347, 0.4682134, -0.2282196), 0.150, Vector3(0.9300000, 0.9300000, 0.8800000), [Vector4(-0.0715072, 0.3396695, -0.8310794, -0.4345325), Vector4(-0.3065088, -0.3825441, 0.2982412, -0.8190022)]], 
			[5.594726, Vector3(0.7587092, -0.5563843, -0.3388169), 0.300, Vector3(0.3500000, 0.8000000, 0.7500000), [Vector4(0.9326516, 0.1699712, 0.0394872, 0.3157713), Vector4(-0.1245298, 0.5739075, 0.8082961, -0.0421892)]], 
			[-10.085085, Vector3(-0.0157324, -0.9862390, -0.1645763), 0.250, Vector3(0.6000000, 0.8500000, 0.3500000), [Vector4(0.0228466, 0.9996145, -0.0153118, -0.0037987), Vector4(0.9861069, -0.0227342, 0.0274370, -0.1622458)]], 
			[-15.298180, Vector3(0.9906127, 0.0951850, -0.0981137), 0.300, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(0.9182394, -0.0457170, 0.3829228, -0.0900925), Vector4(-0.3836798, -0.0845579, 0.9188160, 0.0376437)]], 
			[7.187814, Vector3(0.9349850, -0.2510391, -0.2505645), 0.250, Vector3(0.9500000, 0.4500000, 0.5500000), [Vector4(0.9677771, 0.0675365, 0.0096026, 0.2423926), Vector4(-0.2504824, 0.2344073, -0.0624253, 0.9372379)]], 
			[-5.064026, Vector3(-0.8118167, 0.3930992, -0.4317716), 0.150, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(-0.3866530, 0.3574194, -0.1755311, -0.8318291), Vector4(0.0310943, 0.4415529, 0.8965881, -0.0139238)]]]},
	{"name": "C", "length": 8.139528, "lift": 1.640, "l": 0.2284137, "n": Vector3(0.8131664, 0.5235237, -0.2543292),
		"axes": [Vector4(-0.2861603, 0.4422847, -0.3007646, 0.7950077), Vector4(0.8937167, 0.2510470, -0.3694032, 0.0422746), Vector4(0.3455181, -0.2830550, 0.7064028, 0.5490831)], "gaze": Vector3(-0.0266386, -0.4283741, -0.9032089),
		"balls": [[10.285911, Vector3(0.9716205, -0.1735037, -0.1607801), 0.250, Vector3(0.9200000, 0.2500000, 0.2000000)], 
			[10.285911, Vector3(0.9716205, 0.1735037, -0.1607801), 0.250, Vector3(0.2000000, 0.6000000, 0.9500000)], 
			[18.544190, Vector3(0.9970838, 0.0000000, -0.0763150), 0.350, Vector3(0.9800000, 0.8000000, 0.2000000)], 
			[-15.226678, Vector3(0.9958262, 0.0000000, -0.0912696), 0.400, Vector3(0.3000000, 0.8500000, 0.4000000)], 
			[16.095776, Vector3(-0.8572795, -0.5057918, -0.0961591), 0.250, Vector3(0.9500000, 0.5500000, 0.1500000)], 
			[-11.944072, Vector3(0.0000000, -0.9921316, -0.1252000), 0.350, Vector3(0.9500000, 0.9500000, 0.9700000)]],
		"cubes": [[0.436435, Vector3(0.8640019, 0.4334618, -0.2561477), 0.150, Vector3(0.9300000, 0.9300000, 0.8800000), [Vector4(-0.4935462, -0.0153464, -0.4195222, -0.7616941), Vector4(-0.8596207, -0.0678499, 0.3509694, 0.3650604)]], 
			[5.594726, Vector3(0.7587092, -0.5563843, -0.3388169), 0.300, Vector3(0.3500000, 0.8000000, 0.7500000), [Vector4(0.9326516, 0.1699712, 0.0394872, 0.3157713), Vector4(-0.1245298, 0.5739075, 0.8082961, -0.0421892)]], 
			[-10.085085, Vector3(-0.0157324, -0.9862390, -0.1645763), 0.250, Vector3(0.6000000, 0.8500000, 0.3500000), [Vector4(0.0228466, 0.9996145, -0.0153118, -0.0037987), Vector4(0.9861069, -0.0227342, 0.0274370, -0.1622458)]], 
			[-15.298180, Vector3(0.9906127, 0.0951850, -0.0981137), 0.300, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(0.9182394, -0.0457170, 0.3829228, -0.0900925), Vector4(-0.3836798, -0.0845579, 0.9188160, 0.0376437)]], 
			[7.187814, Vector3(0.9349850, -0.2510391, -0.2505645), 0.250, Vector3(0.9500000, 0.4500000, 0.5500000), [Vector4(0.9677771, 0.0675365, 0.0096026, 0.2423926), Vector4(-0.2504824, 0.2344073, -0.0624253, 0.9372379)]], 
			[-5.064026, Vector3(-0.8118167, 0.3930992, -0.4317716), 0.150, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(-0.3866530, 0.3574194, -0.1755311, -0.8318291), Vector4(0.0310943, 0.4415529, 0.8965881, -0.0139238)]]]},
	{"name": "D", "length": 8.139528, "lift": 1.640, "l": -0.1800000, "n": Vector3(0.8031223, 0.5708990, -0.1704959),
		"axes": [Vector4(-0.9933426, -0.0503750, 0.0426726, -0.0944041), Vector4(-0.1082489, 0.2697370, -0.0951206, 0.9520904), Vector4(0.0394067, -0.5288656, 0.8143743, 0.2356751)], "gaze": Vector3(-0.0272161, -0.1423440, -0.9894431),
		"balls": [[10.285911, Vector3(0.9716205, -0.1735037, -0.1607801), 0.250, Vector3(0.9200000, 0.2500000, 0.2000000)], 
			[10.285911, Vector3(0.9716205, 0.1735037, -0.1607801), 0.250, Vector3(0.2000000, 0.6000000, 0.9500000)], 
			[18.544190, Vector3(0.9970838, 0.0000000, -0.0763150), 0.350, Vector3(0.9800000, 0.8000000, 0.2000000)], 
			[-15.226678, Vector3(0.9958262, 0.0000000, -0.0912696), 0.400, Vector3(0.3000000, 0.8500000, 0.4000000)], 
			[16.095776, Vector3(-0.8572795, -0.5057918, -0.0961591), 0.250, Vector3(0.9500000, 0.5500000, 0.1500000)], 
			[-11.944072, Vector3(0.0000000, -0.9921316, -0.1252000), 0.350, Vector3(0.9500000, 0.9500000, 0.9700000)]],
		"cubes": [[-0.030470, Vector3(0.8536347, 0.4682134, -0.2282196), 0.150, Vector3(0.9300000, 0.9300000, 0.8800000), [Vector4(-0.0715072, 0.3396695, -0.8310794, -0.4345325), Vector4(-0.3065088, -0.3825441, 0.2982412, -0.8190022)]], 
			[5.594726, Vector3(0.7587092, -0.5563843, -0.3388169), 0.300, Vector3(0.3500000, 0.8000000, 0.7500000), [Vector4(0.9326516, 0.1699712, 0.0394872, 0.3157713), Vector4(-0.1245298, 0.5739075, 0.8082961, -0.0421892)]], 
			[-10.085085, Vector3(-0.0157324, -0.9862390, -0.1645763), 0.250, Vector3(0.6000000, 0.8500000, 0.3500000), [Vector4(0.0228466, 0.9996145, -0.0153118, -0.0037987), Vector4(0.9861069, -0.0227342, 0.0274370, -0.1622458)]], 
			[-15.298180, Vector3(0.9906127, 0.0951850, -0.0981137), 0.300, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(0.9182394, -0.0457170, 0.3829228, -0.0900925), Vector4(-0.3836798, -0.0845579, 0.9188160, 0.0376437)]], 
			[7.187814, Vector3(0.9349850, -0.2510391, -0.2505645), 0.250, Vector3(0.9500000, 0.4500000, 0.5500000), [Vector4(0.9677771, 0.0675365, 0.0096026, 0.2423926), Vector4(-0.2504824, 0.2344073, -0.0624253, 0.9372379)]], 
			[-5.064026, Vector3(-0.8118167, 0.3930992, -0.4317716), 0.150, Vector3(0.9500000, 0.7000000, 0.3000000), [Vector4(-0.3866530, 0.3574194, -0.1755311, -0.8318291), Vector4(0.0310943, 0.4415529, 0.8965881, -0.0139238)]]]},
]


## What the renderer draws at a pose, as Bench.extras has it: {"balls": [[C, (colour, radius)]], "cubes": [[C, e1, e2, (colour, half)]]}. turn: how the cube in the hand is turned: "" as it was,
## away: its centre so many metres from the head, where it was seen from there (0: where it was).
## "ball15", "ball25" a ball of that radius, cm, in its place; "two" another beside it, as in the other hand; "crowd" fourteen bodies behind it; "behind" those alone; "lines" as "edges", with the field lines (Bench)
## "none" it is not there; "edges" from a face toward the head through an edge (45) to the next face; "corners" from an edge toward it through a corner (35.26) to a face (90): degrees.
static func bodies(sp: WormholeSpace, p: Dictionary, turn := "", degrees := 0.0, away := 0.0) -> Dictionary:
	var out := {"balls": [], "cubes": []}
	for b: Array in p.balls:
		out.balls.append([sp.embed(b[0], (b[1] as Vector3).normalized()), Vector4(b[3].x, b[3].y, b[3].z, b[2])])
	for k: int in p.cubes.size():
		if k == 0 and turn in ["none", "behind"]:
			continue
		var c: Array = p.cubes[k]
		var n: Vector3 = (c[1] as Vector3).normalized()
		var cl: float = c[0]
		var U1: Vector4 = c[4][0]
		var U2: Vector4 = c[4][1]
		if k == 0 and away > 0.0:
			# (on the cylinder a straight way is one of the cylinder unrolled. The axes: any, for a turn is given with it)
			var hn := (p.n as Vector3).normalized()
			var to_n := (n - n.dot(hn) * hn).normalized() * sp.rho0 * hn.angle_to(n)
			var g := sp.geodesic(p.l, hn, Vector4(cl - float(p.l), to_n.x, to_n.y, to_n.z).normalized(), away, [p.axes[0], p.axes[1]])
			cl = g[0]
			n = g[1]
			U1 = g[2][0]
			U2 = g[2][1]
		var C := sp.embed(cl, n)
		if k == 0 and turn.begins_with("ball"):
			out.balls.append([C, Vector4(c[3].x, c[3].y, c[3].z, 0.01 * float(turn.trim_prefix("ball")))])
			continue
		var e1 := sp.embed_vector(cl, n, U1).normalized()
		var e2 := sp.embed_vector(cl, n, U2)
		e2 = (e2 - e2.dot(e1) * e1).normalized()
		if k == 0 and turn != "":
			# the third across both and the space's normal: n along the cylinder, where that cube is
			var normal := Vector4(n.x, n.y, n.z, 0.0)
			var e3 := _across(e1, e2, normal)
			var to := sp.embed(p.l, (p.n as Vector3).normalized()) - C
			var u := Vector3(to.dot(e1), to.dot(e2), to.dot(e3)).normalized()
			var up4: Vector4 = sp.embed_vector(p.l, (p.n as Vector3).normalized(), p.axes[1])
			var v := Vector3(up4.dot(e1), up4.dot(e2), up4.dot(e3))
			v = (v - v.dot(u) * u).normalized()
			var w := u.cross(v)
			var a := deg_to_rad(degrees)
			var m := Basis(u, v, w)
			if turn != "corners":
				m = Basis(v, a) * m
			else:
				m = Basis(w, -a) * Basis(v, PI / 4.0) * m
			var to4 := func(q: Vector3) -> Vector4: return (q.x * e1 + q.y * e2 + q.z * e3).normalized()
			var t1: Vector4 = to4.call(m.x)
			var t2: Vector4 = to4.call(m.y)
			e1 = t1
			e2 = (t2 - t2.dot(t1) * t1).normalized()
		out.cubes.append([C, e1, e2, Vector4(c[3].x, c[3].y, c[3].z, c[2])])
		if k == 0 and turn == "two":
			var at := _toward(sp, p, c, 75.0, 0.0, away)
			out.cubes.append([at[0], at[1], at[2], Vector4(0.2, 0.5, 0.8, c[2])])
	if turn in ["crowd", "behind"]:
		# (the others leave: there is room for sixteen)
		out.balls.clear()
		out.cubes = out.cubes.slice(0, 1) if turn == "crowd" else []
		for i in 14:
			var at := _toward(sp, p, p.cubes[0], -42.0 + 14.0 * (i % 7), -12.0 + 24.0 * (i / 7), 1.0)
			if i % 2:
				out.cubes.append([at[0], at[1], at[2], Vector4(0.3, 0.6, 0.3, 0.1)])
			else:
				out.balls.append([at[0], Vector4(0.7, 0.4, 0.2, 0.12)])
	return out


## A place so far from the head, turned so many degrees to the right of the way to that cube and up; and two axes across there.
static func _toward(sp: WormholeSpace, p: Dictionary, c: Array, right: float, up: float, away: float) -> Array:
	var hn := (p.n as Vector3).normalized()
	var n := (c[1] as Vector3).normalized()
	var to_n := (n - n.dot(hn) * hn).normalized() * sp.rho0 * hn.angle_to(n)
	var d := Vector4(float(c[0]) - float(p.l), to_n.x, to_n.y, to_n.z).normalized()
	var v := Vector3(d.dot(p.axes[0]), d.dot(p.axes[1]), d.dot(p.axes[2])).normalized()
	v = Basis(Vector3.UP, -deg_to_rad(right)) * Basis(v.cross(Vector3.UP).normalized(), deg_to_rad(up)) * v
	var g := sp.geodesic(p.l, hn, (v.x * p.axes[0] + v.y * p.axes[1] + v.z * p.axes[2]).normalized(), away, [p.axes[0], p.axes[1]])
	var e1 := sp.embed_vector(g[0], g[1], g[2][0]).normalized()
	var e2 := sp.embed_vector(g[0], g[1], g[2][1])
	return [sp.embed(g[0], g[1]), e1, (e2 - e2.dot(e1) * e1).normalized()]


static func _across(a: Vector4, b: Vector4, c: Vector4) -> Vector4:
	var three := func(i: int, j: int, k: int) -> float:
		return a[i] * (b[j] * c[k] - b[k] * c[j]) - a[j] * (b[i] * c[k] - b[k] * c[i]) + a[k] * (b[i] * c[j] - b[j] * c[i])
	return Vector4(three.call(1, 2, 3), -three.call(0, 2, 3), three.call(0, 1, 3), -three.call(0, 1, 2)).normalized()
