local MapConfig = require("map_config")
local Log = require("log")
local Safe = require("safe")
local MapMath = require("map_math")

local UpdateLoop = {}

local deps = {}
local state = {
    initialized = false,
    running = false,
    tickSource = "none",
    lastTickAt = 0,
    lastPlayerState = nil,
    lastPlayerCell = nil,
    lastExplorationChanged = 0,
    tickCount = 0,
    renderCount = 0,
    fallbackReported = false,
    asyncLoopStarted = false,
    mapGeneration = 1,
    lastMapResetAt = -999,
    lastMapSignature = nil,
    lastMapPosition = nil,
    lastMapChangeReason = "none",
    pendingAddMarker = nil,
    pendingRemoveMarker = false,
    pendingRemoveMarkerSlot = nil,
    pendingClearMarkers = false,
    lastDeathMarkerAt = -999,
    inTick = false,
    invalidPlayerSince = nil,
    lastValidPlayerAt = -999,
    playerUnavailableLogged = false
}

local function now()
    return os.clock()
end

local function player_cell(playerState)
    if type(playerState) ~= "table" or type(playerState.position) ~= "table" then
        return nil
    end
    local cx, cy = MapMath.world_to_cell(playerState.position, MapConfig.exploration.cellSize)
    if cx == nil or cy == nil then
        return nil
    end
    return MapMath.cell_key(cx, cy), cx, cy
end

local function load_player_state()
    if deps.player_tracker == nil then
        return nil
    end
    if type(deps.player_tracker.get_player_state) == "function" then
        return deps.player_tracker.get_player_state()
    end
    if type(deps.player_tracker.update) == "function" then
        return deps.player_tracker.update()
    end
    return nil
end

local function position_signature(playerState)
    local pos = playerState and playerState.position
    if type(pos) ~= "table" then
        return nil
    end
    local actorName = tostring(pos.actorName or "")
    local level = actorName:match("(/Game/.-):PersistentLevel") or actorName:match("([^%s]+:PersistentLevel)") or ""
    local source = tostring(playerState.source or pos.source or "")
    return level .. "|" .. source
end

local function detect_map_change(playerState)
    if MapConfig.minimap.autoResetExplorationOnMapChange ~= true then
        return false, "disabled"
    end
    local pos = playerState and playerState.position
    if type(pos) ~= "table" then
        return false, "no_player"
    end

    local signature = position_signature(playerState)
    if state.lastMapPosition == nil then
        state.lastMapPosition = { x = pos.x, y = pos.y, z = pos.z or 0 }
        state.lastMapSignature = signature
        return false, "baseline"
    end

    local current = now()
    local cooldown = tonumber(MapConfig.minimap.mapChangeCooldownSeconds or 10.0) or 10.0
    if current - (state.lastMapResetAt or -999) < cooldown then
        state.lastMapPosition = { x = pos.x, y = pos.y, z = pos.z or 0 }
        state.lastMapSignature = signature
        return false, "cooldown"
    end

    local distance = MapMath.world_distance_2d(state.lastMapPosition, pos)
    local threshold = tonumber(MapConfig.minimap.mapChangeDistanceThreshold or 90000.0) or 90000.0
    local signatureChanged = state.lastMapSignature ~= nil and signature ~= nil and signature ~= state.lastMapSignature

    state.lastMapPosition = { x = pos.x, y = pos.y, z = pos.z or 0 }
    state.lastMapSignature = signature

    if distance >= threshold then
        return true, string.format("position_jump_%.0f", distance)
    end
    if signatureChanged and distance >= threshold * 0.25 then
        return true, "map_signature_changed"
    end
    return false, "same_map"
end

local function reset_local_map_state(reason, playerState, deltaTime)
    state.mapGeneration = state.mapGeneration + 1
    state.lastMapResetAt = now()
    state.lastMapChangeReason = tostring(reason or "unknown")

    if deps.exploration ~= nil and type(deps.exploration.reset_exploration) == "function" then
        deps.exploration.reset_exploration("dynamic_map_generation_" .. tostring(state.mapGeneration))
        if type(deps.exploration.update) == "function" then
            deps.exploration.update(playerState, deltaTime or 0)
        end
        if type(deps.exploration.force_save) == "function" then
            deps.exploration.force_save()
        end
    end

    if MapConfig.minimap.resetMarkersOnMapChange ~= false and deps.markers ~= nil and type(deps.markers.clear_all) == "function" then
        deps.markers.clear_all()
        if deps.storage ~= nil and type(deps.storage.save_markers) == "function" then
            pcall(function()
                deps.storage.save_markers(deps.markers.get_all_markers())
            end)
        end
        if type(deps.markers.clear_dirty) == "function" then
            deps.markers.clear_dirty()
        end
    end

    if MapConfig.minimap.resetStructuresOnMapChange ~= false and deps.map_layers ~= nil and type(deps.map_layers.clear_structures) == "function" then
        deps.map_layers.clear_structures()
    end

    if deps.minimap ~= nil then
        deps.minimap.mark_dirty("dynamic_map_change")
    end

    Log.warn("Dynamic map change detected; local map reset generation=" .. tostring(state.mapGeneration) .. " reason=" .. tostring(reason))
end

local function add_death_marker_at(position, reason)
    if MapConfig.minimap.deathMarkerOnPositionJump ~= true then
        return false
    end
    if deps.markers == nil or type(deps.markers.add_marker) ~= "function" then
        return false
    end
    if type(position) ~= "table" then
        return false
    end
    local current = now()
    if current - (state.lastDeathMarkerAt or -999) < 5.0 then
        return false
    end
    state.lastDeathMarkerAt = current
    local marker = nil
    local ok, err = pcall(function()
        marker = deps.markers.add_marker(position, "Muerte", { kind = "death", color = "yellow" })
    end)
    if not ok then
        Log.warn("death marker failed safely: " .. tostring(err))
        return false
    end
    if marker ~= nil then
        if deps.minimap ~= nil then
            deps.minimap.mark_dirty("death_marker")
        end
        Log.info("Death marker added from " .. tostring(reason or "position_jump"))
        return true
    end
    return false
end

local function detect_death_position_jump(playerState)
    local previous = state.lastPlayerState
    local prevPos = previous and previous.position
    local pos = playerState and playerState.position
    if type(prevPos) ~= "table" or type(pos) ~= "table" then
        return false
    end
    local threshold = tonumber(MapConfig.minimap.deathMarkerDistanceThreshold or 12000.0) or 12000.0
    if threshold <= 0 then
        return false
    end
    local distance = MapMath.world_distance_2d(prevPos, pos)
    if distance >= threshold then
        return add_death_marker_at(prevPos, string.format("position_jump_%.0f", distance))
    end
    return false
end

local function process_marker_requests(playerState)
    local changed = false
    if deps.markers == nil then
        state.pendingAddMarker = nil
        state.pendingRemoveMarker = false
        state.pendingClearMarkers = false
        return false
    end

    if state.pendingClearMarkers == true then
        state.pendingClearMarkers = false
        if type(deps.markers.clear_all) == "function" then
            local ok, err = pcall(function()
                deps.markers.clear_all()
            end)
            if ok then
                changed = true
            else
                Log.warn("deferred clear markers failed safely: " .. tostring(err))
            end
        end
    end

    if state.pendingRemoveMarker == true then
        state.pendingRemoveMarker = false
        if playerState ~= nil and playerState.position ~= nil and type(deps.markers.remove_nearest_marker) == "function" then
            local removed = nil
            local ok, err = pcall(function()
                removed = deps.markers.remove_nearest_marker(playerState.position)
            end)
            if ok and removed ~= nil then
                changed = true
            elseif not ok then
                Log.warn("deferred remove marker failed safely: " .. tostring(err))
            end
        end
    end

    if state.pendingRemoveMarkerSlot ~= nil then
        local slot = state.pendingRemoveMarkerSlot
        state.pendingRemoveMarkerSlot = nil
        if type(deps.markers.remove_marker_slot) == "function" then
            local removed = nil
            local ok, err = pcall(function()
                removed = deps.markers.remove_marker_slot(slot)
            end)
            if ok and removed ~= nil then
                changed = true
            elseif not ok then
                Log.warn("deferred remove marker slot failed safely: " .. tostring(err))
            end
        end
    end

    if state.pendingAddMarker ~= nil then
        local request = state.pendingAddMarker
        state.pendingAddMarker = nil
        if playerState ~= nil and playerState.position ~= nil and type(deps.markers.add_marker) == "function" then
            local marker = nil
            local ok, err = pcall(function()
                marker = deps.markers.add_marker(playerState.position, request.label, request.options)
            end)
            if ok and marker ~= nil then
                changed = true
            elseif not ok then
                Log.warn("deferred add marker failed safely: " .. tostring(err))
            end
        else
            Log.warn("cannot add marker: local player position unavailable")
        end
    end

    if changed and deps.minimap ~= nil then
        deps.minimap.mark_dirty("markers_changed")
    end
    return changed
end

local function update_minimap_safely(playerState, markers, deltaTime)
    if deps.minimap == nil then
        return
    end

    if deps.timer ~= nil then
        if type(deps.timer.update) == "function" then
            pcall(function()
                deps.timer.update(deltaTime or 0)
            end)
        end
        if type(deps.timer.get_state) == "function" and type(deps.minimap.set_timer_state) == "function" then
            deps.minimap.set_timer_state(deps.timer.get_state())
        end
    end

    local okUpdate, updateErr = pcall(function()
        deps.minimap.update(playerState, markers, deps.exploration)
    end)
    if not okUpdate then
        Log.warn("minimap update failed safely: " .. tostring(updateErr))
        return
    end

    if deps.map_layers ~= nil and type(deps.map_layers.consume_world_changed) == "function" then
        local okChanged, changed, generation = pcall(function()
            return deps.map_layers.consume_world_changed()
        end)
        if okChanged and changed then
            deps.minimap.mark_dirty("dynamic_world_changed")
            Log.info("Dynamic world change detected; preserving exploration generation=" .. tostring(generation))
        elseif not okChanged then
            Log.warn("map layer change check failed safely: " .. tostring(changed))
        end
    end

    local okRender, renderErr = pcall(function()
        deps.minimap.render(deps.renderer, playerState, markers)
    end)
    if okRender then
        state.renderCount = state.renderCount + 1
    else
        Log.warn("minimap render failed safely: " .. tostring(renderErr))
    end
end

function UpdateLoop.init(options)
    deps = options or {}
    state.initialized = true
    state.running = false
    state.tickSource = "none"
    state.lastTickAt = now()
    state.tickCount = 0
    state.renderCount = 0
    state.mapGeneration = 1
    state.lastMapResetAt = -999
    state.lastMapSignature = nil
    state.lastMapPosition = nil
    state.lastMapChangeReason = "none"
    state.pendingAddMarker = nil
    state.pendingRemoveMarker = false
    state.pendingRemoveMarkerSlot = nil
    state.pendingClearMarkers = false
    state.lastDeathMarkerAt = -999
    state.inTick = false
    state.invalidPlayerSince = nil
    state.lastValidPlayerAt = -999
    state.playerUnavailableLogged = false
    if deps.map_layers ~= nil and type(deps.map_layers.init) == "function" then
        deps.map_layers.init()
    end
    Log.info("UpdateLoop initialized")
end

function UpdateLoop.tick(deltaTime)
    if not state.running then
        return nil
    end
    if state.inTick then
        return state.lastPlayerState
    end
    state.inTick = true
    state.tickCount = state.tickCount + 1

    local playerState = load_player_state()
    local current = now()
    local playerValid = playerState ~= nil and type(playerState.position) == "table"
    if playerValid then
        state.invalidPlayerSince = nil
        state.lastValidPlayerAt = current
        state.playerUnavailableLogged = false
    else
        if state.invalidPlayerSince == nil then
            state.invalidPlayerSince = current
        end
        local grace = tonumber(MapConfig.rendering.invalidPlayerGraceSeconds or 0.75) or 0.75
        if current - state.invalidPlayerSince > grace then
            if not state.playerUnavailableLogged then
                Log.warn("player unavailable; pausing stale player updates until respawn/load completes")
                state.playerUnavailableLogged = true
            end
            playerState = nil
        else
            playerState = state.lastPlayerState
        end
    end

    local markers = {}
    if deps.markers ~= nil and type(deps.markers.get_all_markers) == "function" then
        markers = deps.markers.get_all_markers()
    end

    if playerState ~= nil then
        if detect_death_position_jump(playerState) and deps.markers ~= nil and type(deps.markers.get_all_markers) == "function" then
            markers = deps.markers.get_all_markers()
        end
        local mapChanged, mapReason = detect_map_change(playerState)
        if mapChanged then
            reset_local_map_state(mapReason, playerState, deltaTime)
            if deps.markers ~= nil and type(deps.markers.get_all_markers) == "function" then
                markers = deps.markers.get_all_markers()
            else
                markers = {}
            end
        end
    end

    if process_marker_requests(playerState) and deps.markers ~= nil and type(deps.markers.get_all_markers) == "function" then
        markers = deps.markers.get_all_markers()
    end

    local explorationChanged = 0
    if playerState ~= nil and deps.exploration ~= nil then
        local okExplore, exploreResult = pcall(function()
            return deps.exploration.update(playerState, deltaTime or 0) or 0
        end)
        if okExplore then
            explorationChanged = exploreResult or 0
        else
            Log.warn("exploration update failed safely: " .. tostring(exploreResult))
        end
        state.lastExplorationChanged = explorationChanged
        if explorationChanged > 0 and deps.minimap ~= nil then
            deps.minimap.mark_dirty("exploration")
            Log.info("Exploration cells updated: " .. tostring(explorationChanged))
        end
        if type(deps.exploration.autosave_if_needed) == "function" then
            local okSave, saveErr = pcall(function()
                deps.exploration.autosave_if_needed()
            end)
            if not okSave then
                Log.warn("exploration autosave failed safely: " .. tostring(saveErr))
            end
        end
    end

    if playerState ~= nil then
        local key = player_cell(playerState)
        if key ~= nil and key ~= state.lastPlayerCell then
            state.lastPlayerCell = key
        end
        state.lastPlayerState = playerState
    end

    update_minimap_safely(playerState, markers, deltaTime)

    if deps.markers ~= nil and deps.storage ~= nil and type(deps.markers.is_dirty) == "function" and deps.markers.is_dirty() then
        local ok, err = pcall(function()
            deps.storage.save_markers(deps.markers.get_all_markers())
        end)
        if ok then
            if type(deps.markers.clear_dirty) == "function" then
                deps.markers.clear_dirty()
            end
        else
            Log.warn("marker autosave failed safely: " .. tostring(err))
        end
    end

    state.inTick = false
    return playerState
end

function UpdateLoop.force_update(reason)
    if deps.minimap ~= nil then
        deps.minimap.mark_dirty(reason or "force")
    end
    local current = now()
    local delta = current - (state.lastTickAt or current)
    state.lastTickAt = current
    local ok, result = pcall(function()
        return UpdateLoop.tick(delta)
    end)
    if ok then
        return result
    end
    state.inTick = false
    Log.warn("force update failed safely: " .. tostring(result))
    return nil
end

function UpdateLoop.request_add_marker(label, options)
    state.pendingAddMarker = {
        label = label or "Manual marker",
        options = type(options) == "table" and options or { kind = "manual", color = "red" }
    }
    return true
end

function UpdateLoop.request_remove_marker()
    state.pendingRemoveMarker = true
    return true
end

function UpdateLoop.request_remove_marker_slot(slot)
    state.pendingRemoveMarkerSlot = math.floor(tonumber(slot or 0) or 0)
    return state.pendingRemoveMarkerSlot >= 1 and state.pendingRemoveMarkerSlot <= 9
end

function UpdateLoop.request_clear_markers()
    state.pendingClearMarkers = true
    return true
end

local function register_hook_tick(hookName, tickSource)
    if type(RegisterHook) ~= "function" then
        return false
    end
    local ok = pcall(function()
        RegisterHook(hookName, function()
            local current = now()
            local maxFps = tonumber(MapConfig.rendering.maxFps or 20) or 20
            local minInterval = 1.0 / math.max(maxFps, 1)
            if current - state.lastTickAt >= minInterval then
                local delta = current - state.lastTickAt
                state.lastTickAt = current
                local ok, err = pcall(function()
                    UpdateLoop.tick(delta)
                end)
                if not ok then
                    state.inTick = false
                    Log.warn("tick hook failed safely: " .. tostring(err))
                end
            end
        end)
    end)
    if ok then
        state.tickSource = tickSource
        Log.info("Tick source: " .. tostring(tickSource))
        return true
    end
    return false
end

local function register_fallback_pulse_hooks()
    if type(RegisterHook) ~= "function" then
        return false
    end
    local hooks = {
        "/Script/Engine.PlayerController:ReceiveTick",
        "/Script/Engine.Pawn:ReceiveTick",
        "/Script/Engine.Character:ReceiveTick",
        "/Script/Engine.HUD:DrawHUD",
        "/Script/Engine.HUD:ReceiveDrawHUD",
        "/Script/Engine.GameViewportClient:PostRender"
    }
    local registered = 0
    for _, hookName in ipairs(hooks) do
        local ok = pcall(function()
            RegisterHook(hookName, function()
                local current = now()
                local interval = tonumber(MapConfig.rendering.fallbackForceUpdateSeconds or 0.10) or 0.10
                if current - state.lastTickAt >= interval then
                    local delta = current - state.lastTickAt
                    state.lastTickAt = current
                    local okTick, tickErr = pcall(function()
                        UpdateLoop.tick(delta)
                    end)
                    if not okTick then
                        state.inTick = false
                        Log.warn("fallback tick failed safely: " .. tostring(tickErr))
                    end
                end
            end)
        end)
        if ok then
            registered = registered + 1
        end
    end
    if registered > 0 then
        Log.info("Fallback pulse hooks registered=" .. tostring(registered))
        return true
    end
    return false
end

local function tick_from_async_loop()
    if not state.running then
        return
    end
    local current = now()
    local maxFps = tonumber(MapConfig.rendering.maxFps or 30) or 30
    local minInterval = 1.0 / math.max(maxFps, 1)
    if current - state.lastTickAt >= minInterval then
        local delta = current - state.lastTickAt
        state.lastTickAt = current
        local ok, err = pcall(function()
            UpdateLoop.tick(delta)
        end)
        if not ok then
            state.inTick = false
            Log.warn("async tick failed safely: " .. tostring(err))
        end
    end
end

local function register_async_loop()
    if state.asyncLoopStarted then
        return true
    end
    local ms = math.max(16, tonumber(MapConfig.rendering.asyncLoopMilliseconds or 33) or 33)
    if type(LoopAsync) == "function" then
        local ok = pcall(function()
            LoopAsync(ms, function()
                tick_from_async_loop()
            end)
        end)
        if ok then
            state.asyncLoopStarted = true
            state.tickSource = "loop_async"
            Log.info("Async update loop: LoopAsync " .. tostring(ms) .. "ms")
            return true
        end
    end
    if type(ExecuteWithDelay) == "function" then
        local function pulse()
            tick_from_async_loop()
            if state.running then
                pcall(function()
                    ExecuteWithDelay(ms, pulse)
                end)
            end
        end
        local ok = pcall(function()
            ExecuteWithDelay(ms, pulse)
        end)
        if ok then
            state.asyncLoopStarted = true
            state.tickSource = "execute_with_delay"
            Log.info("Async update loop: ExecuteWithDelay " .. tostring(ms) .. "ms")
            return true
        end
    end
    return false
end

function UpdateLoop.start()
    if not state.initialized then
        UpdateLoop.init(deps)
    end
    if state.running then
        return true
    end
    state.running = true
    state.lastTickAt = now()

    local asyncLoop = register_async_loop()

    local hooked =
        register_hook_tick("/Script/Engine.PlayerController:PlayerTick", "player_tick") or
        register_hook_tick("/Script/Engine.PlayerController:ReceiveTick", "player_receive_tick") or
        register_hook_tick("/Script/Engine.Pawn:ReceiveTick", "pawn_tick") or
        register_hook_tick("/Script/Engine.Character:ReceiveTick", "character_tick") or
        register_hook_tick("/Script/Engine.Actor:ReceiveTick", "actor_tick")

    if not hooked then
        hooked = register_fallback_pulse_hooks()
    end

    if asyncLoop then
        hooked = true
    elseif hooked and state.tickSource == "none" then
        state.tickSource = "fallback_pulse"
    end

    if not hooked then
        state.tickSource = "fallback_input"
        if not state.fallbackReported then
            state.fallbackReported = true
            Log.warn("update_loop fallback: no realtime tick available")
        end
    end

    Log.info("UpdateLoop started")
    Log.info("Minimap realtime update: " .. (hooked and "enabled" or "fallback_input"))
    UpdateLoop.force_update("start")
    return true
end

function UpdateLoop.stop()
    state.running = false
end

function UpdateLoop.get_stats()
    local cellKey, cellX, cellY = player_cell(state.lastPlayerState)
    return {
        running = state.running,
        tickSource = state.tickSource,
        tickCount = state.tickCount,
        renderCount = state.renderCount,
        playerState = state.lastPlayerState,
        playerCellKey = cellKey,
        playerCellX = cellX,
        playerCellY = cellY,
        lastExplorationChanged = state.lastExplorationChanged,
        mapGeneration = state.mapGeneration,
        lastMapChangeReason = state.lastMapChangeReason
    }
end

return UpdateLoop
