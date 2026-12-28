---@class CarryableContainers.config
local config = {}
config.configPath = "carryableContainers"
config.registeredItemFilters = {}
config.registeredContainers = {}
config.registeredCopies = {}
event.register("loaded", function() config.registeredCopies = {} end, { priority = 600 })

---MCM
---@class CarryableContainers.config.MCM
local mcmDefault = {
    enabled = true,
    logLevel = "INFO",
    enableInfiniteStorage = false,
}
---@type CarryableContainers.config.MCM
config.mcm = mwse.loadConfig(config.configPath, mcmDefault)
config.save = function()
    mwse.saveConfig(config.configPath, config.mcm)
end

---Persistent
local PersistentData = require("CraftingFramework.util.PersistentData")
---@class CarryableContainers.config.persistent
---@field miscCopyToBaseMapping table<string,string>
---@field miscCopyToContainerMapping table<string,string>
---@field containerToMiscCopyMapping table<string,string>
---@field containerCopies table<string,string>
---@field pendingStorage table<string,boolean>
---@field retiredCopies table<string,boolean>
config.persistent = PersistentData.new(config.configPath, {
    miscCopyToBaseMapping = {},
    miscCopyToContainerMapping = {},
    containerToMiscCopyMapping = {},
    containerCopies = {}, -- legacy copied item registrations
    pendingStorage = {}, -- only newly created copies may allocate storage
    retiredCopies = {}, -- previous owners after enchantment
})

-- Older enchanted copies may have a saved parent but no direct base entry.
-- Use the runtime registration without rewriting ownership during load.
function config.getCopyBase(id)
    local instance = config.registeredCopies[id]
    return config.persistent.miscCopyToBaseMapping[id] or (instance and instance.copyBaseId)
end

return config
