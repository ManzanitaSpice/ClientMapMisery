local okConfig, Config = pcall(require, "config")
if not okConfig or type(Config) ~= "table" then
    Config = {
        modName = "ClientMap",
        enableDebug = true,
        maxDebugLogs = 200
    }
end

local Log = {}
local prefix = "[" .. tostring(Config.modName or "ClientMap") .. "]"
local debugCount = 0

local function emit(level, message)
    local text = tostring(message or "")
    if level and level ~= "" then
        print(prefix .. " " .. level .. " " .. text)
    else
        print(prefix .. " " .. text)
    end
end

function Log.info(message)
    emit("", message)
end

function Log.warn(message)
    emit("[WARN]", message)
end

function Log.error(message)
    emit("[ERROR]", message)
end

function Log.debug(message)
    if Config.enableDebug ~= true then
        return
    end

    local maxLogs = tonumber(Config.maxDebugLogs or 200) or 200
    if debugCount >= maxLogs then
        if debugCount == maxLogs then
            emit("[DEBUG]", "debug log limit reached; suppressing further debug output")
            debugCount = debugCount + 1
        end
        return
    end

    debugCount = debugCount + 1
    emit("[DEBUG]", message)
end

return Log
