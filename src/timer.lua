local Log = require("log")

local Timer = {}

local defaultCycleSeconds = 21 * 60

local state = {
    label = "Emission / nuclear blast",
    status = "predicting",
    source = "cycle_predictor",
    eventName = "Nuclear blast",
    detail = "Ciclo estimado; pulsa NUM * cuando caiga para sincronizar",
    durationSeconds = defaultCycleSeconds,
    remainingSeconds = defaultCycleSeconds,
    cycleSeconds = defaultCycleSeconds,
    running = true,
    paused = false,
    loop = true,
    inputText = "",
    completedCount = 0,
    confidence = 25,
    candidateCount = 0,
    lastObservedAgo = -1,
    lastBlastAt = nil,
    startedAt = os.clock()
}

local function now()
    return os.clock()
end

local function clamp_cycle(seconds)
    seconds = tonumber(seconds) or defaultCycleSeconds
    return math.max(60, math.min(6 * 60 * 60, math.floor(seconds)))
end

local function format_minutes(seconds)
    return tostring(math.floor((tonumber(seconds) or 0) / 60)) .. " min"
end

local function set_cycle(seconds, reason)
    state.cycleSeconds = clamp_cycle(seconds)
    state.durationSeconds = state.cycleSeconds
    if state.remainingSeconds <= 0 or state.remainingSeconds > state.cycleSeconds then
        state.remainingSeconds = state.cycleSeconds
    end
    state.detail = "Ciclo " .. format_minutes(state.cycleSeconds) .. " (" .. tostring(reason or "ajustado") .. ")"
    Log.info("emission predictor cycle=" .. tostring(state.cycleSeconds) .. " reason=" .. tostring(reason or "manual"))
end

local function restart_from_blast(reason)
    local current = now()
    if state.lastBlastAt ~= nil then
        local measured = current - state.lastBlastAt
        if measured >= 60 and measured <= 6 * 60 * 60 then
            set_cycle(measured, "aprendido")
            state.confidence = math.min(90, math.max(state.confidence + 20, 55))
        end
    else
        state.confidence = math.max(state.confidence, 45)
    end

    state.lastBlastAt = current
    state.startedAt = current
    state.remainingSeconds = state.cycleSeconds
    state.running = true
    state.paused = false
    state.status = "synced"
    state.source = "manual_sync"
    state.detail = "Sincronizado con la ultima caida"
    state.completedCount = state.completedCount + 1
    Log.info("emission predictor synced reason=" .. tostring(reason or "manual"))
end

function Timer.start()
    state.running = true
    state.paused = false
    state.status = "predicting"
    state.detail = "Prediccion activa"
end

function Timer.pause()
    state.running = false
    state.paused = true
    state.status = "paused"
    state.detail = "Prediccion pausada"
end

function Timer.cancel()
    state.startedAt = now()
    state.remainingSeconds = state.cycleSeconds
    state.running = true
    state.paused = false
    state.status = "predicting"
    state.source = "cycle_predictor"
    state.detail = "Ciclo reiniciado"
    state.confidence = 25
end

function Timer.toggle_loop()
    restart_from_blast("numpad_multiply")
end

function Timer.input_digit()
    return false
end

function Timer.adjust_cycle_minutes(deltaMinutes)
    local delta = math.floor(tonumber(deltaMinutes or 0) or 0) * 60
    set_cycle(state.cycleSeconds + delta, delta >= 0 and "sumado" or "restado")
    return state.cycleSeconds
end

function Timer.record_blast(reason)
    restart_from_blast(reason or "event")
end

function Timer.update(deltaTime)
    if state.running ~= true then
        return false
    end

    local dt = tonumber(deltaTime or 0) or 0
    if dt <= 0 then
        return false
    end

    state.remainingSeconds = state.remainingSeconds - dt
    if state.remainingSeconds <= 0 then
        state.remainingSeconds = state.cycleSeconds
        state.completedCount = state.completedCount + 1
        state.status = "looped"
        state.source = "cycle_predictor"
        state.detail = "Ciclo reiniciado por estimacion"
        if state.confidence > 15 and state.lastBlastAt == nil then
            state.confidence = state.confidence - 5
        end
        return true
    end

    if state.status == "looped" or state.status == "synced" then
        state.status = state.lastBlastAt ~= nil and "synced" or "predicting"
    end
    return true
end

function Timer.get_state()
    return {
        label = state.label,
        status = state.status,
        source = state.source,
        eventName = state.eventName,
        detail = state.detail,
        durationSeconds = state.durationSeconds,
        remainingSeconds = math.max(0, state.remainingSeconds or 0),
        cycleSeconds = state.cycleSeconds,
        running = state.running,
        paused = state.paused,
        loop = state.loop,
        inputText = state.inputText,
        completedCount = state.completedCount,
        confidence = state.confidence,
        candidateCount = state.candidateCount,
        lastObservedAgo = state.lastBlastAt ~= nil and math.max(0, now() - state.lastBlastAt) or -1
    }
end

return Timer
