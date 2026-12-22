@tool
class_name MegaChunk
extends Node3D
## One streamed piece of the megastructure (a cavern, a tube, or the outer
## shell). Turns a MegaPieces into MultiMeshes, one StaticBody3D full of box
## shapes, lights and feature nodes, a little each frame so nothing hitches.

var strKind: String = "room"
var intDataId: int = -1
var nodBody: StaticBody3D
## Tube end caps: 0 = a end, 1 = b end.
var dicCaps: Dictionary = {}
## Feature placements already handed to the structure, so it can redo them.
var dicSpawnedArray: Array = []
var intInstanceCount: int = 0
var intColliderCount: int = 0
var fltApplyMs: float = 0.0

var _objPieces: MegaPieces
var _objLibrary: MegaPartLibrary
var _nodStructure: Node
var _intStage: int = 0
var _intCursor: int = 0
var _dicSkipColliderCategories: Dictionary = {}


func begin(objPieces: MegaPieces, objLibrary: MegaPartLibrary, nodStructure: Node, intLayer: int, intMask: int) -> void:
	_objPieces = objPieces
	_objLibrary = objLibrary
	_nodStructure = nodStructure
	transform = objPieces.trnOrigin
	nodBody = StaticBody3D.new()
	nodBody.name = "Body"
	nodBody.collision_layer = intLayer
	nodBody.collision_mask = intMask
	add_child(nodBody)
	for intCategory in MegaPieces.CAT_COUNT:
		for dicVariant in objLibrary.dicVariantArray[intCategory]:
			if dicVariant.mode != MegaPartSet.Mode.BATCHED:
				_dicSkipColliderCategories[intCategory] = true


## Does up to `intBudgetUsec` of work. Returns true when the chunk is complete.
func step(intBudgetUsec: int) -> bool:
	var intStartTime := Time.get_ticks_usec()
	while _intStage < 4:
		match _intStage:
			0:
				if _intCursor >= MegaPieces.CAT_COUNT:
					_intStage = 1
					_intCursor = 0
				else:
					_build_category(_intCursor)
					_intCursor += 1
			1:
				var intCount := _objPieces.trnColliderArray.size()
				var intStop := mini(_intCursor + 120, intCount)
				for intIndex in range(_intCursor, intStop):
					if _dicSkipColliderCategories.has(_objPieces.intColliderCategoryArray[intIndex]):
						continue
					var resShape := BoxShape3D.new()
					resShape.size = _objPieces.vc3ColliderSizeArray[intIndex]
					var intOwnerId := nodBody.create_shape_owner(nodBody)
					nodBody.shape_owner_set_transform(intOwnerId, _objPieces.trnColliderArray[intIndex])
					nodBody.shape_owner_add_shape(intOwnerId, resShape)
					intColliderCount += 1
				_intCursor = intStop
				if _intCursor >= intCount:
					_intStage = 2
					_intCursor = 0
			2:
				for dicLight in _objPieces.dicLightArray:
					var nodLight := OmniLight3D.new()
					nodLight.position = dicLight.pos
					nodLight.light_color = dicLight.color
					nodLight.omni_range = dicLight.range
					nodLight.light_energy = dicLight.energy
					nodLight.omni_attenuation = 0.7
					nodLight.shadow_enabled = false
					add_child(nodLight)
				_intStage = 3
				_intCursor = 0
			3:
				var intSpawnCount := _objPieces.dicSpawnArray.size()
				var intSpawnStop := mini(_intCursor + 8, intSpawnCount)
				for intIndex in range(_intCursor, intSpawnStop):
					dicSpawnedArray.append(_objPieces.dicSpawnArray[intIndex])
					_nodStructure.call("spawn_feature", self, _objPieces.dicSpawnArray[intIndex])
				_intCursor = intSpawnStop
				if _intCursor >= intSpawnCount:
					_intStage = 4
		if Time.get_ticks_usec() - intStartTime > intBudgetUsec:
			break
	fltApplyMs += float(Time.get_ticks_usec() - intStartTime) / 1000.0
	if _intStage >= 4:
		_objPieces = null
		return true
	return false


func _build_category(intCategory: int) -> void:
	var trnSlotArray: Array = _objPieces.trnTransformArray[intCategory]
	var intTotal := trnSlotArray.size()
	if intTotal == 0:
		return
	intInstanceCount += intTotal
	var colInstanceArray: PackedColorArray = _objPieces.colInstanceArray[intCategory]
	var intPickArray: PackedInt32Array = _objPieces.intPickArray[intCategory]
	var dicVariantArray: Array = _objLibrary.dicVariantArray[intCategory]
	var intVariantCount := dicVariantArray.size()
	var intBucketArray: Array = []
	for intVariant in intVariantCount:
		intBucketArray.append(PackedInt32Array())
	if intVariantCount == 1:
		var intAllIndexArray := PackedInt32Array()
		intAllIndexArray.resize(intTotal)
		for intIndex in intTotal:
			intAllIndexArray[intIndex] = intIndex
		intBucketArray[0] = intAllIndexArray
	else:
		for intIndex in intTotal:
			intBucketArray[intPickArray[intIndex] % intVariantCount].append(intIndex)
	for intVariantIndex in intVariantCount:
		var intIndexArray: PackedInt32Array = intBucketArray[intVariantIndex]
		if intIndexArray.is_empty():
			continue
		var dicVariant: Dictionary = dicVariantArray[intVariantIndex]
		var vc3InverseSize: Vector3 = dicVariant.inv_size
		var trnFit := Transform3D(Basis.from_scale(vc3InverseSize), Vector3.ZERO)
		if dicVariant.mode == MegaPartSet.Mode.FULL_SCENES:
			var resScene: PackedScene = dicVariant.scene
			for intIndex in intIndexArray:
				var nodNode := resScene.instantiate()
				if nodNode is Node3D:
					(nodNode as Node3D).transform = (trnSlotArray[intIndex] as Transform3D) * trnFit
				add_child(nodNode)
			continue
		for objPart in dicVariant.meshes:
			var resMultiMesh := MultiMesh.new()
			resMultiMesh.transform_format = MultiMesh.TRANSFORM_3D
			resMultiMesh.use_colors = true
			resMultiMesh.mesh = objPart[0]
			resMultiMesh.instance_count = intIndexArray.size()
			var trnLocal: Transform3D = trnFit * (objPart[1] as Transform3D)
			var intInstance := 0
			for intIndex in intIndexArray:
				resMultiMesh.set_instance_transform(intInstance, (trnSlotArray[intIndex] as Transform3D) * trnLocal)
				resMultiMesh.set_instance_color(intInstance, colInstanceArray[intIndex])
				intInstance += 1
			var nodMultiMesh := MultiMeshInstance3D.new()
			nodMultiMesh.name = "%s_%d" % [MegaPieces.CAT_NAMES[intCategory], intVariantIndex]
			nodMultiMesh.multimesh = resMultiMesh
			if objPart[2] != null:
				nodMultiMesh.material_override = objPart[2]
			if intCategory == MegaPieces.Cat.LIGHT or intCategory == MegaPieces.Cat.GLOW or intCategory == MegaPieces.Cat.CABLE:
				nodMultiMesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(nodMultiMesh)
		if dicVariant.mode == MegaPartSet.Mode.BATCHED_SCENE_COLLISION:
			for intIndex in intIndexArray:
				var trnTransform: Transform3D = trnSlotArray[intIndex]
				var vc3SlotSize := Vector3(trnTransform.basis.x.length(), trnTransform.basis.y.length(), trnTransform.basis.z.length())
				var vc3Scale := vc3SlotSize * vc3InverseSize
				var trnUnscaled := Transform3D(trnTransform.basis.orthonormalized(), trnTransform.origin)
				for objShapeEntry in dicVariant.shapes:
					var trnShapeLocal: Transform3D = objShapeEntry[1]
					trnShapeLocal.origin = trnShapeLocal.origin * vc3Scale
					var intOwnerId := nodBody.create_shape_owner(nodBody)
					nodBody.shape_owner_set_transform(intOwnerId, trnUnscaled * trnShapeLocal)
					nodBody.shape_owner_add_shape(intOwnerId, _objLibrary.scaled_shape(objShapeEntry[0], vc3Scale))
					intColliderCount += 1


func set_cap_visible(intEnd: int, bolShow: bool) -> void:
	if dicCaps.has(intEnd) and is_instance_valid(dicCaps[intEnd]):
		(dicCaps[intEnd] as Node3D).visible = bolShow
