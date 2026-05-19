local Config = require("config")
local Log = require("log")

local Markers = {}
local markers = {}
local nextId = 1
local dirty = false
local lastChangeReason = "init"
local palette = {
    "red",
    "cyan",
    "green",
    "orange",
    "purple",
    "blue",
    "pink",
    "white",
    "lime"
}

local function as_number(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback
    end
    return n
end

local function clamp_text(value, fallback, maxLen)
    local text = tostring(value or fallback or "")
    text = text:gsub("[%z\1-\31]", " ")
    maxLen = tonumber(maxLen or 48) or 48
    if #text > maxLen then
        text = text:sub(1, maxLen)
    end
    if text == "" then
        text = tostring(fallback or "Marker")
    end
    return text
end

local function normalize_position(position)
    if type(position) ~= "table" then
        return nil
    end

    local x = as_number(position.x or position.X, nil)
    local y = as_number(position.y or position.Y, nil)
    local z = as_number(position.z or position.Z, 0)

    if x == nil or y == nil then
        return nil
    end

    return { x = x, y = y, z = z }
end

local function distance_sq_2d(a, b)
    local dx = (a.x or 0) - (b.x or 0)
    local dy = (a.y or 0) - (b.y or 0)
    return dx * dx + dy * dy
end

local function refresh_next_id()
    local maxId = 0
    for _, marker in ipairs(markers) do
        local id = tonumber(marker.id or 0) or 0
        if id > maxId then
            maxId = id
        end
    end
    nextId = maxId + 1
end

local function used_slots()
    local used = {}
    for _, marker in ipairs(markers) do
        local slot = tonumber(marker.slot)
        if slot ~= nil then
            used[math.floor(slot)] = true
        end
    end
    return used
end

local function first_free_slot()
    local used = used_slots()
    for slot = 1, 9 do
        if used[slot] ~= true then
            return slot
        end
    end
    return nil
end

local function color_for_slot(slot, fallback)
    if fallback ~= nil and tostring(fallback) ~= "" then
        return tostring(fallback)
    end
    return palette[((tonumber(slot or 1) or 1) - 1) % #palette + 1]
end

local function mark_dirty(reason)
    dirty = true
    lastChangeReason = tostring(reason or "unknown")
end

local function normalize_marker(marker, fallbackId, allowUsedSlot)
    if type(marker) ~= "table" then
        return nil
    end
    local pos = normalize_position(marker)
    if pos == nil then
        return nil
    end
    local id = math.floor(as_number(marker.id, fallbackId or nextId) or (fallbackId or nextId))
    local slot = math.floor(as_number(marker.slot or marker.number, 0) or 0)
    local used = used_slots()
    if slot < 1 or slot > 9 or (allowUsedSlot ~= true and used[slot] == true) then
        slot = first_free_slot() or (((#markers) % 9) + 1)
    end
    local kind = clamp_text(marker.kind or "manual", "manual", 24)
    local color = clamp_text(color_for_slot(slot, marker.color), "", 24)
    return {
        id = id,
        slot = slot,
        label = clamp_text(marker.label or ("Marker " .. tostring(id)), "Marker", 48),
        kind = kind,
        color = color,
        x = pos.x,
        y = pos.y,
        z = pos.z,
        createdAt = clamp_text(marker.createdAt or os.date("!%Y-%m-%dT%H:%M:%SZ"), "", 32)
    }
end

function Markers.add_marker(position, label, options)
    local pos = normalize_position(position)
    if pos == nil then
        Log.warn("cannot add marker: invalid position")
        return nil
    end

    options = type(options) == "table" and options or {}
    local maxMarkers = math.min(9, tonumber(Config.maxMarkers or 9) or 9)
    local slot = tonumber(options.slot or options.number) or first_free_slot() or maxMarkers
    slot = math.max(1, math.min(9, math.floor(slot)))
    if options.slot ~= nil or options.number ~= nil then
        for index = #markers, 1, -1 do
            if tonumber(markers[index].slot) == slot then
                table.remove(markers, index)
            end
        end
    end

    while #markers >= maxMarkers and #markers > 0 do
        table.remove(markers, 1)
    end

    local marker = normalize_marker({
        id = nextId,
        slot = slot,
        label = label or options.label or ("Marker " .. tostring(slot)),
        kind = options.kind or "manual",
        color = options.color or color_for_slot(slot),
        x = pos.x,
        y = pos.y,
        z = pos.z,
        createdAt = os.date("!%Y-%m-%dT%H:%M:%SZ")
    }, nextId, true)

    if marker == nil then
        Log.warn("cannot add marker: normalize failed")
        return nil
    end

    nextId = marker.id + 1
    table.insert(markers, marker)
    mark_dirty("add")
    Log.info(string.format("added marker #%d slot=%d '%s' kind=%s color=%s at X=%.2f Y=%.2f Z=%.2f",
        marker.id, marker.slot, marker.label, marker.kind, marker.color, marker.x, marker.y, marker.z))
    return marker
end

function Markers.remove_marker_slot(slot)
    local target = math.floor(tonumber(slot or 0) or 0)
    if target < 1 or target > 9 then
        return nil
    end
    for index, marker in ipairs(markers) do
        if tonumber(marker.slot) == target then
            local removed = table.remove(markers, index)
            mark_dirty("remove_slot")
            Log.info(string.format("removed marker slot=%d #%d '%s'", target, removed.id, removed.label))
            return removed
        end
    end
    Log.warn("no marker in slot " .. tostring(target))
    return nil
end

function Markers.remove_nearest_marker(position)
    local pos = normalize_position(position)
    if pos == nil then
        Log.warn("cannot remove marker: invalid position")
        return nil
    end

    if #markers == 0 then
        Log.warn("no markers to remove")
        return nil
    end

    local maxDistance = tonumber(Config.markerRemoveDistance or 500.0) or 500.0
    local maxDistanceSq = maxDistance * maxDistance
    local nearestIndex = nil
    local nearestDistanceSq = nil

    for index, marker in ipairs(markers) do
        local markerPos = normalize_position(marker)
        if markerPos ~= nil then
            local d = distance_sq_2d(pos, markerPos)
            if nearestDistanceSq == nil or d < nearestDistanceSq then
                nearestDistanceSq = d
                nearestIndex = index
            end
        end
    end

    if nearestIndex == nil or nearestDistanceSq == nil or nearestDistanceSq > maxDistanceSq then
        Log.warn(string.format("no marker within %.2f units", maxDistance))
        return nil
    end

    local removed = table.remove(markers, nearestIndex)
    mark_dirty("remove")
    Log.info(string.format("removed marker #%d '%s' distance=%.2f",
        removed.id, removed.label, math.sqrt(nearestDistanceSq)))
    return removed
end

function Markers.clear_all()
    local count = #markers
    markers = {}
    refresh_next_id()
    mark_dirty("clear_all")
    Log.info("cleared markers: " .. tostring(count))
    return count
end

function Markers.list_markers()
    if #markers == 0 then
        Log.info("markers: none")
        return
    end

    Log.info("markers: " .. tostring(#markers))
    for _, marker in ipairs(markers) do
        Log.info(string.format("#%s '%s' kind=%s color=%s X=%.2f Y=%.2f Z=%.2f createdAt=%s",
            tostring(marker.slot or marker.id),
            tostring(marker.label),
            tostring(marker.kind or "manual"),
            tostring(marker.color or ""),
            tonumber(marker.x or 0) or 0,
            tonumber(marker.y or 0) or 0,
            tonumber(marker.z or 0) or 0,
            tostring(marker.createdAt or "unknown")))
    end
end

function Markers.get_all_markers()
    local copy = {}
    for index, marker in ipairs(markers) do
        copy[index] = {
            id = marker.id,
            slot = marker.slot,
            label = marker.label,
            kind = marker.kind,
            color = marker.color,
            x = marker.x,
            y = marker.y,
            z = marker.z,
            createdAt = marker.createdAt
        }
    end
    return copy
end

function Markers.set_all_markers(newMarkers)
    markers = {}
    if type(newMarkers) ~= "table" then
        refresh_next_id()
        return
    end

    for _, marker in ipairs(newMarkers) do
        local normalized = normalize_marker(marker, nextId)
        if normalized ~= nil then
            table.insert(markers, normalized)
        end
    end

    refresh_next_id()
    dirty = false
    lastChangeReason = "load"
    Log.info("loaded markers into memory: " .. tostring(#markers))
end

function Markers.is_dirty()
    return dirty == true
end

function Markers.clear_dirty()
    dirty = false
end

function Markers.get_stats()
    return {
        count = #markers,
        nextId = nextId,
        dirty = dirty,
        lastChangeReason = lastChangeReason
    }
end

return Markers
