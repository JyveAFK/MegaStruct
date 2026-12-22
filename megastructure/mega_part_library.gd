@tool
class_name MegaPartLibrary
extends RefCounted
## Runtime lookup built once from a MegaPartSet: for every part category, the
## list of variants (placeholder or pulled out of your scenes) ready to batch.

## variants[cat] = Array of { meshes: [[Mesh, Transform3D, Material]], inv_size: Vector3,
##                            shapes: [[Shape3D, Transform3D]], scene: PackedScene, mode: int }
var dicVariantArray: Array = []
var objParts: MegaPartSet
var resWallMaterial: Material
var resGlowMaterial: Material
var resCableMaterial: Material
var resCapMaterial: Material
var _resBox: BoxMesh
var _dicScaledShapes: Dictionary = {}


func _init(objNewParts: MegaPartSet, colFog: Color) -> void:
	objParts = objNewParts
	_resBox = BoxMesh.new()
	_resBox.size = Vector3.ONE
	resWallMaterial = _make_wall_material()
	if objParts != null and objParts.resPlaceholderMaterial != null:
		resWallMaterial = objParts.resPlaceholderMaterial
	var resGlow := StandardMaterial3D.new()
	resGlow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	resGlow.vertex_color_use_as_albedo = true
	resGlowMaterial = resGlow
	var resCable := StandardMaterial3D.new()
	resCable.vertex_color_use_as_albedo = true
	resCable.roughness = 0.6
	resCableMaterial = resCable
	var resCap := StandardMaterial3D.new()
	resCap.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	resCap.albedo_color = colFog
	resCapMaterial = resCap
	var resSpike := CylinderMesh.new()
	resSpike.top_radius = 0.0
	resSpike.bottom_radius = 0.5
	resSpike.height = 1.0
	resSpike.radial_segments = 5
	resSpike.rings = 1
	for intCategory in MegaPieces.CAT_COUNT:
		var dicEntryArray: Array = []
		var resSceneArray: Array[PackedScene] = []
		if objParts != null:
			resSceneArray = objParts.scenes_for(intCategory)
		for resScene in resSceneArray:
			if resScene == null:
				continue
			var dicVariant := _from_scene(resScene, objParts.size_for(intCategory), objParts.mode_for(intCategory))
			if not dicVariant.is_empty():
				dicEntryArray.append(dicVariant)
		if dicEntryArray.is_empty():
			var resMesh: Mesh = _resBox
			var resMaterial: Material = resWallMaterial
			match intCategory:
				MegaPieces.Cat.SPIKE:
					resMesh = resSpike
				MegaPieces.Cat.LIGHT, MegaPieces.Cat.GLOW:
					resMaterial = resGlowMaterial
				MegaPieces.Cat.CABLE:
					resMaterial = resCableMaterial
			dicEntryArray.append({"meshes": [[resMesh, Transform3D.IDENTITY, resMaterial]], "inv_size": Vector3.ONE,
					"shapes": [], "scene": null, "mode": MegaPartSet.Mode.BATCHED, "placeholder": true})
		dicVariantArray.append(dicEntryArray)


func _make_wall_material() -> Material:
	var resWall := StandardMaterial3D.new()
	resWall.vertex_color_use_as_albedo = true
	resWall.roughness = 0.92
	resWall.metallic = 0.1
	# Faint world-space grime so huge flat panels are not perfectly uniform.
	var resNoise := FastNoiseLite.new()
	resNoise.noise_type = FastNoiseLite.TYPE_CELLULAR
	resNoise.frequency = 0.02
	resNoise.fractal_octaves = 3
	var resTexture := NoiseTexture2D.new()
	resTexture.width = 256
	resTexture.height = 256
	resTexture.seamless = true
	resTexture.noise = resNoise
	var resRamp := Gradient.new()
	resRamp.set_color(0, Color(0.72, 0.72, 0.72))
	resRamp.set_color(1, Color(1.0, 1.0, 1.0))
	resTexture.color_ramp = resRamp
	resWall.albedo_texture = resTexture
	resWall.uv1_triplanar = true
	resWall.uv1_world_triplanar = true
	resWall.uv1_scale = Vector3.ONE * 0.004
	return resWall


## Pulls meshes and collision shapes out of a scene, relative to its root.
func _from_scene(resScene: PackedScene, vc3AuthoredSize: Vector3, intMode: int) -> Dictionary:
	var vc3InverseSize := Vector3(1.0 / maxf(vc3AuthoredSize.x, 0.001), 1.0 / maxf(vc3AuthoredSize.y, 0.001), 1.0 / maxf(vc3AuthoredSize.z, 0.001))
	var dicVariant := {"meshes": [], "inv_size": vc3InverseSize, "shapes": [], "scene": resScene, "mode": intMode, "placeholder": false}
	var nodRoot := resScene.instantiate()
	if nodRoot == null:
		return {}
	var nodStackArray: Array[Node] = [nodRoot]
	while not nodStackArray.is_empty():
		var nodNode: Node = nodStackArray.pop_back()
		for nodChild in nodNode.get_children():
			nodStackArray.append(nodChild)
		if nodNode is MeshInstance3D and (nodNode as MeshInstance3D).mesh != null:
			var nodMesh := nodNode as MeshInstance3D
			var resMesh := nodMesh.mesh
			var bolNeedsCopy := false
			for intSurface in resMesh.get_surface_count():
				if nodMesh.get_surface_override_material(intSurface) != null:
					bolNeedsCopy = true
			if bolNeedsCopy:
				resMesh = resMesh.duplicate()
				for intSurface in resMesh.get_surface_count():
					var resOverride := nodMesh.get_surface_override_material(intSurface)
					if resOverride != null:
						resMesh.surface_set_material(intSurface, resOverride)
			dicVariant.meshes.append([resMesh, _relative(nodNode, nodRoot), nodMesh.material_override])
		elif nodNode is CollisionShape3D and (nodNode as CollisionShape3D).shape != null:
			dicVariant.shapes.append([(nodNode as CollisionShape3D).shape, _relative(nodNode, nodRoot)])
	nodRoot.free()
	if dicVariant.meshes.is_empty() and intMode != MegaPartSet.Mode.FULL_SCENES:
		push_warning("MegaPartSet: %s has no MeshInstance3D, so it cannot be batched." % resScene.resource_path)
		return {}
	return dicVariant


static func _relative(nodNode: Node, nodRoot: Node) -> Transform3D:
	var trnTransform := Transform3D.IDENTITY
	var nodCurrent := nodNode
	while nodCurrent != null and nodCurrent != nodRoot:
		if nodCurrent is Node3D:
			trnTransform = (nodCurrent as Node3D).transform * trnTransform
		nodCurrent = nodCurrent.get_parent()
	return trnTransform


## A copy of a collision shape stretched by a per-axis scale (cached).
func scaled_shape(resShape: Shape3D, vc3Scale: Vector3) -> Shape3D:
	var strKey := "%d|%.2f|%.2f|%.2f" % [resShape.get_instance_id(), vc3Scale.x, vc3Scale.y, vc3Scale.z]
	if _dicScaledShapes.has(strKey):
		return _dicScaledShapes[strKey]
	var resResult: Shape3D = resShape
	if resShape is BoxShape3D:
		var resBox := BoxShape3D.new()
		resBox.size = (resShape as BoxShape3D).size * vc3Scale
		resResult = resBox
	elif resShape is ConvexPolygonShape3D:
		var resConvex := ConvexPolygonShape3D.new()
		var vc3PointArray := (resShape as ConvexPolygonShape3D).points
		for intIndex in vc3PointArray.size():
			vc3PointArray[intIndex] = vc3PointArray[intIndex] * vc3Scale
		resConvex.points = vc3PointArray
		resResult = resConvex
	elif resShape is ConcavePolygonShape3D:
		var resConcave := ConcavePolygonShape3D.new()
		var vc3FaceVertexArray := (resShape as ConcavePolygonShape3D).get_faces()
		for intIndex in vc3FaceVertexArray.size():
			vc3FaceVertexArray[intIndex] = vc3FaceVertexArray[intIndex] * vc3Scale
		resConcave.set_faces(vc3FaceVertexArray)
		resResult = resConcave
	elif resShape is SphereShape3D:
		var resSphere := SphereShape3D.new()
		resSphere.radius = (resShape as SphereShape3D).radius * maxf(vc3Scale.x, maxf(vc3Scale.y, vc3Scale.z))
		resResult = resSphere
	_dicScaledShapes[strKey] = resResult
	return resResult
