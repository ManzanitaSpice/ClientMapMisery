local Config = require("config")
local Log = require("log")
local Safe = require("safe")

local Scanner = {}

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function contains_keyword(name)
    local lowered = lower(name)
    for _, keyword in ipairs(Config.scannerKeywords or {}) do
        if string.find(lowered, lower(keyword), 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function categorize(name)
    local n = lower(name)
    if n:find("player", 1, true) or n:find("character", 1, true) or n:find("pawn", 1, true) or n:find("controller", 1, true) or n:find("localplayer", 1, true) then
        return "player"
    end
    if n:find("hud", 1, true) or n:find("widget", 1, true) or n:find("ui", 1, true) then
        return "ui"
    end
    if n:find("map", 1, true) or n:find("minimap", 1, true) or n:find("compass", 1, true) or n:find("marker", 1, true) or n:find("waypoint", 1, true) or n:find("poi", 1, true) or n:find("location", 1, true) then
        return "map"
    end
    if n:find("world", 1, true) or n:find("level", 1, true) or n:find("gameinstance", 1, true) then
        return "world"
    end
    return "other"
end

local function add_result(results, seen, object, source)
    if not Safe.is_valid_object(object) then
        return
    end

    local name = Safe.try_get_name(object)
    if name == nil or not contains_keyword(name) then
        return
    end

    local key = tostring(name)
    if seen[key] == true then
        return
    end
    seen[key] = true

    local category = categorize(name)
    table.insert(results[category], {
        name = name,
        source = source
    })
end

local function scan_with_for_each(results, seen, limit)
    if type(ForEachUObject) ~= "function" then
        return
    end

    local count = 0
    Safe.safe_call("ForEachUObject scanner", function()
        ForEachUObject(function(object)
            if count >= limit then
                return
            end
            add_result(results, seen, object, "ForEachUObject")
            count = count + 1
        end)
    end)
end

local function scan_with_find_all(results, seen)
    if type(FindAllOf) ~= "function" then
        return
    end

    local classNames = {
        "Object",
        "Class",
        "Actor",
        "Pawn",
        "Character",
        "PlayerController",
        "UserWidget",
        "HUD"
    }

    for _, className in ipairs(classNames) do
        local objects = Safe.safe_call("FindAllOf " .. className, function()
            return FindAllOf(className)
        end)

        if type(objects) == "table" then
            for _, object in ipairs(objects) do
                add_result(results, seen, object, "FindAllOf(" .. className .. ")")
            end
        end
    end
end

local function print_category(name, items, remaining)
    Log.info("scan category " .. name .. ": " .. tostring(#items))
    for _, item in ipairs(items) do
        if remaining.count <= 0 then
            return
        end
        Log.info("  [" .. name .. "] " .. tostring(item.name) .. " via " .. tostring(item.source))
        remaining.count = remaining.count - 1
    end
end

function Scanner.scan()
    Log.info("class/object scan started")
    Log.info("example names to look for only: BP_PlayerCharacter_C, BP_PlayerController_C, WBP_HUD_C, WBP_Map_C, WBP_Compass_C, BP_WorldMarker_C")

    local results = {
        player = {},
        ui = {},
        map = {},
        world = {},
        other = {}
    }
    local seen = {}
    local maxLogs = tonumber(Config.maxDebugLogs or 200) or 200

    scan_with_find_all(results, seen)
    scan_with_for_each(results, seen, maxLogs * 10)

    local remaining = { count = maxLogs }
    print_category("player", results.player, remaining)
    print_category("ui", results.ui, remaining)
    print_category("map", results.map, remaining)
    print_category("world", results.world, remaining)
    print_category("other", results.other, remaining)

    Log.info("class/object scan finished")
    return results
end

return Scanner
