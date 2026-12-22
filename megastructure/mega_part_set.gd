@tool
class_name MegaPartSet
extends Resource
## Your own scenes for each kind of part. Leave an array empty to keep the
## grey placeholder for that part.
##
## Each batched part is stretched to fill a box-shaped slot, so tell the
## generator what size your scene was modelled at (the vc3...Size value) and it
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
@export var resWallSceneArray: Array[PackedScene] = []
@export var vc3WallSize: Vector3 = Vector3(100, 100, 60)
@export var intWallMode: Mode = Mode.BATCHED

@export_group("Blocks")
## Chunky boxes: door frames, column caps, tube ribs, hull lumps.
@export var resBlockSceneArray: Array[PackedScene] = []
@export var vc3BlockSize: Vector3 = Vector3(100, 100, 100)
@export var intBlockMode: Mode = Mode.BATCHED

@export_group("Struts")
## Columns, beams, braces and truss members. Long axis is Y.
@export var resStrutSceneArray: Array[PackedScene] = []
@export var vc3StrutSize: Vector3 = Vector3(20, 100, 20)
@export var intStrutMode: Mode = Mode.BATCHED

@export_group("Spikes")
## Points along +Y, origin at the middle of its length.
@export var resSpikeSceneArray: Array[PackedScene] = []
@export var vc3SpikeSize: Vector3 = Vector3(10, 100, 10)
@export var intSpikeMode: Mode = Mode.BATCHED

@export_group("Platforms")
## Docking platforms that jut out of walls. Y is up, +Z points away from the wall.
@export var resPlatformSceneArray: Array[PackedScene] = []
@export var vc3PlatformSize: Vector3 = Vector3(100, 16, 200)
@export var intPlatformMode: Mode = Mode.BATCHED

@export_group("Tube panels")
## One flat side of a tube segment. Y runs along the tube, +Z faces the inside.
@export var resTubeSceneArray: Array[PackedScene] = []
@export var vc3TubeSize: Vector3 = Vector3(100, 100, 14)
@export var intTubeMode: Mode = Mode.BATCHED

@export_group("Single scenes")
## Gates. Model the opening facing Z, centred on the origin. If the root has
## set_open(open: bool, instant: bool) it is called; otherwise the gate is
## simply removed when it opens.
@export var resGateSceneArray: Array[PackedScene] = []
## Opening radius your gate scenes were modelled for.
@export var fltGateRadius: float = 220.0
## Floating citadels, islands and so on. One is placed at each substructure anchor.
@export var resSubstructureSceneArray: Array[PackedScene] = []
@export var fltSubstructureScale: float = 1.0
## Replaces the glowing key item. Should be (or contain) an Area3D; the generator
## listens for body_entered / area_entered on the root if it is one.
@export var resKeyPickupScene: PackedScene
## Replaces the destructible support. Needs a `destroyed` signal on its root.
@export var resSupportScene: PackedScene

@export_group("Placeholder look")
## Material for grey placeholder parts (per-instance colour is in vertex colour).
@export var resPlaceholderMaterial: Material


func scenes_for(intCategory: int) -> Array[PackedScene]:
	match intCategory:
		MegaPieces.Cat.WALL: return resWallSceneArray
		MegaPieces.Cat.BLOCK: return resBlockSceneArray
		MegaPieces.Cat.STRUT: return resStrutSceneArray
		MegaPieces.Cat.SPIKE: return resSpikeSceneArray
		MegaPieces.Cat.PLATFORM: return resPlatformSceneArray
		MegaPieces.Cat.TUBE: return resTubeSceneArray
	return []

func size_for(intCategory: int) -> Vector3:
	match intCategory:
		MegaPieces.Cat.WALL: return vc3WallSize
		MegaPieces.Cat.BLOCK: return vc3BlockSize
		MegaPieces.Cat.STRUT: return vc3StrutSize
		MegaPieces.Cat.SPIKE: return vc3SpikeSize
		MegaPieces.Cat.PLATFORM: return vc3PlatformSize
		MegaPieces.Cat.TUBE: return vc3TubeSize
	return Vector3.ONE

func mode_for(intCategory: int) -> int:
	match intCategory:
		MegaPieces.Cat.WALL: return intWallMode
		MegaPieces.Cat.BLOCK: return intBlockMode
		MegaPieces.Cat.STRUT: return intStrutMode
		MegaPieces.Cat.SPIKE: return intSpikeMode
		MegaPieces.Cat.PLATFORM: return intPlatformMode
		MegaPieces.Cat.TUBE: return intTubeMode
	return Mode.BATCHED
