@tool
class_name MegaGate
extends Node3D
## Placeholder gate: two giant slabs that slide apart. Its local Z axis runs
## along the tube, X is the direction the slabs move.
##
## A custom gate scene only needs set_open(open: bool, instant: bool) on its root.

signal opened

@export var open_time: float = 7.0
var gate_id: int = -1
var radius: float = 200.0
var is_open: bool = false
var _doors: Array[AnimatableBody3D] = []
var _lamp_mat: StandardMaterial3D


func setup(p_gate_id: int, p_radius: float, material: Material, layer: int, mask: int) -> void:
	gate_id = p_gate_id
	radius = p_radius
	var thick := radius * 0.22
	_lamp_mat = StandardMaterial3D.new()
	_lamp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lamp_mat.albedo_color = Color(3.0, 0.25, 0.15)
	for side in [-1.0, 1.0]:
		var door := AnimatableBody3D.new()
		door.name = "DoorL" if side < 0.0 else "DoorR"
		door.sync_to_physics = false
		door.collision_layer = layer
		door.collision_mask = mask
		door.position = Vector3(side * radius * 0.5, 0.0, 0.0)
		var size := Vector3(radius * 1.02, radius * 2.3, thick)
		var mesh := BoxMesh.new()
		mesh.size = size
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = material
		door.add_child(mi)
		var shape := BoxShape3D.new()
		shape.size = size
		var cs := CollisionShape3D.new()
		cs.shape = shape
		door.add_child(cs)
		# Warning stripes of light on both faces.
		for face in [-1.0, 1.0]:
			for row in 3:
				var lamp_mesh := BoxMesh.new()
				lamp_mesh.size = Vector3(radius * 0.7, radius * 0.06, thick * 0.1)
				var lamp := MeshInstance3D.new()
				lamp.mesh = lamp_mesh
				lamp.material_override = _lamp_mat
				lamp.position = Vector3(0.0, (float(row) - 1.0) * radius * 0.6, face * thick * 0.52)
				door.add_child(lamp)
		add_child(door)
		_doors.append(door)


func set_open(open: bool, instant: bool = false) -> void:
	if open == is_open and not instant:
		return
	is_open = open
	if _lamp_mat != null:
		_lamp_mat.albedo_color = Color(0.3, 3.0, 0.5) if open else Color(3.0, 0.25, 0.15)
	var tween: Tween = null
	if not instant and is_inside_tree():
		tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	for i in _doors.size():
		var side := -1.0 if i == 0 else 1.0
		var target := Vector3(side * radius * (1.62 if open else 0.5), 0.0, 0.0)
		if tween != null:
			tween.tween_property(_doors[i], "position", target, open_time)
		else:
			_doors[i].position = target
	if open:
		opened.emit()
