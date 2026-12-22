extends SceneTree
## Headless checks for the megastructure module. Run with:
##   godot --headless --script res://megastructure/test/mega_unit_checks.gd
## Exit code 0 = all passed.

var passed := 0
var failed := 0
var _section := ""


func _initialize() -> void:
	_run.call_deferred()


func check(cond: bool, what: String) -> void:
	if cond:
		passed += 1
	else:
		failed += 1
		print("  FAIL [%s] %s" % [_section, what])


func section(name: String) -> void:
	_section = name
	print("-- " + name)


func grid_settings() -> MegaSettings:
	return MegaSettings.new()


func ring_settings() -> MegaSettings:
	var s := MegaSettings.new()
	s.layout_mode = MegaSettings.LayoutMode.RING_MAZE
	return s


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	for mode in ["grid", "ring"]:
		for sd in [1, 7, 42, 1234, 99999]:
			var s := grid_settings() if mode == "grid" else ring_settings()
			_layout_checks(s, sd, "%s seed %d" % [mode, sd])
	_variant_checks()
	_builder_checks()
	_objective_checks()
	_jitter_checks()
	await _streaming_checks()
	await _preview_checks()
	await _save_checks()
	print("\n%d passed, %d failed (%d ms)" % [passed, failed, Time.get_ticks_msec() - t0])
	quit(0 if failed == 0 else 1)


# ----------------------------------------------------------------- layout ----

func _reach(layout: MegaLayout, closed_gates: Dictionary) -> Dictionary:
	var open: Dictionary = {}
	for g in layout.gates:
		open[g.id] = not closed_gates.has(g.id)
	return layout.rooms_within([layout.start_room], 100000, open)


func _layout_checks(s: MegaSettings, sd: int, label: String) -> void:
	section(label)
	var t0 := Time.get_ticks_usec()
	var layout := MegaLayout.generate(s, sd)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 500.0, "layout took %.1f ms" % ms)
	check(layout.rooms.size() >= 6, "at least 6 caverns (got %d)" % layout.rooms.size())
	check(MegaLayout.generate(s, sd).fingerprint() == layout.fingerprint(), "same seed gives the same plan")
	check(MegaLayout.generate(s, sd + 1).fingerprint() != layout.fingerprint(), "a different seed gives a different plan")
	# Everything is connected and the core is reachable with every gate open.
	var all := _reach(layout, {})
	check(all.size() == layout.rooms.size(), "every cavern reachable (%d of %d)" % [all.size(), layout.rooms.size()])
	check(all.has(layout.core_room), "core reachable")
	check(layout.main_path.size() >= 2 and layout.main_path[layout.main_path.size() - 1] == layout.core_room,
			"main path ends at the core")
	# Dead ends exist somewhere across seeds, so just count them for the log.
	var dead := 0
	for r in layout.rooms:
		if r.kind == MegaRoomData.Kind.DEAD_END:
			dead += 1
	# Gates: each one blocks the core, and its objective is reachable with it
	# (and every later gate) still shut.
	for g in layout.gates:
		var closed: Dictionary = {}
		for k in range(g.id, layout.gates.size()):
			closed[k] = true
		var reach := _reach(layout, closed)
		check(reach.has(g.key_room), "gate %d objective (cavern %d) reachable before it opens" % [g.id, g.key_room])
		check(not _reach(layout, {g.id: true}).has(layout.core_room), "gate %d really blocks the core" % g.id)
		check(g.required >= 1, "gate %d needs at least 1" % g.id)
		check(layout.rooms[g.key_room].objective_gate == g.id, "gate %d objective recorded on its cavern" % g.id)
	check(layout.gates.size() >= 1, "at least one gate placed (got %d)" % layout.gates.size())
	# Openings sit on walls, inside the wall area, and match their tube ends.
	var tile := s.tile()
	for room in layout.rooms:
		for port in room.ports:
			var axis: int = port.wall >> 1
			var lp: Vector3 = port.local
			var on_wall := is_equal_approx(absf(lp[axis]), room.half[axis])
			var inside := true
			for ax in 3:
				if ax != axis and absf(lp[ax]) + float(port.radius) > room.half[ax] + 0.01:
					inside = false
			check(on_wall and inside, "cavern %d opening for tube %d sits inside its wall" % [room.id, port.link])
			var link: MegaLinkData = layout.links[port.link]
			var world := room.to_world(lp)
			var end := link.port_a if link.a == room.id else link.port_b
			check(world.distance_to(end) < 0.5, "tube %d end matches its opening in cavern %d" % [link.id, room.id])
		# Openings on the same wall do not overlap.
		for i in room.ports.size():
			for j in range(i + 1, room.ports.size()):
				var pi: Dictionary = room.ports[i]
				var pj: Dictionary = room.ports[j]
				if pi.wall != pj.wall:
					continue
				var d: Vector3 = pi.local - pj.local
				d[pi.wall >> 1] = 0.0
				check(d.length() >= float(pi.radius) + float(pj.radius) + tile * 0.5,
						"cavern %d openings %d and %d do not overlap" % [room.id, pi.link, pj.link])
	# Tubes stay out of other caverns and away from each other.
	var worst_gap := INF
	for link in layout.links:
		check(link.path.size() >= 2, "tube %d has a path" % link.id)
		check(link.path[0].distance_to(link.port_a) < 0.5 and link.path[link.path.size() - 1].distance_to(link.port_b) < 0.5,
				"tube %d path runs port to port" % link.id)
		var hit := -1
		for i in range(1, link.path.size() - 1):
			var p := link.path[i]
			for room in layout.rooms:
				if room.contains(p, -link.radius * 0.5):
					hit = room.id
		check(hit < 0, "tube %d does not pass through cavern %d" % [link.id, hit])
		check(layout.hull.has_point(link.path[link.path.size() / 2]), "tube %d inside the hull" % link.id)
	for i in layout.links.size():
		var li := layout.links[i]
		for j in range(i + 1, layout.links.size()):
			var lj := layout.links[j]
			if li.a == lj.a or li.a == lj.b or li.b == lj.a or li.b == lj.b:
				continue
			var gap := _tube_gap(li, lj)
			worst_gap = minf(worst_gap, gap)
			check(gap > li.radius + lj.radius, "tubes %d and %d do not cross (gap %.0f m)" % [li.id, lj.id, gap])
	for room in layout.rooms:
		for other in layout.rooms:
			if other.id <= room.id:
				continue
			check(not _rooms_overlap(room, other), "caverns %d and %d do not overlap" % [room.id, other.id])
	var winding := 0
	for l in layout.links:
		if l.winding:
			winding += 1
	print("   %d caverns (%d dead ends), %d tubes (%d winding), %d gates, route %d caverns, closest tubes %.0f m, %.1f ms" % [
			layout.rooms.size(), dead, layout.links.size(), winding, layout.gates.size(), layout.main_path.size(),
			worst_gap, ms])
	# AI routes.
	var astar := layout.build_astar()
	var a := layout.start_room
	var b := layout.core_room
	check(astar.get_id_path(a, b).size() > 0, "AI route entrance -> core with gates open")
	if not layout.gates.is_empty():
		layout.set_astar_gate(astar, 0, false)
		check(astar.get_id_path(a, b).is_empty(), "AI route blocked while gate 0 is shut")
		layout.set_astar_gate(astar, 0, true)
		check(astar.get_id_path(a, b).size() > 0, "AI route back when gate 0 opens")


func _rooms_overlap(r1: MegaRoomData, r2: MegaRoomData) -> bool:
	# Separating-axis test for two yawed boxes.
	var axes: Array[Vector3] = [r1.basis.x, r1.basis.y, r1.basis.z, r2.basis.x, r2.basis.z]
	var d := r2.center - r1.center
	for ax in axes:
		var p1 := absf(r1.basis.x.dot(ax)) * r1.half.x + absf(r1.basis.y.dot(ax)) * r1.half.y + absf(r1.basis.z.dot(ax)) * r1.half.z
		var p2 := absf(r2.basis.x.dot(ax)) * r2.half.x + absf(r2.basis.y.dot(ax)) * r2.half.y + absf(r2.basis.z.dot(ax)) * r2.half.z
		if absf(d.dot(ax)) >= p1 + p2 - 1.0:
			return false
	return true


func _tube_gap(l1: MegaLinkData, l2: MegaLinkData) -> float:
	var best := INF
	for i in range(l1.path.size() - 1):
		for j in range(l2.path.size() - 1):
			best = minf(best, MegaPieces.segment_distance(l1.path[i], l1.path[i + 1], l2.path[j], l2.path[j + 1]))
	return best


func _variant_checks() -> void:
	section("settings variants")
	var s := MegaSettings.new()
	s.master_scale = 0.1
	var small := MegaLayout.generate(s, 5)
	var big := MegaLayout.generate(MegaSettings.new(), 5)
	check(small.fingerprint() != 0 and small.rooms.size() == big.rooms.size(), "master_scale keeps the same plan shape")
	check(absf(small.hull.size.x * 10.0 - big.hull.size.x) < big.hull.size.x * 0.02,
			"master_scale 0.1 makes the structure a tenth the size")
	var s2 := MegaSettings.new()
	s2.cavern_size = Vector3(3000, 1200, 2500)
	var flat := MegaLayout.generate(s2, 5)
	var tallest := 0.0
	for r in flat.rooms:
		if r.id != flat.core_room:
			tallest = maxf(tallest, r.half.y * 2.0)
	check(tallest <= 1200.0 + 0.1, "cavern_size Y caps cavern height (%.0f)" % tallest)
	var s3 := MegaSettings.new()
	s3.gate_count = 0
	check(MegaLayout.generate(s3, 3).gates.is_empty(), "gate_count 0 gives no gates")
	var s4 := MegaSettings.new()
	s4.gate_types = MegaSettings.GATE_KILL_COUNT
	for g in MegaLayout.generate(s4, 3).gates:
		check(g.type == MegaSettings.GATE_KILL_COUNT, "gate_types filter respected")
	var s5 := MegaSettings.new()
	s5.grid_size = Vector3i(8, 4, 8)
	var t0 := Time.get_ticks_usec()
	var huge := MegaLayout.generate(s5, 11)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	check(_reach(huge, {}).size() == huge.rooms.size(), "8x4x8 grid fully connected")
	print("   8x4x8 grid: %d caverns, %d tubes in %.1f ms" % [huge.rooms.size(), huge.links.size(), ms])
	var s6 := ring_settings()
	s6.rings = 5
	var ring5 := MegaLayout.generate(s6, 11)
	check(_reach(ring5, {}).size() == ring5.rooms.size(), "5-ring maze fully connected")


# --------------------------------------------------------------- builders ----

func _builder_checks() -> void:
	section("builders")
	for mode in ["grid", "ring"]:
		var s := grid_settings() if mode == "grid" else ring_settings()
		var layout := MegaLayout.generate(s, 42)
		var worst_ms := 0.0
		var most := 0
		var blocked := 0
		for room in layout.rooms:
			var p := MegaRoomBuilder.build(room, layout, true)
			worst_ms = maxf(worst_ms, p.build_ms)
			most = maxi(most, p.count())
			check(p.count() > 100, "cavern %d has geometry (%d parts)" % [room.id, p.count()])
			check(p.collider_xf.size() > 6, "cavern %d has colliders" % room.id)
			check(not p.lights.is_empty() or not s.room_lights, "cavern %d has lights" % room.id)
			# A dreadnaught-wide lane from every opening to the centre stays clear
			# of everything except the walls themselves.
			for lane in MegaRoomBuilder.port_lanes(room, s):
				var hit := _lane_hit(p, lane[0], lane[1], float(lane[2]) * 0.9)
				if hit != "":
					blocked += 1
					print("   cavern %d lane %s -> %s hits %s" % [room.id, lane[0], lane[1], hit])
			# Spawn placements are inside the cavern.
			for sp in p.spawns:
				var pos: Vector3 = sp.xf.origin
				check(absf(pos.x) <= room.half.x and absf(pos.y) <= room.half.y and absf(pos.z) <= room.half.z,
						"cavern %d %s placement inside the cavern" % [room.id, sp.type])
			if room.objective_gate >= 0:
				var want: String = {MegaSettings.GATE_KEY_ITEMS: "key", MegaSettings.GATE_KILL_COUNT: "kill_zone",
						MegaSettings.GATE_DESTROY_SUPPORT: "support"}[room.objective_type]
				var found := 0
				for sp in p.spawns:
					if sp.type == want:
						found += 1
				var need := room.objective_count if want == "key" else 1
				check(found == need, "cavern %d places %d %s (got %d)" % [room.id, need, want, found])
			check(MegaRoomBuilder.build(room, layout, true).count() == p.count(), "cavern %d builds the same twice" % room.id)
		check(blocked == 0, "%s: flight lanes from every opening are clear (%d blocked)" % [mode, blocked])
		print("   %s: slowest cavern %.1f ms, most parts %d" % [mode, worst_ms, most])
		var worst_link := 0.0
		for link in layout.links:
			var lp := MegaLinkBuilder.build(link, layout)
			worst_link = maxf(worst_link, lp.build_ms)
			check(lp.count() > 0, "tube %d has geometry" % link.id)
			var caps := 0
			var gates := 0
			for sp in lp.spawns:
				if sp.type == "cap":
					caps += 1
				elif sp.type == "gate":
					gates += 1
			check(caps == (1 if link.a < 0 else 2), "tube %d has its end caps" % link.id)
			check(gates == (1 if link.gate_id >= 0 else 0), "tube %d gate placement" % link.id)
			# Tube colliders never sit on the centre line.
			var on_line := false
			for i in lp.collider_xf.size():
				var xf: Transform3D = lp.collider_xf[i]
				var local := xf.affine_inverse() * (link.path[link.path.size() / 2] - lp.origin.origin)
				var h := lp.collider_size[i] * 0.5
				if absf(local.x) < h.x and absf(local.y) < h.y and absf(local.z) < h.z:
					on_line = true
			check(not on_line, "tube %d centre line is open" % link.id)
		var ext := MegaExteriorBuilder.build(layout)
		check(ext.count() > 100, "exterior has geometry")
		print("   %s: slowest tube %.1f ms, exterior %d parts in %.1f ms" % [mode, worst_link, ext.count(), ext.build_ms])


## Name of the first non-wall collider a capsule from a to b passes through.
func _lane_hit(p: MegaPieces, a: Vector3, b: Vector3, radius: float) -> String:
	var steps := 40
	for i in p.collider_xf.size():
		if p.collider_cat[i] == MegaPieces.Cat.WALL:
			continue
		var xf: Transform3D = p.collider_xf[i]
		var inv := xf.affine_inverse()
		var h := p.collider_size[i] * 0.5 + Vector3.ONE * radius
		for k in steps + 1:
			var q := inv * a.lerp(b, float(k) / float(steps))
			if absf(q.x) < h.x and absf(q.y) < h.y and absf(q.z) < h.z:
				return "%s collider %d" % [MegaPieces.CAT_NAMES[maxi(p.collider_cat[i], 0)], i]
	return ""


# ------------------------------------------------------------- objectives ----

func _objective_checks() -> void:
	section("objectives")
	var s := MegaSettings.new()
	s.gate_count = 3
	var layout: MegaLayout = null
	for sd in range(1, 60):
		var l := MegaLayout.generate(s, sd)
		var types := {}
		for g in l.gates:
			types[g.type] = true
		if types.size() == 3:
			layout = l
			break
	check(layout != null, "found a seed with all three gate types")
	if layout == null:
		return
	var obj := MegaObjectives.new()
	root.add_child(obj)
	obj.setup(layout)
	var opened: Array = []
	obj.gate_opened.connect(func(g: int) -> void: opened.append(g))
	for g in layout.gates:
		check(not obj.is_open(g.id), "gate %d starts shut" % g.id)
		match g.type:
			MegaSettings.GATE_KEY_ITEMS:
				for i in g.required - 1:
					obj.collect_key(g.id, i)
				obj.collect_key(g.id, 0)
				check(not obj.is_open(g.id), "key gate %d stays shut one key short (and repeat pickups do not count)" % g.id)
				obj.collect_key(g.id, g.required - 1)
			MegaSettings.GATE_KILL_COUNT:
				var room := layout.rooms[g.key_room]
				check(not obj.report_kill(layout.rooms[layout.start_room].center) or g.key_room == layout.start_room,
						"kills elsewhere do not count")
				for i in g.required - 1:
					obj.report_kill(room.center)
				check(not obj.is_open(g.id), "kill gate %d stays shut one kill short" % g.id)
				check(obj.report_kill(room.center), "last kill counts")
			MegaSettings.GATE_DESTROY_SUPPORT:
				var sup := MegaDestructibleSupport.new()
				root.add_child(sup)
				sup.setup(g.id, Vector3(100, 1000, 100), 500.0, obj, StandardMaterial3D.new(), 1, 0)
				sup.take_damage(499.0)
				check(not obj.is_open(g.id), "support gate %d shut while the support stands" % g.id)
				sup.apply_damage(5.0)
				sup.queue_free()
		check(obj.is_open(g.id), "gate %d opens when its objective is done" % g.id)
	check(opened.size() == layout.gates.size(), "gate_opened fired once per gate (%d)" % opened.size())
	var saved := obj.get_state()
	var obj2 := MegaObjectives.new()
	root.add_child(obj2)
	obj2.setup(layout)
	obj2.set_state(saved)
	check(obj2.is_open(layout.gates[0].id), "objective state survives save / load")
	obj.queue_free()
	obj2.queue_free()


# -------------------------------------------------------------- streaming ----

func _frames_until(cond: Callable, max_frames: int) -> int:
	for i in max_frames:
		if cond.call():
			return i
		await process_frame
	return -1


func _streaming_checks() -> void:
	for mode in ["grid", "ring"]:
		section("streaming " + mode)
		var focus := Node3D.new()
		focus.name = "Focus"
		root.add_child(focus)
		var ms := MegaStructure.new()
		ms.settings = grid_settings() if mode == "grid" else ring_settings()
		ms.structure_seed = 42
		ms.print_map = mode == "grid"
		ms.log_chunks = false
		ms.frame_budget_ms = 12.0
		root.add_child(ms)
		ms.focus_path = ms.get_path_to(focus)
		focus.global_transform = ms.get_start_transform()
		var finished := [false]
		ms.initial_load_finished.connect(func() -> void: finished[0] = true)
		var t0 := Time.get_ticks_msec()
		var frames := await _frames_until(func() -> bool: return finished[0], 3000)
		check(frames >= 0, "initial load finishes")
		print("   initial load: %d frames, %d ms" % [frames, Time.get_ticks_msec() - t0])
		var layout := ms.layout
		check(ms.current_room == layout.start_room, "focus is in the start cavern (%d)" % ms.current_room)
		check(ms.is_room_loaded(layout.start_room), "start cavern loaded")
		check(ms.exterior != null, "exterior loaded")
		for lid in layout.rooms[layout.start_room].links:
			var l: MegaLinkData = layout.links[lid]
			check(ms.is_link_loaded(lid), "tube %d from the start loaded" % lid)
			if l.a >= 0 and l.gate_id < 0:
				check(ms.is_room_loaded(l.other(layout.start_room)), "neighbour cavern %d loaded" % l.other(layout.start_room))
		# Every loaded cavern is within reach.
		var reach := layout.rooms_within([layout.start_room], ms.unload_hops, ms.objectives.open_gates())
		for r in ms.loaded_rooms():
			check(reach.has(r), "loaded cavern %d is near the player" % r)
		# The physics bodies really block: ray from the start cavern into a wall.
		await physics_frame
		await physics_frame
		var space := ms.get_world_3d().direct_space_state
		var start := layout.rooms[layout.start_room]
		var q := PhysicsRayQueryParameters3D.create(ms.to_global(start.center), ms.to_global(start.center + Vector3.UP * start.half.y * 3.0))
		var hit := space.intersect_ray(q)
		check(not hit.is_empty(), "ceiling of the start cavern has collision")
		# Walk the main route: unload behind, load ahead (open gates on the way).
		for g in layout.gates:
			ms.objectives.open_gate(g.id)
		var far := layout.main_path[mini(layout.main_path.size() - 1, 3)]
		focus.global_position = ms.to_global(layout.rooms[far].center)
		var ok := await _frames_until(func() -> bool: return ms.current_room == far and not ms.busy() and ms.is_room_loaded(far), 3000)
		check(ok >= 0, "cavern %d loads when the focus flies there" % far)
		var dist := layout.rooms_within([far], 100, ms.objectives.open_gates())
		var too_far := 0
		for r in ms.loaded_rooms():
			if dist.get(r, 999) > ms.unload_hops:
				too_far += 1
		check(too_far == 0, "caverns more than %d tubes away are freed (%d left over)" % [ms.unload_hops, too_far])
		# Tubes from a loaded cavern to an unloaded one keep their caps showing.
		var caps_wrong := 0
		for key in ms.loaded_keys():
			if not (key as String).begins_with("l"):
				continue
			var lid := int((key as String).substr(1))
			var l: MegaLinkData = layout.links[lid]
			var chunk: MegaChunk = ms.get_node_or_null("Tube_%d" % lid)
			if chunk == null:
				continue
			for end in [0, 1]:
				var room_id := l.a if end == 0 else l.b
				if room_id < 0 or not chunk.caps.has(end):
					continue
				if (chunk.caps[end] as Node3D).visible == ms.is_room_loaded(room_id):
					caps_wrong += 1
		check(caps_wrong == 0, "tube end caps show only where the cavern is not loaded (%d wrong)" % caps_wrong)
		# Gates shut route checking.
		var route := ms.get_route(ms.to_global(layout.rooms[layout.start_room].center), ms.to_global(layout.rooms[layout.core_room].center))
		check(route.size() > 2, "get_route returns a path (%d points)" % route.size())
		check(ms.progress_text().contains("seed 42"), "progress_text works")
		ms.queue_free()
		focus.queue_free()
		await process_frame
		await process_frame
	# Gate nodes open in place.
	section("gate nodes")
	var focus2 := Node3D.new()
	root.add_child(focus2)
	var ms2 := MegaStructure.new()
	ms2.settings = MegaSettings.new()
	ms2.structure_seed = 42
	ms2.print_map = false
	ms2.log_chunks = false
	ms2.frame_budget_ms = 12.0
	root.add_child(ms2)
	ms2.focus_path = ms2.get_path_to(focus2)
	var g0: Dictionary = ms2.layout.gates[0]
	var glink: MegaLinkData = ms2.layout.links[g0.links[0]]
	focus2.global_position = ms2.to_global(glink.path[glink.path.size() / 2])
	var got := await _frames_until(func() -> bool: return ms2.is_link_loaded(glink.id) and not ms2.busy(), 3000)
	check(got >= 0, "gated tube loads")
	var gate: MegaGate = null
	for n in ms2.find_children("Gate*", "MegaGate", true, false):
		if (n as MegaGate).gate_id == g0.id:
			gate = n
	check(gate != null and not gate.is_open, "placeholder gate is shut")
	ms2.objectives.open_gate(g0.id)
	check(gate != null and gate.is_open, "placeholder gate opens when its objective is done")
	ms2.queue_free()
	focus2.queue_free()
	await process_frame


# ----------------------------------------------------------------- jitter ----

func _jitter_checks() -> void:
	section("anti z-fighting")
	var s0 := MegaSettings.new()
	s0.jitter_position = 0.0
	s0.jitter_scale = 0.0
	var s1 := MegaSettings.new()
	var l0 := MegaLayout.generate(s0, 42)
	var l1 := MegaLayout.generate(s1, 42)
	check(l0.fingerprint() == l1.fingerprint(), "jitter does not change the plan")
	var room0 := MegaRoomBuilder.build(l0.rooms[0], l0, true)
	var room1 := MegaRoomBuilder.build(l1.rooms[0], l1, true)
	check(room0.count() == room1.count(), "same parts with and without jitter")
	var moved := 0
	var worst := 0.0
	var bound := s1.jitter_position * sqrt(3.0) + 0.001
	for cat in MegaPieces.CAT_COUNT:
		for i in room0.xforms[cat].size():
			var a: Transform3D = room0.xforms[cat][i]
			var b: Transform3D = room1.xforms[cat][i]
			var d := a.origin.distance_to(b.origin)
			worst = maxf(worst, d)
			if d > 0.0001:
				moved += 1
			var grow := b.basis.x.length() / maxf(a.basis.x.length(), 0.0001)
			check(grow >= 0.99999 and grow <= 1.0 + s1.jitter_scale + 0.00001, "growth within jitter_scale")
			if cat == MegaPieces.Cat.CABLE:
				check(d < 0.0001, "cables are not jittered")
	check(moved > room0.count() / 2, "most parts are nudged (%d of %d)" % [moved, room0.count()])
	check(worst <= bound, "nudges stay within jitter_position (worst %.3f m)" % worst)
	check(MegaRoomBuilder.build(l1.rooms[0], l1, true).xforms[0][5] == room1.xforms[0][5], "jitter is seeded")
	# Straight tube panels no longer overlap their neighbours.
	var straight: MegaLinkData = null
	for l in l0.links:
		if l.straight and l.path.size() > 3:
			straight = l
			break
	if straight != null:
		var tp := MegaLinkBuilder.build(straight, l0)
		var seg := straight.path[0].distance_to(straight.path[1])
		var panel: Transform3D = tp.xforms[MegaPieces.Cat.TUBE][0]
		check(absf(panel.basis.y.length() - seg) < 0.01, "straight tube panels are exactly one segment long")
	print("   worst nudge %.2f m, %d of %d parts moved" % [worst, moved, room0.count()])


# ---------------------------------------------------------- editor preview ----

func _preview_checks() -> void:
	for scope in [MegaStructure.PreviewScope.START_AREA, MegaStructure.PreviewScope.EVERYTHING]:
		section("editor preview " + MegaStructure.PreviewScope.keys()[scope])
		var ms := MegaStructure.new()
		ms.settings = MegaSettings.new()
		ms.structure_seed = 42
		ms.generate_on_ready = false
		ms.print_map = false
		ms.preview_scope = scope
		root.add_child(ms)
		ms.editor_generate()
		var frames := await _frames_until(func() -> bool: return not ms._editor_mode, 3000)
		check(frames >= 0, "preview finishes")
		var layout := ms.layout
		if scope == MegaStructure.PreviewScope.EVERYTHING:
			check(ms.loaded_rooms().size() == layout.rooms.size(), "every cavern built (%d of %d)" % [ms.loaded_rooms().size(), layout.rooms.size()])
			var links := 0
			for k in ms.loaded_keys():
				if (k as String).begins_with("l"):
					links += 1
			check(links == layout.links.size(), "every tube built")
			var caps_showing := 0
			for c in ms.find_children("Cap*", "MeshInstance3D", true, false):
				if (c as Node3D).visible:
					caps_showing += 1
			check(caps_showing == 0, "no end caps show when everything is built (%d)" % caps_showing)
		else:
			check(ms.is_room_loaded(layout.start_room), "start cavern built")
			check(ms.loaded_rooms().size() < layout.rooms.size(), "only the start area built")
		check(ms.exterior == null, "no exterior unless asked")
		var owned := 0
		for n in ms.find_children("*", "", true, false):
			if n.owner != null:
				owned += 1
		check(owned == 0, "preview nodes have no owner, so they are never saved (%d owned)" % owned)
		ms._process(0.016)
		check(ms.current_room == -1, "preview does not stream around a camera")
		ms.editor_clear()
		await process_frame
		check(ms.loaded_keys().is_empty() and ms.get_child_count() == 0, "clear removes the preview")
		ms.queue_free()
		await process_frame


# ------------------------------------------- saves, custom scenes, kills ----

## Packs a one-node scene, optionally with a script, to stand in for a user's part.
func _scene_of(node: Node, source: String = "") -> PackedScene:
	if source != "":
		var script := GDScript.new()
		script.source_code = source
		script.reload()
		node.set_script(script)
	var scene := PackedScene.new()
	scene.pack(node)
	node.free()
	return scene


func _find_named(ms: MegaStructure, pattern: String) -> Array:
	return ms.find_children(pattern, "", true, false).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion())


func _gate_of_type(layout: MegaLayout, type: int) -> Dictionary:
	for g in layout.gates:
		if g.type == type:
			return g
	return {}


func _save_checks() -> void:
	var s := MegaSettings.new()
	s.gate_count = 3
	var sd := -1
	for i in range(1, 60):
		var types := {}
		for g in MegaLayout.generate(s, i).gates:
			types[g.type] = true
		if types.size() == 3:
			sd = i
			break
	check(sd > 0, "found a seed with all three gate types")
	for custom in [false, true]:
		section("saves and kills, " + ("custom scenes" if custom else "placeholders"))
		var ms := MegaStructure.new()
		ms.settings = s
		ms.structure_seed = sd
		ms.generate_on_ready = false
		ms.print_map = false
		ms.log_chunks = false
		if custom:
			ms.parts = MegaPartSet.new()
			ms.parts.support_scene = _scene_of(StaticBody3D.new(), "extends StaticBody3D\nsignal destroyed\n")
			ms.parts.gate_scenes.append(_scene_of(Node3D.new()))  # no set_open: removed when it opens
			ms.parts.key_pickup_scene = _scene_of(Area3D.new())
		root.add_child(ms)
		# Away from the origin and turned, so world and local positions differ.
		ms.global_transform = Transform3D(Basis(Vector3.UP, 0.7), Vector3(50000, 3000, -20000))
		ms.editor_generate()
		await _frames_until(func() -> bool: return not ms._editor_mode, 3000)
		var g_key := _gate_of_type(ms.layout, MegaSettings.GATE_KEY_ITEMS)
		var g_kill := _gate_of_type(ms.layout, MegaSettings.GATE_KILL_COUNT)
		var g_sup := _gate_of_type(ms.layout, MegaSettings.GATE_DESTROY_SUPPORT)
		var keys := "Key_%d_*" % g_key.id
		var support := "Support_%d" % g_sup.id
		var fresh := ms.get_state()
		check(_find_named(ms, keys).size() == g_key.required, "all key items present at the start")
		check(_find_named(ms, support).size() == 1, "support present at the start")

		# Kills take world positions on both the structure and the objectives.
		var kill_at := ms.to_global(ms.layout.rooms[g_kill.key_room].center)
		check(ms.report_kill(kill_at), "structure.report_kill counts a world position")
		check(ms.objectives.report_kill(kill_at), "objectives.report_kill counts a world position")
		check(ms.objectives.progress_of(g_kill.id) == 2, "both kills counted once")

		# Destroy the support, then unload and reload its cavern.
		var node: Node = _find_named(ms, support)[0]
		if custom:
			node.emit_signal("destroyed")
		else:
			node.call("take_damage", 1.0e9)
		check(ms.objectives.is_open(g_sup.id), "support gate opened")
		ms.objectives.collect_key(g_key.id, 0)
		var room_key := "r%d" % g_sup.key_room
		ms._free_chunk(room_key)
		await process_frame
		ms._request(room_key, 0)
		await _frames_until(func() -> bool: return ms.is_room_loaded(g_sup.key_room), 3000)
		if custom:
			check(_find_named(ms, support).is_empty(), "destroyed custom support stays gone after a reload")
		else:
			var again := _find_named(ms, support)
			check(again.size() == 1 and again[0].hp == 0.0, "destroyed placeholder support reloads as stumps")
		var later := ms.get_state()

		# Load the fresh save: everything goes back, in the caverns already on screen.
		ms.set_state(fresh)
		await process_frame
		check(not ms.objectives.is_open(g_sup.id), "loading an earlier save shuts the gate in the tracker")
		var gates := _find_named(ms, "Gate%d" % g_sup.id)
		check(gates.size() >= 1, "gate nodes are back (%d)" % gates.size())
		if not custom:
			for gate in gates:
				check(not gate.is_open, "gate door is shut again")
		check(_find_named(ms, keys).size() == g_key.required, "all key items are back")
		var sup := _find_named(ms, support)
		check(sup.size() == 1 and (custom or sup[0].hp > 0.0), "support stands again")
		check(ms.get_route(ms.to_global(ms.layout.rooms[ms.layout.start_room].center),
				ms.to_global(ms.layout.rooms[ms.layout.core_room].center)).is_empty(), "AI routes are shut again")

		# Load the later save, after a trip through JSON as a save file would do.
		ms.set_state(JSON.parse_string(JSON.stringify(later)))
		await process_frame
		check(ms.objectives.is_open(g_sup.id), "loading a later save opens the gate")
		check(not ms.objectives.is_open(g_kill.id), "gates not opened in the save stay shut")
		check(ms.objectives.progress_of(g_kill.id) == 2, "kill progress restored")
		check(ms.objectives.is_key_collected(g_key.id, 0), "collected key restored")
		check(_find_named(ms, "Key_%d_0" % g_key.id).is_empty(), "a key collected in the save is gone from the cavern")
		if custom:
			check(_find_named(ms, support).is_empty(), "a support destroyed in the save is gone from the cavern")
			check(_find_named(ms, "Gate%d" % g_sup.id).is_empty(), "an opened custom gate is gone")
		else:
			check(_find_named(ms, support)[0].hp == 0.0, "a support destroyed in the save is broken")
			for gate in _find_named(ms, "Gate%d" % g_sup.id):
				check(gate.is_open, "gate door is open")
		ms.queue_free()
		await process_frame
