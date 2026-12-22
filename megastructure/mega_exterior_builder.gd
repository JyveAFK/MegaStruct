@tool
class_name MegaExteriorBuilder
extends RefCounted
## The outer shell: six panelled hull faces with one opening for the entrance
## tube, plus a few lumps and masts so it does not read as a plain box.

static func build(layout: MegaLayout) -> MegaPieces:
	var t0 := Time.get_ticks_usec()
	var s := layout.settings
	var p := MegaPieces.new()
	var hull := layout.hull
	var center := hull.get_center()
	var half := hull.size * 0.5
	p.origin = Transform3D(Basis.IDENTITY, center)
	var rng := RandomNumberGenerator.new()
	rng.seed = MegaLayout.mix_seed(layout.layout_seed, 424242)
	var tile := maxf(hull.size.x, maxf(hull.size.y, hull.size.z)) / float(maxi(s.exterior_tiles, 2))
	var entrance: MegaLinkData = layout.links[layout.entrance_link]
	var col := Color(s.wall_color.r * 0.9, s.wall_color.g * 0.9, s.wall_color.b * 0.9)
	for wall in 6:
		# Same frames as a room, but flipped so the normal points outward.
		var axis := wall >> 1
		var sgn := 1.0 if (wall & 1) == 0 else -1.0
		var n := Vector3.ZERO
		n[axis] = sgn
		var u := Vector3.RIGHT
		if axis != 1:
			u = Vector3.UP.cross(n)
		var v := n.cross(u)
		var hu := absf(u.x) * half.x + absf(u.y) * half.y + absf(u.z) * half.z
		var hv := absf(v.x) * half.x + absf(v.y) * half.y + absf(v.z) * half.z
		var origin := n * half[axis]
		var openings: Array = []
		if n.dot(layout.entrance_dir) > 0.9:
			var local := entrance.port_a - center
			openings.append([local.dot(u), local.dot(v), entrance.radius])
		var styles := [MegaWallBuilder.Style.PILASTERS, MegaWallBuilder.Style.BANDS,
				MegaWallBuilder.Style.TERRACE, MegaWallBuilder.Style.COFFER]
		MegaWallBuilder.build_wall(p, rng, origin, u, v, n, hu, hv, openings, {
			"tile": tile, "thickness": tile * 0.3, "relief": tile * 0.3, "color": col,
			"style": styles[rng.randi_range(0, styles.size() - 1)], "glow": 0,
			"collide_relief": false, "frames": true})
		# Lumps and masts.
		for i in rng.randi_range(4, 9):
			var cu := rng.randf_range(-0.85, 0.85) * hu
			var cv := rng.randf_range(-0.85, 0.85) * hv
			var skip := false
			for op in openings:
				if absf(cu - op[0]) < op[2] + tile * 3.0 and absf(cv - op[1]) < op[2] + tile * 3.0:
					skip = true
			if skip:
				continue
			var size := Vector3(tile * rng.randf_range(1.0, 4.0), tile * rng.randf_range(1.0, 4.0),
					tile * rng.randf_range(0.6, 2.2))
			p.add_box(MegaPieces.Cat.BLOCK, origin + u * cu + v * cv + n * (size.z * 0.5), Basis(u, v, n),
					size, col, true)
			if rng.randf() < 0.5:
				var length := tile * rng.randf_range(2.0, 6.0)
				var rad := length * 0.05
				var base_pt := origin + u * cu + v * cv + n * size.z
				p.add_box(MegaPieces.Cat.SPIKE, base_pt + n * (length * 0.5), MegaPieces.basis_along(n),
						Vector3(rad * 2.0, length, rad * 2.0), col)
	p.apply_jitter(s.jitter_position * s.master_scale, s.jitter_scale, layout.layout_seed ^ 0x51a7)
	p.compute_aabb()
	p.build_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	return p
