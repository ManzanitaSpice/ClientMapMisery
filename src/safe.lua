local Safe = {}
local unpack_args = table.unpack or unpack

local okLog, Log = pcall(require, "log")
if not okLog or type(Log) ~= "table" then
    Log = {
        warn = function(message) print("[ClientMap] [WARN] " .. tostring(message)) end,
        error = function(message) print("[ClientMap] [ERROR] " .. tostring(message)) end,
        debug = function(message) print("[ClientMap] [DEBUG] " .. tostring(message)) end
    }
end

local function traceback(err)
    if debug and debug.traceback then
        return debug.traceback(tostring(err), 2)
    end
    return tostring(err)
end

function Safe.safe_call(label, fn)
    if type(fn) ~= "function" then
        Log.warn("safe_call skipped non-function: " .. tostring(label))
        return nil
    end

    local ok, result = xpcall(fn, traceback)
    if not ok then
        Log.warn(tostring(label or "operation") .. " failed: " .. tostring(result))
        return nil
    end

    return result
end

function Safe.is_valid_object(obj)
    if obj == nil then
        return false
    end

    local objType = type(obj)
    if objType ~= "table" and objType ~= "userdata" then
        return false
    end

    local okIsValid, valid = pcall(function()
        if obj.IsValid ~= nil and type(obj.IsValid) == "function" then
            return obj:IsValid()
        end
        if obj.IsValid ~= nil and type(obj.IsValid) ~= "function" then
            return obj.IsValid == true
        end
        if obj.IsPendingKill ~= nil and type(obj.IsPendingKill) == "function" then
            return not obj:IsPendingKill()
        end
        return true
    end)

    if okIsValid then
        return valid == true
    end

    return true
end

function Safe.try_get_name(obj)
    if not Safe.is_valid_object(obj) then
        return nil
    end

    local attempts = {
        function() return obj:GetFullName() end,
        function() return obj:GetName() end,
        function() return obj:GetFName():ToString() end,
        function() return obj.Name:ToString() end,
        function() return obj.Name end
    }

    for _, attempt in ipairs(attempts) do
        local ok, value = pcall(attempt)
        if ok and value ~= nil then
            return tostring(value)
        end
    end

    return tostring(obj)
end

function Safe.try_call_method(obj, methodName, ...)
    if not Safe.is_valid_object(obj) then
        return nil
    end

    local args = { ... }
    local ok, result = pcall(function()
        local method = obj[methodName]
        if type(method) ~= "function" then
            return nil
        end
        return method(obj, unpack_args(args))
    end)

    if ok then
        return result
    end

    Log.debug("method call failed: " .. tostring(methodName) .. " on " .. tostring(Safe.try_get_name(obj)))
    return nil
end

function Safe.try_get_property(obj, propertyName)
    if not Safe.is_valid_object(obj) then
        return nil
    end

    local ok, value = pcall(function()
        return obj[propertyName]
    end)

    if ok then
        return value
    end

    Log.debug("property read failed: " .. tostring(propertyName) .. " on " .. tostring(Safe.try_get_name(obj)))
    return nil
end

return Safe
