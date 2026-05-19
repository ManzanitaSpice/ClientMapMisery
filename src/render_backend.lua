local Log = require("log")

local RenderBackend = {}

local state = {
    active = "fallback_log",
    canvas = {
        hookRegistered = false,
        drawCalls = 0,
        unavailable = false,
        lastDrawAt = 0
    },
    umg = {
        candidate = nil,
        hooksRegistered = 0,
        hookCalls = 0,
        tickCalls = 0,
        paintCalls = 0,
        constructCalls = 0,
        available = false
    },
    lastReportAt = 0
}

function RenderBackend.mark_canvas_hook_registered()
    state.canvas.hookRegistered = true
end

function RenderBackend.mark_canvas_draw_call()
    state.canvas.drawCalls = state.canvas.drawCalls + 1
    state.canvas.lastDrawAt = os.clock()
    state.canvas.unavailable = false
    if state.active ~= "canvas" then
        state.active = "canvas"
        Log.info("Render backend switched to canvas")
    end
end

function RenderBackend.mark_canvas_unavailable(reason)
    state.canvas.unavailable = true
    if state.active == "canvas" then
        state.active = "fallback_log"
    end
    Log.warn("CanvasRenderer unavailable: " .. tostring(reason or "no draw calls"))
end

function RenderBackend.set_umg_candidate(candidate)
    state.umg.candidate = candidate
    if candidate ~= nil then
        state.umg.available = true
    end
end

function RenderBackend.mark_widget_hook_registered()
    state.umg.hooksRegistered = state.umg.hooksRegistered + 1
    state.umg.available = true
end

function RenderBackend.mark_widget_hook_call(kind)
    state.umg.hookCalls = state.umg.hookCalls + 1
    if kind == "tick" or kind == "NativeTick" or kind == "Tick" then
        state.umg.tickCalls = state.umg.tickCalls + 1
    elseif kind == "paint" or kind == "NativePaint" or kind == "Paint" or kind == "OnPaint" then
        state.umg.paintCalls = state.umg.paintCalls + 1
    elseif kind == "construct" or kind == "Construct" or kind == "OnInitialized" then
        state.umg.constructCalls = state.umg.constructCalls + 1
    end
    if state.canvas.drawCalls <= 0 and state.active ~= "umg_existing_widget" then
        state.active = "umg_existing_widget"
        Log.info("Render backend switched to umg_existing_widget")
    end
end

function RenderBackend.detect_available_backend()
    if state.canvas.drawCalls > 0 and not state.canvas.unavailable then
        state.active = "canvas"
    elseif state.umg.hookCalls > 0 or state.umg.candidate ~= nil then
        state.active = "umg_existing_widget"
    else
        state.active = "fallback_log"
    end
    return state.active
end

function RenderBackend.get_active_backend()
    return state.active
end

function RenderBackend.set_active_backend(name)
    if name == "canvas" or name == "umg_existing_widget" or name == "fallback_log" then
        state.active = name
        Log.info("Render backend forced to " .. tostring(name))
        return true
    end
    Log.warn("unknown render backend: " .. tostring(name))
    return false
end

function RenderBackend.can_render_visual()
    return state.active == "canvas" or state.active == "umg_existing_widget"
end

function RenderBackend.get_status()
    return state
end

function RenderBackend.report_status()
    RenderBackend.detect_available_backend()
    local candidateName = "none"
    if state.umg.candidate ~= nil then
        candidateName = tostring(state.umg.candidate.name or state.umg.candidate.className or "candidate")
    end
    Log.info(string.format(
        "Backend: active=%s canvasHook=%s canvasCalls=%d canvasUnavailable=%s umgCandidate=%s umgHooks=%d umgCalls=%d tick=%d paint=%d construct=%d",
        tostring(state.active),
        tostring(state.canvas.hookRegistered),
        tonumber(state.canvas.drawCalls or 0) or 0,
        tostring(state.canvas.unavailable),
        candidateName,
        tonumber(state.umg.hooksRegistered or 0) or 0,
        tonumber(state.umg.hookCalls or 0) or 0,
        tonumber(state.umg.tickCalls or 0) or 0,
        tonumber(state.umg.paintCalls or 0) or 0,
        tonumber(state.umg.constructCalls or 0) or 0
    ))
    return state
end

return RenderBackend
