@tool
class_name MegaLinkData
extends RefCounted
## One tube between two caverns (or from outside into the first cavern).

var intId: int = -1
## Cavern ids. a is -1 for the entrance tube, whose a-end is open to the outside.
var intRoomA: int = -1
var intRoomB: int = -1
var vc3PortA: Vector3 = Vector3.ZERO
var vc3PortB: Vector3 = Vector3.ZERO
## Direction leaving each end and pointing into the tube.
var vc3NormalA: Vector3 = Vector3.FORWARD
var vc3NormalB: Vector3 = Vector3.BACK
var fltRadius: float = 200.0
## Centre line from vc3PortA to vc3PortB, in world space.
var vc3PathArray: PackedVector3Array = PackedVector3Array()
var fltLength: float = 0.0
var bolWinding: bool = false
## True when you can see straight through it.
var bolStraight: bool = true
## Empty cells this tube crosses (grid dungeon passages).
var vc3ViaArray: Array = []
var intLinkSeed: int = 0
var intGateId: int = -1
## The gate door sits near end a (true) or end b (false).
var bolGateNearA: bool = true


func other(intRoomId: int) -> int:
	return intRoomB if intRoomId == intRoomA else intRoomA

func is_entrance() -> bool:
	return intRoomA < 0

## Closest distance from a point to the centre line, and the path index.
func distance_to(vc3World: Vector3) -> float:
	var fltBestDistance := INF
	for intIndex in range(vc3PathArray.size() - 1):
		var vc3Point := Geometry3D.get_closest_point_to_segment(vc3World, vc3PathArray[intIndex], vc3PathArray[intIndex + 1])
		fltBestDistance = minf(fltBestDistance, vc3Point.distance_squared_to(vc3World))
	return sqrt(fltBestDistance)

func point_at(fltDistance: float) -> Vector3:
	var fltTravelled := 0.0
	for intIndex in range(vc3PathArray.size() - 1):
		var fltSegmentLength := vc3PathArray[intIndex].distance_to(vc3PathArray[intIndex + 1])
		if fltTravelled + fltSegmentLength >= fltDistance:
			return vc3PathArray[intIndex].lerp(vc3PathArray[intIndex + 1], (fltDistance - fltTravelled) / maxf(fltSegmentLength, 0.0001))
		fltTravelled += fltSegmentLength
	return vc3PathArray[vc3PathArray.size() - 1]
