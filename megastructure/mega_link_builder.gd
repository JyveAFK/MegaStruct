@tool
class_name MegaLinkBuilder
extends RefCounted
## Turns one tube's centre line into panels, ribs, lights, colliders, end caps
## and (if it is gated) a gate placement.

static func build(link: MegaLinkData, layout: MegaLayout) -> MegaPieces:
	var t0 := Time.get_ticks_usec()
	var s := layout.settings
	var p := MegaPieces.new()
	var base := link.path[0]
	p.origin = Transform3D(Basis.IDENTITY, base)
	var rng := RandomNumberGenerator.new()
	rng.seed = link.link_seed
	var r := link.radius
	var sides := maxi(s.tube_sides, 3)
	var n := link.path.size()
	var thick := r * 0.14
	var wall_col := s.wall_color
	var light_col := s.theme_color(link.link_seed % 9973)
	# Tangents and parallel-transported frames at each segment.
	var tangents: Array[Vector3] = []
	for i in range(n - 1):
		tangents.append((link.path[i + 1] - link.path[i]).normalized())
	var ups: Array[Vector3] = []
	var up := Vector3.UP
	if absf(tangents[0].y) > 0.9:
		up = Vector3.BACK
	up = (up - tangents[0] * up.dot(tangents[0])).normalized()
	ups.append(up)
	for i in range(1, n - 1):
		var q := Quaternion(tangents[i - 1], tangents[i])
		up = (q * up)
		up = (up - tangents[i] * up.dot(tangents[i])).normalized()
		ups.append(up)
	var tan_half := tan(PI / float(sides))
	var seg_count := n - 1
	for i in seg_count:
		var a := link.path[i] - base
		var b := link.path[i + 1] - base
		var t := tangents[i]
		var seg_len := a.distance_to(b)
		var bend := 0.0
		if i > 0:
			bend = maxf(bend, tangents[i - 1].angle_to(t))
		if i < seg_count - 1:
			bend = maxf(bend, tangents[i + 1].angle_to(t))
		var th := thick
		if sides != 4 and (i == 0 or i == seg_count - 1):
			th = maxf(thick, r * 0.46)  # fills the corners where a round tube meets a square opening
		# Bends need overlap to close the outside of the corner; straight runs
		# must not overlap, or the shared faces flicker.
		var ext := 2.0 * (r + th) * tan(bend * 0.5)
		if bend > 0.001:
			ext += seg_len * 0.02
		var right := t.cross(ups[i]).normalized()
		var mid := (a + b) * 0.5
		var rib := s.tube_rib_every > 0 and (i % s.tube_rib_every) == 0
		for k in sides:
			var ang := TAU * float(k) / float(sides)
			var radial := right * cos(ang) + ups[i] * sin(ang)
			var zb := -radial
			var xb := t.cross(zb).normalized()
			var basis := Basis(xb, t, zb)
			var width := 2.0 * (r + th) * tan_half
			var shade := rng.randf_range(0.85, 1.1)
			var col := Color(wall_col.r * shade, wall_col.g * shade, wall_col.b * shade)
			p.add_box(MegaPieces.Cat.TUBE, mid + radial * (r + th * 0.5), basis,
					Vector3(width, seg_len + ext, th), col, true, rng.randi() & 0xffff)
			if rib:
				var rd := r * 0.09
				p.add_box(MegaPieces.Cat.BLOCK, a + radial * (r - rd * 0.5 + 0.5), basis,
						Vector3(2.0 * r * tan_half, seg_len * 0.22, rd + 1.0),
						Color(col.r * 1.3, col.g * 1.3, col.b * 1.3))
		# Light strip along the "ceiling".
		if i % 2 == 1:
			var up_dir := ups[i]
			var lb := Basis(right, t, right.cross(t).normalized())
			p.add_box(MegaPieces.Cat.LIGHT, mid + up_dir * (r - r * 0.03), lb,
					Vector3(r * 0.18, seg_len * 0.5, r * 0.04), light_col)
		if s.room_lights and i % 6 == 2:
			p.lights.append({"pos": mid, "color": light_col, "range": r * 5.0, "energy": s.light_energy * 0.5})
	# End caps hide the void while the cavern beyond is not loaded.
	if link.a >= 0:
		p.spawns.append({"type": "cap", "end": 0, "radius": r,
				"xf": _frame(link.path[0] - base, tangents[0], ups[0], r * 0.35)})
	p.spawns.append({"type": "cap", "end": 1, "radius": r,
			"xf": _frame(link.path[n - 1] - base, tangents[seg_count - 1], ups[seg_count - 1], -r * 0.35)})
	# Gate.
	if link.gate_id >= 0:
		var want := minf(r * 1.4, link.length * 0.25)
		var acc := 0.0
		var gi := 0
		if link.gate_near_a:
			for i in seg_count:
				acc += link.path[i].distance_to(link.path[i + 1])
				gi = i
				if acc >= want:
					break
		else:
			for i in range(seg_count - 1, -1, -1):
				acc += link.path[i].distance_to(link.path[i + 1])
				gi = i
				if acc >= want:
					break
		var gp := (link.path[gi] + link.path[gi + 1]) * 0.5 - base
		p.spawns.append({"type": "gate", "gate": link.gate_id, "radius": r,
				"xf": _frame(gp, tangents[gi], ups[gi], 0.0)})
	p.apply_jitter(s.jitter_position * s.master_scale, s.jitter_scale, link.link_seed ^ 0x51a7)
	p.compute_aabb()
	p.build_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	return p


## X = right, Y = up, Z = along the tube.
static func _frame(pos: Vector3, tangent: Vector3, up: Vector3, along: float) -> Transform3D:
	var x := up.cross(tangent).normalized()
	return Transform3D(Basis(x, up, tangent), pos + tangent * along)
