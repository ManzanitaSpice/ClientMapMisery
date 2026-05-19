local MapMath = {}

local function as_number(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback
    end
    return n
end

function MapMath.cell_key(cellX, cellY)
    return tostring(math.floor(as_number(cellX, 0))) .. "," .. tostring(math.floor(as_number(cellY, 0)))
end

function MapMath.parse_cell_key(key)
    if type(key) ~= "string" then
        return nil, nil
    end
    local x, y = key:match("^%s*(-?%d+)%s*,%s*(-?%d+)%s*$")
    if x == nil or y == nil then
        return nil, nil
    end
    return tonumber(x), tonumber(y)
end

function MapMath.world_to_cell(position, cellSize)
    if type(position) ~= "table" then
        return nil, nil
    end
    local size = as_number(cellSize, 500.0)
    if size <= 0 then
        size = 500.0
    end
    local x = as_number(position.x or position.X, nil)
    local y = as_number(position.y or position.Y, nil)
    if x == nil or y == nil then
        return nil, nil
    end
    return math.floor(x / size), math.floor(y / size)
end

function MapMath.cell_to_world_center(cellX, cellY, cellSize)
    local size = as_number(cellSize, 500.0)
    return {
        x = (as_number(cellX, 0) + 0.5) * size,
        y = (as_number(cellY, 0) + 0.5) * size,
        z = 0
    }
end

function MapMath.world_distance_2d(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return math.huge
    end
    local ax = as_number(a.x or a.X, 0)
    local ay = as_number(a.y or a.Y, 0)
    local bx = as_number(b.x or b.X, 0)
    local by = as_number(b.y or b.Y, 0)
    local dx = ax - bx
    local dy = ay - by
    return math.sqrt(dx * dx + dy * dy)
end

function MapMath.normalize_degrees(value)
    local angle = as_number(value, 0) % 360
    if angle < 0 then
        angle = angle + 360
    end
    return angle
end

function MapMath.angle_delta_degrees(a, b)
    local delta = math.abs(MapMath.normalize_degrees(a) - MapMath.normalize_degrees(b)) % 360
    if delta > 180 then
        delta = 360 - delta
    end
    return delta
end

function MapMath.world_to_relative_player_space(playerPos, targetPos, zoom, playerYaw, rotateWithPlayer)
    if type(playerPos) ~= "table" or type(targetPos) ~= "table" then
        return { x = 0, y = 0 }
    end
    local dx = as_number(targetPos.x or targetPos.X, 0) - as_number(playerPos.x or playerPos.X, 0)
    local dy = as_number(targetPos.y or targetPos.Y, 0) - as_number(playerPos.y or playerPos.Y, 0)
    if rotateWithPlayer == true then
        local yaw = -MapMath.normalize_degrees(playerYaw or 0) * math.pi / 180.0
        local cosYaw = math.cos(yaw)
        local sinYaw = math.sin(yaw)
        dx, dy = (dx * cosYaw - dy * sinYaw), (dx * sinYaw + dy * cosYaw)
    end
    local z = as_number(zoom, 1.0)
    return { x = dx * z, y = dy * z }
end

function MapMath.project_to_minimap(playerPos, targetPos, minimapState, size)
    local s = as_number(size or (minimapState and minimapState.size), 220)
    local radius = as_number(minimapState and minimapState.viewRadius, 6000.0)
    local zoom = as_number(minimapState and minimapState.zoom, 1.0)
    local rel = MapMath.world_to_relative_player_space(
        playerPos,
        targetPos,
        1.0,
        minimapState and minimapState.playerYaw or 0,
        minimapState and minimapState.rotateWithPlayer == true
    )
    local scale = (s / 2) / math.max(radius, 1) * zoom
    return {
        x = (s / 2) + rel.x * scale,
        y = (s / 2) + rel.y * scale,
        scale = scale
    }
end

function MapMath.project_marker_to_minimap(playerPos, marker, minimapState, size)
    return MapMath.project_to_minimap(playerPos, marker, minimapState, size)
end

function MapMath.project_world_point_to_minimap(playerPos, point, minimapState, minimapSize)
    return MapMath.project_to_minimap(playerPos, point, minimapState, minimapSize)
end

function MapMath.rotate_rect_points(cx, cy, width, height, rotation)
    local hw, hh = as_number(width, 0) / 2, as_number(height, 0) / 2
    local rad = MapMath.normalize_degrees(rotation or 0) * math.pi / 180.0
    local cosR, sinR = math.cos(rad), math.sin(rad)
    local points = {}
    for _, p in ipairs({ { -hw, -hh }, { hw, -hh }, { hw, hh }, { -hw, hh } }) do
        table.insert(points, {
            x = cx + p[1] * cosR - p[2] * sinR,
            y = cy + p[1] * sinR + p[2] * cosR
        })
    end
    return points
end

function MapMath.world_rect_to_minimap_rect(playerPos, rect, yaw, zoom, rotateWithPlayer, minimapSize, viewRadius)
    local minimapState = {
        zoom = zoom or 1,
        playerYaw = yaw or 0,
        rotateWithPlayer = rotateWithPlayer == true,
        viewRadius = viewRadius or 6000
    }
    local projected = MapMath.project_to_minimap(playerPos, rect, minimapState, minimapSize)
    local scale = projected.scale or 1
    return {
        x = projected.x,
        y = projected.y,
        width = math.max(1, as_number(rect.width or rect.w, 80) * scale),
        height = math.max(1, as_number(rect.height or rect.h, 80) * scale),
        rotation = as_number(rect.rotation, 0) - (rotateWithPlayer and as_number(yaw, 0) or 0)
    }
end

function MapMath.is_rect_inside_minimap(rect, minimapSize)
    if type(rect) ~= "table" then return false end
    local size = as_number(minimapSize, 220)
    local hw, hh = as_number(rect.width, 0) / 2, as_number(rect.height, 0) / 2
    return rect.x + hw >= 0 and rect.x - hw <= size and rect.y + hh >= 0 and rect.y - hh <= size
end

function MapMath.is_rect_intersecting_explored_cells(rect, explorationState)
    if explorationState == nil or type(explorationState.is_world_position_explored) ~= "function" then
        return false
    end
    local hw, hh = as_number(rect.width or rect.w, 80) / 2, as_number(rect.height or rect.h, 80) / 2
    local points = {
        { x = rect.x, y = rect.y, z = rect.z or 0 },
        { x = rect.x - hw, y = rect.y - hh, z = rect.z or 0 },
        { x = rect.x + hw, y = rect.y - hh, z = rect.z or 0 },
        { x = rect.x - hw, y = rect.y + hh, z = rect.z or 0 },
        { x = rect.x + hw, y = rect.y + hh, z = rect.z or 0 }
    }
    for _, point in ipairs(points) do
        if explorationState.is_world_position_explored(point) == true then
            return true
        end
    end
    return false
end

function MapMath.is_cell_inside_radius(cellX, cellY, centerPosition, radius, cellSize)
    local center = MapMath.cell_to_world_center(cellX, cellY, cellSize)
    return MapMath.world_distance_2d(center, centerPosition) <= as_number(radius, 0)
end

function MapMath.cells_in_radius(centerCellX, centerCellY, radius, cellSize)
    local cells = {}
    local size = as_number(cellSize, 500.0)
    local r = math.max(0, as_number(radius, 0))
    local cellRadius = math.ceil(r / size)
    local centerPos = MapMath.cell_to_world_center(centerCellX, centerCellY, size)

    for x = centerCellX - cellRadius, centerCellX + cellRadius do
        for y = centerCellY - cellRadius, centerCellY + cellRadius do
            if MapMath.is_cell_inside_radius(x, y, centerPos, r, size) then
                table.insert(cells, { cellX = x, cellY = y, key = MapMath.cell_key(x, y) })
            end
        end
    end

    return cells
end

function MapMath.get_cells_for_view_bounds(bounds, cellSize)
    local cells = {}
    if type(bounds) ~= "table" then
        return cells
    end
    local size = as_number(cellSize, 500.0)
    local minX = math.floor(as_number(bounds.minX, 0) / size)
    local maxX = math.floor(as_number(bounds.maxX, 0) / size)
    local minY = math.floor(as_number(bounds.minY, 0) / size)
    local maxY = math.floor(as_number(bounds.maxY, 0) / size)

    for x = minX, maxX do
        for y = minY, maxY do
            table.insert(cells, { cellX = x, cellY = y, key = MapMath.cell_key(x, y) })
        end
    end
    return cells
end

return MapMath
