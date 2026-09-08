local CraftingFramework = require("CraftingFramework")
local Positioner = CraftingFramework.Positioner
local config = require("CraftingFramework.config")
local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("PerfecterPlacement")

local placeableTypes = {
    [tes3.objectType.alchemy] = true,
    [tes3.objectType.ammunition] = true,
    [tes3.objectType.apparatus] = true,
    [tes3.objectType.armor] = true,
    [tes3.objectType.book] = true,
    [tes3.objectType.clothing] = true,
    [tes3.objectType.ingredient] = true,
    [tes3.objectType.lockpick] = true,
    [tes3.objectType.miscItem] = true,
    [tes3.objectType.probe] = true,
    [tes3.objectType.repairItem] = true,
    [tes3.objectType.weapon] = true,
}

---@return tes3reference|nil
local function getTarget()
    local target = tes3.getPlayerTarget()
    if not target then
        local rayResult = tes3.rayTest{
            position = tes3.getPlayerEyePosition(),
            direction = tes3.getPlayerEyeVector(),
            ignore = { tes3.player },
            maxDistance = tes3.getPlayerActivationDistance(),
            accurateSkinned = true,
        }
        if rayResult and rayResult.reference then
            target = rayResult.reference
        end
    end
    if target then
        if placeableTypes[target.object.objectType] then
            return target
        end

        --only canCarry lights
        if target.object.objectType == tes3.objectType.light and target.object.canCarry then
            return target
        end

        if config.mcm.placementStaticsEnabled then
            return target
        end

        --Always support crafted items
        if target.supportsLuaData and target.data.crafted then
            return target
        end
    end
    return nil
end


event.register("keyDown", function(e)
    if not config.mcm.placementHotkeyEnabled then return end
    if not tes3.player then return end
    if tes3ui.menuMode() then return end

    -- Check only the base keyCode to allow shift modifier
    if e.keyCode == config.mcm.placementHotkey.keyCode then
        local target = getTarget()
        if Positioner.active then
            logger:debug("Toggling positioner off")
            Positioner.endPlacement()
        elseif target then
            logger:debug("Toggling positioner on")
            local positionParams = {
                target = target,
                nonCrafted = true,
            }
            Positioner.startPositioning(positionParams)
        end
    else
        logger:trace("Key pressed: %s", e.keyCode)
    end
end)

event.register("weaponReadied", function(e)
    if not config.mcm.placementHotkeyEnabled then return end
    if Positioner.active then
        logger:debug("Weapon readied, ending positioner")
        Positioner.endPlacement()
    end
end)


logger:info("Perfecter Placement component initialized")
