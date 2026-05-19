# ClientMap Layers

ClientMap is minimap-only and client-side. It does not modify server state, world state, gameplay, inventory, loot, enemies, or players.

## Colored Layers

Stable mode keeps colored structure layers disabled to avoid runtime scanning and extra per-frame work. Development builds can still draw local colored structure data under fog:

- `building`
- `wall`
- `road`
- `path`
- `safezone`
- `danger`
- `water`
- `poi`
- `unknown`

Render order is background/grid, structures and zones, unexplored/explored fog, active vision, markers, player arrow, and debug text. Explored fog is translucent so structure colors can still be seen. Unexplored fog hides structures.

## Runtime Scan

Runtime scanning is disabled in stable mode. Development builds can scan nearby structure candidates manually; the scan uses runtime actor/class names only, classifies candidates locally, and saves accepted structures to `clientmap_structures.json`.

The scanner ignores names/classes that look like enemies, players, NPCs, loot, items, weapons, corpses, inventory, or projectiles. It does not call RPCs and does not modify objects.

## Layer Toggle

Layer toggle and debug-report hotkeys are disabled in stable mode. Development reports include:

- map layers enabled
- structures loaded
- structures drawn
- structures hidden by fog
- last scan candidates
- last scan accepted

## Mock Data

Optional mock structures may be used to test the renderer before real MISERY actors/classes are discovered. Mock data is local and still respects fog of war by default.

## Fog Rules

Structures are shown only when `discoveredOnly=false`, or when they touch an explored cell, or when they are inside the active vision radius. ClientMap never unlocks the full map automatically.
