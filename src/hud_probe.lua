local Log = require("log")
local Safe = require("safe")
local RenderBackend = require("render_backend")

local HudProbe = {}
local state = {
    hookRegistered = false,
    hookName = nil,
    canvasCalls = 0,
    startedAt = os.clock(),
    lastReportAt = 0,
    markedUnavailable = false
}

local function unwrap(value)
    if value ~= nil and (type(value) == "userdata" or type(value) == "table") then
        local ok, inner = pcall(function()
            if value.get ~= nil then return value:get() end
            if value.Get ~= nil then return value:Get() end
            return value
        end)
        if ok and inner ~= nil then return inner end
    end
    return value
end

local function name_of(object)
    object = unwrap(object)
    if object == nil then return "nil" end
    local attempts = {
        function() return object:GetFullName() end,
        function() return object:GetName() end,
        function() return tostring(object) end
    }
    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then return tostring(value) end
    end
    return tostring(object)
end

local function get_player_controller()
    local ok, helpers = pcall(require, "UEHelpers")
    if ok and type(helpers) == "table" and type(helpers.GetPlayerController) == "function" then
        return Safe.safe_call("HUD probe GetPlayerController", function()
            return helpers.GetPlayerController()
        end)
    end
    return nil
end

function HudProbe.get_hud()
    local controller = get_player_controller()
    if not Safe.is_valid_object(controller) then
        return nil, controller
    end
    local hud = Safe.try_get_property(controller, "MyHUD")
        or Safe.try_get_property(controller, "HUD")
        or Safe.try_call_method(controller, "GetHUD")
    return hud, controller
end

function HudProbe.register_canvas_counter()
    if state.hookRegistered then
        return true
    end
    if type(RegisterHook) ~= "function" then
        Log.warn("HUD probe cannot register hooks: RegisterHook missing")
        return false
    end

    local hooks = {
        "/Script/Engine.HUD:ReceiveDrawHUD",
        "/Script/Engine.HUD:DrawHUD",
        "/Script/Engine.GameViewportClient:PostRender"
    }

    for _, hookName in ipairs(hooks) do
        local ok, err = pcall(function()
            RegisterHook(hookName, function()
                state.canvasCalls = state.canvasCalls + 1
                RenderBackend.mark_canvas_draw_call()
                if state.canvasCalls <= 5 then
                    Log.info("HUD probe canvas call #" .. tostring(state.canvasCalls) .. " via " .. tostring(hookName))
                end
            end)
        end)
        if ok then
            state.hookRegistered = true
            state.hookName = hookName
            RenderBackend.mark_canvas_hook_registered()
            Log.info("HUD probe canvas hook registered: " .. tostring(hookName))
            return true
        else
            Log.debug("HUD probe hook failed for " .. tostring(hookName) .. ": " .. tostring(err))
        end
    end

    Log.warn("HUD probe could not register any Canvas/HUD hook")
    return false
end

function HudProbe.probe()
    local hud, controller = HudProbe.get_hud()
    local receiveExists = false
    if Safe.is_valid_object(hud) then
        receiveExists = Safe.try_get_property(hud, "ReceiveDrawHUD") ~= nil or Safe.try_get_property(hud, "DrawHUD") ~= nil
    end
    Log.info("HUD probe: PlayerController = " .. name_of(controller))
    Log.info("HUD probe: HUD found = " .. name_of(hud))
    Log.info("HUD probe: ReceiveDrawHUD exists = " .. tostring(receiveExists))
    Log.info("HUD probe: Canvas calls = " .. tostring(state.canvasCalls) .. "/" .. tostring(state.hookRegistered and state.hookName or "no-hook"))
    return state
end

function HudProbe.tick_check()
    local elapsed = os.clock() - state.startedAt
    if state.hookRegistered and state.canvasCalls <= 0 and elapsed >= 12 and not state.markedUnavailable then
        state.markedUnavailable = true
        RenderBackend.mark_canvas_unavailable("ReceiveDrawHUD/PostRender hooks registered but no draw calls after startup checks")
        Log.warn("HUD probe: Canvas calls remain 0; MISERY likely renders UI through UMG/Slate instead of Canvas HUD")
    end
end

function HudProbe.get_status()
    return state
end

return HudProbe
