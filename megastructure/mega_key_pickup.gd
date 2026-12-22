@tool
class_name MegaKeyPickup
extends Area3D
## Placeholder key item: a glowing shard the player flies into.

signal collected(gate_id: int, index: int)

var gate_id: int = -1
var index: int = 0
var objectives: MegaObjectives
var _spin: Node3D


func setup(p_gate_id: int, p_index: int, radius: float, p_objectives: MegaObjectives, color: Color) -> void:
	gate_id = p_gate_id
	index = p_index
	objectives = p_objectives
	add_to_group(&"mega_key_pickup")
	collision_layer = 0
	collision_mask = 0xFFFFFFFF
	monitoring = true
	var shape := SphereShape3D.new()
	shape.radius = radius * 1.5
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)
	var mesh := PrismMesh.new()
	mesh.size = Vector3(radius, radius * 1.8, radius)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(color.r * 3.0, color.g * 3.0, color.b * 3.0)
	_spin = Node3D.new()
	add_child(_spin)
	for flip in [0.0, PI]:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.rotation = Vector3(flip, 0.0, 0.0)
		mi.position = Vector3(0.0, radius * 0.9 * (1.0 if flip == 0.0 else -1.0), 0.0)
		_spin.add_child(mi)
	var light := OmniLight3D.new()
	light.light_color = color
	light.omni_range = radius * 8.0
	light.light_energy = 3.0
	add_child(light)
	body_entered.connect(_on_enter)
	area_entered.connect(_on_enter)


func _process(delta: float) -> void:
	if _spin != null:
		_spin.rotate_y(delta * 0.8)


func _on_enter(node: Node) -> void:
	if objectives == null or not objectives.is_player(node):
		return
	collect()


func collect() -> void:
	if is_queued_for_deletion():
		return
	collected.emit(gate_id, index)
	if objectives != null:
		objectives.collect_key(gate_id, index)
	queue_free()
