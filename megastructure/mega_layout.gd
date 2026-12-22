@tool
class_name MegaLayout
extends RefCounted
## The seeded plan of the megastructure: which caverns exist, how tubes join
## them, where the gates are and which cavern holds each gate's objective.
##
## Pure data and maths. The same settings + seed always give the same plan, and
## nothing here touches the scene tree, so it is cheap to make (a few ms) even
## for structures tens of kilometres across.

const ROUTE_LINK_BASE := 1000000
const ROUTE_LINK_STRIDE := 1000

var settings: MegaSettings
var layout_seed: int = 0
var rooms: Array[MegaRoomData] = []
var links: Array[MegaLinkData] = []
var start_room: int = -1
var core_room: int = -1
var entrance_link: int = -1
## Direction pointing out of the structure at the entrance.
var entrance_dir: Vector3 = Vector3.RIGHT
## Each gate: { id, links: PackedInt32Array, type, key_room, required }
var gates: Array = []
## Cavern ids from the entrance to the core along the shortest route.
var main_path: PackedInt32Array = PackedInt32Array()
## Outer shell box.
var hull: AABB = AABB()
## Grid dungeon only: Vector3i cell -> one map character.
var grid_map: Dictionary = {}
## Grid dungeon only: "x,y,z|x,y,z" for each pair of cells joined by a tube.
var grid_open: Dictionary = {}

var _nodes: Array = []
var _cand: Array = []
var _start: int = 0
var _core: int = 0


static func generate(p_settings: MegaSettings, p_seed: int) -> MegaLayout:
	var layout := MegaLayout.new()
	layout.settings = p_settings
	layout.layout_seed = p_seed
	layout._build()
	return layout


static func mix_seed(a: int, b: int) -> int:
	var h: int = (a * 73856093) ^ (b * 19349663) ^ 0x5bd1e995
	h = (h ^ (h >> 15)) * 0x2c1b3c6d
	h = (h ^ (h >> 12)) * 0x297a2d39
	return (h ^ (h >> 15)) & 0x7fffffff


# ---------------------------------------------------------------- build ----

func _build() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = mix_seed(layout_seed, 101)
	if settings.layout_mode == MegaSettings.LayoutMode.RING_MAZE:
		_ring_candidates(rng)
	else:
		_grid_candidates(rng)
	var temp_links := _carve(rng)
	_make_rooms_and_links(temp_links, rng)
	_place_ports()
	for link in links:
		_build_path(link, rng)
	_compute_hull()
	_add_entrance()
	_compute_depths()
	_place_gates(rng)
	_assign_kinds(rng)
	_nodes.clear()
	_cand.clear()


func _cell_center(c: Vector3i, g: Vector3i, pitch: Vector3) -> Vector3:
	return (Vector3(c) - (Vector3(g) - Vector3.ONE) * 0.5) * pitch


func _grid_candidates(rng: RandomNumberGenerator) -> void:
	var s := settings
	var cav := s.cav()
	var gap := s.gap()
	var pitch := cav + Vector3.ONE * gap
	var g := Vector3i(maxi(s.grid_size.x, 1), maxi(s.grid_size.y, 1), maxi(s.grid_size.z, 1))
	var cc := Vector3i(clampi(s.core_cells.x, 1, g.x), clampi(s.core_cells.y, 1, g.y), clampi(s.core_cells.z, 1, g.z))
	var c0 := Vector3i((g.x - cc.x) / 2, (g.y - cc.y) / 2, (g.z - cc.z) / 2)
	var cell_node: Dictionary = {}
	# Node 0 is the core block.
	var core_center := _cell_center(c0, g, pitch) + (Vector3(cc) - Vector3.ONE) * 0.5 * pitch
	var core_half := (Vector3(cc) * pitch - Vector3.ONE * gap) * 0.5
	_nodes.append({"center": core_center, "half": core_half, "yaw": 0.0, "cell": c0})
	_core = 0
	for x in g.x:
		for y in g.y:
			for z in g.z:
				var c := Vector3i(x, y, z)
				var in_core := x >= c0.x and x < c0.x + cc.x and y >= c0.y and y < c0.y + cc.y \
						and z >= c0.z and z < c0.z + cc.z
				if in_core:
					cell_node[c] = 0
					continue
				var shrink := Vector3(1.0 - s.size_variation * rng.randf(),
						1.0 - s.size_variation * rng.randf(), 1.0 - s.size_variation * rng.randf())
				cell_node[c] = _nodes.size()
				_nodes.append({"center": _cell_center(c, g, pitch), "half": cav * 0.5 * shrink,
						"yaw": 0.0, "cell": c})
	var dirs: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, 0, 1)]
	for x in g.x:
		for y in g.y:
			for z in g.z:
				var c := Vector3i(x, y, z)
				for d in dirs:
					var nb: Vector3i = c + d
					if nb.x >= g.x or nb.y >= g.y or nb.z >= g.z:
						continue
					var ni: int = cell_node[c]
					var nj: int = cell_node[nb]
					if ni == nj:
						continue
					var w := 1.0
					if d.y != 0:
						w = maxf(s.vertical_bias, 0.02)
					_cand.append({"i": ni, "j": nj, "w": w,
							"aim_i": _cell_center(nb, g, pitch), "aim_j": _cell_center(c, g, pitch),
							"ci": c, "cj": nb})
	# Entrance: a side cell far from the core.
	var options: Array = []
	for c in cell_node:
		if cell_node[c] == 0:
			continue
		var cell: Vector3i = c
		if cell.x == 0 or cell.x == g.x - 1 or cell.z == 0 or cell.z == g.z - 1:
			options.append(cell)
	if options.is_empty():
		_start = 0
		entrance_dir = Vector3.RIGHT
		return
	options.sort_custom(func(p: Vector3i, q: Vector3i) -> bool:
		var dp := _cell_center(p, g, pitch).distance_squared_to(core_center)
		var dq := _cell_center(q, g, pitch).distance_squared_to(core_center)
		if is_equal_approx(dp, dq):
			return p < q
		return dp > dq)
	var top := maxi(1, options.size() / 3)
	var pick: Vector3i = options[rng.randi_range(0, top - 1)]
	_start = cell_node[pick]
	var outs: Array[Vector3] = []
	if pick.x == 0:
		outs.append(Vector3.LEFT)
	if pick.x == g.x - 1:
		outs.append(Vector3.RIGHT)
	if pick.z == 0:
		outs.append(Vector3.FORWARD)
	if pick.z == g.z - 1:
		outs.append(Vector3.BACK)
	entrance_dir = outs[rng.randi_range(0, outs.size() - 1)]


func _ring_candidates(rng: RandomNumberGenerator) -> void:
	var s := settings
	var cav := s.cav()
	var gap := s.gap()
	var base := maxi(s.ring_base_count, 3)
	var core_half := cav * 0.5 * Vector3(s.core_scale, maxf(1.0, s.core_scale * 0.6), s.core_scale)
	_nodes.append({"center": Vector3.ZERO, "half": core_half, "yaw": 0.0, "cell": Vector3i.ZERO})
	_core = 0
	var slot := cav.x + gap * 0.5
	var r1 := maxf(maxf(core_half.x, core_half.z) * 1.42 + gap * 0.7 + cav.z * 0.5, base * slot / TAU)
	var ring_first: Array[int] = []
	var ring_count: Array[int] = []
	for k in range(1, s.rings + 1):
		var n := base * k
		var radius := maxf(r1 + (k - 1) * (cav.z + gap), n * slot / TAU)
		ring_first.append(_nodes.size())
		ring_count.append(n)
		for j in n:
			var ang := TAU * float(j) / float(n)
			var dir := Vector3(sin(ang), 0.0, cos(ang))
			var shrink := Vector3(1.0 - s.size_variation * rng.randf(),
					1.0 - s.size_variation * rng.randf(), 1.0 - s.size_variation * rng.randf())
			var y := rng.randf_range(-1.0, 1.0) * s.ring_height_jitter * s.master_scale
			_nodes.append({"center": dir * radius + Vector3(0.0, y, 0.0), "half": cav * 0.5 * shrink,
					"yaw": ang, "cell": Vector3i(k, 0, j), "dir": dir})
	for k in s.rings:
		var n: int = ring_count[k]
		var first: int = ring_first[k]
		for j in n:
			var me := first + j
			if n > 2:
				var nxt := first + (j + 1) % n
				_cand.append({"i": me, "j": nxt, "w": 1.0, "aim_i": _nodes[nxt].center,
						"aim_j": _nodes[me].center, "ci": Vector3i.ZERO, "cj": Vector3i.ZERO})
			var inner := 0
			var w := 0.45
			if k > 0:
				var n_in: int = ring_count[k - 1]
				inner = ring_first[k - 1] + posmod(int(round(float(j) / float(n) * float(n_in))), n_in)
				w = 0.8
			_cand.append({"i": me, "j": inner, "w": w, "aim_i": _nodes[inner].center,
					"aim_j": _nodes[me].center, "ci": Vector3i.ZERO, "cj": Vector3i.ZERO})
	# Entrance: an outer-ring cavern that faces straight out along X or Z.
	var outer_first: int = ring_first[s.rings - 1]
	var options: Array[int] = []
	for j in ring_count[s.rings - 1]:
		var d: Vector3 = _nodes[outer_first + j].dir
		if absf(d.x) > 0.9995 or absf(d.z) > 0.9995:
			options.append(outer_first + j)
	if options.is_empty():
		options.append(outer_first)
	_start = options[rng.randi_range(0, options.size() - 1)]
	var sd: Vector3 = _nodes[_start].dir
	entrance_dir = Vector3(round(sd.x), 0.0, round(sd.z)).normalized()


## Growing-tree maze over the candidate graph, then prune, add loops and turn
## some two-exit caverns into bare tubes.
func _carve(rng: RandomNumberGenerator) -> Array:
	var s := settings
	var n := _nodes.size()
	var adj: Array = []
	for i in n:
		adj.append([])
	for ci in _cand.size():
		adj[_cand[ci].i].append(ci)
		adj[_cand[ci].j].append(ci)
	var in_tree := PackedByteArray()
	in_tree.resize(n)
	var used: Dictionary = {}
	var active: Array[int] = [_start]
	in_tree[_start] = 1
	while not active.is_empty():
		var idx := active.size() - 1
		if rng.randf() < s.branchiness:
			idx = rng.randi_range(0, active.size() - 1)
		var node: int = active[idx]
		var options: Array[int] = []
		var total := 0.0
		for ci in adj[node]:
			var c: Dictionary = _cand[ci]
			var o: int = c.j if c.i == node else c.i
			if in_tree[o] == 0:
				options.append(ci)
				total += c.w
		if options.is_empty():
			active.remove_at(idx)
			continue
		var pick := rng.randf() * total
		var chosen: int = options[options.size() - 1]
		for ci in options:
			pick -= _cand[ci].w
			if pick <= 0.0:
				chosen = ci
				break
		used[chosen] = true
		var c2: Dictionary = _cand[chosen]
		var o2: int = c2.j if c2.i == node else c2.i
		in_tree[o2] = 1
		active.append(o2)
	# Prune dead-end leaves until the fill target is met. Never disconnects.
	var deg := PackedInt32Array()
	deg.resize(n)
	var alive := PackedByteArray()
	alive.resize(n)
	alive.fill(1)
	for ci in used:
		deg[_cand[ci].i] += 1
		deg[_cand[ci].j] += 1
	var count := n
	var target := maxi(2, int(round(s.fill * n)))
	while count > target:
		var leaves: Array[int] = []
		for i in n:
			if alive[i] == 1 and deg[i] == 1 and i != _start and i != _core:
				leaves.append(i)
		if leaves.is_empty():
			break
		var leaf: int = leaves[rng.randi_range(0, leaves.size() - 1)]
		for ci in adj[leaf]:
			if used.has(ci):
				used.erase(ci)
				deg[_cand[ci].i] -= 1
				deg[_cand[ci].j] -= 1
				break
		alive[leaf] = 0
		count -= 1
	# Extra connections so there is more than one way round.
	for ci in _cand.size():
		if used.has(ci):
			continue
		var c: Dictionary = _cand[ci]
		if alive[c.i] == 1 and alive[c.j] == 1 and rng.randf() < s.loop_chance:
			used[ci] = true
	var keys: Array = used.keys()
	keys.sort()
	var tl: Array = []
	for ci in keys:
		var c: Dictionary = _cand[ci]
		tl.append({"a": c.i, "b": c.j, "via": [], "aim_a": c.aim_i, "aim_b": c.aim_j,
				"cells": [c.ci, c.cj], "alive": true})
	# Passages: a two-exit cavern becomes a tube that crosses its cell.
	var order: Array[int] = []
	for i in n:
		order.append(i)
	for i in range(n - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: int = order[i]
		order[i] = order[j]
		order[j] = tmp
	for node in order:
		if alive[node] == 0 or node == _start or node == _core:
			continue
		if rng.randf() >= s.passage_chance:
			continue
		var mine: Array[int] = []
		for li in tl.size():
			if tl[li].alive and (tl[li].a == node or tl[li].b == node):
				mine.append(li)
		if mine.size() != 2:
			continue
		var l1: Dictionary = tl[mine[0]]
		var l2: Dictionary = tl[mine[1]]
		var x: int = l1.b if l1.a == node else l1.a
		var y: int = l2.b if l2.a == node else l2.a
		if x == y:
			continue
		var via1: Array = l1.via.duplicate()
		var cells1: Array = l1.cells.duplicate()
		var aim_x: Vector3 = l1.aim_a
		if l1.a == node:
			via1.reverse()
			cells1.reverse()
			aim_x = l1.aim_b
		var via2: Array = l2.via.duplicate()
		var cells2: Array = l2.cells.duplicate()
		var aim_y: Vector3 = l2.aim_b
		if l2.b == node:
			via2.reverse()
			cells2.reverse()
			aim_y = l2.aim_a
		l1.alive = false
		l2.alive = false
		alive[node] = 0
		tl.append({"a": x, "b": y, "via": via1 + [node] + via2, "aim_a": aim_x, "aim_b": aim_y,
				"cells": cells1 + cells2, "alive": true})
	var out: Array = []
	for l in tl:
		if l.alive:
			out.append(l)
	return out


func _make_rooms_and_links(temp_links: Array, rng: RandomNumberGenerator) -> void:
	var s := settings
	var is_grid := s.layout_mode == MegaSettings.LayoutMode.GRID_DUNGEON
	var used_nodes: Dictionary = {_start: true, _core: true}
	for l in temp_links:
		used_nodes[l.a] = true
		used_nodes[l.b] = true
	var ids: Array = used_nodes.keys()
	ids.sort()
	var node_room: Dictionary = {}
	for ni in ids:
		var nd: Dictionary = _nodes[ni]
		var room := MegaRoomData.new()
		room.id = rooms.size()
		room.center = nd.center
		room.half = nd.half
		room.set_yaw(nd.yaw)
		room.room_seed = mix_seed(layout_seed, 7000 + ni)
		room.theme = mix_seed(layout_seed, 9000 + ni) % 9973
		node_room[ni] = room.id
		rooms.append(room)
		if is_grid:
			grid_map[nd.cell] = "o"
	start_room = node_room[_start]
	core_room = node_room[_core]
	var wander := (s.cav() + Vector3.ONE * s.gap()) * 0.5 - Vector3.ONE * s.radius() * 2.6
	wander = Vector3(maxf(wander.x, 0.0), maxf(wander.y, 0.0), maxf(wander.z, 0.0)) * s.wind_amount
	for l in temp_links:
		var link := MegaLinkData.new()
		link.id = links.size()
		link.a = node_room[l.a]
		link.b = node_room[l.b]
		link.radius = s.radius()
		link.link_seed = mix_seed(layout_seed, 50000 + link.id)
		link.winding = rng.randf() < s.winding_chance
		for ni in l.via:
			var p: Vector3 = _nodes[ni].center
			if link.winding:
				p += Vector3(rng.randf_range(-1, 1) * wander.x, rng.randf_range(-1, 1) * wander.y,
						rng.randf_range(-1, 1) * wander.z)
			link.via.append(p)
			if is_grid:
				grid_map[_nodes[ni].cell] = "="
		link.set_meta("aim_a", l.aim_a)
		link.set_meta("aim_b", l.aim_b)
		links.append(link)
		rooms[link.a].links.append(link.id)
		rooms[link.b].links.append(link.id)
		if is_grid:
			var cells: Array = l.cells
			for k in range(0, cells.size() - 1, 2):
				grid_open[_pair_key(cells[k], cells[k + 1])] = true


static func _pair_key(p: Vector3i, q: Vector3i) -> String:
	if q < p:
		var t := p
		p = q
		q = t
	return "%d,%d,%d|%d,%d,%d" % [p.x, p.y, p.z, q.x, q.y, q.z]


## Where on a cavern's walls an opening goes, given the point the tube heads to.
func _port_for(room: MegaRoomData, link_id: int, aim: Vector3, r: float) -> Dictionary:
	var tile := settings.tile()
	var d := room.to_local(aim)
	var best := 0
	var best_v := -1.0
	for ax in 3:
		var q := absf(d[ax]) / room.half[ax]
		if q > best_v:
			best_v = q
			best = ax
	var sgn := 1.0 if d[best] >= 0.0 else -1.0
	var p := d * (room.half[best] / maxf(absf(d[best]), 0.001))
	p[best] = sgn * room.half[best]
	var margin := r + tile * 1.6
	for ax in 3:
		if ax != best:
			var lim := maxf(room.half[ax] - margin, 0.0)
			p[ax] = clampf(p[ax], -lim, lim)
	return {"link": link_id, "wall": best * 2 + (0 if sgn > 0.0 else 1), "local": p, "radius": r}


func _place_ports() -> void:
	var tile := settings.tile()
	for link in links:
		var aim_a: Vector3 = link.get_meta("aim_a")
		var aim_b: Vector3 = link.get_meta("aim_b")
		if not link.via.is_empty():
			# The first / last empty cell centre is already what the aims point at
			# in the grid; in the ring maze aim at the passage itself.
			if settings.layout_mode == MegaSettings.LayoutMode.RING_MAZE:
				aim_a = link.via[0]
				aim_b = link.via[link.via.size() - 1]
		rooms[link.a].ports.append(_port_for(rooms[link.a], link.id, aim_a, link.radius))
		rooms[link.b].ports.append(_port_for(rooms[link.b], link.id, aim_b, link.radius))
	# Keep openings on the same wall apart.
	for room in rooms:
		_separate_ports(room, tile)
	for room in rooms:
		for port in room.ports:
			var link: MegaLinkData = links[port.link]
			var axis: int = port.wall >> 1
			var n := Vector3.ZERO
			n[axis] = 1.0 if (port.wall & 1) == 0 else -1.0
			var world := room.to_world(port.local)
			var normal := (room.basis * n).normalized()
			if link.a == room.id:
				link.port_a = world
				link.normal_a = normal
			else:
				link.port_b = world
				link.normal_b = normal


func _separate_ports(room: MegaRoomData, tile: float) -> void:
	for wall in 6:
		var mine: Array = []
		for port in room.ports:
			if port.wall == wall:
				mine.append(port)
		if mine.size() < 2:
			continue
		var axis: int = wall >> 1
		for iteration in 8:
			var moved := false
			for i in mine.size():
				for j in range(i + 1, mine.size()):
					var pi: Vector3 = mine[i].local
					var pj: Vector3 = mine[j].local
					var need: float = mine[i].radius + mine[j].radius + tile * 3.0
					var delta := pj - pi
					delta[axis] = 0.0
					var dist := delta.length()
					if dist >= need:
						continue
					if dist < 0.01:
						delta = Vector3.ZERO
						delta[(axis + 1) % 3] = 1.0
						dist = 1.0
					var push := delta / dist * (need - dist) * 0.5
					mine[i].local = pi - push
					mine[j].local = pj + push
					moved = true
			for port in mine:
				var margin: float = port.radius + tile * 1.6
				var p: Vector3 = port.local
				for ax in 3:
					if ax != axis:
						var lim := maxf(room.half[ax] - margin, 0.0)
						p[ax] = clampf(p[ax], -lim, lim)
				port.local = p
			if not moved:
				break


func _build_path(link: MegaLinkData, rng: RandomNumberGenerator) -> void:
	var r := link.radius
	var pa := link.port_a
	var pb := link.port_b
	var direct := pb - pa
	var dist := direct.length()
	var seg := maxf(r * settings.tube_segment, 1.0)
	var dn := direct / maxf(dist, 0.001)
	var aligned := link.via.is_empty() and link.normal_a.dot(dn) > 0.9995 and link.normal_b.dot(-dn) > 0.9995
	var stub := minf(r * 1.6, dist * 0.3)
	var sa := pa + link.normal_a * stub
	var sb := pb + link.normal_b * stub
	var ctrl: Array[Vector3] = [pa, sa]
	if link.via.is_empty():
		var span := sb - sa
		var span_len := span.length()
		if link.winding and span_len > r * 5.0:
			var sd := span / span_len
			var side := sd.cross(Vector3.UP)
			if side.length() < 0.1:
				side = sd.cross(Vector3.RIGHT)
			side = side.normalized()
			var up2 := side.cross(sd)
			var amp := minf(span_len / 7.0, r * 1.6) * settings.wind_amount
			var ang := rng.randf() * TAU
			var off := (side * cos(ang) + up2 * sin(ang)) * amp
			ctrl.append(sa + span * 0.33 + off)
			ctrl.append(sa + span * 0.67 - off)
		else:
			link.winding = false
	else:
		for p in link.via:
			ctrl.append(p)
	ctrl.append(sb)
	ctrl.append(pb)
	link.straight = aligned and not link.winding
	var dense := PackedVector3Array()
	if link.straight:
		dense.append(pa)
		dense.append(pb)
	else:
		dense = _catmull(ctrl)
	link.path = _resample(dense, seg)
	link.length = 0.0
	for i in range(link.path.size() - 1):
		link.length += link.path[i].distance_to(link.path[i + 1])


static func _catmull(ctrl: Array[Vector3]) -> PackedVector3Array:
	var pts: Array[Vector3] = []
	for p in ctrl:
		if pts.is_empty() or pts[pts.size() - 1].distance_to(p) > 0.5:
			pts.append(p)
	var out := PackedVector3Array()
	if pts.size() < 2:
		out.append(ctrl[0])
		out.append(ctrl[ctrl.size() - 1])
		return out
	var n := pts.size()
	for i in range(n - 1):
		var p1 := pts[i]
		var p2 := pts[i + 1]
		var p0 := pts[i - 1] if i > 0 else p1 * 2.0 - p2
		var p3 := pts[i + 2] if i + 2 < n else p2 * 2.0 - p1
		var t0 := 0.0
		var t1 := t0 + sqrt(maxf(p0.distance_to(p1), 0.001))
		var t2 := t1 + sqrt(maxf(p1.distance_to(p2), 0.001))
		var t3 := t2 + sqrt(maxf(p2.distance_to(p3), 0.001))
		var steps := 14
		for k in steps:
			var t := lerpf(t1, t2, float(k) / float(steps))
			var a1 := p0 * ((t1 - t) / (t1 - t0)) + p1 * ((t - t0) / (t1 - t0))
			var a2 := p1 * ((t2 - t) / (t2 - t1)) + p2 * ((t - t1) / (t2 - t1))
			var a3 := p2 * ((t3 - t) / (t3 - t2)) + p3 * ((t - t2) / (t3 - t2))
			var b1 := a1 * ((t2 - t) / (t2 - t0)) + a2 * ((t - t0) / (t2 - t0))
			var b2 := a2 * ((t3 - t) / (t3 - t1)) + a3 * ((t - t1) / (t3 - t1))
			out.append(b1 * ((t2 - t) / (t2 - t1)) + b2 * ((t - t1) / (t2 - t1)))
	out.append(pts[n - 1])
	return out


static func _resample(dense: PackedVector3Array, seg: float) -> PackedVector3Array:
	var total := 0.0
	for i in range(dense.size() - 1):
		total += dense[i].distance_to(dense[i + 1])
	var count := maxi(1, int(round(total / seg)))
	var step := total / float(count)
	var out := PackedVector3Array()
	out.append(dense[0])
	var acc := 0.0
	var next := step
	for i in range(dense.size() - 1):
		var d := dense[i].distance_to(dense[i + 1])
		while next <= acc + d + 0.0001 and out.size() < count:
			out.append(dense[i].lerp(dense[i + 1], clampf((next - acc) / maxf(d, 0.0001), 0.0, 1.0)))
			next += step
		acc += d
	out.append(dense[dense.size() - 1])
	return out


func _compute_hull() -> void:
	var box := rooms[0].world_aabb()
	for room in rooms:
		box = box.merge(room.world_aabb())
	for link in links:
		var rr := Vector3.ONE * link.radius * 1.6
		for p in link.path:
			box = box.merge(AABB(p - rr, rr * 2.0))
	hull = box.grow(settings.gap() * 0.5 + settings.tile())


func _add_entrance() -> void:
	var room := rooms[start_room]
	var link := MegaLinkData.new()
	link.id = links.size()
	link.a = -1
	link.b = start_room
	link.radius = settings.radius()
	link.link_seed = mix_seed(layout_seed, 50000 + link.id)
	var port := _port_for(room, link.id, room.center + entrance_dir * 1.0e6, link.radius)
	# Do not share a wall position with an existing opening.
	room.ports.append(port)
	_separate_ports(room, settings.tile())
	link.port_b = room.to_world(port.local)
	link.normal_b = entrance_dir
	# Distance from the opening to the hull face along the entrance direction.
	var far := hull.position + hull.size
	var t := 0.0
	for ax in 3:
		if entrance_dir[ax] > 0.5:
			t = far[ax] - link.port_b[ax]
		elif entrance_dir[ax] < -0.5:
			t = link.port_b[ax] - hull.position[ax]
	link.port_a = link.port_b + entrance_dir * (t + link.radius * 0.4)
	link.normal_a = -entrance_dir
	var dense := PackedVector3Array([link.port_a, link.port_b])
	link.path = _resample(dense, maxf(link.radius * settings.tube_segment, 1.0))
	link.length = link.port_a.distance_to(link.port_b)
	link.straight = true
	links.append(link)
	room.links.append(link.id)
	entrance_link = link.id


## Breadth-first search from the entrance. Returns the parent link of every
## cavern reached (-2 = not reached, -1 = the start itself).
func _bfs(closed: Dictionary) -> PackedInt32Array:
	var parent := PackedInt32Array()
	parent.resize(rooms.size())
	parent.fill(-2)
	parent[start_room] = -1
	var queue: Array[int] = [start_room]
	var head := 0
	while head < queue.size():
		var r: int = queue[head]
		head += 1
		for lid in rooms[r].links:
			var link: MegaLinkData = links[lid]
			if link.a < 0 or closed.has(lid):
				continue
			var o := link.other(r)
			if parent[o] == -2:
				parent[o] = lid
				queue.append(o)
	return parent


## Links from the entrance to the core, avoiding closed ones. Empty if cut off.
func _route_links(closed: Dictionary) -> Array[int]:
	var parent := _bfs(closed)
	var out: Array[int] = []
	if parent[core_room] == -2:
		return out
	var r := core_room
	while r != start_room:
		var lid: int = parent[r]
		out.push_front(lid)
		r = links[lid].other(r)
	return out


func _compute_depths() -> void:
	var queue: Array[int] = [start_room]
	var seen: Dictionary = {start_room: true}
	rooms[start_room].depth = 0
	var head := 0
	while head < queue.size():
		var r: int = queue[head]
		head += 1
		for lid in rooms[r].links:
			var link: MegaLinkData = links[lid]
			if link.a < 0:
				continue
			var o := link.other(r)
			if not seen.has(o):
				seen[o] = true
				rooms[o].depth = rooms[r].depth + 1
				queue.append(o)
	var route := _route_links({})
	main_path = PackedInt32Array([start_room])
	var cur := start_room
	for lid in route:
		cur = links[lid].other(cur)
		main_path.append(cur)


## Lock-and-key gates. Each gate is a set of tubes that together cut the
## entrance off from the core; its objective is always placed somewhere the
## player can reach with that gate (and every later gate) still shut.
func _place_gates(rng: RandomNumberGenerator) -> void:
	var s := settings
	var route := _route_links({})
	if s.gate_count <= 0 or route.size() < 2 or s.gate_types == 0:
		return
	var taken: Dictionary = {}
	var cuts: Array = []
	for gi in s.gate_count:
		var f := float(gi + 1) / float(s.gate_count + 1)
		var idx := clampi(int(round(f * float(route.size() - 1) + rng.randf_range(-0.4, 0.4))), 1, route.size() - 1)
		if taken.has(route[idx]):
			continue
		var cut: Dictionary = {route[idx]: true}
		var sealed := false
		for iteration in 16:
			var alt := _route_links(cut)
			if alt.is_empty():
				sealed = true
				break
			var j := clampi(int(round(f * float(alt.size() - 1))), 0, alt.size() - 1)
			cut[alt[j]] = true
		if not sealed:
			continue
		for lid in cut.keys():
			var trial := cut.duplicate()
			trial.erase(lid)
			if not trial.is_empty() and _route_links(trial).is_empty():
				cut = trial
		var clash := false
		for lid in cut:
			if taken.has(lid):
				clash = true
		if clash:
			continue
		for lid in cut:
			taken[lid] = true
		cuts.append(cut)
	var types: Array[int] = []
	for t in [MegaSettings.GATE_KEY_ITEMS, MegaSettings.GATE_KILL_COUNT, MegaSettings.GATE_DESTROY_SUPPORT]:
		if (s.gate_types & t) != 0:
			types.append(t)
	var prev_reach := PackedInt32Array()
	var key_rooms: Dictionary = {}
	for gi in cuts.size():
		var closed: Dictionary = {}
		for k in range(gi, cuts.size()):
			for lid in cuts[k]:
				closed[lid] = true
		var reach := _bfs(closed)
		var best := -1
		var best_score := -INF
		for room in rooms:
			if reach[room.id] == -2 or key_rooms.has(room.id):
				continue
			var score := float(room.depth) + rng.randf() * 1.5
			if room.id == start_room:
				score -= 100.0
			if room.id == core_room:
				score -= 50.0
			if not prev_reach.is_empty() and prev_reach[room.id] == -2:
				score += 20.0  # new ground since the previous gate
			if room.links.size() == 1:
				score += 6.0   # dead ends make good objective rooms
			if score > best_score:
				best_score = score
				best = room.id
		if best < 0:
			best = start_room
		key_rooms[best] = true
		var gate_type: int = types[rng.randi_range(0, types.size() - 1)]
		var required := 1
		if gate_type == MegaSettings.GATE_KEY_ITEMS:
			required = s.key_items_per_gate
		elif gate_type == MegaSettings.GATE_KILL_COUNT:
			required = rng.randi_range(mini(s.kills_required.x, s.kills_required.y),
					maxi(s.kills_required.x, s.kills_required.y))
		var gate_id := gates.size()
		var gate_links := PackedInt32Array()
		for lid in cuts[gi]:
			gate_links.append(lid)
			var link: MegaLinkData = links[lid]
			link.gate_id = gate_id
			if reach[link.a] != -2 and reach[link.b] == -2:
				link.gate_near_a = true
			elif reach[link.b] != -2 and reach[link.a] == -2:
				link.gate_near_a = false
			else:
				link.gate_near_a = rooms[link.a].depth <= rooms[link.b].depth
		gate_links.sort()
		gates.append({"id": gate_id, "links": gate_links, "type": gate_type, "key_room": best,
				"required": required})
		rooms[best].objective_gate = gate_id
		rooms[best].objective_type = gate_type
		rooms[best].objective_count = required
		prev_reach = reach


func _assign_kinds(rng: RandomNumberGenerator) -> void:
	for room in rooms:
		var real_links := 0
		for lid in room.links:
			if links[lid].a >= 0:
				real_links += 1
		if room.id == start_room:
			room.kind = MegaRoomData.Kind.START
		elif room.id == core_room:
			room.kind = MegaRoomData.Kind.CORE
		elif real_links <= 1:
			room.kind = MegaRoomData.Kind.DEAD_END
		elif rng.randf() < settings.poi_chance:
			room.kind = MegaRoomData.Kind.POI
		else:
			room.kind = MegaRoomData.Kind.CAVERN
	if settings.layout_mode == MegaSettings.LayoutMode.GRID_DUNGEON:
		# Map characters. The core covers several cells; mark them all.
		var g := settings.grid_size
		var pitch := settings.cav() + Vector3.ONE * settings.gap()
		for x in g.x:
			for y in g.y:
				for z in g.z:
					var c := Vector3i(x, y, z)
					var p := _cell_center(c, g, pitch)
					for room in rooms:
						if room.contains(p, 1.0):
							grid_map[c] = _room_char(room)
							break


func _room_char(room: MegaRoomData) -> String:
	if room.objective_gate >= 0:
		return "K"
	match room.kind:
		MegaRoomData.Kind.START:
			return "S"
		MegaRoomData.Kind.CORE:
			return "C"
		MegaRoomData.Kind.POI:
			return "!"
		MegaRoomData.Kind.DEAD_END:
			return "x"
	return "o"


# -------------------------------------------------------------- queries ----

## Cavern containing a world position, or -1.
func room_at(world: Vector3, margin: float = 0.0, hint: int = -1) -> int:
	if hint >= 0 and hint < rooms.size() and rooms[hint].contains(world, margin):
		return hint
	for room in rooms:
		if room.contains(world, margin):
			return room.id
	return -1


## Tube whose centre line is nearest to a world position (within its radius x 1.6), or -1.
func link_at(world: Vector3) -> int:
	var best := -1
	var best_d := INF
	for link in links:
		var d := link.distance_to(world)
		if d < link.radius * 1.6 and d < best_d:
			best_d = d
			best = link.id
	return best


func is_gate_link_closed(link_id: int, open_gates: Dictionary) -> bool:
	var g: int = links[link_id].gate_id
	return g >= 0 and not open_gates.get(g, false)


## Caverns within `hops` tubes of the given ones. Does not look past shut gates.
func rooms_within(from_rooms: Array, hops: int, open_gates: Dictionary) -> Dictionary:
	var dist: Dictionary = {}
	var queue: Array[int] = []
	for r in from_rooms:
		if r >= 0 and not dist.has(r):
			dist[r] = 0
			queue.append(r)
	var head := 0
	while head < queue.size():
		var r: int = queue[head]
		head += 1
		if dist[r] >= hops:
			continue
		for lid in rooms[r].links:
			var link: MegaLinkData = links[lid]
			if link.a < 0 or is_gate_link_closed(lid, open_gates):
				continue
			var o := link.other(r)
			if not dist.has(o):
				dist[o] = dist[r] + 1
				queue.append(o)
	return dist


## Builds an AStar3D over cavern centres and tube centre lines, for AI ships.
## Point ids: cavern id, or ROUTE_LINK_BASE + link * ROUTE_LINK_STRIDE + index.
func build_astar() -> AStar3D:
	var astar := AStar3D.new()
	for room in rooms:
		astar.add_point(room.id, room.center)
	for link in links:
		var prev := -1
		var n := link.path.size()
		var i := 0
		while i < n:
			var pid := ROUTE_LINK_BASE + link.id * ROUTE_LINK_STRIDE + i
			astar.add_point(pid, link.path[i])
			if prev >= 0:
				astar.connect_points(prev, pid)
			prev = pid
			if i == n - 1:
				break
			i = mini(i + 2, n - 1)
		if link.a >= 0:
			astar.connect_points(link.a, ROUTE_LINK_BASE + link.id * ROUTE_LINK_STRIDE)
		astar.connect_points(link.b, prev)
	return astar


## Enables / disables the route points of a gated tube.
func set_astar_gate(astar: AStar3D, gate_id: int, open: bool) -> void:
	if gate_id < 0 or gate_id >= gates.size():
		return
	for lid in gates[gate_id].links:
		var link: MegaLinkData = links[lid]
		var n := link.path.size()
		var i := 0
		while i < n:
			var pid: int = ROUTE_LINK_BASE + lid * ROUTE_LINK_STRIDE + i
			if astar.has_point(pid):
				astar.set_point_disabled(pid, not open)
			if i == n - 1:
				break
			i = mini(i + 2, n - 1)


## A stable fingerprint of the plan, used by the tests to prove determinism.
func fingerprint() -> int:
	var h := rooms.size() * 31 + links.size()
	for room in rooms:
		h = mix_seed(h, int(room.center.x) + int(room.center.y) * 3 + int(room.center.z) * 7 + room.kind)
	for link in links:
		h = mix_seed(h, link.a * 131 + link.b * 17 + link.path.size() + link.gate_id)
	return h


## Text map of a grid dungeon, one block per level (top level first).
func ascii_map() -> String:
	if settings.layout_mode != MegaSettings.LayoutMode.GRID_DUNGEON:
		var lines := "Ring maze: %d caverns, %d tubes, %d gates\n" % [rooms.size(), links.size(), gates.size()]
		for room in rooms:
			lines += "  #%d %s depth %d exits %d\n" % [room.id, room.kind_name(), room.depth, room.links.size()]
		return lines
	var g := settings.grid_size
	var text := "S start  C core  o cavern  ! point of interest  x dead end  K gate objective  = bare tube  . solid\n"
	text += "^ tube up, v tube down\n"
	for y in range(g.y - 1, -1, -1):
		text += "Level %d\n" % y
		for z in g.z:
			var row := ""
			var under := ""
			for x in g.x:
				var c := Vector3i(x, y, z)
				var ch: String = grid_map.get(c, ".")
				var up := "^" if grid_open.has(_pair_key(c, c + Vector3i(0, 1, 0))) else " "
				var dn := "v" if grid_open.has(_pair_key(c, c + Vector3i(0, -1, 0))) else " "
				row += up + ch + dn
				row += "--" if grid_open.has(_pair_key(c, c + Vector3i(1, 0, 0))) else "  "
				under += " | " if grid_open.has(_pair_key(c, c + Vector3i(0, 0, 1))) else "   "
				under += "  "
			text += "  " + row + "\n  " + under + "\n"
	return text
