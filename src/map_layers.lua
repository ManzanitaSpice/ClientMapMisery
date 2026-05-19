local MapConfig = require("map_config")
local MapMath = require("map_math")
local Fog = require("fog_of_war")
local Storage = require("structure_storage")

local MapLayers = {}

local state = {
    initialized = false,
    enabled = true,
    dirty = true,
    dirtyReason = "init",
    structures = {},
    lastDrawCount = 0,
    lastHiddenByFog = 0
}

local function as_number(value, fallback)
    return tonumber(value) or fallback
end

local function color_for(key)
    local c = (MapConfig.mapLayers.structureColors or {})[key or "unknown"] or (MapConfig.mapLayers.structureColors or {}).unknown or {}
    return {
        r = as_number(c.r, 0.4),
        g = as_number(c.g, 0.4),
        b = as_number(c.b, 0.4),
        a = as_number(c.a, 1.0)
    }
end

local function normalize_structure(item, index)
    if type(item) ~= "table" then return nil end
    local x, y = as_number(item.x or item.X, nil), as_number(item.y or item.Y, nil)
    if x == nil or y == nil then return nil end
    local structureType = tostring(item.type or item.kind or item.layer or "unknown")
    return {
        id = tostring(item.id or ("structure:" .. tostring(index or 0))),
        type = structureType,
        kind = structureType,
        source = tostring(item.source or "manual"),
        x = x,
        y = y,
        z = as_number(item.z or item.Z, 0),
        width = as_number(item.width or item.w, 100),
        height = as_number(item.height or item.h, 100),
        w = as_number(item.width or item.w, 100),
        h = as_number(item.height or item.h, 100),
        rotation = as_number(item.rotation, 0),
        colorKey = tostring(item.colorKey or structureType),
        discoveredOnly = item.discoveredOnly ~= false,
        label = item.label or item.name
    }
end

local function mock_structures()
    if MapConfig.mapLayers.allowMockStructures ~= true then return {} end
    return {
        { id = "mock:building", type = "building", source = "mock", x = 19000, y = 30500, width = 420, height = 260, rotation = 8, colorKey = "building", discoveredOnly = true, label = "mock building" },
        { id = "mock:road", type = "road", source = "mock", x = 19300, y = 30850, width = 900, height = 80, rotation = 25, colorKey = "road", discoveredOnly = true, label = "mock road" },
        { id = "mock:poi", type = "poi", source = "mock", x = 18650, y = 30200, width = 180, height = 180, rotation = 0, colorKey = "poi", discoveredOnly = true, label = "mock poi" }
    }
end

function MapLayers.init()
    state.initialized = true
    state.enabled = MapConfig.mapLayers.enabled ~= false
    state.structures = {}
    for _, structure in ipairs(Storage.load_structures()) do
        local normalized = normalize_structure(structure, #state.structures + 1)
        if normalized ~= nil then table.insert(state.structures, normalized) end
    end
    if #state.structures == 0 then
        for _, structure in ipairs(mock_structures()) do
            local normalized = normalize_structure(structure, #state.structures + 1)
            if normalized ~= nil then table.insert(state.structures, normalized) end
        end
    end
    MapLayers.mark_dirty("init")
end

function MapLayers.set_structure_data(data)
    state.structures = {}
    for i, item in ipairs(data or {}) do
        local normalized = normalize_structure(item, i)
        if normalized ~= nil then table.insert(state.structures, normalized) end
    end
    MapLayers.mark_dirty("structure_data")
end

function MapLayers.get_structure_data()
    return state.structures
end

function MapLayers.add_structure(structure)
    local normalized = normalize_structure(structure, #state.structures + 1)
    if normalized ~= nil then
        table.insert(state.structures, normalized)
        MapLayers.mark_dirty("structure_added")
        return normalized
    end
    return nil
end

function MapLayers.clear_structures()
    state.structures = {}
    Storage.reset_structures()
    MapLayers.mark_dirty("structures_cleared")
end

function MapLayers.toggle_enabled()
    state.enabled = not state.enabled
    MapConfig.mapLayers.enabled = state.enabled
    MapLayers.mark_dirty("toggle_layers")
    return state.enabled
end

function MapLayers.add_scanned_structures(structures)
    local added = 0
    local seen = {}
    for _, existing in ipairs(state.structures) do seen[existing.id] = true end
    for i, item in ipairs(structures or {}) do
        local normalized = normalize_structure(item, i)
        if normalized ~= nil and not seen[normalized.id] then
            table.insert(state.structures, normalized)
            seen[normalized.id] = true
            added = added + 1
        end
    end
    if added > 0 then
        Storage.save_structures(state.structures)
        MapLayers.mark_dirty("scan")
    end
    return added
end

function MapLayers.mark_dirty(reason)
    state.dirty = true
    state.dirtyReason = tostring(reason or "unknown")
end

function MapLayers.is_dirty()
    return state.dirty == true
end

function MapLayers.clear_dirty()
    state.dirty = false
    state.dirtyReason = nil
end

function MapLayers.build_structure_draw_list(playerState, minimapState, explorationState)
    local list = {}
    state.lastDrawCount = 0
    state.lastHiddenByFog = 0
    if state.enabled ~= true or MapConfig.mapLayers.enabled == false or MapConfig.mapLayers.showStructures ~= true then
        return list
    end
    if type(playerState) ~= "table" or type(playerState.position) ~= "table" then
        return list
    end
    local radius = as_number(minimapState and minimapState.viewRadius, MapConfig.minimap.viewRadius)
    local size = as_number(minimapState and minimapState.size, MapConfig.minimap.size or 260)
    for _, structure in ipairs(state.structures or {}) do
        if MapMath.world_distance_2d(playerState.position, structure) <= radius then
            local draw, reason = Fog.should_draw_structure(structure, playerState, explorationState)
            if draw then
                local projected = MapMath.world_rect_to_minimap_rect(
                    playerState.position,
                    structure,
                    minimapState and minimapState.playerYaw or 0,
                    minimapState and minimapState.zoom or 1,
                    minimapState and minimapState.rotateWithPlayer == true,
                    size,
                    radius)
                if MapMath.is_rect_inside_minimap(projected, size) then
                    table.insert(list, {
                        id = structure.id,
                        shape = (structure.type == "poi" or structure.type == "safezone") and "circle" or "rect",
                        kind = structure.type,
                        type = structure.type,
                        source = structure.source,
                        x = structure.x,
                        y = structure.y,
                        z = structure.z,
                        width = structure.width,
                        height = structure.height,
                        w = structure.width,
                        h = structure.height,
                        rotation = structure.rotation,
                        colorKey = structure.colorKey,
                        color = color_for(structure.colorKey),
                        alpha = color_for(structure.colorKey).a,
                        label = structure.label,
                        visibleReason = reason
                    })
                end
            else
                state.lastHiddenByFog = state.lastHiddenByFog + 1
            end
        end
    end
    state.lastDrawCount = #list
    return list
end

function MapLayers.get_layers_for_minimap(playerState, minimapState, explorationState)
    return { structures = MapLayers.build_structure_draw_list(playerState, minimapState, explorationState) }
end

function MapLayers.get_stats()
    return {
        initialized = state.initialized,
        enabled = state.enabled,
        structures = #(state.structures or {}),
        lastDrawCount = state.lastDrawCount,
        hiddenByFog = state.lastHiddenByFog,
        dirty = state.dirty,
        dirtyReason = state.dirtyReason
    }
end

function MapLayers.consume_world_changed()
    return false, 1
end

return MapLayers
