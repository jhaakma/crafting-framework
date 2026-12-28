local Util = require("CraftingFramework.util.Util")
local Tool = require("CraftingFramework.components.Tool")

---@class CraftingFramework.ToolRequirement.data
---@field tool string **Required.** The id of the required tool. This is the id used as the tool's unique identifer within Crafting Framework. It shouldn't be confused with item ids defined in the Construction Set.
---@field equipped? boolean When `true`, the player needs to have the tool equipped to be considered valid.
---@field count number? How many instances of the tool need to be in the player's inventory.
---@field conditionPerUse? number Tool's condition will be reduced by this value per use.

---@class CraftingFramework.ToolRequirement : CraftingFramework.ToolRequirement.data
---@field tool CraftingFramework.Tool
local ToolRequirement = {
    schema = {
        name = "ToolRequirement",
        fields = {
            tool = { type = "string", required = true },
            equipped = { type = "boolean", required = false },
            count = { type = "number", required = false, default = 1 },
            conditionPerUse = { type = "number", required = false },
        }
    }
}

--Constructor
---@param data CraftingFramework.ToolRequirement.data
---@return CraftingFramework.ToolRequirement toolRequirement
function ToolRequirement:new(data)
    local toolRequirement = table.copy(data)
    ---@cast toolRequirement CraftingFramework.ToolRequirement
    Util.validate(data, ToolRequirement.schema)
    toolRequirement.tool = Tool.getTool(data.tool)
    setmetatable(toolRequirement, self)
    self.__index = self
    return toolRequirement
end

function ToolRequirement:getLabel()
    return nil
end


---@return boolean
function ToolRequirement:hasTool()
    -- Unregistered optional tools historically impose no requirement.
    return not self.tool or self.tool:findUsable(self.equipped, self.count) ~= nil
end

function ToolRequirement:use()
    if not self.tool or not self.conditionPerUse then return true end
    return self.tool:use(self.conditionPerUse, self.equipped, self.count)
end

function ToolRequirement:hasToolEquipped()
    if self.tool then
        for id in pairs(self.tool:getToolIds()) do
            local obj = tes3.getObject(id)
            if obj and self:checkToolEquipped(obj) then return true end
        end
    end
    return false
end

function ToolRequirement:hasToolCondition()
    if not self.tool then return true end
    local found = false
    local checkEquipped = self.equipped and self:hasToolEquipped()
    for id in pairs(self.tool:getToolIds()) do
        local obj = tes3.getObject(id)
        if obj and tes3.player.object.inventory:findItemStack(obj)
            and (not checkEquipped or self:checkToolEquipped(obj)) then
            found = true
            if self:checkToolCondition(obj) then return true end
        end
    end
    -- Only label a tool as broken if at least one copy is present.
    return not found
end

function ToolRequirement:checkInventoryToolCount(obj)
    return tes3.getItemCount{ reference = tes3.player, item = obj } >= (self.count or 1)
end

function ToolRequirement:checkToolEquipped(obj)
    return not self.equipped or tes3.player.object:hasItemEquipped(obj)
end

function ToolRequirement:checkToolRequirements(id)
    local obj = tes3.getObject(id)
    return obj ~= nil and Tool.selectItem(obj, self.equipped, self.count) ~= nil
end

function ToolRequirement:checkToolCondition(obj)
    local equipped = self.equipped and self:checkToolEquipped(obj)
    return Tool.selectItem(obj, equipped) ~= nil
end

return ToolRequirement
