extends RefCounted
## A field line traced step by step along the force (Runge-Kutta, third order), to check the lines the shader has in
## closed form (shaders/field_lines.gdshaderinc, FieldLines) against: they share only the potential.

const DS := 0.2                 # m: a step, on the video's throat


## In the orthonormal frame of the meridian (dl, r da), the negative
## gradient of the potential f(l) cos a. On the vertical axis a = 0
## exactly, including where both components vanish at the middle.
static func _force(sp: WormholeSpace, p: Vector2) -> Vector2:
	var f := sp.gravity_f(p.x)
	return Vector2(-f[1] * cos(p.y), f[0] * sin(p.y) / sp.r(p.x))


## The force's direction by the potential's rate: deep in a narrow throat the force itself is too weak
## for a number.
static func _field_dir(sp: WormholeSpace, p: Vector2) -> Vector2:
	var t := Vector2(-sp.gravity_rate(p.x)[1] * cos(p.y), sin(p.y)).normalized()
	return Vector2(t.x, t.y / sp.r(p.x))


## Along the field by arc length. r cos a is non-increasing: its derivative
## has the sign of -(r' f' cos² a + f/r sin² a). Stop at the floor or at
## a zero of the field. The latter are at l = sin a = 0: a step no longer
## than the distance to them in the cylinder metric, with all its stages
## inside it (third-order Runge-Kutta), reaches one without stepping past it. Nor longer than a share of the way round the throat, nor than the way
## to a fillet and, on it, a quarter of its radius. The line down the axis is straight.
## The line that starts y metres off the axis: its points [l, a, the force in g], a from the vertical.
static func line(sp: WormholeSpace, side: float, y: float) -> Array:
	var unit := FieldLines.unit(sp)
	var top := sp.Rout + FieldLines.TOP * unit
	if top + sp.lift <= 0.0:
		return []
	var p := Vector2(side * (Vector2(y, top).length() - sp.Rout + sp.L), atan2(y, top))
	var pts := [[p.x, p.y, _force(sp, p).length()]]
	while true:
		var ds := minf(DS * unit, Vector2(p.x, sp.rho0 * sin(p.y)).length())
		if y != 0.0:
			ds = minf(ds, 0.06 * sp.r(p.x))
			ds = minf(ds, maxf(maxf(absf(p.x) - sp.L, sp.Lc - absf(p.x)), 0.0) + 0.25 * sp.fillet)
		if ds == 0.0:
			break
		var k1 := _field_dir(sp, p)
		var k2 := _field_dir(sp, p + 0.5 * ds * k1)
		var k3 := _field_dir(sp, p + 0.75 * ds * k2)
		var q := p + ds * ((2.0 * k1 + 3.0 * k2 + 4.0 * k3) / 9.0)
		var hit := sp.r(q.x) * cos(q.y) + sp.lift <= 0.0
		if hit:
			var a := 0.0
			var z := 1.0
			for _it in 16:
				var m := 0.5 * (a + z)
				var v := p.lerp(q, m)
				if sp.r(v.x) * cos(v.y) + sp.lift > 0.0:
					a = m
				else:
					z = m
			q = p.lerp(q, a)
		pts.append([q.x, q.y, _force(sp, q).length()])
		if hit:
			break
		p = q
	return pts


## A line through pts ([l, beta, g]) LINE_WIDTH to each side, with an arrow every ARROW_GAP along
## it, in the colour of g where each point is, and its dark outline ARROW_RIM wide all round: the
## outline's outer edge, each vertex with how far it is inside the coloured part (a strip's way in
## from its two edges, LINE_WIDTH - x and LINE_WIDTH + x at x across it, and 1; an arrow's place in
## its coloured triangle's barycentric coordinates) and inside the line's (the same way in, for an
## arrow too, which is coloured over its line), so the outline is the pixels where none of them is
## all positive (body.gdshaderinc, ARROWS), not a mesh of its own. An arrow a hair nearer the eye
