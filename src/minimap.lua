local MapConfig = require("map_config")
local Fog = require("fog_of_war")
local MarkerRenderer = require("marker_renderer")
local MapLayers = require("map_layers")

local Minimap = {}

local state = {
    enabled = MapConfig.minimap.enabledByDefault == true,
    size = MapConfig.minimap.size or 220,
    position = MapConfig.minimap.position or "top-right",
    zoom = MapConfig.minimap.zoom or 1.0,
    rotateWithPlayer = MapConfig.minimap.rotateWithPlayer == true,
    showMarkers = MapConfig.minimap.showMarkers ~= false,
    showGrid = MapConfig.minimap.showGrid ~= false,
    showFog = MapConfig.minimap.showFog ~= false,
    showStructures = MapConfig.minimap.showStructures ~= false,
    viewRadius = MapConfig.minimap.viewRadius or 6000.0,
    renderDirty = true,
    dirtyReason = "init",
    menuHidden = false,
    playerYaw = 0,
    lastPlayerCell = nil,
    lastPlayerX = nil,
    lastPlayerY = nil,
    lastYaw = nil,
    lastFog = { cells = {}, explored = 0, active = 0, unexplored = 0 },
    lastMarkers = {},
    lastStructures = {},
    timer = nil
}

local function mark(reason)
    state.renderDirty = true
    state.dirtyReason = tostring(reason or "unknown")
end

local function cell_key(playerState)
    if type(playerState) ~= "table" or type(playerState.position) ~= "table" then
        return nil
    end
    local size = tonumber(MapConfig.exploration.cellSize or 500.0) or 500.0
    local x = tonumber(playerState.position.x or playerState.position.X)
    local y = tonumber(playerState.position.y or playerState.position.Y)
    if x == nil or y == nil then
        return nil
    end
    return tostring(math.floor(x / size)) .. "," .. tostring(math.floor(y / size))
end

local function moved_far_enough(playerState)
    if type(playerState) ~= "table" or type(playerState.position) ~= "table" then
        return false
    end
    local x = tonumber(playerState.position.x or 0) or 0
    local y = tonumber(playerState.position.y or 0) or 0
    if state.lastPlayerX == nil or state.lastPlayerY == nil then
        state.lastPlayerX = x
        state.lastPlayerY = y
        return true
    end
    local dx = x - state.lastPlayerX
    local dy = y - state.lastPlayerY
    local minMove = tonumber(MapConfig.rendering.minPlayerMoveForRenderUpdate or 50.0) or 50.0
    if (dx * dx + dy * dy) >= (minMove * minMove) then
        state.lastPlayerX = x
        state.lastPlayerY = y
        return true
    end
    return false
end

local function yaw_changed(playerState)
    local yaw = tonumber(playerState and playerState.heading or 0) or 0
    state.playerYaw = yaw
    if state.lastYaw == nil then
        state.lastYaw = yaw
        return true
    end
    local delta = math.abs((yaw - state.lastYaw + 180) % 360 - 180)
    local minDelta = tonumber(MapConfig.rendering.minYawDeltaForRenderUpdate or 2.0) or 2.0
    if delta >= minDelta then
        state.lastYaw = yaw
        return true
    end
    return false
end

function Minimap.init()
    state.enabled = MapConfig.minimap.enabledByDefault == true
    state.zoom = MapConfig.minimap.zoom or 1.0
    state.rotateWithPlayer = MapConfig.minimap.rotateWithPlayer == true
    state.showGrid = MapConfig.minimap.showGrid ~= false
    state.showFog = MapConfig.minimap.showFog ~= false
    state.showStructures = MapConfig.minimap.showStructures ~= false
    mark("init")
end

function Minimap.toggle()
    state.menuHidden = false
    state.enabled = not state.enabled
    mark("toggle")
    return state.enabled
end

function Minimap.show()
    state.menuHidden = false
    state.enabled = true
    mark("show")
end

function Minimap.hide()
    state.enabled = false
    mark("hide")
end

function Minimap.hide_for_menu()
    state.menuHidden = true
    mark("menu")
end

function Minimap.show_after_menu()
    state.menuHidden = false
    mark("menu_return")
end

function Minimap.is_enabled()
    return state.enabled == true and state.menuHidden ~= true
end

function Minimap.set_zoom(value)
    local minZoom = tonumber(MapConfig.minimap.minZoom or 0.5) or 0.5
    local maxZoom = tonumber(MapConfig.minimap.maxZoom or 3.0) or 3.0
    local zoom = tonumber(value or state.zoom) or 1.0
    state.zoom = math.max(minZoom, math.min(maxZoom, zoom))
    mark("zoom")
    return state.zoom
end

function Minimap.zoom_in()
    return Minimap.set_zoom(state.zoom + (tonumber(MapConfig.minimap.zoomStep or 0.25) or 0.25))
end

function Minimap.zoom_out()
    return Minimap.set_zoom(state.zoom - (tonumber(MapConfig.minimap.zoomStep or 0.25) or 0.25))
end

function Minimap.toggle_rotation()
    state.rotateWithPlayer = not state.rotateWithPlayer
    MapConfig.minimap.rotateWithPlayer = state.rotateWithPlayer
    mark("rotation")
    return state.rotateWithPlayer
end

function Minimap.toggle_grid()
    state.showGrid = not state.showGrid
    MapConfig.minimap.showGrid = state.showGrid
    mark("grid")
    return state.showGrid
end

function Minimap.toggle_fog_debug()
    state.showFog = not state.showFog
    MapConfig.minimap.showFog = state.showFog
    mark("fog")
    return state.showFog
end

function Minimap.mark_dirty(reason)
    mark(reason)
end

function Minimap.set_timer_state(timerState)
    state.timer = timerState
end

function Minimap.update(playerState, markers, explorationState)
    local currentCell = cell_key(playerState)
    if currentCell ~= nil and currentCell ~= state.lastPlayerCell then
        state.lastPlayerCell = currentCell
        mark("player_cell")
    end
    if moved_far_enough(playerState) then
        mark("player_move")
    end
    if yaw_changed(playerState) then
        mark("player_yaw")
    end
    if explorationState ~= nil and type(explorationState.get_dirty) == "function" and explorationState.get_dirty() then
        mark("exploration")
    end
    if MapLayers.is_dirty() then
        mark("layers")
    end

    if state.renderDirty or Minimap.is_enabled() then
        state.lastFog = Fog.build_minimap_fog_draw_list(playerState, state, explorationState)
        state.lastMarkers = state.showMarkers and MarkerRenderer.build_marker_draw_list(markers, playerState, explorationState) or {}
        state.lastStructures = state.showStructures and MapLayers.build_structure_draw_list(playerState, state, explorationState) or {}
    end
end

function Minimap.render(renderer, playerState, markers)
    if renderer == nil or type(renderer.render_minimap) ~= "function" then
        return false
    end
    local rendered = renderer.render_minimap(playerState, state, state.lastFog, state.lastMarkers, state.lastStructures)
    if rendered then
        state.renderDirty = false
        MapLayers.clear_dirty()
    end
    return rendered
end

function Minimap.get_state()
    return state
end

function Minimap.get_render_cache()
    return {
        fog = state.lastFog,
        markers = state.lastMarkers,
        structures = state.lastStructures
    }
end

return Minimap
