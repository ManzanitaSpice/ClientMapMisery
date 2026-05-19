local Log = require("log")
local Safe = require("safe")

local Scanner = {}
local lastResults = nil

local keywords = {
    "HUD", "UI", "Widget", "UserWidget", "WBP", "WB_", "Overlay", "Viewport",
    "Canvas", "Crosshair", "Status", "Inventory", "Map", "Compass", "Minimap",
    "MiniMap", "Marker"
}

local candidateFunctions = {
    "Construct", "PreConstruct", "OnInitialized", "Tick", "NativeTick",
    "Paint", "OnPaint", "NativePaint", "AddToViewport", "SetVisibility",
    "SetRenderOpacity"
}

local function unwrap(value)
    if value ~= nil and (type(value) == "userdata" or type(value) == "table") then
        local ok, inner = pcall(function()
            if value.get ~= nil then return value:get() end
            if value.Get ~= nil then return value:Get() end
            return value
        end)
        if ok and inner ~= nil then return inner end
    end
    return value
end

local function name_of(object)
    object = unwrap(object)
    if object == nil then return "nil" end
    local attempts = {
        function() return object:GetFullName() end,
        function() return object:GetName() end,
        function() return tostring(object) end
    }
    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then return tostring(value) end
    end
    return tostring(object)
end

local function class_of(object)
    object = unwrap(object)
    if object == nil then return nil end
    local ok, classObject = pcall(function()
        if object.GetClass ~= nil then return object:GetClass() end
        return object.Class
    end)
    if ok and classObject ~= nil then return name_of(classObject) end
    return nil
end

local function outer_of(object)
    object = unwrap(object)
    if object == nil then return nil end
    local attempts = {
        function() return object:GetOuter() end,
        function() return object.Outer end
    }
    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then return name_of(value) end
    end
    return nil
end

local function has_keyword(text)
    local lowered = string.lower(tostring(text or ""))
    for _, keyword in ipairs(keywords) do
        if lowered:find(string.lower(keyword), 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function function_flags(object)
    local flags = {}
    object = unwrap(object)
    for _, functionName in ipairs(candidateFunctions) do
        local ok, value = pcall(function()
            return object and object[functionName]
        end)
        if ok and value ~= nil then
            table.insert(flags, functionName)
        end
    end
    return flags
end

local function visible_state(object)
    object = unwrap(object)
    if object == nil then return "unknown" end
    local attempts = {
        function()
            if object.IsInViewport ~= nil then return "IsInViewport=" .. tostring(object:IsInViewport()) end
        end,
        function()
            if object.IsVisible ~= nil then return "IsVisible=" .. tostring(object:IsVisible()) end
        end,
        function()
            if object.GetVisibility ~= nil then return "Visibility=" .. tostring(object:GetVisibility()) end
        end,
        function()
            if object.Visibility ~= nil then return "VisibilityProperty=" .. tostring(object.Visibility) end
        end
    }
    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then return tostring(value) end
    end
    return "unknown"
end

local function category_for(name, className)
    local text = string.lower(tostring(name) .. " " .. tostring(className))
    if text:find("player", 1, true) or text:find("pawn", 1, true) or text:find("controller", 1, true) then
        return "player"
    end
    if text:find("hud", 1, true) then
        return "hud"
    end
    if text:find("viewport", 1, true) then
        return "viewport"
    end
    if text:find("map", 1, true) or text:find("compass", 1, true) or text:find("marker", 1, true) or text:find("mini", 1, true) then
        return "map_related"
    end
    if text:find("widget", 1, true) or text:find("wbp", 1, true) or text:find("ui", 1, true) or text:find("overlay", 1, true) or text:find("canvas", 1, true) then
        return "widgets"
    end
    return "unknown"
end

local function score_candidate(name, className, flags, visible)
    local text = string.lower(tostring(name) .. " " .. tostring(className))
    local score = 0
    if text:find("/game/", 1, true) then score = score + 60 end
    if text:find("wbp", 1, true) or text:find("wb_", 1, true) then score = score + 55 end
    if text:find("userwidget", 1, true) then score = score + 45 end
    if text:find("/script/misery", 1, true) then score = score + 40 end
    if text:find("hud", 1, true) then score = score + 35 end
    if text:find("overlay", 1, true) or text:find("viewport", 1, true) or text:find("canvas", 1, true) then score = score + 25 end
    if text:find("map", 1, true) or text:find("compass", 1, true) or text:find("mini", 1, true) then score = score + 20 end
    if tostring(visible):find("true", 1, true) then score = score + 25 end
    score = score + (#flags * 5)
    if text:find("delegate", 1, true) or text:find("scriptstruct", 1, true) or text:find("enum ", 1, true) then score = score - 80 end
    if text:find("/script/slate", 1, true) then score = score - 35 end
    return score
end

local function get_helpers()
    local ok, helpers = pcall(require, "UEHelpers")
    if ok and type(helpers) == "table" then return helpers end
    return nil
end

local function add_object(results, seen, object, source)
    object = unwrap(object)
    if not Safe.is_valid_object(object) then return end
    local name = name_of(object)
    local className = class_of(object) or "unknown-class"
    if not has_keyword(name) and not has_keyword(className) then return end
    local key = name .. "|" .. className
    if seen[key] then return end
    seen[key] = true

    local flags = function_flags(object)
    local visible = visible_state(object)
    local item = {
        object = object,
        name = name,
        className = className,
        outer = outer_of(object) or "unknown",
        visible = visible,
        functions = flags,
        category = category_for(name, className),
        source = source,
        score = score_candidate(name, className, flags, visible)
    }
    table.insert(results[item.category], item)
    table.insert(results.all, item)
end

local function append_file(line)
    local path = "ue4ss/Mods/ClientMap/ClientMap_runtime_ui_scan.log"
    if type(_G.ClientMapModDir) == "string" and _G.ClientMapModDir ~= "" then
        path = _G.ClientMapModDir .. "/ClientMap_runtime_ui_scan.log"
    end
    pcall(function()
        local file = io.open(path, "a")
        if file ~= nil then
            file:write(os.date("!%Y-%m-%dT%H:%M:%SZ") .. " [ClientMap] " .. tostring(line) .. "\n")
            file:close()
        end
    end)
end

function Scanner.scan()
    Log.info("UI runtime scanner started; run this inside a loaded save for best results")
    append_file("----- UI runtime scanner start -----")

    local results = { player = {}, hud = {}, widgets = {}, viewport = {}, map_related = {}, unknown = {}, all = {} }
    local seen = {}
    local helpers = get_helpers()

    if helpers ~= nil and type(helpers.GetPlayerController) == "function" then
        local controller = Safe.safe_call("UI scanner GetPlayerController", function() return helpers.GetPlayerController() end)
        add_object(results, seen, controller, "UEHelpers.GetPlayerController")
        local pawn = Safe.try_get_property(controller, "Pawn") or Safe.try_call_method(controller, "GetPawn")
        add_object(results, seen, pawn, "PlayerController.Pawn")
        local hud = Safe.try_get_property(controller, "MyHUD") or Safe.try_get_property(controller, "HUD") or Safe.try_call_method(controller, "GetHUD")
        add_object(results, seen, hud, "PlayerController.MyHUD/GetHUD")
        Log.info("UI scanner PlayerController=" .. name_of(controller))
        Log.info("UI scanner Pawn=" .. name_of(pawn))
        Log.info("UI scanner HUD=" .. name_of(hud))
    end

    if type(ForEachUObject) == "function" then
        Safe.safe_call("UI scanner ForEachUObject", function()
            ForEachUObject(function(object)
                local name = name_of(object)
                local className = class_of(object) or ""
                if has_keyword(name) or has_keyword(className) then
                    add_object(results, seen, object, "ForEachUObject")
                end
            end)
        end)
    end

    table.sort(results.all, function(a, b)
        if a.score == b.score then return a.name < b.name end
        return a.score > b.score
    end)

    for _, category in ipairs({ "player", "hud", "widgets", "viewport", "map_related", "unknown" }) do
        table.sort(results[category], function(a, b)
            if a.score == b.score then return a.name < b.name end
            return a.score > b.score
        end)
        Log.info("UI scanner category " .. category .. ": " .. tostring(#results[category]))
        append_file("category " .. category .. ": " .. tostring(#results[category]))
        for i = 1, math.min(#results[category], 35) do
            local item = results[category][i]
            local line = string.format("[%s] score=%d visible=%s source=%s name=%s class=%s outer=%s funcs=%s",
                category,
                tonumber(item.score or 0) or 0,
                tostring(item.visible),
                tostring(item.source),
                tostring(item.name),
                tostring(item.className),
                tostring(item.outer),
                table.concat(item.functions or {}, ","))
            Log.info("  " .. line)
            append_file(line)
        end
    end

    append_file("----- UI runtime scanner end -----")
    lastResults = results
    return results
end

function Scanner.get_last_results()
    return lastResults
end

return Scanner
