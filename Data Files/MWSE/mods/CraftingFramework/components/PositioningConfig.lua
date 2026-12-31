local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("PositioningConfig")

---@class CraftingFramework.PositioningConfig.data
---@field id string **Required.** The id of the object this positioning config applies to
---@field maxSteepness nil|number Zero places the object upright with no pitch or roll. Positive values cap terrain alignment angles in radians.
---@field placementSetting nil|CraftingFramework.Positioner.PlacementSetting **Default "default"** Determines the placement setting used by the positioner
---@field blockPlacementSettingToggle nil|boolean **Default false** If true, the placement setting toggle will be disabled
---@field pinToWall nil|boolean **Default false** If true, the object will be pinned to the wall when placed
---@field floats nil|boolean **Default false** If true, the object will float when placed
---@field floatOffset nil|number **Default 0** The offset from the water level that the object will float at

---@class CraftingFramework.PositioningConfig : CraftingFramework.PositioningConfig.data
local PositioningConfig = {
    schema = {
        name = "PositioningConfig",
        fields = {
            id = { type = "string", required = true },
            maxSteepness = { type = "number", required = false },
            placementSetting = { type = "string", required = false },
            blockPlacementSettingToggle = { type = "boolean", required = false },
            pinToWall = { type = "boolean", required = false },
            floats = { type = "boolean", required = false },
            floatOffset = { type = "number", required = false },
        }
    }
}

---@type table<string, CraftingFramework.PositioningConfig>
PositioningConfig.registeredConfigs = {}

---@param id string
---@return CraftingFramework.PositioningConfig|nil config
function PositioningConfig.getConfig(id)
    if not id then return nil end
    return PositioningConfig.registeredConfigs[id:lower()]
end

---@param data CraftingFramework.PositioningConfig.data
---@return CraftingFramework.PositioningConfig config
function PositioningConfig:new(data)
    Util.validate(data, PositioningConfig.schema)

    ---@type CraftingFramework.PositioningConfig
    local config = table.copy(data)
    config.id = config.id:lower()

    setmetatable(config, self)
    self.__index = self

    -- Register or merge with existing config
    local existingConfig = PositioningConfig.registeredConfigs[config.id]
    if existingConfig then
        logger:debug("Found existing positioning config for %s, merging", config.id)
        table.copymissing(config, existingConfig)
    end

    PositioningConfig.registeredConfigs[config.id] = config
    logger:debug("Registered positioning config for %s", config.id)

    return config
end

---@param data CraftingFramework.PositioningConfig.data
---@return CraftingFramework.PositioningConfig config
function PositioningConfig.register(data)
    return PositioningConfig:new(data)
end

---@param id string The object ID
---@param reference tes3reference? Optional reference to check for per-reference overrides
---@return CraftingFramework.PositioningConfig.data config Returns a table with all positioning config values
function PositioningConfig.getConfigForObject(id, reference)
    local config = PositioningConfig.getConfig(id) or {}

    -- Build a config table with defaults
    local result = {
        maxSteepness = config.maxSteepness,
        placementSetting = config.placementSetting,
        blockPlacementSettingToggle = config.blockPlacementSettingToggle or false,
        pinToWall = config.pinToWall or false,
        floats = config.floats or false,
        floatOffset = config.floatOffset or 0,
    }

    -- Reading reference.data would allocate item data for an untouched object.
    local instance = reference and reference.itemData
    local data = instance and instance.data
    if data and data.positionerMaxSteepness ~= nil then
        result.maxSteepness = data.positionerMaxSteepness
    end

    return result
end

---Resolve a fresh configuration for a placement operation.
---@param reference tes3reference
---@return CraftingFramework.PositioningConfig.data
function PositioningConfig.resolveForPlacement(reference)
    local config = PositioningConfig.getConfigForObject(reference.baseObject.id, reference)
    event.trigger("CraftingFramework:PositioningConfig", { reference = reference, config = config })
    return config
end

return PositioningConfig
