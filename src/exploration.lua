local MapConfig = require("map_config")
local MapMath = require("map_math")
local Storage = require("exploration_storage")
local Log = require("log")

local Exploration = {}

local state = {
    worldId = "default",
    exploredCells = {},
    exploredCount = 0,
    dirty = false,
    lastCellKey = nil,
    lastSaveClock = os.clock(),
    initialized = false
}

local function count_cells(cells)
    local count = 0
    for _, value in pairs(cells or {}) do
        if value == true then
            count = count + 1
        end
    end
    return count
end

local function valid_position(position)
    return type(position) == "table" and tonumber(position.x or position.X) ~= nil and tonumber(position.y or position.Y) ~= nil
end

function Exploration.init()
    local loaded = {}
    if MapConfig.exploration.saveExploration then
        loaded = Storage.load_exploration()
    end

    state.worldId = loaded.worldId or MapConfig.exploration.worldId or "default"
    state.exploredCells = loaded.exploredCells or {}
    state.exploredCount = count_cells(state.exploredCells)
    state.dirty = false
    state.lastCellKey = nil
    state.lastSaveClock = os.clock()
    state.initialized = true

    Log.info("Exploration loaded: cells=" .. tostring(state.exploredCount))
    return state
end

function Exploration.reveal_cell(cellX, cellY)
    if cellX == nil or cellY == nil then
        return false
    end
    local key = MapMath.cell_key(cellX, cellY)
    if state.exploredCells[key] == true then
        return false
    end
    state.exploredCells[key] = true
    state.exploredCount = state.exploredCount + 1
    state.dirty = true
    return true
end

function Exploration.reveal_around_position(position, radius)
    if not valid_position(position) then
        return 0
    end

    local cellSize = MapConfig.exploration.cellSize
    local cx, cy = MapMath.world_to_cell(position, cellSize)
    if cx == nil or cy == nil then
        return 0
    end

    local cells = MapMath.cells_in_radius(cx, cy, radius or MapConfig.exploration.revealRadius, cellSize)
    local changed = 0
    for _, cell in ipairs(cells) do
        if Exploration.reveal_cell(cell.cellX, cell.cellY) then
            changed = changed + 1
        end
    end

    if changed > 0 and MapConfig.exploration.debugLogReveal then
        Log.debug("Exploration reveal changed=" .. tostring(changed) .. " total=" .. tostring(state.exploredCount))
    end

    return changed
end

function Exploration.update(playerState, deltaTime)
    if MapConfig.exploration.enabled ~= true then
        return 0
    end
    if not state.initialized then
        Exploration.init()
    end
    if type(playerState) ~= "table" or not valid_position(playerState.position) then
        if MapConfig.exploration.revealOnlyWhenPlayerValid then
            return 0
        end
    end

    local cx, cy = MapMath.world_to_cell(playerState.position, MapConfig.exploration.cellSize)
    if cx == nil or cy == nil then
        return 0
    end

    local key = MapMath.cell_key(cx, cy)
    if key == state.lastCellKey then
        return 0
    end
    state.lastCellKey = key

    local changed = Exploration.reveal_around_position(playerState.position, MapConfig.exploration.revealRadius)
    if changed > 0 then
        Log.info("Exploration updated: cells=" .. tostring(state.exploredCount))
    end
    return changed
end

function Exploration.autosave_if_needed()
    if not MapConfig.exploration.saveExploration or not state.dirty then
        return false
    end
    local now = os.clock()
    local interval = tonumber(MapConfig.exploration.autosaveIntervalSeconds or 15) or 15
    if now - state.lastSaveClock < interval then
        return false
    end
    local ok = Storage.save_exploration(Exploration.get_state_for_save())
    if ok then
        state.lastSaveClock = now
        Exploration.clear_dirty()
    end
    return ok
end

function Exploration.force_save()
    if not MapConfig.exploration.saveExploration then
        return false
    end
    local ok = Storage.save_exploration(Exploration.get_state_for_save())
    if ok then
        state.lastSaveClock = os.clock()
        Exploration.clear_dirty()
    end
    return ok
end

function Exploration.is_cell_explored(cellX, cellY)
    return state.exploredCells[MapMath.cell_key(cellX, cellY)] == true
end

function Exploration.is_world_position_explored(position)
    local cx, cy = MapMath.world_to_cell(position, MapConfig.exploration.cellSize)
    if cx == nil or cy == nil then
        return false
    end
    return Exploration.is_cell_explored(cx, cy)
end

function Exploration.get_explored_cells()
    return state.exploredCells
end

function Exploration.get_visible_cells_around(position, viewRadius)
    local cx, cy = MapMath.world_to_cell(position, MapConfig.exploration.cellSize)
    if cx == nil or cy == nil then
        return {}
    end
    return MapMath.cells_in_radius(cx, cy, viewRadius, MapConfig.exploration.cellSize)
end

function Exploration.get_dirty()
    return state.dirty == true
end

function Exploration.clear_dirty()
    state.dirty = false
end

function Exploration.reset_exploration()
    state.exploredCells = {}
    state.exploredCount = 0
    state.dirty = true
    state.lastCellKey = nil
    Storage.reset_saved_exploration()
    Log.info("Exploration reset")
end

function Exploration.get_stats()
    local cellSize = tonumber(MapConfig.exploration.cellSize or 500.0) or 500.0
    return {
        worldId = state.worldId,
        exploredCells = state.exploredCount,
        estimatedExploredArea = state.exploredCount * cellSize * cellSize,
        dirty = state.dirty
    }
end

function Exploration.get_state_for_save()
    return {
        version = 1,
        worldId = state.worldId or "default",
        cellSize = MapConfig.exploration.cellSize,
        revealRadius = MapConfig.exploration.revealRadius,
        exploredCells = state.exploredCells
    }
end

return Exploration
