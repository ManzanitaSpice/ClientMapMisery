local Safe = require("safe")
local Log = require("log")

local EnvironmentScanner = {}

local lastScanAt = -999
local lastObjects = {}

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function name_of(object)
    local ok, value = pcall(function()
        if object ~= nil and object.GetFullName ~= nil then
            return object:GetFullName()
        end
        if object ~= nil and object.GetName ~= nil then
            return object:GetName()
        end
        return tostring(object)
    end)
    if ok and value ~= nil then
        return tostring(value)
    end
    return tostring(object)
end

local function class_of(object)
    local ok, classObject = pcall(function()
        if object ~= nil and object.GetClass ~= nil then
            return object:GetClass()
        end
        return object and object.Class
    end)
    if ok and classObject ~= nil then
        return name_of(classObject)
    end
    return "unknown"
end

local function normalize_vector(value)
    if type(value) ~= "table" and type(value) ~= "userdata" then
        return nil
    end
    local function read(field)
        local ok, result = pcall(function()
            return value[field]
        end)
        if ok and result ~= nil then
            if type(result) == "table" or type(result) == "userdata" then
                local okGet, inner = pcall(function()
                    if result.Get ~= nil then return result:Get() end
                    if result.get ~= nil then return result:get() end
                    return result
                end)
                if okGet then
                    result = inner
                end
            end
            return tonumber(result)
        end
        return nil
    end
    local x = read("X") or read("x")
    local y = read("Y") or read("y")
    local z = read("Z") or read("z")
    if x ~= nil and y ~= nil then
        return { x = x, y = y, z = z or 0 }
    end
    return nil
end

local function actor_location(actor)
    local methods = { "K2_GetActorLocation", "GetActorLocation" }
    for _, method in ipairs(methods) do
        local value = Safe.try_call_method(actor, method)
        local pos = normalize_vector(value)
        if pos ~= nil then
            return pos
        end
    end
    local root = Safe.try_get_property(actor, "RootComponent")
    if Safe.is_valid_object(root) then
        local pos = normalize_vector(Safe.try_call_method(root, "K2_GetComponentLocation") or Safe.try_call_method(root, "GetComponentLocation"))
        if pos ~= nil then
            return pos
        end
    end
    return nil
end

local function classify(name, className)
    local text = lower(name .. " " .. className)
    if text:find("wall", 1, true) or text:find("fence", 1, true) or text:find("barrier", 1, true) then
        return "wall"
    end
    if text:find("floor", 1, true) or text:find("ground", 1, true) or text:find("landscape", 1, true) or text:find("terrain", 1, true) then
        return "floor"
    end
    if text:find("road", 1, true) or text:find("street", 1, true) or text:find("path", 1, true) then
        return "path"
    end
    if text:find("building", 1, true) or text:find("house", 1, true) or text:find("structure", 1, true) or text:find("room", 1, true) then
        return "structure"
    end
    if text:find("door", 1, true) or text:find("window", 1, true) then
        return "opening"
    end
    if text:find("staticmeshactor", 1, true) or text:find("static mesh actor", 1, true) then
        return "structure"
    end
    if text:find("rock", 1, true) or text:find("tree", 1, true) or text:find("staticmesh", 1, true) or text:find("prop", 1, true) or text:find("mesh", 1, true) then
        return "object"
    end
    return nil
end

local function distance2(a, b)
    local dx = (tonumber(a.x) or 0) - (tonumber(b.x) or 0)
    local dy = (tonumber(a.y) or 0) - (tonumber(b.y) or 0)
    return dx * dx + dy * dy
end

function EnvironmentScanner.get_nearby(playerState, radius)
    local playerPos = playerState and playerState.position
    if type(playerPos) ~= "table" or type(FindAllOf) ~= "function" then
        return lastObjects
    end
    local now = os.clock()
    if now - lastScanAt < 1.0 then
        return lastObjects
    end
    lastScanAt = now

    local results = {}
    local maxRead = 10000
    local maxKeep = 420
    local radius2 = (tonumber(radius) or 24000) ^ 2

    local ok, err = pcall(function()
        local actors = FindAllOf("Actor")
        if type(actors) ~= "table" then
            return
        end
        local readCount = 0
        for _, actor in ipairs(actors) do
            readCount = readCount + 1
            if readCount > maxRead or #results >= maxKeep then
                break
            end
            if Safe.is_valid_object(actor) then
                local name = name_of(actor)
                local className = class_of(actor)
                local kind = classify(name, className)
                local pos = actor_location(actor)
                if pos ~= nil and distance2(pos, playerPos) <= radius2 then
                    if kind == nil then
                        kind = "structure"
                    end
                    if kind ~= nil then
                        table.insert(results, {
                            kind = kind,
                            name = name,
                            x = pos.x,
                            y = pos.y,
                            z = pos.z
                        })
                    end
                end
            end
        end
    end)

    if ok then
        lastObjects = results
    else
        Log.debug("environment scan failed: " .. tostring(err))
    end
    return lastObjects
end

return EnvironmentScanner
