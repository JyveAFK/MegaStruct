# Code map

A Godot 4.3+ GDScript project that generates a huge fly-through interior: caverns joined by tubes, with locked gates. All code is in `megastructure/`. Settings, signals and usage are in [megastructure/README.md](megastructure/README.md); demo keys are in [README.md](README.md).

## How it fits together

1. `MegaStructure` (the node you put in a scene) asks `MegaLayout` for a seeded plan of caverns, tubes and gates. The plan is pure data.
2. As the player moves, it decides which caverns and tubes to load and runs a builder for each on a worker thread. A builder only fills a `MegaPieces` with transforms, colliders, lights and "spawns".
3. A `MegaChunk` turns each `MegaPieces` into nodes over several frames, using meshes from `MegaPartLibrary`. For spawns (gates, keys, supports, kill zones, substructure anchors, end caps) it calls back to `MegaStructure.spawn_feature`.
4. `MegaObjectives` holds gate progress outside the chunks, so it survives caverns unloading.

## Scripts in `megastructure/`

**Core**
- `mega_structure.gd`: main node. Streaming, worker threads, editor preview, feature spawning, AI routes, progress text, save state. The public API and signals are here.
- `mega_settings.gd`: resource with every size, density, layout, gate and colour setting. Read by the layout and all builders.
- `mega_chunk.gd`: one loaded cavern, tube or outer shell. Makes the MultiMeshes, the static body and the lights.

**Plan (data only, no nodes)**
- `mega_layout.gd`: grid dungeon and ring maze, maze carving, tube paths, gate and objective placement, position lookups, AStar graph, ASCII map.
- `mega_room_data.gd`, `mega_link_data.gd`: one cavern, one tube.

**Geometry builders (run on worker threads, so no scene tree access)**
- `mega_room_builder.gd`: cavern contents, flight lanes kept clear, objective and substructure placement.
- `mega_link_builder.gd`: tube panels, ribs, end caps, gate position.
- `mega_exterior_builder.gd`: the outer shell.
- `mega_wall_builder.gd`: panelled walls with openings, relief, door frames and merged colliders. Used by the room and exterior builders.
- `mega_pieces.gd`: the container all builders fill. Also has the shape helpers (beams, trusses, cables) and the anti z-fighting jitter, which moves visuals but not colliders.

**Custom parts**
- `mega_part_set.gd`: resource where you assign your own scenes per part type.
- `mega_part_library.gd`: extracts meshes and shapes from those scenes, and makes the placeholder meshes and materials.

**Gates and objectives**
- `mega_objectives.gd`: progress and open/shut state for every gate. Created by `MegaStructure`.
- `mega_gate.gd`, `mega_key_pickup.gd`, `mega_destructible_support.gd`: placeholders, each replaceable through `MegaPartSet`.

**Demo and tests**
- `demo/mega_demo.tscn`: main scene, with the environment, sun, structure and camera as ordinary nodes.
- `demo/mega_demo.gd`: HUD, generation keys, command line options, screenshot mode.
- `demo/mega_fly_camera.gd`: fly camera, in group `player`.
- `test/mega_unit_checks.gd`: headless checks for the whole module.
- `test/load_all.gd`: loads every script to catch parse errors.

## Using it in another project

Copy `megastructure/` (`demo/` and `test/` are optional). It needs no addons, autoloads or input actions. Then:
- Add a `MegaStructure` node and set its focus path to the player's ship.
- Put the ship in group `player`, or key items ignore it.
- Add your own WorldEnvironment and sun. The module only makes lamps inside caverns and tubes.
- Call `MegaStructure.report_kill(world_position)` when enemies die. The method of the same name on `MegaObjectives` expects a position local to the structure.
- Send weapon damage to the support column's `take_damage`.

## Where to start for common jobs

| Job | Start in |
|---|---|
| Change sizes, densities or colours | `mega_settings.gd` (or the resource in the scene) |
| Change the maze, routes or gate placement | `mega_layout.gd` |
| Add or change what fills a cavern | `mega_room_builder.gd` |
| Change tubes / walls and door frames | `mega_link_builder.gd` / `mega_wall_builder.gd` |
| Add a new part type | `Cat` in `mega_pieces.gd`, then `mega_part_set.gd` and `mega_part_library.gd` |
| Add a new kind of gate objective | `mega_settings.gd`, `mega_layout.gd`, `mega_room_builder.gd`, `spawn_feature` in `mega_structure.gd`, `mega_objectives.gd` |
| Loading, unloading or hitches | `mega_structure.gd`, then `mega_chunk.gd` |
| Editor preview | `mega_structure.gd` |
| Flickering faces | `apply_jitter` in `mega_pieces.gd` |
