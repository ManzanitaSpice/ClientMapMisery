local Log = require("log")
local Safe = require("safe")
local RenderBackend = require("render_backend")

local UMGProbe = {}
local candidates = {}
local bestCandidate = nil

local keywords = {
    "HUD", "GameHUD", "MainHUD", "Overlay", "Viewport", "Crosshair", "Status",
    "Map", "Compass", "MiniMap", "Minimap", "Widget", "UserWidget", "WBP", "WB_"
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
    if object == nil then return "nil" end
    local ok, classObject = pcall(function()
        if object.GetClass ~= nil then return object:GetClass() end
        return object.Class
    end)
    if ok and classObject ~= nil then return name_of(classObject) end
    return "unknown-class"
end

local function contains_keyword(name, className)
    local text = string.lower(tostring(name) .. " " .. tostring(className))
    for _, keyword in ipairs(keywords) do
        if text:find(string.lower(keyword), 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function visible_state(object)
    object = unwrap(object)
    local attempts = {
        function() if object.IsInViewport ~= nil then return object:IsInViewport() end end,
        function() if object.IsVisible ~= nil then return object:IsVisible() end end,
        function() if object.GetVisibility ~= nil then return object:GetVisibility() end end
    }
    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then return tostring(value) end
    end
    return "unknown"
end

local function score(name, className, visible)
    local text = string.lower(tostring(name) .. " " .. tostring(className))
    local value = 0
    if text:find("/game/", 1, true) then value = value + 100 end
    if text:find("wbp", 1, true) or text:find("wb_", 1, true) then value = value + 90 end
    if text:find("userwidget", 1, true) then value = value + 80 end
    if text:find("/script/misery", 1, true) then value = value + 60 end
    if text:find("hud", 1, true) or text:find("gamehud", 1, true) or text:find("mainhud", 1, true) then value = value + 65 end
    if text:find("overlay", 1, true) or text:find("viewport", 1, true) then value = value + 45 end
    if text:find("crosshair", 1, true) or text:find("status", 1, true) then value = value + 35 end
    if text:find("map", 1, true) or text:find("compass", 1, true) or text:find("mini", 1, true) then value = value + 30 end
    if tostring(visible):find("true", 1, true) then value = value + 40 end
    if text:find("default__", 1, true) then value = value - 50 end
    if text:find("delegate", 1, true) or text:find("scriptstruct", 1, true) then value = value - 80 end
    return value
end

local function add_candidate(list, seen, object, source)
    object = unwrap(object)
    if not Safe.is_valid_object(object) then return end
    local name = name_of(object)
    local className = class_of(object)
    if not contains_keyword(name, className) then return end
    local key = name .. "|" .. className
    if seen[key] then return end
    seen[key] = true
    local visible = visible_state(object)
    table.insert(list, {
        object = object,
        name = name,
        className = className,
        visible = visible,
        source = source,
        score = score(name, className, visible)
    })
end

function UMGProbe.probe()
    candidates = {}
    bestCandidate = nil
    local seen = {}

    Log.info("UMG probe started; searching live UserWidget/widget-like objects")

    local directClasses = { "UserWidget", "Widget", "MiseryFocusableWidget", "WidgetBlueprintGeneratedClass" }
    for _, className in ipairs(directClasses) do
        Safe.safe_call("UMG probe FindAllOf " .. className, function()
            if type(FindAllOf) ~= "function" then return end
            local objects = FindAllOf(className)
            if type(objects) == "table" then
                for _, object in ipairs(objects) do
                    add_candidate(candidates, seen, object, "FindAllOf(" .. className .. ")")
                end
            end
        end)
    end

    if type(ForEachUObject) == "function" then
        Safe.safe_call("UMG probe ForEachUObject", function()
            ForEachUObject(function(object)
                local name = name_of(object)
                local className = class_of(object)
                if contains_keyword(name, className) then
                    add_candidate(candidates, seen, object, "ForEachUObject")
                end
            end)
        end)
    end

    table.sort(candidates, function(a, b)
        if a.score == b.score then return a.name < b.name end
        return a.score > b.score
    end)

    bestCandidate = candidates[1]
    RenderBackend.set_umg_candidate(bestCandidate)
    Log.info("UMG probe candidates=" .. tostring(#candidates))
    if bestCandidate ~= nil then
        Log.info("UMG probe best candidate: score=" .. tostring(bestCandidate.score) .. " visible=" .. tostring(bestCandidate.visible) .. " name=" .. tostring(bestCandidate.name) .. " class=" .. tostring(bestCandidate.className))
    else
        Log.warn("UMG probe found no useful widget candidate")
    end
    for i = 1, math.min(#candidates, 60) do
        local c = candidates[i]
        Log.info(string.format("  UMG candidate #%d score=%d visible=%s source=%s name=%s class=%s",
            i,
            tonumber(c.score or 0) or 0,
            tostring(c.visible),
            tostring(c.source),
            tostring(c.name),
            tostring(c.className)))
    end
    return bestCandidate, candidates
end

function UMGProbe.get_best_candidate()
    return bestCandidate
end

function UMGProbe.get_candidates()
    return candidates
end

function UMGProbe.get_status()
    return {
        bestCandidate = bestCandidate,
        count = #candidates
    }
end

return UMGProbe
