local MapConfig = require("map_config")
local Safe = require("safe")
local Log = require("log")
local Classifier = require("structure_classifier")
local MapMath = require("map_math")

local Scanner = {}
local candidates = {}
local lastStats = { candidates = 0, accepted = 0 }

local function object_name(object)
    return Safe.try_get_name(object) or tostring(object)
end

local function class_name(object)
    local ok, classObject = pcall(function()
        if object ~= nil and object.GetClass ~= nil then
            return object:GetClass()
        end
        return object and object.Class
    end)
    if ok and classObject ~= nil then
        return object_name(classObject)
    end
    return "unknown"
end

local function contains_keyword(name, className)
    local text = string.lower(tostring(name or "") .. " " .. tostring(className or ""))
    for _, keyword in ipairs(MapConfig.mapLayers.scannerKeywords or {}) do
        if text:find(string.lower(tostring(keyword)), 1, true) then
            return true
        end
    end
    return false
end

local function read_vector(value)
    if type(value) ~= "table" and type(value) ~= "userdata" then
        return nil
    end
    local function read(key)
        local ok, v = pcall(function() return value[key] end)
        if ok and v ~= nil then
            if type(v) == "table" or type(v) == "userdata" then
                local okGet, inner = pcall(function()
                    if v.Get ~= nil then return v:Get() end
                    if v.get ~= nil then return v:get() end
                    return v
                end)
                if okGet then v = inner end
            end
            return tonumber(v)
        end
        return nil
    end
    local x, y, z = read("X") or read("x"), read("Y") or read("y"), read("Z") or read("z")
    if x ~= nil and y ~= nil then
        return { x = x, y = y, z = z or 0 }
    end
    return nil
end

local function actor_location(actor)
    for _, method in ipairs({ "GetActorLocation", "K2_GetActorLocation" }) do
        local pos = read_vector(Safe.try_call_method(actor, method))
        if pos ~= nil then return pos end
    end
    local root = Safe.try_get_property(actor, "RootComponent")
    if Safe.is_valid_object(root) then
        return read_vector(Safe.try_call_method(root, "GetComponentLocation") or Safe.try_call_method(root, "K2_GetComponentLocation"))
    end
    return nil
end

local function actor_rotation(actor)
    for _, method in ipairs({ "GetActorRotation", "K2_GetActorRotation" }) do
        local rot = Safe.try_call_method(actor, method)
        if type(rot) == "table" or type(rot) == "userdata" then
            local ok, yaw = pcall(function() return rot.Yaw or rot.yaw or rot.Z or rot.z end)
            if ok and tonumber(yaw) ~= nil then return tonumber(yaw) end
        end
    end
    return 0
end

local function candidate_to_structure(candidate)
    return {
        id = "scan:" .. tostring(candidate.name or "") .. ":" .. tostring(math.floor(candidate.x or 0)) .. ":" .. tostring(math.floor(candidate.y or 0)),
        type = candidate.type or "unknown",
        source = "scanner",
        x = candidate.x,
        y = candidate.y,
        z = candidate.z or 0,
        width = candidate.width or 120,
        height = candidate.height or 120,
        rotation = candidate.rotation or 0,
        colorKey = Classifier.color_key_for_type(candidate.type),
        discoveredOnly = true,
        label = candidate.name
    }
end

function Scanner.scan_nearby_structures(playerState, radius)
    candidates = {}
    lastStats = { candidates = 0, accepted = 0 }
    if type(playerState) ~= "table" or type(playerState.position) ~= "table" or type(FindAllOf) ~= "function" then
        return {}
    end
    local actors = FindAllOf("Actor")
    if type(actors) ~= "table" then
        return {}
    end
    local limit = tonumber(MapConfig.mapLayers.scanLimit or 1200) or 1200
    local keep = tonumber(MapConfig.mapLayers.scanKeepLimit or 80) or 80
    local r = tonumber(radius or MapConfig.mapLayers.scanRadius or 14000) or 14000
    local accepted = {}
    for i, actor in ipairs(actors) do
        if i > limit or #accepted >= keep then break end
        if Safe.is_valid_object(actor) then
            local name, cls = object_name(actor), class_name(actor)
            if contains_keyword(name, cls) and not Classifier.should_ignore_candidate(name, cls) then
                lastStats.candidates = lastStats.candidates + 1
                local pos = actor_location(actor)
                local structureType = Classifier.classify(name, cls)
                local near = pos ~= nil and MapMath.world_distance_2d(playerState.position, pos) <= r
                local candidate = {
                    name = name,
                    className = cls,
                    fullName = name,
                    x = pos and pos.x or nil,
                    y = pos and pos.y or nil,
                    z = pos and pos.z or 0,
                    rotation = actor_rotation(actor),
                    type = structureType or "unknown",
                    near = near
                }
                table.insert(candidates, candidate)
                if near and candidate.x ~= nil and candidate.y ~= nil and structureType ~= nil then
                    table.insert(accepted, candidate_to_structure(candidate))
                    lastStats.accepted = lastStats.accepted + 1
                end
                if MapConfig.mapLayers.debugStructureScan == true then
                    Log.info(string.format("structure candidate type=%s near=%s name=%s class=%s", tostring(candidate.type), tostring(near), tostring(name), tostring(cls)))
                end
            end
        end
    end
    Log.info("Structure scan candidates=" .. tostring(lastStats.candidates) .. " accepted=" .. tostring(lastStats.accepted))
    return accepted
end

function Scanner.scan_all_candidates(limit)
    return Scanner.scan_nearby_structures({ position = { x = 0, y = 0, z = 0 } }, tonumber(limit) or 0)
end

function Scanner.get_candidates()
    return candidates
end

function Scanner.clear_candidates()
    candidates = {}
    lastStats = { candidates = 0, accepted = 0 }
end

function Scanner.get_stats()
    return lastStats
end

return Scanner
