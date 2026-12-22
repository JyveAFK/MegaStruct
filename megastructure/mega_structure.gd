@tool
class_name MegaStructure
extends Node3D
## The megastructure. Drop this node in a scene, give it a MegaSettings, a
## structure_seed and the node to stream around (the player's ship or the camera).
##
## The plan (every cavern, tube and gate) is made instantly from the structure_seed. The
## outer shell is always loaded; caverns and tubes are built on worker threads
## as the player gets near and freed again behind them. Building is spread over
## frames (frame_budget_ms) so nothing hitches.
##
## Progress is shown in three ways: the progress_changed signal, progress_text()
## for a HUD, and "[Mega]" log lines in the console.
##
## In the editor, tick "Generate Preview" (Editor Preview group) to build it in
## the viewport. The preview is never saved into the scene; it is rebuilt from
## the seed, so what you see is exactly what you get at runtime.

enum PreviewScope {
	## The first cavern and the caverns within load_hops of it (what the player sees at the start).
	START_AREA,
	## Every cavern on the route from the entrance to the core.
	MAIN_ROUTE,
	## The whole structure.
	EVERYTHING,
}

## Marks the gate, key and support nodes inside chunks.
const OBJECTIVE_META := &"mega_objective"

signal generated(layout: MegaLayout)
signal progress_changed(stage: String, done: int, total: int)
## Every cavern in the first load ring is built and the player can fly.
signal initial_load_finished()
signal room_loaded(room_id: int, chunk: MegaChunk)
signal room_unloaded(room_id: int)
signal link_loaded(link_id: int, chunk: MegaChunk)
signal room_entered(room_id: int)
signal tube_entered(link_id: int)
## Spawn your own citadels / islands here if you do not use substructure_scenes.
signal substructure_anchor(room_id: int, anchor: Marker3D, radius: float)
## Spawn the enemies for a kill-count gate here.
signal kill_zone_loaded(room_id: int, gate_id: int, required: int, chunk: MegaChunk)
signal gate_opened(gate_id: int)

@export var settings: MegaSettings
@export var parts: MegaPartSet
@export var structure_seed: int = 12345:
	set(value):
		if value == structure_seed:
			return
		structure_seed = value
		# Changing the seed refreshes an open editor preview.
		if Engine.is_editor_hint() and _preview_active and not _generating:
			_preview_refresh_in = 0.35
## What to stream around. Usually the player's ship. Falls back to the active camera.
@export var focus_path: NodePath
@export var generate_on_ready: bool = true

@export_group("Editor Preview")
## Tick to build the structure in the editor viewport (works like a button).
@export var generate_preview: bool = false:
	set(value):
		if value:
			editor_generate.call_deferred()
## Tick to remove the editor preview (works like a button).
@export var clear_preview: bool = false:
	set(value):
		if value:
			editor_clear.call_deferred()
## How much of the structure the editor preview builds.
@export var preview_scope: PreviewScope = PreviewScope.EVERYTHING
## Also build the outer shell in the preview (it hides the inside from an outside view).
@export var preview_exterior: bool = false
## Rebuild the preview automatically whenever this scene is opened in the editor.
@export var preview_on_load: bool = false

@export_group("Streaming")
## Caverns this many tubes away from the player's cavern are loaded.
@export_range(0, 4) var load_hops: int = 1
## Caverns further than this are freed (keep it above load_hops so flying back
## and forth across a doorway does not rebuild things).
@export_range(1, 6) var unload_hops: int = 2
## Main-thread time per frame for turning finished geometry into nodes.
@export_range(0.5, 30.0, 0.5) var frame_budget_ms: float = 4.0
## Work out geometry on worker threads. Turn off to debug the builders.
@export var use_threads: bool = true
## Colour of the caps that hide unloaded caverns at the far end of a tube.
@export var void_color: Color = Color(0.06, 0.08, 0.08)

@export_group("Physics")
@export_flags_3d_physics var collision_layer: int = 1
@export_flags_3d_physics var collision_mask: int = 0

@export_group("Debug")
## Print the ASCII map of the layout when it is generated.
@export var print_map: bool = true
@export var log_chunks: bool = true

var layout: MegaLayout
var objectives: MegaObjectives
var library: MegaPartLibrary
var exterior: MegaChunk
var current_room: int = -1
var current_link: int = -1
var initial_load_done: bool = false

## "r12" / "l7" / "x" -> MegaChunk (complete or being applied)
var _chunks: Dictionary = {}
var _complete: Dictionary = {}
## key -> task id, for geometry being worked out on a worker thread
var _tasks: Dictionary = {}
## key -> MegaPieces, finished on a thread and waiting to be applied
var _results: Dictionary = {}
var _mutex := Mutex.new()
## Keys being applied, in order.
var _apply_queue: Array[String] = []
var _wanted: Array[String] = []
var _gate_nodes: Dictionary = {}
var _astar: AStar3D
var _initial_keys: Dictionary = {}
var _stage: String = "idle"
var _stats := {"built": 0, "freed": 0, "build_ms": 0.0, "apply_ms": 0.0}
var _last_focus := Vector3.INF
var _editor_mode: bool = false
var _preview_active: bool = false
var _generating: bool = false
var _preview_refresh_in: float = -1.0
var _editor_total: int = 0
var _editor_t0: int = 0
var _editor_reported: int = -1


func _ready() -> void:
	if Engine.is_editor_hint():
		if preview_on_load:
			editor_generate.call_deferred()
		return
	if settings == null:
		settings = MegaSettings.new()
	if generate_on_ready and not Engine.is_editor_hint():
		generate(structure_seed)


func _exit_tree() -> void:
	_wait_for_tasks()


# ------------------------------------------------------------- generate ----

## Throws away everything and builds the plan for a structure_seed. Caverns then load
## around the focus over the next frames.
func generate(p_seed: int, editor_preview: bool = false) -> void:
	_wait_for_tasks()
	clear()
	_generating = true
	structure_seed = p_seed
	_generating = false
	_editor_mode = editor_preview
	if settings == null:
		settings = MegaSettings.new()
	_set_stage("layout", 0, 1)
	var t0 := Time.get_ticks_usec()
	layout = MegaLayout.generate(settings, structure_seed)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_log("layout: seed %d, %s, %d caverns, %d tubes, %d gates in %.1f ms" % [structure_seed,
			"ring maze" if settings.layout_mode == MegaSettings.LayoutMode.RING_MAZE else "grid dungeon",
			layout.rooms.size(), layout.links.size(), layout.gates.size(), ms])
	_log("hull %.0f x %.0f x %.0f m, route entrance->core passes %d caverns" % [layout.hull.size.x,
			layout.hull.size.y, layout.hull.size.z, layout.main_path.size()])
	if print_map:
		print(layout.ascii_map())
	library = MegaPartLibrary.new(parts, void_color)
	objectives = MegaObjectives.new()
	objectives.name = "Objectives"
	add_child(objectives)
	objectives.setup(layout, self)
	objectives.gate_opened.connect(_on_gate_opened)
	_astar = null
	if not _editor_mode or preview_exterior:
		_set_stage("exterior", 0, 1)
		_request("x", 0)
	generated.emit(layout)


## Frees every chunk. The plan stays until the next generate().
func clear() -> void:
	_wait_for_tasks()
	for key in _chunks:
		var c: MegaChunk = _chunks[key]
		if is_instance_valid(c):
			c.queue_free()
	_chunks.clear()
	_complete.clear()
	_results.clear()
	_apply_queue.clear()
	_wanted.clear()
	_gate_nodes.clear()
	_initial_keys.clear()
	initial_load_done = false
	current_room = -1
	current_link = -1
	_last_focus = Vector3.INF
	exterior = null
	if objectives != null:
		objectives.queue_free()
		objectives = null


func _wait_for_tasks() -> void:
	for key in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()


# -------------------------------------------------------------- streaming ----

func _process(delta: float) -> void:
	if Engine.is_editor_hint() and _preview_refresh_in > 0.0:
		_preview_refresh_in -= delta
		if _preview_refresh_in <= 0.0:
			editor_generate()
	if layout == null:
		return
	if _editor_mode:
		_editor_step()
		return
	if Engine.is_editor_hint():
		return
	_collect_tasks()
	var focus := focus_position()
	if focus != Vector3.INF and (_last_focus == Vector3.INF or focus.distance_squared_to(_last_focus) > 400.0):
		_last_focus = focus
		_update_wanted(focus)
	_apply(int(frame_budget_ms * 1000.0))
	_report_initial_progress()


## World position the streaming follows.
func focus_position() -> Vector3:
	if not focus_path.is_empty():
		var n := get_node_or_null(focus_path)
		if n is Node3D:
			return (n as Node3D).global_position
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam != null:
		return cam.global_position
	return Vector3.INF


func _update_wanted(focus: Vector3) -> void:
	var local := to_local(focus)
	var room := layout.room_at(local, 0.0, current_room)
	var link := -1
	var centres: Array = []
	if room >= 0:
		centres.append(room)
	else:
		link = layout.link_at(local)
		if link >= 0:
			var l: MegaLinkData = layout.links[link]
			if l.a >= 0:
				centres.append(l.a)
			centres.append(l.b)
	if centres.is_empty():
		# Outside, or somewhere unexpected: keep the entrance side ready.
		centres.append(layout.start_room)
	if room != current_room:
		current_room = room
		if room >= 0:
			_log("entered cavern %d (%s, depth %d)" % [room, layout.rooms[room].kind_name(), layout.rooms[room].depth])
			room_entered.emit(room)
	if link != current_link:
		current_link = link
		if link >= 0:
			tube_entered.emit(link)
	var open := objectives.open_gates()
	var load := layout.rooms_within(centres, load_hops, open)
	var keep := layout.rooms_within(centres, maxi(unload_hops, load_hops), open)
	# Wanted in priority order: nearest caverns first, then their tubes.
	var wanted_rooms: Array = load.keys()
	wanted_rooms.sort_custom(func(p: int, q: int) -> bool:
		if load[p] != load[q]:
			return load[p] < load[q]
		return p < q)
	var wanted: Array[String] = []
	for r in wanted_rooms:
		wanted.append("r%d" % r)
	for r in wanted_rooms:
		for lid in layout.rooms[r].links:
			var key := "l%d" % lid
			if not wanted.has(key):
				wanted.append(key)
	_wanted = wanted
	for i in wanted.size():
		_request(wanted[i], i + 1)
	if not initial_load_done and _initial_keys.is_empty():
		for key in wanted:
			_initial_keys[key] = true
	# Free what is out of range (tubes stay while either end is kept).
	for key in _chunks.keys():
		if key == "x":
			continue
		var id := int((key as String).substr(1))
		var stay := false
		if (key as String).begins_with("r"):
			stay = keep.has(id)
		else:
			var l2: MegaLinkData = layout.links[id]
			stay = keep.has(l2.b) or (l2.a >= 0 and keep.has(l2.a))
		if not stay:
			_free_chunk(key)
	for key in _results.keys():
		if not wanted.has(key) and not _chunks.has(key):
			_results.erase(key)


func _request(key: String, _priority: int) -> void:
	if _chunks.has(key) or _tasks.has(key) or _results.has(key):
		return
	if use_threads:
		_tasks[key] = WorkerThreadPool.add_task(_compute.bind(key), false, "Mega " + key)
	else:
		_compute(key)


## Runs on a worker thread: works out the geometry, touches no nodes.
func _compute(key: String) -> void:
	var pieces: MegaPieces
	var placeholder_subs := parts == null or parts.substructure_scenes.is_empty()
	if key == "x":
		pieces = MegaExteriorBuilder.build(layout)
	elif key.begins_with("r"):
		pieces = MegaRoomBuilder.build(layout.rooms[int(key.substr(1))], layout, placeholder_subs)
	else:
		pieces = MegaLinkBuilder.build(layout.links[int(key.substr(1))], layout)
	_mutex.lock()
	_results[key] = pieces
	_mutex.unlock()


func _collect_tasks() -> void:
	for key in _tasks.keys():
		if WorkerThreadPool.is_task_completed(_tasks[key]):
			WorkerThreadPool.wait_for_task_completion(_tasks[key])
			_tasks.erase(key)
	_mutex.lock()
	var ready: Array = _results.keys()
	_mutex.unlock()
	# Start applying in priority order.
	ready.sort_custom(func(p: String, q: String) -> bool:
		if p == "x" or q == "x":
			return p == "x"
		var ip := _wanted.find(p)
		var iq := _wanted.find(q)
		ip = 9999 if ip < 0 else ip
		iq = 9999 if iq < 0 else iq
		return ip < iq)
	for key in ready:
		if _tasks.has(key):
			continue
		if key != "x" and not _wanted.has(key):
			_mutex.lock()
			_results.erase(key)
			_mutex.unlock()
			continue
		_mutex.lock()
		var pieces: MegaPieces = _results[key]
		_results.erase(key)
		_mutex.unlock()
		_start_chunk(key, pieces)


func _start_chunk(key: String, pieces: MegaPieces) -> void:
	var chunk := MegaChunk.new()
	chunk.name = "Exterior" if key == "x" else ("Cavern_%s" % key.substr(1) if key.begins_with("r")
			else "Tube_%s" % key.substr(1))
	chunk.kind = "exterior" if key == "x" else ("room" if key.begins_with("r") else "link")
	chunk.data_id = -1 if key == "x" else int(key.substr(1))
	chunk.visible = false
	add_child(chunk)
	chunk.begin(pieces, library, self, collision_layer, collision_mask)
	chunk.set_meta("build_ms", pieces.build_ms)
	chunk.set_meta("instances", pieces.count())
	_chunks[key] = chunk
	_apply_queue.append(key)
	_stats.build_ms += pieces.build_ms


func _apply(budget_usec: int) -> void:
	var t0 := Time.get_ticks_usec()
	while not _apply_queue.is_empty():
		var key: String = _apply_queue[0]
		var chunk: MegaChunk = _chunks.get(key)
		if chunk == null or not is_instance_valid(chunk):
			_apply_queue.remove_at(0)
			continue
		var left := budget_usec - (Time.get_ticks_usec() - t0)
		if left <= 0:
			break
		if chunk.step(left):
			_apply_queue.remove_at(0)
			_finish_chunk(key, chunk)


func _finish_chunk(key: String, chunk: MegaChunk) -> void:
	chunk.visible = true
	_complete[key] = true
	_stats.built += 1
	_stats.apply_ms += chunk.apply_ms
	if log_chunks and not _editor_mode:
		_log("built %s: %d parts, %d colliders, %.1f ms on thread + %.1f ms applying (%d loaded, %d queued)" % [
				chunk.name, chunk.instance_count, chunk.collider_count, chunk.get_meta("build_ms"),
				chunk.apply_ms, _complete.size(), _apply_queue.size() + _tasks.size()])
	if key == "x":
		exterior = chunk
		_set_stage("caverns", 0, 0)
		return
	if chunk.kind == "room":
		_add_room_fog(chunk)
		_refresh_caps(chunk.data_id)
		room_loaded.emit(chunk.data_id, chunk)
	else:
		link_loaded.emit(chunk.data_id, chunk)


func _free_chunk(key: String) -> void:
	var chunk: MegaChunk = _chunks[key]
	_chunks.erase(key)
	_complete.erase(key)
	_apply_queue.erase(key)
	if is_instance_valid(chunk):
		chunk.queue_free()
	_stats.freed += 1
	if key.begins_with("r"):
		var id := int(key.substr(1))
		_refresh_caps(id, true)
		room_unloaded.emit(id)
	if log_chunks:
		_log("freed %s" % chunk.name)


func is_room_loaded(room_id: int) -> bool:
	return _complete.has("r%d" % room_id)

func is_link_loaded(link_id: int) -> bool:
	return _complete.has("l%d" % link_id)

func loaded_keys() -> Array:
	return _complete.keys()

func loaded_rooms() -> Array[int]:
	var out: Array[int] = []
	for key in _complete:
		if (key as String).begins_with("r"):
			out.append(int((key as String).substr(1)))
	out.sort()
	return out

func busy() -> bool:
	return not _tasks.is_empty() or not _results.is_empty() or not _apply_queue.is_empty()


func _refresh_caps(room_id: int, freeing: bool = false) -> void:
	var loaded := is_room_loaded(room_id) and not freeing
	for lid in layout.rooms[room_id].links:
		var chunk: MegaChunk = _chunks.get("l%d" % lid)
		if chunk == null or not is_instance_valid(chunk):
			continue
		var l: MegaLinkData = layout.links[lid]
		if l.b == room_id:
			chunk.set_cap_visible(1, not loaded)
		if l.a == room_id:
			chunk.set_cap_visible(0, not loaded)


func _add_room_fog(chunk: MegaChunk) -> void:
	if not settings.room_fog:
		return
	var room := layout.rooms[chunk.data_id]
	var fog := FogVolume.new()
	fog.size = room.half * 2.0
	var mat := FogMaterial.new()
	mat.density = settings.room_fog_density
	var c := settings.theme_color(room.theme)
	mat.albedo = Color(c.r * 0.6, c.g * 0.6, c.b * 0.6)
	fog.material = mat
	chunk.add_child(fog)


# ---------------------------------------------------------- editor preview ----

## Builds the structure in place without a player (used by the editor button,
## and callable from your own tools). Spread over frames with progress logs.
func editor_generate() -> void:
	if not is_inside_tree():
		return
	_preview_refresh_in = -1.0
	generate(structure_seed, true)
	_preview_active = true
	var rooms: Dictionary = {}
	match preview_scope:
		PreviewScope.START_AREA:
			rooms = layout.rooms_within([layout.start_room], load_hops, objectives.open_gates())
		PreviewScope.MAIN_ROUTE:
			for r in layout.main_path:
				rooms[r] = true
		_:
			for r in layout.rooms:
				rooms[r.id] = true
	var keys: Array[String] = []
	var ids: Array = rooms.keys()
	ids.sort()
	for r in ids:
		keys.append("r%d" % r)
	for link in layout.links:
		if rooms.has(link.b) or (link.a >= 0 and rooms.has(link.a)):
			keys.append("l%d" % link.id)
	_wanted = keys
	for key in keys:
		_request(key, 0)
	_editor_total = keys.size() + (1 if preview_exterior else 0)
	_editor_t0 = Time.get_ticks_msec()
	_editor_reported = -1
	_log("editor preview: building %d caverns and %d tubes%s (scope %s)" % [ids.size(),
			keys.size() - ids.size(), " + exterior" if preview_exterior else "",
			PreviewScope.keys()[preview_scope]])


## Removes the editor preview.
func editor_clear() -> void:
	clear()
	layout = null
	_editor_mode = false
	_preview_active = false
	_log("editor preview cleared")


func _editor_step() -> void:
	_collect_tasks()
	_apply(int(maxf(frame_budget_ms, 12.0) * 1000.0))
	var done := _complete.size()
	if done != _editor_reported:
		_editor_reported = done
		var pct := int(100.0 * done / maxf(_editor_total, 1))
		var now := ""
		if not _apply_queue.is_empty() and _chunks.has(_apply_queue[0]):
			now = " - applying " + (_chunks[_apply_queue[0]] as Node).name
		_set_stage("preview", done, _editor_total)
		if done == 0 or done == _editor_total or done % 5 == 0:
			_log("editor preview %d / %d (%d%%)%s" % [done, _editor_total, pct, now])
	if done >= _editor_total and not busy():
		_editor_mode = false
		_set_stage("preview ready", done, _editor_total)
		_log("editor preview ready: %d chunks in %d ms" % [done, Time.get_ticks_msec() - _editor_t0])


# --------------------------------------------------------------- features ----

## Called by MegaChunk for each placement that needs a real node.
func spawn_feature(chunk: MegaChunk, sp: Dictionary) -> void:
	var xf: Transform3D = sp.xf
	match sp.type:
		"cap":
			var mesh := BoxMesh.new()
			var r: float = sp.radius
			mesh.size = Vector3(r * 2.6, r * 2.6, r * 0.05)
			var cap := MeshInstance3D.new()
			cap.name = "Cap%d" % sp.end
			cap.mesh = mesh
			cap.material_override = library.cap_material
			cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cap.transform = xf
			chunk.add_child(cap)
			chunk.caps[sp.end] = cap
			var l: MegaLinkData = layout.links[chunk.data_id]
			var room_id := l.a if sp.end == 0 else l.b
			cap.visible = room_id >= 0 and not is_room_loaded(room_id)
		"gate":
			var gate_id: int = sp.gate
			var node: Node3D
			if parts != null and not parts.gate_scenes.is_empty():
				node = parts.gate_scenes[gate_id % parts.gate_scenes.size()].instantiate()
				var k := float(sp.radius) / maxf(parts.gate_radius, 0.001)
				xf = xf.scaled_local(Vector3.ONE * k)
			else:
				var gate := MegaGate.new()
				gate.setup(gate_id, sp.radius, library.wall_material, collision_layer, collision_mask)
				node = gate
			node.name = "Gate%d" % gate_id
			node.transform = xf
			node.set_meta("gate_id", gate_id)
			node.set_meta(OBJECTIVE_META, true)
			chunk.add_child(node)
			if node.has_method("set_open"):
				node.call("set_open", objectives.is_open(gate_id), true)
			elif objectives.is_open(gate_id):
				node.queue_free()
				return
			if not _gate_nodes.has(gate_id):
				_gate_nodes[gate_id] = []
			_gate_nodes[gate_id].append(node)
		"key":
			if objectives.is_key_collected(sp.gate, sp.index):
				return
			var node: Node3D
			if parts != null and parts.key_pickup_scene != null:
				node = parts.key_pickup_scene.instantiate()
				var g: int = sp.gate
				var i: int = sp.index
				if node is Area3D:
					var area := node as Area3D
					var grab := func(other: Node) -> void:
						if objectives.is_player(other) and is_instance_valid(area):
							objectives.collect_key(g, i)
							area.queue_free()
					area.body_entered.connect(grab)
					area.area_entered.connect(grab)
				if node.has_signal("collected"):
					node.connect("collected", func(_a = null, _b = null) -> void: objectives.collect_key(g, i))
			else:
				var pickup := MegaKeyPickup.new()
				pickup.setup(sp.gate, sp.index, sp.radius, objectives,
						settings.theme_color(layout.rooms[chunk.data_id].theme))
				node = pickup
			node.name = "Key_%d_%d" % [sp.gate, sp.index]
			node.set_meta(OBJECTIVE_META, true)
			node.transform = xf
			chunk.add_child(node)
		"support":
			var node: Node3D
			var g2: int = sp.gate
			# The placeholder shows its own stumps; a custom scene just stays gone.
			if parts != null and parts.support_scene != null and objectives.is_support_destroyed(g2):
				return
			if parts != null and parts.support_scene != null:
				node = parts.support_scene.instantiate()
				if node.has_signal("destroyed"):
					node.connect("destroyed", func(_a = null) -> void: objectives.support_destroyed(g2))
			else:
				var sup := MegaDestructibleSupport.new()
				sup.setup(g2, sp.size, settings.support_hp, objectives, library.wall_material,
						collision_layer, collision_mask)
				node = sup
			node.name = "Support_%d" % g2
			node.set_meta(OBJECTIVE_META, true)
			node.transform = xf
			chunk.add_child(node)
		"kill_zone":
			var marker := Marker3D.new()
			marker.name = "KillZone_%d" % sp.gate
			marker.set_meta("gate_id", sp.gate)
			marker.set_meta("required", sp.required)
			marker.transform = xf
			chunk.add_child(marker)
			kill_zone_loaded.emit.call_deferred(chunk.data_id, sp.gate, sp.required, chunk)
		"substructure":
			var anchor := Marker3D.new()
			anchor.name = "Substructure_%d" % sp.index
			anchor.transform = xf
			anchor.set_meta("radius", sp.radius)
			anchor.set_meta("tether", sp.tether)
			chunk.add_child(anchor)
			if parts != null and not parts.substructure_scenes.is_empty():
				var room := layout.rooms[chunk.data_id]
				var pick := MegaLayout.mix_seed(room.room_seed, sp.index) % parts.substructure_scenes.size()
				var node: Node = parts.substructure_scenes[pick].instantiate()
				if node is Node3D:
					(node as Node3D).scale = Vector3.ONE * parts.substructure_scale
				anchor.add_child(node)
			substructure_anchor.emit.call_deferred(chunk.data_id, anchor, sp.radius)


## Rebuilds the gates, keys and supports of every loaded chunk so they match
## the objectives. Used after loading a save.
func _respawn_objective_features() -> void:
	_gate_nodes.clear()
	for chunk: MegaChunk in _chunks.values():
		for child in chunk.get_children():
			if child.has_meta(OBJECTIVE_META):
				chunk.remove_child(child)
				child.queue_free()
		for sp: Dictionary in chunk.spawned:
			if sp.type in ["gate", "key", "support"]:
				spawn_feature(chunk, sp)


func _on_gate_opened(gate_id: int) -> void:
	for node in _gate_nodes.get(gate_id, []):
		if not is_instance_valid(node):
			continue
		if node.has_method("set_open"):
			node.call("set_open", true, false)
		else:
			node.queue_free()
	if _astar != null:
		layout.set_astar_gate(_astar, gate_id, true)
	gate_opened.emit(gate_id)
	# Caverns behind the gate may now be in range.
	_last_focus = Vector3.INF


# --------------------------------------------------------------- queries ----

## Where to put the player's ship: just outside the entrance, facing in (-Z forward).
func get_entry_transform(distance_out: float = -1.0) -> Transform3D:
	var l: MegaLinkData = layout.links[layout.entrance_link]
	var d := l.radius * 3.0 if distance_out < 0.0 else distance_out
	var pos := l.port_a + layout.entrance_dir * d
	var basis := Basis.looking_at(-layout.entrance_dir, Vector3.UP)
	return global_transform * Transform3D(basis, pos)


## Inside the first cavern, just past the entrance opening, facing the room (-Z forward).
func get_start_transform() -> Transform3D:
	var l: MegaLinkData = layout.links[layout.entrance_link]
	var pos := l.port_b - layout.entrance_dir * l.radius * 3.0
	var basis := Basis.looking_at(-layout.entrance_dir, Vector3.UP)
	return global_transform * Transform3D(basis, pos)


## Flight route for AI ships through caverns and tubes (closed gates avoided).
## Returns world-space points; empty when there is no route.
func get_route(from_world: Vector3, to_world: Vector3) -> PackedVector3Array:
	var astar := get_astar()
	var a := astar.get_closest_point(to_local(from_world))
	var b := astar.get_closest_point(to_local(to_world))
	var path := astar.get_point_path(a, b)
	for i in path.size():
		path[i] = to_global(path[i])
	return path


func get_astar() -> AStar3D:
	if _astar == null:
		_astar = layout.build_astar()
		for g in layout.gates:
			layout.set_astar_gate(_astar, g.id, objectives.is_open(g.id))
	return _astar


## Call when an enemy dies; counts towards kill-count gates.
func report_kill(world_position: Vector3) -> bool:
	return objectives.report_kill(world_position)


# --------------------------------------------------------------- progress ----

func _set_stage(stage: String, done: int, total: int) -> void:
	_stage = stage
	progress_changed.emit(stage, done, total)


func _report_initial_progress() -> void:
	if initial_load_done or _initial_keys.is_empty() or exterior == null:
		return
	var done := 0
	for key in _initial_keys:
		if _complete.has(key):
			done += 1
	var total := _initial_keys.size()
	if done != int(get_meta("_last_done", -1)):
		set_meta("_last_done", done)
		_set_stage("caverns", done, total)
		_log("initial load %d / %d (%d%%)" % [done, total, int(100.0 * done / maxf(total, 1))])
	if done >= total:
		initial_load_done = true
		_set_stage("ready", total, total)
		_log("ready: %d chunks, %.0f ms thread time, %.0f ms main-thread time" % [_stats.built,
				_stats.build_ms, _stats.apply_ms])
		initial_load_finished.emit()


## Multi-line status for a HUD.
func progress_text() -> String:
	if layout == null:
		return "Megastructure: not generated"
	var text := "Megastructure seed %d  [%s]\n" % [structure_seed, _stage]
	if not initial_load_done and not _initial_keys.is_empty():
		var done := 0
		for key in _initial_keys:
			if _complete.has(key):
				done += 1
		text += "Initial load: %d / %d (%d%%)\n" % [done, _initial_keys.size(),
				int(100.0 * done / maxf(_initial_keys.size(), 1))]
	text += "Loaded: %d caverns, %d tubes   building: %d   applying: %d\n" % [loaded_rooms().size(),
			_complete.size() - loaded_rooms().size() - (1 if exterior != null else 0), _tasks.size() + _results.size(),
			_apply_queue.size()]
	if not _apply_queue.is_empty():
		var c: MegaChunk = _chunks.get(_apply_queue[0])
		if c != null:
			text += "Now: %s\n" % c.name
	if current_room >= 0:
		var r := layout.rooms[current_room]
		text += "In cavern %d (%s, depth %d of %d)\n" % [current_room, r.kind_name(), r.depth,
				layout.rooms[layout.core_room].depth]
	elif current_link >= 0:
		text += "In tube %d%s\n" % [current_link, " (winding)" if layout.links[current_link].winding else ""]
	return text + objectives.describe()


func _log(msg: String) -> void:
	print("[Mega] " + msg)


# ------------------------------------------------------------------ save ----

func get_state() -> Dictionary:
	return {"structure_seed": structure_seed, "objectives": objectives.get_state()}

## Restores a saved state (regenerates if the structure_seed differs). Gates,
## keys and supports in caverns that are already loaded change to match.
func set_state(state: Dictionary) -> void:
	if int(state.get("structure_seed", structure_seed)) != structure_seed or layout == null:
		generate(int(state.get("structure_seed", structure_seed)))
	objectives.set_state(state.get("objectives", {}))
	_respawn_objective_features()
	_astar = null
	_last_focus = Vector3.INF
