@tool
class_name MegaLinkData
extends RefCounted
## One tube between two caverns (or from outside into the first cavern).

var id: int = -1
## Cavern ids. a is -1 for the entrance tube, whose a-end is open to the outside.
var a: int = -1
var b: int = -1
var port_a: Vector3 = Vector3.ZERO
var port_b: Vector3 = Vector3.ZERO
## Direction leaving each end and pointing into the tube.
var normal_a: Vector3 = Vector3.FORWARD
var normal_b: Vector3 = Vector3.BACK
var radius: float = 200.0
## Centre line from port_a to port_b, in world space.
var path: PackedVector3Array = PackedVector3Array()
var length: float = 0.0
var winding: bool = false
## True when you can see straight through it.
var straight: bool = true
## Empty cells this tube crosses (grid dungeon passages).
var via: Array = []
var link_seed: int = 0
var gate_id: int = -1
## The gate door sits near end a (true) or end b (false).
var gate_near_a: bool = true


func other(room_id: int) -> int:
	return b if room_id == a else a

func is_entrance() -> bool:
	return a < 0

## Closest distance from a point to the centre line, and the path index.
func distance_to(world: Vector3) -> float:
	var best := INF
	for i in range(path.size() - 1):
		var p := Geometry3D.get_closest_point_to_segment(world, path[i], path[i + 1])
		best = minf(best, p.distance_squared_to(world))
	return sqrt(best)

func point_at(dist: float) -> Vector3:
	var acc := 0.0
	for i in range(path.size() - 1):
		var seg := path[i].distance_to(path[i + 1])
		if acc + seg >= dist:
			return path[i].lerp(path[i + 1], (dist - acc) / maxf(seg, 0.0001))
		acc += seg
	return path[path.size() - 1]
