@tool
class_name MegaWallBuilder
extends RefCounted
## Tiles one flat surface with panels, cuts openings for tubes, adds blocky
## relief, glowing slots, door frames and merged box colliders.
## Used for cavern walls (normal pointing into the room) and for the outer
## hull (normal pointing out).

enum Style { PLAIN, PILASTERS, BANDS, TERRACE, COFFER }

## opt keys: thickness, relief, style (-1 = random), color, glow, glow_color,
## collide_relief, frames, tile. `openings` holds [u, v, radius] in wall space.
## Requires u.cross(v) == n. Returns { glows: Array[Vector3], nu, nv, tu, tv, levels }.
static func build_wall(p: MegaPieces, rng: RandomNumberGenerator, origin: Vector3, u: Vector3,
		v: Vector3, n: Vector3, hu: float, hv: float, openings: Array, opt: Dictionary) -> Dictionary:
	var tile: float = opt.tile
	var thickness: float = opt.thickness
	var relief: float = opt.relief
	var base_col: Color = opt.color
	var style: int = opt.get("style", -1)
	if style < 0:
		style = rng.randi_range(0, 4)
	var nu := maxi(1, int(round(2.0 * hu / tile)))
	var nv := maxi(1, int(round(2.0 * hv / tile)))
	var tu := 2.0 * hu / float(nu)
	var tv := 2.0 * hv / float(nv)
	var levels := PackedInt32Array()
	levels.resize(nu * nv)
	var pu_period := rng.randi_range(3, 6)
	var pv_period := rng.randi_range(3, 5)
	var u_off := rng.randi_range(0, 5)
	var v_off := rng.randi_range(0, 5)
	var lat_w := nu / 4 + 3
	var lat_h := nv / 4 + 3
	var lattice := PackedFloat32Array()
	if style == Style.TERRACE:
		lattice.resize(lat_w * lat_h)
		for i in lattice.size():
			lattice[i] = rng.randf()
	for iv in nv:
		for iu in nu:
			var lv := 0
			match style:
				Style.PLAIN:
					lv = 1 if rng.randf() < 0.05 else 0
				Style.PILASTERS:
					lv = 2 if (iu + u_off) % pu_period == 0 else 0
					if iv == 0 or iv == nv - 1:
						lv = maxi(lv, 1)
				Style.BANDS:
					var m := (iv + v_off) % pv_period
					lv = 2 if m == 0 else (1 if m == 1 else 0)
				Style.TERRACE:
					var fx := float(iu) / 4.0
					var fy := float(iv) / 4.0
					var x0 := int(fx)
					var y0 := int(fy)
					var ax := fx - float(x0)
					var ay := fy - float(y0)
					var top := lerpf(lattice[y0 * lat_w + x0], lattice[y0 * lat_w + x0 + 1], ax)
					var bot := lerpf(lattice[(y0 + 1) * lat_w + x0], lattice[(y0 + 1) * lat_w + x0 + 1], ax)
					var val := lerpf(top, bot, ay)
					lv = clampi(int(val * val * 4.2), 0, 3)
				Style.COFFER:
					var on_u := (iu + u_off) % pu_period == 0
					var on_v := (iv + v_off) % pv_period == 0
					lv = 2 if (on_u and on_v) else (1 if (on_u or on_v) else 0)
			levels[iv * nu + iu] = lv
	# Openings.
	for op in openings:
		var ou: float = op[0]
		var ov: float = op[1]
		var orad: float = op[2]
		for iv in nv:
			var v0 := -hv + float(iv) * tv
			var v1 := v0 + tv
			for iu in nu:
				var u0 := -hu + float(iu) * tu
				var u1 := u0 + tu
				if u1 > ou - orad + 0.01 and u0 < ou + orad - 0.01 and v1 > ov - orad + 0.01 and v0 < ov + orad - 0.01:
					levels[iv * nu + iu] = -1
				elif u1 > ou - orad - tile * 1.3 and u0 < ou + orad + tile * 1.3 \
						and v1 > ov - orad - tile * 1.3 and v0 < ov + orad + tile * 1.3:
					if levels[iv * nu + iu] > 0:
						levels[iv * nu + iu] = 0
	# Glow slots: tall thin strips of light.
	var glow := PackedByteArray()
	glow.resize(nu * nv)
	var glows: Array[Vector3] = []
	var glow_count: int = opt.get("glow", 0)
	var glow_col: Color = opt.get("glow_color", Color.WHITE)
	for gi in glow_count:
		if nu < 4 or nv < 4:
			break
		var iu := rng.randi_range(1, nu - 2)
		var run := maxi(2, int(float(nv) * rng.randf_range(0.25, 0.7)))
		var iv0 := rng.randi_range(0, nv - run)
		var blocked := false
		for iv in range(iv0, iv0 + run):
			if levels[iv * nu + iu] < 0:
				blocked = true
		if blocked:
			continue
		for iv in range(iv0, iv0 + run):
			levels[iv * nu + iu] = 0
			glow[iv * nu + iu] = 1
			for side in [-1, 1]:
				if levels[iv * nu + iu + side] >= 0:
					levels[iv * nu + iu + side] = maxi(levels[iv * nu + iu + side], 1)
		var gc := origin + u * (-hu + (float(iu) + 0.5) * tu) + v * (-hv + (float(iv0) + float(run) * 0.5) * tv)
		glows.append(gc)
	# Panels.
	var basis := Basis(u, v, n)
	for iv in nv:
		var cv := -hv + (float(iv) + 0.5) * tv
		for iu in nu:
			var lv := levels[iv * nu + iu]
			if lv < 0:
				continue
			var cu := -hu + (float(iu) + 0.5) * tu
			var depth := thickness + float(lv) * relief
			var center := origin + u * cu + v * cv + n * ((float(lv) * relief - thickness) * 0.5)
			var shade := (1.0 + 0.1 * float(lv)) * rng.randf_range(0.86, 1.08)
			p.add_box(MegaPieces.Cat.WALL, center, basis, Vector3(tu, tv, depth),
					Color(base_col.r * shade, base_col.g * shade, base_col.b * shade), false, rng.randi() & 0xffff)
			if glow[iv * nu + iu] == 1:
				p.add_box(MegaPieces.Cat.GLOW, origin + u * cu + v * cv + n * (tile * 0.04), basis,
						Vector3(tu * 0.5, tv * 1.001, tile * 0.08), glow_col)
	# Colliders: merge equal neighbours into big boxes.
	var follow: bool = opt.get("collide_relief", true)
	var done := PackedByteArray()
	done.resize(nu * nv)
	for iv in nv:
		for iu in nu:
			var idx := iv * nu + iu
			if done[idx] == 1 or levels[idx] < 0:
				continue
			var lv := levels[idx] if follow else 0
			var w := 1
			while iu + w < nu and done[idx + w] == 0 and levels[idx + w] >= 0 \
					and (levels[idx + w] if follow else 0) == lv:
				w += 1
			var h := 1
			var grow := true
			while grow and iv + h < nv:
				for k in w:
					var j := (iv + h) * nu + iu + k
					if done[j] == 1 or levels[j] < 0 or (levels[j] if follow else 0) != lv:
						grow = false
						break
				if grow:
					h += 1
			for dy in h:
				for dx in w:
					done[(iv + dy) * nu + iu + dx] = 1
			var cu := -hu + (float(iu) + float(w) * 0.5) * tu
			var cv := -hv + (float(iv) + float(h) * 0.5) * tv
			var depth := thickness + float(lv) * relief
			p.add_collider(origin + u * cu + v * cv + n * ((float(lv) * relief - thickness) * 0.5), basis,
					Vector3(float(w) * tu, float(h) * tv, depth), MegaPieces.Cat.WALL)
	# Door frames round each opening.
	if opt.get("frames", true):
		var frame_col := Color(base_col.r * 1.35, base_col.g * 1.35, base_col.b * 1.35)
		for op in openings:
			var ou: float = op[0]
			var ov: float = op[1]
			# A little outside the opening so it never shares a plane with the tube wall.
			var r_in: float = op[2] * 1.015 + tile * 0.01
			var r_out := r_in + tile * 1.25
			var fd := tile * 0.8
			var depth := thickness + fd
			var zc := n * ((fd - thickness) * 0.5)
			var band := r_out - r_in
			var mid := (r_in + r_out) * 0.5
			var c := origin + u * ou + v * ov + zc
			p.add_box(MegaPieces.Cat.BLOCK, c + v * mid, basis, Vector3(r_out * 2.0, band, depth), frame_col, true)
			p.add_box(MegaPieces.Cat.BLOCK, c - v * mid, basis, Vector3(r_out * 2.0, band, depth), frame_col, true)
			p.add_box(MegaPieces.Cat.BLOCK, c + u * mid, basis, Vector3(band, r_in * 2.0, depth), frame_col, true)
			p.add_box(MegaPieces.Cat.BLOCK, c - u * mid, basis, Vector3(band, r_in * 2.0, depth), frame_col, true)
	return {"glows": glows, "nu": nu, "nv": nv, "tu": tu, "tv": tv, "levels": levels}


## Frame of one of the six walls of a box room. Wall index: 0 +X, 1 -X, 2 +Y
## (ceiling), 3 -Y (floor), 4 +Z, 5 -Z. The normal points into the room.
static func wall_frame(wall: int, half: Vector3) -> Dictionary:
	var axis := wall >> 1
	var sgn := 1.0 if (wall & 1) == 0 else -1.0
	var n := Vector3.ZERO
	n[axis] = -sgn
	var u := Vector3.RIGHT
	if axis != 1:
		u = Vector3.UP.cross(n)
	var v := n.cross(u)
	var hu := absf(u.x) * half.x + absf(u.y) * half.y + absf(u.z) * half.z
	var hv := absf(v.x) * half.x + absf(v.y) * half.y + absf(v.z) * half.z
	return {"origin": -n * half[axis], "u": u, "v": v, "n": n, "hu": hu, "hv": hv, "axis": axis}
