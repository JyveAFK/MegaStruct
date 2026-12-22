@tool
class_name MegaChunk
extends Node3D
## One streamed piece of the megastructure (a cavern, a tube, or the outer
## shell). Turns a MegaPieces into MultiMeshes, one StaticBody3D full of box
## shapes, lights and feature nodes, a little each frame so nothing hitches.

var kind: String = "room"
var data_id: int = -1
var body: StaticBody3D
## Tube end caps: 0 = a end, 1 = b end.
var caps: Dictionary = {}
## Feature placements already handed to the structure, so it can redo them.
var spawned: Array = []
var instance_count: int = 0
var collider_count: int = 0
var apply_ms: float = 0.0

var _pieces: MegaPieces
var _lib: MegaPartLibrary
var _structure: Node
var _stage: int = 0
var _cursor: int = 0
var _skip_collider_cat: Dictionary = {}


func begin(pieces: MegaPieces, lib: MegaPartLibrary, structure: Node, layer: int, mask: int) -> void:
	_pieces = pieces
	_lib = lib
	_structure = structure
	transform = pieces.origin
	body = StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = layer
	body.collision_mask = mask
	add_child(body)
	for cat in MegaPieces.CAT_COUNT:
		for v in lib.variants[cat]:
			if v.mode != MegaPartSet.Mode.BATCHED:
				_skip_collider_cat[cat] = true


## Does up to `budget_usec` of work. Returns true when the chunk is complete.
func step(budget_usec: int) -> bool:
	var t0 := Time.get_ticks_usec()
	while _stage < 4:
		match _stage:
			0:
				if _cursor >= MegaPieces.CAT_COUNT:
					_stage = 1
					_cursor = 0
				else:
					_build_category(_cursor)
					_cursor += 1
			1:
				var n := _pieces.collider_xf.size()
				var stop := mini(_cursor + 120, n)
				for i in range(_cursor, stop):
					if _skip_collider_cat.has(_pieces.collider_cat[i]):
						continue
					var shape := BoxShape3D.new()
					shape.size = _pieces.collider_size[i]
					var owner_id := body.create_shape_owner(body)
					body.shape_owner_set_transform(owner_id, _pieces.collider_xf[i])
					body.shape_owner_add_shape(owner_id, shape)
					collider_count += 1
				_cursor = stop
				if _cursor >= n:
					_stage = 2
					_cursor = 0
			2:
				for l in _pieces.lights:
					var light := OmniLight3D.new()
					light.position = l.pos
					light.light_color = l.color
					light.omni_range = l.range
					light.light_energy = l.energy
					light.omni_attenuation = 0.7
					light.shadow_enabled = false
					add_child(light)
				_stage = 3
				_cursor = 0
			3:
				var n2 := _pieces.spawns.size()
				var stop2 := mini(_cursor + 8, n2)
				for i in range(_cursor, stop2):
					spawned.append(_pieces.spawns[i])
					_structure.call("spawn_feature", self, _pieces.spawns[i])
				_cursor = stop2
				if _cursor >= n2:
					_stage = 4
		if Time.get_ticks_usec() - t0 > budget_usec:
			break
	apply_ms += float(Time.get_ticks_usec() - t0) / 1000.0
	if _stage >= 4:
		_pieces = null
		return true
	return false


func _build_category(cat: int) -> void:
	var list: Array = _pieces.xforms[cat]
	var total := list.size()
	if total == 0:
		return
	instance_count += total
	var cols: PackedColorArray = _pieces.colors[cat]
	var picks: PackedInt32Array = _pieces.picks[cat]
	var variants: Array = _lib.variants[cat]
	var vcount := variants.size()
	var buckets: Array = []
	for v in vcount:
		buckets.append(PackedInt32Array())
	if vcount == 1:
		var all := PackedInt32Array()
		all.resize(total)
		for i in total:
			all[i] = i
		buckets[0] = all
	else:
		for i in total:
			buckets[picks[i] % vcount].append(i)
	for vi in vcount:
		var idx: PackedInt32Array = buckets[vi]
		if idx.is_empty():
			continue
		var variant: Dictionary = variants[vi]
		var inv: Vector3 = variant.inv_size
		var fit := Transform3D(Basis.from_scale(inv), Vector3.ZERO)
		if variant.mode == MegaPartSet.Mode.FULL_SCENES:
			var scene: PackedScene = variant.scene
			for i in idx:
				var node := scene.instantiate()
				if node is Node3D:
					(node as Node3D).transform = (list[i] as Transform3D) * fit
				add_child(node)
			continue
		for part in variant.meshes:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = part[0]
			mm.instance_count = idx.size()
			var local: Transform3D = fit * (part[1] as Transform3D)
			var k := 0
			for i in idx:
				mm.set_instance_transform(k, (list[i] as Transform3D) * local)
				mm.set_instance_color(k, cols[i])
				k += 1
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%d" % [MegaPieces.CAT_NAMES[cat], vi]
			mmi.multimesh = mm
			if part[2] != null:
				mmi.material_override = part[2]
			if cat == MegaPieces.Cat.LIGHT or cat == MegaPieces.Cat.GLOW or cat == MegaPieces.Cat.CABLE:
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)
		if variant.mode == MegaPartSet.Mode.BATCHED_SCENE_COLLISION:
			for i in idx:
				var xf: Transform3D = list[i]
				var slot := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
				var scale := slot * inv
				var ortho := Transform3D(xf.basis.orthonormalized(), xf.origin)
				for sh in variant.shapes:
					var sxf: Transform3D = sh[1]
					sxf.origin = sxf.origin * scale
					var owner_id := body.create_shape_owner(body)
					body.shape_owner_set_transform(owner_id, ortho * sxf)
					body.shape_owner_add_shape(owner_id, _lib.scaled_shape(sh[0], scale))
					collider_count += 1


func set_cap_visible(end: int, show: bool) -> void:
	if caps.has(end) and is_instance_valid(caps[end]):
		(caps[end] as Node3D).visible = show
