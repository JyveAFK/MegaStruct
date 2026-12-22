@tool
class_name MegaObjectives
extends Node
## Keeps score for every gate: key items collected, kills counted, supports
## destroyed. Survives caverns streaming in and out, and can be saved.
##
## Your own game code talks to it with:
##   report_kill(enemy.global_position)      when an enemy dies
##   collect_key(gate_id, index)             (the placeholder pickup does this)
##   support_destroyed(gate_id)              (the placeholder support does this)
##   open_gate(gate_id)                      to force a gate from a quest script

signal gate_opened(gate_id: int)
signal gate_progress(gate_id: int, have: int, need: int)

var layout: MegaLayout
## Node the layout is placed under. World positions are converted through it.
var space: Node3D
## Group that marks the player's bodies, so pickups ignore AI ships.
var player_group: StringName = &"player"
var _open: Dictionary = {}
var _progress: Dictionary = {}
var _collected: Dictionary = {}


func setup(p_layout: MegaLayout, p_space: Node3D = null) -> void:
	layout = p_layout
	space = p_space
	_open.clear()
	_progress.clear()
	_collected.clear()
	for g in layout.gates:
		_open[g.id] = false
		_progress[g.id] = 0


func open_gates() -> Dictionary:
	return _open

func is_open(gate_id: int) -> bool:
	return _open.get(gate_id, true)

func progress_of(gate_id: int) -> int:
	return _progress.get(gate_id, 0)

func required_of(gate_id: int) -> int:
	if layout == null or gate_id < 0 or gate_id >= layout.gates.size():
		return 0
	return layout.gates[gate_id].required

func is_key_collected(gate_id: int, index: int) -> bool:
	return _collected.has("%d:%d" % [gate_id, index])


func open_gate(gate_id: int) -> void:
	if not _open.has(gate_id) or _open[gate_id]:
		return
	_open[gate_id] = true
	print("[Mega] gate %d opened" % gate_id)
	gate_opened.emit(gate_id)


func _add(gate_id: int, amount: int) -> void:
	if not _open.has(gate_id) or _open[gate_id]:
		return
	var need := required_of(gate_id)
	_progress[gate_id] = mini(_progress[gate_id] + amount, need)
	gate_progress.emit(gate_id, _progress[gate_id], need)
	print("[Mega] gate %d: %s %d / %d" % [gate_id, type_name(layout.gates[gate_id].type), _progress[gate_id], need])
	if _progress[gate_id] >= need:
		open_gate(gate_id)


func collect_key(gate_id: int, index: int) -> void:
	var key := "%d:%d" % [gate_id, index]
	if _collected.has(key):
		return
	_collected[key] = true
	_add(gate_id, 1)


func support_destroyed(gate_id: int) -> void:
	var key := "%d:support" % gate_id
	if _collected.has(key):
		return
	_collected[key] = true
	_add(gate_id, required_of(gate_id))

func is_support_destroyed(gate_id: int) -> bool:
	return _collected.has("%d:support" % gate_id)


## Call when an enemy dies. Counts if it died inside a kill-count gate's cavern.
## Returns true if the kill counted towards a gate.
func report_kill(world_position: Vector3) -> bool:
	if layout == null:
		return false
	var local := space.to_local(world_position) if space != null else world_position
	var room := layout.room_at(local, layout.settings.radius())
	if room < 0:
		return false
	return report_kill_in_room(room)


func report_kill_in_room(room_id: int) -> bool:
	var r := layout.rooms[room_id]
	if r.objective_gate < 0 or r.objective_type != MegaSettings.GATE_KILL_COUNT or is_open(r.objective_gate):
		return false
	_add(r.objective_gate, 1)
	return true


## True for the player's own bodies / areas.
func is_player(node: Node) -> bool:
	var cur := node
	while cur != null:
		if cur.is_in_group(player_group):
			return true
		cur = cur.get_parent()
	return false


static func type_name(gate_type: int) -> String:
	match gate_type:
		MegaSettings.GATE_KEY_ITEMS:
			return "key items"
		MegaSettings.GATE_KILL_COUNT:
			return "kills"
		MegaSettings.GATE_DESTROY_SUPPORT:
			return "support destroyed"
	return "?"


## One line per gate, for a HUD.
func describe() -> String:
	if layout == null:
		return ""
	var text := ""
	for g in layout.gates:
		var state := "OPEN" if _open[g.id] else "%d / %d" % [_progress[g.id], g.required]
		text += "Gate %d (%s, objective in cavern %d): %s\n" % [g.id, type_name(g.type), g.key_room, state]
	return text


func get_state() -> Dictionary:
	return {"open": _open.duplicate(), "progress": _progress.duplicate(), "collected": _collected.duplicate()}

## Restores a saved state. Accepts one that went through JSON, which turns the
## gate ids into strings. Gates the state does not mention are shut.
## Call MegaStructure.set_state() instead if caverns are loaded, so the gates,
## keys and supports on screen change too.
func set_state(state: Dictionary) -> void:
	setup(layout, space)
	var open: Dictionary = state.get("open", {})
	for id in open:
		if _open.has(int(id)):
			_open[int(id)] = bool(open[id])
	var progress: Dictionary = state.get("progress", {})
	for id in progress:
		if _progress.has(int(id)):
			_progress[int(id)] = int(progress[id])
	_collected = (state.get("collected", {}) as Dictionary).duplicate()
