local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("MaterialStorage")
local ReferenceManager = require("CraftingFramework.components.ReferenceManager")
local CarryableContainer = require("CraftingFramework.carryableContainers.components.CarryableContainer")

---@class CraftingFramework.MaterialStorage.storedMaterial
---@field item tes3item The stored item
---@field itemDatas? tes3itemData[] The item datas of the stored item
---@field count number The amount of the item
---@field storedIn tes3reference The reference that the item is stored in
---@field storageInstance CraftingFramework.MaterialStorage The MaterialStorage instance that the item is stored in

---@class CraftingFramework.MaterialStorage.removeItem.params
---@field reference tes3reference The reference to remove the item from
---@field item tes3item|tes3misc The item to remove
---@field count number The amount of the item to remove
---@field itemData tes3itemData? The item data to remove

---@class CraftingFramework.MaterialStorage.data
---@field id? string The unique identifier for this material storage
---@field ids? table<string, boolean>
---@field isStorage? fun(self: CraftingFramework.MaterialStorage, reference: tes3reference): boolean A callback that returns true if the given reference is a storage container. Required if `ids` is not defined
---@field getMaterials? fun(self: CraftingFramework.MaterialStorage, reference: tes3reference): CraftingFramework.MaterialStorage.storedMaterial[] A callback that returns a list of materials stored in the given reference. Required if MaterialStorage is not a container
---@field removeItem? fun(self: CraftingFramework.MaterialStorage, params: CraftingFramework.MaterialStorage.removeItem.params): number A callback that removes the given item from the storage. Returns how many were actually removed. Required if MaterialStorage is not a container

--- Defines an object which stores materials that can be
--- used in crafting recipes when nearby.
--- Can be a container, or a reference with
--- a callback that determines what materials
--- are available
---@class CraftingFramework.MaterialStorage : CraftingFramework.MaterialStorage.data
local MaterialStorage = {
    defaultSearchDistance = 1000,
    ---@type CraftingFramework.MaterialStorage[]
    registeredMaterialStorages = {}
}

MaterialStorage.referenceManager = ReferenceManager:new{
    id = "MaterialStorage",
    logger = logger,
    requirements = function(self, reference)
        for _, materialStorage in ipairs(MaterialStorage.registeredMaterialStorages) do
            if materialStorage:isStorage(reference) then
                return true
            end
        end
        return false
    end
}

---@param data CraftingFramework.MaterialStorage.data
function MaterialStorage:new(data)
    logger:assert((data.ids ~= nil) or (data.isStorage ~= nil),
        "MaterialStorage must have either ids table or isStorage callback")
    local materialStorage = table.copy(data)
    setmetatable(materialStorage, self)
    self.__index = self
    table.insert(MaterialStorage.registeredMaterialStorages, materialStorage)
    logger:debug("Registered MaterialStorage: %s", materialStorage.id or "<no id>")
    return materialStorage
end

---@return CraftingFramework.MaterialStorage?
function MaterialStorage.getStorageForRef(reference)
    for _, materialStorage in ipairs(MaterialStorage.registeredMaterialStorages) do
        if materialStorage:isStorage(reference) then
            return materialStorage
        end
    end
end

---Check if the stored material is valid for use
--- - if it is a carryable container, check that it is empty
---@param storedMaterial CraftingFramework.MaterialStorage.storedMaterial
---@return boolean isValid
function MaterialStorage.isValidStoredMaterial(storedMaterial)
    local carryable = CarryableContainer:new{ item = storedMaterial.item }
    if carryable then
        local containerRef, reason = carryable:getContainerRef()
        if reason then return false end
        if containerRef then
            if #containerRef.object.inventory.items > 0 then
                logger:warn("Found non-empty carryable container material")
                return false
            end
        end
    end
    return true
end

local function canUseStorage(ref)
    if ref.deleted or ref.disabled or CarryableContainer.isBrokenStorage(ref) then return false end
    if ref.object.objectType == tes3.objectType.container then
        return not tes3.getLocked{reference = ref} and not tes3.getTrap{reference = ref}
            and tes3.hasOwnershipAccess{target = ref}
    end
    -- Custom stock providers can be non-container references, e.g. wood piles.
    return true
end

---@param maxDistance number The distance to search for nearby material storages
function MaterialStorage.getNearbyStorageRefs(maxDistance)
    logger:trace("Getting nearby storage refs")
    ---@type tes3reference[]
    local storageRefs = {}
    MaterialStorage.referenceManager:iterateReferences(function(storageRef)
        logger:trace("- Found %s", storageRef.object.name)
        local closeEnough = tes3.player.position:distance(storageRef.position) <= maxDistance
        if not closeEnough then
            logger:trace("Ignoring %s because it is too far away", storageRef.object.name)
            return
        end
        if not canUseStorage(storageRef) then return end
        table.insert(storageRefs, storageRef)
    end)
    return storageRefs
end


---@return CraftingFramework.MaterialStorage.storedMaterial[]?
function MaterialStorage.getNearbyMaterialsCache(e)
    local data = tes3.player.tempData
    local scope = data.nearbyMaterialsScope
    if e and scope and (scope.maxDistance ~= e.maxDistance
        or scope.ignoreNearbyContainers ~= (e.ignoreNearbyContainers == true)
        or scope.searchAllContainers ~= (e.searchAllContainers == true)) then
        return nil
    end
    return data.nearbyMaterials
end

---@param materials CraftingFramework.MaterialStorage.storedMaterial[]
function MaterialStorage.setNearbyMaterialsCache(materials, e)
    logger:trace("Setting nearby materials cache")
    tes3.player.tempData.nearbyMaterials = materials
    tes3.player.tempData.nearbyMaterialsScope = {
        maxDistance = e and e.maxDistance or MaterialStorage.defaultSearchDistance,
        ignoreNearbyContainers = e and e.ignoreNearbyContainers == true or false,
        searchAllContainers = e and e.searchAllContainers == true or false,
    }
    --Log all cached materials
    for _, storedMaterial in ipairs(materials) do
        logger:trace("Cached %s %s in %s",
        storedMaterial.count,
        storedMaterial.item.id,
        storedMaterial.storedIn.object.name
    )
    end
    -- The inventory and crafting menus pause simulation timers.
    timer.delayOneFrame(function()
        if tes3.player and MaterialStorage.getNearbyMaterialsCache() == materials then
            MaterialStorage.clearNearbyMaterialsCache()
        end
    end, timer.real)
end

function MaterialStorage.clearNearbyMaterialsCache()
    logger:trace("Clearing nearby materials cache")
    tes3.player.tempData.nearbyMaterials = nil
    tes3.player.tempData.nearbyMaterialsScope = nil
end

-- Recipe list sorting and filtering can evaluate hundreds of requirements
-- against the same snapshot. Index it once, only when counts are needed.
function MaterialStorage.getNearbyMaterialCounts(e)
    local rows = MaterialStorage.getNearbyMaterials(e)
    local scope = tes3.player.tempData.nearbyMaterialsScope
    if scope and scope.counts then return scope.counts end
    local counts = {}
    for _, row in ipairs(rows) do
        if row.count > 0 then
            local id = row.item.id:lower()
            counts[id] = (counts[id] or 0) + math.floor(row.count)
        end
    end
    if scope then scope.counts = counts end
    return counts
end

---@class CraftingFramework.MaterialStorage.getNearbyMaterials.params
---@field maxDistance number The maximum distance to search for nearby material storages
---@field searchAllContainers boolean? `Default: false` If true, will search all containers for materials, not just registered material storages
---@field ignoreNearbyContainers boolean? `Default: false` If true, will not search nearby containers for materials

---@param e CraftingFramework.MaterialStorage.getNearbyMaterials.params
---@return CraftingFramework.MaterialStorage.storedMaterial[]
function MaterialStorage.getNearbyMaterials(e)
    logger:trace("Getting nearby materials")

    local cache = MaterialStorage.getNearbyMaterialsCache(e)
    if cache then
        logger:trace("Using cached nearby materials")
        return cache
    end

    local nearbyMaterials = {}
    local searched = {}

    if not e.ignoreNearbyContainers then
        logger:trace("- Searching nearby containers")

        local storageRefs = MaterialStorage.getNearbyStorageRefs(e.maxDistance)
        ---@type CraftingFramework.MaterialStorage.storedMaterial[]
        for _, ref in ipairs(storageRefs) do
            local materialStorage = MaterialStorage.getStorageForRef(ref)
            if materialStorage then
                searched[ref] = true
                logger:assert(materialStorage~=nil, "No material storage registered for %s", ref.baseObject.id)
                local storedMaterials = materialStorage:getMaterials(ref)
                for _, storedMaterial in ipairs(storedMaterials) do
                    logger:trace("Found %s %s in %s", storedMaterial.count, storedMaterial.item, ref.object.name)
                    table.insert(nearbyMaterials, storedMaterial)
                end
            end
        end
        if e.searchAllContainers then
            ---find all containers which aren't already storages
            for _, cell in pairs(tes3.getActiveCells()) do
                for containerRef in cell:iterateReferences(tes3.objectType.container) do
                    local isValid = not MaterialStorage.referenceManager.references[containerRef]
                        and not containerRef.deleted and not containerRef.disabled
                        and tes3.player.position:distance(containerRef.position) <= e.maxDistance
                        and containerRef.object.organic ~= true
                        and tes3.getOwner{ reference = containerRef } == nil
                        and canUseStorage(containerRef)
                    if isValid then
                        searched[containerRef] = true
                        local storedMaterials = MaterialStorage:getMaterials(containerRef)
                        for _, storedMaterial in ipairs(storedMaterials) do
                            table.insert(nearbyMaterials, storedMaterial)
                        end
                    end
                end
            end
        end
    end

    --Search carryable containers in player inventory
    for _, carryable in ipairs(CarryableContainer.getCarryableContainersInInventory()) do
        local carryableRef = carryable:getContainerRef()
        if carryableRef and not searched[carryableRef] then
            searched[carryableRef] = true
            local storedMaterials = MaterialStorage:getMaterials(carryableRef)
            for _, storedMaterial in ipairs(storedMaterials) do
                table.insert(nearbyMaterials, storedMaterial)
            end
        end
    end

    --Search the player's inventory itself
    for _, itemStack in pairs(tes3.player.object.inventory) do
        local storedMaterial = {
            item = itemStack.object,
            itemDatas = itemStack.variables,
            count = itemStack.count,
            storedIn = tes3.player,
            storageInstance = MaterialStorage
        }
        if MaterialStorage.isValidStoredMaterial(storedMaterial) then
            table.insert(nearbyMaterials, storedMaterial)
        end
    end

    logger:trace("Found %s nearby materials", #nearbyMaterials)
    MaterialStorage.setNearbyMaterialsCache(nearbyMaterials, e)
    return nearbyMaterials
end



---Can be overridden by implementations of MaterialStorage
function MaterialStorage:isStorage(reference)
    logger:assert(self.ids ~= nil, "MaterialStorage %s has no ids", reference.object.id)
    return self.ids[reference.baseObject.id:lower()] == true
end

---Can be overridden by implementations of MaterialStorage
---@param reference tes3reference
---@return CraftingFramework.MaterialStorage.storedMaterial[]
function MaterialStorage:getMaterials(reference)
    if not reference.object.inventory then return {} end
    ---@type CraftingFramework.MaterialStorage.storedMaterial[]
    local materials = {}
    for _, itemStack in pairs(reference.object.inventory) do
        local storedMaterial = {
            item = itemStack.object,
            itemDatas = itemStack.variables,
            count = itemStack.count,
            storedIn = reference,
            storageInstance = self
        }
        if MaterialStorage.isValidStoredMaterial(storedMaterial) then
            table.insert(materials, storedMaterial)
        end
    end
    return materials
end

---Can be overridden by implementations of MaterialStorage
---@param params CraftingFramework.MaterialStorage.removeItem.params
---@return number The amount of items removed
function MaterialStorage:removeItem(params)
    logger:assert(params.reference.object.inventory ~= nil, "MaterialStorage %s has no inventory", params.reference.object.id)

    logger:trace("Removing %s %s", params.count, params.item.name or "")
    local numRemoved = tes3.removeItem{
        reference = params.reference,
        item = params.item,
        itemData = params.itemData,
        count = params.count,
        playSound = false,
        updateGUI = false
    }
    if numRemoved > 0 then MaterialStorage.clearNearbyMaterialsCache() end
    return numRemoved
end

return MaterialStorage
