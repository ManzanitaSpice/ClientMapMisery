local Fog = require("fog_of_war")
local MapMath = require("map_math")

local MarkerRenderer = {}

function MarkerRenderer.build_marker_draw_list(markers, playerState, explorationState)
    local list = {}
    for _, marker in ipairs(markers or {}) do
        local visible, reason = Fog.should_show_marker(marker, playerState, explorationState)
        local distance = math.huge
        if type(playerState) == "table" and type(playerState.position) == "table" then
            distance = MapMath.world_distance_2d({ x = marker.x, y = marker.y }, playerState.position)
        end
        table.insert(list, {
            id = marker.id,
            slot = marker.slot,
            label = marker.label,
            kind = marker.kind or "manual",
            color = marker.color or "",
            x = marker.x,
            y = marker.y,
            z = marker.z,
            visible = visible,
            visibleReason = reason,
            distanceToPlayer = distance
        })
    end
    return list
end

return MarkerRenderer
