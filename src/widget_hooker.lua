local Log = require("log")
local Safe = require("safe")
local RenderBackend = require("render_backend")
local okConfig, Config = pcall(require, "config")
if not okConfig or type(Config) ~= "table" then
    Config = {}
end

local WidgetHooker = {}
local registered = {}
local counters = {}

local candidateFunctions = {
    { name = "Construct", kind = "construct" },
    { name = "OnInitialized", kind = "construct" },
    { name = "Tick", kind = "tick" },
    { name = "NativeTick", kind = "tick" },
    { name = "Paint", kind = "paint" },
    { name = "OnPaint", kind = "paint" },
    { name = "NativePaint", kind = "paint" }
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
    if object == nil then return nil end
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

local function clean_class_path(className)
    if type(className) ~= "string" then return nil end
    local value = className:gsub("^Class%s+", ""):gsub("^WidgetBlueprintGeneratedClass%s+", "")
    value = value:match("([^%s]+)$") or value
    if value == "" then return nil end
    return value
end

local function function_property_exists(object, functionName)
    object = unwrap(object)
    local ok, value = pcall(function()
        return object and object[functionName]
    end)
    return ok and value ~= nil
end

local function hook_targets_for(candidate, functionName)
    local targets = {}
    local className = candidate and (candidate.className or class_of(candidate.object))
    local objectName = candidate and (candidate.name or name_of(candidate.object))
    local cleanedClass = clean_class_path(className)
    local cleanedObject = clean_class_path(objectName)
    if cleanedClass ~= nil then table.insert(targets, cleanedClass .. ":" .. functionName) end
    if cleanedObject ~= nil then table.insert(targets, cleanedObject .. ":" .. functionName) end
    table.insert(targets, "/Script/UMG.UserWidget:" .. functionName)
    return targets
end

local function register_one(candidate, functionName, kind)
    if type(RegisterHook) ~= "function" then
        Log.warn("Widget hooker cannot hook: RegisterHook missing")
        return false
    end
    local candidateObject = unwrap(candidate and candidate.object)
    if not Safe.is_valid_object(candidateObject) then
        Log.warn("Widget hook skipped: candidate object invalid")
        return false
    end
    if not function_property_exists(candidateObject, functionName) and functionName ~= "Tick" and functionName ~= "Construct" then
        Log.debug("Widget hook skipped missing function property " .. tostring(functionName) .. " on " .. tostring(candidate.name))
    end

    for _, target in ipairs(hook_targets_for(candidate, functionName)) do
        local key = target
        if registered[key] then return true end
        local ok, err = pcall(function()
            RegisterHook(target, function(Context)
                counters[key] = (counters[key] or 0) + 1
                RenderBackend.mark_widget_hook_call(kind)
                if counters[key] <= 5 then
                    Log.info("Widget " .. tostring(kind) .. " call: " .. tostring(target) .. " context=" .. tostring(name_of(Context)))
                end
            end)
        end)
        if ok then
            registered[key] = true
            counters[key] = 0
            RenderBackend.mark_widget_hook_registered()
            Log.info("Widget hook registered: " .. tostring(target))
            return true
        else
            Log.debug("Widget hook failed for " .. tostring(target) .. ": " .. tostring(err))
        end
    end
    return false
end

function WidgetHooker.hook_candidate(candidate)
    if candidate == nil then
        Log.warn("Widget hooker: no UMG candidate available")
        return false
    end
    Log.info("Widget hooker trying candidate: " .. tostring(candidate.name) .. " class=" .. tostring(candidate.className))
    if Config.enableExperimentalWidgetHooks ~= true then
        Log.warn("Widget hooker dry run only: enableExperimentalWidgetHooks=false. No UMG hooks were registered to avoid startup/runtime crashes.")
        for _, item in ipairs(candidateFunctions) do
            Log.info("  dry-run hook target candidate function: " .. tostring(item.name))
        end
        return false
    end
    local count = 0
    for _, item in ipairs(candidateFunctions) do
        if register_one(candidate, item.name, item.kind) then
            count = count + 1
        end
    end
    if count <= 0 then
        Log.warn("Widget hooker registered 0 hooks for best candidate")
        return false
    end
    Log.info("Widget hooker registered hooks=" .. tostring(count))
    return true
end

function WidgetHooker.report()
    local total = 0
    for key, count in pairs(counters) do
        total = total + count
        Log.info("Widget hook counter: " .. tostring(key) .. " calls=" .. tostring(count))
    end
    Log.info("Widget hook counters total=" .. tostring(total))
    return counters
end

function WidgetHooker.get_counters()
    return counters
end

return WidgetHooker
