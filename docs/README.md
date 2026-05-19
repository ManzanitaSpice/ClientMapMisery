# ClientMap

ClientMap is a UE4SS Lua minimap-only mod for MISERY.

It is 100% client-side. It does not send data to a server, modify world state, create actors, change inventory, affect enemies, reveal loot, reveal other players, or alter gameplay systems.

## Current Mode

ClientMap now runs only as a 2D client-side minimap.

There is no expanded/fullscreen map. Old `fullscreen_map.lua` remains only as a disabled compatibility module and is not loaded by `main.lua`.

## Controls

- `N` = open/close minimap
- `NUM 1-9` = add/replace marker slots at current player position
- `NUM *` = sync emission / nuclear blast timer
- `NUM +` = add 1 minute to timer cycle
- `NUM -` = subtract 1 minute from timer cycle
- `NUM /` = reset timer cycle

Debug scanners and F-key shortcuts are disabled in stable mode to reduce runtime UObject/UMG probing and avoid extra work during death, loading, and alt-tab transitions.

## Realtime Minimap

The update loop reads the local player state on a safe tick source, updates exploration, rebuilds minimap fog/markers/layers when dirty, and renders without requiring the minimap to be closed and reopened.

If a realtime tick hook is unavailable, ClientMap falls back to input-driven updates and logs:

```text
[ClientMap] update_loop fallback: no realtime tick available
```

## Exploration And Fog

Exploration is cell-based.

- The player position is converted to a cell.
- Cells around the player are revealed using `revealRadius`.
- Active vision is shown around the current player position.
- Explored cells persist locally in `clientmap_exploration.json`.
- The mod never unlocks the full map automatically.

When MISERY rebuilds/randomizes the active play map and the local player is moved far enough to indicate a new generated world, ClientMap resets local exploration, clears markers, clears scanned structures, and starts revealing from the new player position. This is controlled by `autoResetExplorationOnMapChange`, `mapChangeDistanceThreshold`, `resetMarkersOnMapChange`, and `resetStructuresOnMapChange` in `map_config.lua`.

Markers can be configured to appear only after their cell is explored.

## Player Arrow

The player icon is always centered in the minimap.

- If `rotateWithPlayer=false`, the world stays fixed and only the player arrow rotates.
- If `rotateWithPlayer=true`, the world rotates around the centered player and the arrow points forward.

## Layers

ClientMap includes a local layer system in `map_layers.lua`.

It supports colored structure layers such as:

- `building`
- `wall`
- `road`
- `path`
- `safezone`
- `danger`
- `water`
- `poi`
- `unknown`

Layers are drawn under fog and markers: background/grid, colored structures, fog, markers, player arrow, then debug text. Explored fog is translucent so colors remain readable; unexplored fog hides structures.

The mod does not invent real MISERY classes. Runtime structure scanners are disabled in stable mode. Enemies, players, NPCs, loot, items, weapons, corpses, inventory objects, and projectiles are not scanned or revealed.

If no real structures are discovered yet, optional local mock structures can be used to test the renderer. Mock and scanned structures are still hidden by fog unless they touch explored cells or active vision. Structure data is saved locally in `clientmap_structures.json`; nothing is sent to a server and no world objects are modified.

## Debug Report

F-key debug reports are disabled in stable mode. Internal report code remains available for development builds and logs:

- mode
- render backend
- tick source
- player position
- player cell
- minimap enabled/dirty state
- explored cells
- fog dirty state
- render cache dirty state
- marker count
- map layers enabled
- structures loaded
- structures drawn
- structures hidden by fog
- last structure scan candidates
- last structure scan accepted
- map layer dirty state

## Test Flow

1. Run `powershell -ExecutionPolicy Bypass -File tools/build.ps1`.
2. Run `powershell -ExecutionPolicy Bypass -File tools/install-dev.ps1 -GamePath "A:/SteamGlobal/steamapps/common/MISERY"`.
3. Open MISERY.
4. Check `UE4SS.log` for `[ClientMap] Mode: minimap-only`.
5. Enter a loaded save.
6. Press `N` to show the minimap.
7. Walk for 20-30 seconds.
8. Confirm the minimap updates without closing/reopening it.
9. Press `M` to place a marker.
10. Press `NUM 1-9` to place/replace marker slots.
11. Use `NUM *`, `NUM +`, `NUM -`, and `NUM /` to test the timer.
12. Die, reload, and alt-tab a few times while confirming the minimap recovers instead of freezing.
