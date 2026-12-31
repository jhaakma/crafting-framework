local Material = require("CraftingFramework.components.Material")
local Storage = require("CraftingFramework.components.MaterialStorage")
local log = require("CraftingFramework.util.Util").createLogger("MaterialPlan")

local MaterialPlan = {}
MaterialPlan.__index = MaterialPlan
local missing = "You do not have the required materials."

-- Find an augmenting path in the material-to-ingredient graph. A previous
-- flexible choice may need to move to make room for a more specific one.
-- Move whole batches along each path, even for recipes using thousands of units.
local function reserve(material, count, stock, seen)
    for id in pairs(material.ids) do
        local source = stock[id]
        if source and not seen[source] and source.free > 0 then
            local amount = math.min(count, source.free)
            source.free = source.free - amount
            source.assigned[material] = (source.assigned[material] or 0) + amount
            return amount
        end
    end
    for id in pairs(material.ids) do
        local source = stock[id]
        if source and not seen[source] then
            seen[source] = true
            for other, assigned in pairs(source.assigned) do
                if other ~= material and assigned > 0 then
                    local moved = reserve(other, math.min(count, assigned), stock, seen)
                    if moved > 0 then
                        source.assigned[other] = assigned - moved
                        source.assigned[material] = (source.assigned[material] or 0) + moved
                        return moved
                    end
                end
            end
        end
    end
    return 0
end

local function allocate(requirements, forRemoval)
    local plan = setmetatable({ requirements = requirements, withdrawals = {} }, MaterialPlan)
    local stock, counts = {}, nil
    for _, req in ipairs(requirements) do
        local material = Material.getMaterial(req.material)
        if not material then return nil, missing end
        -- A registered group consisting entirely of absent optional plugin
        -- objects has historically imposed no requirement.
        if material:hasValidIngredient() then
            local count = req.count or 1
            if count < 0 or count % 1 ~= 0 then return nil, missing end
            counts = counts or Storage.getNearbyMaterialCounts{ maxDistance = Storage.defaultSearchDistance }
            for id in pairs(material.ids) do
                if counts[id] and not stock[id] then
                    stock[id] = { free = counts[id], assigned = {} }
                end
            end
            while count > 0 do
                local amount = reserve(material, count, stock, {})
                if amount == 0 then return nil, missing end
                count = count - amount
            end
        end
    end
    if not forRemoval or not counts then return plan end
    -- Convert assigned totals back to concrete sources in their normal priority.
    local rows = Storage.getNearbyMaterials{ maxDistance = Storage.defaultSearchDistance }
    for _, row in ipairs(rows) do
        local id = row.item.id:lower()
        local source = stock[id]
        if source and source.free < counts[id] and row.count >= 1 then
            local count = math.min(counts[id] - source.free, math.floor(row.count))
            plan.withdrawals[#plan.withdrawals+1] = { row = row, count = count }
            source.free = source.free + count
        end
    end
    return plan
end

---@param requirements CraftingFramework.MaterialRequirement[]
function MaterialPlan.build(requirements)
    return allocate(requirements, false)
end

local function restore(ref, item, count)
    local ok, added = pcall(tes3.addItem, {
        reference = ref, item = item, count = count, playSound = false, updateGUI = false,
    })
    if not ok then
        log:error("Could not restore %d %s to %s: %s", count, item.id, ref, added)
        return 0
    end
    log:warn("Restored %d %s to %s after cancelled craft", added, item.id, ref)
    return added
end

function MaterialPlan:refund()
    local debits = self.debits
    if not debits then return end
    self.debits = nil
    for i = #debits, 1, -1 do
        local debit = debits[i]
        local row, remaining = debit.row, debit.removed
        -- A custom provider may represent a number on an activator. It has no
        -- inverse callback, so return the reported units as items to the player.
        if not debit.custom and row.storedIn ~= tes3.player and not row.storedIn.deleted then
            remaining = remaining - restore(row.storedIn, row.item, remaining)
        end
        if remaining > 0 then
            local restored = restore(tes3.player, row.item, remaining)
            if restored < remaining then
                log:error("Failed to refund %d %s", remaining - restored, row.item.id)
            end
        end
    end
    Material.refreshInventory()
end

function MaterialPlan:consume()
    -- UI validation can predate the click or a delayed craft's final frame.
    Storage.clearNearbyMaterialsCache()
    local current, reason = allocate(self.requirements, true)
    if not current then return nil, reason end
    local used = {}
    self.debits = {}
    -- Try fallible providers before touching ordinary inventory and its item data.
    for _, custom in ipairs({true, false}) do
        for _, debit in ipairs(current.withdrawals) do
            local row = debit.row
            local provider = row.storageInstance
            if (provider.removeItem ~= Storage.removeItem) == custom then
                local ok, removed = pcall(provider.removeItem, provider, {
                    reference = row.storedIn, item = row.item, count = debit.count,
                })
                if ok and type(removed) == "number" and removed > 0 and removed % 1 == 0 then
                    debit.custom, debit.removed = custom, removed
                    self.debits[#self.debits+1] = debit
                    used[row.item.id] = (used[row.item.id] or 0) + removed
                end
                if not ok or removed ~= debit.count then
                    log:error("Requested %d %s from %s, removal returned %s",
                        debit.count, row.item.id, row.storedIn, tostring(removed))
                    self:refund()
                    return nil, "Could not take the required materials. Crafting cancelled."
                end
            end
        end
    end
    if #self.debits > 0 then Material.refreshInventory() end
    return used
end

return MaterialPlan
