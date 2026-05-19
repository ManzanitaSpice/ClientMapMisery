local Classifier = {}

local function lower(value)
    return string.lower(tostring(value or ""))
end

local ignored = {
    "enemy", "player", "pawn", "character", "loot", "item", "weapon", "npc",
    "corpse", "inventory", "projectile", "bullet", "ammo", "container"
}

function Classifier.should_ignore_candidate(name, className)
    local text = lower(name) .. " " .. lower(className)
    for _, token in ipairs(ignored) do
        if text:find(token, 1, true) then
            return true
        end
    end
    return false
end

function Classifier.classify(name, className)
    if Classifier.should_ignore_candidate(name, className) then
        return nil
    end
    local text = lower(name) .. " " .. lower(className)
    if text:find("road", 1, true) or text:find("street", 1, true) then
        return "road"
    end
    if text:find("path", 1, true) or text:find("trail", 1, true) then
        return "path"
    end
    if text:find("wall", 1, true) or text:find("fence", 1, true) or text:find("barrier", 1, true) then
        return "wall"
    end
    if text:find("safe", 1, true) or text:find("trader", 1, true) or text:find("camp", 1, true) then
        return "safezone"
    end
    if text:find("danger", 1, true) or text:find("radiation", 1, true) or text:find("anomaly", 1, true) then
        return "danger"
    end
    if text:find("water", 1, true) or text:find("river", 1, true) or text:find("lake", 1, true) then
        return "water"
    end
    if text:find("poi", 1, true) or text:find("location", 1, true) then
        return "poi"
    end
    if text:find("house", 1, true) or text:find("building", 1, true) or text:find("structure", 1, true)
        or text:find("base", 1, true) or text:find("shelter", 1, true) or text:find("bunker", 1, true)
        or text:find("room", 1, true) or text:find("interior", 1, true) then
        return "building"
    end
    return "unknown"
end

function Classifier.color_key_for_type(structureType)
    return tostring(structureType or "unknown")
end

return Classifier
