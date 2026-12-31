local Util = require("CraftingFramework.util.Util")
local config = require("CraftingFramework.config")
local State = require("CraftingFramework.components.Positioner.state")
local decals = require('CraftingFramework.components.Decals')
local logger = Util.createLogger("Positioner.EventHandlers")

---@class CraftingFramework.Positioner.EventHandlers
local EventHandlers = {}

---Create event handler for cell changes
---@param positioner CraftingFramework.Positioner
---@param endPlacementCallback function
---@return function
function EventHandlers.createCellChangedHandler(positioner, endPlacementCallback)
    return function(e)
        -- To avoid problems, reset item if moving in or out of an interior cell
        if positioner.active and (positioner.active.cell.isInterior or e.cell.isInterior) then
            tes3.messageBox{ message = "You cannot move items between cells. Placement reset." }
            endPlacementCallback(true)
        end
    end
end

---Create event handler for load game
---@param positioner CraftingFramework.Positioner
---@param endPlacementCallback function
---@return function
function EventHandlers.createLoadHandler(positioner, endPlacementCallback)
    return function()
        if positioner.active then
            endPlacementCallback()
        end
    end
end

---Create event handler for rotate key down
---@param positioner CraftingFramework.Positioner
---@return function
function EventHandlers.createRotateKeyDownHandler(positioner)
    return function(e)
        if positioner.active then
            if e.keyCode == config.mcm.keybindRotate.keyCode then
                logger:debug("rotateKeyDown")
                if positioner.rotateMode then return false end
                positioner.initialMouseLookDisabled = tes3.mobilePlayer.mouseLookDisabled
                positioner.rotateMode = true
                tes3.mobilePlayer.mouseLookDisabled = true
                positioner.updateGuide()
                return false
            end
        end
    end
end

---Create event handler for rotate key up
---@param positioner CraftingFramework.Positioner
---@return function
function EventHandlers.createRotateKeyUpHandler(positioner)
    return function(e)
        if positioner.active then
            if e.keyCode == config.mcm.keybindRotate.keyCode then
                logger:debug("rotateKeyUp")
                State.endRotation(positioner)
                if positioner.updateGuide then
                    positioner.updateGuide()
                end
            end
        end
    end
end

---Create event handler for toggling placement mode
---@param positioner CraftingFramework.Positioner
---@param settings table
---@return function
function EventHandlers.createToggleModeHandler(positioner, settings)
    return function(e)
        if not config.persistent then return end
        if positioner.blockToggle then return end

        if positioner.active then
            if e.keyCode == config.mcm.keybindModeCycle.keyCode then
                -- Build available modes list based on object capabilities
                local modes = { settings.free, settings.align }
                if positioner.canSnap then
                    table.insert(modes, settings.snap)
                end

                local current = config.persistent.placementSetting or settings.align
                local nextMode = modes[1]
                for i, mode in ipairs(modes) do
                    if mode == current then
                        nextMode = modes[i + 1] or modes[1]
                        break
                    end
                end

                config.persistent.placementSetting = nextMode
                if positioner.active then
                    decals.applyDecals(positioner.active, config.persistent.placementSetting)
                    if positioner.updateGuide then
                        positioner.updateGuide()
                    end
                end
                tes3.playSound{ sound = "Menu Click" }
            end
        end
    end
end

local ROTATEABLE_TYPES = {
    [tes3.objectType.alchemy] = true,
    [tes3.objectType.ammunition] = true,
    [tes3.objectType.apparatus] = true,
    [tes3.objectType.armor] = true,
    [tes3.objectType.book] = true,
    [tes3.objectType.clothing] = true,
    [tes3.objectType.ingredient] = true,
    [tes3.objectType.leveledItem] = true,
    [tes3.objectType.lockpick] = true,
    [tes3.objectType.miscItem] = true,
    [tes3.objectType.probe] = true,
    [tes3.objectType.repairItem] = true,
    [tes3.objectType.weapon] = true,
}

function EventHandlers.canSwapUpAxis(positioner)
    return positioner.active and not positioner.keepUpright
        and ROTATEABLE_TYPES[positioner.active.baseObject.objectType] == true
end

---Create event handler for swapping mesh up axis
---@param positioner CraftingFramework.Positioner
---@param UpAxis table UpAxis constants
---@return function
function EventHandlers.createSwapUpAxisHandler(positioner, UpAxis)
    return function(e)
        if positioner.active then
            if e.keyCode == config.mcm.keybindSwapUpAxis.keyCode then
                if not EventHandlers.canSwapUpAxis(positioner) then
                    tes3.messageBox{ message = positioner.keepUpright
                        and "This item must stay upright." or "This item cannot be rotated." }
                    return
                end
                -- Toggle between Z-up and Y-up
                local newUpAxis = (positioner.upAxis == UpAxis.Z) and UpAxis.Y or UpAxis.Z
                if positioner.setUpAxis then
                    positioner.setUpAxis(newUpAxis)
                else
                    positioner.upAxis = newUpAxis
                end
                if positioner.updateGuide then
                    positioner.updateGuide()
                end
                tes3.playSound{ sound = "Menu Click" }
                return false
            end
        end
    end
end

---Create event handler for mouse scroll
---@param positioner CraftingFramework.Positioner
---@return function
function EventHandlers.createMouseScrollHandler(positioner)
    return function(e)
        if positioner.active then
            local multi = Util.isShiftDown() and positioner.SCROLL_SPEED_SHIFT or positioner.SCROLL_SPEED_NORMAL
            local change = multi * e.delta
            local newMaxReach = math.clamp(positioner.currentReach + change, positioner.minReach, positioner.maxReach)
            positioner.currentReach = newMaxReach
        end
    end
end

---Create event handler for blocking activation
---@return function
function EventHandlers.createBlockActivationHandler()
    return function(e)
        if e.activator == tes3.player and State.blocksActivation() then
            logger:debug("Positioning Active")
            return false
        end
    end
end

---Create event handler for activate key
---@param positioner CraftingFramework.Positioner
---@param togglePlacementCallback function
---@return function
function EventHandlers.createActivateKeyHandler(positioner, togglePlacementCallback)
    return function(e)
        if not positioner.active then return end
        local binding = tes3.getInputBinding(tes3.keybind.activate)
        if (binding.device == 0 and e.keyCode == binding.code)
            or (binding.device == 1 and e.button == binding.code) then
            togglePlacementCallback()
            return false
        end
    end
end

return EventHandlers
