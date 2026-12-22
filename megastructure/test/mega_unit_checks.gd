extends SceneTree
## Headless checks for the megastructure module. Run with:
##   godot --headless --script res://megastructure/test/mega_unit_checks.gd
## Exit code 0 = all passed.

var intPassed := 0
var intFailed := 0
var _strSection := ""


func _initialize() -> void:
	_run.call_deferred()


func check(bolCondition: bool, strWhat: String) -> void:
	if bolCondition:
		intPassed += 1
	else:
		intFailed += 1
		print("  FAIL [%s] %s" % [_strSection, strWhat])


func section(strName: String) -> void:
	_strSection = strName
	print("-- " + strName)


func grid_settings() -> MegaSettings:
	return MegaSettings.new()


func ring_settings() -> MegaSettings:
	var objSettings := MegaSettings.new()
	objSettings.intLayoutMode = MegaSettings.LayoutMode.RING_MAZE
	return objSettings


func _run() -> void:
	var intStartTime := Time.get_ticks_msec()
	for strMode in ["grid", "ring"]:
		for intSeed in [1, 7, 42, 1234, 99999]:
			var objSettings := grid_settings() if strMode == "grid" else ring_settings()
			_layout_checks(objSettings, intSeed, "%s seed %d" % [strMode, intSeed])
	_variant_checks()
	_builder_checks()
	_objective_checks()
	_jitter_checks()
	await _streaming_checks()
	await _preview_checks()
	await _save_checks()
	print("\n%d passed, %d failed (%d ms)" % [intPassed, intFailed, Time.get_ticks_msec() - intStartTime])
	quit(0 if intFailed == 0 else 1)


# ----------------------------------------------------------------- layout ----

func _reach(objLayout: MegaLayout, dicClosedGates: Dictionary) -> Dictionary:
	var dicOpenGates: Dictionary = {}
	for dicGate in objLayout.dicGateArray:
		dicOpenGates[dicGate.id] = not dicClosedGates.has(dicGate.id)
	return objLayout.rooms_within([objLayout.intStartRoom], 100000, dicOpenGates)


func _layout_checks(objSettings: MegaSettings, intSeed: int, strLabel: String) -> void:
	section(strLabel)
	var intStartTime := Time.get_ticks_usec()
	var objLayout := MegaLayout.generate(objSettings, intSeed)
	var fltMs := float(Time.get_ticks_usec() - intStartTime) / 1000.0
	check(fltMs < 500.0, "layout took %.1f ms" % fltMs)
	check(objLayout.objRoomArray.size() >= 6, "at least 6 caverns (got %d)" % objLayout.objRoomArray.size())
	check(MegaLayout.generate(objSettings, intSeed).fingerprint() == objLayout.fingerprint(), "same seed gives the same plan")
	check(MegaLayout.generate(objSettings, intSeed + 1).fingerprint() != objLayout.fingerprint(), "a different seed gives a different plan")
	# Everything is connected and the core is reachable with every gate open.
	var dicAllRooms := _reach(objLayout, {})
	check(dicAllRooms.size() == objLayout.objRoomArray.size(), "every cavern reachable (%d of %d)" % [dicAllRooms.size(), objLayout.objRoomArray.size()])
	check(dicAllRooms.has(objLayout.intCoreRoom), "core reachable")
	check(objLayout.intMainPathArray.size() >= 2 and objLayout.intMainPathArray[objLayout.intMainPathArray.size() - 1] == objLayout.intCoreRoom,
			"main path ends at the core")
	# Dead ends exist somewhere across seeds, so just count them for the log.
	var intDeadEndCount := 0
	for objEachRoom in objLayout.objRoomArray:
		if objEachRoom.intKind == MegaRoomData.Kind.DEAD_END:
			intDeadEndCount += 1
	# Gates: each one blocks the core, and its objective is reachable with it
	# (and every later gate) still shut.
	for dicGate in objLayout.dicGateArray:
		var dicClosedGates: Dictionary = {}
		for intLaterGate in range(dicGate.id, objLayout.dicGateArray.size()):
			dicClosedGates[intLaterGate] = true
		var dicReachRooms := _reach(objLayout, dicClosedGates)
		check(dicReachRooms.has(dicGate.key_room), "gate %d objective (cavern %d) reachable before it opens" % [dicGate.id, dicGate.key_room])
		check(not _reach(objLayout, {dicGate.id: true}).has(objLayout.intCoreRoom), "gate %d really blocks the core" % dicGate.id)
		check(dicGate.required >= 1, "gate %d needs at least 1" % dicGate.id)
		check(objLayout.objRoomArray[dicGate.key_room].intObjectiveGate == dicGate.id, "gate %d objective recorded on its cavern" % dicGate.id)
	check(objLayout.dicGateArray.size() >= 1, "at least one gate placed (got %d)" % objLayout.dicGateArray.size())
	# Openings sit on walls, inside the wall area, and match their tube ends.
	var fltTile := objSettings.tile()
	for objRoom in objLayout.objRoomArray:
		for dicPort in objRoom.dicPortArray:
			var intAxis: int = dicPort.wall >> 1
			var vc3PortLocal: Vector3 = dicPort.local
			var bolOnWall := is_equal_approx(absf(vc3PortLocal[intAxis]), objRoom.vc3Half[intAxis])
			var bolInside := true
			for intOtherAxis in 3:
				if intOtherAxis != intAxis and absf(vc3PortLocal[intOtherAxis]) + float(dicPort.radius) > objRoom.vc3Half[intOtherAxis] + 0.01:
					bolInside = false
			check(bolOnWall and bolInside, "cavern %d opening for tube %d sits inside its wall" % [objRoom.intId, dicPort.link])
			var objLink: MegaLinkData = objLayout.objLinkArray[dicPort.link]
			var vc3World := objRoom.to_world(vc3PortLocal)
			var vc3TubeEnd := objLink.vc3PortA if objLink.intRoomA == objRoom.intId else objLink.vc3PortB
			check(vc3World.distance_to(vc3TubeEnd) < 0.5, "tube %d end matches its opening in cavern %d" % [objLink.intId, objRoom.intId])
		# Openings on the same wall do not overlap.
		for intIndex in objRoom.dicPortArray.size():
			for intOther in range(intIndex + 1, objRoom.dicPortArray.size()):
				var dicFirstPort: Dictionary = objRoom.dicPortArray[intIndex]
				var dicSecondPort: Dictionary = objRoom.dicPortArray[intOther]
				if dicFirstPort.wall != dicSecondPort.wall:
					continue
				var vc3Offset: Vector3 = dicFirstPort.local - dicSecondPort.local
				vc3Offset[dicFirstPort.wall >> 1] = 0.0
				check(vc3Offset.length() >= float(dicFirstPort.radius) + float(dicSecondPort.radius) + fltTile * 0.5,
						"cavern %d openings %d and %d do not overlap" % [objRoom.intId, dicFirstPort.link, dicSecondPort.link])
	# Tubes stay out of other caverns and away from each other.
	var fltWorstGap := INF
	for objLink in objLayout.objLinkArray:
		check(objLink.vc3PathArray.size() >= 2, "tube %d has a path" % objLink.intId)
		check(objLink.vc3PathArray[0].distance_to(objLink.vc3PortA) < 0.5 and objLink.vc3PathArray[objLink.vc3PathArray.size() - 1].distance_to(objLink.vc3PortB) < 0.5,
				"tube %d path runs port to port" % objLink.intId)
		var intHitRoom := -1
		for intIndex in range(1, objLink.vc3PathArray.size() - 1):
			var vc3Point := objLink.vc3PathArray[intIndex]
			for objRoom in objLayout.objRoomArray:
				if objRoom.contains(vc3Point, -objLink.fltRadius * 0.5):
					intHitRoom = objRoom.intId
		check(intHitRoom < 0, "tube %d does not pass through cavern %d" % [objLink.intId, intHitRoom])
		check(objLayout.objHull.has_point(objLink.vc3PathArray[objLink.vc3PathArray.size() / 2]), "tube %d inside the hull" % objLink.intId)
	for intIndex in objLayout.objLinkArray.size():
		var objFirstLink := objLayout.objLinkArray[intIndex]
		for intOther in range(intIndex + 1, objLayout.objLinkArray.size()):
			var objSecondLink := objLayout.objLinkArray[intOther]
			if objFirstLink.intRoomA == objSecondLink.intRoomA or objFirstLink.intRoomA == objSecondLink.intRoomB or objFirstLink.intRoomB == objSecondLink.intRoomA or objFirstLink.intRoomB == objSecondLink.intRoomB:
				continue
			var fltGap := _tube_gap(objFirstLink, objSecondLink)
			fltWorstGap = minf(fltWorstGap, fltGap)
			check(fltGap > objFirstLink.fltRadius + objSecondLink.fltRadius, "tubes %d and %d do not cross (gap %.0f m)" % [objFirstLink.intId, objSecondLink.intId, fltGap])
	for objRoom in objLayout.objRoomArray:
		for objOtherRoom in objLayout.objRoomArray:
			if objOtherRoom.intId <= objRoom.intId:
				continue
			check(not _rooms_overlap(objRoom, objOtherRoom), "caverns %d and %d do not overlap" % [objRoom.intId, objOtherRoom.intId])
	var intWindingCount := 0
	for objEachLink in objLayout.objLinkArray:
		if objEachLink.bolWinding:
			intWindingCount += 1
	print("   %d caverns (%d dead ends), %d tubes (%d winding), %d gates, route %d caverns, closest tubes %.0f m, %.1f ms" % [
			objLayout.objRoomArray.size(), intDeadEndCount, objLayout.objLinkArray.size(), intWindingCount, objLayout.dicGateArray.size(), objLayout.intMainPathArray.size(),
			fltWorstGap, fltMs])
	# AI routes.
	var objAstar := objLayout.build_astar()
	var intFromRoom := objLayout.intStartRoom
	var intToRoom := objLayout.intCoreRoom
	check(objAstar.get_id_path(intFromRoom, intToRoom).size() > 0, "AI route entrance -> core with gates open")
	if not objLayout.dicGateArray.is_empty():
		objLayout.set_astar_gate(objAstar, 0, false)
		check(objAstar.get_id_path(intFromRoom, intToRoom).is_empty(), "AI route blocked while gate 0 is shut")
		objLayout.set_astar_gate(objAstar, 0, true)
		check(objAstar.get_id_path(intFromRoom, intToRoom).size() > 0, "AI route back when gate 0 opens")


func _rooms_overlap(objFirstRoom: MegaRoomData, objSecondRoom: MegaRoomData) -> bool:
	# Separating-axis test for two yawed boxes.
	var vc3AxisArray: Array[Vector3] = [objFirstRoom.trnBasis.x, objFirstRoom.trnBasis.y, objFirstRoom.trnBasis.z, objSecondRoom.trnBasis.x, objSecondRoom.trnBasis.z]
	var vc3Offset := objSecondRoom.vc3Center - objFirstRoom.vc3Center
	for vc3Axis in vc3AxisArray:
		var fltExtent1 := absf(objFirstRoom.trnBasis.x.dot(vc3Axis)) * objFirstRoom.vc3Half.x + absf(objFirstRoom.trnBasis.y.dot(vc3Axis)) * objFirstRoom.vc3Half.y + absf(objFirstRoom.trnBasis.z.dot(vc3Axis)) * objFirstRoom.vc3Half.z
		var fltExtent2 := absf(objSecondRoom.trnBasis.x.dot(vc3Axis)) * objSecondRoom.vc3Half.x + absf(objSecondRoom.trnBasis.y.dot(vc3Axis)) * objSecondRoom.vc3Half.y + absf(objSecondRoom.trnBasis.z.dot(vc3Axis)) * objSecondRoom.vc3Half.z
		if absf(vc3Offset.dot(vc3Axis)) >= fltExtent1 + fltExtent2 - 1.0:
			return false
	return true


func _tube_gap(objFirstLink: MegaLinkData, objSecondLink: MegaLinkData) -> float:
	var fltBestDistance := INF
	for intIndex in range(objFirstLink.vc3PathArray.size() - 1):
		for intOther in range(objSecondLink.vc3PathArray.size() - 1):
			fltBestDistance = minf(fltBestDistance, MegaPieces.segment_distance(objFirstLink.vc3PathArray[intIndex], objFirstLink.vc3PathArray[intIndex + 1], objSecondLink.vc3PathArray[intOther], objSecondLink.vc3PathArray[intOther + 1]))
	return fltBestDistance


func _variant_checks() -> void:
	section("settings variants")
	var objSettings := MegaSettings.new()
	objSettings.fltMasterScale = 0.1
	var objSmall := MegaLayout.generate(objSettings, 5)
	var objFullSize := MegaLayout.generate(MegaSettings.new(), 5)
	check(objSmall.fingerprint() != 0 and objSmall.objRoomArray.size() == objFullSize.objRoomArray.size(), "master_scale keeps the same plan shape")
	check(absf(objSmall.objHull.size.x * 10.0 - objFullSize.objHull.size.x) < objFullSize.objHull.size.x * 0.02,
			"master_scale 0.1 makes the structure a tenth the size")
	var objFlatSettings := MegaSettings.new()
	objFlatSettings.vc3CavernSize = Vector3(3000, 1200, 2500)
	var objFlat := MegaLayout.generate(objFlatSettings, 5)
	var fltTallest := 0.0
	for objRoom in objFlat.objRoomArray:
		if objRoom.intId != objFlat.intCoreRoom:
			fltTallest = maxf(fltTallest, objRoom.vc3Half.y * 2.0)
	check(fltTallest <= 1200.0 + 0.1, "cavern_size Y caps cavern height (%.0f)" % fltTallest)
	var objNoGateSettings := MegaSettings.new()
	objNoGateSettings.intGateCount = 0
	check(MegaLayout.generate(objNoGateSettings, 3).dicGateArray.is_empty(), "gate_count 0 gives no gates")
	var objKillOnlySettings := MegaSettings.new()
	objKillOnlySettings.intGateTypes = MegaSettings.GATE_KILL_COUNT
	for dicGate in MegaLayout.generate(objKillOnlySettings, 3).dicGateArray:
		check(dicGate.type == MegaSettings.GATE_KILL_COUNT, "gate_types filter respected")
	var objHugeSettings := MegaSettings.new()
	objHugeSettings.vc3GridSize = Vector3i(8, 4, 8)
	var intStartTime := Time.get_ticks_usec()
	var objHuge := MegaLayout.generate(objHugeSettings, 11)
	var fltMs := float(Time.get_ticks_usec() - intStartTime) / 1000.0
	check(_reach(objHuge, {}).size() == objHuge.objRoomArray.size(), "8x4x8 grid fully connected")
	print("   8x4x8 grid: %d caverns, %d tubes in %.1f ms" % [objHuge.objRoomArray.size(), objHuge.objLinkArray.size(), fltMs])
	var objRingSettings := ring_settings()
	objRingSettings.intRingCount = 5
	var objFiveRing := MegaLayout.generate(objRingSettings, 11)
	check(_reach(objFiveRing, {}).size() == objFiveRing.objRoomArray.size(), "5-ring maze fully connected")


# --------------------------------------------------------------- builders ----

func _builder_checks() -> void:
	section("builders")
	for strMode in ["grid", "ring"]:
		var objSettings := grid_settings() if strMode == "grid" else ring_settings()
		var objLayout := MegaLayout.generate(objSettings, 42)
		var fltWorstMs := 0.0
		var intMostParts := 0
		var intBlocked := 0
		for objRoom in objLayout.objRoomArray:
			var objPieces := MegaRoomBuilder.build(objRoom, objLayout, true)
			fltWorstMs = maxf(fltWorstMs, objPieces.fltBuildMs)
			intMostParts = maxi(intMostParts, objPieces.count())
			check(objPieces.count() > 100, "cavern %d has geometry (%d parts)" % [objRoom.intId, objPieces.count()])
			check(objPieces.trnColliderArray.size() > 6, "cavern %d has colliders" % objRoom.intId)
			check(not objPieces.dicLightArray.is_empty() or not objSettings.bolRoomLights, "cavern %d has lights" % objRoom.intId)
			# A dreadnaught-wide lane from every opening to the centre stays clear
			# of everything except the walls themselves.
			for objLane in MegaRoomBuilder.port_lanes(objRoom, objSettings):
				var strHit := _lane_hit(objPieces, objLane[0], objLane[1], float(objLane[2]) * 0.9)
				if strHit != "":
					intBlocked += 1
					print("   cavern %d lane %s -> %s hits %s" % [objRoom.intId, objLane[0], objLane[1], strHit])
			# Spawn placements are inside the cavern.
			for dicSpawn in objPieces.dicSpawnArray:
				var vc3Position: Vector3 = dicSpawn.xf.origin
				check(absf(vc3Position.x) <= objRoom.vc3Half.x and absf(vc3Position.y) <= objRoom.vc3Half.y and absf(vc3Position.z) <= objRoom.vc3Half.z,
						"cavern %d %s placement inside the cavern" % [objRoom.intId, dicSpawn.type])
			if objRoom.intObjectiveGate >= 0:
				var strWantedType: String = {MegaSettings.GATE_KEY_ITEMS: "key", MegaSettings.GATE_KILL_COUNT: "kill_zone",
						MegaSettings.GATE_DESTROY_SUPPORT: "support"}[objRoom.intObjectiveType]
				var intFound := 0
				for dicSpawn in objPieces.dicSpawnArray:
					if dicSpawn.type == strWantedType:
						intFound += 1
				var intNeeded := objRoom.intObjectiveCount if strWantedType == "key" else 1
				check(intFound == intNeeded, "cavern %d places %d %s (got %d)" % [objRoom.intId, intNeeded, strWantedType, intFound])
			check(MegaRoomBuilder.build(objRoom, objLayout, true).count() == objPieces.count(), "cavern %d builds the same twice" % objRoom.intId)
		check(intBlocked == 0, "%s: flight lanes from every opening are clear (%d blocked)" % [strMode, intBlocked])
		print("   %s: slowest cavern %.1f ms, most parts %d" % [strMode, fltWorstMs, intMostParts])
		var fltWorstLink := 0.0
		for objLink in objLayout.objLinkArray:
			var objLinkPieces := MegaLinkBuilder.build(objLink, objLayout)
			fltWorstLink = maxf(fltWorstLink, objLinkPieces.fltBuildMs)
			check(objLinkPieces.count() > 0, "tube %d has geometry" % objLink.intId)
			var intCapCount := 0
			var intGateCount := 0
			for dicSpawn in objLinkPieces.dicSpawnArray:
				if dicSpawn.type == "cap":
					intCapCount += 1
				elif dicSpawn.type == "gate":
					intGateCount += 1
			check(intCapCount == (1 if objLink.intRoomA < 0 else 2), "tube %d has its end caps" % objLink.intId)
			check(intGateCount == (1 if objLink.intGateId >= 0 else 0), "tube %d gate placement" % objLink.intId)
			# Tube colliders never sit on the centre line.
			var bolOnLine := false
			for intIndex in objLinkPieces.trnColliderArray.size():
				var trnTransform: Transform3D = objLinkPieces.trnColliderArray[intIndex]
				var vc3Local := trnTransform.affine_inverse() * (objLink.vc3PathArray[objLink.vc3PathArray.size() / 2] - objLinkPieces.trnOrigin.origin)
				var vc3HalfSize := objLinkPieces.vc3ColliderSizeArray[intIndex] * 0.5
				if absf(vc3Local.x) < vc3HalfSize.x and absf(vc3Local.y) < vc3HalfSize.y and absf(vc3Local.z) < vc3HalfSize.z:
					bolOnLine = true
			check(not bolOnLine, "tube %d centre line is open" % objLink.intId)
		var objExterior := MegaExteriorBuilder.build(objLayout)
		check(objExterior.count() > 100, "exterior has geometry")
		print("   %s: slowest tube %.1f ms, exterior %d parts in %.1f ms" % [strMode, fltWorstLink, objExterior.count(), objExterior.fltBuildMs])


## Name of the first non-wall collider a capsule from a to b passes through.
func _lane_hit(objPieces: MegaPieces, vc3From: Vector3, vc3To: Vector3, fltRadius: float) -> String:
	var intStepCount := 40
	for intIndex in objPieces.trnColliderArray.size():
		if objPieces.intColliderCategoryArray[intIndex] == MegaPieces.Cat.WALL:
			continue
		var trnTransform: Transform3D = objPieces.trnColliderArray[intIndex]
		var trnInverse := trnTransform.affine_inverse()
		var vc3HalfSize := objPieces.vc3ColliderSizeArray[intIndex] * 0.5 + Vector3.ONE * fltRadius
		for intStep in intStepCount + 1:
			var vc3Sample := trnInverse * vc3From.lerp(vc3To, float(intStep) / float(intStepCount))
			if absf(vc3Sample.x) < vc3HalfSize.x and absf(vc3Sample.y) < vc3HalfSize.y and absf(vc3Sample.z) < vc3HalfSize.z:
				return "%s collider %d" % [MegaPieces.CAT_NAMES[maxi(objPieces.intColliderCategoryArray[intIndex], 0)], intIndex]
	return ""


# ------------------------------------------------------------- objectives ----

func _objective_checks() -> void:
	section("objectives")
	var objSettings := MegaSettings.new()
	objSettings.intGateCount = 3
	var objLayout: MegaLayout = null
	for intSeed in range(1, 60):
		var objCandidate := MegaLayout.generate(objSettings, intSeed)
		var dicTypes := {}
		for dicGate in objCandidate.dicGateArray:
			dicTypes[dicGate.type] = true
		if dicTypes.size() == 3:
			objLayout = objCandidate
			break
	check(objLayout != null, "found a seed with all three gate types")
	if objLayout == null:
		return
	var objObjectives := MegaObjectives.new()
	root.add_child(objObjectives)
	objObjectives.setup(objLayout)
	var intOpenedArray: Array = []
	objObjectives.gate_opened.connect(func(intGateId: int) -> void: intOpenedArray.append(intGateId))
	for dicGate in objLayout.dicGateArray:
		check(not objObjectives.is_open(dicGate.id), "gate %d starts shut" % dicGate.id)
		match dicGate.type:
			MegaSettings.GATE_KEY_ITEMS:
				for intIndex in dicGate.required - 1:
					objObjectives.collect_key(dicGate.id, intIndex)
				objObjectives.collect_key(dicGate.id, 0)
				check(not objObjectives.is_open(dicGate.id), "key gate %d stays shut one key short (and repeat pickups do not count)" % dicGate.id)
				objObjectives.collect_key(dicGate.id, dicGate.required - 1)
			MegaSettings.GATE_KILL_COUNT:
				var objRoom := objLayout.objRoomArray[dicGate.key_room]
				check(not objObjectives.report_kill(objLayout.objRoomArray[objLayout.intStartRoom].vc3Center) or dicGate.key_room == objLayout.intStartRoom,
						"kills elsewhere do not count")
				for intIndex in dicGate.required - 1:
					objObjectives.report_kill(objRoom.vc3Center)
				check(not objObjectives.is_open(dicGate.id), "kill gate %d stays shut one kill short" % dicGate.id)
				check(objObjectives.report_kill(objRoom.vc3Center), "last kill counts")
			MegaSettings.GATE_DESTROY_SUPPORT:
				var objSupport := MegaDestructibleSupport.new()
				root.add_child(objSupport)
				objSupport.setup(dicGate.id, Vector3(100, 1000, 100), 500.0, objObjectives, StandardMaterial3D.new(), 1, 0)
				objSupport.take_damage(499.0)
				check(not objObjectives.is_open(dicGate.id), "support gate %d shut while the support stands" % dicGate.id)
				objSupport.apply_damage(5.0)
				objSupport.queue_free()
		check(objObjectives.is_open(dicGate.id), "gate %d opens when its objective is done" % dicGate.id)
	check(intOpenedArray.size() == objLayout.dicGateArray.size(), "gate_opened fired once per gate (%d)" % intOpenedArray.size())
	var dicSavedState := objObjectives.get_state()
	var objLoadedObjectives := MegaObjectives.new()
	root.add_child(objLoadedObjectives)
	objLoadedObjectives.setup(objLayout)
	objLoadedObjectives.set_state(dicSavedState)
	check(objLoadedObjectives.is_open(objLayout.dicGateArray[0].id), "objective state survives save / load")
	objObjectives.queue_free()
	objLoadedObjectives.queue_free()


# -------------------------------------------------------------- streaming ----

func _frames_until(objCondition: Callable, intMaxFrames: int) -> int:
	for intIndex in intMaxFrames:
		if objCondition.call():
			return intIndex
		await process_frame
	return -1


func _streaming_checks() -> void:
	for strMode in ["grid", "ring"]:
		section("streaming " + strMode)
		var nodFocus := Node3D.new()
		nodFocus.name = "Focus"
		root.add_child(nodFocus)
		var objStructure := MegaStructure.new()
		objStructure.objSettings = grid_settings() if strMode == "grid" else ring_settings()
		objStructure.intStructureSeed = 42
		objStructure.bolPrintMap = strMode == "grid"
		objStructure.bolLogChunks = false
		objStructure.fltFrameBudgetMs = 12.0
		root.add_child(objStructure)
		objStructure.strFocusPath = objStructure.get_path_to(nodFocus)
		nodFocus.global_transform = objStructure.get_start_transform()
		var bolFinishedArray := [false]
		objStructure.initial_load_finished.connect(func() -> void: bolFinishedArray[0] = true)
		var intStartTime := Time.get_ticks_msec()
		var intFrameCount := await _frames_until(func() -> bool: return bolFinishedArray[0], 3000)
		check(intFrameCount >= 0, "initial load finishes")
		print("   initial load: %d frames, %d ms" % [intFrameCount, Time.get_ticks_msec() - intStartTime])
		var objLayout := objStructure.objLayout
		check(objStructure.intCurrentRoom == objLayout.intStartRoom, "focus is in the start cavern (%d)" % objStructure.intCurrentRoom)
		check(objStructure.is_room_loaded(objLayout.intStartRoom), "start cavern loaded")
		check(objStructure.objExterior != null, "exterior loaded")
		for intLinkId in objLayout.objRoomArray[objLayout.intStartRoom].intLinkArray:
			var objLink: MegaLinkData = objLayout.objLinkArray[intLinkId]
			check(objStructure.is_link_loaded(intLinkId), "tube %d from the start loaded" % intLinkId)
			if objLink.intRoomA >= 0 and objLink.intGateId < 0:
				check(objStructure.is_room_loaded(objLink.other(objLayout.intStartRoom)), "neighbour cavern %d loaded" % objLink.other(objLayout.intStartRoom))
		# Every loaded cavern is within reach.
		var dicReachRooms := objLayout.rooms_within([objLayout.intStartRoom], objStructure.intUnloadHops, objStructure.objObjectives.open_gates())
		for intRoom in objStructure.loaded_rooms():
			check(dicReachRooms.has(intRoom), "loaded cavern %d is near the player" % intRoom)
		# The physics bodies really block: ray from the start cavern into a wall.
		await physics_frame
		await physics_frame
		var objPhysicsSpace := objStructure.get_world_3d().direct_space_state
		var objStartRoom := objLayout.objRoomArray[objLayout.intStartRoom]
		var objRayQuery := PhysicsRayQueryParameters3D.create(objStructure.to_global(objStartRoom.vc3Center), objStructure.to_global(objStartRoom.vc3Center + Vector3.UP * objStartRoom.vc3Half.y * 3.0))
		var dicHit := objPhysicsSpace.intersect_ray(objRayQuery)
		check(not dicHit.is_empty(), "ceiling of the start cavern has collision")
		# Walk the main route: unload behind, load ahead (open gates on the way).
		for dicGate in objLayout.dicGateArray:
			objStructure.objObjectives.open_gate(dicGate.id)
		var intFarRoom := objLayout.intMainPathArray[mini(objLayout.intMainPathArray.size() - 1, 3)]
		nodFocus.global_position = objStructure.to_global(objLayout.objRoomArray[intFarRoom].vc3Center)
		var intFlightFrames := await _frames_until(func() -> bool: return objStructure.intCurrentRoom == intFarRoom and not objStructure.busy() and objStructure.is_room_loaded(intFarRoom), 3000)
		check(intFlightFrames >= 0, "cavern %d loads when the focus flies there" % intFarRoom)
		var dicRoomDistance := objLayout.rooms_within([intFarRoom], 100, objStructure.objObjectives.open_gates())
		var intTooFar := 0
		for intRoom in objStructure.loaded_rooms():
			if dicRoomDistance.get(intRoom, 999) > objStructure.intUnloadHops:
				intTooFar += 1
		check(intTooFar == 0, "caverns more than %d tubes away are freed (%d left over)" % [objStructure.intUnloadHops, intTooFar])
		# Tubes from a loaded cavern to an unloaded one keep their caps showing.
		var intCapsWrong := 0
		for strKey in objStructure.loaded_keys():
			if not (strKey as String).begins_with("l"):
				continue
			var intLinkId := int((strKey as String).substr(1))
			var objLink: MegaLinkData = objLayout.objLinkArray[intLinkId]
			var objChunk: MegaChunk = objStructure.get_node_or_null("Tube_%d" % intLinkId)
			if objChunk == null:
				continue
			for intEnd in [0, 1]:
				var intRoomId := objLink.intRoomA if intEnd == 0 else objLink.intRoomB
				if intRoomId < 0 or not objChunk.dicCaps.has(intEnd):
					continue
				if (objChunk.dicCaps[intEnd] as Node3D).visible == objStructure.is_room_loaded(intRoomId):
					intCapsWrong += 1
		check(intCapsWrong == 0, "tube end caps show only where the cavern is not loaded (%d wrong)" % intCapsWrong)
		# Gates shut route checking.
		var vc3RouteArray := objStructure.get_route(objStructure.to_global(objLayout.objRoomArray[objLayout.intStartRoom].vc3Center), objStructure.to_global(objLayout.objRoomArray[objLayout.intCoreRoom].vc3Center))
		check(vc3RouteArray.size() > 2, "get_route returns a path (%d points)" % vc3RouteArray.size())
		check(objStructure.progress_text().contains("seed 42"), "progress_text works")
		objStructure.queue_free()
		nodFocus.queue_free()
		await process_frame
		await process_frame
	# Gate nodes open in place.
	section("gate nodes")
	var nodGateFocus := Node3D.new()
	root.add_child(nodGateFocus)
	var objGateStructure := MegaStructure.new()
	objGateStructure.objSettings = MegaSettings.new()
	objGateStructure.intStructureSeed = 42
	objGateStructure.bolPrintMap = false
	objGateStructure.bolLogChunks = false
	objGateStructure.fltFrameBudgetMs = 12.0
	root.add_child(objGateStructure)
	objGateStructure.strFocusPath = objGateStructure.get_path_to(nodGateFocus)
	var dicFirstGate: Dictionary = objGateStructure.objLayout.dicGateArray[0]
	var objGateLink: MegaLinkData = objGateStructure.objLayout.objLinkArray[dicFirstGate.links[0]]
	nodGateFocus.global_position = objGateStructure.to_global(objGateLink.vc3PathArray[objGateLink.vc3PathArray.size() / 2])
	var intLoadFrames := await _frames_until(func() -> bool: return objGateStructure.is_link_loaded(objGateLink.intId) and not objGateStructure.busy(), 3000)
	check(intLoadFrames >= 0, "gated tube loads")
	var objGate: MegaGate = null
	for nodNode in objGateStructure.find_children("Gate*", "MegaGate", true, false):
		if (nodNode as MegaGate).intGateId == dicFirstGate.id:
			objGate = nodNode
	check(objGate != null and not objGate.bolIsOpen, "placeholder gate is shut")
	objGateStructure.objObjectives.open_gate(dicFirstGate.id)
	check(objGate != null and objGate.bolIsOpen, "placeholder gate opens when its objective is done")
	objGateStructure.queue_free()
	nodGateFocus.queue_free()
	await process_frame


# ----------------------------------------------------------------- jitter ----

func _jitter_checks() -> void:
	section("anti z-fighting")
	var objPlainSettings := MegaSettings.new()
	objPlainSettings.fltJitterPosition = 0.0
	objPlainSettings.fltJitterScale = 0.0
	var objJitterSettings := MegaSettings.new()
	var objPlainLayout := MegaLayout.generate(objPlainSettings, 42)
	var objJitterLayout := MegaLayout.generate(objJitterSettings, 42)
	check(objPlainLayout.fingerprint() == objJitterLayout.fingerprint(), "jitter does not change the plan")
	var objPlainRoom := MegaRoomBuilder.build(objPlainLayout.objRoomArray[0], objPlainLayout, true)
	var objJitterRoom := MegaRoomBuilder.build(objJitterLayout.objRoomArray[0], objJitterLayout, true)
	check(objPlainRoom.count() == objJitterRoom.count(), "same parts with and without jitter")
	var intMovedCount := 0
	var fltWorstNudge := 0.0
	var fltMaxNudge := objJitterSettings.fltJitterPosition * sqrt(3.0) + 0.001
	for intCategory in MegaPieces.CAT_COUNT:
		for intIndex in objPlainRoom.trnTransformArray[intCategory].size():
			var trnBefore: Transform3D = objPlainRoom.trnTransformArray[intCategory][intIndex]
			var trnAfter: Transform3D = objJitterRoom.trnTransformArray[intCategory][intIndex]
			var fltDistance := trnBefore.origin.distance_to(trnAfter.origin)
			fltWorstNudge = maxf(fltWorstNudge, fltDistance)
			if fltDistance > 0.0001:
				intMovedCount += 1
			var fltGrow := trnAfter.basis.x.length() / maxf(trnBefore.basis.x.length(), 0.0001)
			check(fltGrow >= 0.99999 and fltGrow <= 1.0 + objJitterSettings.fltJitterScale + 0.00001, "growth within jitter_scale")
			if intCategory == MegaPieces.Cat.CABLE:
				check(fltDistance < 0.0001, "cables are not jittered")
	check(intMovedCount > objPlainRoom.count() / 2, "most parts are nudged (%d of %d)" % [intMovedCount, objPlainRoom.count()])
	check(fltWorstNudge <= fltMaxNudge, "nudges stay within jitter_position (worst %.3f m)" % fltWorstNudge)
	check(MegaRoomBuilder.build(objJitterLayout.objRoomArray[0], objJitterLayout, true).trnTransformArray[0][5] == objJitterRoom.trnTransformArray[0][5], "jitter is seeded")
	# Straight tube panels no longer overlap their neighbours.
	var objStraight: MegaLinkData = null
	for objLink in objPlainLayout.objLinkArray:
		if objLink.bolStraight and objLink.vc3PathArray.size() > 3:
			objStraight = objLink
			break
	if objStraight != null:
		var objTubePieces := MegaLinkBuilder.build(objStraight, objPlainLayout)
		var fltSegmentLength := objStraight.vc3PathArray[0].distance_to(objStraight.vc3PathArray[1])
		var trnPanel: Transform3D = objTubePieces.trnTransformArray[MegaPieces.Cat.TUBE][0]
		check(absf(trnPanel.basis.y.length() - fltSegmentLength) < 0.01, "straight tube panels are exactly one segment long")
	print("   worst nudge %.2f m, %d of %d parts moved" % [fltWorstNudge, intMovedCount, objPlainRoom.count()])


# ---------------------------------------------------------- editor preview ----

func _preview_checks() -> void:
	for intScope in [MegaStructure.PreviewScope.START_AREA, MegaStructure.PreviewScope.EVERYTHING]:
		section("editor preview " + MegaStructure.PreviewScope.keys()[intScope])
		var objStructure := MegaStructure.new()
		objStructure.objSettings = MegaSettings.new()
		objStructure.intStructureSeed = 42
		objStructure.bolGenerateOnReady = false
		objStructure.bolPrintMap = false
		objStructure.intPreviewScope = intScope
		root.add_child(objStructure)
		objStructure.editor_generate()
		var intFrameCount := await _frames_until(func() -> bool: return not objStructure._bolEditorMode, 3000)
		check(intFrameCount >= 0, "preview finishes")
		var objLayout := objStructure.objLayout
		if intScope == MegaStructure.PreviewScope.EVERYTHING:
			check(objStructure.loaded_rooms().size() == objLayout.objRoomArray.size(), "every cavern built (%d of %d)" % [objStructure.loaded_rooms().size(), objLayout.objRoomArray.size()])
			var intLinkCount := 0
			for strKey in objStructure.loaded_keys():
				if (strKey as String).begins_with("l"):
					intLinkCount += 1
			check(intLinkCount == objLayout.objLinkArray.size(), "every tube built")
			var intCapsShowing := 0
			for nodCap in objStructure.find_children("Cap*", "MeshInstance3D", true, false):
				if (nodCap as Node3D).visible:
					intCapsShowing += 1
			check(intCapsShowing == 0, "no end caps show when everything is built (%d)" % intCapsShowing)
		else:
			check(objStructure.is_room_loaded(objLayout.intStartRoom), "start cavern built")
			check(objStructure.loaded_rooms().size() < objLayout.objRoomArray.size(), "only the start area built")
		check(objStructure.objExterior == null, "no exterior unless asked")
		var intOwnedCount := 0
		for nodNode in objStructure.find_children("*", "", true, false):
			if nodNode.owner != null:
				intOwnedCount += 1
		check(intOwnedCount == 0, "preview nodes have no owner, so they are never saved (%d owned)" % intOwnedCount)
		objStructure._process(0.016)
		check(objStructure.intCurrentRoom == -1, "preview does not stream around a camera")
		objStructure.editor_clear()
		await process_frame
		check(objStructure.loaded_keys().is_empty() and objStructure.get_child_count() == 0, "clear removes the preview")
		objStructure.queue_free()
		await process_frame


# ------------------------------------------- saves, custom scenes, kills ----

## Packs a one-node scene, optionally with a script, to stand in for a user's part.
func _scene_of(nodNode: Node, strSource: String = "") -> PackedScene:
	if strSource != "":
		var resScript := GDScript.new()
		resScript.source_code = strSource
		resScript.reload()
		nodNode.set_script(resScript)
	var resScene := PackedScene.new()
	resScene.pack(nodNode)
	nodNode.free()
	return resScene


func _find_named(objStructure: MegaStructure, strPattern: String) -> Array:
	return objStructure.find_children(strPattern, "", true, false).filter(func(nodFound: Node) -> bool: return not nodFound.is_queued_for_deletion())


func _gate_of_type(objLayout: MegaLayout, intType: int) -> Dictionary:
	for dicGate in objLayout.dicGateArray:
		if dicGate.type == intType:
			return dicGate
	return {}


func _save_checks() -> void:
	var objSettings := MegaSettings.new()
	objSettings.intGateCount = 3
	var intSeed := -1
	for intIndex in range(1, 60):
		var dicTypes := {}
		for dicGate in MegaLayout.generate(objSettings, intIndex).dicGateArray:
			dicTypes[dicGate.type] = true
		if dicTypes.size() == 3:
			intSeed = intIndex
			break
	check(intSeed > 0, "found a seed with all three gate types")
	for bolCustom in [false, true]:
		section("saves and kills, " + ("custom scenes" if bolCustom else "placeholders"))
		var objStructure := MegaStructure.new()
		objStructure.objSettings = objSettings
		objStructure.intStructureSeed = intSeed
		objStructure.bolGenerateOnReady = false
		objStructure.bolPrintMap = false
		objStructure.bolLogChunks = false
		if bolCustom:
			objStructure.objParts = MegaPartSet.new()
			objStructure.objParts.resSupportScene = _scene_of(StaticBody3D.new(), "extends StaticBody3D\nsignal destroyed\n")
			objStructure.objParts.resGateSceneArray.append(_scene_of(Node3D.new()))  # no set_open: removed when it opens
			objStructure.objParts.resKeyPickupScene = _scene_of(Area3D.new())
		root.add_child(objStructure)
		# Away from the origin and turned, so world and local positions differ.
		objStructure.global_transform = Transform3D(Basis(Vector3.UP, 0.7), Vector3(50000, 3000, -20000))
		objStructure.editor_generate()
		await _frames_until(func() -> bool: return not objStructure._bolEditorMode, 3000)
		var dicKeyGate := _gate_of_type(objStructure.objLayout, MegaSettings.GATE_KEY_ITEMS)
		var dicKillGate := _gate_of_type(objStructure.objLayout, MegaSettings.GATE_KILL_COUNT)
		var dicSupportGate := _gate_of_type(objStructure.objLayout, MegaSettings.GATE_DESTROY_SUPPORT)
		var strKeyPattern := "Key_%d_*" % dicKeyGate.id
		var strSupportName := "Support_%d" % dicSupportGate.id
		var dicFreshState := objStructure.get_state()
		check(_find_named(objStructure, strKeyPattern).size() == dicKeyGate.required, "all key items present at the start")
		check(_find_named(objStructure, strSupportName).size() == 1, "support present at the start")

		# Kills take world positions on both the structure and the objectives.
		var vc3KillPosition := objStructure.to_global(objStructure.objLayout.objRoomArray[dicKillGate.key_room].vc3Center)
		check(objStructure.report_kill(vc3KillPosition), "structure.report_kill counts a world position")
		check(objStructure.objObjectives.report_kill(vc3KillPosition), "objectives.report_kill counts a world position")
		check(objStructure.objObjectives.progress_of(dicKillGate.id) == 2, "both kills counted once")

		# Destroy the support, then unload and reload its cavern.
		var nodNode: Node = _find_named(objStructure, strSupportName)[0]
		if bolCustom:
			nodNode.emit_signal("destroyed")
		else:
			nodNode.call("take_damage", 1.0e9)
		check(objStructure.objObjectives.is_open(dicSupportGate.id), "support gate opened")
		objStructure.objObjectives.collect_key(dicKeyGate.id, 0)
		var strRoomKey := "r%d" % dicSupportGate.key_room
		objStructure._free_chunk(strRoomKey)
		await process_frame
		objStructure._request(strRoomKey, 0)
		await _frames_until(func() -> bool: return objStructure.is_room_loaded(dicSupportGate.key_room), 3000)
		if bolCustom:
			check(_find_named(objStructure, strSupportName).is_empty(), "destroyed custom support stays gone after a reload")
		else:
			var objReloadedArray := _find_named(objStructure, strSupportName)
			check(objReloadedArray.size() == 1 and objReloadedArray[0].fltHp == 0.0, "destroyed placeholder support reloads as stumps")
		var dicLaterState := objStructure.get_state()

		# Load the fresh save: everything goes back, in the caverns already on screen.
		objStructure.set_state(dicFreshState)
		await process_frame
		check(not objStructure.objObjectives.is_open(dicSupportGate.id), "loading an earlier save shuts the gate in the tracker")
		var objGateArray := _find_named(objStructure, "Gate%d" % dicSupportGate.id)
		check(objGateArray.size() >= 1, "gate nodes are back (%d)" % objGateArray.size())
		if not bolCustom:
			for objGate in objGateArray:
				check(not objGate.bolIsOpen, "gate door is shut again")
		check(_find_named(objStructure, strKeyPattern).size() == dicKeyGate.required, "all key items are back")
		var objSupportArray := _find_named(objStructure, strSupportName)
		check(objSupportArray.size() == 1 and (bolCustom or objSupportArray[0].fltHp > 0.0), "support stands again")
		check(objStructure.get_route(objStructure.to_global(objStructure.objLayout.objRoomArray[objStructure.objLayout.intStartRoom].vc3Center),
				objStructure.to_global(objStructure.objLayout.objRoomArray[objStructure.objLayout.intCoreRoom].vc3Center)).is_empty(), "AI routes are shut again")

		# Load the later save, after a trip through JSON as a save file would do.
		objStructure.set_state(JSON.parse_string(JSON.stringify(dicLaterState)))
		await process_frame
		check(objStructure.objObjectives.is_open(dicSupportGate.id), "loading a later save opens the gate")
		check(not objStructure.objObjectives.is_open(dicKillGate.id), "gates not opened in the save stay shut")
		check(objStructure.objObjectives.progress_of(dicKillGate.id) == 2, "kill progress restored")
		check(objStructure.objObjectives.is_key_collected(dicKeyGate.id, 0), "collected key restored")
		check(_find_named(objStructure, "Key_%d_0" % dicKeyGate.id).is_empty(), "a key collected in the save is gone from the cavern")
		if bolCustom:
			check(_find_named(objStructure, strSupportName).is_empty(), "a support destroyed in the save is gone from the cavern")
			check(_find_named(objStructure, "Gate%d" % dicSupportGate.id).is_empty(), "an opened custom gate is gone")
		else:
			check(_find_named(objStructure, strSupportName)[0].fltHp == 0.0, "a support destroyed in the save is broken")
			for objGate in _find_named(objStructure, "Gate%d" % dicSupportGate.id):
				check(objGate.bolIsOpen, "gate door is open")
		objStructure.queue_free()
		await process_frame
