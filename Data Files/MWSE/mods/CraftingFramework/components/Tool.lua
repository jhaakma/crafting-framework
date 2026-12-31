local Util = require("CraftingFramework.util.Util")
local log = Util.createLogger("Tool")
local MaterialStorage = require("CraftingFramework.components.MaterialStorage")

---@class CraftingFramework.Tool.data
---@field id string **Required.**  This will be the unique identifier used internally by Crafting Framework to identify this `tool`.
---@field name? string The name of the tool. Used in various UIs.
---@field ids? table<number, string> This is the list of item ids that are considered identical tool. Either this or `requirement` needs to be provided.
---@field requirement? fun(stack : tes3itemStack): boolean Optionally, you can provide a function that will be used to evaluate if a certain item in the player's inventory can be used as a tool. It will be called with a `tes3itemStack` parameter, that it needs to evaluate if it should be recognized as a tool. When that is the case the function needs to return `true`, `false` otherwise. Used when no `ids` are provided.


---@class CraftingFramework.Tool : CraftingFramework.Tool.data
---@field ids table<string, boolean>
local Tool = {
    schema = {
        name = "Tool",
        fields = {
            id = { type = "string", required = true },
            name = { type = "string", required = false },
            ids = { type = "table", childType = "string", required = false },
            requirement = { type = "function", required = false},
        }
    },
    registeredTools = {}
}

---@param id string
---@return CraftingFramework.Tool tool
function Tool.getTool(id)
    return Tool.registeredTools[id]
end

---@param data CraftingFramework.Tool.data
---@return CraftingFramework.Tool Tool
function Tool:new(data)
    Util.validate(data, Tool.schema)
    data = table.copy(data)
    if not Tool.registeredTools[data.id] then
        Tool.registeredTools[data.id] = {
            id = data.id,
            name = data.name,
            ids = {},
            requirement = data.requirement
        }
    else
        table.copymissing(Tool.registeredTools[data.id], data)
    end
    local tool = Tool.registeredTools[data.id]
    --add tool ids
    if data.ids then
        log:debug("Adding tool ids: %s", table.concat(data.ids, ", "))
        for _, id in ipairs(data.ids) do
            tool.ids[id:lower()] = true
        end
    end
    setmetatable(tool, self)
    self.__index = self
    return tool
end

---@return string name
function Tool:getName()
    return self.name
end

function Tool:hasInInventory(checkEquipped)
    for id in pairs(self:getToolIds()) do
        local obj = tes3.getObject(id)
        if obj and tes3.player.object.inventory:findItemStack(obj)
            and (not checkEquipped or tes3.player.object:hasItemEquipped(obj)) then
            return true
        end
    end
    return false
end

-- Find both the eligible stack and the precise copy to wear. A stack may
-- contain new tools without item data alongside worn or broken copies.
function Tool.selectItem(obj, equipped, count)
    local actor = tes3.player.object
    local stack = actor.inventory:findItemStack(obj)
    if not stack or stack.count < (count or 1) then return end
    if equipped and not actor:hasItemEquipped(obj) then return end
    if not obj.maxCondition then return stack end

    local variables = stack.variables
    if variables then
        for _, data in ipairs(variables) do
            if data.condition and data.condition > 0
                and (not equipped or actor:hasItemEquipped(obj, data)) then
                return stack, data
            end
        end
    end
    -- MWSE gives equipped tools item data. A pristine spare must not
    -- substitute for a broken equipped instance.
    if not equipped and (not variables or #variables < stack.count) then
        return stack
    end
end

function Tool:findUsable(equipped, count)
    for id in pairs(self:getToolIds()) do
        local obj = tes3.getObject(id)
        if obj then
            local stack, data = Tool.selectItem(obj, equipped, count)
            if stack then return stack, data end
        end
    end
end

---Count accessible copies in the world for an explicitly registered item ID.
---Inventory-stack predicates only apply to carried tools.
function Tool:countNearby(item, stopAt)
    local player = tes3.player
    local playerCell = player and player.cell
    local id = item.id:lower()
    if not playerCell or not self.ids[id] then return 0 end

    local count = 0
    for _, cell in pairs(tes3.getActiveCells()) do
        if cell == playerCell or not (playerCell.isInterior or cell.isInterior) then
            for ref in cell:iterateReferences(item.objectType, false) do
                if not ref.deleted and not ref.disabled and ref.cell == cell and ref.sceneNode
                    and ref.baseObject.id:lower() == id
                    and player.position:distance(ref.position) <= MaterialStorage.defaultSearchDistance
                    and tes3.hasOwnershipAccess{ target = ref } then
                    local data = item.maxCondition and ref.itemData
                    if not data or data.condition == nil or data.condition > 0 then
                        count = count + (ref.stackSize or 1)
                        if stopAt and count >= stopAt then return count end
                    end
                end
            end
        end
    end
    return count
end

---@param amount number
function Tool:use(amount, equipped, count)
    local stack, data = self:findUsable(equipped, count)
    if not stack then return false end
    if not stack.object.maxCondition then return true end
    data = data or tes3.addItemData{ to = tes3.player, item = stack.object, updateGUI = true }
    if not data or not data.condition then return false end
    data.condition = math.max(0, data.condition - (amount or 1))
    return true
end

---Gets a list of tool IDs. Only guaranteed to include items that are in teh player's inventory.
---@return table<string, true>
function Tool:getToolIds()
    log:trace("getToolIds for tool %s", self:getName())
    local ids = {}
    if self.ids and table.size(self.ids) > 0 then
        table.copy(self.ids, ids)
    end
    if self.requirement then
        local requirementIds = {}
        for _, stack in pairs(tes3.player.object.inventory) do
            if self.requirement(stack) then
                ids[stack.object.id:lower()] = true
            end
        end
        table.copy(requirementIds, ids)
    end
    log:trace("getToolIds(): Returning ids: %s", table.concat(table.keys(ids), ", "))
    return ids
end

---Check if the given item is a tool. If the tool has a `requirement` callback,
---this will only return true if the item is in the player's inventory.
---@param item tes3item
function Tool:itemIsTool(item)
    if not item then
        return false
    end
    local id = item.id:lower()
    local ids = self:getToolIds()
    return ids[id] == true
end

return Tool
