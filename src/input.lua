local MapConfig = require("map_config")
local Config = require("config")
local Log = require("log")

local Input = {}

local deps = {}
local pendingResetUntil = 0
local pendingClearUntil = 0
local lastKeyAt = {}

local function key_name(value)
    return value ~= nil and tostring(value) or nil
end

local function resolve_key(keyName)
    if type(Key) == "table" and keyName ~= nil and Key[keyName] ~= nil then
        return Key[keyName]
    end
    return keyName
end

local function force_update(reason)
    if deps.update_loop ~= nil and type(deps.update_loop.force_update) == "function" then
        return deps.update_loop.force_update(reason)
    end
    return nil
end

local function save_markers()
    if deps.storage ~= nil and deps.markers ~= nil then
        local ok, err = pcall(function()
            deps.storage.save_markers(deps.markers.get_all_markers())
        end)
        if not ok then
            Log.warn("marker save failed safely: " .. tostring(err))
        elseif type(deps.markers.clear_dirty) == "function" then
            deps.markers.clear_dirty()
        end
    end
end

local function mark_minimap_dirty(reason)
    if deps.minimap ~= nil then
        deps.minimap.mark_dirty(reason)
    end
end

local function current_player_state()
    if deps.player_tracker ~= nil then
        if type(deps.player_tracker.get_player_state) == "function" then
            return deps.player_tracker.get_player_state()
        end
        if type(deps.player_tracker.update) == "function" then
            return deps.player_tracker.update()
        end
    end
    return nil
end

function Input.toggle_fog_debug()
    MapConfig.debug.fogDebug = not MapConfig.debug.fogDebug
    MapConfig.exploration.debugLogReveal = MapConfig.debug.fogDebug
    if deps.minimap ~= nil and type(deps.minimap.toggle_fog_debug) == "function" then
        deps.minimap.toggle_fog_debug()
    end
    Log.info("fog debug " .. (MapConfig.debug.fogDebug and "enabled" or "disabled"))
    force_update("fog_debug")
end

function Input.request_reset_exploration(exploration)
    local now = os.clock()
    if pendingResetUntil >= now then
        pendingResetUntil = 0
        exploration.reset_exploration()
        exploration.force_save()
        if deps.minimap ~= nil then
            deps.minimap.mark_dirty("reset_exploration")
        end
        Log.info("Exploration reset confirmed")
        force_update("reset_exploration")
        return true
    end

    pendingResetUntil = now + 5
    Log.warn("Press X again within 5 seconds to reset local exploration")
    return false
end

local function print_help()
    Log.info("ClientMap stable minimap controls:")
    Log.info("  N toggle minimap")
    Log.info("  Numpad 1-9 add/replace marker at current position")
    Log.info("  Emission timer: NUM * sync blast, NUM + add 1 min, NUM - subtract 1 min, NUM / reset")
end

local function debug_position()
    local state = current_player_state()
    if state == nil or state.position == nil then
        Log.warn("player position unavailable")
        return
    end
    Log.info(string.format("player position X=%.2f Y=%.2f Z=%.2f heading=%.2f source=%s",
        tonumber(state.position.x or 0) or 0,
        tonumber(state.position.y or 0) or 0,
        tonumber(state.position.z or 0) or 0,
        tonumber(state.heading or 0) or 0,
        tostring(state.source)))
end

local clear_all_markers

local function toggle_minimap()
    if pendingClearUntil >= os.clock() then
        pendingClearUntil = 0
        clear_all_markers()
        return
    end
    if deps.minimap ~= nil then
        local enabled = deps.minimap.toggle()
        Log.info("minimap " .. (enabled and "enabled" or "disabled"))
    end
    force_update("toggle_minimap")
end

clear_all_markers = function()
    if deps.update_loop ~= nil and type(deps.update_loop.request_clear_markers) == "function" then
        deps.update_loop.request_clear_markers()
    end
end

local function clear_all_markers_with_confirm()
    local now = os.clock()
    if pendingClearUntil >= now then
        pendingClearUntil = 0
        clear_all_markers()
        return true
    end
    pendingClearUntil = now + 1.0
    return false
end

local function add_marker()
    if deps.update_loop ~= nil and type(deps.update_loop.request_add_marker) == "function" then
        deps.update_loop.request_add_marker("Manual marker", { kind = "manual", color = "red" })
    end
end

local function add_marker_slot(slot)
    return function()
        if deps.update_loop ~= nil and type(deps.update_loop.request_add_marker) == "function" then
            deps.update_loop.request_add_marker("Marker " .. tostring(slot), { kind = "manual", slot = slot })
        end
    end
end

local function remove_marker()
    if deps.update_loop ~= nil and type(deps.update_loop.request_remove_marker) == "function" then
        deps.update_loop.request_remove_marker()
    end
end

local function remove_marker_slot(slot)
    return function()
        if deps.update_loop ~= nil and type(deps.update_loop.request_remove_marker_slot) == "function" then
            deps.update_loop.request_remove_marker_slot(slot)
        end
    end
end

local function list_markers()
    if deps.markers ~= nil then
        deps.markers.list_markers()
    end
end

local function timer_call(methodName)
    return function()
        if deps.timer ~= nil and type(deps.timer[methodName]) == "function" then
            deps.timer[methodName]()
            mark_minimap_dirty("timer_" .. tostring(methodName))
        end
    end
end

local function timer_adjust(deltaMinutes)
    return function()
        if deps.timer ~= nil and type(deps.timer.adjust_cycle_minutes) == "function" then
            deps.timer.adjust_cycle_minutes(deltaMinutes)
            mark_minimap_dirty("timer_adjust")
        end
    end
end

local function zoom_in()
    if deps.minimap ~= nil then
        Log.info("minimap zoom=" .. tostring(deps.minimap.zoom_in()))
    end
    force_update("zoom_in")
end

local function zoom_out()
    if deps.minimap ~= nil then
        Log.info("minimap zoom=" .. tostring(deps.minimap.zoom_out()))
    end
    force_update("zoom_out")
end

local function toggle_rotation()
    if deps.minimap ~= nil then
        Log.info("minimap rotation " .. (deps.minimap.toggle_rotation() and "enabled" or "disabled"))
    end
    force_update("rotate_minimap")
end

local function toggle_map_layer()
    if deps.minimap ~= nil and type(deps.minimap.toggle_map_layer) == "function" then
        Log.info("minimap layer=" .. tostring(deps.minimap.toggle_map_layer()))
    end
    force_update("map_layer")
end

local function toggle_map_layers()
    if deps.map_layers ~= nil and type(deps.map_layers.toggle_enabled) == "function" then
        local enabled = deps.map_layers.toggle_enabled()
        if deps.minimap ~= nil then
            deps.minimap.mark_dirty("map_layers_toggle")
        end
        Log.info("map layers " .. (enabled and "enabled" or "disabled"))
    end
    force_update("map_layers_toggle")
end

local function scan_structures()
    local playerState = current_player_state()
    if playerState == nil or playerState.position == nil then
        Log.warn("structure scan skipped: local player position unavailable")
        return
    end
    if deps.structure_scanner == nil or type(deps.structure_scanner.scan_nearby_structures) ~= "function" then
        Log.warn("structure scanner unavailable")
        return
    end
    local radius = tonumber(MapConfig.mapLayers.scanRadius or 14000.0) or 14000.0
    local structures = deps.structure_scanner.scan_nearby_structures(playerState, radius) or {}
    local added = 0
    if deps.map_layers ~= nil and type(deps.map_layers.add_scanned_structures) == "function" then
        added = deps.map_layers.add_scanned_structures(structures)
    end
    if deps.minimap ~= nil then
        deps.minimap.mark_dirty("structure_scan")
    end
    Log.info("structure scan accepted=" .. tostring(#structures) .. " added=" .. tostring(added))
    force_update("structure_scan")
end

local function toggle_grid()
    if deps.minimap ~= nil then
        Log.info("grid " .. (deps.minimap.toggle_grid() and "enabled" or "disabled"))
    end
    force_update("grid")
end

local function reset_exploration()
    if deps.exploration ~= nil then
        Input.request_reset_exploration(deps.exploration)
    end
end

local function report_debug()
    if type(deps.report_debug) == "function" then
        deps.report_debug()
    end
end

local function call_dep(name)
    return function()
        local fn = deps[name]
        if type(fn) == "function" then
            fn()
        end
        force_update(name)
    end
end

local function register_keybind(keyName, label, callback)
    if keyName == nil or keyName == false or tostring(keyName) == "" then
        return false
    end
    local register = RegisterKeyBind or RegisterKeyBindAsync
    if type(register) ~= "function" then
        Log.warn("RegisterKeyBind is not available; keybind skipped: " .. tostring(label))
        return false
    end
    local keyValue = resolve_key(keyName)
    local wrapped = function()
        local t = os.clock()
        local last = lastKeyAt[label] or 0
        if t - last < 0.25 then
            return
        end
        lastKeyAt[label] = t
        local ok, err = pcall(callback)
        if not ok then
            Log.warn("keybind failed " .. tostring(label) .. ": " .. tostring(err))
        end
    end
    local attempts = {
        function() register(keyValue, wrapped) end,
        function() register(keyName, wrapped) end
    }
    for _, attempt in ipairs(attempts) do
        if pcall(attempt) then
            Log.debug("registered keybind " .. tostring(keyName) .. " for " .. tostring(label))
            return true
        end
    end
    Log.warn("keybind registration failed: " .. tostring(label) .. " key=" .. tostring(keyName))
    return false
end

local function register_numpad_keybind(keyName, label, callback)
    if type(Key) ~= "table" or keyName == nil or Key[keyName] == nil then
        Log.warn("numpad key unavailable: " .. tostring(keyName))
        return false
    end

    local keyValue = Key[keyName]
    local wrapped = function()
        local t = os.clock()
        local last = lastKeyAt[label] or 0
        if t - last < 0.25 then
            return
        end
        lastKeyAt[label] = t
        local ok, err = pcall(callback)
        if not ok then
            Log.warn("numpad keybind failed " .. tostring(label) .. ": " .. tostring(err))
        end
    end

    if type(RegisterKeyBindAsync) == "function" then
        local ok = pcall(function()
            RegisterKeyBindAsync(keyValue, {}, wrapped)
        end)
        if ok then
            Log.debug("registered numpad keybind " .. tostring(keyName) .. " for " .. tostring(label))
            return true
        end
    end

    if type(RegisterKeyBind) == "function" then
        local ok = pcall(function()
            RegisterKeyBind(keyValue, wrapped)
        end)
        if ok then
            Log.debug("registered numpad keybind " .. tostring(keyName) .. " for " .. tostring(label))
            return true
        end
    end

    Log.warn("numpad keybind registration failed: " .. tostring(label) .. " key=" .. tostring(keyName))
    return false
end

function Input.init(options)
    deps = options or {}
end

function Input.register_keybinds()
    local controls = MapConfig.controls or {}
    Log.info("Registering stable minimap keybinds")
    register_keybind(controls.toggleMinimapKey or Config.minimapToggleKey or "N", "toggle minimap", toggle_minimap)
    local addMarkerKey = controls.addMarkerKey
    if addMarkerKey == nil then
        addMarkerKey = Config.addMarkerKey
    end
    if addMarkerKey ~= false and addMarkerKey ~= nil and tostring(addMarkerKey) ~= "" then
        register_keybind(addMarkerKey, "add marker", add_marker)
    end
    register_keybind(controls.removeMarkerKey or Config.removeMarkerKey, "remove marker", remove_marker)
    local numpadKeys = {
        "NUM_ONE",
        "NUM_TWO",
        "NUM_THREE",
        "NUM_FOUR",
        "NUM_FIVE",
        "NUM_SIX",
        "NUM_SEVEN",
        "NUM_EIGHT",
        "NUM_NINE"
    }
    for slot, keyName in ipairs(numpadKeys) do
        register_numpad_keybind(keyName, "add marker " .. tostring(slot), add_marker_slot(slot))
    end
    register_numpad_keybind("MULTIPLY", "sync emission blast", timer_call("record_blast"))
    register_numpad_keybind("ADD", "emission cycle plus", timer_adjust(1))
    register_numpad_keybind("SUBTRACT", "emission cycle minus", timer_adjust(-1))
    register_numpad_keybind("DIVIDE", "reset emission cycle", timer_call("cancel"))
    register_keybind(controls.listMarkersKey or Config.listMarkersKey, "list markers", list_markers)
    register_keybind(controls.debugPositionKey or Config.debugPositionKey, "debug position", debug_position)
    register_keybind(controls.helpKey or Config.helpKey, "help", print_help)
    register_keybind(controls.scanClassesKey or Config.scanClassesKey, "scan classes", call_dep("scan_classes"))
    register_keybind(controls.uiScannerKey or Config.runtimeUiScanKey, "runtime UI scan", call_dep("runtime_ui_scan"))
    register_keybind(controls.probeUiKey or Config.uiProbeKey, "probe ui", call_dep("probe_ui"))
    register_keybind(controls.hookWidgetKey or Config.widgetHookKey, "hook widget", call_dep("hook_widget"))
    register_keybind(controls.reportDebugKey or Config.backendReportKey, "debug report", report_debug)
    register_keybind(controls.scanStructuresKey, "scan structures", scan_structures)
    register_keybind(controls.toggleMapLayersKey, "toggle map layers", toggle_map_layers)
    register_keybind(controls.rotateMinimapKey or Config.rotateMinimapKey, "rotate minimap", toggle_rotation)
    register_keybind(controls.toggleMapLayerKey or Config.toggleMapLayerKey, "map layer", toggle_map_layer)
    register_keybind(controls.toggleGridKey or Config.gridKey, "grid", toggle_grid)
    register_keybind(controls.toggleFogDebugKey or Config.fogDebugKey, "fog debug", Input.toggle_fog_debug)
    register_keybind(controls.resetExplorationKey or Config.resetExplorationKey, "reset exploration", reset_exploration)
    local zoomInKey = controls.zoomInKey
    if zoomInKey == nil then zoomInKey = Config.zoomInKey end
    if zoomInKey ~= false and zoomInKey ~= nil and tostring(zoomInKey) ~= "" then
        register_keybind(zoomInKey, "zoom in", zoom_in)
    end
    local zoomInAltKey = controls.zoomInAltKey
    if zoomInAltKey == nil then zoomInAltKey = Config.zoomInAltKey end
    if zoomInAltKey ~= false and zoomInAltKey ~= nil and tostring(zoomInAltKey) ~= "" then
        register_keybind(zoomInAltKey, "zoom in alt", zoom_in)
    end
    local zoomOutKey = controls.zoomOutKey
    if zoomOutKey == nil then zoomOutKey = Config.zoomOutKey end
    if zoomOutKey ~= false and zoomOutKey ~= nil and tostring(zoomOutKey) ~= "" then
        register_keybind(zoomOutKey, "zoom out", zoom_out)
    end
    local zoomOutAltKey = controls.zoomOutAltKey
    if zoomOutAltKey == nil then zoomOutAltKey = Config.zoomOutAltKey end
    if zoomOutAltKey ~= false and zoomOutAltKey ~= nil and tostring(zoomOutAltKey) ~= "" then
        register_keybind(zoomOutAltKey, "zoom out alt", zoom_out)
    end
end

return Input
