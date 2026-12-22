@tool
class_name MegaDestructibleSupport
extends StaticBody3D
## Placeholder support column that opens a gate when it is destroyed.
## Weapons can call take_damage(amount) (apply_damage and damage are aliases).

signal destroyed(gate_id: int)

var gate_id: int = -1
var max_hp: float = 2000.0
var hp: float = 2000.0
var objectives: MegaObjectives
var size: Vector3 = Vector3(100, 2000, 100)
var _mesh: MeshInstance3D
var _shape: CollisionShape3D
var _material: Material


func setup(p_gate_id: int, p_size: Vector3, p_hp: float, p_objectives: MegaObjectives, material: Material,
		layer: int, mask: int) -> void:
	gate_id = p_gate_id
	size = p_size
	max_hp = p_hp
	hp = p_hp
	objectives = p_objectives
	_material = material
	collision_layer = layer
	collision_mask = mask
	add_to_group(&"mega_destructible")
	var mesh := BoxMesh.new()
	mesh.size = size
	_mesh = MeshInstance3D.new()
	_mesh.mesh = mesh
	_mesh.material_override = material
	add_child(_mesh)
	var shape := BoxShape3D.new()
	shape.size = size
	_shape = CollisionShape3D.new()
	_shape.shape = shape
	add_child(_shape)
	# Glowing bands so the player can tell it from ordinary columns.
	var band_mat := StandardMaterial3D.new()
	band_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	band_mat.albedo_color = Color(3.0, 1.6, 0.3)
	for f in [-0.3, -0.1, 0.1, 0.3]:
		var band_mesh := BoxMesh.new()
		band_mesh.size = Vector3(size.x * 1.08, size.x * 0.25, size.z * 1.08)
		var band := MeshInstance3D.new()
		band.mesh = band_mesh
		band.material_override = band_mat
		band.position = Vector3(0.0, size.y * f, 0.0)
		band.name = "Band"
		_mesh.add_child(band)
	if objectives != null and objectives.is_support_destroyed(gate_id):
		_break(false)


func take_damage(amount: float, _a: Variant = null, _b: Variant = null) -> void:
	if hp <= 0.0:
		return
	hp -= amount
	if hp <= 0.0:
		_break(true)

func apply_damage(amount: float, _a: Variant = null, _b: Variant = null) -> void:
	take_damage(amount)

func damage(amount: float, _a: Variant = null, _b: Variant = null) -> void:
	take_damage(amount)


func _break(announce: bool) -> void:
	hp = 0.0
	_mesh.queue_free()
	_shape.queue_free()
	# Leave a stump at the floor and ceiling.
	for sgn in [-1.0, 1.0]:
		var stump_size := Vector3(size.x, size.y * 0.16, size.z)
		var mesh := BoxMesh.new()
		mesh.size = stump_size
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = _material
		mi.position = Vector3(0.0, sgn * (size.y * 0.5 - stump_size.y * 0.5), 0.0)
		add_child(mi)
		var shape := BoxShape3D.new()
		shape.size = stump_size
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = mi.position
		add_child(cs)
	if announce:
		destroyed.emit(gate_id)
		if objectives != null:
			objectives.support_destroyed(gate_id)
