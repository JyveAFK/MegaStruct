@tool
class_name MegaKeyPickup
extends Area3D
## Placeholder key item: a glowing shard the player flies into.

signal collected(intGateId: int, intIndex: int)

var intGateId: int = -1
var intIndex: int = 0
var objObjectives: MegaObjectives
var _nodSpin: Node3D


func setup(intNewGateId: int, intNewIndex: int, fltRadius: float, objNewObjectives: MegaObjectives, colGlow: Color) -> void:
	intGateId = intNewGateId
	intIndex = intNewIndex
	objObjectives = objNewObjectives
	add_to_group(&"mega_key_pickup")
	collision_layer = 0
	collision_mask = 0xFFFFFFFF
	monitoring = true
	var resShape := SphereShape3D.new()
	resShape.radius = fltRadius * 1.5
	var nodCollision := CollisionShape3D.new()
	nodCollision.shape = resShape
	add_child(nodCollision)
	var resMesh := PrismMesh.new()
	resMesh.size = Vector3(fltRadius, fltRadius * 1.8, fltRadius)
	var resMaterial := StandardMaterial3D.new()
	resMaterial.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	resMaterial.albedo_color = Color(colGlow.r * 3.0, colGlow.g * 3.0, colGlow.b * 3.0)
	_nodSpin = Node3D.new()
	add_child(_nodSpin)
	for fltFlip in [0.0, PI]:
		var nodMesh := MeshInstance3D.new()
		nodMesh.mesh = resMesh
		nodMesh.material_override = resMaterial
		nodMesh.rotation = Vector3(fltFlip, 0.0, 0.0)
		nodMesh.position = Vector3(0.0, fltRadius * 0.9 * (1.0 if fltFlip == 0.0 else -1.0), 0.0)
		_nodSpin.add_child(nodMesh)
	var nodLight := OmniLight3D.new()
	nodLight.light_color = colGlow
	nodLight.omni_range = fltRadius * 8.0
	nodLight.light_energy = 3.0
	add_child(nodLight)
	body_entered.connect(_on_enter)
	area_entered.connect(_on_enter)


func _process(fltDelta: float) -> void:
	if _nodSpin != null:
		_nodSpin.rotate_y(fltDelta * 0.8)


func _on_enter(nodNode: Node) -> void:
	if objObjectives == null or not objObjectives.is_player(nodNode):
		return
	collect()


func collect() -> void:
	if is_queued_for_deletion():
		return
	collected.emit(intGateId, intIndex)
	if objObjectives != null:
		objObjectives.collect_key(intGateId, intIndex)
	queue_free()
