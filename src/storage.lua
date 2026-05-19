local Config = require("config")
local Log = require("log")

local Storage = {}

local function get_save_path()
    local fileName = tostring(Config.saveFileName or "clientmap_markers.json")
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        return _G.ClientMapModDir .. "/" .. fileName
    end
    return fileName
end

local function escape_json_string(value)
    return tostring(value or "")
        :gsub("\\", "\\\\")
        :gsub('"', '\\"')
        :gsub("\n", "\\n")
        :gsub("\r", "\\r")
        :gsub("\t", "\\t")
end

local function unescape_json_string(value)
    return tostring(value or "")
        :gsub("\\n", "\n")
        :gsub("\\r", "\r")
        :gsub("\\t", "\t")
        :gsub('\\"', '"')
        :gsub("\\\\", "\\")
end

local function num(value, fallback)
    return tonumber(value) or fallback or 0
end

local function encode_markers(markers)
    local lines = { "{", '  "version": 2,', '  "markers": [' }
    local list = type(markers) == "table" and markers or {}

    for i, marker in ipairs(list) do
        local comma = i < #list and "," or ""
        table.insert(lines, string.format(
            '    {"id":%d,"slot":%d,"label":"%s","kind":"%s","color":"%s","x":%.6f,"y":%.6f,"z":%.6f,"createdAt":"%s"}%s',
            math.floor(num(marker.id, 0)),
            math.floor(num(marker.slot or marker.number, 0)),
            escape_json_string(marker.label or "Marker"),
            escape_json_string(marker.kind or "manual"),
            escape_json_string(marker.color or ""),
            num(marker.x, 0),
            num(marker.y, 0),
            num(marker.z, 0),
            escape_json_string(marker.createdAt or ""),
            comma
        ))
    end

    table.insert(lines, "  ]")
    table.insert(lines, "}")
    return table.concat(lines, "\n")
end

local function decode_markers(text)
    local result = {}
    if type(text) ~= "string" then
        return result
    end

    for objectText in text:gmatch("{%s*\"id\"%s*:%s*.-%s*}") do
        local function field(name)
            return objectText:match('"' .. name .. '"%s*:%s*"(.-)"')
        end
        local function nfield(name)
            return tonumber(objectText:match('"' .. name .. '"%s*:%s*([%-%.%d]+)'))
        end
        local x = nfield("x")
        local y = nfield("y")
        if x ~= nil and y ~= nil then
            table.insert(result, {
                id = nfield("id") or (#result + 1),
                slot = nfield("slot") or nfield("number"),
                label = unescape_json_string(field("label") or "Marker"),
                kind = unescape_json_string(field("kind") or "manual"),
                color = unescape_json_string(field("color") or ""),
                x = x,
                y = y,
                z = nfield("z") or 0,
                createdAt = unescape_json_string(field("createdAt") or "")
            })
        end
    end

    return result
end

function Storage.load_markers()
    local ok, markers = pcall(function()
        local file = io.open(get_save_path(), "r")
        if file == nil then
            Log.info("no marker save file found; starting with empty marker list")
            return {}
        end

        local content = file:read("*a")
        file:close()

        local loaded = decode_markers(content)
        Log.info("loaded marker save file: " .. tostring(#loaded) .. " marker(s)")
        return loaded
    end)

    if ok and type(markers) == "table" then
        return markers
    end

    Log.warn("could not load marker save file; using memory only")
    return {}
end

function Storage.save_markers(markers)
    local path = get_save_path()
    local ok, err = pcall(function()
        local tmpPath = path .. ".tmp"
        local file = io.open(tmpPath, "w")
        if file == nil then
            error("io.open returned nil")
        end

        file:write(encode_markers(markers or {}))
        file:close()
        pcall(function()
            os.remove(path)
        end)
        if os.rename(tmpPath, path) ~= true then
            error("rename failed")
        end
    end)

    if ok then
        Log.debug("saved markers to " .. tostring(path))
        return true
    end

    Log.warn("could not save markers; continuing in memory only: " .. tostring(err))
    return false
end

return Storage
