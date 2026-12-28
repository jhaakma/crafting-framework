local config = require("CraftingFramework.carryableContainers.config")
local util = require("CraftingFramework.util.Util")
local logger = util.createLogger("CarryableEvents")
local CarryableContainer = require("CraftingFramework.carryableContainers.components.CarryableContainer")
local Container = require("CraftingFramework.carryableContainers.components.Container")

--[[
    When the player equips a carrayble container, we need to open it
]]
---@param e equipEventData
local function onEquipContainer(e)
    if e.reference and e.reference ~= tes3.player then return end
    logger:debug("equip")
    local carryableMisc = CarryableContainer:new{
        item = e.item,
        itemData = e.itemData,
        ownerRef = e.reference,
    }
    if carryableMisc then
        logger:debug("Opening container %s", carryableMisc.item.id)
        timer.frame.delayOneFrame(function()
            carryableMisc:open()
        end)
        return true
    end
end
event.register("equip", onEquipContainer)

--[[
    When the player activates a carrayble container, we need to open it
]]
---@param e activateEventData
local function onActivateContainer(e)
    if e.activator and e.activator ~= tes3.player then return end
    logger:debug("activate")
    if tes3ui.menuMode() then
        logger:debug("Menu mode, skip")
        return
    end

    --If actiuvating a container, pick up if shift down, otherwise do nothing
    --If activating a misc item, pick up if shift down, otherwise open
    local miscCarryable = CarryableContainer:new{ reference = e.target }
    if miscCarryable then
        if not tes3.hasOwnershipAccess{target = e.target} then return end
        if miscCarryable.containerConfig.blockWorldActivate then
            logger:debug("Blocking world activate")
            return
        end
        logger:debug("Activating misc item")
        if not util.isQuickModifierDown() then
            logger:debug("Opening misc item")
            miscCarryable:open()
            return true
        end
        return --else pick up misc ref
    end

    local containerCarryable = CarryableContainer:new{ containerRef = e.target }
    if containerCarryable then
        if Container.isOpening(e.target) then return end
        if not containerCarryable:canManage(e.target) then return end
        if containerCarryable.containerConfig.blockWorldActivate then
            logger:debug("Blocking world activate")
            return true
        end
        logger:debug("Activating container")
        if util.isQuickModifierDown() then
            logger:debug("Quick modifier is down, picking up")
            containerCarryable:pickup{ doPlaySound = true }
            return true
        end
        return --else activate container
    end
end
event.register("activate", onActivateContainer)

--[[
    Many tiles are updated in a single frame, but we only want to do updates once
    When a tile is updated, set the flag to true and then check it in the enterFrame event
]]
local tileUpdatedThisFrame = false
local function updateContainer(ref)
    local bag = ref and CarryableContainer:new{containerRef = ref}
    if bag and bag:canManage(ref) then
        bag:checkAndBlockTransfer()
    end
end

event.register("enterFrame", function()
    if not tileUpdatedThisFrame then return end
    updateContainer(Container.getMenuReference())
    tileUpdatedThisFrame = false
end)

-- Closing or switching containers before enterFrame must not skip the
-- filter and cycle checks or leave a nested parent's displayed weight stale.
event.register("containerClosed", function(e)
    if tileUpdatedThisFrame then updateContainer(e.reference) end
end)

event.register("itemTileUpdated", function(e)
    if tileUpdatedThisFrame then return end
    --Check container is open
    local contentsMenu = tes3ui.findMenu(tes3ui.registerID("MenuContents"))
    if contentsMenu == nil or contentsMenu.visible == false then
        return
    end
    tileUpdatedThisFrame = true
end)


---@param e itemDroppedEventData
event.register("itemDropped", function(e)
    if not e.reference then return end
    local carryableMisc = CarryableContainer:new{
        reference = e.reference
    }
    if carryableMisc then
        logger:debug("Replacing dropped reference")
        carryableMisc:replaceInWorld()
        return true
    end
end, { priority = -200})


event.register("itemTileUpdated", function(itemTileEventData)
    itemTileEventData.element:registerBefore("mouseClick", function(e)
        -- Fire off an event when the tile is clicked for other modules to hook into.
        local tileData = e.source:getPropertyObject("MenuInventory_Thing", "tes3inventoryTile") --- @type tes3inventoryTile
        tileData = tileData or e.source:getPropertyObject("MenuContents_Thing", "tes3inventoryTile")
        if not tileData then return end

        logger:debug("Clicked on container")
        local menu = e.source:getTopLevelMenu()
        local owner = tes3.player
        if menu and menu.name == "MenuContents" then
            owner = Container.getMenuReference(menu)
            if not owner then return end
        end
        local container = CarryableContainer:new{ item = tileData.item, itemData = tileData.itemData, ownerRef = owner }
        if not container then
            logger:debug("not a carryable container")
            return
        end
        if util.isQuickModifierDown() and not util.getHeldTile() then
            local isEquipped = owner == tes3.player and tes3.player.object:hasItemEquipped(tileData.item)
            --menu click sound
            tes3.worldController.menuClickSound:play()
            local opened = container:openFromInventory()

            if opened and isEquipped then
                logger:debug("Container is equipped, triggering equip again in case it was replaced")
                tes3.mobilePlayer:equip{ item = container.item }
            end

            return false
        end
        container:setSafeInstance()
        timer.frame.delayOneFrame(function()
            if container:valid() then
                container:updateStats()
            end
        end)
    end)
end)

event.register("loaded", function()
    tileUpdatedThisFrame = false
    CarryableContainer.recalculateEncumbrance()
    -- An enchanted item can outlive the intermediate copy it was made from.
    -- Restore its registration from the saved root without replaying a transfer.
    for id, base in pairs(config.persistent.miscCopyToBaseMapping) do
        if not config.registeredCopies[id] and not config.persistent.retiredCopies[id]
            and config.registeredContainers[base] then
            local original, copy = tes3.getObject(base), tes3.getObject(id)
            if original and copy then CarryableContainer.onLoad(original, copy) end
        end
    end
    for originalId, copiedId in pairs(config.persistent.containerCopies) do
        logger:info("Registering copied carryable container. Original: %s, New: %s",
        originalId, copiedId)
        local containerConfig = CarryableContainer.getContainerConfigById(originalId)
        if containerConfig then
            ---@type CarryableContainer.containerConfig
            local newConfig = table.copy(containerConfig)
            newConfig.itemId = copiedId
            newConfig.copyBaseId = originalId:lower()
            CarryableContainer.register(newConfig, true)
        end
    end

    -- Even a partial link may be the only remaining evidence of ownership.
    for miscId, _ in pairs(config.persistent.miscCopyToContainerMapping) do
        if not config.getCopyBase(miscId) then
            logger:warn("Preserving incomplete storage link for %s", miscId)
        end
    end
end)
