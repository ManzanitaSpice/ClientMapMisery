local Log = require("log")
local Safe = require("safe")
local okConfig, Config = pcall(require, "config")
if not okConfig or type(Config) ~= "table" then
    Config = {}
end

local ScreenNotify = {}
local helpers = nil
local kismetSystemLibrary = nil
local lastFailureLog = 0

local function load_helpers()
    if helpers ~= nil then
        return helpers
    end
    local ok, result = pcall(require, "UEHelpers")
    if ok and type(result) == "table" then
        helpers = result
        return helpers
    end
    return nil
end

local function unwrap(value)
    if value ~= nil and (type(value) == "userdata" or type(value) == "table") then
        local ok, inner = pcall(function()
            if value.get ~= nil then
                return value:get()
            end
            if value.Get ~= nil then
                return value:Get()
            end
            return value
        end)
        if ok and inner ~= nil then
            return inner
        end
    end
    return value
end

local function get_kismet_system_library()
    if Safe.is_valid_object(kismetSystemLibrary) then
        return kismetSystemLibrary
    end

    local uehelpers = load_helpers()
    if uehelpers ~= nil and type(uehelpers.GetKismetSystemLibrary) == "function" then
        kismetSystemLibrary = Safe.safe_call("UEHelpers.GetKismetSystemLibrary", function()
            return uehelpers.GetKismetSystemLibrary()
        end)
    end

    if not Safe.is_valid_object(kismetSystemLibrary) and type(StaticFindObject) == "function" then
        kismetSystemLibrary = Safe.safe_call("StaticFindObject KismetSystemLibrary", function()
            return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        end)
    end

    return kismetSystemLibrary
end

local function get_world_context()
    local uehelpers = load_helpers()
    if uehelpers ~= nil and type(uehelpers.GetPlayerController) == "function" then
        local controller = Safe.safe_call("UEHelpers.GetPlayerController for screen notify", function()
            return uehelpers.GetPlayerController()
        end)
        controller = unwrap(controller)
        if Safe.is_valid_object(controller) then
            local pawn = Safe.try_get_property(controller, "Pawn") or Safe.try_call_method(controller, "GetPawn")
            if Safe.is_valid_object(pawn) then
                return pawn
            end
            return controller
        end
    end

    if type(FindFirstOf) == "function" then
        local world = Safe.safe_call("FindFirstOf World for screen notify", function()
            return FindFirstOf("World")
        end)
        if Safe.is_valid_object(world) then
            return world
        end
    end

    return nil
end

local function clientmap_fname()
    if type(FName) == "function" then
        local ok, value = pcall(function()
            return FName("ClientMap")
        end)
        if ok then
            return value
        end
    end
    return "ClientMap"
end

local function should_log_failure()
    local now = os.clock()
    if now - lastFailureLog > 10 then
        lastFailureLog = now
        return true
    end
    return false
end

function ScreenNotify.show(message, duration)
    local text = "[ClientMap] " .. tostring(message or "")
    if Config.enableScreenNotify ~= true then
        Log.info(text)
        return false
    end
    local library = get_kismet_system_library()
    local context = get_world_context()

    if not Safe.is_valid_object(library) or not Safe.is_valid_object(context) then
        if should_log_failure() then
            Log.warn("screen notify unavailable: KismetSystemLibrary or world context not ready")
        end
        Log.info(text)
        return false
    end

    local color = { R = 0.0, G = 0.9, B = 1.0, A = 1.0 }
    local seconds = tonumber(duration or 4.0) or 4.0
    local attempts = {
        function()
            return library:PrintString(context, text, true, true, color, seconds)
        end,
        function()
            return library:PrintString(context, text, true, false, color, seconds)
        end,
        function()
            return library:PrintString(context, text, true, true, color, seconds, clientmap_fname())
        end
    }

    for _, attempt in ipairs(attempts) do
        local ok = pcall(attempt)
        if ok then
            return true
        end
    end

    if should_log_failure() then
        Log.warn("screen notify PrintString failed; falling back to UE4SS log only")
    end
    Log.info(text)
    return false
end

return ScreenNotify
