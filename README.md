# Megastructure Demo (standalone)

Open this folder in Godot 4.8 or later (Project Manager > Import > pick `project.godot`) and press **F5**. Nothing else is needed.

You start inside the first cavern with a fly camera. Keys are shown on screen:

| Key | Action |
|---|---|
| W A S D | move |
| E / Q (or Space / Ctrl) | up / down |
| hold Right Mouse, or Tab to lock | look |
| Shift | boost |
| mouse wheel | cruise speed |
| X | noclip (fly through walls) |
| G | generate a new random seed |
| Enter | regenerate the current seed |
| [ and ] | previous / next seed |
| M | switch grid dungeon / ring maze |
| T | jump to the next cavern on the route to the core |
| Y | jump outside the entrance |
| 1 | complete the next shut gate's objective |
| K | count a kill where the camera is |
| P | print the ASCII map to the Output panel |
| H | hide the HUD |

Key-item gates: fly into the glowing shards. Support gates: press 1 (the demo has no weapons).

The demo scene (`megastructure/demo/mega_demo.tscn`) is made of ordinary nodes:

| Node | What it is |
|---|---|
| **WorldEnvironment** and **Sun** | Lighting and fog. Edit or replace them freely; the scripts only create lamps inside caverns and tubes. |
| **MegaStructure** | The generator. Its `objSettings` resource holds every size and density. `objParts` takes your own scenes. |
| **FlyCamera** | The free-fly camera. |

**See it in the editor:** select MegaStructure, open **Editor Preview** in the Inspector and press **Generate Preview**. Change `intStructureSeed` and the preview rebuilds automatically. After changing other settings, press Generate Preview again.

**Z-fighting:** `fltJitterPosition` and `fltJitterScale` in the settings (Anti z-fighting group) control the small seeded wiggle that stops coplanar faces flickering.

Command line: `godot -- --seed 99 --ring`

The module itself and all its settings are documented in `megastructure/README.md`.
