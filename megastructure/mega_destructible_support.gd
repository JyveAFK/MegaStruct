@tool
class_name MegaDestructibleSupport
extends StaticBody3D
## Placeholder support column that opens a gate when it is destroyed.
## Weapons can call take_damage(amount) (apply_damage and damage are aliases).

signal destroyed(intGateId: int)

var intGateId: int = -1
var fltMaxHp: float = 2000.0
var fltHp: float = 2000.0
var objObjectives: MegaObjectives
var vc3Size: Vector3 = Vector3(100, 2000, 100)
var _nodMesh: MeshInstance3D
var _nodCollision: CollisionShape3D
var _resMaterial: Material


func setup(intNewGateId: int, vc3NewSize: Vector3, fltNewHp: float, objNewObjectives: MegaObjectives, resMaterial: Material,
		intLayer: int, intMask: int) -> void:
	intGateId = intNewGateId
	vc3Size = vc3NewSize
	fltMaxHp = fltNewHp
	fltHp = fltNewHp
	objObjectives = objNewObjectives
	_resMaterial = resMaterial
	collision_layer = intLayer
	collision_mask = intMask
	add_to_group(&"mega_destructible")
	var resMesh := BoxMesh.new()
	resMesh.size = vc3Size
	_nodMesh = MeshInstance3D.new()
	_nodMesh.mesh = resMesh
	_nodMesh.material_override = resMaterial
	add_child(_nodMesh)
	var resShape := BoxShape3D.new()
	resShape.size = vc3Size
	_nodCollision = CollisionShape3D.new()
	_nodCollision.shape = resShape
	add_child(_nodCollision)
	# Glowing bands so the player can tell it from ordinary columns.
	var resBand := StandardMaterial3D.new()
	resBand.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	resBand.albedo_color = Color(3.0, 1.6, 0.3)
	for fltHeightFactor in [-0.3, -0.1, 0.1, 0.3]:
		var resBandMesh := BoxMesh.new()
		resBandMesh.size = Vector3(vc3Size.x * 1.08, vc3Size.x * 0.25, vc3Size.z * 1.08)
		var nodBand := MeshInstance3D.new()
		nodBand.mesh = resBandMesh
		nodBand.material_override = resBand
		nodBand.position = Vector3(0.0, vc3Size.y * fltHeightFactor, 0.0)
		nodBand.name = "Band"
		_nodMesh.add_child(nodBand)
	if objObjectives != null and objObjectives.is_support_destroyed(intGateId):
		_break(false)


func take_damage(fltAmount: float, _varUnusedA: Variant = null, _varUnusedB: Variant = null) -> void:
	if fltHp <= 0.0:
		return
	fltHp -= fltAmount
	if fltHp <= 0.0:
		_break(true)

func apply_damage(fltAmount: float, _varUnusedA: Variant = null, _varUnusedB: Variant = null) -> void:
	take_damage(fltAmount)

func damage(fltAmount: float, _varUnusedA: Variant = null, _varUnusedB: Variant = null) -> void:
	take_damage(fltAmount)


func _break(bolAnnounce: bool) -> void:
	fltHp = 0.0
	_nodMesh.queue_free()
	_nodCollision.queue_free()
	# Leave a stump at the floor and ceiling.
	for fltSign in [-1.0, 1.0]:
		var vc3StumpSize := Vector3(vc3Size.x, vc3Size.y * 0.16, vc3Size.z)
		var resMesh := BoxMesh.new()
		resMesh.size = vc3StumpSize
		var nodMesh := MeshInstance3D.new()
		nodMesh.mesh = resMesh
		nodMesh.material_override = _resMaterial
		nodMesh.position = Vector3(0.0, fltSign * (vc3Size.y * 0.5 - vc3StumpSize.y * 0.5), 0.0)
		add_child(nodMesh)
		var resShape := BoxShape3D.new()
		resShape.size = vc3StumpSize
		var nodCollision := CollisionShape3D.new()
		nodCollision.shape = resShape
		nodCollision.position = nodMesh.position
		add_child(nodCollision)
	if bolAnnounce:
		destroyed.emit(intGateId)
		if objObjectives != null:
			objObjectives.support_destroyed(intGateId)
