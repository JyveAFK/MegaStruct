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
	var objPieces: MegaPieces
	var objRng: RandomNumberGenerator
	var objSettings: MegaSettings
	var objRoom: MegaRoomData
	var vc3Half: Vector3
	var fltTile: float
	## Keep-clear capsules: [a, b, radius]
	var objLaneArray: Array = []
	## Keep-clear spheres: [centre, radius]
	var objSphereArray: Array = []
	var colWall: Color
	var colTheme: Color
	var dicFrameArray: Array = []
	## Scales counts with floor area, so the giant core gets its share.
	var fltArea: float = 1.0


static func build(objRoom: MegaRoomData, objLayout: MegaLayout, bolPlaceholderSubstructures: bool) -> MegaPieces:
	var intStartTime := Time.get_ticks_usec()
	var objContext := Ctx.new()
	objContext.objPieces = MegaPieces.new()
	objContext.objPieces.trnOrigin = objRoom.xform()
	objContext.objRng = RandomNumberGenerator.new()
	objContext.objRng.seed = objRoom.intRoomSeed
	objContext.objSettings = objLayout.objSettings
	objContext.objRoom = objRoom
	objContext.vc3Half = objRoom.vc3Half
	objContext.fltTile = objContext.objSettings.tile()
	objContext.colWall = objContext.objSettings.colWall
	objContext.colTheme = objContext.objSettings.theme_color(objRoom.intTheme)
	var vc3ReferenceSize := objContext.objSettings.cav()
	objContext.fltArea = clampf((objRoom.vc3Half.x * objRoom.vc3Half.z * 4.0) / maxf(vc3ReferenceSize.x * vc3ReferenceSize.z, 1.0), 0.4, 8.0)
	for objLane in port_lanes(objRoom, objContext.objSettings):
		objContext.objLaneArray.append([objLane[0], objLane[1], float(objLane[2]) * objContext.objSettings.fltLaneClearance])
	_walls(objContext)
	_objectives(objContext)
	_substructures(objContext, bolPlaceholderSubstructures)
	_columns(objContext)
	_beams(objContext)
	_braces(objContext)
	_spikes(objContext)
	_platforms(objContext)
	_cables(objContext)
	objContext.objPieces.apply_jitter(objContext.objSettings.fltJitterPosition * objContext.objSettings.fltMasterScale, objContext.objSettings.fltJitterScale, objRoom.intRoomSeed ^ 0x51a7)
	objContext.objPieces.compute_aabb()
	objContext.objPieces.fltBuildMs = float(Time.get_ticks_usec() - intStartTime) / 1000.0
	return objContext.objPieces


## Flight lanes every opening keeps clear: straight out of the opening (ships
## leave a tube along its axis), then on to the cavern centre.
## Each entry is [from, to, tube radius] in cavern space.
static func port_lanes(objRoom: MegaRoomData, objSettings: MegaSettings) -> Array:
	var objLaneArray: Array = []
	for dicPort in objRoom.dicPortArray:
		var intAxis: int = dicPort.wall >> 1
		var vc3Normal: Vector3 = MegaWallBuilder.wall_frame(dicPort.wall, objRoom.vc3Half).n
		var fltRadius: float = dicPort.radius
		var fltReach := minf(objRoom.vc3Half[intAxis] * 0.6, fltRadius * 5.0)
		var vc3Bend: Vector3 = dicPort.local + vc3Normal * fltReach
		objLaneArray.append([dicPort.local, vc3Bend, fltRadius])
		objLaneArray.append([vc3Bend, Vector3.ZERO, fltRadius])
	return objLaneArray


# ----------------------------------------------------------------- walls ----

static func _walls(objContext: Ctx) -> void:
	var intGlowWallArray: Array[int] = []
	for intIndex in objContext.objSettings.intGlowSlots:
		intGlowWallArray.append([0, 1, 4, 5][objContext.objRng.randi_range(0, 3)])
	var colGlow := Color(objContext.colTheme.r * 2.6, objContext.colTheme.g * 2.6, objContext.colTheme.b * 2.6)
	var vc3LightSpotArray: Array[Vector3] = []
	for intWall in 6:
		var dicFrame := MegaWallBuilder.wall_frame(intWall, objContext.vc3Half)
		objContext.dicFrameArray.append(dicFrame)
		var objOpeningArray: Array = []
		for dicPort in objContext.objRoom.dicPortArray:
			if dicPort.wall == intWall:
				var vc3Relative: Vector3 = dicPort.local - dicFrame.origin
				objOpeningArray.append([vc3Relative.dot(dicFrame.u), vc3Relative.dot(dicFrame.v), dicPort.radius])
		var intStyle := -1
		if intWall == 3:
			intStyle = MegaWallBuilder.Style.COFFER if objContext.objRng.randf() < 0.5 else MegaWallBuilder.Style.TERRACE
		var dicWallInfo := MegaWallBuilder.build_wall(objContext.objPieces, objContext.objRng, dicFrame.origin, dicFrame.u, dicFrame.v, dicFrame.n, dicFrame.hu, dicFrame.hv, objOpeningArray, {
			"tile": objContext.fltTile, "thickness": objContext.fltTile * 0.6, "relief": objContext.fltTile * 0.45 * objContext.objSettings.fltWallRelief,
			"color": objContext.colWall, "style": intStyle, "glow": intGlowWallArray.count(intWall), "glow_color": colGlow,
			"collide_relief": objContext.objSettings.bolWallCollisionFollowsRelief and objContext.objSettings.fltWallRelief > 0.0, "frames": true})
		dicFrame["openings"] = objOpeningArray
		for vc3Glow in dicWallInfo.glows:
			vc3LightSpotArray.append(vc3Glow + dicFrame.n * objContext.fltTile * 2.5)
	if not objContext.objSettings.bolRoomLights:
		return
	var fltReach := maxf(objContext.vc3Half.x, maxf(objContext.vc3Half.y, objContext.vc3Half.z)) * 1.9
	if vc3LightSpotArray.is_empty():
		vc3LightSpotArray.append(Vector3(0.0, objContext.vc3Half.y * 0.8, 0.0))
	for intIndex in mini(vc3LightSpotArray.size(), 3):
		objContext.objPieces.dicLightArray.append({"pos": vc3LightSpotArray[intIndex], "color": objContext.colTheme, "range": fltReach, "energy": objContext.objSettings.fltLightEnergy})


# ------------------------------------------------------------ keep-clear ----

static func _seg_clear(objContext: Ctx, vc3From: Vector3, vc3To: Vector3, fltRadius: float) -> bool:
	for objLane in objContext.objLaneArray:
		if MegaPieces.segment_distance(vc3From, vc3To, objLane[0], objLane[1]) < objLane[2] + fltRadius:
			return false
	for objSphere in objContext.objSphereArray:
		var vc3Nearest := Geometry3D.get_closest_point_to_segment(objSphere[0], vc3From, vc3To)
		if vc3Nearest.distance_to(objSphere[0]) < objSphere[1] + fltRadius:
			return false
	return true


static func _find_free(objContext: Ctx, fltRadius: float, fltRegion: float) -> Vector3:
	for intAttempt in 60:
		var vc3Position := Vector3(objContext.objRng.randf_range(-1, 1) * objContext.vc3Half.x, objContext.objRng.randf_range(-1, 1) * objContext.vc3Half.y,
				objContext.objRng.randf_range(-1, 1) * objContext.vc3Half.z) * fltRegion
		if _seg_clear(objContext, vc3Position, vc3Position, fltRadius):
			return vc3Position
	return Vector3.INF


# ------------------------------------------------------------ objectives ----

static func _objectives(objContext: Ctx) -> void:
	var objRoom := objContext.objRoom
	if objRoom.intObjectiveGate < 0:
		return
	match objRoom.intObjectiveType:
		MegaSettings.GATE_KEY_ITEMS:
			for intIndex in objRoom.intObjectiveCount:
				var fltRadius := objContext.fltTile * 0.9
				var vc3Position := _find_free(objContext, fltRadius, 0.6)
				if vc3Position == Vector3.INF:
					# Fall back to a ring just outside the lanes.
					var fltAngle := TAU * float(intIndex) / float(maxi(objRoom.intObjectiveCount, 1))
					vc3Position = Vector3(cos(fltAngle) * objContext.vc3Half.x * 0.5, objContext.vc3Half.y * 0.5, sin(fltAngle) * objContext.vc3Half.z * 0.5)
				objContext.objSphereArray.append([vc3Position, fltRadius * 1.6])
				objContext.objPieces.dicSpawnArray.append({"type": "key", "gate": objRoom.intObjectiveGate, "index": intIndex, "radius": fltRadius,
						"xf": Transform3D(Basis.IDENTITY, vc3Position)})
		MegaSettings.GATE_KILL_COUNT:
			objContext.objPieces.dicSpawnArray.append({"type": "kill_zone", "gate": objRoom.intObjectiveGate,
					"required": objRoom.intObjectiveCount, "xf": Transform3D.IDENTITY})
		MegaSettings.GATE_DESTROY_SUPPORT:
			var fltThickness := objContext.fltTile * 1.3
			var vc3Spot := Vector3(objContext.vc3Half.x * 0.45, 0.0, objContext.vc3Half.z * 0.45)
			for intAttempt in 60:
				var fltX := objContext.objRng.randf_range(-0.7, 0.7) * objContext.vc3Half.x
				var fltZ := objContext.objRng.randf_range(-0.7, 0.7) * objContext.vc3Half.z
				if _seg_clear(objContext, Vector3(fltX, -objContext.vc3Half.y, fltZ), Vector3(fltX, objContext.vc3Half.y, fltZ), fltThickness):
					vc3Spot = Vector3(fltX, 0.0, fltZ)
					break
			objContext.objLaneArray.append([Vector3(vc3Spot.x, -objContext.vc3Half.y, vc3Spot.z), Vector3(vc3Spot.x, objContext.vc3Half.y, vc3Spot.z), fltThickness * 1.4])
			objContext.objPieces.dicSpawnArray.append({"type": "support", "gate": objRoom.intObjectiveGate,
					"size": Vector3(fltThickness, objContext.vc3Half.y * 2.0, fltThickness), "xf": Transform3D(Basis.IDENTITY, vc3Spot)})


# --------------------------------------------------------- substructures ----

static func _substructures(objContext: Ctx, bolPlaceholder: bool) -> void:
	var objRoom := objContext.objRoom
	var intCount := 0
	match objRoom.intKind:
		MegaRoomData.Kind.POI:
			intCount = 1 + (1 if objContext.objRng.randf() < 0.4 else 0)
		MegaRoomData.Kind.CORE:
			intCount = objContext.objRng.randi_range(2, 3)
		MegaRoomData.Kind.START:
			intCount = 0
		_:
			intCount = 1 if objContext.objRng.randf() < objContext.objSettings.fltSubstructureChance else 0
	var fltRadius := minf(objContext.vc3Half.x, minf(objContext.vc3Half.y, objContext.vc3Half.z)) * 2.0 * objContext.objSettings.fltSubstructureRadius
	for intIndex in intCount:
		var vc3Position := _find_free(objContext, fltRadius * 1.3, 0.6)
		if vc3Position == Vector3.INF:
			continue
		objContext.objSphereArray.append([vc3Position, fltRadius * 1.25])
		var strTether := "none"
		if objContext.objSettings.bolSubstructureTethers:
			strTether = _tether(objContext, vc3Position, fltRadius)
		objContext.objPieces.dicSpawnArray.append({"type": "substructure", "index": intIndex, "radius": fltRadius, "room": objRoom.intId,
				"tether": strTether, "xf": Transform3D(Basis(Vector3.UP, objContext.objRng.randf() * TAU), vc3Position)})
		if bolPlaceholder:
			_citadel(objContext, vc3Position, fltRadius)


## Hangs the substructure from the ceiling on chains, or joins it to the
## nearest side wall with a gantry. Returns which one was used.
static func _tether(objContext: Ctx, vc3Position: Vector3, fltRadius: float) -> String:
	var colChain := Color(objContext.colWall.r * 0.7, objContext.colWall.g * 0.7, objContext.colWall.b * 0.7)
	if objContext.objRng.randf() < 0.6:
		var vc3ChainPointArray: Array[Vector3] = []
		var bolClear := true
		for intChain in 4:
			var fltAngle := TAU * float(intChain) / 4.0 + 0.6
			var vc3Foot := vc3Position + Vector3(cos(fltAngle), 0.0, sin(fltAngle)) * fltRadius * 0.45 + Vector3.UP * fltRadius * 0.5
			var vc3Top := Vector3(vc3Foot.x + cos(fltAngle) * fltRadius * 0.8, objContext.vc3Half.y, vc3Foot.z + sin(fltAngle) * fltRadius * 0.8)
			vc3Top.x = clampf(vc3Top.x, -objContext.vc3Half.x, objContext.vc3Half.x)
			vc3Top.z = clampf(vc3Top.z, -objContext.vc3Half.z, objContext.vc3Half.z)
			if not _seg_clear_lanes_only(objContext, vc3Foot, vc3Top, objContext.fltTile * 0.1):
				bolClear = false
				break
			vc3ChainPointArray.append(vc3Foot)
			vc3ChainPointArray.append(vc3Top)
		if bolClear:
			for intChain in range(0, vc3ChainPointArray.size(), 2):
				objContext.objPieces.add_member(MegaPieces.Cat.CABLE, vc3ChainPointArray[intChain], vc3ChainPointArray[intChain + 1], objContext.fltTile * 0.09, colChain)
			return "chains"
	# Gantry to the nearest side wall.
	var vc3BestPoint := Vector3.ZERO
	var fltBestDistance := INF
	for vc3Candidate in [Vector3(objContext.vc3Half.x, vc3Position.y, vc3Position.z), Vector3(-objContext.vc3Half.x, vc3Position.y, vc3Position.z),
			Vector3(vc3Position.x, vc3Position.y, objContext.vc3Half.z), Vector3(vc3Position.x, vc3Position.y, -objContext.vc3Half.z)]:
		var fltDistance: float = vc3Candidate.distance_to(vc3Position)
		if fltDistance < fltBestDistance and _seg_clear_lanes_only(objContext, vc3Position, vc3Candidate, objContext.fltTile * 0.6):
			fltBestDistance = fltDistance
			vc3BestPoint = vc3Candidate
	if fltBestDistance < INF:
		var vc3From := vc3Position + (vc3BestPoint - vc3Position).normalized() * fltRadius * 0.4
		objContext.objPieces.add_truss(vc3From, vc3BestPoint, objContext.fltTile * 0.7, objContext.fltTile * 0.7, objContext.fltTile * 0.1,
				Color(objContext.colWall.r * 1.2, objContext.colWall.g * 1.2, objContext.colWall.b * 1.2))
		return "gantry"
	return "none"


static func _seg_clear_lanes_only(objContext: Ctx, vc3From: Vector3, vc3To: Vector3, fltRadius: float) -> bool:
	for objLane in objContext.objLaneArray:
		if MegaPieces.segment_distance(vc3From, vc3To, objLane[0], objLane[1]) < objLane[2] + fltRadius:
			return false
	return true


## Stand-in for a floating citadel so the anchor is visible before real
## substructure scenes are assigned.
static func _citadel(objContext: Ctx, vc3Position: Vector3, fltRadius: float) -> void:
	var colPart := Color(objContext.colWall.r * 1.25, objContext.colWall.g * 1.25, objContext.colWall.b * 1.25)
	var vc3BodySize := Vector3(fltRadius * 0.85, fltRadius * 0.9, fltRadius * 0.85)
	objContext.objPieces.add_box(MegaPieces.Cat.BLOCK, vc3Position, Basis.IDENTITY, vc3BodySize, colPart, true)
	var fltY := vc3Position.y + vc3BodySize.y * 0.5
	var fltWidth := vc3BodySize.x
	for intTier in 3:
		fltWidth *= objContext.objRng.randf_range(0.55, 0.8)
		var fltHeight := fltRadius * objContext.objRng.randf_range(0.2, 0.4)
		objContext.objPieces.add_box(MegaPieces.Cat.BLOCK, Vector3(vc3Position.x, fltY + fltHeight * 0.5, vc3Position.z), Basis.IDENTITY, Vector3(fltWidth, fltHeight, fltWidth), colPart)
		fltY += fltHeight
	fltY = vc3Position.y - vc3BodySize.y * 0.5
	fltWidth = vc3BodySize.x
	for intTier in 4:
		fltWidth *= objContext.objRng.randf_range(0.5, 0.75)
		var fltHeight := fltRadius * objContext.objRng.randf_range(0.25, 0.5)
		var vc3Offset := Vector3(objContext.objRng.randf_range(-1, 1), 0.0, objContext.objRng.randf_range(-1, 1)) * fltRadius * 0.08
		objContext.objPieces.add_box(MegaPieces.Cat.BLOCK, Vector3(vc3Position.x, fltY - fltHeight * 0.5, vc3Position.z) + vc3Offset, Basis.IDENTITY, Vector3(fltWidth, fltHeight, fltWidth), colPart)
		fltY -= fltHeight
	objContext.objPieces.add_box(MegaPieces.Cat.SPIKE, Vector3(vc3Position.x, fltY - fltRadius * 0.35, vc3Position.z), MegaPieces.basis_along(Vector3.DOWN),
			Vector3(fltRadius * 0.1, fltRadius * 0.7, fltRadius * 0.1), colPart)
	var colLamp := Color(objContext.colTheme.r * 3.0, objContext.colTheme.g * 3.0, objContext.colTheme.b * 3.0)
	for intLamp in 4:
		var fltAngle := TAU * float(intLamp) / 4.0
		var vc3Direction := Vector3(cos(fltAngle), 0.0, sin(fltAngle))
		objContext.objPieces.add_box(MegaPieces.Cat.LIGHT, vc3Position + vc3Direction * (vc3BodySize.x * 0.5 + 1.0) + Vector3.UP * vc3BodySize.y * 0.2,
				Basis.IDENTITY, Vector3(fltRadius * 0.06, fltRadius * 0.25, fltRadius * 0.06), colLamp)


# ----------------------------------------------------------------- struts ----

static func _column(objContext: Ctx, fltX: float, fltZ: float, fltThickness: float) -> bool:
	var vc3From := Vector3(fltX, -objContext.vc3Half.y, fltZ)
	var vc3To := Vector3(fltX, objContext.vc3Half.y, fltZ)
	if not _seg_clear(objContext, vc3From, vc3To, fltThickness * 0.9):
		return false
	var fltShade := objContext.objRng.randf_range(1.0, 1.25)
	var colPart := Color(objContext.colWall.r * fltShade, objContext.colWall.g * fltShade, objContext.colWall.b * fltShade)
	objContext.objPieces.add_member(MegaPieces.Cat.STRUT, vc3From, vc3To, fltThickness, colPart, true, objContext.objRng.randi() & 0xffff)
	var vc3CapSize := Vector3(fltThickness * 1.9, fltThickness * 0.9, fltThickness * 1.9)
	objContext.objPieces.add_box(MegaPieces.Cat.BLOCK, vc3From + Vector3.UP * vc3CapSize.y * 0.5, Basis.IDENTITY, vc3CapSize, colPart, true)
	objContext.objPieces.add_box(MegaPieces.Cat.BLOCK, vc3To - Vector3.UP * vc3CapSize.y * 0.5, Basis.IDENTITY, vc3CapSize, colPart, true)
	if objContext.objRng.randf() < 0.6:
		for fltHeightFactor in [-0.35, 0.35]:
			objContext.objPieces.add_box(MegaPieces.Cat.BLOCK, Vector3(fltX, objContext.vc3Half.y * fltHeightFactor, fltZ), Basis.IDENTITY,
					Vector3(fltThickness * 1.35, fltThickness * 0.5, fltThickness * 1.35), colPart)
	return true


static func _columns(objContext: Ctx) -> void:
	if objContext.objSettings.fltStrutDensity <= 0.0:
		return
	var fltThickness := objContext.fltTile * objContext.objRng.randf_range(0.55, 1.1)
	if objContext.objRng.randf() < 0.55:
		# Colonnades: evenly spaced rows of columns.
		var bolAlongX := objContext.objRng.randf() < 0.5
		var fltHalfAlong := objContext.vc3Half.x if bolAlongX else objContext.vc3Half.z
		var fltHalfAcross := objContext.vc3Half.z if bolAlongX else objContext.vc3Half.x
		var intPerRow := maxi(2, int(round(objContext.objRng.randf_range(3.0, 6.0) * sqrt(objContext.fltArea) * minf(objContext.objSettings.fltStrutDensity, 2.0))))
		var fltOffset := objContext.objRng.randf_range(0.3, 0.75) * fltHalfAcross
		for fltSide in [-1.0, 1.0]:
			if fltSide > 0.0 and objContext.objRng.randf() < 0.25:
				continue
			for intColumn in intPerRow:
				var fltAlong := -fltHalfAlong + 2.0 * fltHalfAlong * float(intColumn + 1) / float(intPerRow + 1)
				if bolAlongX:
					_column(objContext, fltAlong, fltOffset * fltSide, fltThickness)
				else:
					_column(objContext, fltOffset * fltSide, fltAlong, fltThickness)
	else:
		var intWantedCount := int(round(6.0 * objContext.objSettings.fltStrutDensity * objContext.fltArea * objContext.objRng.randf_range(0.5, 1.3)))
		var intPlacedCount := 0
		for intAttempt in intWantedCount * 4:
			if intPlacedCount >= intWantedCount:
				break
			var fltX := objContext.objRng.randf_range(-0.85, 0.85) * objContext.vc3Half.x
			var fltZ := objContext.objRng.randf_range(-0.85, 0.85) * objContext.vc3Half.z
			if _column(objContext, fltX, fltZ, fltThickness * objContext.objRng.randf_range(0.7, 1.2)):
				intPlacedCount += 1


static func _beams(objContext: Ctx) -> void:
	var intWantedCount := int(round(5.0 * objContext.objSettings.fltStrutDensity * sqrt(objContext.fltArea) * objContext.objRng.randf_range(0.5, 1.4)))
	var intPlacedCount := 0
	for intAttempt in intWantedCount * 4:
		if intPlacedCount >= intWantedCount:
			break
		var bolAlongX := objContext.objRng.randf() < 0.5
		var fltY := objContext.objRng.randf_range(-0.8, 0.8) * objContext.vc3Half.y
		var fltThickness := objContext.fltTile * objContext.objRng.randf_range(0.3, 0.7)
		var vc3From: Vector3
		var vc3To: Vector3
		if bolAlongX:
			var fltZ := objContext.objRng.randf_range(-0.85, 0.85) * objContext.vc3Half.z
			vc3From = Vector3(-objContext.vc3Half.x, fltY, fltZ)
			vc3To = Vector3(objContext.vc3Half.x, fltY, fltZ)
		else:
			var fltX := objContext.objRng.randf_range(-0.85, 0.85) * objContext.vc3Half.x
			vc3From = Vector3(fltX, fltY, -objContext.vc3Half.z)
			vc3To = Vector3(fltX, fltY, objContext.vc3Half.z)
		var fltRoll := objContext.objRng.randf()
		var fltShade := objContext.objRng.randf_range(1.0, 1.3)
		var colPart := Color(objContext.colWall.r * fltShade, objContext.colWall.g * fltShade, objContext.colWall.b * fltShade)
		if fltRoll < objContext.objSettings.fltTrussChance:
			if not _seg_clear(objContext, vc3From, vc3To, fltThickness * 2.2):
				continue
			objContext.objPieces.add_truss(vc3From, vc3To, fltThickness * 3.2, fltThickness * 2.4, fltThickness * 0.5, colPart)
		elif fltRoll < objContext.objSettings.fltTrussChance + 0.2:
			if not _seg_clear(objContext, vc3From, vc3To, fltThickness * 2.0):
				continue
			objContext.objPieces.add_member(MegaPieces.Cat.STRUT, vc3From, vc3To, fltThickness * 0.8, colPart, true, objContext.objRng.randi() & 0xffff, fltThickness * 3.5)
		else:
			if not _seg_clear(objContext, vc3From, vc3To, fltThickness):
				continue
			objContext.objPieces.add_member(MegaPieces.Cat.STRUT, vc3From, vc3To, fltThickness, colPart, true, objContext.objRng.randi() & 0xffff)
		intPlacedCount += 1


static func _braces(objContext: Ctx) -> void:
	var intWantedCount := int(round(6.0 * objContext.objSettings.fltStrutDensity * sqrt(objContext.fltArea) * objContext.objRng.randf_range(0.4, 1.3)))
	var intPlacedCount := 0
	for intAttempt in intWantedCount * 4:
		if intPlacedCount >= intWantedCount:
			break
		var intWall: int = [0, 1, 4, 5][objContext.objRng.randi_range(0, 3)]
		var dicFrame: Dictionary = objContext.dicFrameArray[intWall]
		var vc3Normal: Vector3 = dicFrame.n
		var vc3AxisU: Vector3 = dicFrame.u
		var fltHalfU: float = dicFrame.hu
		var bolUpward := objContext.objRng.randf() < 0.7
		var fltStartY := objContext.objRng.randf_range(-0.3, 0.5) * objContext.vc3Half.y * (1.0 if bolUpward else -1.0)
		var fltRise := (objContext.vc3Half.y - fltStartY) if bolUpward else (objContext.vc3Half.y + fltStartY)
		var fltInward: float = minf(fltRise, absf((dicFrame.origin as Vector3).dot(vc3Normal)) * 0.9)
		var vc3From: Vector3 = dicFrame.origin + vc3AxisU * (objContext.objRng.randf_range(-0.9, 0.9) * fltHalfU) + Vector3.UP * fltStartY
		var vc3To: Vector3 = vc3From + vc3Normal * fltInward + Vector3.UP * (fltRise if bolUpward else -fltRise)
		var fltThickness := objContext.fltTile * objContext.objRng.randf_range(0.3, 0.65)
		if not _seg_clear(objContext, vc3From, vc3To, fltThickness):
			continue
		var fltShade := objContext.objRng.randf_range(1.0, 1.25)
		objContext.objPieces.add_member(MegaPieces.Cat.STRUT, vc3From, vc3To, fltThickness,
				Color(objContext.colWall.r * fltShade, objContext.colWall.g * fltShade, objContext.colWall.b * fltShade), true, objContext.objRng.randi() & 0xffff)
		intPlacedCount += 1


# ----------------------------------------------------------------- spikes ----

static func _near_opening(dicFrame: Dictionary, fltCenterU: float, fltCenterV: float, fltMargin: float) -> bool:
	for objOpening in dicFrame.openings:
		if absf(fltCenterU - objOpening[0]) < objOpening[2] + fltMargin and absf(fltCenterV - objOpening[1]) < objOpening[2] + fltMargin:
			return true
	return false


static func _spikes(objContext: Ctx) -> void:
	var intClusterCount := int(round(5.0 * objContext.objSettings.fltSpikeDensity * objContext.fltArea * objContext.objRng.randf_range(0.6, 1.4)))
	var colPart := Color(objContext.colWall.r * 0.85, objContext.colWall.g * 0.85, objContext.colWall.b * 0.85)
	for intCluster in intClusterCount:
		var fltRoll := objContext.objRng.randf()
		var intWall := 2
		if fltRoll > 0.45:
			intWall = 3 if fltRoll < 0.65 else [0, 1, 4, 5][objContext.objRng.randi_range(0, 3)]
		var dicFrame: Dictionary = objContext.dicFrameArray[intWall]
		var vc3Normal: Vector3 = dicFrame.n
		var fltRoomDepth := absf((dicFrame.origin as Vector3).dot(vc3Normal)) * 2.0
		var fltCenterU := objContext.objRng.randf_range(-0.9, 0.9) * float(dicFrame.hu)
		var fltCenterV := objContext.objRng.randf_range(-0.9, 0.9) * float(dicFrame.hv)
		var fltSpread := objContext.fltTile * objContext.objRng.randf_range(0.8, 2.6)
		var fltLongestSpike := minf(fltRoomDepth * 0.35, objContext.fltTile * objContext.objRng.randf_range(2.0, 7.0))
		for intSpike in objContext.objRng.randi_range(5, 20):
			var fltOffsetU := objContext.objRng.randfn(0.0, 1.0) * fltSpread
			var fltOffsetV := objContext.objRng.randfn(0.0, 1.0) * fltSpread
			var fltSpikeU := clampf(fltCenterU + fltOffsetU, -float(dicFrame.hu), float(dicFrame.hu))
			var fltSpikeV := clampf(fltCenterV + fltOffsetV, -float(dicFrame.hv), float(dicFrame.hv))
			if _near_opening(dicFrame, fltSpikeU, fltSpikeV, objContext.fltTile * 1.5):
				continue
			var fltFalloff := 1.0 / (1.0 + (fltOffsetU * fltOffsetU + fltOffsetV * fltOffsetV) / (fltSpread * fltSpread))
			var fltLength := maxf(fltLongestSpike * fltFalloff * objContext.objRng.randf_range(0.5, 1.0), objContext.fltTile * 0.6)
			var fltRadius := fltLength * objContext.objRng.randf_range(0.035, 0.07)
			var vc3Axis := (vc3Normal + (dicFrame.u as Vector3) * objContext.objRng.randf_range(-0.08, 0.08)
					+ (dicFrame.v as Vector3) * objContext.objRng.randf_range(-0.08, 0.08)).normalized()
			var vc3Base: Vector3 = dicFrame.origin + (dicFrame.u as Vector3) * fltSpikeU + (dicFrame.v as Vector3) * fltSpikeV
			var vc3Tip := vc3Base + vc3Axis * fltLength
			if not _seg_clear(objContext, vc3Base, vc3Tip, fltRadius):
				continue
			objContext.objPieces.add_box(MegaPieces.Cat.SPIKE, vc3Base + vc3Axis * fltLength * 0.5, MegaPieces.basis_along(vc3Axis),
					Vector3(fltRadius * 2.0, fltLength, fltRadius * 2.0), colPart, false, objContext.objRng.randi() & 0xffff)
			if fltLength > objContext.fltTile * 2.5:
				objContext.objPieces.add_collider(vc3Base + vc3Axis * fltLength * 0.4, MegaPieces.basis_along(vc3Axis),
						Vector3(fltRadius, fltLength * 0.8, fltRadius), MegaPieces.Cat.SPIKE)


# -------------------------------------------------------------- platforms ----

static func _platforms(objContext: Ctx) -> void:
	var intStackCount := int(round(3.0 * objContext.objSettings.fltPlatformDensity * sqrt(objContext.fltArea) * objContext.objRng.randf_range(0.5, 1.5)))
	var colWarningLight := Color(3.0, 0.35, 0.25)
	for intStack in intStackCount:
		var intWall: int = [0, 1, 4, 5][objContext.objRng.randi_range(0, 3)]
		var dicFrame: Dictionary = objContext.dicFrameArray[intWall]
		var vc3Normal: Vector3 = dicFrame.n
		var vc3AxisU: Vector3 = dicFrame.u
		var vc3AxisV: Vector3 = dicFrame.v
		var fltHalfU: float = dicFrame.hu
		var fltHalfV: float = dicFrame.hv
		var fltCenterU := objContext.objRng.randf_range(-1.0, 1.0) * maxf(fltHalfU - objContext.fltTile * 2.0, 0.0)
		var fltTop := objContext.objRng.randf_range(-0.2, 0.85) * fltHalfV
		var fltSpacing := objContext.fltTile * objContext.objRng.randf_range(1.2, 2.5)
		var fltLength := objContext.fltTile * objContext.objRng.randf_range(1.8, 4.0)
		var fltWidth := objContext.fltTile * objContext.objRng.randf_range(0.9, 2.0)
		var fltThickness := objContext.fltTile * 0.16
		var fltShade := objContext.objRng.randf_range(1.05, 1.35)
		var colPart := Color(objContext.colWall.r * fltShade, objContext.colWall.g * fltShade, objContext.colWall.b * fltShade)
		for intPlatform in objContext.objRng.randi_range(2, 6):
			var fltCenterV := fltTop - float(intPlatform) * fltSpacing
			if fltCenterV < -fltHalfV + objContext.fltTile:
				break
			if _near_opening(dicFrame, fltCenterU, fltCenterV, objContext.fltTile * 1.5 + fltWidth * 0.5):
				continue
			var vc3WallPoint: Vector3 = dicFrame.origin + vc3AxisU * fltCenterU + vc3AxisV * fltCenterV
			var fltReach := fltLength * objContext.objRng.randf_range(0.8, 1.1)
			if not _seg_clear(objContext, vc3WallPoint, vc3WallPoint + vc3Normal * fltReach, fltWidth * 0.5):
				continue
			objContext.objPieces.add_box(MegaPieces.Cat.PLATFORM, vc3WallPoint + vc3Normal * (fltReach * 0.5), Basis(vc3AxisU, vc3AxisV, vc3Normal),
					Vector3(fltWidth, fltThickness, fltReach), colPart, true, objContext.objRng.randi() & 0xffff)
			objContext.objPieces.add_member(MegaPieces.Cat.STRUT, vc3WallPoint - vc3AxisV * (fltReach * 0.45), vc3WallPoint + vc3Normal * (fltReach * 0.65) - vc3AxisV * (fltThickness * 0.5),
					fltThickness * 0.8, colPart)
			for fltSide in [-1.0, 1.0]:
				objContext.objPieces.add_box(MegaPieces.Cat.LIGHT, vc3WallPoint + vc3Normal * (fltReach - fltThickness) + vc3AxisU * (fltWidth * 0.4 * fltSide) + vc3AxisV * fltThickness,
						Basis(vc3AxisU, vc3AxisV, vc3Normal), Vector3(fltThickness, fltThickness, fltThickness), colWarningLight)
			if objContext.objRng.randf() < 0.5 * objContext.objSettings.fltCableDensity:
				objContext.objPieces.add_cable(vc3WallPoint + vc3Normal * fltReach - vc3AxisV * fltThickness, vc3WallPoint - vc3AxisV * (fltSpacing * 0.8), fltReach * 0.25,
						objContext.fltTile * 0.03, Color(0.03, 0.03, 0.035), 7)


# ----------------------------------------------------------------- cables ----

static func _cables(objContext: Ctx) -> void:
	var intWantedCount := int(round(3.0 * objContext.objSettings.fltCableDensity * sqrt(objContext.fltArea) * objContext.objRng.randf_range(0.3, 1.5)))
	var colPart := Color(0.03, 0.03, 0.035)
	for intIndex in intWantedCount:
		var vc3From := _wall_point(objContext)
		var vc3To := _wall_point(objContext)
		if vc3From.distance_to(vc3To) < objContext.fltTile * 4.0:
			continue
		if not _seg_clear_lanes_only(objContext, vc3From, vc3To, 0.0):
			continue
		objContext.objPieces.add_cable(vc3From, vc3To, vc3From.distance_to(vc3To) * 0.07, objContext.fltTile * 0.035, colPart, 12)


static func _wall_point(objContext: Ctx) -> Vector3:
	var intWall: int = [0, 1, 2, 4, 5][objContext.objRng.randi_range(0, 4)]
	var dicFrame: Dictionary = objContext.dicFrameArray[intWall]
	return (dicFrame.origin as Vector3) + (dicFrame.u as Vector3) * (objContext.objRng.randf_range(-0.95, 0.95) * float(dicFrame.hu)) \
			+ (dicFrame.v as Vector3) * (objContext.objRng.randf_range(0.2, 0.95) * float(dicFrame.hv) if intWall != 2
			else objContext.objRng.randf_range(-0.95, 0.95) * float(dicFrame.hv))
