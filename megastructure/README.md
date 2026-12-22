# Megastructure (DreadnaughtPunk)

A seeded, streamed interior for dreadnaughts to fly through: huge cubic caverns full of support struts, trusses, spikes, docking platforms and cables, joined by straight or winding tubes. Some tubes are blocked by giant gates until an objective is done. Godot 4.8+, GDScript, no addons.

Variable names start with their type (`flt`, `int`, `vc3`, `obj` and so on), so the Inspector shows them as "Flt Master Scale", "Int Structure Seed" and so on.

## Quick start

1. Copy the `megastructure/` folder into your project.
2. Add a `MegaStructure` node to your level and set `strFocusPath` to the player's ship (or leave it empty to follow the active camera).
3. Press play. Put the ship at `structure.get_entry_transform()` (outside the entrance) or `structure.get_start_transform()` (inside the first cavern).

Demo: run `res://megastructure/demo/mega_demo.tscn`. Its keys are listed on screen. Command line options: `-- --seed 99 --ring`.

The module does not create a WorldEnvironment or sun, only lamps inside caverns and tubes; add those to your scene as usual (the demo scene has a WorldEnvironment and a Sun node).

## Editor preview

Select the `MegaStructure` node and open the **Editor Preview** group in the Inspector.
- **Generate Preview** button: builds the structure in the editor viewport.
- **Clear Preview** button: removes the preview.
- `intPreviewScope`: START_AREA (what the player sees at the start), MAIN_ROUTE, or EVERYTHING (the default).
- `bolPreviewExterior`: also builds the outer shell. It is off by default, because the shell hides the inside when you look from outside.
- `bolPreviewOnLoad`: rebuilds the preview whenever the scene is opened.

Changing the seed refreshes an open preview automatically. After changing other settings, press Generate Preview again.

The whole default structure builds in well under a second. Progress lines appear in the Output panel ("editor preview 40 / 86 (46%)").

The preview nodes are never saved into the scene, so the `.tscn` stays tiny. The game rebuilds the same structure from the seed at runtime.

## How it is built

| Step | When | Where |
|---|---|---|
| The plan: every cavern, tube, gate and objective | Instantly from the seed (5–10 ms) | `MegaLayout` |
| The outer shell | Once, at start | `MegaExteriorBuilder` |
| Caverns and tubes | When the player is within `intLoadHops` tubes; freed beyond `intUnloadHops` | `MegaRoomBuilder`, `MegaLinkBuilder` |

- Geometry is worked out on worker threads. It is turned into nodes a few milliseconds per frame (`fltFrameBudgetMs`), so nothing hitches.
- Each cavern or tube becomes one `MegaChunk`: a MultiMesh per part type, one `StaticBody3D` with merged box colliders, lights, and nodes for gates, keys and anchors.
- So MultiMesh is used for everything, chunked per cavern / tube. Streaming then frees whole caverns cleanly.
- Tubes leading to a cavern that is not loaded yet show a fog-coloured cap at the far end.
- The same seed always gives the same structure. Objective progress is kept separately (`get_state()` / `set_state()`, safe to store as JSON), so caverns can unload and reload without losing collected keys or destroyed supports.

Progress is reported three ways: the `progress_changed` signal, `progress_text()` for a HUD, and `[Mega]` lines in the console.

## Layouts (`MegaSettings.intLayoutMode`)

- **GRID_DUNGEON** (default): a 3D grid of cubic cells (`vc3GridSize`), with a big core cavern in the middle (`vc3CoreCells`).
  - A seeded maze is carved through the grid, then pruned to `fltFill`, so dead ends are left behind.
  - `fltLoopChance` adds a few extra connections, giving more than one way round.
  - Some caverns with exactly two exits become bare tubes that cross a whole cell with no cavern (`fltPassageChance`). Long runs of these give the "single route from one area to another" stretches.
  - `bolPrintMap` prints an ASCII map per level.
- **RING_MAZE**: like the floating city. Rings of caverns (`intRingCount`, `intRingBaseCount`) around a giant middle cavern (`fltCoreScale`). Tubes run around each ring and inward; every route eventually leads to the middle.

There is always a route from the entrance to the core. The checks prove it for many seeds.

## Z-fighting

Every part is nudged by up to `fltJitterPosition` metres (default 0.35, times `fltMasterScale`) along its own axes. It is also grown by up to `fltJitterScale` (default 0.3%). This is seeded, so it is identical every run.

Faces of neighbouring parts that would sit on the same plane end up a few centimetres to decimetres apart and stop flickering. The small growth closes any seam the nudge opens. Cables are left alone so their pieces stay joined.

Two exact overlaps were also removed:
- Straight tube panels no longer overlap the next segment.
- Door frames sit just outside the tube wall instead of on it.

If you still see flicker at a long distance, raise `fltJitterPosition`. Set both to 0 to turn the wiggle off.

## Size: tweak once you know the ship size

Everything is in `MegaSettings`, so save a preset as a `.tres`.

| Setting | Default | Effect |
|---|---|---|
| `fltMasterScale` | 1 | Multiplies every length. Use this to resize everything at once. |
| `vc3CavernSize` | 2000 × 2000 × 2000 m | Width / height / depth of a standard cavern |
| `fltSizeVariation` | 0.25 | How much smaller individual caverns can be |
| `fltTubeRadius` | 220 m | Inner radius of tubes and openings. Keep it several ship widths. |
| `fltTubeGap` | 1200 m | Shortest tube length between neighbouring caverns |
| `intWallTiles` | 20 | Panels across a cavern, which sets the size of all detail |

Densities: `fltStrutDensity`, `fltTrussChance`, `fltSpikeDensity`, `fltPlatformDensity`, `fltCableDensity`, `fltWallRelief`, `intGlowSlots`, `fltSubstructureChance`.

Flight lanes from every opening are kept clear by `fltLaneClearance` × tube radius. Nothing is placed in them: straight out of the opening, then to the cavern centre.

## Your own parts (`MegaPartSet`)

Assign a `MegaPartSet` to the structure's `objParts`. For each part type there are three settings:

- **scenes** (such as `resWallSceneArray`): an array of your scenes, picked per instance by seed. Leave it empty to keep the placeholder.
- **size** (`vc3WallSize`): the size your scene was modelled at. It is stretched to fill each slot box.
- **mode** (`intWallMode`):
  - `BATCHED`: your meshes go into MultiMeshes; colliders are the generator's boxes. Fast. Use this for walls and tubes.
  - `BATCHED_SCENE_COLLISION`: meshes batched, and your scene's `CollisionShape3D`s are copied (scaled) for every instance.
  - `FULL_SCENES`: real copies of the scene, including scripts and lights. Use it only for low counts, such as platforms.

Slot axes: X = width, Y = height or length, Z = depth. +Z faces into the open space for anything mounted on a wall. The origin is at the centre of the box.

Single scenes:
- `resGateSceneArray` (+ `fltGateRadius`): a root with `set_open(bolOpen, bolInstant)` is called. Otherwise the gate is removed when it opens.
- `resSubstructureSceneArray` (+ `fltSubstructureScale`): your citadels / islands. One is placed at each anchor.
- `resKeyPickupScene`: an Area3D root. It is collected when a node in group `player` touches it.
- `resSupportScene`: needs a `destroyed` signal on its root. Once destroyed it does not come back when its cavern reloads.

Materials and colliders set up in your scenes come through as they are.

## Substructures

POI caverns, the core, and `fltSubstructureChance` of other caverns get a floating anchor. A clear sphere is kept around it, and it hangs on chains from the ceiling or is joined to a wall by a gantry truss.

- Without `resSubstructureSceneArray`, a grey stand-in citadel is drawn.
- Either way, the `substructure_anchor(intRoomId, nodAnchor, fltRadius)` signal fires. Spawn your multimesh citadel / flying island generator on that `Marker3D`.

## Gates and objectives

`intGateCount` gates are placed along the route. Each one is a set of tubes that together cut the entrance off from the core. Its objective is always somewhere you can reach with that gate (and every later gate) still shut.

| Type | How it opens | Your code |
|---|---|---|
| Key items | Collect `intKeyItemsPerGate` glowing shards in the objective cavern | Nothing: the ship must be in group `player` |
| Kill count | Kill N enemies inside the objective cavern | Call `structure.report_kill(enemy.global_position)` when an enemy dies. `kill_zone_loaded(intRoomId, intGateId, intRequired, objChunk)` tells you when and where to spawn them. |
| Destroy support | Destroy the glowing column in the objective cavern | The placeholder has `take_damage(fltAmount)` (`apply_damage` and `damage` are aliases). Route your DamageRouter / projectiles to it. |

- Force a gate open from a quest script with `structure.objObjectives.open_gate(intGateId)`.
- Signals: `gate_opened(intGateId)`, and `objObjectives.gate_progress(intGateId, intHave, intNeed)`.

## AI fleets

`structure.get_route(vc3FromWorld, vc3ToWorld)` returns waypoints through caverns and along tube centre lines. Shut gates are avoided, and routes update when a gate opens. `get_astar()` gives the raw `AStar3D` if you want your own queries.

## Signals

| Signal | Fires when |
|---|---|
| `generated(objLayout)` | The plan is made |
| `progress_changed(strStage, intDone, intTotal)` | Loading progresses |
| `initial_load_finished()` | The first ring of caverns is ready |
| `room_loaded(intRoomId, objChunk)` / `room_unloaded(intRoomId)` / `link_loaded(intLinkId, objChunk)` | Chunks stream in or out |
| `room_entered(intRoomId)` / `tube_entered(intLinkId)` | The focus moves |
| `substructure_anchor(...)`, `kill_zone_loaded(...)`, `gate_opened(intGateId)` | See above |

## Physics

- `intCollisionLayer` / `intCollisionMask` on the structure apply to every wall, strut, tube and gate.
- The demo ship uses layer 2 / mask 1.

## Tests

```
godot --headless --script res://megastructure/test/mega_unit_checks.gd   # 23,487 checks, about 4 s
godot --headless --script res://megastructure/test/load_all.gd           # parse every script
```

The checks cover:
- determinism
- connectivity, and that gates really block and can be solved
- openings inside walls and not overlapping
- tubes not passing through caverns or each other
- flight lanes clear of struts
- objectives, save / load (including JSON) and custom gate, key and support scenes
- streaming load / unload, end caps, collision, routes, and gate nodes

## Known limits

- **Placeholder tubes are square** (`intTubeSides` = 4). Higher counts work but leave small gaps at the cavern openings until you supply tube parts.
- **The exterior is deliberately simple:** panelled box faces, lumps and masts, with one entrance.
