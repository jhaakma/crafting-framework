-- Defaults are templates. A player's data must never retain a reference to them.
local PersistentData = {}

local function initialize(data, defaults)
    for field, value in pairs(defaults) do
        if data[field] == nil then
            data[field] = type(value) == "table" and table.deepcopy(value) or value
        elseif type(value) == "table" and type(data[field]) == "table" then
            initialize(data[field], value)
        end
    end
end

function PersistentData.new(key, defaults)
    local initialized
    local function current()
        local player = tes3.player
        if not player or not player.data then return end
        local data = player.data[key]
        if data and data == initialized then return data end
        if data then
            initialize(data, defaults)
        else
            data = table.deepcopy(defaults)
            player.data[key] = data
        end
        initialized = data
        return data
    end
    return setmetatable({}, {
        __index = function(_, field)
            local data = current()
            if data then return data[field] end
        end,
        __newindex = function(_, field, value)
            local data = current()
            if data then data[field] = value end
        end,
    })
end

return PersistentData
