@tool
class_name MegaExteriorBuilder
extends RefCounted
## The outer shell: six panelled hull faces with one opening for the entrance
## tube, plus a few lumps and masts so it does not read as a plain box.

static func build(objLayout: MegaLayout) -> MegaPieces:
	var intStartTime := Time.get_ticks_usec()
	var objSettings := objLayout.objSettings
	var objPieces := MegaPieces.new()
	var objHull := objLayout.objHull
	var vc3Center := objHull.get_center()
	var vc3Half := objHull.size * 0.5
	objPieces.trnOrigin = Transform3D(Basis.IDENTITY, vc3Center)
	var objRng := RandomNumberGenerator.new()
	objRng.seed = MegaLayout.mix_seed(objLayout.intLayoutSeed, 424242)
	var fltTile := maxf(objHull.size.x, maxf(objHull.size.y, objHull.size.z)) / float(maxi(objSettings.intExteriorTiles, 2))
	var objEntrance: MegaLinkData = objLayout.objLinkArray[objLayout.intEntranceLink]
	var colPart := Color(objSettings.colWall.r * 0.9, objSettings.colWall.g * 0.9, objSettings.colWall.b * 0.9)
	for intWall in 6:
		# Same frames as a room, but flipped so the normal points outward.
		var intAxis := intWall >> 1
		var fltSign := 1.0 if (intWall & 1) == 0 else -1.0
		var vc3Normal := Vector3.ZERO
		vc3Normal[intAxis] = fltSign
		var vc3AxisU := Vector3.RIGHT
		if intAxis != 1:
			vc3AxisU = Vector3.UP.cross(vc3Normal)
		var vc3AxisV := vc3Normal.cross(vc3AxisU)
		var fltHalfU := absf(vc3AxisU.x) * vc3Half.x + absf(vc3AxisU.y) * vc3Half.y + absf(vc3AxisU.z) * vc3Half.z
		var fltHalfV := absf(vc3AxisV.x) * vc3Half.x + absf(vc3AxisV.y) * vc3Half.y + absf(vc3AxisV.z) * vc3Half.z
		var vc3Origin := vc3Normal * vc3Half[intAxis]
		var objOpeningArray: Array = []
		if vc3Normal.dot(objLayout.vc3EntranceDirection) > 0.9:
			var vc3Local := objEntrance.vc3PortA - vc3Center
			objOpeningArray.append([vc3Local.dot(vc3AxisU), vc3Local.dot(vc3AxisV), objEntrance.fltRadius])
		var intStyleArray := [MegaWallBuilder.Style.PILASTERS, MegaWallBuilder.Style.BANDS,
				MegaWallBuilder.Style.TERRACE, MegaWallBuilder.Style.COFFER]
		MegaWallBuilder.build_wall(objPieces, objRng, vc3Origin, vc3AxisU, vc3AxisV, vc3Normal, fltHalfU, fltHalfV, objOpeningArray, {
			"tile": fltTile, "thickness": fltTile * 0.3, "relief": fltTile * 0.3, "color": colPart,
			"style": intStyleArray[objRng.randi_range(0, intStyleArray.size() - 1)], "glow": 0,
			"collide_relief": false, "frames": true})
		# Lumps and masts.
		for intIndex in objRng.randi_range(4, 9):
			var fltCenterU := objRng.randf_range(-0.85, 0.85) * fltHalfU
			var fltCenterV := objRng.randf_range(-0.85, 0.85) * fltHalfV
			var bolSkip := false
			for objOpening in objOpeningArray:
				if absf(fltCenterU - objOpening[0]) < objOpening[2] + fltTile * 3.0 and absf(fltCenterV - objOpening[1]) < objOpening[2] + fltTile * 3.0:
					bolSkip = true
			if bolSkip:
				continue
			var vc3Size := Vector3(fltTile * objRng.randf_range(1.0, 4.0), fltTile * objRng.randf_range(1.0, 4.0),
					fltTile * objRng.randf_range(0.6, 2.2))
			objPieces.add_box(MegaPieces.Cat.BLOCK, vc3Origin + vc3AxisU * fltCenterU + vc3AxisV * fltCenterV + vc3Normal * (vc3Size.z * 0.5), Basis(vc3AxisU, vc3AxisV, vc3Normal),
					vc3Size, colPart, true)
			if objRng.randf() < 0.5:
				var fltLength := fltTile * objRng.randf_range(2.0, 6.0)
				var fltRadius := fltLength * 0.05
				var vc3MastBase := vc3Origin + vc3AxisU * fltCenterU + vc3AxisV * fltCenterV + vc3Normal * vc3Size.z
				objPieces.add_box(MegaPieces.Cat.SPIKE, vc3MastBase + vc3Normal * (fltLength * 0.5), MegaPieces.basis_along(vc3Normal),
						Vector3(fltRadius * 2.0, fltLength, fltRadius * 2.0), colPart)
	objPieces.apply_jitter(objSettings.fltJitterPosition * objSettings.fltMasterScale, objSettings.fltJitterScale, objLayout.intLayoutSeed ^ 0x51a7)
	objPieces.compute_aabb()
	objPieces.fltBuildMs = float(Time.get_ticks_usec() - intStartTime) / 1000.0
	return objPieces
