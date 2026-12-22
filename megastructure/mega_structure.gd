@tool
class_name MegaStructure
extends Node3D
## The megastructure. Drop this node in a scene, give it a MegaSettings, a
## seed and the node to stream around (the player's ship or the camera).
##
## The plan (every cavern, tube and gate) is made instantly from the seed. The
## outer shell is always loaded; caverns and tubes are built on worker threads
## as the player gets near and freed again behind them. Building is spread over
## frames (fltFrameBudgetMs) so nothing hitches.
##
## Progress is shown in three ways: the progress_changed signal, progress_text()
## for a HUD, and "[Mega]" log lines in the console.
##
## In the editor, press "Generate Preview" (Editor Preview group) to build it in
## the viewport. The preview is never saved into the scene; it is rebuilt from
## the seed, so what you see is exactly what you get at runtime.

enum PreviewScope {
	## The first cavern and the caverns within intLoadHops of it (what the player sees at the start).
	START_AREA,
	## Every cavern on the route from the entrance to the core.
	MAIN_ROUTE,
	## The whole structure.
	EVERYTHING,
}

## Marks the gate, key and support nodes inside chunks.
const OBJECTIVE_META := &"mega_objective"

signal generated(objLayout: MegaLayout)
signal progress_changed(strStage: String, intDone: int, intTotal: int)
## Every cavern in the first load ring is built and the player can fly.
signal initial_load_finished()
signal room_loaded(intRoomId: int, objChunk: MegaChunk)
signal room_unloaded(intRoomId: int)
signal link_loaded(intLinkId: int, objChunk: MegaChunk)
signal room_entered(intRoomId: int)
signal tube_entered(intLinkId: int)
## Spawn your own citadels / islands here if you do not use resSubstructureSceneArray.
signal substructure_anchor(intRoomId: int, nodAnchor: Marker3D, fltRadius: float)
## Spawn the enemies for a kill-count gate here.
signal kill_zone_loaded(intRoomId: int, intGateId: int, intRequired: int, objChunk: MegaChunk)
signal gate_opened(intGateId: int)

@export var objSettings: MegaSettings
@export var objParts: MegaPartSet
@export var intStructureSeed: int = 12345:
	set(intNewSeed):
		if intNewSeed == intStructureSeed:
			return
		intStructureSeed = intNewSeed
		# Changing the seed refreshes an open editor preview.
		if Engine.is_editor_hint() and _bolPreviewActive and not _bolGenerating:
			_fltPreviewRefreshIn = 0.35
## What to stream around. Usually the player's ship. Falls back to the active camera.
@export var strFocusPath: NodePath
@export var bolGenerateOnReady: bool = true

@export_group("Editor Preview")
## Builds the structure in the editor viewport.
@export_tool_button("Generate Preview", "Reload") var objGenerateButton: Callable = editor_generate
## Removes the editor preview.
@export_tool_button("Clear Preview", "Clear") var objClearButton: Callable = editor_clear
## How much of the structure the editor preview builds.
@export var intPreviewScope: PreviewScope = PreviewScope.EVERYTHING
## Also build the outer shell in the preview (it hides the inside from an outside view).
@export var bolPreviewExterior: bool = false
## Rebuild the preview automatically whenever this scene is opened in the editor.
@export var bolPreviewOnLoad: bool = false

@export_group("Streaming")
## Caverns this many tubes away from the player's cavern are loaded.
@export_range(0, 4) var intLoadHops: int = 1
## Caverns further than this are freed (keep it above intLoadHops so flying back
## and forth across a doorway does not rebuild things).
@export_range(1, 6) var intUnloadHops: int = 2
## Main-thread time per frame for turning finished geometry into nodes.
@export_range(0.5, 30.0, 0.5) var fltFrameBudgetMs: float = 4.0
## Work out geometry on worker threads. Turn off to debug the builders.
@export var bolUseThreads: bool = true
## Colour of the caps that hide unloaded caverns at the far end of a tube.
@export var colVoid: Color = Color(0.06, 0.08, 0.08)

@export_group("Physics")
@export_flags_3d_physics var intCollisionLayer: int = 1
@export_flags_3d_physics var intCollisionMask: int = 0

@export_group("Debug")
## Print the ASCII map of the layout when it is generated.
@export var bolPrintMap: bool = true
@export var bolLogChunks: bool = true

var objLayout: MegaLayout
var objObjectives: MegaObjectives
var objLibrary: MegaPartLibrary
var objExterior: MegaChunk
var intCurrentRoom: int = -1
var intCurrentLink: int = -1
var bolInitialLoadDone: bool = false

## "r12" / "l7" / "x" -> MegaChunk (complete or being applied)
var _dicChunks: Dictionary = {}
var _dicComplete: Dictionary = {}
## key -> task id, for geometry being worked out on a worker thread
var _dicTasks: Dictionary = {}
## key -> MegaPieces, finished on a thread and waiting to be applied
var _dicResults: Dictionary = {}
var _objMutex := Mutex.new()
## Keys being applied, in order.
var _strApplyQueueArray: Array[String] = []
var _strWantedArray: Array[String] = []
var _dicGateNodes: Dictionary = {}
var _objAstar: AStar3D
var _dicInitialKeys: Dictionary = {}
var _strStage: String = "idle"
var _dicStats := {"built": 0, "freed": 0, "build_ms": 0.0, "apply_ms": 0.0}
var _vc3LastFocus := Vector3.INF
var _bolEditorMode: bool = false
var _bolPreviewActive: bool = false
var _bolGenerating: bool = false
var _fltPreviewRefreshIn: float = -1.0
var _intEditorTotal: int = 0
var _intEditorStartTime: int = 0
var _intEditorReported: int = -1


func _ready() -> void:
	if Engine.is_editor_hint():
		if bolPreviewOnLoad:
			editor_generate.call_deferred()
		return
	if objSettings == null:
		objSettings = MegaSettings.new()
	if bolGenerateOnReady and not Engine.is_editor_hint():
		generate(intStructureSeed)


func _exit_tree() -> void:
	_wait_for_tasks()


# ------------------------------------------------------------- generate ----

## Throws away everything and builds the plan for a seed. Caverns then load
## around the focus over the next frames.
func generate(intNewSeed: int, bolEditorPreview: bool = false) -> void:
	_wait_for_tasks()
	clear()
	_bolGenerating = true
	intStructureSeed = intNewSeed
	_bolGenerating = false
	_bolEditorMode = bolEditorPreview
	if objSettings == null:
		objSettings = MegaSettings.new()
	_set_stage("layout", 0, 1)
	var intStartTime := Time.get_ticks_usec()
	objLayout = MegaLayout.generate(objSettings, intStructureSeed)
	var fltMs := float(Time.get_ticks_usec() - intStartTime) / 1000.0
	_log("layout: seed %d, %s, %d caverns, %d tubes, %d gates in %.1f ms" % [intStructureSeed,
			"ring maze" if objSettings.intLayoutMode == MegaSettings.LayoutMode.RING_MAZE else "grid dungeon",
			objLayout.objRoomArray.size(), objLayout.objLinkArray.size(), objLayout.dicGateArray.size(), fltMs])
	_log("hull %.0f x %.0f x %.0f m, route entrance->core passes %d caverns" % [objLayout.objHull.size.x,
			objLayout.objHull.size.y, objLayout.objHull.size.z, objLayout.intMainPathArray.size()])
	if bolPrintMap:
		print(objLayout.ascii_map())
	objLibrary = MegaPartLibrary.new(objParts, colVoid)
	objObjectives = MegaObjectives.new()
	objObjectives.name = "Objectives"
	add_child(objObjectives)
	objObjectives.setup(objLayout, self)
	objObjectives.gate_opened.connect(_on_gate_opened)
	_objAstar = null
	if not _bolEditorMode or bolPreviewExterior:
		_set_stage("exterior", 0, 1)
		_request("x", 0)
	generated.emit(objLayout)


## Frees every chunk. The plan stays until the next generate().
func clear() -> void:
	_wait_for_tasks()
	for strKey in _dicChunks:
		var objChunk: MegaChunk = _dicChunks[strKey]
		if is_instance_valid(objChunk):
			objChunk.queue_free()
	_dicChunks.clear()
	_dicComplete.clear()
	_dicResults.clear()
	_strApplyQueueArray.clear()
	_strWantedArray.clear()
	_dicGateNodes.clear()
	_dicInitialKeys.clear()
	bolInitialLoadDone = false
	intCurrentRoom = -1
	intCurrentLink = -1
	_vc3LastFocus = Vector3.INF
	objExterior = null
	if objObjectives != null:
		objObjectives.queue_free()
		objObjectives = null


func _wait_for_tasks() -> void:
	for strKey in _dicTasks:
		WorkerThreadPool.wait_for_task_completion(_dicTasks[strKey])
	_dicTasks.clear()


# -------------------------------------------------------------- streaming ----

func _process(fltDelta: float) -> void:
	if Engine.is_editor_hint() and _fltPreviewRefreshIn > 0.0:
		_fltPreviewRefreshIn -= fltDelta
		if _fltPreviewRefreshIn <= 0.0:
			editor_generate()
	if objLayout == null:
		return
	if _bolEditorMode:
		_editor_step()
		return
	if Engine.is_editor_hint():
		return
	_collect_tasks()
	var vc3Focus := focus_position()
	if vc3Focus != Vector3.INF and (_vc3LastFocus == Vector3.INF or vc3Focus.distance_squared_to(_vc3LastFocus) > 400.0):
		_vc3LastFocus = vc3Focus
		_update_wanted(vc3Focus)
	_apply(int(fltFrameBudgetMs * 1000.0))
	_report_initial_progress()


## World position the streaming follows.
func focus_position() -> Vector3:
	if not strFocusPath.is_empty():
		var nodNode := get_node_or_null(strFocusPath)
		if nodNode is Node3D:
			return (nodNode as Node3D).global_position
	var nodCamera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if nodCamera != null:
		return nodCamera.global_position
	return Vector3.INF


func _update_wanted(vc3Focus: Vector3) -> void:
	var vc3Local := to_local(vc3Focus)
	var intRoomId := objLayout.room_at(vc3Local, 0.0, intCurrentRoom)
	var intInsideLinkId := -1
	var intCentreRoomArray: Array = []
	if intRoomId >= 0:
		intCentreRoomArray.append(intRoomId)
	else:
		intInsideLinkId = objLayout.link_at(vc3Local)
		if intInsideLinkId >= 0:
			var objLink: MegaLinkData = objLayout.objLinkArray[intInsideLinkId]
			if objLink.intRoomA >= 0:
				intCentreRoomArray.append(objLink.intRoomA)
			intCentreRoomArray.append(objLink.intRoomB)
	if intCentreRoomArray.is_empty():
		# Outside, or somewhere unexpected: keep the entrance side ready.
		intCentreRoomArray.append(objLayout.intStartRoom)
	if intRoomId != intCurrentRoom:
		intCurrentRoom = intRoomId
		if intRoomId >= 0:
			_log("entered cavern %d (%s, depth %d)" % [intRoomId, objLayout.objRoomArray[intRoomId].kind_name(), objLayout.objRoomArray[intRoomId].intDepth])
			room_entered.emit(intRoomId)
	if intInsideLinkId != intCurrentLink:
		intCurrentLink = intInsideLinkId
		if intInsideLinkId >= 0:
			tube_entered.emit(intInsideLinkId)
	var dicOpenGates := objObjectives.open_gates()
	var dicLoadRooms := objLayout.rooms_within(intCentreRoomArray, intLoadHops, dicOpenGates)
	var dicKeepRooms := objLayout.rooms_within(intCentreRoomArray, maxi(intUnloadHops, intLoadHops), dicOpenGates)
	# Wanted in priority order: nearest caverns first, then their tubes.
	var intWantedRoomArray: Array = dicLoadRooms.keys()
	intWantedRoomArray.sort_custom(func(intP: int, intQ: int) -> bool:
		if dicLoadRooms[intP] != dicLoadRooms[intQ]:
			return dicLoadRooms[intP] < dicLoadRooms[intQ]
		return intP < intQ)
	var strWantedArray: Array[String] = []
	for intRoom in intWantedRoomArray:
		strWantedArray.append("r%d" % intRoom)
	for intRoom in intWantedRoomArray:
		for intLinkId in objLayout.objRoomArray[intRoom].intLinkArray:
			var strKey := "l%d" % intLinkId
			if not strWantedArray.has(strKey):
				strWantedArray.append(strKey)
	_strWantedArray = strWantedArray
	for intIndex in strWantedArray.size():
		_request(strWantedArray[intIndex], intIndex + 1)
	if not bolInitialLoadDone and _dicInitialKeys.is_empty():
		for strKey in strWantedArray:
			_dicInitialKeys[strKey] = true
	# Free what is out of range (tubes stay while either end is kept).
	for strKey in _dicChunks.keys():
		if strKey == "x":
			continue
		var intChunkId := int((strKey as String).substr(1))
		var bolStay := false
		if (strKey as String).begins_with("r"):
			bolStay = dicKeepRooms.has(intChunkId)
		else:
			var objKeptLink: MegaLinkData = objLayout.objLinkArray[intChunkId]
			bolStay = dicKeepRooms.has(objKeptLink.intRoomB) or (objKeptLink.intRoomA >= 0 and dicKeepRooms.has(objKeptLink.intRoomA))
		if not bolStay:
			_free_chunk(strKey)
	for strKey in _dicResults.keys():
		if not strWantedArray.has(strKey) and not _dicChunks.has(strKey):
			_dicResults.erase(strKey)


func _request(strKey: String, _intPriority: int) -> void:
	if _dicChunks.has(strKey) or _dicTasks.has(strKey) or _dicResults.has(strKey):
		return
	if bolUseThreads:
		_dicTasks[strKey] = WorkerThreadPool.add_task(_compute.bind(strKey), false, "Mega " + strKey)
	else:
		_compute(strKey)


## Runs on a worker thread: works out the geometry, touches no nodes.
func _compute(strKey: String) -> void:
	var objPieces: MegaPieces
	var bolPlaceholderSubs := objParts == null or objParts.resSubstructureSceneArray.is_empty()
	if strKey == "x":
		objPieces = MegaExteriorBuilder.build(objLayout)
	elif strKey.begins_with("r"):
		objPieces = MegaRoomBuilder.build(objLayout.objRoomArray[int(strKey.substr(1))], objLayout, bolPlaceholderSubs)
	else:
		objPieces = MegaLinkBuilder.build(objLayout.objLinkArray[int(strKey.substr(1))], objLayout)
	_objMutex.lock()
	_dicResults[strKey] = objPieces
	_objMutex.unlock()


func _collect_tasks() -> void:
	for strKey in _dicTasks.keys():
		if WorkerThreadPool.is_task_completed(_dicTasks[strKey]):
			WorkerThreadPool.wait_for_task_completion(_dicTasks[strKey])
			_dicTasks.erase(strKey)
	_objMutex.lock()
	var strReadyArray: Array = _dicResults.keys()
	_objMutex.unlock()
	# Start applying in priority order.
	strReadyArray.sort_custom(func(strP: String, strQ: String) -> bool:
		if strP == "x" or strQ == "x":
			return strP == "x"
		var intOrderP := _strWantedArray.find(strP)
		var intOrderQ := _strWantedArray.find(strQ)
		intOrderP = 9999 if intOrderP < 0 else intOrderP
		intOrderQ = 9999 if intOrderQ < 0 else intOrderQ
		return intOrderP < intOrderQ)
	for strKey in strReadyArray:
		if _dicTasks.has(strKey):
			continue
		if strKey != "x" and not _strWantedArray.has(strKey):
			_objMutex.lock()
			_dicResults.erase(strKey)
			_objMutex.unlock()
			continue
		_objMutex.lock()
		var objPieces: MegaPieces = _dicResults[strKey]
		_dicResults.erase(strKey)
		_objMutex.unlock()
		_start_chunk(strKey, objPieces)


func _start_chunk(strKey: String, objPieces: MegaPieces) -> void:
	var objChunk := MegaChunk.new()
	objChunk.name = "Exterior" if strKey == "x" else ("Cavern_%s" % strKey.substr(1) if strKey.begins_with("r")
			else "Tube_%s" % strKey.substr(1))
	objChunk.strKind = "exterior" if strKey == "x" else ("room" if strKey.begins_with("r") else "link")
	objChunk.intDataId = -1 if strKey == "x" else int(strKey.substr(1))
	objChunk.visible = false
	add_child(objChunk)
	objChunk.begin(objPieces, objLibrary, self, intCollisionLayer, intCollisionMask)
	objChunk.set_meta("build_ms", objPieces.fltBuildMs)
	objChunk.set_meta("instances", objPieces.count())
	_dicChunks[strKey] = objChunk
	_strApplyQueueArray.append(strKey)
	_dicStats.build_ms += objPieces.fltBuildMs


func _apply(intBudgetUsec: int) -> void:
	var intStartTime := Time.get_ticks_usec()
	while not _strApplyQueueArray.is_empty():
		var strKey: String = _strApplyQueueArray[0]
		var objChunk: MegaChunk = _dicChunks.get(strKey)
		if objChunk == null or not is_instance_valid(objChunk):
			_strApplyQueueArray.remove_at(0)
			continue
		var intBudgetLeft := intBudgetUsec - (Time.get_ticks_usec() - intStartTime)
		if intBudgetLeft <= 0:
			break
		if objChunk.step(intBudgetLeft):
			_strApplyQueueArray.remove_at(0)
			_finish_chunk(strKey, objChunk)


func _finish_chunk(strKey: String, objChunk: MegaChunk) -> void:
	objChunk.visible = true
	_dicComplete[strKey] = true
	_dicStats.built += 1
	_dicStats.apply_ms += objChunk.fltApplyMs
	if bolLogChunks and not _bolEditorMode:
		_log("built %s: %d parts, %d colliders, %.1f ms on thread + %.1f ms applying (%d loaded, %d queued)" % [
				objChunk.name, objChunk.intInstanceCount, objChunk.intColliderCount, objChunk.get_meta("build_ms"),
				objChunk.fltApplyMs, _dicComplete.size(), _strApplyQueueArray.size() + _dicTasks.size()])
	if strKey == "x":
		objExterior = objChunk
		_set_stage("caverns", 0, 0)
		return
	if objChunk.strKind == "room":
		_add_room_fog(objChunk)
		_refresh_caps(objChunk.intDataId)
		room_loaded.emit(objChunk.intDataId, objChunk)
	else:
		link_loaded.emit(objChunk.intDataId, objChunk)


func _free_chunk(strKey: String) -> void:
	var objChunk: MegaChunk = _dicChunks[strKey]
	_dicChunks.erase(strKey)
	_dicComplete.erase(strKey)
	_strApplyQueueArray.erase(strKey)
	if is_instance_valid(objChunk):
		objChunk.queue_free()
	_dicStats.freed += 1
	if strKey.begins_with("r"):
		var intRoomId := int(strKey.substr(1))
		_refresh_caps(intRoomId, true)
		room_unloaded.emit(intRoomId)
	if bolLogChunks:
		_log("freed %s" % objChunk.name)


func is_room_loaded(intRoomId: int) -> bool:
	return _dicComplete.has("r%d" % intRoomId)

func is_link_loaded(intLinkId: int) -> bool:
	return _dicComplete.has("l%d" % intLinkId)

func loaded_keys() -> Array:
	return _dicComplete.keys()

func loaded_rooms() -> Array[int]:
	var intRoomArray: Array[int] = []
	for strKey in _dicComplete:
		if (strKey as String).begins_with("r"):
			intRoomArray.append(int((strKey as String).substr(1)))
	intRoomArray.sort()
	return intRoomArray

func busy() -> bool:
	return not _dicTasks.is_empty() or not _dicResults.is_empty() or not _strApplyQueueArray.is_empty()


func _refresh_caps(intRoomId: int, bolFreeing: bool = false) -> void:
	var bolLoaded := is_room_loaded(intRoomId) and not bolFreeing
	for intLinkId in objLayout.objRoomArray[intRoomId].intLinkArray:
		var objChunk: MegaChunk = _dicChunks.get("l%d" % intLinkId)
		if objChunk == null or not is_instance_valid(objChunk):
			continue
		var objLink: MegaLinkData = objLayout.objLinkArray[intLinkId]
		if objLink.intRoomB == intRoomId:
			objChunk.set_cap_visible(1, not bolLoaded)
		if objLink.intRoomA == intRoomId:
			objChunk.set_cap_visible(0, not bolLoaded)


func _add_room_fog(objChunk: MegaChunk) -> void:
	if not objSettings.bolRoomFog:
		return
	var objRoom := objLayout.objRoomArray[objChunk.intDataId]
	var nodFog := FogVolume.new()
	nodFog.size = objRoom.vc3Half * 2.0
	var resMaterial := FogMaterial.new()
	resMaterial.density = objSettings.fltRoomFogDensity
	var colTheme := objSettings.theme_color(objRoom.intTheme)
	resMaterial.albedo = Color(colTheme.r * 0.6, colTheme.g * 0.6, colTheme.b * 0.6)
	nodFog.material = resMaterial
	objChunk.add_child(nodFog)


# ---------------------------------------------------------- editor preview ----

## Builds the structure in place without a player (used by the editor button,
## and callable from your own tools). Spread over frames with progress logs.
func editor_generate() -> void:
	if not is_inside_tree():
		return
	_fltPreviewRefreshIn = -1.0
	generate(intStructureSeed, true)
	_bolPreviewActive = true
	var dicPreviewRooms: Dictionary = {}
	match intPreviewScope:
		PreviewScope.START_AREA:
			dicPreviewRooms = objLayout.rooms_within([objLayout.intStartRoom], intLoadHops, objObjectives.open_gates())
		PreviewScope.MAIN_ROUTE:
			for intRoom in objLayout.intMainPathArray:
				dicPreviewRooms[intRoom] = true
		_:
			for objRoom in objLayout.objRoomArray:
				dicPreviewRooms[objRoom.intId] = true
	var strKeyArray: Array[String] = []
	var intIdArray: Array = dicPreviewRooms.keys()
	intIdArray.sort()
	for intRoom in intIdArray:
		strKeyArray.append("r%d" % intRoom)
	for objLink in objLayout.objLinkArray:
		if dicPreviewRooms.has(objLink.intRoomB) or (objLink.intRoomA >= 0 and dicPreviewRooms.has(objLink.intRoomA)):
			strKeyArray.append("l%d" % objLink.intId)
	_strWantedArray = strKeyArray
	for strKey in strKeyArray:
		_request(strKey, 0)
	_intEditorTotal = strKeyArray.size() + (1 if bolPreviewExterior else 0)
	_intEditorStartTime = Time.get_ticks_msec()
	_intEditorReported = -1
	_log("editor preview: building %d caverns and %d tubes%s (scope %s)" % [intIdArray.size(),
			strKeyArray.size() - intIdArray.size(), " + exterior" if bolPreviewExterior else "",
			PreviewScope.keys()[intPreviewScope]])


## Removes the editor preview.
func editor_clear() -> void:
	clear()
	objLayout = null
	_bolEditorMode = false
	_bolPreviewActive = false
	_log("editor preview cleared")


func _editor_step() -> void:
	_collect_tasks()
	_apply(int(maxf(fltFrameBudgetMs, 12.0) * 1000.0))
	var intDone := _dicComplete.size()
	if intDone != _intEditorReported:
		_intEditorReported = intDone
		var intPercent := int(100.0 * intDone / maxf(_intEditorTotal, 1))
		var strNow := ""
		if not _strApplyQueueArray.is_empty() and _dicChunks.has(_strApplyQueueArray[0]):
			strNow = " - applying " + (_dicChunks[_strApplyQueueArray[0]] as Node).name
		_set_stage("preview", intDone, _intEditorTotal)
		if intDone == 0 or intDone == _intEditorTotal or intDone % 5 == 0:
			_log("editor preview %d / %d (%d%%)%s" % [intDone, _intEditorTotal, intPercent, strNow])
	if intDone >= _intEditorTotal and not busy():
		_bolEditorMode = false
		_set_stage("preview ready", intDone, _intEditorTotal)
		_log("editor preview ready: %d chunks in %d ms" % [intDone, Time.get_ticks_msec() - _intEditorStartTime])


# --------------------------------------------------------------- features ----

## Called by MegaChunk for each placement that needs a real node.
func spawn_feature(objChunk: MegaChunk, dicSpawn: Dictionary) -> void:
	var trnTransform: Transform3D = dicSpawn.xf
	match dicSpawn.type:
		"cap":
			var resMesh := BoxMesh.new()
			var fltRadius: float = dicSpawn.radius
			resMesh.size = Vector3(fltRadius * 2.6, fltRadius * 2.6, fltRadius * 0.05)
			var nodCap := MeshInstance3D.new()
			nodCap.name = "Cap%d" % dicSpawn.end
			nodCap.mesh = resMesh
			nodCap.material_override = objLibrary.resCapMaterial
			nodCap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			nodCap.transform = trnTransform
			objChunk.add_child(nodCap)
			objChunk.dicCaps[dicSpawn.end] = nodCap
			var objLink: MegaLinkData = objLayout.objLinkArray[objChunk.intDataId]
			var intRoomId := objLink.intRoomA if dicSpawn.end == 0 else objLink.intRoomB
			nodCap.visible = intRoomId >= 0 and not is_room_loaded(intRoomId)
		"gate":
			var intGateId: int = dicSpawn.gate
			var nodNode: Node3D
			if objParts != null and not objParts.resGateSceneArray.is_empty():
				nodNode = objParts.resGateSceneArray[intGateId % objParts.resGateSceneArray.size()].instantiate()
				var fltGateScale := float(dicSpawn.radius) / maxf(objParts.fltGateRadius, 0.001)
				trnTransform = trnTransform.scaled_local(Vector3.ONE * fltGateScale)
			else:
				var objGate := MegaGate.new()
				objGate.setup(intGateId, dicSpawn.radius, objLibrary.resWallMaterial, intCollisionLayer, intCollisionMask)
				nodNode = objGate
			nodNode.name = "Gate%d" % intGateId
			nodNode.transform = trnTransform
			nodNode.set_meta("gate_id", intGateId)
			nodNode.set_meta(OBJECTIVE_META, true)
			objChunk.add_child(nodNode)
			if nodNode.has_method("set_open"):
				nodNode.call("set_open", objObjectives.is_open(intGateId), true)
			elif objObjectives.is_open(intGateId):
				nodNode.queue_free()
				return
			if not _dicGateNodes.has(intGateId):
				_dicGateNodes[intGateId] = []
			_dicGateNodes[intGateId].append(nodNode)
		"key":
			if objObjectives.is_key_collected(dicSpawn.gate, dicSpawn.index):
				return
			var nodNode: Node3D
			if objParts != null and objParts.resKeyPickupScene != null:
				nodNode = objParts.resKeyPickupScene.instantiate()
				var intKeyGateId: int = dicSpawn.gate
				var intKeyIndex: int = dicSpawn.index
				if nodNode is Area3D:
					var nodArea := nodNode as Area3D
					var objOnGrab := func(nodOther: Node) -> void:
						if objObjectives.is_player(nodOther) and is_instance_valid(nodArea):
							objObjectives.collect_key(intKeyGateId, intKeyIndex)
							nodArea.queue_free()
					nodArea.body_entered.connect(objOnGrab)
					nodArea.area_entered.connect(objOnGrab)
				if nodNode.has_signal("collected"):
					nodNode.connect("collected", func(_varUnusedA = null, _varUnusedB = null) -> void: objObjectives.collect_key(intKeyGateId, intKeyIndex))
			else:
				var objPickup := MegaKeyPickup.new()
				objPickup.setup(dicSpawn.gate, dicSpawn.index, dicSpawn.radius, objObjectives,
						objSettings.theme_color(objLayout.objRoomArray[objChunk.intDataId].intTheme))
				nodNode = objPickup
			nodNode.name = "Key_%d_%d" % [dicSpawn.gate, dicSpawn.index]
			nodNode.set_meta(OBJECTIVE_META, true)
			nodNode.transform = trnTransform
			objChunk.add_child(nodNode)
		"support":
			var nodNode: Node3D
			var intSupportGateId: int = dicSpawn.gate
			# The placeholder shows its own stumps; a custom scene just stays gone.
			if objParts != null and objParts.resSupportScene != null and objObjectives.is_support_destroyed(intSupportGateId):
				return
			if objParts != null and objParts.resSupportScene != null:
				nodNode = objParts.resSupportScene.instantiate()
				if nodNode.has_signal("destroyed"):
					nodNode.connect("destroyed", func(_varUnusedA = null) -> void: objObjectives.support_destroyed(intSupportGateId))
			else:
				var objSupport := MegaDestructibleSupport.new()
				objSupport.setup(intSupportGateId, dicSpawn.size, objSettings.fltSupportHp, objObjectives, objLibrary.resWallMaterial,
						intCollisionLayer, intCollisionMask)
				nodNode = objSupport
			nodNode.name = "Support_%d" % intSupportGateId
			nodNode.set_meta(OBJECTIVE_META, true)
			nodNode.transform = trnTransform
			objChunk.add_child(nodNode)
		"kill_zone":
			var nodMarker := Marker3D.new()
			nodMarker.name = "KillZone_%d" % dicSpawn.gate
			nodMarker.set_meta("gate_id", dicSpawn.gate)
			nodMarker.set_meta("required", dicSpawn.required)
			nodMarker.transform = trnTransform
			objChunk.add_child(nodMarker)
			kill_zone_loaded.emit.call_deferred(objChunk.intDataId, dicSpawn.gate, dicSpawn.required, objChunk)
		"substructure":
			var nodAnchor := Marker3D.new()
			nodAnchor.name = "Substructure_%d" % dicSpawn.index
			nodAnchor.transform = trnTransform
			nodAnchor.set_meta("radius", dicSpawn.radius)
			nodAnchor.set_meta("tether", dicSpawn.tether)
			objChunk.add_child(nodAnchor)
			if objParts != null and not objParts.resSubstructureSceneArray.is_empty():
				var objRoom := objLayout.objRoomArray[objChunk.intDataId]
				var intPick := MegaLayout.mix_seed(objRoom.intRoomSeed, dicSpawn.index) % objParts.resSubstructureSceneArray.size()
				var nodNode: Node = objParts.resSubstructureSceneArray[intPick].instantiate()
				if nodNode is Node3D:
					(nodNode as Node3D).scale = Vector3.ONE * objParts.fltSubstructureScale
				nodAnchor.add_child(nodNode)
			substructure_anchor.emit.call_deferred(objChunk.intDataId, nodAnchor, dicSpawn.radius)


## Rebuilds the gates, keys and supports of every loaded chunk so they match
## the objectives. Used after loading a save.
func _respawn_objective_features() -> void:
	_dicGateNodes.clear()
	for objChunk: MegaChunk in _dicChunks.values():
		for nodChild in objChunk.get_children():
			if nodChild.has_meta(OBJECTIVE_META):
				objChunk.remove_child(nodChild)
				nodChild.queue_free()
		for dicSpawn: Dictionary in objChunk.dicSpawnedArray:
			if dicSpawn.type in ["gate", "key", "support"]:
				spawn_feature(objChunk, dicSpawn)


func _on_gate_opened(intGateId: int) -> void:
	for nodGate in _dicGateNodes.get(intGateId, []):
		if not is_instance_valid(nodGate):
			continue
		if nodGate.has_method("set_open"):
			nodGate.call("set_open", true, false)
		else:
			nodGate.queue_free()
	if _objAstar != null:
		objLayout.set_astar_gate(_objAstar, intGateId, true)
	gate_opened.emit(intGateId)
	# Caverns behind the gate may now be in range.
	_vc3LastFocus = Vector3.INF


# --------------------------------------------------------------- queries ----

## Where to put the player's ship: just outside the entrance, facing in (-Z forward).
func get_entry_transform(fltDistanceOut: float = -1.0) -> Transform3D:
	var objLink: MegaLinkData = objLayout.objLinkArray[objLayout.intEntranceLink]
	var fltDistance := objLink.fltRadius * 3.0 if fltDistanceOut < 0.0 else fltDistanceOut
	var vc3Position := objLink.vc3PortA + objLayout.vc3EntranceDirection * fltDistance
	var trnBasis := Basis.looking_at(-objLayout.vc3EntranceDirection, Vector3.UP)
	return global_transform * Transform3D(trnBasis, vc3Position)


## Inside the first cavern, just past the entrance opening, facing the room (-Z forward).
func get_start_transform() -> Transform3D:
	var objLink: MegaLinkData = objLayout.objLinkArray[objLayout.intEntranceLink]
	var vc3Position := objLink.vc3PortB - objLayout.vc3EntranceDirection * objLink.fltRadius * 3.0
	var trnBasis := Basis.looking_at(-objLayout.vc3EntranceDirection, Vector3.UP)
	return global_transform * Transform3D(trnBasis, vc3Position)


## Flight route for AI ships through caverns and tubes (closed gates avoided).
## Returns world-space points; empty when there is no route.
func get_route(vc3FromWorld: Vector3, vc3ToWorld: Vector3) -> PackedVector3Array:
	var objAstar := get_astar()
	var intFromPoint := objAstar.get_closest_point(to_local(vc3FromWorld))
	var intToPoint := objAstar.get_closest_point(to_local(vc3ToWorld))
	var vc3PathArray := objAstar.get_point_path(intFromPoint, intToPoint)
	for intIndex in vc3PathArray.size():
		vc3PathArray[intIndex] = to_global(vc3PathArray[intIndex])
	return vc3PathArray


func get_astar() -> AStar3D:
	if _objAstar == null:
		_objAstar = objLayout.build_astar()
		for dicGate in objLayout.dicGateArray:
			objLayout.set_astar_gate(_objAstar, dicGate.id, objObjectives.is_open(dicGate.id))
	return _objAstar


## Call when an enemy dies; counts towards kill-count gates.
func report_kill(vc3WorldPosition: Vector3) -> bool:
	return objObjectives.report_kill(vc3WorldPosition)


# --------------------------------------------------------------- progress ----

func _set_stage(strStage: String, intDone: int, intTotal: int) -> void:
	_strStage = strStage
	progress_changed.emit(strStage, intDone, intTotal)


func _report_initial_progress() -> void:
	if bolInitialLoadDone or _dicInitialKeys.is_empty() or objExterior == null:
		return
	var intDone := 0
	for strKey in _dicInitialKeys:
		if _dicComplete.has(strKey):
			intDone += 1
	var intTotal := _dicInitialKeys.size()
	if intDone != int(get_meta("_last_done", -1)):
		set_meta("_last_done", intDone)
		_set_stage("caverns", intDone, intTotal)
		_log("initial load %d / %d (%d%%)" % [intDone, intTotal, int(100.0 * intDone / maxf(intTotal, 1))])
	if intDone >= intTotal:
		bolInitialLoadDone = true
		_set_stage("ready", intTotal, intTotal)
		_log("ready: %d chunks, %.0f ms thread time, %.0f ms main-thread time" % [_dicStats.built,
				_dicStats.build_ms, _dicStats.apply_ms])
		initial_load_finished.emit()


## Multi-line status for a HUD.
func progress_text() -> String:
	if objLayout == null:
		return "Megastructure: not generated"
	var strText := "Megastructure seed %d  [%s]\n" % [intStructureSeed, _strStage]
	if not bolInitialLoadDone and not _dicInitialKeys.is_empty():
		var intDone := 0
		for strKey in _dicInitialKeys:
			if _dicComplete.has(strKey):
				intDone += 1
		strText += "Initial load: %d / %d (%d%%)\n" % [intDone, _dicInitialKeys.size(),
				int(100.0 * intDone / maxf(_dicInitialKeys.size(), 1))]
	strText += "Loaded: %d caverns, %d tubes   building: %d   applying: %d\n" % [loaded_rooms().size(),
			_dicComplete.size() - loaded_rooms().size() - (1 if objExterior != null else 0), _dicTasks.size() + _dicResults.size(),
			_strApplyQueueArray.size()]
	if not _strApplyQueueArray.is_empty():
		var objChunk: MegaChunk = _dicChunks.get(_strApplyQueueArray[0])
		if objChunk != null:
			strText += "Now: %s\n" % objChunk.name
	if intCurrentRoom >= 0:
		var objRoom := objLayout.objRoomArray[intCurrentRoom]
		strText += "In cavern %d (%s, depth %d of %d)\n" % [intCurrentRoom, objRoom.kind_name(), objRoom.intDepth,
				objLayout.objRoomArray[objLayout.intCoreRoom].intDepth]
	elif intCurrentLink >= 0:
		strText += "In tube %d%s\n" % [intCurrentLink, " (winding)" if objLayout.objLinkArray[intCurrentLink].bolWinding else ""]
	return strText + objObjectives.describe()


func _log(strMessage: String) -> void:
	print("[Mega] " + strMessage)


# ------------------------------------------------------------------ save ----

func get_state() -> Dictionary:
	return {"structure_seed": intStructureSeed, "objectives": objObjectives.get_state()}

## Restores a saved state (regenerates if the seed differs). Gates,
## keys and supports in caverns that are already loaded change to match.
func set_state(dicState: Dictionary) -> void:
	if int(dicState.get("structure_seed", intStructureSeed)) != intStructureSeed or objLayout == null:
		generate(int(dicState.get("structure_seed", intStructureSeed)))
	objObjectives.set_state(dicState.get("objectives", {}))
	_respawn_objective_features()
	_objAstar = null
	_vc3LastFocus = Vector3.INF
