local TileDropper = require("CraftingFramework.components.TileDropper")
local CarryableContainer = require("CraftingFramework.carryableContainers.components.CarryableContainer")
TileDropper.register{
    name = "CarryableContainers",
    highlightColor = { 1, 1, 1 },
    isValidTarget = function(e)
        return CarryableContainer.getContainerConfig(e.item) ~= nil
    end,
    canDrop = function(e)
        if e.target.item == e.held.item then return false end
        --Check if passes the container filter
        local container = CarryableContainer:new{
            item = e.target.item,
            itemData = e.target.itemData,
        }
        if not container then return false end
        if container.containerConfig.allowUnfiltered then return true end
        local filter = container:getFilter()
        if not filter then return true end
        return filter:isValid(e.held.item, e.held.itemData)
    end,
    --transfer
    onDrop = function(e)
        local owner = e.reference
        if not owner or owner.deleted or e.target.item == e.held.item then return end
        if owner ~= tes3.player and not tes3.hasOwnershipAccess{target = owner} then return end
        local container = CarryableContainer:new{
            item = e.target.item,
            itemData = e.target.itemData,
            ownerRef = owner,
        }
        if not container then return end
        local alreadyCopy = container:isCopy()
        if not container:replaceInInventory() then return end
        local safeOwner = tes3.makeSafeObjectHandle(owner)
        local function doTransfer()
            if not safeOwner:valid() then return end
            local source = safeOwner:getObject()
            if not source.object.inventory:contains(container.item) then return end
            if source ~= tes3.player and not tes3.hasOwnershipAccess{target = source} then return end
            container:transferPlayerToContainerWithDetails{
                items = { {item = e.held.item, itemData = e.held.itemData, count = e.held.count} }
            }
        end
        if alreadyCopy then
            doTransfer()
        else
            timer.frame.delayOneFrame(doTransfer)
        end
    end
}

