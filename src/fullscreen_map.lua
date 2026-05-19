-- Deprecated/disabled: ClientMap is minimap-only.
-- This compatibility module intentionally does not register input, render, zoom,
-- pan, or mutate minimap state.
local FullscreenMap = {}

function FullscreenMap.is_open()
    return false
end

function FullscreenMap.toggle()
    return false
end

function FullscreenMap.zoom_in()
    return 1.0
end

function FullscreenMap.zoom_out()
    return 1.0
end

function FullscreenMap.center_on_player()
    return false
end

function FullscreenMap.toggle_grid()
    return false
end

function FullscreenMap.render()
    return false
end

function FullscreenMap.get_state()
    return { open = false, enabled = false }
end

return FullscreenMap
