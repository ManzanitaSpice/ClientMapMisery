local MapConfig = require("map_config")
local MapMath = require("map_math")

local Fog = {}

local function valid_position(position)
    return type(position) == "table" and tonumber(position.x or position.X) ~= nil and tonumber(position.y or position.Y) ~= nil
end

function Fog.is_position_in_active_vision(position, playerState)
    if type(playerState) ~= "table" or not valid_position(playerState.position) or not valid_position(position) then
        return false
    end
    return MapMath.world_distance_2d(position, playerState.position) <= (tonumber(MapConfig.exploration.activeVisionRadius) or 900.0)
end

function Fog.get_cell_visibility(cellX, cellY, playerState, explorationState)
    local cellCenter = MapMath.cell_to_world_center(cellX, cellY, MapConfig.exploration.cellSize)
    if Fog.is_position_in_active_vision(cellCenter, playerState) then
        return "active_vision", MapConfig.exploration.activeVisionAlpha
    end
    if explorationState ~= nil and explorationState.is_cell_explored ~= nil and explorationState.is_cell_explored(cellX, cellY) then
        return "explored", MapConfig.exploration.exploredAlpha
    end
    return "unexplored", MapConfig.exploration.unexploredAlpha
end

local function build_draw_list(playerState, viewRadius, explorationState)
    local list = {
        cells = {},
        unexplored = 0,
        explored = 0,
        active = 0
    }

    if type(playerState) ~= "table" or not valid_position(playerState.position) then
        return list
    end

    local cells = explorationState.get_visible_cells_around(playerState.position, viewRadius)
    for _, cell in ipairs(cells) do
        local visibility, alpha = Fog.get_cell_visibility(cell.cellX, cell.cellY, playerState, explorationState)
        if visibility == "active_vision" then
            list.active = list.active + 1
        elseif visibility == "explored" then
            list.explored = list.explored + 1
        else
            list.unexplored = list.unexplored + 1
        end
        table.insert(list.cells, {
            cellX = cell.cellX,
            cellY = cell.cellY,
            key = cell.key,
            visibility = visibility,
            alpha = alpha
        })
    end

    return list
end

function Fog.build_minimap_fog_draw_list(playerState, minimapState, explorationState)
    local radius = minimapState and minimapState.viewRadius or MapConfig.minimap.viewRadius
    local list = build_draw_list(playerState, radius, explorationState)
    if explorationState ~= nil and type(explorationState.get_stats) == "function" then
        local stats = explorationState.get_stats()
        list.sessionId = stats and stats.sessionId or 1
    else
        list.sessionId = 1
    end
    return list
end

function Fog.should_show_marker(marker, playerState, explorationState)
    local mode = MapConfig.exploration.markerVisibility or "explored_only"
    if mode == "always" then
        return true, "always"
    end
    if type(marker) ~= "table" then
        return false, "invalid"
    end

    local position = { x = marker.x, y = marker.y, z = marker.z or 0 }
    if Fog.is_position_in_active_vision(position, playerState) then
        return true, "active_vision"
    end
    if explorationState ~= nil and explorationState.is_world_position_explored(position) then
        return true, "explored"
    end

    if mode == "hidden_until_explored" or mode == "explored_only" then
        return false, "unexplored"
    end

    return false, "unexplored"
end

function Fog.is_rect_explored(rect, explorationState)
    return MapMath.is_rect_intersecting_explored_cells(rect, explorationState)
end

function Fog.should_draw_structure(structure, playerState, explorationState)
    if type(structure) ~= "table" then
        return false, "invalid"
    end
    if structure.discoveredOnly == false or MapConfig.mapLayers.discoveredOnly ~= true then
        return true, "debug_or_unrestricted"
    end
    if type(playerState) == "table" and Fog.is_position_in_active_vision(structure, playerState) then
        return true, "active_vision"
    end
    if Fog.is_rect_explored(structure, explorationState) then
        return true, "explored"
    end
    return false, "fog"
end

return Fog
