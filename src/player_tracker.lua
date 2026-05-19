local PlayerProbe = require("player_probe")
local Log = require("log")

local Tracker = {}
local lastState = nil

function Tracker.update()
    local position = PlayerProbe.get_local_player_position()
    if position == nil then
        return nil
    end

    lastState = {
        position = position,
        heading = position.heading or 0,
        valid = true,
        updatedAt = os.clock(),
        source = position.source
    }
    return lastState
end

function Tracker.get_state()
    if lastState ~= nil then
        return lastState
    end
    return Tracker.update()
end

function Tracker.get_player_state()
    return Tracker.update()
end

function Tracker.debug_print()
    local state = Tracker.update()
    if state == nil then
        Log.warn("player tracker: position unavailable")
        return nil
    end
    Log.info(string.format("player position X=%.2f Y=%.2f Z=%.2f source=%s",
        state.position.x,
        state.position.y,
        state.position.z,
        tostring(state.source)))
    return state
end

return Tracker
