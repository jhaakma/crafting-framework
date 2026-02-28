local Util = require("CraftingFramework.util.Util")
local orienter = include("CraftingFramework.components.Orienter")
local decals = require('CraftingFramework.components.Decals')
local config = require("CraftingFramework.config")
local Geometry = require("CraftingFramework.components.Positioner.geometry")
local logger = Util.createLogger("Positioner.State")

---@class CraftingFramework.Positioner.State
local State = {}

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

---End the placement session and clean up
---@param positioner CraftingFramework.Positioner
---@param simulatePlacementCallback function
---@param cellChangedCallback function
---@param settings table
function State.endPlacement(positioner, simulatePlacementCallback, cellChangedCallback, settings)
    logger:debug("endPlacement()")

    -- Check if shift is held to restore original position
    if Util.isShiftDown() then
        logger:debug("Shift held, restoring original position")
        positioner.active.position = positioner.itemInitialPos
        positioner.active.orientation = positioner.itemInitialOri
    else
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
                    positioner.maxSteepness
                )
            else
                logger:debug("Skipping ground drop - object is wall-aligned")
            end
        end
    end

    recreateRef(positioner.active)
    decals.applyDecals(positioner.active)
    event.unregister("simulate", simulatePlacementCallback)
    event.unregister("cellChanged", cellChangedCallback)
    tes3ui.suppressTooltip(false)

    local ref = positioner.active
    positioner.active.hasNoCollision = false
    positioner.active = nil
    positioner.rotateMode = nil
    positioner.upAxis = 0  -- Reset to Z-up
    positioner.logicalOrientation = nil
    positioner.wasWallAligned = false
    positioner.canSnap = false
    tes3.mobilePlayer.mouseLookDisabled = false

    local UI = require("CraftingFramework.components.Positioner.ui")
    UI.hideGuide(positioner)

    -- Double frame delay to ensure everything is cleaned up
    timer.delayOneFrame(function()
        timer.delayOneFrame(function()
            config.persistent.positioningActive = nil
        end)
    end)

    event.trigger("CraftingFramework:EndPlacement", { reference = ref })
end

---Block activation events temporarily
function State.toggleBlockActivate()
    event.trigger("BlockScriptedActivate", { doBlock = true })
    timer.delayOneFrame(function()
        event.trigger("BlockScriptedActivate", { doBlock = false })
    end)
end

return State
