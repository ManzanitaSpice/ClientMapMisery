local Log = require("log")

local MapState = {}
local open = false

function MapState.is_open()
    return open == true
end

function MapState.open()
    if not open then
        open = true
        Log.info("map state opened")
    else
        Log.debug("map state already open")
    end
    return open
end

function MapState.close()
    if open then
        open = false
        Log.info("map state closed")
    else
        Log.debug("map state already closed")
    end
    return open
end

function MapState.toggle()
    if open then
        return MapState.close()
    end
    return MapState.open()
end

return MapState
