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

var objSettings: MegaSettings
var intLayoutSeed: int = 0
var objRoomArray: Array[MegaRoomData] = []
var objLinkArray: Array[MegaLinkData] = []
var intStartRoom: int = -1
var intCoreRoom: int = -1
var intEntranceLink: int = -1
## Direction pointing out of the structure at the entrance.
var vc3EntranceDirection: Vector3 = Vector3.RIGHT
## Each gate: { id, links: PackedInt32Array, type, key_room, required }
var dicGateArray: Array = []
## Cavern ids from the entrance to the core along the shortest route.
var intMainPathArray: PackedInt32Array = PackedInt32Array()
## Outer shell box.
var objHull: AABB = AABB()
## Grid dungeon only: Vector3i cell -> one map character.
var dicGridMap: Dictionary = {}
## Grid dungeon only: "x,y,z|x,y,z" for each pair of cells joined by a tube.
var dicGridOpen: Dictionary = {}

var _dicNodeArray: Array = []
var _dicCandidateArray: Array = []
var _intStart: int = 0
var _intCore: int = 0


static func generate(objNewSettings: MegaSettings, intNewSeed: int) -> MegaLayout:
	var objLayout := MegaLayout.new()
	objLayout.objSettings = objNewSettings
	objLayout.intLayoutSeed = intNewSeed
	objLayout._build()
	return objLayout


static func mix_seed(intSeedA: int, intSeedB: int) -> int:
	var intHash: int = (intSeedA * 73856093) ^ (intSeedB * 19349663) ^ 0x5bd1e995
	intHash = (intHash ^ (intHash >> 15)) * 0x2c1b3c6d
	intHash = (intHash ^ (intHash >> 12)) * 0x297a2d39
	return (intHash ^ (intHash >> 15)) & 0x7fffffff


# ---------------------------------------------------------------- build ----

func _build() -> void:
	var objRng := RandomNumberGenerator.new()
	objRng.seed = mix_seed(intLayoutSeed, 101)
	if objSettings.intLayoutMode == MegaSettings.LayoutMode.RING_MAZE:
		_ring_candidates(objRng)
	else:
		_grid_candidates(objRng)
	var dicTempLinkArray := _carve(objRng)
	_make_rooms_and_links(dicTempLinkArray, objRng)
	_place_ports()
	for objLink in objLinkArray:
		_build_path(objLink, objRng)
	_compute_hull()
	_add_entrance()
	_compute_depths()
	_place_gates(objRng)
	_assign_kinds(objRng)
	_dicNodeArray.clear()
	_dicCandidateArray.clear()


func _cell_center(vc3Cell: Vector3i, vc3GridSize: Vector3i, vc3Pitch: Vector3) -> Vector3:
	return (Vector3(vc3Cell) - (Vector3(vc3GridSize) - Vector3.ONE) * 0.5) * vc3Pitch


func _grid_candidates(objRng: RandomNumberGenerator) -> void:
	var objConfig := objSettings
	var vc3Cavern := objConfig.cav()
	var fltGap := objConfig.gap()
	var vc3Pitch := vc3Cavern + Vector3.ONE * fltGap
	var vc3GridSize := Vector3i(maxi(objConfig.vc3GridSize.x, 1), maxi(objConfig.vc3GridSize.y, 1), maxi(objConfig.vc3GridSize.z, 1))
	var vc3CoreSize := Vector3i(clampi(objConfig.vc3CoreCells.x, 1, vc3GridSize.x), clampi(objConfig.vc3CoreCells.y, 1, vc3GridSize.y), clampi(objConfig.vc3CoreCells.z, 1, vc3GridSize.z))
	var vc3CoreCell := Vector3i((vc3GridSize.x - vc3CoreSize.x) / 2, (vc3GridSize.y - vc3CoreSize.y) / 2, (vc3GridSize.z - vc3CoreSize.z) / 2)
	var dicCellNode: Dictionary = {}
	# Node 0 is the core block.
	var vc3CoreCenter := _cell_center(vc3CoreCell, vc3GridSize, vc3Pitch) + (Vector3(vc3CoreSize) - Vector3.ONE) * 0.5 * vc3Pitch
	var vc3CoreHalf := (Vector3(vc3CoreSize) * vc3Pitch - Vector3.ONE * fltGap) * 0.5
	_dicNodeArray.append({"center": vc3CoreCenter, "half": vc3CoreHalf, "yaw": 0.0, "cell": vc3CoreCell})
	_intCore = 0
	for intX in vc3GridSize.x:
		for intY in vc3GridSize.y:
			for intZ in vc3GridSize.z:
				var vc3Cell := Vector3i(intX, intY, intZ)
				var bolInCore := intX >= vc3CoreCell.x and intX < vc3CoreCell.x + vc3CoreSize.x and intY >= vc3CoreCell.y and intY < vc3CoreCell.y + vc3CoreSize.y \
						and intZ >= vc3CoreCell.z and intZ < vc3CoreCell.z + vc3CoreSize.z
				if bolInCore:
					dicCellNode[vc3Cell] = 0
					continue
				var vc3Shrink := Vector3(1.0 - objConfig.fltSizeVariation * objRng.randf(),
						1.0 - objConfig.fltSizeVariation * objRng.randf(), 1.0 - objConfig.fltSizeVariation * objRng.randf())
				dicCellNode[vc3Cell] = _dicNodeArray.size()
				_dicNodeArray.append({"center": _cell_center(vc3Cell, vc3GridSize, vc3Pitch), "half": vc3Cavern * 0.5 * vc3Shrink,
						"yaw": 0.0, "cell": vc3Cell})
	var vc3DirectionArray: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, 0, 1)]
	for intX in vc3GridSize.x:
		for intY in vc3GridSize.y:
			for intZ in vc3GridSize.z:
				var vc3Cell := Vector3i(intX, intY, intZ)
				for vc3Direction in vc3DirectionArray:
					var vc3Neighbour: Vector3i = vc3Cell + vc3Direction
					if vc3Neighbour.x >= vc3GridSize.x or vc3Neighbour.y >= vc3GridSize.y or vc3Neighbour.z >= vc3GridSize.z:
						continue
					var intNodeI: int = dicCellNode[vc3Cell]
					var intNodeJ: int = dicCellNode[vc3Neighbour]
					if intNodeI == intNodeJ:
						continue
					var fltWeight := 1.0
					if vc3Direction.y != 0:
						fltWeight = maxf(objConfig.fltVerticalBias, 0.02)
					_dicCandidateArray.append({"i": intNodeI, "j": intNodeJ, "w": fltWeight,
							"aim_i": _cell_center(vc3Neighbour, vc3GridSize, vc3Pitch), "aim_j": _cell_center(vc3Cell, vc3GridSize, vc3Pitch),
							"ci": vc3Cell, "cj": vc3Neighbour})
	# Entrance: a side cell far from the core.
	var vc3OptionArray: Array = []
	for vc3CellKey in dicCellNode:
		if dicCellNode[vc3CellKey] == 0:
			continue
		var vc3SideCell: Vector3i = vc3CellKey
		if vc3SideCell.x == 0 or vc3SideCell.x == vc3GridSize.x - 1 or vc3SideCell.z == 0 or vc3SideCell.z == vc3GridSize.z - 1:
			vc3OptionArray.append(vc3SideCell)
	if vc3OptionArray.is_empty():
		_intStart = 0
		vc3EntranceDirection = Vector3.RIGHT
		return
	vc3OptionArray.sort_custom(func(vc3P: Vector3i, vc3Q: Vector3i) -> bool:
		var fltDistanceP := _cell_center(vc3P, vc3GridSize, vc3Pitch).distance_squared_to(vc3CoreCenter)
		var fltDistanceQ := _cell_center(vc3Q, vc3GridSize, vc3Pitch).distance_squared_to(vc3CoreCenter)
		if is_equal_approx(fltDistanceP, fltDistanceQ):
			return vc3P < vc3Q
		return fltDistanceP > fltDistanceQ)
	var intTopCount := maxi(1, vc3OptionArray.size() / 3)
	var vc3PickedCell: Vector3i = vc3OptionArray[objRng.randi_range(0, intTopCount - 1)]
	_intStart = dicCellNode[vc3PickedCell]
	var vc3OutwardArray: Array[Vector3] = []
	if vc3PickedCell.x == 0:
		vc3OutwardArray.append(Vector3.LEFT)
	if vc3PickedCell.x == vc3GridSize.x - 1:
		vc3OutwardArray.append(Vector3.RIGHT)
	if vc3PickedCell.z == 0:
		vc3OutwardArray.append(Vector3.FORWARD)
	if vc3PickedCell.z == vc3GridSize.z - 1:
		vc3OutwardArray.append(Vector3.BACK)
	vc3EntranceDirection = vc3OutwardArray[objRng.randi_range(0, vc3OutwardArray.size() - 1)]


func _ring_candidates(objRng: RandomNumberGenerator) -> void:
	var objConfig := objSettings
	var vc3Cavern := objConfig.cav()
	var fltGap := objConfig.gap()
	var intBaseCount := maxi(objConfig.intRingBaseCount, 3)
	var vc3CoreHalf := vc3Cavern * 0.5 * Vector3(objConfig.fltCoreScale, maxf(1.0, objConfig.fltCoreScale * 0.6), objConfig.fltCoreScale)
	_dicNodeArray.append({"center": Vector3.ZERO, "half": vc3CoreHalf, "yaw": 0.0, "cell": Vector3i.ZERO})
	_intCore = 0
	var fltSlotWidth := vc3Cavern.x + fltGap * 0.5
	var fltFirstRadius := maxf(maxf(vc3CoreHalf.x, vc3CoreHalf.z) * 1.42 + fltGap * 0.7 + vc3Cavern.z * 0.5, intBaseCount * fltSlotWidth / TAU)
	var intRingFirstArray: Array[int] = []
	var intRingCountArray: Array[int] = []
	for intRing in range(1, objConfig.intRingCount + 1):
		var intCount := intBaseCount * intRing
		var fltRadius := maxf(fltFirstRadius + (intRing - 1) * (vc3Cavern.z + fltGap), intCount * fltSlotWidth / TAU)
		intRingFirstArray.append(_dicNodeArray.size())
		intRingCountArray.append(intCount)
		for intSlot in intCount:
			var fltAngle := TAU * float(intSlot) / float(intCount)
			var vc3Direction := Vector3(sin(fltAngle), 0.0, cos(fltAngle))
			var vc3Shrink := Vector3(1.0 - objConfig.fltSizeVariation * objRng.randf(),
					1.0 - objConfig.fltSizeVariation * objRng.randf(), 1.0 - objConfig.fltSizeVariation * objRng.randf())
			var fltY := objRng.randf_range(-1.0, 1.0) * objConfig.fltRingHeightJitter * objConfig.fltMasterScale
			_dicNodeArray.append({"center": vc3Direction * fltRadius + Vector3(0.0, fltY, 0.0), "half": vc3Cavern * 0.5 * vc3Shrink,
					"yaw": fltAngle, "cell": Vector3i(intRing, 0, intSlot), "dir": vc3Direction})
	for intRing in objConfig.intRingCount:
		var intCount: int = intRingCountArray[intRing]
		var intFirstNode: int = intRingFirstArray[intRing]
		for intSlot in intCount:
			var intNode := intFirstNode + intSlot
			if intCount > 2:
				var intNextNode := intFirstNode + (intSlot + 1) % intCount
				_dicCandidateArray.append({"i": intNode, "j": intNextNode, "w": 1.0, "aim_i": _dicNodeArray[intNextNode].center,
						"aim_j": _dicNodeArray[intNode].center, "ci": Vector3i.ZERO, "cj": Vector3i.ZERO})
			var intInnerNode := 0
			var fltWeight := 0.45
			if intRing > 0:
				var intInnerCount: int = intRingCountArray[intRing - 1]
				intInnerNode = intRingFirstArray[intRing - 1] + posmod(int(round(float(intSlot) / float(intCount) * float(intInnerCount))), intInnerCount)
				fltWeight = 0.8
			_dicCandidateArray.append({"i": intNode, "j": intInnerNode, "w": fltWeight, "aim_i": _dicNodeArray[intInnerNode].center,
					"aim_j": _dicNodeArray[intNode].center, "ci": Vector3i.ZERO, "cj": Vector3i.ZERO})
	# Entrance: an outer-ring cavern that faces straight out along X or Z.
	var intOuterFirst: int = intRingFirstArray[objConfig.intRingCount - 1]
	var intOptionArray: Array[int] = []
	for intSlot in intRingCountArray[objConfig.intRingCount - 1]:
		var vc3Outward: Vector3 = _dicNodeArray[intOuterFirst + intSlot].dir
		if absf(vc3Outward.x) > 0.9995 or absf(vc3Outward.z) > 0.9995:
			intOptionArray.append(intOuterFirst + intSlot)
	if intOptionArray.is_empty():
		intOptionArray.append(intOuterFirst)
	_intStart = intOptionArray[objRng.randi_range(0, intOptionArray.size() - 1)]
	var vc3StartOutward: Vector3 = _dicNodeArray[_intStart].dir
	vc3EntranceDirection = Vector3(round(vc3StartOutward.x), 0.0, round(vc3StartOutward.z)).normalized()


## Growing-tree maze over the candidate graph, then prune, add loops and turn
## some two-exit caverns into bare tubes.
func _carve(objRng: RandomNumberGenerator) -> Array:
	var objConfig := objSettings
	var intNodeCount := _dicNodeArray.size()
	var intAdjacentArray: Array = []
	for intIndex in intNodeCount:
		intAdjacentArray.append([])
	for intCandidate in _dicCandidateArray.size():
		intAdjacentArray[_dicCandidateArray[intCandidate].i].append(intCandidate)
		intAdjacentArray[_dicCandidateArray[intCandidate].j].append(intCandidate)
	var intInTreeArray := PackedByteArray()
	intInTreeArray.resize(intNodeCount)
	var dicUsedCandidates: Dictionary = {}
	var intActiveArray: Array[int] = [_intStart]
	intInTreeArray[_intStart] = 1
	while not intActiveArray.is_empty():
		var intActiveIndex := intActiveArray.size() - 1
		if objRng.randf() < objConfig.fltBranchiness:
			intActiveIndex = objRng.randi_range(0, intActiveArray.size() - 1)
		var intNode: int = intActiveArray[intActiveIndex]
		var intOptionArray: Array[int] = []
		var fltTotal := 0.0
		for intCandidate in intAdjacentArray[intNode]:
			var dicCandidate: Dictionary = _dicCandidateArray[intCandidate]
			var intOtherNode: int = dicCandidate.j if dicCandidate.i == intNode else dicCandidate.i
			if intInTreeArray[intOtherNode] == 0:
				intOptionArray.append(intCandidate)
				fltTotal += dicCandidate.w
		if intOptionArray.is_empty():
			intActiveArray.remove_at(intActiveIndex)
			continue
		var fltPickWeight := objRng.randf() * fltTotal
		var intChosen: int = intOptionArray[intOptionArray.size() - 1]
		for intCandidate in intOptionArray:
			fltPickWeight -= _dicCandidateArray[intCandidate].w
			if fltPickWeight <= 0.0:
				intChosen = intCandidate
				break
		dicUsedCandidates[intChosen] = true
		var dicChosenCandidate: Dictionary = _dicCandidateArray[intChosen]
		var intChosenNode: int = dicChosenCandidate.j if dicChosenCandidate.i == intNode else dicChosenCandidate.i
		intInTreeArray[intChosenNode] = 1
		intActiveArray.append(intChosenNode)
	# Prune dead-end leaves until the fill target is met. Never disconnects.
	var intDegreeArray := PackedInt32Array()
	intDegreeArray.resize(intNodeCount)
	var intAliveArray := PackedByteArray()
	intAliveArray.resize(intNodeCount)
	intAliveArray.fill(1)
	for intCandidate in dicUsedCandidates:
		intDegreeArray[_dicCandidateArray[intCandidate].i] += 1
		intDegreeArray[_dicCandidateArray[intCandidate].j] += 1
	var intCount := intNodeCount
	var intTarget := maxi(2, int(round(objConfig.fltFill * intNodeCount)))
	while intCount > intTarget:
		var intLeafArray: Array[int] = []
		for intIndex in intNodeCount:
			if intAliveArray[intIndex] == 1 and intDegreeArray[intIndex] == 1 and intIndex != _intStart and intIndex != _intCore:
				intLeafArray.append(intIndex)
		if intLeafArray.is_empty():
			break
		var intLeaf: int = intLeafArray[objRng.randi_range(0, intLeafArray.size() - 1)]
		for intCandidate in intAdjacentArray[intLeaf]:
			if dicUsedCandidates.has(intCandidate):
				dicUsedCandidates.erase(intCandidate)
				intDegreeArray[_dicCandidateArray[intCandidate].i] -= 1
				intDegreeArray[_dicCandidateArray[intCandidate].j] -= 1
				break
		intAliveArray[intLeaf] = 0
		intCount -= 1
	# Extra connections so there is more than one way round.
	for intCandidate in _dicCandidateArray.size():
		if dicUsedCandidates.has(intCandidate):
			continue
		var dicCandidate: Dictionary = _dicCandidateArray[intCandidate]
		if intAliveArray[dicCandidate.i] == 1 and intAliveArray[dicCandidate.j] == 1 and objRng.randf() < objConfig.fltLoopChance:
			dicUsedCandidates[intCandidate] = true
	var intKeyArray: Array = dicUsedCandidates.keys()
	intKeyArray.sort()
	var dicTempLinkArray: Array = []
	for intCandidate in intKeyArray:
		var dicCandidate: Dictionary = _dicCandidateArray[intCandidate]
		dicTempLinkArray.append({"a": dicCandidate.i, "b": dicCandidate.j, "via": [], "aim_a": dicCandidate.aim_i, "aim_b": dicCandidate.aim_j,
				"cells": [dicCandidate.ci, dicCandidate.cj], "alive": true})
	# Passages: a two-exit cavern becomes a tube that crosses its cell.
	var intOrderArray: Array[int] = []
	for intIndex in intNodeCount:
		intOrderArray.append(intIndex)
	for intIndex in range(intNodeCount - 1, 0, -1):
		var intSwapIndex := objRng.randi_range(0, intIndex)
		var intSwap: int = intOrderArray[intIndex]
		intOrderArray[intIndex] = intOrderArray[intSwapIndex]
		intOrderArray[intSwapIndex] = intSwap
	for intNode in intOrderArray:
		if intAliveArray[intNode] == 0 or intNode == _intStart or intNode == _intCore:
			continue
		if objRng.randf() >= objConfig.fltPassageChance:
			continue
		var intNodeLinkArray: Array[int] = []
		for intLinkIndex in dicTempLinkArray.size():
			if dicTempLinkArray[intLinkIndex].alive and (dicTempLinkArray[intLinkIndex].a == intNode or dicTempLinkArray[intLinkIndex].b == intNode):
				intNodeLinkArray.append(intLinkIndex)
		if intNodeLinkArray.size() != 2:
			continue
		var dicFirstLink: Dictionary = dicTempLinkArray[intNodeLinkArray[0]]
		var dicSecondLink: Dictionary = dicTempLinkArray[intNodeLinkArray[1]]
		var intEndX: int = dicFirstLink.b if dicFirstLink.a == intNode else dicFirstLink.a
		var intEndY: int = dicSecondLink.b if dicSecondLink.a == intNode else dicSecondLink.a
		if intEndX == intEndY:
			continue
		var intFirstViaArray: Array = dicFirstLink.via.duplicate()
		var vc3FirstCellArray: Array = dicFirstLink.cells.duplicate()
		var vc3AimX: Vector3 = dicFirstLink.aim_a
		if dicFirstLink.a == intNode:
			intFirstViaArray.reverse()
			vc3FirstCellArray.reverse()
			vc3AimX = dicFirstLink.aim_b
		var intSecondViaArray: Array = dicSecondLink.via.duplicate()
		var vc3SecondCellArray: Array = dicSecondLink.cells.duplicate()
		var vc3AimY: Vector3 = dicSecondLink.aim_b
		if dicSecondLink.b == intNode:
			intSecondViaArray.reverse()
			vc3SecondCellArray.reverse()
			vc3AimY = dicSecondLink.aim_a
		dicFirstLink.alive = false
		dicSecondLink.alive = false
		intAliveArray[intNode] = 0
		dicTempLinkArray.append({"a": intEndX, "b": intEndY, "via": intFirstViaArray + [intNode] + intSecondViaArray, "aim_a": vc3AimX, "aim_b": vc3AimY,
				"cells": vc3FirstCellArray + vc3SecondCellArray, "alive": true})
	var dicLinkArray: Array = []
	for dicLink in dicTempLinkArray:
		if dicLink.alive:
			dicLinkArray.append(dicLink)
	return dicLinkArray


func _make_rooms_and_links(dicTempLinkArray: Array, objRng: RandomNumberGenerator) -> void:
	var objConfig := objSettings
	var bolIsGrid := objConfig.intLayoutMode == MegaSettings.LayoutMode.GRID_DUNGEON
	var dicUsedNodes: Dictionary = {_intStart: true, _intCore: true}
	for dicLink in dicTempLinkArray:
		dicUsedNodes[dicLink.a] = true
		dicUsedNodes[dicLink.b] = true
	var intIdArray: Array = dicUsedNodes.keys()
	intIdArray.sort()
	var dicNodeRoom: Dictionary = {}
	for intNode in intIdArray:
		var dicNodeData: Dictionary = _dicNodeArray[intNode]
		var objRoom := MegaRoomData.new()
		objRoom.intId = objRoomArray.size()
		objRoom.vc3Center = dicNodeData.center
		objRoom.vc3Half = dicNodeData.half
		objRoom.set_yaw(dicNodeData.yaw)
		objRoom.intRoomSeed = mix_seed(intLayoutSeed, 7000 + intNode)
		objRoom.intTheme = mix_seed(intLayoutSeed, 9000 + intNode) % 9973
		dicNodeRoom[intNode] = objRoom.intId
		objRoomArray.append(objRoom)
		if bolIsGrid:
			dicGridMap[dicNodeData.cell] = "o"
	intStartRoom = dicNodeRoom[_intStart]
	intCoreRoom = dicNodeRoom[_intCore]
	var vc3Wander := (objConfig.cav() + Vector3.ONE * objConfig.gap()) * 0.5 - Vector3.ONE * objConfig.radius() * 2.6
	vc3Wander = Vector3(maxf(vc3Wander.x, 0.0), maxf(vc3Wander.y, 0.0), maxf(vc3Wander.z, 0.0)) * objConfig.fltWindAmount
	for dicLink in dicTempLinkArray:
		var objLink := MegaLinkData.new()
		objLink.intId = objLinkArray.size()
		objLink.intRoomA = dicNodeRoom[dicLink.a]
		objLink.intRoomB = dicNodeRoom[dicLink.b]
		objLink.fltRadius = objConfig.radius()
		objLink.intLinkSeed = mix_seed(intLayoutSeed, 50000 + objLink.intId)
		objLink.bolWinding = objRng.randf() < objConfig.fltWindingChance
		for intNode in dicLink.via:
			var vc3Point: Vector3 = _dicNodeArray[intNode].center
			if objLink.bolWinding:
				vc3Point += Vector3(objRng.randf_range(-1, 1) * vc3Wander.x, objRng.randf_range(-1, 1) * vc3Wander.y,
						objRng.randf_range(-1, 1) * vc3Wander.z)
			objLink.vc3ViaArray.append(vc3Point)
			if bolIsGrid:
				dicGridMap[_dicNodeArray[intNode].cell] = "="
		objLink.set_meta("aim_a", dicLink.aim_a)
		objLink.set_meta("aim_b", dicLink.aim_b)
		objLinkArray.append(objLink)
		objRoomArray[objLink.intRoomA].intLinkArray.append(objLink.intId)
		objRoomArray[objLink.intRoomB].intLinkArray.append(objLink.intId)
		if bolIsGrid:
			var vc3CellArray: Array = dicLink.cells
			for intCellPair in range(0, vc3CellArray.size() - 1, 2):
				dicGridOpen[_pair_key(vc3CellArray[intCellPair], vc3CellArray[intCellPair + 1])] = true


static func _pair_key(vc3CellA: Vector3i, vc3CellB: Vector3i) -> String:
	if vc3CellB < vc3CellA:
		var vc3Swap := vc3CellA
		vc3CellA = vc3CellB
		vc3CellB = vc3Swap
	return "%d,%d,%d|%d,%d,%d" % [vc3CellA.x, vc3CellA.y, vc3CellA.z, vc3CellB.x, vc3CellB.y, vc3CellB.z]


## Where on a cavern's walls an opening goes, given the point the tube heads to.
func _port_for(objRoom: MegaRoomData, intLinkId: int, vc3Aim: Vector3, fltRadius: float) -> Dictionary:
	var fltTile := objSettings.tile()
	var vc3Offset := objRoom.to_local(vc3Aim)
	var intBest := 0
	var fltBestRatio := -1.0
	for intAxis in 3:
		var fltRatio := absf(vc3Offset[intAxis]) / objRoom.vc3Half[intAxis]
		if fltRatio > fltBestRatio:
			fltBestRatio = fltRatio
			intBest = intAxis
	var fltSign := 1.0 if vc3Offset[intBest] >= 0.0 else -1.0
	var vc3Point := vc3Offset * (objRoom.vc3Half[intBest] / maxf(absf(vc3Offset[intBest]), 0.001))
	vc3Point[intBest] = fltSign * objRoom.vc3Half[intBest]
	var fltMargin := fltRadius + fltTile * 1.6
	for intAxis in 3:
		if intAxis != intBest:
			var fltLimit := maxf(objRoom.vc3Half[intAxis] - fltMargin, 0.0)
			vc3Point[intAxis] = clampf(vc3Point[intAxis], -fltLimit, fltLimit)
	return {"link": intLinkId, "wall": intBest * 2 + (0 if fltSign > 0.0 else 1), "local": vc3Point, "radius": fltRadius}


func _place_ports() -> void:
	var fltTile := objSettings.tile()
	for objLink in objLinkArray:
		var vc3AimA: Vector3 = objLink.get_meta("aim_a")
		var vc3AimB: Vector3 = objLink.get_meta("aim_b")
		if not objLink.vc3ViaArray.is_empty():
			# The first / last empty cell centre is already what the aims point at
			# in the grid; in the ring maze aim at the passage itself.
			if objSettings.intLayoutMode == MegaSettings.LayoutMode.RING_MAZE:
				vc3AimA = objLink.vc3ViaArray[0]
				vc3AimB = objLink.vc3ViaArray[objLink.vc3ViaArray.size() - 1]
		objRoomArray[objLink.intRoomA].dicPortArray.append(_port_for(objRoomArray[objLink.intRoomA], objLink.intId, vc3AimA, objLink.fltRadius))
		objRoomArray[objLink.intRoomB].dicPortArray.append(_port_for(objRoomArray[objLink.intRoomB], objLink.intId, vc3AimB, objLink.fltRadius))
	# Keep openings on the same wall apart.
	for objRoom in objRoomArray:
		_separate_ports(objRoom, fltTile)
	for objRoom in objRoomArray:
		for dicPort in objRoom.dicPortArray:
			var objLink: MegaLinkData = objLinkArray[dicPort.link]
			var intAxis: int = dicPort.wall >> 1
			var vc3LocalNormal := Vector3.ZERO
			vc3LocalNormal[intAxis] = 1.0 if (dicPort.wall & 1) == 0 else -1.0
			var vc3World := objRoom.to_world(dicPort.local)
			var vc3Normal := (objRoom.trnBasis * vc3LocalNormal).normalized()
			if objLink.intRoomA == objRoom.intId:
				objLink.vc3PortA = vc3World
				objLink.vc3NormalA = vc3Normal
			else:
				objLink.vc3PortB = vc3World
				objLink.vc3NormalB = vc3Normal


func _separate_ports(objRoom: MegaRoomData, fltTile: float) -> void:
	for intWall in 6:
		var dicWallPortArray: Array = []
		for dicPort in objRoom.dicPortArray:
			if dicPort.wall == intWall:
				dicWallPortArray.append(dicPort)
		if dicWallPortArray.size() < 2:
			continue
		var intAxis: int = intWall >> 1
		for intIteration in 8:
			var bolMoved := false
			for intIndex in dicWallPortArray.size():
				for intOther in range(intIndex + 1, dicWallPortArray.size()):
					var vc3FirstPort: Vector3 = dicWallPortArray[intIndex].local
					var vc3SecondPort: Vector3 = dicWallPortArray[intOther].local
					var fltNeeded: float = dicWallPortArray[intIndex].radius + dicWallPortArray[intOther].radius + fltTile * 3.0
					var vc3Delta := vc3SecondPort - vc3FirstPort
					vc3Delta[intAxis] = 0.0
					var fltDistance := vc3Delta.length()
					if fltDistance >= fltNeeded:
						continue
					if fltDistance < 0.01:
						vc3Delta = Vector3.ZERO
						vc3Delta[(intAxis + 1) % 3] = 1.0
						fltDistance = 1.0
					var vc3Push := vc3Delta / fltDistance * (fltNeeded - fltDistance) * 0.5
					dicWallPortArray[intIndex].local = vc3FirstPort - vc3Push
					dicWallPortArray[intOther].local = vc3SecondPort + vc3Push
					bolMoved = true
			for dicPort in dicWallPortArray:
				var fltMargin: float = dicPort.radius + fltTile * 1.6
				var vc3Point: Vector3 = dicPort.local
				for intOtherAxis in 3:
					if intOtherAxis != intAxis:
						var fltLimit := maxf(objRoom.vc3Half[intOtherAxis] - fltMargin, 0.0)
						vc3Point[intOtherAxis] = clampf(vc3Point[intOtherAxis], -fltLimit, fltLimit)
				dicPort.local = vc3Point
			if not bolMoved:
				break


func _build_path(objLink: MegaLinkData, objRng: RandomNumberGenerator) -> void:
	var fltRadius := objLink.fltRadius
	var vc3PortA := objLink.vc3PortA
	var vc3PortB := objLink.vc3PortB
	var vc3Direct := vc3PortB - vc3PortA
	var fltDistance := vc3Direct.length()
	var fltSegmentLength := maxf(fltRadius * objSettings.fltTubeSegment, 1.0)
	var vc3DirectNormal := vc3Direct / maxf(fltDistance, 0.001)
	var bolAligned := objLink.vc3ViaArray.is_empty() and objLink.vc3NormalA.dot(vc3DirectNormal) > 0.9995 and objLink.vc3NormalB.dot(-vc3DirectNormal) > 0.9995
	var fltStub := minf(fltRadius * 1.6, fltDistance * 0.3)
	var vc3StubA := vc3PortA + objLink.vc3NormalA * fltStub
	var vc3StubB := vc3PortB + objLink.vc3NormalB * fltStub
	var vc3ControlArray: Array[Vector3] = [vc3PortA, vc3StubA]
	if objLink.vc3ViaArray.is_empty():
		var vc3Span := vc3StubB - vc3StubA
		var fltSpanLength := vc3Span.length()
		if objLink.bolWinding and fltSpanLength > fltRadius * 5.0:
			var vc3SpanDirection := vc3Span / fltSpanLength
			var vc3Side := vc3SpanDirection.cross(Vector3.UP)
			if vc3Side.length() < 0.1:
				vc3Side = vc3SpanDirection.cross(Vector3.RIGHT)
			vc3Side = vc3Side.normalized()
			var vc3SideUp := vc3Side.cross(vc3SpanDirection)
			var fltAmplitude := minf(fltSpanLength / 7.0, fltRadius * 1.6) * objSettings.fltWindAmount
			var fltAngle := objRng.randf() * TAU
			var vc3Offset := (vc3Side * cos(fltAngle) + vc3SideUp * sin(fltAngle)) * fltAmplitude
			vc3ControlArray.append(vc3StubA + vc3Span * 0.33 + vc3Offset)
			vc3ControlArray.append(vc3StubA + vc3Span * 0.67 - vc3Offset)
		else:
			objLink.bolWinding = false
	else:
		for vc3Via in objLink.vc3ViaArray:
			vc3ControlArray.append(vc3Via)
	vc3ControlArray.append(vc3StubB)
	vc3ControlArray.append(vc3PortB)
	objLink.bolStraight = bolAligned and not objLink.bolWinding
	var vc3DenseArray := PackedVector3Array()
	if objLink.bolStraight:
		vc3DenseArray.append(vc3PortA)
		vc3DenseArray.append(vc3PortB)
	else:
		vc3DenseArray = _catmull(vc3ControlArray)
	objLink.vc3PathArray = _resample(vc3DenseArray, fltSegmentLength)
	objLink.fltLength = 0.0
	for intIndex in range(objLink.vc3PathArray.size() - 1):
		objLink.fltLength += objLink.vc3PathArray[intIndex].distance_to(objLink.vc3PathArray[intIndex + 1])


static func _catmull(vc3ControlArray: Array[Vector3]) -> PackedVector3Array:
	var vc3ControlPointArray: Array[Vector3] = []
	for vc3Point in vc3ControlArray:
		if vc3ControlPointArray.is_empty() or vc3ControlPointArray[vc3ControlPointArray.size() - 1].distance_to(vc3Point) > 0.5:
			vc3ControlPointArray.append(vc3Point)
	var vc3PointArray := PackedVector3Array()
	if vc3ControlPointArray.size() < 2:
		vc3PointArray.append(vc3ControlArray[0])
		vc3PointArray.append(vc3ControlArray[vc3ControlArray.size() - 1])
		return vc3PointArray
	var intCount := vc3ControlPointArray.size()
	for intIndex in range(intCount - 1):
		var vc3Point1 := vc3ControlPointArray[intIndex]
		var vc3Point2 := vc3ControlPointArray[intIndex + 1]
		var vc3Point0 := vc3ControlPointArray[intIndex - 1] if intIndex > 0 else vc3Point1 * 2.0 - vc3Point2
		var vc3Point3 := vc3ControlPointArray[intIndex + 2] if intIndex + 2 < intCount else vc3Point2 * 2.0 - vc3Point1
		var fltKnot0 := 0.0
		var fltKnot1 := fltKnot0 + sqrt(maxf(vc3Point0.distance_to(vc3Point1), 0.001))
		var fltKnot2 := fltKnot1 + sqrt(maxf(vc3Point1.distance_to(vc3Point2), 0.001))
		var fltKnot3 := fltKnot2 + sqrt(maxf(vc3Point2.distance_to(vc3Point3), 0.001))
		var intStepCount := 14
		for intStep in intStepCount:
			var fltBlend := lerpf(fltKnot1, fltKnot2, float(intStep) / float(intStepCount))
			var vc3BlendA1 := vc3Point0 * ((fltKnot1 - fltBlend) / (fltKnot1 - fltKnot0)) + vc3Point1 * ((fltBlend - fltKnot0) / (fltKnot1 - fltKnot0))
			var vc3BlendA2 := vc3Point1 * ((fltKnot2 - fltBlend) / (fltKnot2 - fltKnot1)) + vc3Point2 * ((fltBlend - fltKnot1) / (fltKnot2 - fltKnot1))
			var vc3BlendA3 := vc3Point2 * ((fltKnot3 - fltBlend) / (fltKnot3 - fltKnot2)) + vc3Point3 * ((fltBlend - fltKnot2) / (fltKnot3 - fltKnot2))
			var vc3BlendB1 := vc3BlendA1 * ((fltKnot2 - fltBlend) / (fltKnot2 - fltKnot0)) + vc3BlendA2 * ((fltBlend - fltKnot0) / (fltKnot2 - fltKnot0))
			var vc3BlendB2 := vc3BlendA2 * ((fltKnot3 - fltBlend) / (fltKnot3 - fltKnot1)) + vc3BlendA3 * ((fltBlend - fltKnot1) / (fltKnot3 - fltKnot1))
			vc3PointArray.append(vc3BlendB1 * ((fltKnot2 - fltBlend) / (fltKnot2 - fltKnot1)) + vc3BlendB2 * ((fltBlend - fltKnot1) / (fltKnot2 - fltKnot1)))
	vc3PointArray.append(vc3ControlPointArray[intCount - 1])
	return vc3PointArray


static func _resample(vc3DenseArray: PackedVector3Array, fltSegmentLength: float) -> PackedVector3Array:
	var fltTotal := 0.0
	for intIndex in range(vc3DenseArray.size() - 1):
		fltTotal += vc3DenseArray[intIndex].distance_to(vc3DenseArray[intIndex + 1])
	var intCount := maxi(1, int(round(fltTotal / fltSegmentLength)))
	var fltStep := fltTotal / float(intCount)
	var vc3PointArray := PackedVector3Array()
	vc3PointArray.append(vc3DenseArray[0])
	var fltTravelled := 0.0
	var fltNextDistance := fltStep
	for intIndex in range(vc3DenseArray.size() - 1):
		var fltDistance := vc3DenseArray[intIndex].distance_to(vc3DenseArray[intIndex + 1])
		while fltNextDistance <= fltTravelled + fltDistance + 0.0001 and vc3PointArray.size() < intCount:
			vc3PointArray.append(vc3DenseArray[intIndex].lerp(vc3DenseArray[intIndex + 1], clampf((fltNextDistance - fltTravelled) / maxf(fltDistance, 0.0001), 0.0, 1.0)))
			fltNextDistance += fltStep
		fltTravelled += fltDistance
	vc3PointArray.append(vc3DenseArray[vc3DenseArray.size() - 1])
	return vc3PointArray


func _compute_hull() -> void:
	var objBox := objRoomArray[0].world_aabb()
	for objRoom in objRoomArray:
		objBox = objBox.merge(objRoom.world_aabb())
	for objLink in objLinkArray:
		var vc3TubeMargin := Vector3.ONE * objLink.fltRadius * 1.6
		for vc3Point in objLink.vc3PathArray:
			objBox = objBox.merge(AABB(vc3Point - vc3TubeMargin, vc3TubeMargin * 2.0))
	objHull = objBox.grow(objSettings.gap() * 0.5 + objSettings.tile())


func _add_entrance() -> void:
	var objRoom := objRoomArray[intStartRoom]
	var objLink := MegaLinkData.new()
	objLink.intId = objLinkArray.size()
	objLink.intRoomA = -1
	objLink.intRoomB = intStartRoom
	objLink.fltRadius = objSettings.radius()
	objLink.intLinkSeed = mix_seed(intLayoutSeed, 50000 + objLink.intId)
	var dicPort := _port_for(objRoom, objLink.intId, objRoom.vc3Center + vc3EntranceDirection * 1.0e6, objLink.fltRadius)
	# Do not share a wall position with an existing opening.
	objRoom.dicPortArray.append(dicPort)
	_separate_ports(objRoom, objSettings.tile())
	objLink.vc3PortB = objRoom.to_world(dicPort.local)
	objLink.vc3NormalB = vc3EntranceDirection
	# Distance from the opening to the hull face along the entrance direction.
	var vc3FarCorner := objHull.position + objHull.size
	var fltHullDistance := 0.0
	for intAxis in 3:
		if vc3EntranceDirection[intAxis] > 0.5:
			fltHullDistance = vc3FarCorner[intAxis] - objLink.vc3PortB[intAxis]
		elif vc3EntranceDirection[intAxis] < -0.5:
			fltHullDistance = objLink.vc3PortB[intAxis] - objHull.position[intAxis]
	objLink.vc3PortA = objLink.vc3PortB + vc3EntranceDirection * (fltHullDistance + objLink.fltRadius * 0.4)
	objLink.vc3NormalA = -vc3EntranceDirection
	var vc3DenseArray := PackedVector3Array([objLink.vc3PortA, objLink.vc3PortB])
	objLink.vc3PathArray = _resample(vc3DenseArray, maxf(objLink.fltRadius * objSettings.fltTubeSegment, 1.0))
	objLink.fltLength = objLink.vc3PortA.distance_to(objLink.vc3PortB)
	objLink.bolStraight = true
	objLinkArray.append(objLink)
	objRoom.intLinkArray.append(objLink.intId)
	intEntranceLink = objLink.intId


## Breadth-first search from the entrance. Returns the parent link of every
## cavern reached (-2 = not reached, -1 = the start itself).
func _bfs(dicClosedLinks: Dictionary) -> PackedInt32Array:
	var intParentLinkArray := PackedInt32Array()
	intParentLinkArray.resize(objRoomArray.size())
	intParentLinkArray.fill(-2)
	intParentLinkArray[intStartRoom] = -1
	var intQueueArray: Array[int] = [intStartRoom]
	var intHead := 0
	while intHead < intQueueArray.size():
		var intRoom: int = intQueueArray[intHead]
		intHead += 1
		for intLinkId in objRoomArray[intRoom].intLinkArray:
			var objLink: MegaLinkData = objLinkArray[intLinkId]
			if objLink.intRoomA < 0 or dicClosedLinks.has(intLinkId):
				continue
			var intOtherRoom := objLink.other(intRoom)
			if intParentLinkArray[intOtherRoom] == -2:
				intParentLinkArray[intOtherRoom] = intLinkId
				intQueueArray.append(intOtherRoom)
	return intParentLinkArray


## Links from the entrance to the core, avoiding closed ones. Empty if cut off.
func _route_links(dicClosedLinks: Dictionary) -> Array[int]:
	var intParentLinkArray := _bfs(dicClosedLinks)
	var intLinkArray: Array[int] = []
	if intParentLinkArray[intCoreRoom] == -2:
		return intLinkArray
	var intRoom := intCoreRoom
	while intRoom != intStartRoom:
		var intLinkId: int = intParentLinkArray[intRoom]
		intLinkArray.push_front(intLinkId)
		intRoom = objLinkArray[intLinkId].other(intRoom)
	return intLinkArray


func _compute_depths() -> void:
	var intQueueArray: Array[int] = [intStartRoom]
	var dicSeen: Dictionary = {intStartRoom: true}
	objRoomArray[intStartRoom].intDepth = 0
	var intHead := 0
	while intHead < intQueueArray.size():
		var intRoom: int = intQueueArray[intHead]
		intHead += 1
		for intLinkId in objRoomArray[intRoom].intLinkArray:
			var objLink: MegaLinkData = objLinkArray[intLinkId]
			if objLink.intRoomA < 0:
				continue
			var intOtherRoom := objLink.other(intRoom)
			if not dicSeen.has(intOtherRoom):
				dicSeen[intOtherRoom] = true
				objRoomArray[intOtherRoom].intDepth = objRoomArray[intRoom].intDepth + 1
				intQueueArray.append(intOtherRoom)
	var intRouteArray := _route_links({})
	intMainPathArray = PackedInt32Array([intStartRoom])
	var intCurrentRoom := intStartRoom
	for intLinkId in intRouteArray:
		intCurrentRoom = objLinkArray[intLinkId].other(intCurrentRoom)
		intMainPathArray.append(intCurrentRoom)


## Lock-and-key gates. Each gate is a set of tubes that together cut the
## entrance off from the core; its objective is always placed somewhere the
## player can reach with that gate (and every later gate) still shut.
func _place_gates(objRng: RandomNumberGenerator) -> void:
	var objConfig := objSettings
	var intRouteArray := _route_links({})
	if objConfig.intGateCount <= 0 or intRouteArray.size() < 2 or objConfig.intGateTypes == 0:
		return
	var dicTakenLinks: Dictionary = {}
	var dicCutArray: Array = []
	for intGate in objConfig.intGateCount:
		var fltRouteFraction := float(intGate + 1) / float(objConfig.intGateCount + 1)
		var intRouteIndex := clampi(int(round(fltRouteFraction * float(intRouteArray.size() - 1) + objRng.randf_range(-0.4, 0.4))), 1, intRouteArray.size() - 1)
		if dicTakenLinks.has(intRouteArray[intRouteIndex]):
			continue
		var dicCut: Dictionary = {intRouteArray[intRouteIndex]: true}
		var bolSealed := false
		for intIteration in 16:
			var intAlternateLinkArray := _route_links(dicCut)
			if intAlternateLinkArray.is_empty():
				bolSealed = true
				break
			var intAlternateIndex := clampi(int(round(fltRouteFraction * float(intAlternateLinkArray.size() - 1))), 0, intAlternateLinkArray.size() - 1)
			dicCut[intAlternateLinkArray[intAlternateIndex]] = true
		if not bolSealed:
			continue
		for intLinkId in dicCut.keys():
			var dicTrial := dicCut.duplicate()
			dicTrial.erase(intLinkId)
			if not dicTrial.is_empty() and _route_links(dicTrial).is_empty():
				dicCut = dicTrial
		var bolClash := false
		for intLinkId in dicCut:
			if dicTakenLinks.has(intLinkId):
				bolClash = true
		if bolClash:
			continue
		for intLinkId in dicCut:
			dicTakenLinks[intLinkId] = true
		dicCutArray.append(dicCut)
	var intTypeArray: Array[int] = []
	for intType in [MegaSettings.GATE_KEY_ITEMS, MegaSettings.GATE_KILL_COUNT, MegaSettings.GATE_DESTROY_SUPPORT]:
		if (objConfig.intGateTypes & intType) != 0:
			intTypeArray.append(intType)
	var intPreviousReachArray := PackedInt32Array()
	var dicKeyRooms: Dictionary = {}
	for intGate in dicCutArray.size():
		var dicClosedLinks: Dictionary = {}
		for intLaterGate in range(intGate, dicCutArray.size()):
			for intLinkId in dicCutArray[intLaterGate]:
				dicClosedLinks[intLinkId] = true
		var intReachArray := _bfs(dicClosedLinks)
		var intBest := -1
		var fltBestScore := -INF
		for objRoom in objRoomArray:
			if intReachArray[objRoom.intId] == -2 or dicKeyRooms.has(objRoom.intId):
				continue
			var fltScore := float(objRoom.intDepth) + objRng.randf() * 1.5
			if objRoom.intId == intStartRoom:
				fltScore -= 100.0
			if objRoom.intId == intCoreRoom:
				fltScore -= 50.0
			if not intPreviousReachArray.is_empty() and intPreviousReachArray[objRoom.intId] == -2:
				fltScore += 20.0  # new ground since the previous gate
			if objRoom.intLinkArray.size() == 1:
				fltScore += 6.0   # dead ends make good objective rooms
			if fltScore > fltBestScore:
				fltBestScore = fltScore
				intBest = objRoom.intId
		if intBest < 0:
			intBest = intStartRoom
		dicKeyRooms[intBest] = true
		var intGateType: int = intTypeArray[objRng.randi_range(0, intTypeArray.size() - 1)]
		var intRequired := 1
		if intGateType == MegaSettings.GATE_KEY_ITEMS:
			intRequired = objConfig.intKeyItemsPerGate
		elif intGateType == MegaSettings.GATE_KILL_COUNT:
			intRequired = objRng.randi_range(mini(objConfig.vc2KillsRequired.x, objConfig.vc2KillsRequired.y),
					maxi(objConfig.vc2KillsRequired.x, objConfig.vc2KillsRequired.y))
		var intGateId := dicGateArray.size()
		var intGateLinkArray := PackedInt32Array()
		for intLinkId in dicCutArray[intGate]:
			intGateLinkArray.append(intLinkId)
			var objLink: MegaLinkData = objLinkArray[intLinkId]
			objLink.intGateId = intGateId
			if intReachArray[objLink.intRoomA] != -2 and intReachArray[objLink.intRoomB] == -2:
				objLink.bolGateNearA = true
			elif intReachArray[objLink.intRoomB] != -2 and intReachArray[objLink.intRoomA] == -2:
				objLink.bolGateNearA = false
			else:
				objLink.bolGateNearA = objRoomArray[objLink.intRoomA].intDepth <= objRoomArray[objLink.intRoomB].intDepth
		intGateLinkArray.sort()
		dicGateArray.append({"id": intGateId, "links": intGateLinkArray, "type": intGateType, "key_room": intBest,
				"required": intRequired})
		objRoomArray[intBest].intObjectiveGate = intGateId
		objRoomArray[intBest].intObjectiveType = intGateType
		objRoomArray[intBest].intObjectiveCount = intRequired
		intPreviousReachArray = intReachArray


func _assign_kinds(objRng: RandomNumberGenerator) -> void:
	for objRoom in objRoomArray:
		var intRealLinkCount := 0
		for intLinkId in objRoom.intLinkArray:
			if objLinkArray[intLinkId].intRoomA >= 0:
				intRealLinkCount += 1
		if objRoom.intId == intStartRoom:
			objRoom.intKind = MegaRoomData.Kind.START
		elif objRoom.intId == intCoreRoom:
			objRoom.intKind = MegaRoomData.Kind.CORE
		elif intRealLinkCount <= 1:
			objRoom.intKind = MegaRoomData.Kind.DEAD_END
		elif objRng.randf() < objSettings.fltPoiChance:
			objRoom.intKind = MegaRoomData.Kind.POI
		else:
			objRoom.intKind = MegaRoomData.Kind.CAVERN
	if objSettings.intLayoutMode == MegaSettings.LayoutMode.GRID_DUNGEON:
		# Map characters. The core covers several cells; mark them all.
		var vc3GridSize := objSettings.vc3GridSize
		var vc3Pitch := objSettings.cav() + Vector3.ONE * objSettings.gap()
		for intX in vc3GridSize.x:
			for intY in vc3GridSize.y:
				for intZ in vc3GridSize.z:
					var vc3Cell := Vector3i(intX, intY, intZ)
					var vc3Point := _cell_center(vc3Cell, vc3GridSize, vc3Pitch)
					for objRoom in objRoomArray:
						if objRoom.contains(vc3Point, 1.0):
							dicGridMap[vc3Cell] = _room_char(objRoom)
							break


func _room_char(objRoom: MegaRoomData) -> String:
	if objRoom.intObjectiveGate >= 0:
		return "K"
	match objRoom.intKind:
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
func room_at(vc3World: Vector3, fltMargin: float = 0.0, intHint: int = -1) -> int:
	if intHint >= 0 and intHint < objRoomArray.size() and objRoomArray[intHint].contains(vc3World, fltMargin):
		return intHint
	for objRoom in objRoomArray:
		if objRoom.contains(vc3World, fltMargin):
			return objRoom.intId
	return -1


## Tube whose centre line is nearest to a world position (within its radius x 1.6), or -1.
func link_at(vc3World: Vector3) -> int:
	var intBest := -1
	var fltBestDistance := INF
	for objLink in objLinkArray:
		var fltDistance := objLink.distance_to(vc3World)
		if fltDistance < objLink.fltRadius * 1.6 and fltDistance < fltBestDistance:
			fltBestDistance = fltDistance
			intBest = objLink.intId
	return intBest


func is_gate_link_closed(intLinkId: int, dicOpenGates: Dictionary) -> bool:
	var intGateId: int = objLinkArray[intLinkId].intGateId
	return intGateId >= 0 and not dicOpenGates.get(intGateId, false)


## Caverns within `intHops` tubes of the given ones. Does not look past shut gates.
func rooms_within(intFromRoomArray: Array, intHops: int, dicOpenGates: Dictionary) -> Dictionary:
	var dicRoomDistance: Dictionary = {}
	var intQueueArray: Array[int] = []
	for intRoom in intFromRoomArray:
		if intRoom >= 0 and not dicRoomDistance.has(intRoom):
			dicRoomDistance[intRoom] = 0
			intQueueArray.append(intRoom)
	var intHead := 0
	while intHead < intQueueArray.size():
		var intRoom: int = intQueueArray[intHead]
		intHead += 1
		if dicRoomDistance[intRoom] >= intHops:
			continue
		for intLinkId in objRoomArray[intRoom].intLinkArray:
			var objLink: MegaLinkData = objLinkArray[intLinkId]
			if objLink.intRoomA < 0 or is_gate_link_closed(intLinkId, dicOpenGates):
				continue
			var intOtherRoom := objLink.other(intRoom)
			if not dicRoomDistance.has(intOtherRoom):
				dicRoomDistance[intOtherRoom] = dicRoomDistance[intRoom] + 1
				intQueueArray.append(intOtherRoom)
	return dicRoomDistance


## Builds an AStar3D over cavern centres and tube centre lines, for AI ships.
## Point ids: cavern id, or ROUTE_LINK_BASE + link * ROUTE_LINK_STRIDE + index.
func build_astar() -> AStar3D:
	var objAstar := AStar3D.new()
	for objRoom in objRoomArray:
		objAstar.add_point(objRoom.intId, objRoom.vc3Center)
	for objLink in objLinkArray:
		var intPreviousPoint := -1
		var intPointCount := objLink.vc3PathArray.size()
		var intIndex := 0
		while intIndex < intPointCount:
			var intPointId := ROUTE_LINK_BASE + objLink.intId * ROUTE_LINK_STRIDE + intIndex
			objAstar.add_point(intPointId, objLink.vc3PathArray[intIndex])
			if intPreviousPoint >= 0:
				objAstar.connect_points(intPreviousPoint, intPointId)
			intPreviousPoint = intPointId
			if intIndex == intPointCount - 1:
				break
			intIndex = mini(intIndex + 2, intPointCount - 1)
		if objLink.intRoomA >= 0:
			objAstar.connect_points(objLink.intRoomA, ROUTE_LINK_BASE + objLink.intId * ROUTE_LINK_STRIDE)
		objAstar.connect_points(objLink.intRoomB, intPreviousPoint)
	return objAstar


## Enables / disables the route points of a gated tube.
func set_astar_gate(objAstar: AStar3D, intGateId: int, bolOpen: bool) -> void:
	if intGateId < 0 or intGateId >= dicGateArray.size():
		return
	for intLinkId in dicGateArray[intGateId].links:
		var objLink: MegaLinkData = objLinkArray[intLinkId]
		var intPointCount := objLink.vc3PathArray.size()
		var intIndex := 0
		while intIndex < intPointCount:
			var intPointId: int = ROUTE_LINK_BASE + intLinkId * ROUTE_LINK_STRIDE + intIndex
			if objAstar.has_point(intPointId):
				objAstar.set_point_disabled(intPointId, not bolOpen)
			if intIndex == intPointCount - 1:
				break
			intIndex = mini(intIndex + 2, intPointCount - 1)


## A stable fingerprint of the plan, used by the tests to prove determinism.
func fingerprint() -> int:
	var intHash := objRoomArray.size() * 31 + objLinkArray.size()
	for objRoom in objRoomArray:
		intHash = mix_seed(intHash, int(objRoom.vc3Center.x) + int(objRoom.vc3Center.y) * 3 + int(objRoom.vc3Center.z) * 7 + objRoom.intKind)
	for objLink in objLinkArray:
		intHash = mix_seed(intHash, objLink.intRoomA * 131 + objLink.intRoomB * 17 + objLink.vc3PathArray.size() + objLink.intGateId)
	return intHash


## Text map of a grid dungeon, one block per level (top level first).
func ascii_map() -> String:
	if objSettings.intLayoutMode != MegaSettings.LayoutMode.GRID_DUNGEON:
		var strLines := "Ring maze: %d caverns, %d tubes, %d gates\n" % [objRoomArray.size(), objLinkArray.size(), dicGateArray.size()]
		for objRoom in objRoomArray:
			strLines += "  #%d %s depth %d exits %d\n" % [objRoom.intId, objRoom.kind_name(), objRoom.intDepth, objRoom.intLinkArray.size()]
		return strLines
	var vc3GridSize := objSettings.vc3GridSize
	var strText := "S start  C core  o cavern  ! point of interest  x dead end  K gate objective  = bare tube  . solid\n"
	strText += "^ tube up, v tube down\n"
	for intY in range(vc3GridSize.y - 1, -1, -1):
		strText += "Level %d\n" % intY
		for intZ in vc3GridSize.z:
			var strRow := ""
			var strUnder := ""
			for intX in vc3GridSize.x:
				var vc3Cell := Vector3i(intX, intY, intZ)
				var strMapChar: String = dicGridMap.get(vc3Cell, ".")
				var strUp := "^" if dicGridOpen.has(_pair_key(vc3Cell, vc3Cell + Vector3i(0, 1, 0))) else " "
				var strDown := "v" if dicGridOpen.has(_pair_key(vc3Cell, vc3Cell + Vector3i(0, -1, 0))) else " "
				strRow += strUp + strMapChar + strDown
				strRow += "--" if dicGridOpen.has(_pair_key(vc3Cell, vc3Cell + Vector3i(1, 0, 0))) else "  "
				strUnder += " | " if dicGridOpen.has(_pair_key(vc3Cell, vc3Cell + Vector3i(0, 0, 1))) else "   "
				strUnder += "  "
			strText += "  " + strRow + "\n  " + strUnder + "\n"
	return strText
