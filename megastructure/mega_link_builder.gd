@tool
class_name MegaLinkBuilder
extends RefCounted
## Turns one tube's centre line into panels, ribs, lights, colliders, end caps
## and (if it is gated) a gate placement.

static func build(objLink: MegaLinkData, objLayout: MegaLayout) -> MegaPieces:
	var intStartTime := Time.get_ticks_usec()
	var objSettings := objLayout.objSettings
	var objPieces := MegaPieces.new()
	var vc3Base := objLink.vc3PathArray[0]
	objPieces.trnOrigin = Transform3D(Basis.IDENTITY, vc3Base)
	var objRng := RandomNumberGenerator.new()
	objRng.seed = objLink.intLinkSeed
	var fltRadius := objLink.fltRadius
	var intSideCount := maxi(objSettings.intTubeSides, 3)
	var intPointCount := objLink.vc3PathArray.size()
	var fltBaseThickness := fltRadius * 0.14
	var colWall := objSettings.colWall
	var colLight := objSettings.theme_color(objLink.intLinkSeed % 9973)
	# Tangents and parallel-transported frames at each segment.
	var vc3TangentArray: Array[Vector3] = []
	for intIndex in range(intPointCount - 1):
		vc3TangentArray.append((objLink.vc3PathArray[intIndex + 1] - objLink.vc3PathArray[intIndex]).normalized())
	var vc3UpArray: Array[Vector3] = []
	var vc3Up := Vector3.UP
	if absf(vc3TangentArray[0].y) > 0.9:
		vc3Up = Vector3.BACK
	vc3Up = (vc3Up - vc3TangentArray[0] * vc3Up.dot(vc3TangentArray[0])).normalized()
	vc3UpArray.append(vc3Up)
	for intIndex in range(1, intPointCount - 1):
		var trnTurn := Quaternion(vc3TangentArray[intIndex - 1], vc3TangentArray[intIndex])
		vc3Up = (trnTurn * vc3Up)
		vc3Up = (vc3Up - vc3TangentArray[intIndex] * vc3Up.dot(vc3TangentArray[intIndex])).normalized()
		vc3UpArray.append(vc3Up)
	var fltTanHalf := tan(PI / float(intSideCount))
	var intSegmentCount := intPointCount - 1
	for intIndex in intSegmentCount:
		var vc3From := objLink.vc3PathArray[intIndex] - vc3Base
		var vc3To := objLink.vc3PathArray[intIndex + 1] - vc3Base
		var vc3Tangent := vc3TangentArray[intIndex]
		var fltSegmentLength := vc3From.distance_to(vc3To)
		var fltBendAngle := 0.0
		if intIndex > 0:
			fltBendAngle = maxf(fltBendAngle, vc3TangentArray[intIndex - 1].angle_to(vc3Tangent))
		if intIndex < intSegmentCount - 1:
			fltBendAngle = maxf(fltBendAngle, vc3TangentArray[intIndex + 1].angle_to(vc3Tangent))
		var fltWallThickness := fltBaseThickness
		if intSideCount != 4 and (intIndex == 0 or intIndex == intSegmentCount - 1):
			fltWallThickness = maxf(fltBaseThickness, fltRadius * 0.46)  # fills the corners where a round tube meets a square opening
		# Bends need overlap to close the outside of the corner; straight runs
		# must not overlap, or the shared faces flicker.
		var fltOverlap := 2.0 * (fltRadius + fltWallThickness) * tan(fltBendAngle * 0.5)
		if fltBendAngle > 0.001:
			fltOverlap += fltSegmentLength * 0.02
		var vc3Right := vc3Tangent.cross(vc3UpArray[intIndex]).normalized()
		var vc3Middle := (vc3From + vc3To) * 0.5
		var bolRib := objSettings.intTubeRibEvery > 0 and (intIndex % objSettings.intTubeRibEvery) == 0
		for intSide in intSideCount:
			var fltAngle := TAU * float(intSide) / float(intSideCount)
			var vc3Radial := vc3Right * cos(fltAngle) + vc3UpArray[intIndex] * sin(fltAngle)
			var vc3BasisZ := -vc3Radial
			var vc3BasisX := vc3Tangent.cross(vc3BasisZ).normalized()
			var trnBasis := Basis(vc3BasisX, vc3Tangent, vc3BasisZ)
			var fltWidth := 2.0 * (fltRadius + fltWallThickness) * fltTanHalf
			var fltShade := objRng.randf_range(0.85, 1.1)
			var colPart := Color(colWall.r * fltShade, colWall.g * fltShade, colWall.b * fltShade)
			objPieces.add_box(MegaPieces.Cat.TUBE, vc3Middle + vc3Radial * (fltRadius + fltWallThickness * 0.5), trnBasis,
					Vector3(fltWidth, fltSegmentLength + fltOverlap, fltWallThickness), colPart, true, objRng.randi() & 0xffff)
			if bolRib:
				var fltRibDepth := fltRadius * 0.09
				objPieces.add_box(MegaPieces.Cat.BLOCK, vc3From + vc3Radial * (fltRadius - fltRibDepth * 0.5 + 0.5), trnBasis,
						Vector3(2.0 * fltRadius * fltTanHalf, fltSegmentLength * 0.22, fltRibDepth + 1.0),
						Color(colPart.r * 1.3, colPart.g * 1.3, colPart.b * 1.3))
		# Light strip along the "ceiling".
		if intIndex % 2 == 1:
			var vc3UpDirection := vc3UpArray[intIndex]
			var trnLightBasis := Basis(vc3Right, vc3Tangent, vc3Right.cross(vc3Tangent).normalized())
			objPieces.add_box(MegaPieces.Cat.LIGHT, vc3Middle + vc3UpDirection * (fltRadius - fltRadius * 0.03), trnLightBasis,
					Vector3(fltRadius * 0.18, fltSegmentLength * 0.5, fltRadius * 0.04), colLight)
		if objSettings.bolRoomLights and intIndex % 6 == 2:
			objPieces.dicLightArray.append({"pos": vc3Middle, "color": colLight, "range": fltRadius * 5.0, "energy": objSettings.fltLightEnergy * 0.5})
	# End caps hide the void while the cavern beyond is not loaded.
	if objLink.intRoomA >= 0:
		objPieces.dicSpawnArray.append({"type": "cap", "end": 0, "radius": fltRadius,
				"xf": _frame(objLink.vc3PathArray[0] - vc3Base, vc3TangentArray[0], vc3UpArray[0], fltRadius * 0.35)})
	objPieces.dicSpawnArray.append({"type": "cap", "end": 1, "radius": fltRadius,
			"xf": _frame(objLink.vc3PathArray[intPointCount - 1] - vc3Base, vc3TangentArray[intSegmentCount - 1], vc3UpArray[intSegmentCount - 1], -fltRadius * 0.35)})
	# Gate.
	if objLink.intGateId >= 0:
		var fltWantedDistance := minf(fltRadius * 1.4, objLink.fltLength * 0.25)
		var fltTravelled := 0.0
		var intGateSegment := 0
		if objLink.bolGateNearA:
			for intIndex in intSegmentCount:
				fltTravelled += objLink.vc3PathArray[intIndex].distance_to(objLink.vc3PathArray[intIndex + 1])
				intGateSegment = intIndex
				if fltTravelled >= fltWantedDistance:
					break
		else:
			for intIndex in range(intSegmentCount - 1, -1, -1):
				fltTravelled += objLink.vc3PathArray[intIndex].distance_to(objLink.vc3PathArray[intIndex + 1])
				intGateSegment = intIndex
				if fltTravelled >= fltWantedDistance:
					break
		var vc3GatePoint := (objLink.vc3PathArray[intGateSegment] + objLink.vc3PathArray[intGateSegment + 1]) * 0.5 - vc3Base
		objPieces.dicSpawnArray.append({"type": "gate", "gate": objLink.intGateId, "radius": fltRadius,
				"xf": _frame(vc3GatePoint, vc3TangentArray[intGateSegment], vc3UpArray[intGateSegment], 0.0)})
	objPieces.apply_jitter(objSettings.fltJitterPosition * objSettings.fltMasterScale, objSettings.fltJitterScale, objLink.intLinkSeed ^ 0x51a7)
	objPieces.compute_aabb()
	objPieces.fltBuildMs = float(Time.get_ticks_usec() - intStartTime) / 1000.0
	return objPieces


## X = right, Y = up, Z = along the tube.
static func _frame(vc3Position: Vector3, vc3Tangent: Vector3, vc3Up: Vector3, fltAlong: float) -> Transform3D:
	var vc3AxisX := vc3Up.cross(vc3Tangent).normalized()
	return Transform3D(Basis(vc3AxisX, vc3Up, vc3Tangent), vc3Position + vc3Tangent * fltAlong)
