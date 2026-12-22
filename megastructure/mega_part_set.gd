@tool
class_name MegaPartSet
extends Resource
## Your own scenes for each kind of part. Leave an array empty to keep the
## grey placeholder for that part.
##
## Each batched part is stretched to fill a box-shaped slot, so tell the
## generator what size your scene was modelled at (the *_size value) and it
## works out the scale. Slot axes: X = width, Y = height / length, Z = depth,
## with +Z facing into the open space for surface-mounted parts, and the
## scene's origin at the centre of that box.

enum Mode {
	## Fast: meshes from your scene go into MultiMeshes; colliders are the generator's boxes.
	BATCHED,
	## Meshes batched, and the CollisionShape3Ds in your scene are copied for every instance.
	BATCHED_SCENE_COLLISION,
	## Every instance is a real copy of your scene (scripts, lights, everything). Use for low counts.
	FULL_SCENES,
}

@export_group("Wall panels")
## Panels that tile every cavern wall and the outer hull. +Z faces the room.
@export var wall_scenes: Array[PackedScene] = []
@export var wall_size: Vector3 = Vector3(100, 100, 60)
@export var wall_mode: Mode = Mode.BATCHED

@export_group("Blocks")
## Chunky boxes: door frames, column caps, tube ribs, hull lumps.
@export var block_scenes: Array[PackedScene] = []
@export var block_size: Vector3 = Vector3(100, 100, 100)
@export var block_mode: Mode = Mode.BATCHED

@export_group("Struts")
## Columns, beams, braces and truss members. Long axis is Y.
@export var strut_scenes: Array[PackedScene] = []
@export var strut_size: Vector3 = Vector3(20, 100, 20)
@export var strut_mode: Mode = Mode.BATCHED

@export_group("Spikes")
## Points along +Y, origin at the middle of its length.
@export var spike_scenes: Array[PackedScene] = []
@export var spike_size: Vector3 = Vector3(10, 100, 10)
@export var spike_mode: Mode = Mode.BATCHED

@export_group("Platforms")
## Docking platforms that jut out of walls. Y is up, +Z points away from the wall.
@export var platform_scenes: Array[PackedScene] = []
@export var platform_size: Vector3 = Vector3(100, 16, 200)
@export var platform_mode: Mode = Mode.BATCHED

@export_group("Tube panels")
## One flat side of a tube segment. Y runs along the tube, +Z faces the inside.
@export var tube_scenes: Array[PackedScene] = []
@export var tube_size: Vector3 = Vector3(100, 100, 14)
@export var tube_mode: Mode = Mode.BATCHED

@export_group("Single scenes")
## Gates. Model the opening facing Z, centred on the origin. If the root has
## set_open(open: bool, instant: bool) it is called; otherwise the gate is
## simply removed when it opens.
@export var gate_scenes: Array[PackedScene] = []
## Opening radius your gate scenes were modelled for.
@export var gate_radius: float = 220.0
## Floating citadels, islands and so on. One is placed at each substructure anchor.
@export var substructure_scenes: Array[PackedScene] = []
@export var substructure_scale: float = 1.0
## Replaces the glowing key item. Should be (or contain) an Area3D; the generator
## listens for body_entered / area_entered on the root if it is one.
@export var key_pickup_scene: PackedScene
## Replaces the destructible support. Needs a `destroyed` signal on its root.
@export var support_scene: PackedScene

@export_group("Placeholder look")
## Material for grey placeholder parts (per-instance colour is in vertex colour).
@export var placeholder_material: Material


func scenes_for(cat: int) -> Array[PackedScene]:
	match cat:
		MegaPieces.Cat.WALL: return wall_scenes
		MegaPieces.Cat.BLOCK: return block_scenes
		MegaPieces.Cat.STRUT: return strut_scenes
		MegaPieces.Cat.SPIKE: return spike_scenes
		MegaPieces.Cat.PLATFORM: return platform_scenes
		MegaPieces.Cat.TUBE: return tube_scenes
	return []

func size_for(cat: int) -> Vector3:
	match cat:
		MegaPieces.Cat.WALL: return wall_size
		MegaPieces.Cat.BLOCK: return block_size
		MegaPieces.Cat.STRUT: return strut_size
		MegaPieces.Cat.SPIKE: return spike_size
		MegaPieces.Cat.PLATFORM: return platform_size
		MegaPieces.Cat.TUBE: return tube_size
	return Vector3.ONE

func mode_for(cat: int) -> int:
	match cat:
		MegaPieces.Cat.WALL: return wall_mode
		MegaPieces.Cat.BLOCK: return block_mode
		MegaPieces.Cat.STRUT: return strut_mode
		MegaPieces.Cat.SPIKE: return spike_mode
		MegaPieces.Cat.PLATFORM: return platform_mode
		MegaPieces.Cat.TUBE: return tube_mode
	return Mode.BATCHED
