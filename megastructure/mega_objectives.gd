@tool
class_name MegaObjectives
extends Node
## Keeps score for every gate: key items collected, kills counted, supports
## destroyed. Survives caverns streaming in and out, and can be saved.
##
## Your own game code talks to it with:
##   report_kill(enemy.global_position)      when an enemy dies
##   collect_key(intGateId, index)             (the placeholder pickup does this)
##   support_destroyed(intGateId)              (the placeholder support does this)
##   open_gate(intGateId)                      to force a gate from a quest script

signal gate_opened(intGateId: int)
signal gate_progress(intGateId: int, intHave: int, intNeeded: int)

var objLayout: MegaLayout
## Node the layout is placed under. World positions are converted through it.
var nodSpace: Node3D
## Group that marks the player's bodies, so pickups ignore AI ships.
var strPlayerGroup: StringName = &"player"
var _dicOpen: Dictionary = {}
var _dicProgress: Dictionary = {}
var _dicCollected: Dictionary = {}


func setup(objNewLayout: MegaLayout, nodNewSpace: Node3D = null) -> void:
	objLayout = objNewLayout
	nodSpace = nodNewSpace
	_dicOpen.clear()
	_dicProgress.clear()
	_dicCollected.clear()
	for dicGate in objLayout.dicGateArray:
		_dicOpen[dicGate.id] = false
		_dicProgress[dicGate.id] = 0


func open_gates() -> Dictionary:
	return _dicOpen

func is_open(intGateId: int) -> bool:
	return _dicOpen.get(intGateId, true)

func progress_of(intGateId: int) -> int:
	return _dicProgress.get(intGateId, 0)

func required_of(intGateId: int) -> int:
	if objLayout == null or intGateId < 0 or intGateId >= objLayout.dicGateArray.size():
		return 0
	return objLayout.dicGateArray[intGateId].required

func is_key_collected(intGateId: int, intIndex: int) -> bool:
	return _dicCollected.has("%d:%d" % [intGateId, intIndex])


func open_gate(intGateId: int) -> void:
	if not _dicOpen.has(intGateId) or _dicOpen[intGateId]:
		return
	_dicOpen[intGateId] = true
	print("[Mega] gate %d opened" % intGateId)
	gate_opened.emit(intGateId)


func _add(intGateId: int, intAmount: int) -> void:
	if not _dicOpen.has(intGateId) or _dicOpen[intGateId]:
		return
	var intNeeded := required_of(intGateId)
	_dicProgress[intGateId] = mini(_dicProgress[intGateId] + intAmount, intNeeded)
	gate_progress.emit(intGateId, _dicProgress[intGateId], intNeeded)
	print("[Mega] gate %d: %s %d / %d" % [intGateId, type_name(objLayout.dicGateArray[intGateId].type), _dicProgress[intGateId], intNeeded])
	if _dicProgress[intGateId] >= intNeeded:
		open_gate(intGateId)


func collect_key(intGateId: int, intIndex: int) -> void:
	var strKey := "%d:%d" % [intGateId, intIndex]
	if _dicCollected.has(strKey):
		return
	_dicCollected[strKey] = true
	_add(intGateId, 1)


func support_destroyed(intGateId: int) -> void:
	var strKey := "%d:support" % intGateId
	if _dicCollected.has(strKey):
		return
	_dicCollected[strKey] = true
	_add(intGateId, required_of(intGateId))

func is_support_destroyed(intGateId: int) -> bool:
	return _dicCollected.has("%d:support" % intGateId)


## Call when an enemy dies. Counts if it died inside a kill-count gate's cavern.
## Returns true if the kill counted towards a gate.
func report_kill(vc3WorldPosition: Vector3) -> bool:
	if objLayout == null:
		return false
	var vc3Local := nodSpace.to_local(vc3WorldPosition) if nodSpace != null else vc3WorldPosition
	var intRoomId := objLayout.room_at(vc3Local, objLayout.objSettings.radius())
	if intRoomId < 0:
		return false
	return report_kill_in_room(intRoomId)


func report_kill_in_room(intRoomId: int) -> bool:
	var objRoom := objLayout.objRoomArray[intRoomId]
	if objRoom.intObjectiveGate < 0 or objRoom.intObjectiveType != MegaSettings.GATE_KILL_COUNT or is_open(objRoom.intObjectiveGate):
		return false
	_add(objRoom.intObjectiveGate, 1)
	return true


## True for the player's own bodies / areas.
func is_player(nodNode: Node) -> bool:
	var nodCurrent := nodNode
	while nodCurrent != null:
		if nodCurrent.is_in_group(strPlayerGroup):
			return true
		nodCurrent = nodCurrent.get_parent()
	return false


static func type_name(intGateType: int) -> String:
	match intGateType:
		MegaSettings.GATE_KEY_ITEMS:
			return "key items"
		MegaSettings.GATE_KILL_COUNT:
			return "kills"
		MegaSettings.GATE_DESTROY_SUPPORT:
			return "support destroyed"
	return "?"


## One line per gate, for a HUD.
func describe() -> String:
	if objLayout == null:
		return ""
	var strText := ""
	for dicGate in objLayout.dicGateArray:
		var strGateState := "OPEN" if _dicOpen[dicGate.id] else "%d / %d" % [_dicProgress[dicGate.id], dicGate.required]
		strText += "Gate %d (%s, objective in cavern %d): %s\n" % [dicGate.id, type_name(dicGate.type), dicGate.key_room, strGateState]
	return strText


func get_state() -> Dictionary:
	return {"open": _dicOpen.duplicate(), "progress": _dicProgress.duplicate(), "collected": _dicCollected.duplicate()}

## Restores a saved state. Accepts one that went through JSON, which turns the
## gate ids into strings. Gates the state does not mention are shut.
## Call MegaStructure.set_state() instead if caverns are loaded, so the gates,
## keys and supports on screen change too.
func set_state(dicState: Dictionary) -> void:
	setup(objLayout, nodSpace)
	var dicSavedOpen: Dictionary = dicState.get("open", {})
	for varId in dicSavedOpen:
		if _dicOpen.has(int(varId)):
			_dicOpen[int(varId)] = bool(dicSavedOpen[varId])
	var dicSavedProgress: Dictionary = dicState.get("progress", {})
	for varId in dicSavedProgress:
		if _dicProgress.has(int(varId)):
			_dicProgress[int(varId)] = int(dicSavedProgress[varId])
	_dicCollected = (dicState.get("collected", {}) as Dictionary).duplicate()
