--[[
CarryableContainer.lua

This class represents a carryable container, which is a misc item that, when activated,
will open its associated container reference.

Usage:
Call CarryableContainer.register() to register a new carryable container.
See the CarryableContainer.containerConfig annotation for details on the config options.
]]

local config = require("CraftingFramework.carryableContainers.config")
local util = require("CraftingFramework.util.Util")
local logger = util.createLogger("CarryableContainer")
local ItemInstance = require("CraftingFramework.carryableContainers.components.ItemInstance")
local ItemFilter = require("CraftingFramework.carryableContainers.components.ItemFilter")
local Container = require("CraftingFramework.carryableContainers.components.Container")
local RefStack = require("CraftingFramework.util.RefStack")
local CopiedObjects = require("CraftingFramework.copiedObjects")
local Storage = require("CraftingFramework.carryableContainers.storage")
local Recovery = require("CraftingFramework.carryableContainers.recovery")

local MAX_CAPACITY = 65535

---Overrride function when activating from inventory
---@alias CarryableContainer.openFromInventory fun(self:CarryableContainer)
---Callback function when a copy of this container is created
---@alias CarryableContainer.onCopyCreatedData { copy: tes3misc, original: tes3misc }
---Container Config
---@class CarryableContainer.containerConfig
---@field itemId string The id of the item to use for the container
---@field filter CarryableContainers.DefaultItemFilter|string|nil The id of the filter to use for the container
---@field capacity number The capacity of the container
---@field hasCollision boolean? If set to true, the in-world reference will be an actual container, rather than the placed misc item. This will give it collision, but also means it can't be as easily moved
---@field weightModifier number? The weight of the contents of this container will be multiplied by this value.
---@field scale number? The scale of the placed container
---@field openFromInventory? fun(self:CarryableContainer)
---@field onCopyCreated? fun(self:CarryableContainer, data:CarryableContainer.onCopyCreatedData)
---@field onCopyLoaded? fun(self:CarryableContainer, data:CarryableContainer.onCopyCreatedData) Override the legacy registration hook when restoring a saved copy.
---@field getWeightModifier? fun(self:CarryableContainer):number Override function to get the weight modifier for this container
---@field getWeightModifierText? fun(self:CarryableContainer):string Override function to get the weight modifier text for this container
---@field getTooltip? fun(self:CarryableContainer):string An optional callback to add an additional tooltip to the container
---@field blockWorldActivate? boolean If set, the container will not be opened when activated in the world.
---@field allowUnfiltered? boolean If set, the filter button will be shown, but otherwise any item can be added to the container

---@class CarryableContainer.new.params : ItemInstance.new.params
---@field containerRef? tes3reference? If provided, the item will be created from the container reference
---@field ownerRef? tes3reference Inventory containing this item. Defaults to the player.

---A carrayable container is a misc item that, when activated
--- or equipped, will open its associated container reference
---@class CarryableContainer : ItemInstance
---@field reference tes3reference? The placed item, absent for inventory instances
---@field ownerRef tes3reference? Inventory containing this item
---@field item tes3misc
---@field containerConfig CarryableContainer.containerConfig
---@field data table
---@field filter CarryableContainers.ItemFilter|nil
local CarryableContainer = ItemInstance:new()


---Register a carryable container
---@param data CarryableContainer.containerConfig
function CarryableContainer.register(data, isCopy)
    assert(data.itemId, "No itemId provided for carryable container")
    data.capacity = data.capacity or MAX_CAPACITY
    logger:debug("Registering new CarryableContainer %s", data.itemId)
    local id = data.itemId:lower()
    --Register
    local registry = isCopy and config.registeredCopies or config.registeredContainers
    if registry[id] then
        logger:warn("CarryableContainer %s already exists, overwriting", id)
    end
    registry[id] = data
    CopiedObjects.register{
        id = id,
        onCopied = CarryableContainer.onCopied,
        onLoad = CarryableContainer.onLoad,
        isCopy = isCopy,
    }
end

local function registerCopy(original, copy)
    local template = CarryableContainer.getContainerConfig(original)
    if not template then return end
    local instance = table.copy(template)
    instance.itemId = copy.id
    instance.copyBaseId = template.copyBaseId or template.itemId:lower()
    CarryableContainer.register(instance, true)
    return template
end

function CarryableContainer.onLoad(original, copy)
    local template = registerCopy(original, copy)
    -- Existing mods such as Joy of Painting use this hook to register meshes
    -- and interactions. Restore those without replaying the storage transfer.
    local callback = template and (template.onCopyLoaded or template.onCopyCreated)
    if callback then
        callback(CarryableContainer, {copy = copy, original = original, loaded = true})
    end
end

function CarryableContainer.onCopied(original, copy)
    local template = registerCopy(original, copy)
    if not template then return end
    if not Storage.newCopy(original.id:lower(), copy.id:lower()) then
        logger:error("Could not assign storage from %s to %s", original.id, copy.id)
        return
    end
    local ref = Storage.resolve(copy.id:lower())
    if ref then ref.baseObject.name = copy.name end
    if template.onCopyCreated then
        template.onCopyCreated(CarryableContainer, {copy = copy, original = original})
    end
end

---@param item tes3item|tes3misc|tes3object The carryable object to get the container config for
---@return CarryableContainer.containerConfig|nil
function CarryableContainer.getContainerConfig(item)
    return CarryableContainer.getContainerConfigById(item.id)
end


---@param id string
---@return CarryableContainer.containerConfig|nil
function CarryableContainer.getContainerConfigById(id)
    local id = id:lower()
    if config.persistent.miscCopyToBaseMapping[id] then
        --if this is a copy of a container, get the base container config
        id = config.persistent.miscCopyToBaseMapping[id]
    end
    return config.registeredContainers[id] or config.registeredCopies[id]
end

---@return CarryableContainer|nil
function CarryableContainer.getCarryableFromReference(reference)
    if reference.baseObject.objectType == tes3.objectType.container then
        return CarryableContainer:new{
            containerRef = reference
        }
    else
        return CarryableContainer:new{
            reference = reference
        }
    end
end

-- Backing containers are deliberately disabled while a pack is carried.
-- A disabled reference is still usable, but a lock or trap blocks its whole subtree.
local function canAccessInventory(ref)
    if ref == tes3.player then return true end
    if CarryableContainer.isBrokenStorage(ref) then return false end
    if ref.baseObject.objectType ~= tes3.objectType.container then return true end
    local lock = ref.lockNode
    return not (lock and (lock.locked or lock.trap)) and tes3.hasOwnershipAccess{target = ref}
end

---@param reference? tes3reference
---@return CarryableContainer[]
function CarryableContainer.getCarryableContainersInInventory(reference, visited)
    local carriedContainers = {}
    reference = reference or tes3.player
    if not visited and not canAccessInventory(reference) then return carriedContainers end
    visited = visited or {}
    visited[reference] = true
    for _, stack in pairs(reference.object.inventory) do
        local carryable = CarryableContainer:new{ item = stack.object, ownerRef = reference }
        if carryable then
            local ref, reason = carryable:getContainerRef()
            if not reason and (not ref or not visited[ref] and carryable:canManage(ref)) then
                table.insert(carriedContainers, carryable)
                if ref then
                    for _, inner in ipairs(CarryableContainer.getCarryableContainersInInventory(ref, visited)) do
                        table.insert(carriedContainers, inner)
                    end
                end
            end
        end
    end
    return carriedContainers
end

---@class CarryableContainer.getItemCount.params : tes3.getItemCount.params
---@field itemData? tes3itemData
---@field reference tes3reference? Default: tes3.player


---Gets the full list of items in the reference's inventory, including items in containers
---@param reference? tes3reference Default: tes3.player
---@return tes3itemStack[] #The list of items
---@deprecated Use getInventory to get the ownerRef of each stack
function CarryableContainer.getFullInventory(reference, checkedContainers)
    local inventory = {}
    for _, result in ipairs(CarryableContainer.getInventory(reference, checkedContainers)) do
        table.insert(inventory, result.stack)
    end
    return inventory
end

---@class CarryableContainer.getInventory.result
---@field stack tes3itemStack
---@field ownerRef tes3reference

-- Keep the direct inventory first, then descend into each bag. Mark the
-- root as well so a pre-existing cycle cannot count it twice.
local function appendInventory(reference, visited, inventory)
    if visited[reference] or not canAccessInventory(reference) then return end
    visited[reference] = true
    local children = {}
    for _, stack in pairs(reference.object.inventory) do
        table.insert(inventory, {stack = stack, ownerRef = reference})
        local bag = CarryableContainer:new{item = stack.object, ownerRef = reference}
        local child = bag and bag:getContainerRef()
        if child then table.insert(children, child) end
    end
    for _, child in ipairs(children) do
        appendInventory(child, visited, inventory)
    end
end

---@param reference? tes3reference Default: tes3.player
---@return CarryableContainer.getInventory.result[]
function CarryableContainer.getInventory(reference, checkedContainers)
    local inventory = {}
    appendInventory(reference or tes3.player, checkedContainers or {}, inventory)
    return inventory
end

local function resolveItem(item)
    if type(item) == "string" then return tes3.getObject(item) end
    return item
end

local function matches(stack, item, itemData)
    if stack.object ~= item then return false end
    if not itemData then return true end
    for _, data in pairs(stack.variables or {}) do
        if data == itemData then return true end
    end
    return false
end

---@param e CarryableContainer.getItemCount.params
---@return number
function CarryableContainer.getItemCount(e)
    local item = resolveItem(e.item)
    if not item then return 0 end
    local count = 0
    for _, result in ipairs(CarryableContainer.getInventory(e.reference)) do
        if matches(result.stack, item, e.itemData) then
            if e.itemData then return 1 end
            count = count + result.stack.count
        end
    end
    return count
end

---@param e { item: string|tes3item, itemData?: tes3itemData, reference?: tes3reference }
---@return tes3itemStack|nil stack, tes3reference|nil ownerRef
function CarryableContainer.findItemStack(e)
    local item = resolveItem(e.item)
    if not item then return end
    for _, result in ipairs(CarryableContainer.getInventory(e.reference)) do
        if matches(result.stack, item, e.itemData) then
            return result.stack, result.ownerRef
        end
    end
end

-- Apply child weight and value changes before their parents read them.
-- A passive refresh must not allocate storage for an unopened copy.
---@param reference? tes3reference
function CarryableContainer.refreshInventoryStats(reference)
    local bags = CarryableContainer.getCarryableContainersInInventory(reference)
    for i = #bags, 1, -1 do
        local ref = bags[i]:getContainerRef()
        if ref then bags[i]:updateStats(ref) end
    end
end

local function refreshAfterTransfer(source, destination)
    local function refreshExternal(ref)
        if not ref or ref == tes3.player then return end
        local bag = CarryableContainer:new{containerRef = ref}
        if bag then bag:updateStats(ref) end
    end
    if source ~= tes3.player then CarryableContainer.refreshInventoryStats(source) end
    refreshExternal(source)
    refreshExternal(destination)
    CarryableContainer.refreshInventoryStats()
    -- MaterialStorage requires this module during initialization.
    local storage = package.loaded["CraftingFramework.components.MaterialStorage"]
    if storage then storage.clearNearbyMaterialsCache() end
end

local function canStore(item, destination)
    local bag = CarryableContainer:new{item = item}
    if not bag then return true end
    local ref, reason = bag:getContainerRef()
    if reason then return false end
    if not ref then return true end
    if ref == destination or not bag:canManage(ref) then return false end
    for _, nested in ipairs(CarryableContainer.getCarryableContainersInInventory(ref)) do
        if nested:getContainerRef() == destination then return false end
    end
    return true
end

local function resolveReference(ref)
    if type(ref) == "string" then return tes3.getReference(ref) end
    return ref and (ref.reference or ref)
end

-- Snapshot owners before changing any stacks. A destination inside the
-- search tree must never become another source for the same operation.
local function moveItems(e, transfer)
    local count = math.floor(e.count or 1)
    local item = resolveItem(e.item)
    if count <= 0 or not item then return 0 end
    if e.itemData then count = 1 end
    local source = resolveReference(transfer and e.from or e.reference)
    if not transfer and not e.reference then source = tes3.player end
    if not source then return 0 end
    local excluded = {}
    local destination
    if transfer then
        destination = resolveReference(e.to)
        if not destination or not canAccessInventory(destination)
            or not canStore(item, destination) then return 0 end
        excluded[destination] = true
    end

    local owners = {}
    for _, result in ipairs(CarryableContainer.getInventory(source, excluded)) do
        if matches(result.stack, item, e.itemData) then table.insert(owners, result.ownerRef) end
    end
    local params = table.copy(e)
    local moved = 0
    for _, owner in ipairs(owners) do
        params.count = count - moved
        if transfer then
            params.from, params.to = owner, destination
            moved = moved + tes3.transferItem(params)
        else
            params.reference = owner
            moved = moved + tes3.removeItem(params)
        end
        if moved >= count then break end
    end
    if moved > 0 then refreshAfterTransfer(source, destination) end
    return moved
end

---@class CarryableContainer.removeItem.params : tes3.removeItem.params
---@field reference tes3reference

---@param e CarryableContainer.removeItem.params
---@return number
function CarryableContainer.removeItem(e)
    return moveItems(e, false)
end

---@param e tes3.transferItem.params
---@return number
function CarryableContainer.transferItem(e)
    return moveItems(e, true)
end

---Checks whether a container reference is a carryable container
function CarryableContainer.isCarryableContainer(containerRef)
    return Container.getMiscIdfromReference(containerRef) ~= nil
end

-- Nearby searches may include arbitrary world containers. Do not let them
-- bypass the ownership check used when traversing a carried bag.
function CarryableContainer.isBrokenStorage(ref)
    if ref.deleted then return true end
    if ref == tes3.player or ref.baseObject.objectType ~= tes3.objectType.container then return false end
    local id = ref.baseObject.id:lower()
    if config.persistent.containerToMiscCopyMapping[id] then
        return not CarryableContainer.isCarryableContainer(ref)
    end
    if ref.baseObject.sourceMod then return false end
    if ref.data.carryableContainer then return true end
    for _, target in pairs(config.persistent.miscCopyToContainerMapping) do
        if target == id then return true end
    end
    return false
end

---Get the carryable container instance from an item
---@param item tes3item
function CarryableContainer.getFromItem(item)
    if item then
        return CarryableContainer:new{ item = item }
    end
end

---Construct an instance of a carryable container
---@param e CarryableContainer.new.params
---@return CarryableContainer|nil
function CarryableContainer:new(e)
    local item, itemData, reference = e.item, e.itemData, e.reference
    if e.containerRef then
        local miscId = Container.getMiscIdfromReference(e.containerRef)
        if not miscId then return nil end
        item = tes3.getObject(miscId)
        if not item then return nil end
        -- Only a linked, unique copy can identify a placed bag by object ID.
        -- An inventory tile must never resolve a different instance in the world.
        itemData, reference = nil, nil
        if config.getCopyBase(miscId:lower()) then
            local placed = tes3.getReference(miscId)
            if placed and not placed.deleted then reference = placed end
        end
    end
    assert(item or reference, "No item or reference provided to create a carryable container")

    local containerConfig = CarryableContainer.getContainerConfig(item or reference.baseObject)
    if not containerConfig then
        return nil
    end

    local carryableMisc = ItemInstance:new{
        item = item,
        itemData = itemData,
        reference = reference,
        dataKey = "carryableMisc",
        logger = logger,
    }
    self.__index = self
    setmetatable(carryableMisc, self)
    ---@cast carryableMisc CarryableContainer
    carryableMisc.containerConfig = containerConfig
    if not reference then carryableMisc.ownerRef = e.ownerRef or tes3.player end

    if containerConfig.filter then
        carryableMisc.filter = config.registeredItemFilters[containerConfig.filter]
    end

    return carryableMisc
end

---@return CarryableContainers.ItemFilter|nil
function CarryableContainer:getFilter()
    local filterId = self.containerConfig.filter
    if filterId then
        local filter = ItemFilter.getFilter(filterId)
        if not filter then
            logger:warn("%s has filter %s, but this has not been registered",
                self.item.id, filterId)
        end
        return filter
    end
end

function CarryableContainer:getContainerId()
    return config.persistent.miscCopyToContainerMapping[self.item.id:lower()]
end

-- The visible item and its backing container can have different owners.
-- Vanilla remains responsible for ordinary interactions with owned contents.
function CarryableContainer:canManage(ref)
    if self.reference and (self.reference.deleted or not tes3.hasOwnershipAccess{target = self.reference}) then
        return false
    end
    return ref ~= nil and canAccessInventory(ref)
end

function CarryableContainer:openFromInventory()
    local barterMenu = tes3ui.findMenu("MenuBarter")
    local inBarterMenu = barterMenu and barterMenu.visible
    if inBarterMenu then
        logger:warn("Can't open containers while bartering")
        return
    end

    local icon = tes3ui.findHelpLayerMenu("CursorIcon")
    local tile = icon and icon:getPropertyObject("MenuInventory_Thing", "tes3inventoryTile")
    if tile then
        logger:warn("Can't open containers when holding something")
        return
    end

    if not self:replaceInInventory() then return end
    local containerRef = self:getCreateContainerRef()
    if not self:canManage(containerRef) then return end

    Container.open(containerRef)
    local playerData = tes3.player.data
    timer.delayOneFrame(function()
        if tes3.player and tes3.player.data == playerData then self:updateStats() end
    end)
    return true
end

function CarryableContainer:openFromWorld()
    if not self:replaceInWorld() then return end
    local containerRef = self:getCreateContainerRef()
    if not self:canManage(containerRef) then return end

    Container.open(containerRef)
    return true
end

---Open the container
function CarryableContainer:open()
    self.logger:debug("open")

    --if ref, open from world, otherwise open from inventory
    if self.reference then
        logger:debug("Has reference, opening from world")
        self:openFromWorld()
    else
        if self.containerConfig.openFromInventory then
            logger:debug("No ref, Opening from inventory with custom function")
            self.containerConfig.openFromInventory(self)
        else
            logger:debug("No ref, Opening from inventory")
            self:openFromInventory()
        end
    end
end

function CarryableContainer.recalculateEncumbrance()
    local burden = tes3.getEffectMagnitude{reference = tes3.mobilePlayer, effect = tes3.effect.burden}
    local feather = tes3.getEffectMagnitude{reference = tes3.mobilePlayer, effect = tes3.effect.feather}
    local weight = tes3.player.object.inventory:calculateWeight() + burden - feather
    local oldWeight = tes3.mobilePlayer.encumbrance.currentRaw

    if (math.abs(oldWeight - weight) > 0.01) then
        logger:debug(string.format("Recalculating current encumbrance %.2f => %.2f", oldWeight, weight))
        tes3.setStatistic{reference = tes3.mobilePlayer, name = "encumbrance", current = weight}
    end
end

---@param e { includeWeightModifier: boolean? }?
function CarryableContainer:calculateWeight(e)
    e = e or { includeWeightModifier = false}
    e.includeWeightModifier = e.includeWeightModifier or false
    local container = self:getContainerRef()
    if not container then return 0 end
    local weightModifier = e.includeWeightModifier and self:getWeightModifier() or 1.0
    return container.object.inventory:calculateWeight()
        * weightModifier
end

---@param containerRef? tes3reference Already resolved storage for a passive inventory refresh
function CarryableContainer:updateStats(containerRef)
    if not self:isCopy() then
        logger:warn("not a copy, skipping updateStats to prevend modifying base object")
        return
    end
    containerRef = containerRef or self:getCreateContainerRef()
    if not containerRef then return end
    logger:debug("Updating weight of %s", self.item.id)
    local weightModifier = self:getWeightModifier() or 1.0
    logger:debug(" - Weight modifier is %s", weightModifier)
    --add up the weight off all items in the container ref and set it to this item's base weight plus the total
    local totalWeight = self:getBaseWeight()
    local totalValue = self:getBaseValue()
    ---@param stack tes3itemStack
    for _, stack in pairs(containerRef.object.inventory) do
        totalWeight = totalWeight + (stack.object.weight * stack.count * weightModifier)
        local value = stack.object.value
        local count = stack.count or 1
        logger:trace(" - Item %s has value %s", stack.object.id, value)
        logger:trace(" - Item %s has count %s", stack.object.id, count)
        --if has variables, iterate through and multiply value by condition
        if stack.variables then
            ---@param itemData tes3itemData
            for _, itemData in pairs(stack.variables) do
                totalValue = totalValue + tes3.getValue{ item = stack.object, itemData = itemData}
                count = count - 1
            end
        end
        totalValue = totalValue + (value * count)
        logger:trace(" - Total value of %s is %s", self.item.id, totalValue)
    end
    logger:debug(" - Total weight of %s is %s", self.item.id, totalWeight)
    self.item.weight = totalWeight
    self.item.value = math.floor(totalValue)

    CarryableContainer.recalculateEncumbrance()

end

function CarryableContainer:isCopy()
    return config.getCopyBase(self.item.id:lower()) ~= nil
end

---@return tes3misc
function CarryableContainer:createCopy()
    logger:debug("Creating copy of %s", self.item.id)
    local copy = self.item:createCopy{}
    if not copy then return end
    local id = copy.id:lower()
    -- MWSE normally fires objectCreated synchronously.
    if not config.persistent.miscCopyToBaseMapping[id] then
        CopiedObjects.persistCopy(self.item.id, id)
        CarryableContainer.onCopied(self.item, copy)
    end
    if not config.persistent.pendingStorage[id] then return end
    event.trigger("CraftingFramework:CarryableContainer_CopyCreated", {copy = copy, original = self.item})
    return copy
end

function CarryableContainer:getBaseId()
    return config.getCopyBase(self.item.id:lower())
        or self.item.id
end

function CarryableContainer:getBaseObject()
    return tes3.getObject(self:getBaseId())
end

function CarryableContainer:getBaseWeight()
    local baseObject = self:getBaseObject()
    if not baseObject then
        logger:error("Could not find base object for %s", self.item.id)
        return 0
    end
    return baseObject.weight
end

function CarryableContainer:getBaseValue()
    local baseObject = self:getBaseObject()
    if not baseObject then
        logger:error("Could not find base object for %s", self.item.id)
        return 0
    end
    return baseObject.value
end

function CarryableContainer:getName()
    return self.item.name
end

--Get the weight modifier for this container
function CarryableContainer:getWeightModifier()
    if self.containerConfig.getWeightModifier then
        return self.containerConfig.getWeightModifier(self)
    else
        return self.containerConfig.weightModifier
    end
end

---@return CarryableContainer?
function CarryableContainer:replaceInWorld()
    local original = self.reference
    if not original or original.deleted or not tes3.hasOwnershipAccess{target = original} then return end
    if not self:ensureAccessible() then return end
    logger:debug("Replacing container in world %s", self.item.id)

    local newMisc
    if not self:isCopy() then
        local copy = self:createCopy()
        if not copy then return end
        newMisc = tes3.createReference{
            object = copy,
            position = original.position,
            orientation = original.orientation,
            cell = original.cell,
            scale = self.containerConfig.scale or original.scale
        }
        if not newMisc then return end
    end

    local refStack = RefStack:new{
        reference = original,
        logger = util.createLogger("CarryableContainer.RefStack")
    }
    if refStack then refStack:returnExcess() end
    if newMisc then
        -- MWSE detaches itemData without deleting it. Move the whole instance,
        -- including condition, ownership and persistent data from other mods.
        local data = original.itemData
        if data then
            original.itemData = nil
            newMisc.itemData = data
        end
        original:delete()
        self.item = newMisc.baseObject --[[@as tes3misc]]
        self.id = self.item.id:lower()
        self.reference = newMisc
        self.dataHolder = newMisc
    end

    local safeRef = tes3.makeSafeObjectHandle(self.reference)
    if self.containerConfig.hasCollision then
        logger:debug("Large item, moving container to misc position")
        timer.frame.delayOneFrame(function()
            if not safeRef:valid() or safeRef:getObject() ~= self.reference then return end
            local containerRef = self:getCreateContainerRef()
            if not containerRef then return end

            logger:debug("Moving containerRef %s to position %.f, %.f, %.f",
                containerRef.object.id,
                self.reference.position.x,
                self.reference.position.y,
                self.reference.position.z)

            local newPosition = self.reference.position:copy()
            Container.positionCell{
                reference = containerRef,
                position = newPosition,
                orientation = self.reference.orientation:copy(),
                cell = self.reference.cell,
                forceCellChange = true
            }
            Container.unhide(containerRef)
            containerRef:updateLighting()
            if containerRef.sceneNode then
                containerRef.sceneNode.appCulled = false
                containerRef.sceneNode:updateProperties()
                containerRef.sceneNode:updateEffects()
            else
                logger:error("No scene node for %s", containerRef.object.id)
            end

            Container.hide(self.reference)
            tes3.dataHandler:updateCollisionGroupsForActiveCells{}
        end)
    else
        self.reference.scale = self.containerConfig.scale or self.reference.scale
        timer.frame.delayOneFrame(function()
            if not safeRef:valid() or safeRef:getObject() ~= self.reference then return end
            --move container to misc position
            local containerRef = self:getCreateContainerRef()
            if containerRef then
                logger:debug("Moving container %s to misc position", containerRef.object.name)
                Container.positionCell{
                    reference = containerRef,
                    position = self.reference.position,
                    orientation = self.reference.orientation,
                    cell = self.reference.cell,
                    forceCellChange = true
                }
                Container.hide(containerRef)
            end
        end)
    end

    return self
end

---@param ownerRef? tes3reference
---@return CarryableContainer?
function CarryableContainer:replaceInInventory(ownerRef)
    if self.reference then return end
    local reference = ownerRef or self.ownerRef or tes3.player
    if reference.deleted then return end
    if reference ~= tes3.player and not tes3.hasOwnershipAccess{target = reference} then return end
    if not self:ensureAccessible() then return end
    local itemData = self.dataHolder --[[@as tes3itemData?]]
    local stack = reference.object.inventory:findItemStack(self.item, itemData)
    if not stack then return end
    self.ownerRef = reference
    if self:isCopy() then return self end

    -- A stale plain tile must not consume a different, data-bearing instance.
    if not itemData and stack.variables and #stack.variables >= stack.count then return end

    local copy = self:createCopy()
    if not copy then return end
    local owner = itemData and itemData.owner
    local requirement = owner and itemData.requirement
    local removed = tes3.removeItem{
        reference = reference,
        item = self.item,
        itemData = itemData,
        playSound = false,
    }
    if removed ~= 1 then return end
    local function add(item)
        local count, _, data = tes3.addItem{
            reference = reference, item = item, itemData = itemData, playSound = false,
        }
        -- Replacing an item in place must not clear ownership. MWSE may have
        -- discarded otherwise stackable data, so only use its returned handle.
        if count == 1 and owner then
            data = data or tes3.addItemData{to = reference, item = item}
            if data then
                data.owner = owner
                data.requirement = requirement
            end
        end
        return count, data
    end
    local added, newData = add(copy)
    if added ~= 1 then
        local restored, originalData = add(self.item)
        self.dataHolder = originalData
        if restored ~= 1 then logger:error("Failed to restore %s after a failed replacement", self.item.id) end
        return
    end
    self.item = copy --[[@as tes3misc]]
    self.id = copy.id:lower()
    self.dataHolder = newData
    return self
end

---@return CarryableContainer?
function CarryableContainer:replace()
    if self.reference then
        return self:replaceInWorld()
    end
    return self:replaceInInventory()
end

---Returns what the capacity of the container should be, based on containerConfig and current MCM setting
function CarryableContainer:calculateCapacity()
    if config.mcm.enableInfiniteStorage then return MAX_CAPACITY end
    local capacity = self.containerConfig.capacity
    return capacity
end

CarryableContainer.audit = Recovery.audit
CarryableContainer.repair = Recovery.repair
CarryableContainer.openOrphan = Recovery.openOrphan

-- Passive callers must never allocate storage or scan the world.
function CarryableContainer:getContainerRef()
    return Storage.resolve(self.item.id:lower())
end

function CarryableContainer:ensureAccessible()
    return Recovery.ensure(self.item.id:lower())
end

---@return tes3reference?
function CarryableContainer:getCreateContainerRef()
    local ok, containerRef = self:ensureAccessible()
    if not ok then return end
    if not containerRef then
        if not self:isCopy() or not config.persistent.pendingStorage[self.item.id:lower()] then
            logger:error("Cannot create storage for %s", self.item.id)
            return
        end
        local containerObject = tes3.createObject{
            objectType = tes3.objectType.container,
            name = self.item.name,
            capacity = self:calculateCapacity(),
            mesh = self.item.mesh,
        }
        if not containerObject then return end
        containerObject.modified = true

        logger:debug("Created container object %s for %s", containerObject.id, self.item.id)
        containerRef = tes3.createReference{
            object = containerObject, ---@diagnostic disable-line assign-type-mismatch
            ---1000z below
            position = {
                x = tes3.player.position.x,
                y = tes3.player.position.y,
                z = tes3.player.position.z,
            },
            orientation = tes3.player.orientation,
            cell = tes3.player.cell,
            scale = self.containerConfig.scale or 1.0
        }

        if not containerRef then return end
        Container.hide(containerRef)
        if not Storage.bind(self.item.id, containerObject.id, nil, containerRef) then
            Storage.warn(self.item.id, "new storage could not be linked")
            return
        end

        logger:debug("Created container reference %s for %s", containerRef.id, self.item.id)
    end
    containerRef.persistent = true
    return containerRef
end

function CarryableContainer.mapItemToContainer(itemId, containerId, previousOwner)
    return Storage.bind(itemId, containerId, previousOwner)
end

---@class CarryableContainer.pickup.params
---@field doPlaySound? boolean `default: false` Whether to play the sound when picking up the item

---@param e? CarryableContainer.pickup.params
function CarryableContainer:pickup(e)
    e = e or {}
    logger:debug("Picking up %s", self.item.id)

    if not self.reference then
        logger:error("Trying to pickup item %s, but no reference exists", self.item.id)
        return
    end

    local safeRef = tes3.makeSafeObjectHandle(self.reference)
    timer.frame.delayOneFrame(function()
        if not safeRef or not safeRef:valid() then return end
        local ref = safeRef:getObject()
        if ref.deleted or not tes3.hasOwnershipAccess{target = ref} then return end
        if not self:ensureAccessible() then return end
        local containerRef, reason = self:getContainerRef()
        if reason or (containerRef and not tes3.hasOwnershipAccess{target = containerRef}) then return end
        local function claimPickup(activation)
            if activation.target == ref and activation.activator == tes3.player then activation.claim = true end
        end
        local function blockSound() return false end
        event.register("activate", claimPickup, { priority = 1000000 })
        if not e.doPlaySound then event.register("addSound", blockSound, { priority = 1000000 }) end
        local ok, err = pcall(function() tes3.player:activate(ref) end)
        event.unregister("activate", claimPickup)
        if not e.doPlaySound then event.unregister("addSound", blockSound) end
        if not ok then
            logger:error("Could not pick up %s: %s", self.item.id, err)
            return
        end
        if containerRef and tes3.player.object.inventory:contains(self.item) then
            Container.hide(containerRef)
        end
    end)
end

---Check if the container has been placed inside itself,
--- or in a container that is inside itself, etc.
--- If so, send it back to the player inventory with a message
function CarryableContainer:checkAndRemoveFromSelf()
    local containerRef = self:getContainerRef()
    if containerRef then
        ---Look for this container anywhere inside the container
        for _, result in ipairs(CarryableContainer.getInventory(containerRef)) do
            local stack = result.stack
            if stack.object then
                logger:debug("checkAndRemoveFromSelf - Checking stack %s", stack.object.id)
                logger:debug("Self.id: %s", self.item.id)

                --Check if adding container to itself
                local isItself = stack.object == self.item
                if isItself then
                    logger:debug("Removing %s from %s", self.item.id, containerRef.id)
                    tes3.transferItem{
                        from = result.ownerRef,
                        to = tes3.player,
                        item = stack.object,
                        count = stack.count,
                        playSound = false
                    }
                    tes3.messageBox("You cannot place this container inside itself")
                    return
                end
            end
        end
    end
end

---Check if the container has any items that are disallowed by the containers filter,
--- and send them back to the player's inventory
--- Also checks and removes any items that are containers inside themselves
function CarryableContainer:checkAndBlockTransfer()
    --Check container inventory for item with this container as its containerID on itemData and remove
    local containerRef = self:getContainerRef()
    if not self:canManage(containerRef) then return end
    logger:debug("Checking if misc item %s was placed in its own container %s",
        self.item.id, containerRef.id)

    ---@class CarryableContainer.checkAndBlockTransfer.itemsToRemove
    ---@field item tes3item
    ---@field itemData tes3itemData
    ---@field count number
    local itemsToRemove = {}
    local invalidMessage

    local children = {}
    for _, stack in pairs(containerRef.object.inventory) do
        local item = stack.object --[[@as tes3item]]
        local innerCarryable = CarryableContainer:new{ item = item }
        if innerCarryable then table.insert(children, innerCarryable) end
    end
    for _, child in ipairs(children) do
        child:checkAndRemoveFromSelf()
    end

    ---@param stack tes3itemStack
    for _, stack in pairs(containerRef.object.inventory) do
        logger:debug("Checking stack %s", stack.object.id)
        local item = stack.object --[[@as tes3item]]
        local count = stack.count
        local filter = self:getFilter()
        if filter and not self.containerConfig.allowUnfiltered then
            logger:debug("Checking filter")
            --Check itemData
            local numVariables = stack.variables and #stack.variables or 0
            if numVariables > 0 then
                ---@param itemData tes3itemData
                for _, itemData in ipairs(stack.variables) do
                    --check filtered
                    if not filter:isValid(item, itemData) then
                        logger:debug("Item with itemData %s is invalid", item.id)
                        table.insert(itemsToRemove, {
                            item = item,
                            itemData = itemData,
                        })
                        if not invalidMessage then
                            invalidMessage = filter:getInvalidMessage(item, itemData)
                        end
                    end
                end
            end
            ---If there are any without item data, check those too
            if count > numVariables then
                if not filter:isValid(item) then
                    logger:debug("Item %s is invalid", item.id)
                    table.insert(itemsToRemove, {
                        item = item,
                        count = count - numVariables,
                    })
                    if not invalidMessage then
                        invalidMessage = filter:getInvalidMessage(item)
                    end
                end
            end
        end
    end

    --Remove the filtered items
    if #itemsToRemove > 0 then
        logger:debug("Removing %d items from container %s", #itemsToRemove, containerRef.id)
        ---@param itemToRemove CarryableContainer.checkAndBlockTransfer.itemsToRemove
        for _, itemToRemove in ipairs(itemsToRemove) do
            logger:debug("  - %s", itemToRemove.item.id)
            tes3.transferItem{
                from = containerRef,
                to = tes3.player,
                item = itemToRemove.item, ---@diagnostic disable-line assign-type-mismatch
                itemData = itemToRemove.itemData,
                count = itemToRemove.count,
                playSound = false
            }
        end
        tes3.messageBox(invalidMessage or ItemFilter.defaultInvalidMessage)
    end
    refreshAfterTransfer(containerRef, tes3.player)
end


---Opens the Rename menu for a container
---@param e? { menuModeStaysOpen: boolean?, callback: fun() }
function CarryableContainer:openRenameMenu(e)
    if not self:canManage(self:getContainerRef()) then return end
    e = e or {}

    logger:debug("Opening rename menu")
    local menu = tes3ui.createMenu{
        id = "CarryableContainers_RenameMenu",
        fixedFrame = true
    }
    menu.minWidth = 300
    menu.absolutePosAlignX = 0.5
    menu.absolutePosAlignY = 0.5
    menu.flowDirection = "left_to_right"
    menu:createLabel{
        text = "Enter a new name:",
    }
    local t = { name = self:getName() }
    local textField = mwse.mcm.createTextField(menu, {
        buttonText = "Submit",
        variable = mwse.mcm.createTableVariable{
            id = "name",
            table = t
        },
        callback = function()
            logger:debug("New name: %s", t.name)
            if t.name == "" then
                logger:debug("Name is empty, keeping old name")
                tes3.messageBox("Renamed to %s", self:getName())
                menu:destroy()
                return
            end
            if t.name == self:getName() then
                logger:debug("Name is the same, keeping old name")
                tes3.messageBox("Renamed to %s", self:getName())
                menu:destroy()
                return
            end
            if #t.name > 31 then
                logger:debug("Name is too long")
                tes3.messageBox("Name too long")
                return
            end
            logger:debug("Renaming to %s", t.name)
            --Rename both the misc item and the container
            local ref = self:getCreateContainerRef()
            if not self:canManage(ref) then return end
            self.item.name = t.name
            ref.baseObject.name = t.name
            tes3.messageBox("Renamed to %s", t.name)
            menu:destroy()
            tes3ui.leaveMenuMode()
            if e.callback then e.callback() end
        end
    })
    tes3ui.acquireTextInput(textField.elements.inputField)
    tes3ui.enterMenuMode("CarryableContainers_RenameMenu")
end

-- Snapshot stacks before transferring. MWSE may delete a stack as soon as
-- the last instance leaves, and a full bag can accept fewer than requested.
local function transferBatch(containerRef, items, taking)
    local from = taking and containerRef or tes3.player
    local to = taking and tes3.player or containerRef
    local moved, requested = 0, 0
    for _, entry in ipairs(items) do
        local count = entry.count or 1
        if count > 0 and entry.item then
            requested = requested + count
            moved = moved + tes3.transferItem{
                from = from, to = to, item = entry.item, itemData = entry.itemData,
                count = count, playSound = false, updateGUI = false, limitCapacity = not taking,
            }
        end
    end
    if moved > 0 then
        refreshAfterTransfer(from, to)
        tes3.playSound{sound = "Item Misc Up"}
        tes3.updateInventoryGUI{reference = tes3.player}
        tes3.updateInventoryGUI{reference = containerRef}
    end
    if moved == 0 then
        tes3.messageBox(requested == 0 and "Nothing to transfer." or "Could not transfer the selected items.")
    elseif moved < requested then
        tes3.messageBox("Transferred %d of %d items.", moved, requested)
    end
    return moved
end

-- Capacity uses raw weight. A bag's weight modifier only affects the
-- encumbrance of whoever carries it.
---@param filter? CarryableContainers.ItemFilter
function CarryableContainer:transferFiltered(filter)
    local configuredFilter = self:getFilter()
    filter = filter or configuredFilter
    if not filter then return 0 end
    local ref = self:getCreateContainerRef()
    if not self:canManage(ref) then return 0 end
    local items, totalWeight = {}, 0
    local actor = tes3.player.object
    local function include(item, data, count)
        if not filter:isValid(item, data) or not canStore(item, ref) then return end
        if configuredFilter and configuredFilter ~= filter and not self.containerConfig.allowUnfiltered
            and not configuredFilter:isValid(item, data) then return end
        totalWeight = totalWeight + item.weight * count
        table.insert(items, {item=item, itemData=data, count=count})
    end
    for _, stack in pairs(actor.inventory) do
        local item = stack.object
        if item ~= self.item then
            local equippedWithData = false
            local plain = stack.count
            for _, data in ipairs(stack.variables or {}) do
                plain = plain - 1
                if actor:hasItemEquipped(item, data) then
                    equippedWithData = true
                else
                    include(item, data, 1)
                end
            end
            -- Readied ammunition and thrown weapons have no itemData.
            if plain > 0 and (equippedWithData or not actor:hasItemEquipped(item)) then
                include(item, nil, plain)
            end
        end
    end
    if totalWeight > ref.object.capacity - ref.object.inventory:calculateWeight() then
        tes3.messageBox("Not enough space in container")
        return 0
    end
    return transferBatch(ref, items, false)
end

function CarryableContainer:takeAll()
    local ref = self:getCreateContainerRef()
    if not self:canManage(ref) then return 0 end
    local items = {}
    for _, stack in pairs(ref.object.inventory) do
        table.insert(items, {item = stack.object, count = stack.count})
    end
    return transferBatch(ref, items, true)
end

---Transfer a specific list of items from the player to the container
---@param e { itemIds: string[] }
function CarryableContainer:transferPlayerToContainer(e)
    --create custom filter that returns true for items in the list
    local filter = ItemFilter:new{
        id = "",
        name = "transferPlayerToContainer",
        isValidItem = function(item)
            for _, id in ipairs(e.itemIds) do
                if item.id:lower() == id:lower() then
                    return true
                end
            end
            return false
        end
    }
    return self:transferFiltered(filter)
end

---@class (exact) CarryableContainer.transferPlayerToContainerWithDetails.items
---@field item tes3item Item to transfer
---@field count number Item count
---@field itemData tes3itemData? Item data

---Transfer a specific list of items with counts and itemData from the player to the container
---@param e { items: CarryableContainer.transferPlayerToContainerWithDetails.items[] }
function CarryableContainer:transferPlayerToContainerWithDetails(e)
    local ref = self:getCreateContainerRef()
    if not self:canManage(ref) then return 0 end
    local filter = not self.containerConfig.allowUnfiltered and self:getFilter()
    local items = {}
    for _, entry in ipairs(e.items) do
        local item, data = entry.item, entry.itemData
        if item and item ~= self.item and canStore(item, ref)
            and (not filter or filter:isValid(item, data)) then
            local stack = tes3.player.object.inventory:findItemStack(item, data)
            if stack then
                -- A delayed drop of a plain stack must never take a marked
                -- instance that was not on the original cursor tile.
                local available = data and 1 or stack.count - (stack.variables and #stack.variables or 0)
                local count = math.min(available, math.floor(entry.count or 1))
                if count > 0 then table.insert(items, {item=item, itemData=data, count=count}) end
            end
        end
    end
    return transferBatch(ref, items, false)
end

return CarryableContainer
