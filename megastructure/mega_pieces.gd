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
var origin: Transform3D = Transform3D.IDENTITY
var xforms: Array = []
var colors: Array = []
var picks: Array = []
## Box colliders: orthonormal transform + full size.
var collider_xf: Array[Transform3D] = []
var collider_size: PackedVector3Array = PackedVector3Array()
## Which category each collider belongs to (used when a category brings its own shapes).
var collider_cat: PackedInt32Array = PackedInt32Array()
## { pos, color, range, energy }
var lights: Array = []
## Things that become real nodes: { type: String, xf: Transform3D, ... }
var spawns: Array = []
## Local bounds of everything, for culling.
var aabb: AABB = AABB()
var build_ms: float = 0.0


func _init() -> void:
	for i in CAT_COUNT:
		xforms.append([])
		colors.append(PackedColorArray())
		picks.append(PackedInt32Array())


func count() -> int:
	var n := 0
	for list in xforms:
		n += list.size()
	return n


func add(cat: int, xf: Transform3D, color: Color, pick: int = 0) -> void:
	xforms[cat].append(xf)
	colors[cat].append(color)
	picks[cat].append(pick)


## Adds a box slot. `basis` must be orthonormal; `size` is the full size.
func add_box(cat: int, center: Vector3, basis: Basis, size: Vector3, color: Color,
		collide: bool = false, pick: int = 0) -> void:
	var b := Basis(basis.x * size.x, basis.y * size.y, basis.z * size.z)
	xforms[cat].append(Transform3D(b, center))
	colors[cat].append(color)
	picks[cat].append(pick)
	if collide:
		add_collider(center, basis, size, cat)


func add_collider(center: Vector3, basis: Basis, size: Vector3, cat: int = -1) -> void:
	collider_xf.append(Transform3D(basis, center))
	collider_size.append(size)
	collider_cat.append(cat)


## A long member from a to b with a square section. Slot Y runs along it.
func add_member(cat: int, a: Vector3, b: Vector3, thick: float, color: Color,
		collide: bool = false, pick: int = 0, width: float = -1.0) -> void:
	var d := b - a
	var length := d.length()
	if length < 0.01:
		return
	var basis := basis_along(d / length)
	var w := thick if width < 0.0 else width
	add_box(cat, (a + b) * 0.5, basis, Vector3(w, length, thick), color, collide, pick)


## Orthonormal basis whose Y axis is `dir`, keeping X as level as possible.
static func basis_along(dir: Vector3) -> Basis:
	var x := Vector3.UP.cross(dir)
	if x.length_squared() < 0.0001:
		x = Vector3.RIGHT
	x = x.normalized()
	var z := x.cross(dir).normalized()
	return Basis(x, dir, z)


## A sagging cable from a to b made of short straight pieces.
func add_cable(a: Vector3, b: Vector3, sag: float, thick: float, color: Color, pieces: int = 8) -> void:
	var prev := a
	for i in range(1, pieces + 1):
		var t := float(i) / float(pieces)
		var p := a.lerp(b, t) + Vector3.DOWN * sag * 4.0 * t * (1.0 - t)
		add_member(Cat.CABLE, prev, p, thick, color)
		prev = p


## A box truss from a to b. One envelope collider.
func add_truss(a: Vector3, b: Vector3, height: float, width: float, thick: float, color: Color,
		collide: bool = true) -> void:
	var d := b - a
	var length := d.length()
	if length < 1.0:
		return
	var dir := d / length
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 0.0001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(dir).normalized()
	var hh := height * 0.5
	var hw := width * 0.5
	for sy in [-1.0, 1.0]:
		for sx in [-1.0, 1.0]:
			var off: Vector3 = up * (hh * sy) + side * (hw * sx)
			add_member(Cat.STRUT, a + off, b + off, thick, color)
	var bays := maxi(2, int(round(length / maxf(height, 1.0))))
	var thin := thick * 0.6
	for i in bays:
		var p0 := a + dir * (length * float(i) / float(bays))
		var p1 := a + dir * (length * float(i + 1) / float(bays))
		var flip := 1.0 if (i % 2) == 0 else -1.0
		for sx in [-1.0, 1.0]:
			var s_off: Vector3 = side * (hw * sx)
			add_member(Cat.STRUT, p0 + s_off - up * hh * flip, p1 + s_off + up * hh * flip, thin, color)
			add_member(Cat.STRUT, p0 + s_off - up * hh, p0 + s_off + up * hh, thin, color)
		for sy in [-1.0, 1.0]:
			var u_off: Vector3 = up * (hh * sy)
			add_member(Cat.STRUT, p0 + u_off - side * hw, p0 + u_off + side * hw, thin, color)
	if collide:
		add_collider((a + b) * 0.5, Basis(side, dir, side.cross(dir).normalized()),
				Vector3(width + thick, length, height + thick), Cat.STRUT)


## Nudges and slightly grows every instance (not cables, whose pieces must
## stay joined) so coplanar faces of neighbours never fight. Seeded.
func apply_jitter(amount: float, grow: float, jitter_seed: int) -> void:
	if amount <= 0.0 and grow <= 0.0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = jitter_seed
	for cat in CAT_COUNT:
		if cat == Cat.CABLE:
			continue
		var list: Array = xforms[cat]
		for i in list.size():
			var xf: Transform3D = list[i]
			var s := 1.0 + rng.randf() * grow
			var bx := xf.basis.x
			var by := xf.basis.y
			var bz := xf.basis.z
			var off := Vector3.ZERO
			if amount > 0.0:
				off = (bx.normalized() * rng.randf_range(-1.0, 1.0) + by.normalized() * rng.randf_range(-1.0, 1.0)
						+ bz.normalized() * rng.randf_range(-1.0, 1.0)) * amount
			list[i] = Transform3D(Basis(bx * s, by * s, bz * s), xf.origin + off)


func compute_aabb() -> void:
	var first := true
	for list in xforms:
		for xf in list:
			var t: Transform3D = xf
			var ext := (t.basis.x.abs() + t.basis.y.abs() + t.basis.z.abs()) * 0.5
			var box := AABB(t.origin - ext, ext * 2.0)
			if first:
				aabb = box
				first = false
			else:
				aabb = aabb.merge(box)
	for sp in spawns:
		var p: Vector3 = sp.xf.origin
		var box2 := AABB(p - Vector3.ONE, Vector3.ONE * 2.0)
		if first:
			aabb = box2
			first = false
		else:
			aabb = aabb.merge(box2)


## Shortest distance between segment p1-q1 and segment p2-q2.
static func segment_distance(p1: Vector3, q1: Vector3, p2: Vector3, q2: Vector3) -> float:
	var pts := Geometry3D.get_closest_points_between_segments(p1, q1, p2, q2)
	return pts[0].distance_to(pts[1])
