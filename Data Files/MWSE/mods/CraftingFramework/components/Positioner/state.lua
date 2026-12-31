local Util = require("CraftingFramework.util.Util")
local orienter = include("CraftingFramework.components.Orienter")
local decals = require('CraftingFramework.components.Decals')
local config = require("CraftingFramework.config")
local Geometry = require("CraftingFramework.components.Positioner.geometry")
local logger = Util.createLogger("Positioner.State")

---@class CraftingFramework.Positioner.State
local State = {}

-- Keep activation blocked during placement and for the two frames after a drop.
-- A new placement owns a new token, even if the same object is picked up again.
local activationBlock
function State.beginPlacement()
    activationBlock = {}
end

function State.blocksActivation()
    return activationBlock ~= nil
end

event.register("loaded", function()
    activationBlock = nil
    -- A save made while placing an object in older versions may still have this flag.
    local saved = tes3.player and tes3.player.data[config.configPath]
    if saved then saved.positioningActive = nil end
end)

---Recreate a reference (disable then enable)
---@param ref tes3reference
local function recreateRef(ref)
    ref:disable()
    ref:enable()
end

---Finalize placement with optional reset to original position
---@param positioner CraftingFramework.Positioner
---@param endPlacementCallback function
function State.finalPlacement(positioner, endPlacementCallback)
    logger:debug("finalPlacement()")
    if positioner.active.deleted or positioner.active.disabled then
        endPlacementCallback()
        return
    end
    positioner.shadow_model.appCulled = true
    positioner.lastItemOri = positioner.active.orientation:copy()

    if Util.isShiftDown() then
        positioner.active.position = positioner.itemInitialPos
        positioner.active.orientation = positioner.itemInitialOri
    end

    tes3.playSound{ sound = "Menu Click" }
    if positioner.active.baseObject.objectType == tes3.objectType.light then
        Util.removeLight(positioner.active.sceneNode)
        Util.onLight(positioner.active)
    end

    endPlacementCallback()
end

function State.endRotation(positioner)
    if positioner.rotateMode then
        tes3.mobilePlayer.mouseLookDisabled = positioner.initialMouseLookDisabled
        positioner.initialMouseLookDisabled = nil
        positioner.rotateMode = false
    end
end

local function applyPlacement(positioner, settings, cancel)
    -- Check if shift is held to restore original position
    if cancel == true or (cancel == nil and Util.isShiftDown()) then
        logger:debug("Restoring original position")
        positioner.active.position = positioner.itemInitialPos
        positioner.active.orientation = positioner.itemInitialOri
    else
        if positioner.keepUpright then
            local orientation = positioner.active.orientation
            positioner.active.orientation = tes3vector3.new(0, 0, orientation.z)
        end
        -- If align mode, drop to ground (but not if wall-aligned)
        -- Snap mode does not apply ground alignment
        if config.persistent.placementSetting == settings.align then
            local isWallAligned = positioner.wasWallAligned or false

            if not isWallAligned then
                logger:warn("doFloat: %s, floatOffset: %s", positioner.doFloat, positioner.floatOffset)

                local Placement = require("CraftingFramework.components.Positioner.placement")
                -- Apply ground orientation with upAxis awareness
                Placement.applyGroundOrientation(
                    positioner.active,
                    positioner.upAxis,
                    nil, -- no maxVerticalDistance check on final drop
                    positioner.doFloat,
                    positioner.floatOffset,
                    positioner.maxSteepness,
                    positioner.keepUpright
                )
            else
                logger:debug("Skipping ground drop - object is wall-aligned")
            end
        end
    end

    recreateRef(positioner.active)
    decals.applyDecals(positioner.active)
    positioner.active.hasNoCollision = positioner.initialNoCollision
end

---End the placement session and clean up
---@param positioner CraftingFramework.Positioner
---@param simulatePlacementCallback function
---@param cellChangedCallback function
---@param settings table
---@param cancel? boolean Explicit finish/cancel, or nil to use Shift.
function State.endPlacement(positioner, simulatePlacementCallback, cellChangedCallback, settings, cancel)
    logger:debug("endPlacement()")
    local ref = positioner.active
    if not ref.deleted then
        -- A native pickup can leave a disabled reference valid for a frame.
        -- Its original collision flag is ours to restore, but its scene is not.
        if ref.disabled then
            ref.hasNoCollision = positioner.initialNoCollision
        else
            applyPlacement(positioner, settings, cancel)
        end
    end
    event.unregister("simulate", simulatePlacementCallback)
    event.unregister("cellChanged", cellChangedCallback)
    tes3ui.suppressTooltip(false)

    local handle = positioner.handle
    positioner.handle = nil
    positioner.initialNoCollision = nil
    positioner.active = nil
    State.endRotation(positioner)
    positioner.upAxis = 0  -- Reset to Z-up
    positioner.logicalOrientation = nil
    positioner.wasWallAligned = false
    positioner.canSnap = false
    positioner.keepUpright = false

    local UI = require("CraftingFramework.components.Positioner.ui")
    UI.hideGuide(positioner)

    local block = activationBlock
    timer.delayOneFrame(function()
        timer.delayOneFrame(function()
            if activationBlock == block then
                activationBlock = nil
            end
        end)
    end)

    event.trigger("CraftingFramework:EndPlacement", { reference = ref, handle = handle })
end

---Block activation events temporarily
function State.toggleBlockActivate()
    event.trigger("BlockScriptedActivate", { doBlock = true })
    timer.delayOneFrame(function()
        event.trigger("BlockScriptedActivate", { doBlock = false })
    end)
end

return State
