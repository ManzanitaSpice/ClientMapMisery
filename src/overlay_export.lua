local MapConfig = require("map_config")
local okConfig, Config = pcall(require, "config")
if not okConfig or type(Config) ~= "table" then
    Config = {}
end

local OverlayExport = {}

local lastWriteAt = 0
local overlayLaunchAttempted = false
local lastState = {
    minimap = nil
}

local function save_path()
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        return _G.ClientMapModDir .. "/clientmap_overlay.json"
    end
    return "ue4ss/Mods/ClientMap/clientmap_overlay.json"
end

local function mod_dir()
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        return _G.ClientMapModDir
    end
    return nil
end

local function windows_quote(path)
    return '"' .. tostring(path or ""):gsub('"', '\\"') .. '"'
end

function OverlayExport.ensure_started()
    if Config.enableExternalOverlay ~= true or overlayLaunchAttempted then
        return false
    end
    local dir = mod_dir()
    if dir == nil then
        return false
    end
    overlayLaunchAttempted = true
    local launcher = (dir .. "/Start-ClientMapOverlay.vbs"):gsub("/", "\\")
    local command = 'wscript.exe //B ' .. windows_quote(launcher)
    return pcall(function()
        os.execute(command)
    end)
end

local function esc(value)
    return tostring(value or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\r", "\\r"):gsub("\n", "\\n")
end

local function num(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback or 0
    end
    return n
end

local function bool(value)
    return value == true and "true" or "false"
end

local function encode_cells(cells)
    local out = {}
    local maxCells = 3200
    for i, cell in ipairs(cells or {}) do
        if i > maxCells then
            break
        end
        table.insert(out, string.format('{"x":%d,"y":%d,"v":"%s"}',
            math.floor(num(cell.cellX, 0)),
            math.floor(num(cell.cellY, 0)),
            esc(cell.visibility or "unexplored")))
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function encode_markers(markers)
    local out = {}
    for _, marker in ipairs(markers or {}) do
        if marker.visible == true then
            table.insert(out, string.format('{"id":%d,"slot":%d,"label":"%s","kind":"%s","color":"%s","x":%.2f,"y":%.2f,"z":%.2f}',
                math.floor(num(marker.id, 0)),
                math.floor(num(marker.slot or marker.number, 0)),
                esc(marker.label or "Marker"),
                esc(marker.kind or "manual"),
                esc(marker.color or ""),
                num(marker.x, 0),
                num(marker.y, 0),
                num(marker.z, 0)))
        end
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function encode_objects(objects)
    local out = {}
    for i, object in ipairs(objects or {}) do
        if i > 360 then
            break
        end
        local color = object.color or {}
        table.insert(out, string.format('{"kind":"%s","name":"%s","source":"%s","colorKey":"%s","x":%.2f,"y":%.2f,"z":%.2f,"w":%.2f,"h":%.2f,"rotation":%.2f,"color":{"r":%.3f,"g":%.3f,"b":%.3f,"a":%.3f}}',
            esc(object.kind or "object"),
            esc(object.name or ""),
            esc(object.source or ""),
            esc(object.colorKey or object.kind or "unknown"),
            num(object.x, 0),
            num(object.y, 0),
            num(object.z, 0),
            num(object.w or object.width, 80),
            num(object.h or object.height, 80),
            num(object.rotation, 0),
            num(color.r, 0.4),
            num(color.g, 0.4),
            num(color.b, 0.4),
            num(color.a, 1.0)))
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function encode_timer(timer)
    if type(timer) ~= "table" then
        return "null"
    end
    return string.format(
        '{"label":"%s","status":"%s","source":"%s","eventName":"%s","detail":"%s","durationSeconds":%.2f,"remainingSeconds":%.2f,"cycleSeconds":%.2f,"running":%s,"paused":%s,"loop":%s,"inputText":"%s","completedCount":%d,"confidence":%.2f,"candidateCount":%d,"lastObservedAgo":%.2f}',
        esc(timer.label or "Emission / nuclear blast"),
        esc(timer.status or ""),
        esc(timer.source or ""),
        esc(timer.eventName or ""),
        esc(timer.detail or ""),
        num(timer.durationSeconds, 0),
        num(timer.remainingSeconds, 0),
        num(timer.cycleSeconds, 0),
        bool(timer.running),
        bool(timer.paused),
        bool(timer.loop),
        esc(timer.inputText or ""),
        math.floor(num(timer.completedCount, 0)),
        num(timer.confidence, 0),
        math.floor(num(timer.candidateCount, 0)),
        num(timer.lastObservedAgo, -1))
end

local function encode_view(view)
    if view == nil then
        return "null"
    end
    local player = view.player or {}
    return string.format(
        '{"enabled":%s,"open":%s,"activeMap":"%s","viewRadius":%.2f,"zoom":%.2f,"rotateWithPlayer":%s,"showGrid":%s,"player":{"x":%.2f,"y":%.2f,"z":%.2f,"heading":%.2f},"fog":{"explored":%d,"active":%d,"sessionId":%d,"cells":%s},"markers":%s,"objects":%s,"timer":%s}',
        bool(view.enabled),
        bool(view.open),
        esc(view.activeMap or "exploration"),
        num(view.viewRadius, 0),
        num(view.zoom, 1),
        bool(view.rotateWithPlayer),
        bool(view.showGrid),
        num(player.x, 0),
        num(player.y, 0),
        num(player.z, 0),
        num(player.heading, 0),
        math.floor(num(view.explored, 0)),
        math.floor(num(view.active, 0)),
        math.floor(num(view.sessionId, 1)),
        encode_cells(view.cells),
        encode_markers(view.markers),
        encode_objects(view.objects),
        encode_timer(view.timer))
end

local function write_now()
    local path = save_path()
    local tmpPath = path .. ".tmp"
    local file = io.open(tmpPath, "w")
    if file == nil then
        return false
    end
    file:write(string.format(
        '{"version":2,"mode":"minimap-only","updatedAt":%.3f,"cellSize":%.2f,"minimap":%s}',
        os.clock(),
        num(MapConfig.exploration.cellSize, 500),
        encode_view(lastState.minimap)))
    file:close()
    pcall(function()
        os.remove(path)
    end)
    local renamed = os.rename(tmpPath, path)
    if renamed ~= true then
        pcall(function()
            os.remove(tmpPath)
        end)
        return false
    end
    return true
end

local function player_position(playerState)
    if type(playerState) ~= "table" or type(playerState.position) ~= "table" then
        return nil
    end
    return {
        x = num(playerState.position.x or playerState.position.X, 0),
        y = num(playerState.position.y or playerState.position.Y, 0),
        z = num(playerState.position.z or playerState.position.Z, 0),
        heading = num(playerState.heading or playerState.position.heading, 0)
    }
end

function OverlayExport.update_minimap(playerState, minimapState, fogDrawList, markerDrawList, structureDrawList)
    local objects = structureDrawList or {}
    local open = minimapState ~= nil and minimapState.enabled ~= false and minimapState.menuHidden ~= true
    lastState.minimap = {
        enabled = open,
        open = open,
        activeMap = minimapState and minimapState.activeMap or MapConfig.minimap.activeMap or "exploration",
        viewRadius = minimapState and minimapState.viewRadius or MapConfig.minimap.viewRadius,
        zoom = minimapState and minimapState.zoom or MapConfig.minimap.zoom or 1,
        rotateWithPlayer = minimapState ~= nil and minimapState.rotateWithPlayer == true,
        showGrid = minimapState ~= nil and minimapState.showGrid == true,
        player = player_position(playerState),
        explored = fogDrawList and fogDrawList.explored or 0,
        active = fogDrawList and fogDrawList.active or 0,
        sessionId = fogDrawList and fogDrawList.sessionId or 1,
        cells = fogDrawList and fogDrawList.cells or {},
        markers = markerDrawList or {},
        objects = objects,
        timer = minimapState and minimapState.timer or nil
    }
end

function OverlayExport.update_fullscreen(playerState, fullscreenState, fogDrawList, markerDrawList, stats)
    return false
end

function OverlayExport.flush(force)
    OverlayExport.ensure_started()
    local now = os.clock()
    local maxFps = tonumber(MapConfig.rendering.externalOverlayMaxFps or MapConfig.rendering.maxFps or 12) or 12
    local minInterval = 1.0 / math.max(maxFps, 1)
    if not force and now - lastWriteAt < minInterval then
        return false
    end
    lastWriteAt = now
    return pcall(write_now)
end

return OverlayExport
