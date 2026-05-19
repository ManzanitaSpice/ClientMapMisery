local MOD_NAME = "ClientMap"
local BOOT_LOG_NAME = "ClientMap_boot.log"
local bootLogPaths = {}

local function normalize_slashes(path)
    return tostring(path or ""):gsub("\\", "/")
end

local function get_script_dir()
    local ok, info = pcall(function()
        if debug and debug.getinfo then
            return debug.getinfo(1, "S")
        end
        return nil
    end)
    if not ok or info == nil or type(info.source) ~= "string" then
        return nil
    end
    local source = info.source
    if source:sub(1, 1) == "@" then
        source = source:sub(2)
    end
    return normalize_slashes(source):match("^(.*)/[^/]-$")
end

local function dirname(path)
    return normalize_slashes(path):match("^(.*)/[^/]-$")
end

local function setup_boot_log_paths()
    local scriptDir = get_script_dir()
    local modDir = scriptDir and dirname(scriptDir) or nil
    bootLogPaths = {}
    if modDir ~= nil and modDir ~= "" then
        _G.ClientMapModDir = modDir
        table.insert(bootLogPaths, modDir .. "/" .. BOOT_LOG_NAME)
    end
    table.insert(bootLogPaths, "ue4ss/Mods/ClientMap/" .. BOOT_LOG_NAME)
    table.insert(bootLogPaths, "Mods/ClientMap/" .. BOOT_LOG_NAME)
end

local function append_boot_log(message)
    local line = "[" .. MOD_NAME .. "] " .. tostring(message)
    print(line)
    for _, path in ipairs(bootLogPaths) do
        local ok, wrote = pcall(function()
            local file = io.open(path, "a")
            if file == nil then
                return false
            end
            file:write(os.date("!%Y-%m-%dT%H:%M:%SZ") .. " " .. line .. "\n")
            file:close()
            return true
        end)
        if ok and wrote then
            return
        end
    end
end

local function ensure_require_path()
    local scriptDir = get_script_dir()
    local candidates = {}
    if scriptDir ~= nil and scriptDir ~= "" then
        table.insert(candidates, scriptDir .. "/?.lua")
        table.insert(candidates, scriptDir .. "/?/init.lua")
    end
    table.insert(candidates, "?.lua")
    table.insert(candidates, "Scripts/?.lua")
    table.insert(candidates, "ue4ss/Mods/ClientMap/Scripts/?.lua")
    table.insert(candidates, "Mods/ClientMap/Scripts/?.lua")
    local currentPath = tostring(package.path or "")
    for _, candidate in ipairs(candidates) do
        if not currentPath:find(candidate, 1, true) then
            currentPath = candidate .. ";" .. currentPath
        end
    end
    package.path = currentPath
end

setup_boot_log_paths()
append_boot_log("main.lua entered")
ensure_require_path()

local Log = require("log")
local Safe = require("safe")
local Config = require("config")
local MapConfig = require("map_config")
local Storage = require("storage")
local ExplorationStorage = require("exploration_storage")
local Markers = require("markers")
local PlayerTracker = require("player_tracker")
local Minimap = require("minimap")
local Exploration = require("exploration")
local Fog = require("fog_of_war")
local MapRenderer = require("map_renderer")
local RenderBackend = require("render_backend")
local UpdateLoop = require("update_loop")
local Input = require("input")
local Timer = require("timer")
local MapLayers = require("map_layers")
local ClassScanner = nil
local UiRuntimeScanner = nil
local HudProbe = nil
local UMGProbe = nil
local WidgetHooker = nil
local StructureScanner = nil

local runtimeInitialized = false
local bootstrapRegistered = false
local lastDeathMarkerAt = -999

Log.info("Loaded")
Log.info("Mode: minimap-only")
Log.info("Initializing minimap systems")

local function is_real_loaded_save_player(playerState)
    local pos = playerState and playerState.position
    if type(pos) ~= "table" then
        return false
    end
    local actorName = tostring(pos.actorName or playerState.source or "")
    local lower = string.lower(actorName)
    if lower:find("menu", 1, true) or lower:find("playtestbegin", 1, true) then
        return false
    end
    return true
end

local function scan_classes()
    if ClassScanner ~= nil then
        ClassScanner.scan()
    end
    if MapRenderer ~= nil and type(MapRenderer.scan_render_functions) == "function" then
        MapRenderer.scan_render_functions()
    end
end

local function runtime_ui_scan()
    if UiRuntimeScanner ~= nil then
        UiRuntimeScanner.scan()
    end
end

local function probe_ui()
    if HudProbe ~= nil then
        HudProbe.probe()
    end
    if UMGProbe ~= nil then
        UMGProbe.probe()
    end
end

local function hook_widget()
    if WidgetHooker ~= nil and UMGProbe ~= nil then
        local candidate = UMGProbe.get_best_candidate()
        if candidate == nil then
            candidate = UMGProbe.probe()
        end
        WidgetHooker.hook(candidate)
    end
end

local function add_death_marker()
    local now = os.clock()
    if now - lastDeathMarkerAt < 5.0 then
        return false
    end
    local loopStats = UpdateLoop.get_stats()
    local playerState = loopStats and loopStats.playerState or PlayerTracker.get_state()
    if playerState == nil or playerState.position == nil then
        return false
    end
    lastDeathMarkerAt = now
    Markers.add_marker(playerState.position, "Muerte", { kind = "death", color = "yellow" })
    Storage.save_markers(Markers.get_all_markers())
    Minimap.mark_dirty("death_marker")
    UpdateLoop.force_update("death_marker")
    Log.info("Death marker added")
    return true
end

local function on_widget_event(label, name, className)
    local text = string.lower(tostring(label or "") .. " " .. tostring(name or "") .. " " .. tostring(className or ""))
    if text:find("death", 1, true) or text:find("dead", 1, true) or text:find("muerte", 1, true) then
        add_death_marker()
    end
end

local function report_debug()
    local loopStats = UpdateLoop.get_stats()
    local playerState = loopStats.playerState
    local explorationStats = Exploration.get_stats()
    local minimapState = Minimap.get_state()
    local layerStats = MapLayers.get_stats()
    local scannerStats = StructureScanner and StructureScanner.get_stats and StructureScanner.get_stats() or { candidates = 0, accepted = 0 }
    local backend = RenderBackend.get_status()
    local markers = Markers.get_all_markers()
    Log.info("Mode = minimap-only")
    Log.info("Backend = " .. tostring(backend and backend.active or "unknown"))
    Log.info("Tick source = " .. tostring(loopStats.tickSource))
    if playerState ~= nil and playerState.position ~= nil then
        Log.info(string.format("Player pos = X=%.2f Y=%.2f Z=%.2f yaw=%.2f",
            tonumber(playerState.position.x or 0) or 0,
            tonumber(playerState.position.y or 0) or 0,
            tonumber(playerState.position.z or 0) or 0,
            tonumber(playerState.heading or 0) or 0))
    else
        Log.info("Player pos = unavailable")
    end
    Log.info("Player cell = " .. tostring(loopStats.playerCellKey))
    Log.info("Map generation = " .. tostring(loopStats.mapGeneration) .. " lastMapChange=" .. tostring(loopStats.lastMapChangeReason))
    Log.info("Minimap enabled = " .. tostring(Minimap.is_enabled()))
    Log.info("Minimap dirty = " .. tostring(minimapState.renderDirty) .. " reason=" .. tostring(minimapState.dirtyReason))
    Log.info("Explored cells = " .. tostring(explorationStats.exploredCells))
    Log.info("Fog dirty = " .. tostring(Exploration.get_dirty()))
    Log.info("Render cache dirty = " .. tostring(minimapState.renderDirty))
    Log.info("Markers = " .. tostring(#markers))
    Log.info("Map layers enabled = " .. tostring(layerStats.enabled))
    Log.info("Structures loaded = " .. tostring(layerStats.structures))
    Log.info("Structures drawn = " .. tostring(layerStats.lastDrawCount))
    Log.info("Structures hidden by fog = " .. tostring(layerStats.hiddenByFog))
    Log.info("Last structure scan candidates = " .. tostring(scannerStats.candidates))
    Log.info("Last structure scan accepted = " .. tostring(scannerStats.accepted))
    Log.info("Map layers dirty = " .. tostring(layerStats.dirty) .. " reason=" .. tostring(layerStats.dirtyReason))
end

local function initialize_runtime(reason)
    if runtimeInitialized then
        return true
    end

    local playerState = PlayerTracker.get_player_state()
    if not is_real_loaded_save_player(playerState) then
        Log.debug("runtime init waiting for loaded save/player reason=" .. tostring(reason))
        return false
    end

    runtimeInitialized = true
    Log.info("Save/player detected; initializing runtime reason=" .. tostring(reason))
    Markers.set_all_markers(Storage.load_markers())
    Exploration.init()
    Minimap.init()
    MapLayers.init()
    UpdateLoop.init({
        player_tracker = PlayerTracker,
        exploration = Exploration,
        markers = Markers,
        storage = Storage,
        minimap = Minimap,
        renderer = MapRenderer,
        map_layers = MapLayers,
        timer = Timer
    })
    Input.init({
        player_tracker = PlayerTracker,
        exploration = Exploration,
        markers = Markers,
        minimap = Minimap,
        storage = Storage,
        update_loop = UpdateLoop,
        timer = Timer,
        map_layers = MapLayers,
        structure_scanner = StructureScanner,
        scan_classes = scan_classes,
        runtime_ui_scan = runtime_ui_scan,
        probe_ui = probe_ui,
        hook_widget = hook_widget,
        report_debug = report_debug
    })
    Input.register_keybinds()
    Log.info("Native HUD/UMG hooks disabled; using external overlay renderer")
    UpdateLoop.start()
    Log.info("Ready")
    append_boot_log("runtime ready minimap-only")
    return true
end

local function register_bootstrap_hooks()
    if bootstrapRegistered or type(RegisterHook) ~= "function" then
        return
    end
    bootstrapRegistered = true
    local hooks = {
        "/Script/Engine.PlayerController:ClientRestart",
        "/Script/Engine.Actor:ReceiveTick"
    }
    for _, hookName in ipairs(hooks) do
        pcall(function()
            RegisterHook(hookName, function()
                if not runtimeInitialized then
                    initialize_runtime(hookName)
                end
            end)
            Log.debug("bootstrap hook registered: " .. tostring(hookName))
        end)
    end
end

register_bootstrap_hooks()
initialize_runtime("startup")
append_boot_log("startup completed")
