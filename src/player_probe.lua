local Log = require("log")
local Safe = require("safe")

local PlayerProbe = {}

local function normalize_vector(value, source)
    if value == nil then
        return nil
    end

    if type(value) == "table" or type(value) == "userdata" then
        local function read_field(fieldName)
            local ok, fieldValue = pcall(function()
                return value[fieldName]
            end)
            if ok and fieldValue ~= nil then
                return fieldValue
            end
            return nil
        end

        local x = read_field("X") or read_field("x")
        local y = read_field("Y") or read_field("y")
        local z = read_field("Z") or read_field("z")

        if type(x) == "userdata" or type(x) == "table" then
            local ok, inner = pcall(function() return x:Get() end)
            if ok then x = inner end
        end
        if type(y) == "userdata" or type(y) == "table" then
            local ok, inner = pcall(function() return y:Get() end)
            if ok then y = inner end
        end
        if type(z) == "userdata" or type(z) == "table" then
            local ok, inner = pcall(function() return z:Get() end)
            if ok then z = inner end
        end

        if tonumber(x) ~= nil and tonumber(y) ~= nil and tonumber(z) ~= nil then
            return {
                x = tonumber(x),
                y = tonumber(y),
                z = tonumber(z),
                source = source
            }
        end
    end

    return nil
end

local function normalize_rotation(value)
    if value == nil or (type(value) ~= "table" and type(value) ~= "userdata") then
        return nil
    end
    local function read(fieldName)
        local ok, fieldValue = pcall(function()
            return value[fieldName]
        end)
        if not ok or fieldValue == nil then
            return nil
        end
        if type(fieldValue) == "userdata" or type(fieldValue) == "table" then
            local okGet, inner = pcall(function()
                if fieldValue.Get ~= nil then return fieldValue:Get() end
                if fieldValue.get ~= nil then return fieldValue:get() end
                return fieldValue
            end)
            if okGet then
                fieldValue = inner
            end
        end
        return tonumber(fieldValue)
    end
    local yaw = read("Yaw") or read("yaw") or read("Z") or read("z")
    if yaw == nil then
        return nil
    end
    return yaw
end

local function actor_heading(actor)
    if not Safe.is_valid_object(actor) then
        return nil
    end
    local methods = {
        "GetControlRotation",
        "K2_GetActorRotation",
        "GetActorRotation",
        "GetComponentRotation"
    }
    for _, methodName in ipairs(methods) do
        local heading = normalize_rotation(Safe.try_call_method(actor, methodName))
        if heading ~= nil then
            return heading
        end
    end
    local properties = {
        "ControlRotation",
        "ActorRotation",
        "RelativeRotation",
        "Rotation"
    }
    for _, propertyName in ipairs(properties) do
        local heading = normalize_rotation(Safe.try_get_property(actor, propertyName))
        if heading ~= nil then
            return heading
        end
    end
    return nil
end

local function try_camera_manager_location(controller, source)
    if not Safe.is_valid_object(controller) then
        return nil
    end

    local cameraManager = Safe.try_get_property(controller, "PlayerCameraManager")
    if not Safe.is_valid_object(cameraManager) then
        cameraManager = Safe.try_call_method(controller, "GetPlayerCameraManager")
    end

    if not Safe.is_valid_object(cameraManager) then
        return nil
    end

    local methods = {
        "GetCameraLocation",
        "K2_GetActorLocation",
        "GetActorLocation"
    }

    for _, methodName in ipairs(methods) do
        local value = Safe.try_call_method(cameraManager, methodName)
        local pos = normalize_vector(value, source .. ".PlayerCameraManager." .. methodName)
        if pos ~= nil then
            return pos
        end
    end

    return nil
end

local function try_require_uehelpers()
    local ok, helpers = pcall(require, "UEHelpers")
    if ok and type(helpers) == "table" then
        return helpers
    end
    return nil
end

local function add_candidate(candidates, value, source)
    if Safe.is_valid_object(value) then
        table.insert(candidates, { object = value, source = source })
    end
end

local function find_player_controller_candidates()
    local candidates = {}

    local helpers = try_require_uehelpers()
    if helpers ~= nil then
        local helperMethods = {
            "GetPlayerController",
            "GetFirstPlayerController",
            "GetLocalPlayerController"
        }

        for _, methodName in ipairs(helperMethods) do
            local controller = Safe.safe_call("UEHelpers." .. methodName, function()
                local method = helpers[methodName]
                if type(method) == "function" then
                    return method()
                end
                return nil
            end)
            add_candidate(candidates, controller, "UEHelpers." .. methodName)
        end
    end

    local globalMethods = {
        "GetPlayerController",
        "GetFirstPlayerController",
        "GetLocalPlayerController"
    }

    for _, methodName in ipairs(globalMethods) do
        local controller = Safe.safe_call("global " .. methodName, function()
            local method = _G[methodName]
            if type(method) == "function" then
                return method()
            end
            return nil
        end)
        add_candidate(candidates, controller, "global." .. methodName)
    end

    local found = Safe.safe_call("FindFirstOf PlayerController", function()
        if type(FindFirstOf) == "function" then
            return FindFirstOf("PlayerController")
        end
        return nil
    end)
    add_candidate(candidates, found, "FindFirstOf(PlayerController)")

    return candidates
end

local function actor_location(actor, source)
    if not Safe.is_valid_object(actor) then
        return nil
    end
    local actorName = Safe.try_get_name(actor) or "unknown actor"

    local methods = {
        "GetActorLocation",
        "K2_GetActorLocation",
        "GetComponentLocation"
    }

    for _, methodName in ipairs(methods) do
        local value = Safe.try_call_method(actor, methodName)
        local pos = normalize_vector(value, source .. "." .. methodName)
        if pos ~= nil then
            pos.actorName = actorName
            return pos
        end
    end

    local properties = {
        "ActorLocation",
        "Location",
        "K2Node_ComponentBoundEvent_Location",
        "RelativeLocation"
    }

    for _, propertyName in ipairs(properties) do
        local value = Safe.try_get_property(actor, propertyName)
        local pos = normalize_vector(value, source .. "." .. propertyName)
        if pos ~= nil then
            pos.actorName = actorName
            return pos
        end
    end

    return nil
end

local function component_location_from_actor(actor, source)
    if not Safe.is_valid_object(actor) then
        return nil
    end
    local actorName = Safe.try_get_name(actor) or "unknown actor"

    local components = {
        { value = Safe.try_get_property(actor, "RootComponent"), source = source .. ".RootComponent" },
        { value = Safe.try_get_property(actor, "CapsuleComponent"), source = source .. ".CapsuleComponent" },
        { value = Safe.try_get_property(actor, "Mesh"), source = source .. ".Mesh" }
    }

    for _, component in ipairs(components) do
        if Safe.is_valid_object(component.value) then
            local pos = actor_location(component.value, component.source)
            if pos ~= nil then
                pos.actorName = actorName
                return pos
            end
        end
    end

    return nil
end

local function pawn_candidates_from_controller(controller, source)
    local candidates = {}
    add_candidate(candidates, Safe.try_call_method(controller, "GetPawn"), source .. ".GetPawn")
    add_candidate(candidates, Safe.try_call_method(controller, "K2_GetPawn"), source .. ".K2_GetPawn")
    add_candidate(candidates, Safe.try_get_property(controller, "Pawn"), source .. ".Pawn")
    add_candidate(candidates, Safe.try_get_property(controller, "AcknowledgedPawn"), source .. ".AcknowledgedPawn")
    add_candidate(candidates, Safe.try_get_property(controller, "Character"), source .. ".Character")
    return candidates
end

function PlayerProbe.get_local_player_position()
    local controllers = find_player_controller_candidates()

    for _, candidate in ipairs(controllers) do
        local controller = candidate.object
        local controllerName = Safe.try_get_name(controller) or "unknown controller"
        Log.debug("checking controller candidate: " .. tostring(controllerName) .. " via " .. tostring(candidate.source))

        local pawns = pawn_candidates_from_controller(controller, candidate.source)
        for _, pawnCandidate in ipairs(pawns) do
            local pawn = pawnCandidate.object
            local pawnName = Safe.try_get_name(pawn) or "unknown pawn"
            Log.debug("checking pawn candidate: " .. tostring(pawnName) .. " via " .. tostring(pawnCandidate.source))

            local pawnPos = actor_location(pawn, pawnCandidate.source)
            if pawnPos ~= nil then
                pawnPos.heading = actor_heading(pawn) or actor_heading(controller) or 0
                return pawnPos
            end

            local componentPos = component_location_from_actor(pawn, pawnCandidate.source)
            if componentPos ~= nil then
                componentPos.heading = actor_heading(pawn) or actor_heading(controller) or 0
                return componentPos
            end
        end

        local cameraPos = try_camera_manager_location(controller, candidate.source)
        if cameraPos ~= nil then
            cameraPos.actorName = controllerName
            cameraPos.heading = actor_heading(controller) or 0
            return cameraPos
        end

        local controllerPos = actor_location(controller, candidate.source)
        if controllerPos ~= nil then
            controllerPos.heading = actor_heading(controller) or 0
            return controllerPos
        end
    end

    Log.warn("local player position not found yet; waiting for a valid loaded save/player")
    return nil
end

function PlayerProbe.debug_print_player_position()
    local pos = PlayerProbe.get_local_player_position()
    if pos == nil then
        Log.warn("player position unavailable")
        return nil
    end

    Log.info(string.format("player position X=%.2f Y=%.2f Z=%.2f source=%s", pos.x, pos.y, pos.z, tostring(pos.source)))
    return pos
end

return PlayerProbe
