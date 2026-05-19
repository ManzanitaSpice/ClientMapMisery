local MapConfig = require("map_config")
local Log = require("log")

local Storage = {}

local function path()
    local name = "clientmap_structures.json"
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        return _G.ClientMapModDir .. "/" .. name
    end
    return name
end

local function esc(value)
    return tostring(value or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r")
end

local function num(value, fallback)
    return tonumber(value) or fallback or 0
end

function Storage.save_structures(structures)
    local ok, err = pcall(function()
        local file = io.open(path(), "w")
        if file == nil then
            error("open failed")
        end
        file:write('{"version":1,"structures":[')
        for i, s in ipairs(structures or {}) do
            local comma = i < #(structures or {}) and "," or ""
            file:write(string.format(
                '{"id":"%s","type":"%s","source":"%s","x":%.3f,"y":%.3f,"z":%.3f,"width":%.3f,"height":%.3f,"rotation":%.3f,"colorKey":"%s","discoveredOnly":%s,"label":"%s"}%s',
                esc(s.id or i), esc(s.type or s.kind or "unknown"), esc(s.source or "manual"),
                num(s.x), num(s.y), num(s.z), num(s.width or s.w, 80), num(s.height or s.h, 80),
                num(s.rotation), esc(s.colorKey or s.type or "unknown"), s.discoveredOnly == false and "false" or "true",
                esc(s.label or s.name or ""), comma))
        end
        file:write("]}")
        file:close()
    end)
    if not ok then
        Log.warn("structure save failed: " .. tostring(err))
    end
    return ok == true
end

function Storage.load_structures()
    local ok, result = pcall(function()
        local file = io.open(path(), "r")
        if file == nil then
            return {}
        end
        local text = file:read("*a") or ""
        file:close()
        local list = {}
        for object in text:gmatch("{%s*\"id\"%s*:%s*.-%s*}") do
            local function field(name)
                return object:match('"' .. name .. '"%s*:%s*"(.-)"')
            end
            local function nfield(name)
                return tonumber(object:match('"' .. name .. '"%s*:%s*([%-%.%d]+)'))
            end
            local x, y = nfield("x"), nfield("y")
            if x ~= nil and y ~= nil then
                table.insert(list, {
                    id = field("id"),
                    type = field("type") or "unknown",
                    source = field("source") or "manual",
                    x = x,
                    y = y,
                    z = nfield("z") or 0,
                    width = nfield("width") or 80,
                    height = nfield("height") or 80,
                    rotation = nfield("rotation") or 0,
                    colorKey = field("colorKey") or field("type") or "unknown",
                    discoveredOnly = object:match('"discoveredOnly"%s*:%s*false') == nil,
                    label = field("label")
                })
            end
        end
        return list
    end)
    if ok and type(result) == "table" then
        return result
    end
    return {}
end

function Storage.reset_structures()
    return pcall(function()
        os.remove(path())
    end)
end

return Storage
