@tool
class_name MegaRoomData
extends RefCounted
## One cavern in the layout. Pure data, safe to read from worker threads.

enum Kind { CAVERN, START, CORE, POI, DEAD_END }

var intId: int = -1
var intKind: int = Kind.CAVERN
var vc3Center: Vector3 = Vector3.ZERO
## Half size in the cavern's own space (before yaw).
var vc3Half: Vector3 = Vector3.ONE
var fltYaw: float = 0.0
var trnBasis: Basis = Basis.IDENTITY
var intRoomSeed: int = 0
var intTheme: int = 0
## Hops from the entrance.
var intDepth: int = 0
var intLinkArray: PackedInt32Array = PackedInt32Array()
## Openings: { link:int, wall:int, local:Vector3, radius:float }
var dicPortArray: Array = []
## Gate whose objective lives in this cavern (-1 = none) and its type.
var intObjectiveGate: int = -1
var intObjectiveType: int = 0
var intObjectiveCount: int = 0


func set_yaw(fltAngle: float) -> void:
	fltYaw = fltAngle
	trnBasis = Basis(Vector3.UP, fltAngle)

func to_world(vc3Local: Vector3) -> Vector3:
	return vc3Center + trnBasis * vc3Local

func to_local(vc3World: Vector3) -> Vector3:
	return (vc3World - vc3Center) * trnBasis  # basis is orthonormal, so this is the inverse

func xform() -> Transform3D:
	return Transform3D(trnBasis, vc3Center)

func contains(vc3World: Vector3, fltMargin: float = 0.0) -> bool:
	var vc3Local := to_local(vc3World)
	return absf(vc3Local.x) <= vc3Half.x + fltMargin and absf(vc3Local.y) <= vc3Half.y + fltMargin and absf(vc3Local.z) <= vc3Half.z + fltMargin

## World-space box that surely contains the cavern.
func world_aabb() -> AABB:
	var vc3Extent := Vector3(
		absf(trnBasis.x.x) * vc3Half.x + absf(trnBasis.y.x) * vc3Half.y + absf(trnBasis.z.x) * vc3Half.z,
		absf(trnBasis.x.y) * vc3Half.x + absf(trnBasis.y.y) * vc3Half.y + absf(trnBasis.z.y) * vc3Half.z,
		absf(trnBasis.x.z) * vc3Half.x + absf(trnBasis.y.z) * vc3Half.y + absf(trnBasis.z.z) * vc3Half.z)
	return AABB(vc3Center - vc3Extent, vc3Extent * 2.0)

func kind_name() -> String:
	return ["CAVERN", "START", "CORE", "POI", "DEAD_END"][intKind]
