@tool
class_name MegaSettings
extends Resource
## Every tweakable number for the megastructure lives here, so a preset can be
## saved as a .tres and shared between levels.
##
## All lengths are metres at fltMasterScale = 1. Change fltMasterScale to resize
## the whole structure at once, or vc3CavernSize to change room proportions.

enum LayoutMode { GRID_DUNGEON, RING_MAZE }

const GATE_KEY_ITEMS := 1
const GATE_KILL_COUNT := 2
const GATE_DESTROY_SUPPORT := 4

@export_group("Scale")
## Multiplies every length below. Use this once you know your ship size.
@export_range(0.05, 20.0, 0.01, "or_greater") var fltMasterScale: float = 1.0
## Width (X), height (Y) and depth (Z) of a standard cavern.
@export var vc3CavernSize: Vector3 = Vector3(2000.0, 2000.0, 2000.0)
## 0 = every cavern is exactly vc3CavernSize, 0.5 = caverns can shrink to half on any axis.
@export_range(0.0, 0.6, 0.01) var fltSizeVariation: float = 0.25
## Distance between neighbouring caverns (the shortest tube length).
@export var fltTubeGap: float = 1200.0
## Inner radius of tubes and cavern openings. Should be several ship widths.
@export var fltTubeRadius: float = 220.0
## Wall panels across the largest cavern dimension. Sets the size of all detail.
@export_range(6, 48) var intWallTiles: int = 20

@export_group("Layout")
@export var intLayoutMode: LayoutMode = LayoutMode.GRID_DUNGEON
## Grid dungeon: number of cells on each axis (Y is vertical levels).
@export var vc3GridSize: Vector3i = Vector3i(5, 3, 5)
## Grid dungeon: cells merged into the giant core cavern at the centre.
@export var vc3CoreCells: Vector3i = Vector3i(2, 1, 2)
## Ring maze: number of rings around the giant middle cavern.
@export_range(1, 6) var intRingCount: int = 3
## Ring maze: caverns in the first ring (ring k has k times this many).
@export_range(3, 12) var intRingBaseCount: int = 6
## Ring maze: size of the middle cavern relative to vc3CavernSize.
@export_range(1.0, 4.0, 0.05) var fltCoreScale: float = 2.0
## Ring maze: random vertical offset of each cavern.
@export var fltRingHeightJitter: float = 350.0
## Fraction of the possible caverns that are kept (the rest is solid).
@export_range(0.2, 1.0, 0.01) var fltFill: float = 0.62
## 0 = long snaking routes, 1 = lots of short branches.
@export_range(0.0, 1.0, 0.01) var fltBranchiness: float = 0.35
## Chance to add an extra connection between neighbours (more than one route).
@export_range(0.0, 1.0, 0.01) var fltLoopChance: float = 0.14
## How willing the layout is to go up and down (grid dungeon).
@export_range(0.0, 1.0, 0.01) var fltVerticalBias: float = 0.45
## Chance that a cavern with exactly two exits becomes a bare tube crossing the cell.
@export_range(0.0, 1.0, 0.01) var fltPassageChance: float = 0.4
## Chance that a tube winds instead of running clear.
@export_range(0.0, 1.0, 0.01) var fltWindingChance: float = 0.5
## How far winding tubes wander (0..1).
@export_range(0.0, 1.0, 0.01) var fltWindAmount: float = 0.6
## Chance that an ordinary cavern is flagged as a point of interest.
@export_range(0.0, 1.0, 0.01) var fltPoiChance: float = 0.2

@export_group("Gates")
## Number of locked gate groups between the entrance and the core.
@export_range(0, 6) var intGateCount: int = 2
@export_flags("Key items:1", "Kill count:2", "Destroy support:4") var intGateTypes: int = 7
## Key items that must be collected in the key cavern.
@export_range(1, 8) var intKeyItemsPerGate: int = 3
## Kills needed for a kill-count gate (random between x and y).
@export var vc2KillsRequired: Vector2i = Vector2i(6, 14)
## Hit points of a destructible support.
@export var fltSupportHp: float = 2000.0

@export_group("Cavern dressing")
@export_range(0.0, 4.0, 0.05) var fltStrutDensity: float = 1.0
@export_range(0.0, 1.0, 0.01) var fltTrussChance: float = 0.45
@export_range(0.0, 4.0, 0.05) var fltSpikeDensity: float = 1.0
@export_range(0.0, 4.0, 0.05) var fltPlatformDensity: float = 1.0
@export_range(0.0, 4.0, 0.05) var fltCableDensity: float = 1.0
## Depth of the blocky relief on walls (0 = flat walls).
@export_range(0.0, 2.0, 0.05) var fltWallRelief: float = 1.0
## Colliders follow the wall relief (more shapes) instead of flat slabs.
@export var bolWallCollisionFollowsRelief: bool = true
## Glowing slots per cavern (also where the cavern lights sit).
@export_range(0, 6) var intGlowSlots: int = 2
## Keep-clear radius of the flight lanes, as a multiple of fltTubeRadius.
@export_range(1.0, 4.0, 0.05) var fltLaneClearance: float = 1.7
## Chance an ordinary cavern gets a floating substructure anchor (POI caverns always do).
@export_range(0.0, 1.0, 0.01) var fltSubstructureChance: float = 0.3
## Radius reserved for a substructure, as a fraction of the smallest cavern dimension.
@export_range(0.03, 0.3, 0.005) var fltSubstructureRadius: float = 0.13
## Hang substructures on chains or attach them to a wall with a gantry.
@export var bolSubstructureTethers: bool = true

@export_group("Tubes")
@export_range(3, 12) var intTubeSides: int = 4
## Tube segment length as a multiple of fltTubeRadius.
@export_range(0.3, 2.0, 0.05) var fltTubeSegment: float = 0.7
## A structural rib every N segments (0 = none).
@export_range(0, 12) var intTubeRibEvery: int = 3

@export_group("Anti z-fighting")
## Each part is nudged by up to this many metres (times fltMasterScale) along
## its own axes, seeded so it is the same every time. Stops flicker where
## faces of neighbouring parts sit on the same plane. 0 = off.
@export_range(0.0, 5.0, 0.01, "or_greater") var fltJitterPosition: float = 0.35
## Each part is also grown by up to this fraction, so jittered neighbours
## still close their seams.
@export_range(0.0, 0.02, 0.0005) var fltJitterScale: float = 0.003

@export_group("Atmosphere")
## Each cavern picks one of these for its lights and glow.
@export var colThemeArray: Array[Color] = [
	Color(0.55, 0.85, 0.7), Color(0.9, 0.3, 0.2), Color(1.0, 0.65, 0.3),
	Color(0.45, 0.75, 0.9), Color(0.8, 0.85, 0.45)]
@export var colWall: Color = Color(0.2, 0.22, 0.23)
@export var bolRoomLights: bool = true
@export var fltLightEnergy: float = 4.0
## Adds a FogVolume to each cavern (needs volumetric fog in your Environment).
@export var bolRoomFog: bool = false
@export var fltRoomFogDensity: float = 0.0006

@export_group("Exterior")
## Hull panels across the longest side of the outer shell.
@export_range(6, 64) var intExteriorTiles: int = 28


func cav() -> Vector3:
	return vc3CavernSize * fltMasterScale

func gap() -> float:
	return fltTubeGap * fltMasterScale

func radius() -> float:
	return fltTubeRadius * fltMasterScale

func tile() -> float:
	var vc3Cavern := cav()
	return maxf(vc3Cavern.x, maxf(vc3Cavern.y, vc3Cavern.z)) / float(maxi(intWallTiles, 2))

func theme_color(intIndex: int) -> Color:
	if colThemeArray.is_empty():
		return Color(0.6, 0.8, 0.75)
	return colThemeArray[posmod(intIndex, colThemeArray.size())]
