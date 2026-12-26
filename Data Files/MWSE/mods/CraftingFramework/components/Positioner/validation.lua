local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("Positioner.Validation")

---@class CraftingFramework.Positioner.Validation
local Validation = {}

---Check if a target reference is placeable
---@param target tes3reference
---@return boolean
function Validation.isPlaceable(target)
    return target.data and target.data.crafted
end

---Validate that the active reference is still valid for placement
---@param positioner CraftingFramework.Positioner
---@param endPlacementCallback function
---@return boolean #true if valid, false if placement was ended
function Validation.validateActiveReference(positioner, endPlacementCallback)
    if not positioner.active then
        return false
    end

    -- Stop if player takes the object
    if positioner.active.deleted then
        logger:debug("Active reference is deleted, ending placement")
        endPlacementCallback()
        return false
    end

    -- Check for glitches
    if positioner.active.sceneNode == nil then
        logger:debug("sceneNode missing, ending placement")
        tes3.messageBox{ message = "Item location was lost. Placement reset." }
        positioner.active.position = positioner.itemInitialPos
        positioner.active.orientation = positioner.itemInitialOri
        endPlacementCallback()
        return false
    end

    -- Drop item if player readies combat or casts a spell
    if tes3.mobilePlayer.weaponReady then
        logger:debug("weapon ready, drop active")
        return false
    end

    return true
end

---@param object tes3object|tes3light
local function canCarry(object)
    local unCarryableTypes = {
        [tes3.objectType.light] = true,
        [tes3.objectType.container] = true,
        [tes3.objectType.static] = true,
        [tes3.objectType.door] = true,
        [tes3.objectType.activator] = true,
        [tes3.objectType.npc] = true,
        [tes3.objectType.creature] = true,
    }
    if object then
        if object.canCarry then
            return true
        end
        local objType = object.objectType
        if unCarryableTypes[objType] then
            return false
        end
        return true
    end
end

---Validate that a target can be placed
---@param target tes3reference
---@param nonCrafted boolean
---@return boolean, string? #valid, error message
function Validation.validateTarget(target, nonCrafted)
    if not target then
        return false, "No target found"
    end

    -- Filter by allowed object type
    if not (Validation.isPlaceable(target) or nonCrafted) then
        logger:debug("Target not placeable")
        return false, "Target not placeable"
    end

    if not tes3.hasOwnershipAccess{ target = target } then
        return false, "You cannot position someone else's property."
    end

    -- Workaround to avoid dupe-on-load bug when moving non-persistent refs into another cell
    if target.sourceMod and not target.cell.isInterior then
        if canCarry(target.object) then
            return false, "You must pick up and drop Positioner item first."
        end
        return false
    end

    return true, nil
end

return Validation
