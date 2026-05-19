local MapConfig = require("map_config")
local Log = require("log")

local Storage = {}

local function get_save_path()
    local fileName = MapConfig.exploration.saveFileName or "clientmap_exploration.json"
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        return _G.ClientMapModDir .. "/" .. fileName
    end
    return fileName
end

local function escape(value)
    return tostring(value)
        :gsub("\\", "\\\\")
        :gsub('"', '\\"')
        :gsub("\n", "\\n")
        :gsub("\r", "\\r")
        :gsub("\t", "\\t")
end

local function encode(data)
    local lines = {
        "{",
        '  "version": 1,',
        '  "worldId": "' .. escape(data.worldId or "default") .. '",',
        '  "cellSize": ' .. tostring(tonumber(data.cellSize or 500.0) or 500.0) .. ",",
        '  "revealRadius": ' .. tostring(tonumber(data.revealRadius or 1800.0) or 1800.0) .. ",",
        '  "updatedAt": "' .. escape(os.date("!%Y-%m-%dT%H:%M:%SZ")) .. '",',
        '  "exploredCells": {'
    }

    local keys = {}
    for key, value in pairs(data.exploredCells or {}) do
        if value == true then
            table.insert(keys, key)
        end
    end
    table.sort(keys)

    for index, key in ipairs(keys) do
        local comma = index < #keys and "," or ""
        table.insert(lines, '    "' .. escape(key) .. '": true' .. comma)
    end

    table.insert(lines, "  }")
    table.insert(lines, "}")
    return table.concat(lines, "\n")
end

local function decode(text)
    local data = {
        version = tonumber(text:match('"version"%s*:%s*(%d+)')) or 1,
        worldId = text:match('"worldId"%s*:%s*"(.-)"') or "default",
        cellSize = tonumber(text:match('"cellSize"%s*:%s*([%d%.%-]+)')) or MapConfig.exploration.cellSize,
        revealRadius = tonumber(text:match('"revealRadius"%s*:%s*([%d%.%-]+)')) or MapConfig.exploration.revealRadius,
        exploredCells = {}
    }

    local block = text:match('"exploredCells"%s*:%s*{%s*(.-)%s*}')
    if block ~= nil then
        for key in block:gmatch('"(%-?%d+%s*,%s*%-?%d+)"%s*:%s*true') do
            data.exploredCells[key:gsub("%s+", "")] = true
        end
    end

    return data
end

function Storage.load_exploration()
    local ok, data = pcall(function()
        local path = get_save_path()
        local file = io.open(path, "r")
        if file == nil then
            return {
                version = 1,
                worldId = MapConfig.exploration.worldId or "default",
                cellSize = MapConfig.exploration.cellSize,
                revealRadius = MapConfig.exploration.revealRadius,
                exploredCells = {}
            }
        end
        local content = file:read("*a")
        file:close()
        return decode(content or "")
    end)

    if ok and type(data) == "table" then
        return data
    end

    Log.warn("Exploration load failed; using empty exploration")
    return { version = 1, worldId = "default", exploredCells = {} }
end

function Storage.save_exploration(explorationData)
    local ok, err = pcall(function()
        local path = get_save_path()
        local tmpPath = path .. ".tmp"
        local file = io.open(tmpPath, "w")
        if file == nil then
            error("could not open " .. tostring(tmpPath))
        end
        file:write(encode(explorationData or {}))
        file:close()
        pcall(function()
            os.remove(path)
        end)
        if os.rename(tmpPath, path) ~= true then
            error("rename failed")
        end
    end)

    if ok then
        Log.info("Exploration saved")
        return true
    end

    Log.warn("Exploration save failed: " .. tostring(err))
    return false
end

function Storage.reset_saved_exploration()
    local ok = pcall(function()
        os.remove(get_save_path())
    end)
    return ok == true
end

return Storage
