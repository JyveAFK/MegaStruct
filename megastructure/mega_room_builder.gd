@tool
class_name MegaRoomBuilder
extends RefCounted
## Works out everything inside one cavern: panelled walls with openings,
## columns, beams, trusses, braces, spikes, docking platforms, cables, lights,
## objective placements and substructure anchors.
##
## Runs on a worker thread, so it only does maths and fills a MegaPieces.
## Everything is in the cavern's own space (origin at its centre).

class Ctx:
	var p: MegaPieces
	var rng: RandomNumberGenerator
	var s: MegaSettings
	var room: MegaRoomData
	var half: Vector3
	var tile: float
	## Keep-clear capsules: [a, b, radius]
	var lanes: Array = []
	## Keep-clear spheres: [centre, radius]
	var spheres: Array = []
	var wall_col: Color
	var theme: Color
	var frames: Array = []
	## Scales counts with floor area, so the giant core gets its share.
	var area: float = 1.0


static func build(room: MegaRoomData, layout: MegaLayout, placeholder_substructures: bool) -> MegaPieces:
	var t0 := Time.get_ticks_usec()
	var c := Ctx.new()
	c.p = MegaPieces.new()
	c.p.origin = room.xform()
	c.rng = RandomNumberGenerator.new()
	c.rng.seed = room.room_seed
	c.s = layout.settings
	c.room = room
	c.half = room.half
	c.tile = c.s.tile()
	c.wall_col = c.s.wall_color
	c.theme = c.s.theme_color(room.theme)
	var ref := c.s.cav()
	c.area = clampf((room.half.x * room.half.z * 4.0) / maxf(ref.x * ref.z, 1.0), 0.4, 8.0)
	for lane in port_lanes(room, c.s):
		c.lanes.append([lane[0], lane[1], float(lane[2]) * c.s.lane_clearance])
	_walls(c)
	_objectives(c)
	_substructures(c, placeholder_substructures)
	_columns(c)
	_beams(c)
	_braces(c)
	_spikes(c)
	_platforms(c)
	_cables(c)
	c.p.apply_jitter(c.s.jitter_position * c.s.master_scale, c.s.jitter_scale, room.room_seed ^ 0x51a7)
	c.p.compute_aabb()
	c.p.build_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	return c.p


## Flight lanes every opening keeps clear: straight out of the opening (ships
## leave a tube along its axis), then on to the cavern centre.
## Each entry is [from, to, tube radius] in cavern space.
static func port_lanes(room: MegaRoomData, s: MegaSettings) -> Array:
	var out: Array = []
	for port in room.ports:
		var axis: int = port.wall >> 1
		var n: Vector3 = MegaWallBuilder.wall_frame(port.wall, room.half).n
		var r: float = port.radius
		var reach := minf(room.half[axis] * 0.6, r * 5.0)
		var bend: Vector3 = port.local + n * reach
		out.append([port.local, bend, r])
		out.append([bend, Vector3.ZERO, r])
	return out


# ----------------------------------------------------------------- walls ----

static func _walls(c: Ctx) -> void:
	var glow_walls: Array[int] = []
	for i in c.s.glow_slots:
		glow_walls.append([0, 1, 4, 5][c.rng.randi_range(0, 3)])
	var glow_col := Color(c.theme.r * 2.6, c.theme.g * 2.6, c.theme.b * 2.6)
	var light_spots: Array[Vector3] = []
	for wall in 6:
		var f := MegaWallBuilder.wall_frame(wall, c.half)
		c.frames.append(f)
		var openings: Array = []
		for port in c.room.ports:
			if port.wall == wall:
				var rel: Vector3 = port.local - f.origin
				openings.append([rel.dot(f.u), rel.dot(f.v), port.radius])
		var style := -1
		if wall == 3:
			style = MegaWallBuilder.Style.COFFER if c.rng.randf() < 0.5 else MegaWallBuilder.Style.TERRACE
		var info := MegaWallBuilder.build_wall(c.p, c.rng, f.origin, f.u, f.v, f.n, f.hu, f.hv, openings, {
			"tile": c.tile, "thickness": c.tile * 0.6, "relief": c.tile * 0.45 * c.s.wall_relief,
			"color": c.wall_col, "style": style, "glow": glow_walls.count(wall), "glow_color": glow_col,
			"collide_relief": c.s.wall_collision_follows_relief and c.s.wall_relief > 0.0, "frames": true})
		f["openings"] = openings
		for g in info.glows:
			light_spots.append(g + f.n * c.tile * 2.5)
	if not c.s.room_lights:
		return
	var reach := maxf(c.half.x, maxf(c.half.y, c.half.z)) * 1.9
	if light_spots.is_empty():
		light_spots.append(Vector3(0.0, c.half.y * 0.8, 0.0))
	for i in mini(light_spots.size(), 3):
		c.p.lights.append({"pos": light_spots[i], "color": c.theme, "range": reach, "energy": c.s.light_energy})


# ------------------------------------------------------------ keep-clear ----

static func _seg_clear(c: Ctx, a: Vector3, b: Vector3, radius: float) -> bool:
	for lane in c.lanes:
		if MegaPieces.segment_distance(a, b, lane[0], lane[1]) < lane[2] + radius:
			return false
	for sp in c.spheres:
		var q := Geometry3D.get_closest_point_to_segment(sp[0], a, b)
		if q.distance_to(sp[0]) < sp[1] + radius:
			return false
	return true


static func _find_free(c: Ctx, radius: float, region: float) -> Vector3:
	for attempt in 60:
		var pos := Vector3(c.rng.randf_range(-1, 1) * c.half.x, c.rng.randf_range(-1, 1) * c.half.y,
				c.rng.randf_range(-1, 1) * c.half.z) * region
		if _seg_clear(c, pos, pos, radius):
			return pos
	return Vector3.INF


# ------------------------------------------------------------ objectives ----

static func _objectives(c: Ctx) -> void:
	var room := c.room
	if room.objective_gate < 0:
		return
	match room.objective_type:
		MegaSettings.GATE_KEY_ITEMS:
			for i in room.objective_count:
				var rad := c.tile * 0.9
				var pos := _find_free(c, rad, 0.6)
				if pos == Vector3.INF:
					# Fall back to a ring just outside the lanes.
					var ang := TAU * float(i) / float(maxi(room.objective_count, 1))
					pos = Vector3(cos(ang) * c.half.x * 0.5, c.half.y * 0.5, sin(ang) * c.half.z * 0.5)
				c.spheres.append([pos, rad * 1.6])
				c.p.spawns.append({"type": "key", "gate": room.objective_gate, "index": i, "radius": rad,
						"xf": Transform3D(Basis.IDENTITY, pos)})
		MegaSettings.GATE_KILL_COUNT:
			c.p.spawns.append({"type": "kill_zone", "gate": room.objective_gate,
					"required": room.objective_count, "xf": Transform3D.IDENTITY})
		MegaSettings.GATE_DESTROY_SUPPORT:
			var th := c.tile * 1.3
			var spot := Vector3(c.half.x * 0.45, 0.0, c.half.z * 0.45)
			for attempt in 60:
				var x := c.rng.randf_range(-0.7, 0.7) * c.half.x
				var z := c.rng.randf_range(-0.7, 0.7) * c.half.z
				if _seg_clear(c, Vector3(x, -c.half.y, z), Vector3(x, c.half.y, z), th):
					spot = Vector3(x, 0.0, z)
					break
			c.lanes.append([Vector3(spot.x, -c.half.y, spot.z), Vector3(spot.x, c.half.y, spot.z), th * 1.4])
			c.p.spawns.append({"type": "support", "gate": room.objective_gate,
					"size": Vector3(th, c.half.y * 2.0, th), "xf": Transform3D(Basis.IDENTITY, spot)})


# --------------------------------------------------------- substructures ----

static func _substructures(c: Ctx, placeholder: bool) -> void:
	var room := c.room
	var count := 0
	match room.kind:
		MegaRoomData.Kind.POI:
			count = 1 + (1 if c.rng.randf() < 0.4 else 0)
		MegaRoomData.Kind.CORE:
			count = c.rng.randi_range(2, 3)
		MegaRoomData.Kind.START:
			count = 0
		_:
			count = 1 if c.rng.randf() < c.s.substructure_chance else 0
	var rad := minf(c.half.x, minf(c.half.y, c.half.z)) * 2.0 * c.s.substructure_radius
	for i in count:
		var pos := _find_free(c, rad * 1.3, 0.6)
		if pos == Vector3.INF:
			continue
		c.spheres.append([pos, rad * 1.25])
		var tether := "none"
		if c.s.substructure_tethers:
			tether = _tether(c, pos, rad)
		c.p.spawns.append({"type": "substructure", "index": i, "radius": rad, "room": room.id,
				"tether": tether, "xf": Transform3D(Basis(Vector3.UP, c.rng.randf() * TAU), pos)})
		if placeholder:
			_citadel(c, pos, rad)


## Hangs the substructure from the ceiling on chains, or joins it to the
## nearest side wall with a gantry. Returns which one was used.
static func _tether(c: Ctx, pos: Vector3, rad: float) -> String:
	var chain_col := Color(c.wall_col.r * 0.7, c.wall_col.g * 0.7, c.wall_col.b * 0.7)
	if c.rng.randf() < 0.6:
		var tops: Array[Vector3] = []
		var ok := true
		for k in 4:
			var ang := TAU * float(k) / 4.0 + 0.6
			var foot := pos + Vector3(cos(ang), 0.0, sin(ang)) * rad * 0.45 + Vector3.UP * rad * 0.5
			var top := Vector3(foot.x + cos(ang) * rad * 0.8, c.half.y, foot.z + sin(ang) * rad * 0.8)
			top.x = clampf(top.x, -c.half.x, c.half.x)
			top.z = clampf(top.z, -c.half.z, c.half.z)
			if not _seg_clear_lanes_only(c, foot, top, c.tile * 0.1):
				ok = false
				break
			tops.append(foot)
			tops.append(top)
		if ok:
			for k in range(0, tops.size(), 2):
				c.p.add_member(MegaPieces.Cat.CABLE, tops[k], tops[k + 1], c.tile * 0.09, chain_col)
			return "chains"
	# Gantry to the nearest side wall.
	var best := Vector3.ZERO
	var best_d := INF
	for cand in [Vector3(c.half.x, pos.y, pos.z), Vector3(-c.half.x, pos.y, pos.z),
			Vector3(pos.x, pos.y, c.half.z), Vector3(pos.x, pos.y, -c.half.z)]:
		var d: float = cand.distance_to(pos)
		if d < best_d and _seg_clear_lanes_only(c, pos, cand, c.tile * 0.6):
			best_d = d
			best = cand
	if best_d < INF:
		var from := pos + (best - pos).normalized() * rad * 0.4
		c.p.add_truss(from, best, c.tile * 0.7, c.tile * 0.7, c.tile * 0.1,
				Color(c.wall_col.r * 1.2, c.wall_col.g * 1.2, c.wall_col.b * 1.2))
		return "gantry"
	return "none"


static func _seg_clear_lanes_only(c: Ctx, a: Vector3, b: Vector3, radius: float) -> bool:
	for lane in c.lanes:
		if MegaPieces.segment_distance(a, b, lane[0], lane[1]) < lane[2] + radius:
			return false
	return true


## Stand-in for a floating citadel so the anchor is visible before real
## substructure scenes are assigned.
static func _citadel(c: Ctx, pos: Vector3, rad: float) -> void:
	var col := Color(c.wall_col.r * 1.25, c.wall_col.g * 1.25, c.wall_col.b * 1.25)
	var body := Vector3(rad * 0.85, rad * 0.9, rad * 0.85)
	c.p.add_box(MegaPieces.Cat.BLOCK, pos, Basis.IDENTITY, body, col, true)
	var y := pos.y + body.y * 0.5
	var w := body.x
	for tier in 3:
		w *= c.rng.randf_range(0.55, 0.8)
		var h := rad * c.rng.randf_range(0.2, 0.4)
		c.p.add_box(MegaPieces.Cat.BLOCK, Vector3(pos.x, y + h * 0.5, pos.z), Basis.IDENTITY, Vector3(w, h, w), col)
		y += h
	y = pos.y - body.y * 0.5
	w = body.x
	for tier in 4:
		w *= c.rng.randf_range(0.5, 0.75)
		var h := rad * c.rng.randf_range(0.25, 0.5)
		var off := Vector3(c.rng.randf_range(-1, 1), 0.0, c.rng.randf_range(-1, 1)) * rad * 0.08
		c.p.add_box(MegaPieces.Cat.BLOCK, Vector3(pos.x, y - h * 0.5, pos.z) + off, Basis.IDENTITY, Vector3(w, h, w), col)
		y -= h
	c.p.add_box(MegaPieces.Cat.SPIKE, Vector3(pos.x, y - rad * 0.35, pos.z), MegaPieces.basis_along(Vector3.DOWN),
			Vector3(rad * 0.1, rad * 0.7, rad * 0.1), col)
	var lamp := Color(c.theme.r * 3.0, c.theme.g * 3.0, c.theme.b * 3.0)
	for k in 4:
		var ang := TAU * float(k) / 4.0
		var d := Vector3(cos(ang), 0.0, sin(ang))
		c.p.add_box(MegaPieces.Cat.LIGHT, pos + d * (body.x * 0.5 + 1.0) + Vector3.UP * body.y * 0.2,
				Basis.IDENTITY, Vector3(rad * 0.06, rad * 0.25, rad * 0.06), lamp)


# ----------------------------------------------------------------- struts ----

static func _column(c: Ctx, x: float, z: float, th: float) -> bool:
	var a := Vector3(x, -c.half.y, z)
	var b := Vector3(x, c.half.y, z)
	if not _seg_clear(c, a, b, th * 0.9):
		return false
	var shade := c.rng.randf_range(1.0, 1.25)
	var col := Color(c.wall_col.r * shade, c.wall_col.g * shade, c.wall_col.b * shade)
	c.p.add_member(MegaPieces.Cat.STRUT, a, b, th, col, true, c.rng.randi() & 0xffff)
	var cap := Vector3(th * 1.9, th * 0.9, th * 1.9)
	c.p.add_box(MegaPieces.Cat.BLOCK, a + Vector3.UP * cap.y * 0.5, Basis.IDENTITY, cap, col, true)
	c.p.add_box(MegaPieces.Cat.BLOCK, b - Vector3.UP * cap.y * 0.5, Basis.IDENTITY, cap, col, true)
	if c.rng.randf() < 0.6:
		for f in [-0.35, 0.35]:
			c.p.add_box(MegaPieces.Cat.BLOCK, Vector3(x, c.half.y * f, z), Basis.IDENTITY,
					Vector3(th * 1.35, th * 0.5, th * 1.35), col)
	return true


static func _columns(c: Ctx) -> void:
	if c.s.strut_density <= 0.0:
		return
	var th := c.tile * c.rng.randf_range(0.55, 1.1)
	if c.rng.randf() < 0.55:
		# Colonnades: evenly spaced rows of columns.
		var along_x := c.rng.randf() < 0.5
		var h_along := c.half.x if along_x else c.half.z
		var h_across := c.half.z if along_x else c.half.x
		var per_row := maxi(2, int(round(c.rng.randf_range(3.0, 6.0) * sqrt(c.area) * minf(c.s.strut_density, 2.0))))
		var offset := c.rng.randf_range(0.3, 0.75) * h_across
		for side in [-1.0, 1.0]:
			if side > 0.0 and c.rng.randf() < 0.25:
				continue
			for k in per_row:
				var along := -h_along + 2.0 * h_along * float(k + 1) / float(per_row + 1)
				if along_x:
					_column(c, along, offset * side, th)
				else:
					_column(c, offset * side, along, th)
	else:
		var want := int(round(6.0 * c.s.strut_density * c.area * c.rng.randf_range(0.5, 1.3)))
		var placed := 0
		for attempt in want * 4:
			if placed >= want:
				break
			var x := c.rng.randf_range(-0.85, 0.85) * c.half.x
			var z := c.rng.randf_range(-0.85, 0.85) * c.half.z
			if _column(c, x, z, th * c.rng.randf_range(0.7, 1.2)):
				placed += 1


static func _beams(c: Ctx) -> void:
	var want := int(round(5.0 * c.s.strut_density * sqrt(c.area) * c.rng.randf_range(0.5, 1.4)))
	var placed := 0
	for attempt in want * 4:
		if placed >= want:
			break
		var along_x := c.rng.randf() < 0.5
		var y := c.rng.randf_range(-0.8, 0.8) * c.half.y
		var th := c.tile * c.rng.randf_range(0.3, 0.7)
		var a: Vector3
		var b: Vector3
		if along_x:
			var z := c.rng.randf_range(-0.85, 0.85) * c.half.z
			a = Vector3(-c.half.x, y, z)
			b = Vector3(c.half.x, y, z)
		else:
			var x := c.rng.randf_range(-0.85, 0.85) * c.half.x
			a = Vector3(x, y, -c.half.z)
			b = Vector3(x, y, c.half.z)
		var roll := c.rng.randf()
		var shade := c.rng.randf_range(1.0, 1.3)
		var col := Color(c.wall_col.r * shade, c.wall_col.g * shade, c.wall_col.b * shade)
		if roll < c.s.truss_chance:
			if not _seg_clear(c, a, b, th * 2.2):
				continue
			c.p.add_truss(a, b, th * 3.2, th * 2.4, th * 0.5, col)
		elif roll < c.s.truss_chance + 0.2:
			if not _seg_clear(c, a, b, th * 2.0):
				continue
			c.p.add_member(MegaPieces.Cat.STRUT, a, b, th * 0.8, col, true, c.rng.randi() & 0xffff, th * 3.5)
		else:
			if not _seg_clear(c, a, b, th):
				continue
			c.p.add_member(MegaPieces.Cat.STRUT, a, b, th, col, true, c.rng.randi() & 0xffff)
		placed += 1


static func _braces(c: Ctx) -> void:
	var want := int(round(6.0 * c.s.strut_density * sqrt(c.area) * c.rng.randf_range(0.4, 1.3)))
	var placed := 0
	for attempt in want * 4:
		if placed >= want:
			break
		var wall: int = [0, 1, 4, 5][c.rng.randi_range(0, 3)]
		var f: Dictionary = c.frames[wall]
		var n: Vector3 = f.n
		var u: Vector3 = f.u
		var hu: float = f.hu
		var upward := c.rng.randf() < 0.7
		var y0 := c.rng.randf_range(-0.3, 0.5) * c.half.y * (1.0 if upward else -1.0)
		var rise := (c.half.y - y0) if upward else (c.half.y + y0)
		var inward: float = minf(rise, absf((f.origin as Vector3).dot(n)) * 0.9)
		var a: Vector3 = f.origin + u * (c.rng.randf_range(-0.9, 0.9) * hu) + Vector3.UP * y0
		var b: Vector3 = a + n * inward + Vector3.UP * (rise if upward else -rise)
		var th := c.tile * c.rng.randf_range(0.3, 0.65)
		if not _seg_clear(c, a, b, th):
			continue
		var shade := c.rng.randf_range(1.0, 1.25)
		c.p.add_member(MegaPieces.Cat.STRUT, a, b, th,
				Color(c.wall_col.r * shade, c.wall_col.g * shade, c.wall_col.b * shade), true, c.rng.randi() & 0xffff)
		placed += 1


# ----------------------------------------------------------------- spikes ----

static func _near_opening(f: Dictionary, cu: float, cv: float, margin: float) -> bool:
	for op in f.openings:
		if absf(cu - op[0]) < op[2] + margin and absf(cv - op[1]) < op[2] + margin:
			return true
	return false


static func _spikes(c: Ctx) -> void:
	var clusters := int(round(5.0 * c.s.spike_density * c.area * c.rng.randf_range(0.6, 1.4)))
	var col := Color(c.wall_col.r * 0.85, c.wall_col.g * 0.85, c.wall_col.b * 0.85)
	for ci in clusters:
		var roll := c.rng.randf()
		var wall := 2
		if roll > 0.45:
			wall = 3 if roll < 0.65 else [0, 1, 4, 5][c.rng.randi_range(0, 3)]
		var f: Dictionary = c.frames[wall]
		var n: Vector3 = f.n
		var depth_room := absf((f.origin as Vector3).dot(n)) * 2.0
		var cu := c.rng.randf_range(-0.9, 0.9) * float(f.hu)
		var cv := c.rng.randf_range(-0.9, 0.9) * float(f.hv)
		var spread := c.tile * c.rng.randf_range(0.8, 2.6)
		var big := minf(depth_room * 0.35, c.tile * c.rng.randf_range(2.0, 7.0))
		for k in c.rng.randi_range(5, 20):
			var du := c.rng.randfn(0.0, 1.0) * spread
			var dv := c.rng.randfn(0.0, 1.0) * spread
			var su := clampf(cu + du, -float(f.hu), float(f.hu))
			var sv := clampf(cv + dv, -float(f.hv), float(f.hv))
			if _near_opening(f, su, sv, c.tile * 1.5):
				continue
			var falloff := 1.0 / (1.0 + (du * du + dv * dv) / (spread * spread))
			var length := maxf(big * falloff * c.rng.randf_range(0.5, 1.0), c.tile * 0.6)
			var rad := length * c.rng.randf_range(0.035, 0.07)
			var axis := (n + (f.u as Vector3) * c.rng.randf_range(-0.08, 0.08)
					+ (f.v as Vector3) * c.rng.randf_range(-0.08, 0.08)).normalized()
			var base: Vector3 = f.origin + (f.u as Vector3) * su + (f.v as Vector3) * sv
			var tip := base + axis * length
			if not _seg_clear(c, base, tip, rad):
				continue
			c.p.add_box(MegaPieces.Cat.SPIKE, base + axis * length * 0.5, MegaPieces.basis_along(axis),
					Vector3(rad * 2.0, length, rad * 2.0), col, false, c.rng.randi() & 0xffff)
			if length > c.tile * 2.5:
				c.p.add_collider(base + axis * length * 0.4, MegaPieces.basis_along(axis),
						Vector3(rad, length * 0.8, rad), MegaPieces.Cat.SPIKE)


# -------------------------------------------------------------- platforms ----

static func _platforms(c: Ctx) -> void:
	var stacks := int(round(3.0 * c.s.platform_density * sqrt(c.area) * c.rng.randf_range(0.5, 1.5)))
	var red := Color(3.0, 0.35, 0.25)
	for si in stacks:
		var wall: int = [0, 1, 4, 5][c.rng.randi_range(0, 3)]
		var f: Dictionary = c.frames[wall]
		var n: Vector3 = f.n
		var u: Vector3 = f.u
		var v: Vector3 = f.v
		var hu: float = f.hu
		var hv: float = f.hv
		var cu := c.rng.randf_range(-1.0, 1.0) * maxf(hu - c.tile * 2.0, 0.0)
		var top := c.rng.randf_range(-0.2, 0.85) * hv
		var spacing := c.tile * c.rng.randf_range(1.2, 2.5)
		var length := c.tile * c.rng.randf_range(1.8, 4.0)
		var width := c.tile * c.rng.randf_range(0.9, 2.0)
		var thick := c.tile * 0.16
		var shade := c.rng.randf_range(1.05, 1.35)
		var col := Color(c.wall_col.r * shade, c.wall_col.g * shade, c.wall_col.b * shade)
		for k in c.rng.randi_range(2, 6):
			var cv := top - float(k) * spacing
			if cv < -hv + c.tile:
				break
			if _near_opening(f, cu, cv, c.tile * 1.5 + width * 0.5):
				continue
			var wp: Vector3 = f.origin + u * cu + v * cv
			var reach := length * c.rng.randf_range(0.8, 1.1)
			if not _seg_clear(c, wp, wp + n * reach, width * 0.5):
				continue
			c.p.add_box(MegaPieces.Cat.PLATFORM, wp + n * (reach * 0.5), Basis(u, v, n),
					Vector3(width, thick, reach), col, true, c.rng.randi() & 0xffff)
			c.p.add_member(MegaPieces.Cat.STRUT, wp - v * (reach * 0.45), wp + n * (reach * 0.65) - v * (thick * 0.5),
					thick * 0.8, col)
			for side in [-1.0, 1.0]:
				c.p.add_box(MegaPieces.Cat.LIGHT, wp + n * (reach - thick) + u * (width * 0.4 * side) + v * thick,
						Basis(u, v, n), Vector3(thick, thick, thick), red)
			if c.rng.randf() < 0.5 * c.s.cable_density:
				c.p.add_cable(wp + n * reach - v * thick, wp - v * (spacing * 0.8), reach * 0.25,
						c.tile * 0.03, Color(0.03, 0.03, 0.035), 7)


# ----------------------------------------------------------------- cables ----

static func _cables(c: Ctx) -> void:
	var want := int(round(3.0 * c.s.cable_density * sqrt(c.area) * c.rng.randf_range(0.3, 1.5)))
	var col := Color(0.03, 0.03, 0.035)
	for i in want:
		var a := _wall_point(c)
		var b := _wall_point(c)
		if a.distance_to(b) < c.tile * 4.0:
			continue
		if not _seg_clear_lanes_only(c, a, b, 0.0):
			continue
		c.p.add_cable(a, b, a.distance_to(b) * 0.07, c.tile * 0.035, col, 12)


static func _wall_point(c: Ctx) -> Vector3:
	var wall: int = [0, 1, 2, 4, 5][c.rng.randi_range(0, 4)]
	var f: Dictionary = c.frames[wall]
	return (f.origin as Vector3) + (f.u as Vector3) * (c.rng.randf_range(-0.95, 0.95) * float(f.hu)) \
			+ (f.v as Vector3) * (c.rng.randf_range(0.2, 0.95) * float(f.hv) if wall != 2
			else c.rng.randf_range(-0.95, 0.95) * float(f.hv))
