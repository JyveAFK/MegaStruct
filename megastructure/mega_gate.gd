@tool
class_name MegaGate
extends Node3D
## Placeholder gate: two giant slabs that slide apart. Its local Z axis runs
## along the tube, X is the direction the slabs move.
##
## A custom gate scene only needs set_open(open: bool, instant: bool) on its root.

signal opened

@export var fltOpenTime: float = 7.0
var intGateId: int = -1
var fltRadius: float = 200.0
var bolIsOpen: bool = false
var _nodDoorArray: Array[AnimatableBody3D] = []
var _resLamp: StandardMaterial3D


func setup(intNewGateId: int, fltNewRadius: float, resMaterial: Material, intLayer: int, intMask: int) -> void:
	intGateId = intNewGateId
	fltRadius = fltNewRadius
	var fltThickness := fltRadius * 0.22
	_resLamp = StandardMaterial3D.new()
	_resLamp.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_resLamp.albedo_color = Color(3.0, 0.25, 0.15)
	for fltSide in [-1.0, 1.0]:
		var nodDoor := AnimatableBody3D.new()
		nodDoor.name = "DoorL" if fltSide < 0.0 else "DoorR"
		nodDoor.sync_to_physics = false
		nodDoor.collision_layer = intLayer
		nodDoor.collision_mask = intMask
		nodDoor.position = Vector3(fltSide * fltRadius * 0.5, 0.0, 0.0)
		var vc3Size := Vector3(fltRadius * 1.02, fltRadius * 2.3, fltThickness)
		var resMesh := BoxMesh.new()
		resMesh.size = vc3Size
		var nodMesh := MeshInstance3D.new()
		nodMesh.mesh = resMesh
		nodMesh.material_override = resMaterial
		nodDoor.add_child(nodMesh)
		var resShape := BoxShape3D.new()
		resShape.size = vc3Size
		var nodCollision := CollisionShape3D.new()
		nodCollision.shape = resShape
		nodDoor.add_child(nodCollision)
		# Warning stripes of light on both faces.
		for fltFace in [-1.0, 1.0]:
			for intRow in 3:
				var resLampMesh := BoxMesh.new()
				resLampMesh.size = Vector3(fltRadius * 0.7, fltRadius * 0.06, fltThickness * 0.1)
				var nodLamp := MeshInstance3D.new()
				nodLamp.mesh = resLampMesh
				nodLamp.material_override = _resLamp
				nodLamp.position = Vector3(0.0, (float(intRow) - 1.0) * fltRadius * 0.6, fltFace * fltThickness * 0.52)
				nodDoor.add_child(nodLamp)
		add_child(nodDoor)
		_nodDoorArray.append(nodDoor)


func set_open(bolOpen: bool, bolInstant: bool = false) -> void:
	if bolOpen == bolIsOpen and not bolInstant:
		return
	bolIsOpen = bolOpen
	if _resLamp != null:
		_resLamp.albedo_color = Color(0.3, 3.0, 0.5) if bolOpen else Color(3.0, 0.25, 0.15)
	var objTween: Tween = null
	if not bolInstant and is_inside_tree():
		objTween = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	for intIndex in _nodDoorArray.size():
		var fltSide := -1.0 if intIndex == 0 else 1.0
		var vc3Target := Vector3(fltSide * fltRadius * (1.62 if bolOpen else 0.5), 0.0, 0.0)
		if objTween != null:
			objTween.tween_property(_nodDoorArray[intIndex], "position", vc3Target, fltOpenTime)
		else:
			_nodDoorArray[intIndex].position = vc3Target
	if bolOpen:
		opened.emit()
