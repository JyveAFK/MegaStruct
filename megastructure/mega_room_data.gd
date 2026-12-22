@tool
class_name MegaRoomData
extends RefCounted
## One cavern in the layout. Pure data, safe to read from worker threads.

enum Kind { CAVERN, START, CORE, POI, DEAD_END }

var id: int = -1
var kind: int = Kind.CAVERN
var center: Vector3 = Vector3.ZERO
## Half size in the cavern's own space (before yaw).
var half: Vector3 = Vector3.ONE
var yaw: float = 0.0
var basis: Basis = Basis.IDENTITY
var room_seed: int = 0
var theme: int = 0
## Hops from the entrance.
var depth: int = 0
var links: PackedInt32Array = PackedInt32Array()
## Openings: { link:int, wall:int, local:Vector3, radius:float }
var ports: Array = []
## Gate whose objective lives in this cavern (-1 = none) and its type.
var objective_gate: int = -1
var objective_type: int = 0
var objective_count: int = 0


func set_yaw(angle: float) -> void:
	yaw = angle
	basis = Basis(Vector3.UP, angle)

func to_world(local: Vector3) -> Vector3:
	return center + basis * local

func to_local(world: Vector3) -> Vector3:
	return (world - center) * basis  # basis is orthonormal, so this is the inverse

func xform() -> Transform3D:
	return Transform3D(basis, center)

func contains(world: Vector3, margin: float = 0.0) -> bool:
	var l := to_local(world)
	return absf(l.x) <= half.x + margin and absf(l.y) <= half.y + margin and absf(l.z) <= half.z + margin

## World-space box that surely contains the cavern.
func world_aabb() -> AABB:
	var ext := Vector3(
		absf(basis.x.x) * half.x + absf(basis.y.x) * half.y + absf(basis.z.x) * half.z,
		absf(basis.x.y) * half.x + absf(basis.y.y) * half.y + absf(basis.z.y) * half.z,
		absf(basis.x.z) * half.x + absf(basis.y.z) * half.y + absf(basis.z.z) * half.z)
	return AABB(center - ext, ext * 2.0)

func kind_name() -> String:
	return ["CAVERN", "START", "CORE", "POI", "DEAD_END"][kind]
