@tool
class_name MegaWallBuilder
extends RefCounted
## Tiles one flat surface with panels, cuts openings for tubes, adds blocky
## relief, glowing slots, door frames and merged box colliders.
## Used for cavern walls (normal pointing into the room) and for the outer
## hull (normal pointing out).

enum Style { PLAIN, PILASTERS, BANDS, TERRACE, COFFER }

## opt keys: thickness, relief, style (-1 = random), color, glow, glow_color,
## collide_relief, frames, tile. `objOpeningArray` holds [u, v, radius] in wall space.
## Requires u.cross(v) == n. Returns { glows: Array[Vector3], nu, nv, tu, tv, levels }.
static func build_wall(objPieces: MegaPieces, objRng: RandomNumberGenerator, vc3Origin: Vector3, vc3AxisU: Vector3,
		vc3AxisV: Vector3, vc3Normal: Vector3, fltHalfU: float, fltHalfV: float, objOpeningArray: Array, dicOptions: Dictionary) -> Dictionary:
	var fltTile: float = dicOptions.tile
	var fltThickness: float = dicOptions.thickness
	var fltRelief: float = dicOptions.relief
	var colBase: Color = dicOptions.color
	var intStyle: int = dicOptions.get("style", -1)
	if intStyle < 0:
		intStyle = objRng.randi_range(0, 4)
	var intColumnCount := maxi(1, int(round(2.0 * fltHalfU / fltTile)))
	var intRowCount := maxi(1, int(round(2.0 * fltHalfV / fltTile)))
	var fltTileU := 2.0 * fltHalfU / float(intColumnCount)
	var fltTileV := 2.0 * fltHalfV / float(intRowCount)
	var intLevelArray := PackedInt32Array()
	intLevelArray.resize(intColumnCount * intRowCount)
	var intPeriodU := objRng.randi_range(3, 6)
	var intPeriodV := objRng.randi_range(3, 5)
	var intOffsetU := objRng.randi_range(0, 5)
	var intOffsetV := objRng.randi_range(0, 5)
	var intLatticeWidth := intColumnCount / 4 + 3
	var intLatticeHeight := intRowCount / 4 + 3
	var fltLatticeArray := PackedFloat32Array()
	if intStyle == Style.TERRACE:
		fltLatticeArray.resize(intLatticeWidth * intLatticeHeight)
		for intIndex in fltLatticeArray.size():
			fltLatticeArray[intIndex] = objRng.randf()
	for intRow in intRowCount:
		for intColumn in intColumnCount:
			var intLevel := 0
			match intStyle:
				Style.PLAIN:
					intLevel = 1 if objRng.randf() < 0.05 else 0
				Style.PILASTERS:
					intLevel = 2 if (intColumn + intOffsetU) % intPeriodU == 0 else 0
					if intRow == 0 or intRow == intRowCount - 1:
						intLevel = maxi(intLevel, 1)
				Style.BANDS:
					var intBandRow := (intRow + intOffsetV) % intPeriodV
					intLevel = 2 if intBandRow == 0 else (1 if intBandRow == 1 else 0)
				Style.TERRACE:
					var fltLatticeX := float(intColumn) / 4.0
					var fltLatticeY := float(intRow) / 4.0
					var intLatticeX0 := int(fltLatticeX)
					var intLatticeY0 := int(fltLatticeY)
					var fltBlendX := fltLatticeX - float(intLatticeX0)
					var fltBlendY := fltLatticeY - float(intLatticeY0)
					var fltTop := lerpf(fltLatticeArray[intLatticeY0 * intLatticeWidth + intLatticeX0], fltLatticeArray[intLatticeY0 * intLatticeWidth + intLatticeX0 + 1], fltBlendX)
					var fltBlendBottom := lerpf(fltLatticeArray[(intLatticeY0 + 1) * intLatticeWidth + intLatticeX0], fltLatticeArray[(intLatticeY0 + 1) * intLatticeWidth + intLatticeX0 + 1], fltBlendX)
					var fltLatticeValue := lerpf(fltTop, fltBlendBottom, fltBlendY)
					intLevel = clampi(int(fltLatticeValue * fltLatticeValue * 4.2), 0, 3)
				Style.COFFER:
					var bolOnU := (intColumn + intOffsetU) % intPeriodU == 0
					var bolOnV := (intRow + intOffsetV) % intPeriodV == 0
					intLevel = 2 if (bolOnU and bolOnV) else (1 if (bolOnU or bolOnV) else 0)
			intLevelArray[intRow * intColumnCount + intColumn] = intLevel
	# Openings.
	for objOpening in objOpeningArray:
		var fltOpeningU: float = objOpening[0]
		var fltOpeningV: float = objOpening[1]
		var fltOpeningRadius: float = objOpening[2]
		for intRow in intRowCount:
			var fltTileV0 := -fltHalfV + float(intRow) * fltTileV
			var fltTileV1 := fltTileV0 + fltTileV
			for intColumn in intColumnCount:
				var fltTileU0 := -fltHalfU + float(intColumn) * fltTileU
				var fltTileU1 := fltTileU0 + fltTileU
				if fltTileU1 > fltOpeningU - fltOpeningRadius + 0.01 and fltTileU0 < fltOpeningU + fltOpeningRadius - 0.01 and fltTileV1 > fltOpeningV - fltOpeningRadius + 0.01 and fltTileV0 < fltOpeningV + fltOpeningRadius - 0.01:
					intLevelArray[intRow * intColumnCount + intColumn] = -1
				elif fltTileU1 > fltOpeningU - fltOpeningRadius - fltTile * 1.3 and fltTileU0 < fltOpeningU + fltOpeningRadius + fltTile * 1.3 \
						and fltTileV1 > fltOpeningV - fltOpeningRadius - fltTile * 1.3 and fltTileV0 < fltOpeningV + fltOpeningRadius + fltTile * 1.3:
					if intLevelArray[intRow * intColumnCount + intColumn] > 0:
						intLevelArray[intRow * intColumnCount + intColumn] = 0
	# Glow slots: tall thin strips of light.
	var intGlowArray := PackedByteArray()
	intGlowArray.resize(intColumnCount * intRowCount)
	var vc3GlowArray: Array[Vector3] = []
	var intGlowCount: int = dicOptions.get("glow", 0)
	var colGlow: Color = dicOptions.get("glow_color", Color.WHITE)
	for intGlowIndex in intGlowCount:
		if intColumnCount < 4 or intRowCount < 4:
			break
		var intColumn := objRng.randi_range(1, intColumnCount - 2)
		var intRunLength := maxi(2, int(float(intRowCount) * objRng.randf_range(0.25, 0.7)))
		var intFirstRow := objRng.randi_range(0, intRowCount - intRunLength)
		var bolBlocked := false
		for intRow in range(intFirstRow, intFirstRow + intRunLength):
			if intLevelArray[intRow * intColumnCount + intColumn] < 0:
				bolBlocked = true
		if bolBlocked:
			continue
		for intRow in range(intFirstRow, intFirstRow + intRunLength):
			intLevelArray[intRow * intColumnCount + intColumn] = 0
			intGlowArray[intRow * intColumnCount + intColumn] = 1
			for intSide in [-1, 1]:
				if intLevelArray[intRow * intColumnCount + intColumn + intSide] >= 0:
					intLevelArray[intRow * intColumnCount + intColumn + intSide] = maxi(intLevelArray[intRow * intColumnCount + intColumn + intSide], 1)
		var vc3GlowCenter := vc3Origin + vc3AxisU * (-fltHalfU + (float(intColumn) + 0.5) * fltTileU) + vc3AxisV * (-fltHalfV + (float(intFirstRow) + float(intRunLength) * 0.5) * fltTileV)
		vc3GlowArray.append(vc3GlowCenter)
	# Panels.
	var trnBasis := Basis(vc3AxisU, vc3AxisV, vc3Normal)
	for intRow in intRowCount:
		var fltCenterV := -fltHalfV + (float(intRow) + 0.5) * fltTileV
		for intColumn in intColumnCount:
			var intLevel := intLevelArray[intRow * intColumnCount + intColumn]
			if intLevel < 0:
				continue
			var fltCenterU := -fltHalfU + (float(intColumn) + 0.5) * fltTileU
			var fltDepth := fltThickness + float(intLevel) * fltRelief
			var vc3Center := vc3Origin + vc3AxisU * fltCenterU + vc3AxisV * fltCenterV + vc3Normal * ((float(intLevel) * fltRelief - fltThickness) * 0.5)
			var fltShade := (1.0 + 0.1 * float(intLevel)) * objRng.randf_range(0.86, 1.08)
			objPieces.add_box(MegaPieces.Cat.WALL, vc3Center, trnBasis, Vector3(fltTileU, fltTileV, fltDepth),
					Color(colBase.r * fltShade, colBase.g * fltShade, colBase.b * fltShade), false, objRng.randi() & 0xffff)
			if intGlowArray[intRow * intColumnCount + intColumn] == 1:
				objPieces.add_box(MegaPieces.Cat.GLOW, vc3Origin + vc3AxisU * fltCenterU + vc3AxisV * fltCenterV + vc3Normal * (fltTile * 0.04), trnBasis,
						Vector3(fltTileU * 0.5, fltTileV * 1.001, fltTile * 0.08), colGlow)
	# Colliders: merge equal neighbours into big boxes.
	var bolFollowRelief: bool = dicOptions.get("collide_relief", true)
	var intMergedArray := PackedByteArray()
	intMergedArray.resize(intColumnCount * intRowCount)
	for intRow in intRowCount:
		for intColumn in intColumnCount:
			var intTileIndex := intRow * intColumnCount + intColumn
			if intMergedArray[intTileIndex] == 1 or intLevelArray[intTileIndex] < 0:
				continue
			var intLevel := intLevelArray[intTileIndex] if bolFollowRelief else 0
			var intMergeWidth := 1
			while intColumn + intMergeWidth < intColumnCount and intMergedArray[intTileIndex + intMergeWidth] == 0 and intLevelArray[intTileIndex + intMergeWidth] >= 0 \
					and (intLevelArray[intTileIndex + intMergeWidth] if bolFollowRelief else 0) == intLevel:
				intMergeWidth += 1
			var intMergeHeight := 1
			var bolGrowing := true
			while bolGrowing and intRow + intMergeHeight < intRowCount:
				for intAcross in intMergeWidth:
					var intNextTile := (intRow + intMergeHeight) * intColumnCount + intColumn + intAcross
					if intMergedArray[intNextTile] == 1 or intLevelArray[intNextTile] < 0 or (intLevelArray[intNextTile] if bolFollowRelief else 0) != intLevel:
						bolGrowing = false
						break
				if bolGrowing:
					intMergeHeight += 1
			for intOffsetRow in intMergeHeight:
				for intOffsetColumn in intMergeWidth:
					intMergedArray[(intRow + intOffsetRow) * intColumnCount + intColumn + intOffsetColumn] = 1
			var fltCenterU := -fltHalfU + (float(intColumn) + float(intMergeWidth) * 0.5) * fltTileU
			var fltCenterV := -fltHalfV + (float(intRow) + float(intMergeHeight) * 0.5) * fltTileV
			var fltDepth := fltThickness + float(intLevel) * fltRelief
			objPieces.add_collider(vc3Origin + vc3AxisU * fltCenterU + vc3AxisV * fltCenterV + vc3Normal * ((float(intLevel) * fltRelief - fltThickness) * 0.5), trnBasis,
					Vector3(float(intMergeWidth) * fltTileU, float(intMergeHeight) * fltTileV, fltDepth), MegaPieces.Cat.WALL)
	# Door frames round each opening.
	if dicOptions.get("frames", true):
		var colFrame := Color(colBase.r * 1.35, colBase.g * 1.35, colBase.b * 1.35)
		for objOpening in objOpeningArray:
			var fltOpeningU: float = objOpening[0]
			var fltOpeningV: float = objOpening[1]
			# A little outside the opening so it never shares a plane with the tube wall.
			var fltInnerRadius: float = objOpening[2] * 1.015 + fltTile * 0.01
			var fltOuterRadius := fltInnerRadius + fltTile * 1.25
			var fltFrameDepth := fltTile * 0.8
			var fltDepth := fltThickness + fltFrameDepth
			var vc3FrameOffset := vc3Normal * ((fltFrameDepth - fltThickness) * 0.5)
			var fltBandWidth := fltOuterRadius - fltInnerRadius
			var fltBandMiddle := (fltInnerRadius + fltOuterRadius) * 0.5
			var vc3FrameCenter := vc3Origin + vc3AxisU * fltOpeningU + vc3AxisV * fltOpeningV + vc3FrameOffset
			objPieces.add_box(MegaPieces.Cat.BLOCK, vc3FrameCenter + vc3AxisV * fltBandMiddle, trnBasis, Vector3(fltOuterRadius * 2.0, fltBandWidth, fltDepth), colFrame, true)
			objPieces.add_box(MegaPieces.Cat.BLOCK, vc3FrameCenter - vc3AxisV * fltBandMiddle, trnBasis, Vector3(fltOuterRadius * 2.0, fltBandWidth, fltDepth), colFrame, true)
			objPieces.add_box(MegaPieces.Cat.BLOCK, vc3FrameCenter + vc3AxisU * fltBandMiddle, trnBasis, Vector3(fltBandWidth, fltInnerRadius * 2.0, fltDepth), colFrame, true)
			objPieces.add_box(MegaPieces.Cat.BLOCK, vc3FrameCenter - vc3AxisU * fltBandMiddle, trnBasis, Vector3(fltBandWidth, fltInnerRadius * 2.0, fltDepth), colFrame, true)
	return {"glows": vc3GlowArray, "nu": intColumnCount, "nv": intRowCount, "tu": fltTileU, "tv": fltTileV, "levels": intLevelArray}


## Frame of one of the six walls of a box room. Wall index: 0 +X, 1 -X, 2 +Y
## (ceiling), 3 -Y (floor), 4 +Z, 5 -Z. The normal points into the room.
static func wall_frame(intWall: int, vc3Half: Vector3) -> Dictionary:
	var intAxis := intWall >> 1
	var fltSign := 1.0 if (intWall & 1) == 0 else -1.0
	var vc3Normal := Vector3.ZERO
	vc3Normal[intAxis] = -fltSign
	var vc3AxisU := Vector3.RIGHT
	if intAxis != 1:
		vc3AxisU = Vector3.UP.cross(vc3Normal)
	var vc3AxisV := vc3Normal.cross(vc3AxisU)
	var fltHalfU := absf(vc3AxisU.x) * vc3Half.x + absf(vc3AxisU.y) * vc3Half.y + absf(vc3AxisU.z) * vc3Half.z
	var fltHalfV := absf(vc3AxisV.x) * vc3Half.x + absf(vc3AxisV.y) * vc3Half.y + absf(vc3AxisV.z) * vc3Half.z
	return {"origin": -vc3Normal * vc3Half[intAxis], "u": vc3AxisU, "v": vc3AxisV, "n": vc3Normal, "hu": fltHalfU, "hv": fltHalfV, "axis": intAxis}
