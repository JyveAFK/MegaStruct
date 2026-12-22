@tool
class_name MegaPartLibrary
extends RefCounted
## Runtime lookup built once from a MegaPartSet: for every part category, the
## list of variants (placeholder or pulled out of your scenes) ready to batch.

## variants[cat] = Array of { meshes: [[Mesh, Transform3D, Material]], inv_size: Vector3,
##                            shapes: [[Shape3D, Transform3D]], scene: PackedScene, mode: int }
var variants: Array = []
var parts: MegaPartSet
var wall_material: Material
var glow_material: Material
var cable_material: Material
var cap_material: Material
var _box: BoxMesh
var _scaled_shapes: Dictionary = {}


func _init(p_parts: MegaPartSet, fog_color: Color) -> void:
	parts = p_parts
	_box = BoxMesh.new()
	_box.size = Vector3.ONE
	wall_material = _make_wall_material()
	if parts != null and parts.placeholder_material != null:
		wall_material = parts.placeholder_material
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.vertex_color_use_as_albedo = true
	glow_material = glow
	var cable := StandardMaterial3D.new()
	cable.vertex_color_use_as_albedo = true
	cable.roughness = 0.6
	cable_material = cable
	var cap := StandardMaterial3D.new()
	cap.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cap.albedo_color = fog_color
	cap_material = cap
	var spike := CylinderMesh.new()
	spike.top_radius = 0.0
	spike.bottom_radius = 0.5
	spike.height = 1.0
	spike.radial_segments = 5
	spike.rings = 1
	for cat in MegaPieces.CAT_COUNT:
		var list: Array = []
		var scenes: Array[PackedScene] = []
		if parts != null:
			scenes = parts.scenes_for(cat)
		for scene in scenes:
			if scene == null:
				continue
			var v := _from_scene(scene, parts.size_for(cat), parts.mode_for(cat))
			if not v.is_empty():
				list.append(v)
		if list.is_empty():
			var mesh: Mesh = _box
			var mat: Material = wall_material
			match cat:
				MegaPieces.Cat.SPIKE:
					mesh = spike
				MegaPieces.Cat.LIGHT, MegaPieces.Cat.GLOW:
					mat = glow_material
				MegaPieces.Cat.CABLE:
					mat = cable_material
			list.append({"meshes": [[mesh, Transform3D.IDENTITY, mat]], "inv_size": Vector3.ONE,
					"shapes": [], "scene": null, "mode": MegaPartSet.Mode.BATCHED, "placeholder": true})
		variants.append(list)


func _make_wall_material() -> Material:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.92
	m.metallic = 0.1
	# Faint world-space grime so huge flat panels are not perfectly uniform.
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.frequency = 0.02
	noise.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.noise = noise
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.72, 0.72, 0.72))
	ramp.set_color(1, Color(1.0, 1.0, 1.0))
	tex.color_ramp = ramp
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.004
	return m


## Pulls meshes and collision shapes out of a scene, relative to its root.
func _from_scene(scene: PackedScene, authored: Vector3, mode: int) -> Dictionary:
	var inv := Vector3(1.0 / maxf(authored.x, 0.001), 1.0 / maxf(authored.y, 0.001), 1.0 / maxf(authored.z, 0.001))
	var out := {"meshes": [], "inv_size": inv, "shapes": [], "scene": scene, "mode": mode, "placeholder": false}
	var root := scene.instantiate()
	if root == null:
		return {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			var mi := node as MeshInstance3D
			var mesh := mi.mesh
			var needs_copy := false
			for si in mesh.get_surface_count():
				if mi.get_surface_override_material(si) != null:
					needs_copy = true
			if needs_copy:
				mesh = mesh.duplicate()
				for si in mesh.get_surface_count():
					var om := mi.get_surface_override_material(si)
					if om != null:
						mesh.surface_set_material(si, om)
			out.meshes.append([mesh, _relative(node, root), mi.material_override])
		elif node is CollisionShape3D and (node as CollisionShape3D).shape != null:
			out.shapes.append([(node as CollisionShape3D).shape, _relative(node, root)])
	root.free()
	if out.meshes.is_empty() and mode != MegaPartSet.Mode.FULL_SCENES:
		push_warning("MegaPartSet: %s has no MeshInstance3D, so it cannot be batched." % scene.resource_path)
		return {}
	return out


static func _relative(node: Node, root: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur := node
	while cur != null and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## A copy of a collision shape stretched by a per-axis scale (cached).
func scaled_shape(shape: Shape3D, scale: Vector3) -> Shape3D:
	var key := "%d|%.2f|%.2f|%.2f" % [shape.get_instance_id(), scale.x, scale.y, scale.z]
	if _scaled_shapes.has(key):
		return _scaled_shapes[key]
	var result: Shape3D = shape
	if shape is BoxShape3D:
		var b := BoxShape3D.new()
		b.size = (shape as BoxShape3D).size * scale
		result = b
	elif shape is ConvexPolygonShape3D:
		var cv := ConvexPolygonShape3D.new()
		var pts := (shape as ConvexPolygonShape3D).points
		for i in pts.size():
			pts[i] = pts[i] * scale
		cv.points = pts
		result = cv
	elif shape is ConcavePolygonShape3D:
		var cc := ConcavePolygonShape3D.new()
		var faces := (shape as ConcavePolygonShape3D).get_faces()
		for i in faces.size():
			faces[i] = faces[i] * scale
		cc.set_faces(faces)
		result = cc
	elif shape is SphereShape3D:
		var sp := SphereShape3D.new()
		sp.radius = (shape as SphereShape3D).radius * maxf(scale.x, maxf(scale.y, scale.z))
		result = sp
	_scaled_shapes[key] = result
	return result
