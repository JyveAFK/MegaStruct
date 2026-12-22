@tool
class_name MegaPieces
extends RefCounted
## A bag of geometry for one chunk (a cavern, a tube or the outer shell),
## worked out on a worker thread and turned into nodes by MegaChunk.
##
## Every instance is a box-shaped "slot": a Transform3D whose basis carries the
## slot size. Slot axes: X = width, Y = height / length, Z = depth, with +Z
## facing into the open space for anything mounted on a surface.

enum Cat { WALL, BLOCK, STRUT, SPIKE, PLATFORM, TUBE, LIGHT, GLOW, CABLE }
const CAT_COUNT := 9
const CAT_NAMES: Array[String] = ["wall", "block", "strut", "spike", "platform", "tube", "light", "glow", "cable"]

## Chunk origin in world space. All transforms below are relative to it.
var trnOrigin: Transform3D = Transform3D.IDENTITY
var trnTransformArray: Array = []
var colInstanceArray: Array = []
var intPickArray: Array = []
## Box colliders: orthonormal transform + full size.
var trnColliderArray: Array[Transform3D] = []
var vc3ColliderSizeArray: PackedVector3Array = PackedVector3Array()
## Which category each collider belongs to (used when a category brings its own shapes).
var intColliderCategoryArray: PackedInt32Array = PackedInt32Array()
## { pos, color, range, energy }
var dicLightArray: Array = []
## Things that become real nodes: { type: String, xf: Transform3D, ... }
var dicSpawnArray: Array = []
## Local bounds of everything, for culling.
var objBounds: AABB = AABB()
var fltBuildMs: float = 0.0


func _init() -> void:
	for intIndex in CAT_COUNT:
		trnTransformArray.append([])
		colInstanceArray.append(PackedColorArray())
		intPickArray.append(PackedInt32Array())


func count() -> int:
	var intCount := 0
	for trnSlotArray in trnTransformArray:
		intCount += trnSlotArray.size()
	return intCount


func add(intCategory: int, trnTransform: Transform3D, colPart: Color, intPick: int = 0) -> void:
	trnTransformArray[intCategory].append(trnTransform)
	colInstanceArray[intCategory].append(colPart)
	intPickArray[intCategory].append(intPick)


## Adds a box slot. `trnBasis` must be orthonormal; `vc3Size` is the full size.
func add_box(intCategory: int, vc3Center: Vector3, trnBasis: Basis, vc3Size: Vector3, colPart: Color,
		bolCollide: bool = false, intPick: int = 0) -> void:
	var trnSlot := Basis(trnBasis.x * vc3Size.x, trnBasis.y * vc3Size.y, trnBasis.z * vc3Size.z)
	trnTransformArray[intCategory].append(Transform3D(trnSlot, vc3Center))
	colInstanceArray[intCategory].append(colPart)
	intPickArray[intCategory].append(intPick)
	if bolCollide:
		add_collider(vc3Center, trnBasis, vc3Size, intCategory)


func add_collider(vc3Center: Vector3, trnBasis: Basis, vc3Size: Vector3, intCategory: int = -1) -> void:
	trnColliderArray.append(Transform3D(trnBasis, vc3Center))
	vc3ColliderSizeArray.append(vc3Size)
	intColliderCategoryArray.append(intCategory)


## A long member from a to b with a square section. Slot Y runs along it.
func add_member(intCategory: int, vc3From: Vector3, vc3To: Vector3, fltThickness: float, colPart: Color,
		bolCollide: bool = false, intPick: int = 0, fltWidth: float = -1.0) -> void:
	var vc3Offset := vc3To - vc3From
	var fltLength := vc3Offset.length()
	if fltLength < 0.01:
		return
	var trnBasis := basis_along(vc3Offset / fltLength)
	var fltSlotWidth := fltThickness if fltWidth < 0.0 else fltWidth
	add_box(intCategory, (vc3From + vc3To) * 0.5, trnBasis, Vector3(fltSlotWidth, fltLength, fltThickness), colPart, bolCollide, intPick)


## Orthonormal basis whose Y axis is `vc3Direction`, keeping X as level as possible.
static func basis_along(vc3Direction: Vector3) -> Basis:
	var vc3AxisX := Vector3.UP.cross(vc3Direction)
	if vc3AxisX.length_squared() < 0.0001:
		vc3AxisX = Vector3.RIGHT
	vc3AxisX = vc3AxisX.normalized()
	var vc3AxisZ := vc3AxisX.cross(vc3Direction).normalized()
	return Basis(vc3AxisX, vc3Direction, vc3AxisZ)


## A sagging cable from a to b made of short straight pieces.
func add_cable(vc3From: Vector3, vc3To: Vector3, fltSag: float, fltThickness: float, colPart: Color, intPieceCount: int = 8) -> void:
	var vc3Previous := vc3From
	for intIndex in range(1, intPieceCount + 1):
		var fltBlend := float(intIndex) / float(intPieceCount)
		var vc3Point := vc3From.lerp(vc3To, fltBlend) + Vector3.DOWN * fltSag * 4.0 * fltBlend * (1.0 - fltBlend)
		add_member(Cat.CABLE, vc3Previous, vc3Point, fltThickness, colPart)
		vc3Previous = vc3Point


## A box truss from a to b. One envelope collider.
func add_truss(vc3From: Vector3, vc3To: Vector3, fltHeight: float, fltWidth: float, fltThickness: float, colPart: Color,
		bolCollide: bool = true) -> void:
	var vc3Span := vc3To - vc3From
	var fltLength := vc3Span.length()
	if fltLength < 1.0:
		return
	var vc3Direction := vc3Span / fltLength
	var vc3Side := vc3Direction.cross(Vector3.UP)
	if vc3Side.length_squared() < 0.0001:
		vc3Side = Vector3.RIGHT
	vc3Side = vc3Side.normalized()
	var vc3Up := vc3Side.cross(vc3Direction).normalized()
	var fltHalfHeight := fltHeight * 0.5
	var fltHalfWidth := fltWidth * 0.5
	for fltSideY in [-1.0, 1.0]:
		for fltSideX in [-1.0, 1.0]:
			var vc3Offset: Vector3 = vc3Up * (fltHalfHeight * fltSideY) + vc3Side * (fltHalfWidth * fltSideX)
			add_member(Cat.STRUT, vc3From + vc3Offset, vc3To + vc3Offset, fltThickness, colPart)
	var intBayCount := maxi(2, int(round(fltLength / maxf(fltHeight, 1.0))))
	var fltThinThickness := fltThickness * 0.6
	for intIndex in intBayCount:
		var vc3Point0 := vc3From + vc3Direction * (fltLength * float(intIndex) / float(intBayCount))
		var vc3Point1 := vc3From + vc3Direction * (fltLength * float(intIndex + 1) / float(intBayCount))
		var fltFlip := 1.0 if (intIndex % 2) == 0 else -1.0
		for fltSideX in [-1.0, 1.0]:
			var vc3SideOffset: Vector3 = vc3Side * (fltHalfWidth * fltSideX)
			add_member(Cat.STRUT, vc3Point0 + vc3SideOffset - vc3Up * fltHalfHeight * fltFlip, vc3Point1 + vc3SideOffset + vc3Up * fltHalfHeight * fltFlip, fltThinThickness, colPart)
			add_member(Cat.STRUT, vc3Point0 + vc3SideOffset - vc3Up * fltHalfHeight, vc3Point0 + vc3SideOffset + vc3Up * fltHalfHeight, fltThinThickness, colPart)
		for fltSideY in [-1.0, 1.0]:
			var vc3UpOffset: Vector3 = vc3Up * (fltHalfHeight * fltSideY)
			add_member(Cat.STRUT, vc3Point0 + vc3UpOffset - vc3Side * fltHalfWidth, vc3Point0 + vc3UpOffset + vc3Side * fltHalfWidth, fltThinThickness, colPart)
	if bolCollide:
		add_collider((vc3From + vc3To) * 0.5, Basis(vc3Side, vc3Direction, vc3Side.cross(vc3Direction).normalized()),
				Vector3(fltWidth + fltThickness, fltLength, fltHeight + fltThickness), Cat.STRUT)


## Nudges and slightly grows every instance (not cables, whose pieces must
## stay joined) so coplanar faces of neighbours never fight. Seeded.
func apply_jitter(fltAmount: float, fltGrow: float, intJitterSeed: int) -> void:
	if fltAmount <= 0.0 and fltGrow <= 0.0:
		return
	var objRng := RandomNumberGenerator.new()
	objRng.seed = intJitterSeed
	for intCategory in CAT_COUNT:
		if intCategory == Cat.CABLE:
			continue
		var trnSlotArray: Array = trnTransformArray[intCategory]
		for intIndex in trnSlotArray.size():
			var trnTransform: Transform3D = trnSlotArray[intIndex]
			var fltGrowScale := 1.0 + objRng.randf() * fltGrow
			var vc3AxisX := trnTransform.basis.x
			var vc3AxisY := trnTransform.basis.y
			var vc3AxisZ := trnTransform.basis.z
			var vc3Offset := Vector3.ZERO
			if fltAmount > 0.0:
				vc3Offset = (vc3AxisX.normalized() * objRng.randf_range(-1.0, 1.0) + vc3AxisY.normalized() * objRng.randf_range(-1.0, 1.0)
						+ vc3AxisZ.normalized() * objRng.randf_range(-1.0, 1.0)) * fltAmount
			trnSlotArray[intIndex] = Transform3D(Basis(vc3AxisX * fltGrowScale, vc3AxisY * fltGrowScale, vc3AxisZ * fltGrowScale), trnTransform.origin + vc3Offset)


func compute_aabb() -> void:
	var bolFirst := true
	for trnSlotArray in trnTransformArray:
		for trnEntry in trnSlotArray:
			var trnSlot: Transform3D = trnEntry
			var vc3Extent := (trnSlot.basis.x.abs() + trnSlot.basis.y.abs() + trnSlot.basis.z.abs()) * 0.5
			var objBox := AABB(trnSlot.origin - vc3Extent, vc3Extent * 2.0)
			if bolFirst:
				objBounds = objBox
				bolFirst = false
			else:
				objBounds = objBounds.merge(objBox)
	for dicSpawn in dicSpawnArray:
		var vc3Point: Vector3 = dicSpawn.xf.origin
		var objSpawnBox := AABB(vc3Point - Vector3.ONE, Vector3.ONE * 2.0)
		if bolFirst:
			objBounds = objSpawnBox
			bolFirst = false
		else:
			objBounds = objBounds.merge(objSpawnBox)


## Shortest distance between segment p1-q1 and segment p2-q2.
static func segment_distance(vc3From1: Vector3, vc3To1: Vector3, vc3From2: Vector3, vc3To2: Vector3) -> float:
	var vc3PointArray := Geometry3D.get_closest_points_between_segments(vc3From1, vc3To1, vc3From2, vc3To2)
	return vc3PointArray[0].distance_to(vc3PointArray[1])
