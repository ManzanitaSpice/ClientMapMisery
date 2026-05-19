local MapConfig = require("map_config")
local Log = require("log")
local RenderBackend = require("render_backend")
local OverlayExport = require("overlay_export")
local okLayers, MapLayers = pcall(require, "map_layers")
if not okLayers then
    MapLayers = nil
end

local Renderer = {}
local lastMinimapLog = -999
local canvasHookRegistered = false
local widgetObserverRegistered = false
local nativeUiAvailable = false
local drawCallCount = 0
local lastFrame = {
    playerState = nil,
    minimapState = nil,
    minimapFog = nil,
    minimapMarkers = nil,
    minimapStructures = nil,
    stats = nil
}

local colors = {
    panel = { R = 0.02, G = 0.025, B = 0.03, A = 0.88 },
    border = { R = 0.1, G = 0.8, B = 0.95, A = 0.95 },
    grid = { R = 0.18, G = 0.25, B = 0.28, A = 0.45 },
    unexplored = { R = 0.0, G = 0.0, B = 0.0, A = 0.9 },
    explored = { R = 0.22, G = 0.34, B = 0.36, A = 0.55 },
    active = { R = 0.1, G = 0.85, B = 0.75, A = 0.9 },
    player = { R = 1.0, G = 0.95, B = 0.25, A = 1.0 },
    marker = { R = 1.0, G = 0.35, B = 0.2, A = 1.0 },
    deathMarker = { R = 1.0, G = 0.88, B = 0.12, A = 1.0 },
    text = { R = 0.82, G = 0.96, B = 1.0, A = 1.0 },
    shadow = { R = 0.0, G = 0.0, B = 0.0, A = 0.85 }
}

local markerColors = {
    red = { R = 1.0, G = 0.25, B = 0.18, A = 1.0 },
    cyan = { R = 0.1, G = 0.85, B = 1.0, A = 1.0 },
    green = { R = 0.2, G = 0.95, B = 0.35, A = 1.0 },
    orange = { R = 1.0, G = 0.58, B = 0.12, A = 1.0 },
    purple = { R = 0.72, G = 0.35, B = 1.0, A = 1.0 },
    blue = { R = 0.25, G = 0.45, B = 1.0, A = 1.0 },
    pink = { R = 1.0, G = 0.38, B = 0.72, A = 1.0 },
    white = { R = 0.95, G = 0.95, B = 0.9, A = 1.0 },
    lime = { R = 0.62, G = 1.0, B = 0.12, A = 1.0 },
    yellow = { R = 1.0, G = 0.88, B = 0.12, A = 1.0 }
}

local layerColors = {
    wall = { R = 0.86, G = 0.86, B = 0.82, A = 1.0 },
    building = { R = 0.65, G = 0.65, B = 0.65, A = 1.0 },
    road = { R = 0.35, G = 0.35, B = 0.35, A = 1.0 },
    structure = { R = 0.48, G = 0.68, B = 0.82, A = 1.0 },
    floor = { R = 0.32, G = 0.42, B = 0.34, A = 0.75 },
    path = { R = 0.68, G = 0.55, B = 0.32, A = 0.95 },
    opening = { R = 1.0, G = 0.78, B = 0.35, A = 1.0 },
    object = { R = 0.48, G = 0.56, B = 0.48, A = 0.85 },
    safezone = { R = 0.2, G = 0.7, B = 0.3, A = 1.0 },
    danger = { R = 0.8, G = 0.15, B = 0.1, A = 1.0 },
    water = { R = 0.15, G = 0.35, B = 0.8, A = 1.0 },
    poi = { R = 0.85, G = 0.70, B = 0.2, A = 1.0 },
    unknown = { R = 0.4, G = 0.4, B = 0.4, A = 1.0 }
}

local function unwrap(value)
    if value ~= nil and (type(value) == "userdata" or type(value) == "table") then
        local ok, inner = pcall(function()
            if value.get ~= nil then
                return value:get()
            end
            if value.Get ~= nil then
                return value:Get()
            end
            return value
        end)
        if ok and inner ~= nil then
            return inner
        end
    end
    return value
end

local function scan_log_path()
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        return _G.ClientMapModDir .. "/ClientMap_ui_scan.log"
    end
    return "ue4ss/Mods/ClientMap/ClientMap_ui_scan.log"
end

local function append_scan_line(message)
    local line = os.date("!%Y-%m-%dT%H:%M:%SZ") .. " [ClientMap] " .. tostring(message)
    local ok = pcall(function()
        local file = io.open(scan_log_path(), "a")
        if file ~= nil then
            file:write(line .. "\n")
            file:close()
        end
    end)
    if not ok then
        -- Log only to UE4SS if file writes are unavailable.
    end
end

local function object_name(object)
    object = unwrap(object)
    if object == nil then
        return "nil"
    end
    local attempts = {
        function() return object:GetFullName() end,
        function() return object:GetName() end
    }
    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then
            return tostring(value)
        end
    end
    return tostring(object)
end

local function object_class_name(object)
    object = unwrap(object)
    if object == nil then
        return "nil"
    end
    local ok, classObject = pcall(function()
        if object.GetClass ~= nil then
            return object:GetClass()
        end
        return object.Class
    end)
    if ok and classObject ~= nil then
        return object_name(classObject)
    end
    return "unknown-class"
end

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function contains_any(text, keywords)
    local l = lower(text)
    for _, keyword in ipairs(keywords) do
        if l:find(lower(keyword), 1, true) ~= nil then
            return true
        end
    end
    return true
end

local function score_ui_candidate(name, className)
    local text = lower(tostring(name) .. " " .. tostring(className))
    local score = 0
    local positive = {
        { "widgetblueprintgeneratedclass", 90 },
        { "/game/", 80 },
        { "wbp", 80 },
        { "userwidget", 55 },
        { "/script/misery", 50 },
        { "miseryfocusablewidget", 50 },
        { "hud", 42 },
        { "map", 42 },
        { "mini", 35 },
        { "compass", 35 },
        { "ui", 25 },
        { "overlay", 22 },
        { "canvas", 22 },
        { "viewport", 22 },
        { "textblock", 15 },
        { "image", 10 },
        { "border", 10 }
    }
    for _, item in ipairs(positive) do
        if text:find(item[1], 1, true) ~= nil then
            score = score + item[2]
        end
    end
    if text:find("/script/slate", 1, true) ~= nil then
        score = score - 45
    end
    if text:find("delegate", 1, true) ~= nil or text:find("scriptstruct", 1, true) ~= nil or text:find("enum ", 1, true) ~= nil then
        score = score - 70
    end
    return score
end

local function as_number(value, fallback)
    local n = tonumber(unwrap(value))
    if n == nil then
        return fallback
    end
    return n
end

local function vec2(x, y)
    return { X = x, Y = y }
end

local function draw_line(canvas, x1, y1, x2, y2, color, thickness)
    local ok, err = pcall(function()
        canvas:K2_DrawLine(vec2(x1, y1), vec2(x2, y2), thickness or 1.0, color)
    end)
    if not ok and drawCallCount < 5 then
        Log.warn("Canvas K2_DrawLine failed: " .. tostring(err))
    end
    return ok
end

local function draw_box(canvas, x, y, w, h, color, thickness)
    local ok, err = pcall(function()
        canvas:K2_DrawBox(vec2(x, y), vec2(w, h), thickness or 1.0, color)
    end)
    if ok then
        return true
    end
    if drawCallCount < 5 then
        Log.warn("Canvas K2_DrawBox failed, using line fallback: " .. tostring(err))
    end
    draw_line(canvas, x, y, x + w, y, color, thickness)
    draw_line(canvas, x + w, y, x + w, y + h, color, thickness)
    draw_line(canvas, x + w, y + h, x, y + h, color, thickness)
    draw_line(canvas, x, y + h, x, y, color, thickness)
    return true
end

local function draw_cross(canvas, x, y, size, color, thickness)
    draw_line(canvas, x - size, y, x + size, y, color, thickness or 2)
    draw_line(canvas, x, y - size, x, y + size, color, thickness or 2)
end

local function clamp_to_rect(x, y, rect, padding)
    padding = padding or 6
    local minX = rect.x + padding
    local maxX = rect.x + rect.w - padding
    local minY = rect.y + padding
    local maxY = rect.y + rect.h - padding
    local clampedX = math.max(minX, math.min(maxX, x))
    local clampedY = math.max(minY, math.min(maxY, y))
    return clampedX, clampedY, clampedX ~= x or clampedY ~= y
end

local function draw_text(canvas, text, x, y, color, scale)
    local ok, err = pcall(function()
        canvas:K2_DrawText(
            nil,
            tostring(text),
            vec2(x, y),
            vec2(scale or 0.8, scale or 0.8),
            color or colors.text,
            0.0,
            colors.shadow,
            vec2(1.0, 1.0),
            false,
            false,
            false,
            colors.shadow
        )
    end)
    if not ok and drawCallCount < 5 then
        Log.warn("Canvas K2_DrawText failed: " .. tostring(err))
    end
end

local function draw_panel_background(canvas, x, y, w, h)
    draw_box(canvas, x, y, w, h, colors.border, 2.0)
    draw_box(canvas, x + 4, y + 4, w - 8, h - 8, { R = 0.72, G = 1.0, B = 0.88, A = 0.38 }, 1.0)
    draw_line(canvas, x + 1, y + 1, x + w - 1, y + 1, colors.panel, 4.0)
    draw_line(canvas, x + 1, y + h - 1, x + w - 1, y + h - 1, colors.panel, 4.0)
    local grid = { R = 0.26, G = 0.72, B = 0.68, A = 0.18 }
    local step = 32
    local gx = x + step
    while gx < x + w do
        draw_line(canvas, gx, y, gx, y + h, grid, 0.5)
        gx = gx + step
    end
    local gy = y + step
    while gy < y + h do
        draw_line(canvas, x, gy, x + w, gy, grid, 0.5)
        gy = gy + step
    end
end

local function project_cell(cell, playerPos, originX, originY, scale, cellSize)
    local centerX = (cell.cellX + 0.5) * cellSize
    local centerY = (cell.cellY + 0.5) * cellSize
    return originX + ((centerX - playerPos.x) * scale), originY + ((centerY - playerPos.y) * scale)
end

local function visibility_color(visibility)
    if visibility == "active_vision" then
        return colors.active
    end
    if visibility == "explored" then
        return colors.explored
    end
    return colors.unexplored
end

local function draw_cells(canvas, fog, playerState, rect, viewRadius, zoom)
    if fog == nil or playerState == nil or playerState.position == nil then
        return
    end
    local cellSize = tonumber(MapConfig.exploration.cellSize or 500.0) or 500.0
    local scale = (math.min(rect.w, rect.h) / 2) / math.max(viewRadius or 1, 1)
    scale = scale * (zoom or 1.0)
    local cellScreenSize = math.max(3, cellSize * scale)
    local originX = rect.x + rect.w / 2
    local originY = rect.y + rect.h / 2
    local maxCells = 3200
    local drawn = 0

    for _, cell in ipairs(fog.cells or {}) do
        drawn = drawn + 1
        if drawn > maxCells then
            break
        end
        local sx, sy = project_cell(cell, playerState.position, originX, originY, scale, cellSize)
        if sx >= rect.x - cellScreenSize and sx <= rect.x + rect.w + cellScreenSize and sy >= rect.y - cellScreenSize and sy <= rect.y + rect.h + cellScreenSize then
            draw_box(canvas, sx - cellScreenSize / 2, sy - cellScreenSize / 2, cellScreenSize, cellScreenSize, visibility_color(cell.visibility), 1.0)
        end
    end
end

local function draw_structures(canvas, structures, playerState, rect, viewRadius, zoom)
    if structures == nil or playerState == nil or playerState.position == nil then
        return
    end
    local scale = (math.min(rect.w, rect.h) / 2) / math.max(viewRadius or 1, 1)
    scale = scale * (zoom or 1.0)
    local originX = rect.x + rect.w / 2
    local originY = rect.y + rect.h / 2
    for _, item in ipairs(structures or {}) do
            local sx = originX + ((item.x - playerState.position.x) * scale)
            local sy = originY + ((item.y - playerState.position.y) * scale)
            if sx >= rect.x and sx <= rect.x + rect.w and sy >= rect.y and sy <= rect.y + rect.h then
                local color = layerColors[item.kind or "unknown"] or layerColors.unknown
                local size = math.max(2, math.min(9, tonumber(item.w or 80) * scale))
                if item.kind == "wall" then
                    size = math.max(4, size)
                end
                draw_box(canvas, sx - size / 2, sy - size / 2, size, size, color, 1.0)
            end
        end
end

local function draw_markers(canvas, markers, playerState, rect, viewRadius, zoom)
    if markers == nil or playerState == nil or playerState.position == nil then
        return
    end
    local scale = (math.min(rect.w, rect.h) / 2) / math.max(viewRadius or 1, 1)
    scale = scale * (zoom or 1.0)
    local originX = rect.x + rect.w / 2
    local originY = rect.y + rect.h / 2
    for _, marker in ipairs(markers or {}) do
        if marker.visible then
            local sx = originX + ((marker.x - playerState.position.x) * scale)
            local sy = originY + ((marker.y - playerState.position.y) * scale)
            local cx, cy, edge = clamp_to_rect(sx, sy, rect, 8)
            if sx >= rect.x and sx <= rect.x + rect.w and sy >= rect.y and sy <= rect.y + rect.h or edge then
                local color = (marker.kind == "death" or marker.color == "yellow") and colors.deathMarker or (markerColors[marker.color or ""] or colors.marker)
                draw_cross(canvas, cx, cy, edge and 5 or 6, color, (marker.kind == "death" or marker.color == "yellow") and 3.0 or 2.0)
                if marker.slot ~= nil then
                    draw_text(canvas, tostring(marker.slot), cx + 5, cy - 12, color, 0.55)
                end
            end
        end
    end
end

local function draw_cardinals(canvas, rect)
    local cx = rect.x + rect.w / 2
    local cy = rect.y + rect.h / 2
    draw_text(canvas, "N", cx - 4, rect.y - 16, colors.text, 0.55)
    draw_text(canvas, "S", cx - 4, rect.y + rect.h + 3, colors.text, 0.55)
    draw_text(canvas, "O", rect.x - 16, cy - 7, colors.text, 0.55)
    draw_text(canvas, "E", rect.x + rect.w + 5, cy - 7, colors.text, 0.55)
end

local function count_visible_markers(markers)
    local count = 0
    for _, marker in ipairs(markers or {}) do
        if marker.visible then
            count = count + 1
        end
    end
    return count
end

function Renderer.supports_native_ui()
    return nativeUiAvailable == true
end

local function draw_minimap_panel(canvas, playerState, minimapState, rect, mode)
    draw_panel_background(canvas, rect.x, rect.y, rect.w, rect.h)
    if playerState ~= nil and playerState.position ~= nil then
        if mode ~= "base" then
            draw_cells(canvas, lastFrame.minimapFog, playerState, rect, minimapState.viewRadius or MapConfig.minimap.viewRadius, minimapState.zoom or 1.0)
        end
        draw_structures(canvas, lastFrame.minimapStructures, playerState, rect, minimapState.viewRadius or MapConfig.minimap.viewRadius, minimapState.zoom or 1.0)
        draw_markers(canvas, lastFrame.minimapMarkers, playerState, rect, minimapState.viewRadius or MapConfig.minimap.viewRadius, minimapState.zoom or 1.0)
        draw_cross(canvas, rect.x + rect.w / 2, rect.y + rect.h / 2, 5, colors.player, 2.0)
    else
        draw_text(canvas, "waiting for player", rect.x + 42, rect.y + rect.h / 2 - 8, colors.text, 0.7)
    end
    draw_cardinals(canvas, rect)
    draw_text(canvas, "ClientMap " .. tostring(mode or "exploration"), rect.x + 8, rect.y + 8, colors.text, 0.65)
end

function Renderer.render_minimap(playerState, minimapState, fogDrawList, markerDrawList, structureDrawList)
    lastFrame.playerState = playerState
    lastFrame.minimapState = minimapState
    lastFrame.minimapFog = fogDrawList
    lastFrame.minimapMarkers = markerDrawList
    lastFrame.minimapStructures = structureDrawList
    OverlayExport.update_minimap(playerState, minimapState, fogDrawList, markerDrawList, structureDrawList)
    OverlayExport.flush(false)

    local backend = RenderBackend.detect_available_backend()
    local layerStats = MapLayers and MapLayers.get_stats and MapLayers.get_stats() or {}
    if backend == "canvas" and Renderer.supports_native_ui() then
        return true
    end
    if backend == "umg_existing_widget" then
        local now = os.clock()
        local interval = tonumber(MapConfig.minimap.fallbackLogIntervalSeconds or 5) or 5
        if minimapState and minimapState.enabled ~= false and now - lastMinimapLog >= interval then
            lastMinimapLog = now
            Log.info(string.format("Minimap UMG backend candidate: exploredCells=%d activeCells=%d markersVisible=%d structuresDrawn=%d structuresHiddenByFog=%d layerDirty=%s TODO=inject overlay into safe widget",
                tonumber(fogDrawList and fogDrawList.explored or 0) or 0,
                tonumber(fogDrawList and fogDrawList.active or 0) or 0,
                count_visible_markers(markerDrawList),
                tonumber(layerStats.lastDrawCount or #(structureDrawList or {})) or 0,
                tonumber(layerStats.hiddenByFog or 0) or 0,
                tostring(layerStats.dirty)))
        end
        return true
    end

    local now = os.clock()
    local interval = tonumber(MapConfig.minimap.fallbackLogIntervalSeconds or 5) or 5
    if minimapState and minimapState.enabled ~= false and now - lastMinimapLog >= interval then
        lastMinimapLog = now
        Log.info(string.format("Minimap fallback: exploredCells=%d activeCells=%d markersVisible=%d structuresDrawn=%d structuresHiddenByFog=%d layerDirty=%s",
            tonumber(fogDrawList and fogDrawList.explored or 0) or 0,
            tonumber(fogDrawList and fogDrawList.active or 0) or 0,
            count_visible_markers(markerDrawList),
            tonumber(layerStats.lastDrawCount or #(structureDrawList or {})) or 0,
            tonumber(layerStats.hiddenByFog or 0) or 0,
            tostring(layerStats.dirty)))
    end
    return true
end

function Renderer.render_fullscreen_map(playerState, fullscreenState, fogDrawList, markerDrawList, stats)
    return false
end

function Renderer.draw_canvas(canvas, screenW, screenH)
    canvas = unwrap(canvas)
    if canvas == nil then
        return
    end

    nativeUiAvailable = true
    RenderBackend.mark_canvas_draw_call()
    drawCallCount = drawCallCount + 1
    if drawCallCount <= 5 then
        Log.info("Canvas draw call #" .. tostring(drawCallCount) .. " size=" .. tostring(screenW) .. "x" .. tostring(screenH))
    end
    local playerState = lastFrame.playerState

    if lastFrame.minimapState ~= nil and lastFrame.minimapState.enabled ~= false then
        local size = tonumber(MapConfig.minimap.size or 260) or 260
        size = math.min(size, math.max(210, math.floor(screenH * 0.34)))
        local x = screenW - size - 36
        draw_minimap_panel(canvas, playerState, lastFrame.minimapState, { x = x, y = 38, w = size, h = size }, "exploration")
    end

end

function Renderer.register_canvas_hook(updateCallback)
    if canvasHookRegistered then
        return true
    end
    if type(RegisterHook) ~= "function" then
        Log.warn("Canvas renderer unavailable: RegisterHook missing")
        return false
    end

    local function draw_from_hud(Context, SizeX, SizeY)
        if type(updateCallback) == "function" then
            updateCallback("draw_hud")
        end
        local hud = unwrap(Context)
        if hud == nil then
            return
        end
        local canvas = hud.Canvas
        local unwrappedCanvas = unwrap(canvas)
        local width = as_number(SizeX, as_number(unwrappedCanvas and unwrappedCanvas.SizeX, as_number(unwrappedCanvas and unwrappedCanvas.ClipX, 1920)))
        local height = as_number(SizeY, as_number(unwrappedCanvas and unwrappedCanvas.SizeY, as_number(unwrappedCanvas and unwrappedCanvas.ClipY, 1080)))
        Renderer.draw_canvas(unwrappedCanvas, width, height)
    end

    local function draw_from_post_render(Context, Canvas)
        if type(updateCallback) == "function" then
            updateCallback("post_render")
        end
        local canvas = unwrap(Canvas)
        if canvas == nil then
            return
        end
        local width = as_number(canvas.SizeX, as_number(canvas.ClipX, 1920))
        local height = as_number(canvas.SizeY, as_number(canvas.ClipY, 1080))
        Renderer.draw_canvas(canvas, width, height)
    end

    local hooks = {
        {
            name = "/Script/Engine.HUD:DrawHUD",
            callback = function(Context)
                draw_from_hud(Context, nil, nil)
            end
        },
        {
            name = "/Script/Engine.HUD:ReceiveDrawHUD",
            callback = function(Context, SizeX, SizeY)
                draw_from_hud(Context, SizeX, SizeY)
            end
        },
        {
            name = "/Script/Engine.GameViewportClient:PostRender",
            callback = function(Context, Canvas)
                draw_from_post_render(Context, Canvas)
            end
        }
    }

    local registered = {}
    for _, hook in ipairs(hooks) do
        local ok, err = pcall(function()
            RegisterHook(hook.name, hook.callback)
        end)
        if ok then
            table.insert(registered, hook.name)
            RenderBackend.mark_widget_hook_registered()
        else
            Log.debug("Canvas hook failed for " .. tostring(hook.name) .. ": " .. tostring(err))
        end
    end

    if #registered > 0 then
        canvasHookRegistered = true
        RenderBackend.mark_canvas_hook_registered()
        Log.info("Canvas renderer hook registered: " .. table.concat(registered, ", "))
        return true
    end

    Log.warn("Canvas renderer hook failed: no HUD/PostRender hook accepted")
    return false
end

function Renderer.register_widget_observers(eventCallback)
    if widgetObserverRegistered then
        return true
    end
    if type(RegisterHook) ~= "function" then
        return false
    end

    local observed = 0
    local function log_widget_event(label, Context)
        observed = observed + 1
        RenderBackend.mark_widget_hook_call(label)
        if observed <= 40 then
            local name = object_name(Context)
            local className = object_class_name(Context)
            local line = "UMG " .. tostring(label) .. ": " .. name .. " class=" .. className
            Log.info(line)
            append_scan_line(line)
        end
        if type(eventCallback) == "function" then
            local ok, err = pcall(eventCallback, label, object_name(Context), object_class_name(Context))
            if not ok then
                Log.warn("UMG event callback failed: " .. tostring(err))
            end
        end
    end

    local hooks = {
        {
            name = "/Script/UMG.UserWidget:Construct",
            callback = function(Context)
                log_widget_event("Construct", Context)
            end
        },
        {
            name = "/Script/UMG.UserWidget:Destruct",
            callback = function(Context)
                log_widget_event("Destruct", Context)
            end
        },
        {
            name = "/Script/UMG.UserWidget:AddToViewport",
            callback = function(Context)
                log_widget_event("AddToViewport", Context)
            end
        },
        {
            name = "/Script/UMG.UserWidget:AddToPlayerScreen",
            callback = function(Context)
                log_widget_event("AddToPlayerScreen", Context)
            end
        }
    }

    local registered = {}
    for _, hook in ipairs(hooks) do
        local ok, err = pcall(function()
            RegisterHook(hook.name, hook.callback)
        end)
        if ok then
            table.insert(registered, hook.name)
        else
            Log.debug("UMG observer hook failed for " .. tostring(hook.name) .. ": " .. tostring(err))
        end
    end

    if #registered > 0 then
        widgetObserverRegistered = true
        local line = "UMG observer hooks registered: " .. table.concat(registered, ", ")
        Log.info(line)
        append_scan_line(line)
        return true
    end

    Log.warn("UMG observer hooks unavailable; native UI scanning is disabled in stable mode")
    return false
end

function Renderer.scan_render_functions()
    local results = {}
    if type(ForEachUObject) ~= "function" then
        Log.warn("render function scan unavailable: ForEachUObject missing")
        return results
    end

    local keywords = {
        "WBP", "WidgetBlueprintGeneratedClass", "UserWidget", "MiseryFocusableWidget",
        "HUD", "Widget", "UI", "Viewport", "Canvas", "Overlay", "TextBlock",
        "Image", "Border", "Map", "MiniMap", "Compass"
    }
    local seen = {}
    local function add_result(object, source)
        local name = object_name(object)
        local className = object_class_name(object)
        local key = name .. "|" .. className
        if seen[key] == true then
            return
        end
        seen[key] = true
        local score = score_ui_candidate(name, className)
        if score <= 0 then
            return
        end
        table.insert(results, {
            name = name,
            className = className,
            score = score,
            source = source
        })
    end

    append_scan_line("----- focused UI scan start -----")

    pcall(function()
        ForEachUObject(function(object)
            local name = object_name(object)
            local className = object_class_name(object)
            if contains_any(name, keywords) or contains_any(className, keywords) then
                add_result(object, "ForEachUObject")
            end
        end)
    end)

    local directClasses = {
        "UserWidget",
        "WidgetBlueprintGeneratedClass",
        "WidgetBlueprint",
        "MiseryFocusableWidget",
        "WidgetTree",
        "CanvasPanel",
        "Overlay",
        "TextBlock",
        "Image",
        "Border"
    }
    for _, className in ipairs(directClasses) do
        pcall(function()
            if type(FindAllOf) == "function" then
                local objects = FindAllOf(className)
                local count = 0
                if type(objects) == "table" then
                    count = #objects
                    for _, object in ipairs(objects) do
                        add_result(object, "FindAllOf(" .. className .. ")")
                    end
                end
                append_scan_line("FindAllOf(" .. className .. ") count=" .. tostring(count))
            end
        end)
    end

    table.sort(results, function(a, b)
        if a.score == b.score then
            return tostring(a.name) < tostring(b.name)
        end
        return a.score > b.score
    end)

    Log.info("Focused Render/UI scan results=" .. tostring(#results))
    append_scan_line("Focused Render/UI scan results=" .. tostring(#results))
    for i = 1, math.min(#results, 120) do
        local item = results[i]
        local line = string.format("ui-scan score=%d source=%s name=%s class=%s",
            tonumber(item.score or 0) or 0,
            tostring(item.source),
            tostring(item.name),
            tostring(item.className))
        Log.info("  " .. line)
        append_scan_line(line)
    end
    append_scan_line("----- focused UI scan end -----")
    return results
end

--[[ Old single-hook implementation kept as design note:
        RegisterHook("/Script/Engine.HUD:ReceiveDrawHUD", function(Context, SizeX, SizeY)
            if type(updateCallback) == "function" then
                updateCallback("draw_hud")
            end
            local hud = unwrap(Context)
            if hud == nil then
                return
            end
            local canvas = hud.Canvas
            Renderer.draw_canvas(canvas, as_number(SizeX, 1920), as_number(SizeY, 1080))
        end)
]]

return Renderer
