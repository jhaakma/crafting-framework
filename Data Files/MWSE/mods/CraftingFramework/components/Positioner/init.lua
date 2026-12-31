local orienter = include("CraftingFramework.components.Orienter")
local Util = require("CraftingFramework.util.Util")
local config = require("CraftingFramework.config")
local decals = require('CraftingFramework.components.Decals')
local logger = Util.createLogger("Positioner")
local PositioningConfig = require("CraftingFramework.components.PositioningConfig")

-- Import submodules
local Geometry = require("CraftingFramework.components.Positioner.geometry")
local UI = require("CraftingFramework.components.Positioner.ui")
local Validation = require("CraftingFramework.components.Positioner.validation")
local State = require("CraftingFramework.components.Positioner.state")
local Placement = require("CraftingFramework.components.Positioner.placement")
local EventHandlers = require("CraftingFramework.components.Positioner.eventHandlers")
local Snapping = require("CraftingFramework.components.Positioner.snapping")

local m1 = tes3matrix33.new()


---@class CraftingFramework.Positioner
---@field lastItemOri tes3vector3|nil
---@field height number|nil
---@field currentSnapMatch CraftingFramework.Positioner.SnapResult|nil
---@field upAxis CraftingFramework.UpAxis
---@field active tes3reference|nil The currently positioned reference, or nil if not active
---@field handle Positioner.Handle|nil
---@field initialNoCollision boolean|nil
---@field initialMouseLookDisabled boolean|nil
---@field keepUpright boolean Whether placement keeps pitch and roll at zero
---@field canSnap boolean Whether the active object can snap to other objects
local Positioner = {
    maxReach = 100,
    minReach = 100,
    currentReach = 500,
    rotateMode = false,
    upAxis = 0,  -- Default to Z-up (Geometry.UpAxis.Z)
    logicalOrientation = nil,
    guideUpdateCounter = 0,
    currentSnapMatch = nil,
    canSnap = false,
    -- Configuration constants
    MOUSE_ROTATION_SENSITIVITY = 0.015,
    SCROLL_SPEED_SHIFT = 0.02,
    SCROLL_SPEED_NORMAL = 0.1,
    VERTICAL_MODE_THRESHOLD = 0.8,
    GUIDE_MENU_ALPHA = 0.8,
    GUIDE_MENU_WIDTH = 330,
    GUIDE_MENU_PADDING = 12,
    GUIDE_MENU_PADDING_HORIZONTAL = 12,
    GUIDE_MENU_ROW_BORDER = 4,
    config = config,
}

---@alias CraftingFramework.Positioner.PlacementSetting
---| '"free"' #Free placement - no rules applied
---| '"align"' #Align placement - aligns to walls or ground based on surface angle
---| '"snap"' #Snap placement - snaps to nearby snap points

local settings = {
    free = 'free',
    align = 'align',
    snap = 'snap'
}
local endPlacement

local function normalizeMode(mode)
    if mode == "ground" or mode == "wall" or mode == "smart" then
        return settings.align
    end
    return mode
end

local function finalPlacement()
    State.finalPlacement(Positioner, endPlacement)
end

local function applyUprightLimit(orientation)
    if not Positioner.keepUpright then return orientation end
    return tes3vector3.new(0, 0, orientation.z)
end

local function setUpAxis(positioner, newUpAxis)
    if positioner.keepUpright then return end
    if not positioner.active then
        positioner.upAxis = newUpAxis
        return
    end

    local prevHeight = positioner.height or 0
    local orient = (positioner.logicalOrientation or positioner.active.orientation):copy()

    if newUpAxis == Geometry.UpAxis.Z then
        -- Z-up (horizontal/normal)
        orient = tes3.player.orientation:copy()
        positioner.height = -positioner.boundMin.z
        positioner.upAxis = Geometry.UpAxis.Z
    else
        -- Non-Z up (vertical/standing)
        orient.x = -0.5 * math.pi
        orient.y = tes3.player.orientation.z
        orient.z = 0
        positioner.height = -positioner.boundMin.y
        positioner.upAxis = Geometry.UpAxis.Y
    end

    positioner.logicalOrientation = orient
    positioner.active.orientation = orient
    positioner.active.position = positioner.active.position + tes3vector3.new(0, 0, positioner.height - prevHeight)
end

function Positioner.updateGuide()
    UI.updateGuide(Positioner)
end


-- Called every simulation frame to reposition the item.
local function simulatePlacement()
    if not Positioner.active then
        return
    end
    Positioner.maxReach = tes3.getPlayerActivationDistance() + Geometry.getWidth(Positioner)
    Positioner.currentReach = math.min(Positioner.currentReach, Positioner.maxReach)

    -- Validate active reference
    if not Validation.validateActiveReference(Positioner, endPlacement) then
        return
    end

    -- Drop item if player readies combat or casts a spell
    if tes3.mobilePlayer.weaponReady or tes3.mobilePlayer.castReady then
        logger:debug("simulatePlacement: combat ready, drop active")
        finalPlacement()
        return
    end

    -- Cast ray along initial pickup direction rotated by the 1st person camera.
    Positioner.shadow_model.appCulled = true
    Positioner.active.sceneNode.appCulled = true

    local eyePos = tes3.getPlayerEyePosition()
    local eyeVec = tes3.getPlayerEyeVector()

    ---The position from the player's view to the max distance
    local lookPos = eyePos + eyeVec * Positioner.currentReach
    logger:trace("eyePos: %s, eyeVec: %s, lookPos: %s", eyePos, eyeVec, lookPos)

    -- Preserve the initial offset calculated during pickup
    -- This keeps the object at the same relative position to the look point
    local offset = Positioner.offset or tes3vector3.new(0, 0, 0)
    logger:trace("Positioner.offset: %s", offset)

    -- Calculate placement with wall pinning and water floating (unsnapped position)
    local placementResult = Placement.calculatePlacement(
        eyePos,
        eyeVec,
        Positioner.currentReach,
        offset,
        Positioner,
        settings
    )

    -- Check for snapping using the unsnapped position (snap mode only)
    local snapMatch = nil
    if config.persistent.placementSetting == settings.snap then
        snapMatch = Snapping.findSnapTarget(Positioner, placementResult.position)
    end
    Positioner.currentSnapMatch = snapMatch

    -- If snapping is active, use snap positioning
    if snapMatch and not Positioner.rotateMode then
        logger:trace("Snapping active, applying snap transformation")

        -- Calculate snap position and orientation
        local snappedPos, snappedOri = Snapping.applySnap(
            Positioner,
            snapMatch,
            Positioner.logicalOrientation or Positioner.active.orientation
        )

        snappedOri = applyUprightLimit(snappedOri)
        Positioner.logicalOrientation = snappedOri

        -- Apply snapped position and orientation
        Positioner.active.sceneNode.appCulled = false
        Positioner.active.position = snappedPos
        Positioner.active.orientation = snappedOri

        -- Update guide immediately when state changes
        Positioner.updateGuide()
        return
    end

    -- Track rotation delta for object orientation (not position)
    local rotationDelta = tes3.player.orientation.z - Positioner.playerLastOri.z
    -- Incrementally rotate the same amount as the player, to keep relative alignment with player.
    Positioner.playerLastOri = tes3.player.orientation:copy()
    if Positioner.rotateMode then
        -- Use inputController, as the player orientation is locked.
        logger:trace("rotate mode is active")
        local mouseX = tes3.worldController.inputController.mouseState.x
        logger:trace("mouse x: %s", mouseX)
        rotationDelta = Placement.calculateMouseRotation(mouseX, Positioner.MOUSE_ROTATION_SENSITIVITY)
    end

    -- Calculate final orientation based on placement context
    local baseOrientation = Positioner.logicalOrientation or Positioner.active.orientation
    local newOrientation = Placement.calculateOrientation(
        baseOrientation,
        rotationDelta,
        placementResult,
        settings,
        Positioner.upAxis,
        Positioner.pinToWall,
        config.persistent.placementSetting
    )
    newOrientation = applyUprightLimit(newOrientation)
    logger:trace("Calculated new orientation: %s", newOrientation)

    Positioner.active.sceneNode.appCulled = false
    Positioner.active.position = placementResult.position
    Positioner.active.orientation = newOrientation

    -- Track if wall-aligned for endPlacement logic
    local VERTICAL_THRESHOLD = 0.5
    Positioner.wasWallAligned = false
    if placementResult.didHitWall and placementResult.wallNormal then
        local normalZ = math.abs(placementResult.wallNormal.z)
        Positioner.wasWallAligned = normalZ < VERTICAL_THRESHOLD
    end

    -- Apply ground orientation if in align mode and should align to ground
    local didApplyGroundOrientation = false
    local doOrient = config.persistent.placementSetting == settings.align
    if doOrient then
        -- In align mode, only apply ground orientation if surface is not near-vertical
        local shouldApplyGroundOrientation = not Positioner.wasWallAligned

        if shouldApplyGroundOrientation then
            -- Calculate maxVerticalDistance as the widest dimension of the bounding box
            -- This represents the maximum reach from center, regardless of orientation
            local maxVerticalDistance = math.max(
                Positioner.boundMax.x - Positioner.boundMin.x,
                Positioner.boundMax.y - Positioner.boundMin.y,
                Positioner.boundMax.z - Positioner.boundMin.z
            )

            -- Apply ground orientation with upAxis awareness
            didApplyGroundOrientation = Placement.applyGroundOrientation(
                Positioner.active,
                Positioner.upAxis,
                maxVerticalDistance,
                Positioner.doFloat,
                Positioner.floatOffset,
                Positioner.maxSteepness,
                Positioner.keepUpright
            )

            if not didApplyGroundOrientation then
                -- Ground orientation failed, keep flat orientation
                if not Positioner.keepUpright and Geometry.isZUp(Positioner.upAxis) then
                    Positioner.active.orientation = tes3vector3.new(0, 0, Positioner.active.orientation.z)
                end
            else
                logger:trace("Ground orientation applied successfully")
            end
        end
    end

    -- Store logical orientation
    -- Always store only the Z rotation (yaw) for Z-up objects when in align mode
    -- Terrain tilt (X/Y) should be recalculated fresh each frame by applyGroundOrientation
    -- This prevents old terrain tilt from persisting when moving to new surfaces
    if didApplyGroundOrientation and not Positioner.keepUpright
        and Geometry.isZUp(Positioner.upAxis) then
        -- For ground-oriented objects, preserve only the yaw, not terrain tilt
        Positioner.logicalOrientation = tes3vector3.new(0, 0, Positioner.active.orientation.z)
    elseif didApplyGroundOrientation then
        -- Preserve the full orientation for fixed-tilt and non-Z-up objects
        Positioner.logicalOrientation = Positioner.active.orientation:copy()
    else
        Positioner.logicalOrientation = newOrientation
    end

    -- Update guide immediately when state changes
    Positioner.updateGuide()
end

-- Create event handler closures
local cellChanged = EventHandlers.createCellChangedHandler(Positioner, function(cancel) endPlacement(cancel) end)


-- On grabbing / dropping an item.
Positioner.togglePlacement = function(e)
    e = e or {}

    logger:debug("togglePlacement")
    if Positioner.active then
        State.toggleBlockActivate()
        logger:debug("togglePlacement: isActive, calling finalPlacement()")
        finalPlacement()
        return
    end

    local target = e.target
    local ray
    if not target then
        logger:debug("togglePlacement: no target")
        if tes3.menuMode() then
            logger:debug("togglePlacement: menuMode, return")
            return
        end
        ray = tes3.rayTest({
            position = tes3.getPlayerEyePosition(),
            direction = tes3.getPlayerEyeVector(),
            ignore = { tes3.player },
            maxDistance = tes3.getPlayerActivationDistance(),
            root = normalizeMode(config.persistent.placementSetting) == settings.align
                and tes3.game.worldLandscapeRoot or nil,
            accurateSkinned = true,
        })

        target = ray and ray.reference
    end

    -- Validate target
    local isValid, errorMsg = Validation.validateTarget(target, e.nonCrafted)
    if not isValid then
        if errorMsg and errorMsg ~= "No target found" and errorMsg ~= "Target not placeable" then
            tes3.messageBox{ message = errorMsg }
        end
        logger:debug("togglePlacement: %s", errorMsg or "validation failed")
        return
    end

    logger:debug("togglePlacement: passed checks, setting position variables")

    ---@cast target tes3reference

    -- Refusals must leave the player's hands, controls and preferred mode alone.
    State.toggleBlockActivate()
    if tes3.mobilePlayer.weaponReady then
        tes3.mobilePlayer.weaponReady = false
    elseif tes3.mobilePlayer.castReady then
        tes3.mobilePlayer.castReady = false
    end

    -- Calculate effective bounds including scale.
    Positioner.boundMin = target.object.boundingBox.min * target.scale
    Positioner.boundMax = target.object.boundingBox.max * target.scale
    Positioner.maxReach = tes3.getPlayerActivationDistance() + Geometry.getWidth(Positioner)
    local eye = tes3.getPlayerEyePosition()
    local direction = tes3.getPlayerEyeVector()
    -- For explicit targets include a small reach buffer to detect a wall behind them.
    local distance = ray and ray.distance or target.position:distance(eye) + 10
    Positioner.currentReach = math.min(distance, Positioner.maxReach)
    local projectedDistance = (target.position - eye):dot(direction)
    Positioner.offset = eye + direction * projectedDistance - target.position

    local posConfig = PositioningConfig.resolveForPlacement(target)

    -- Helper to resolve config values, skipping only nil, not false
    local function resolveConfig(...)
        for i = 1, select('#', ...) do
            local v = select(i, ...)
            if v ~= nil then return v end
        end
        return nil
    end

    Positioner.maxSteepness = resolveConfig(e.maxSteepness, posConfig.maxSteepness)
    if Positioner.maxSteepness == nil and target.baseObject.objectType == tes3.objectType.light then
        Positioner.maxSteepness = 0
    end
    Positioner.keepUpright = Positioner.maxSteepness == 0

    -- Detect and preserve the current upAxis from the object's orientation
    -- This allows re-grabbing objects that were placed with non-Z-up orientations
    local upAxisOrientation = Positioner.keepUpright and tes3vector3.new(0, 0, target.orientation.z)
        or target.orientation
    local upAxisData = Geometry.calculateUpAxis(
        upAxisOrientation,
        Positioner.VERTICAL_MODE_THRESHOLD,
        Positioner.boundMin,
        Positioner.boundMax
    )
    Positioner.upAxis = upAxisData.upAxis
    Positioner.height = upAxisData.height
    logger:debug("Detected upAxis: %s, height: %s", Positioner.upAxis, Positioner.height)

    -- Get exact ray to selection point, relative to 1st person camera.
    local basePos = target.position - tes3vector3.new(0, 0, Positioner.height or 0)
    Positioner.ray = tes3.worldController.armCamera.cameraRoot.worldTransform.rotation:transpose() * (basePos - eye)
    Positioner.playerLastOri = tes3.player.orientation:copy()
    Positioner.itemInitialPos = target.position:copy()
    Positioner.itemInitialOri = target.orientation:copy()
    Positioner.orientation = target.orientation:copy()

    -- For Z-up objects in align mode, store only yaw to allow terrain tilt to adapt
    -- For non-Z-up objects, preserve the full orientation
    if Geometry.isZUp(Positioner.upAxis) then
        Positioner.logicalOrientation = tes3vector3.new(0, 0, target.orientation.z)
    else
        Positioner.logicalOrientation = target.orientation:copy()
    end

    Positioner.active = target
    Positioner.initialNoCollision = target.hasNoCollision
    Positioner.active.hasNoCollision = true

    -- Initialize state for placement
    Positioner.wasWallAligned = false
    Positioner.currentSnapMatch = nil

    -- Check if this object can snap
    Positioner.canSnap = Snapping.isSnappingEnabled(Positioner)
    logger:debug("togglePlacement: canSnap = %s", Positioner.canSnap)

    -- Resolve all positioning config in one place with proper priority
    Positioner.pinToWall = resolveConfig(e.pinToWall, posConfig.pinToWall, false)
    Positioner.blockToggle = resolveConfig(e.blockToggle, posConfig.blockPlacementSettingToggle, false)
    logger:debug("togglePlacement: blockToggle = %s", Positioner.blockToggle)
    Positioner.doFloat = resolveConfig(e.doFloat, posConfig.floats, false)
    Positioner.floatOffset = resolveConfig(e.floatOffset, posConfig.floatOffset, 0)

    -- Snap-capable objects default to snap mode. Stable placement is free/align.
    local placementSetting
    if Positioner.canSnap then
        -- Snappable objects always default to snap mode
        placementSetting = resolveConfig(e.placementSetting, posConfig.placementSetting, settings.snap)
        logger:debug("Object can snap, using snap mode")
    else
        -- Non-snappable objects use configured defaults
        local defaultSetting = settings.align
        placementSetting = resolveConfig(e.placementSetting, posConfig.placementSetting, config.persistent.placementSetting, defaultSetting)

        -- Safety check: if somehow snap mode is selected for non-snappable, fall back to align
        if placementSetting == settings.snap then
            logger:debug("Object cannot snap, falling back to align mode")
            placementSetting = settings.align
        end
    end

    -- Legacy callers and item registrations may still supply wall/ground/smart.
    config.persistent.placementSetting = normalizeMode(placementSetting)

    decals.applyDecals(Positioner.active, config.persistent.placementSetting)
    tes3.playSound{ sound = "Menu Click" }

    event.register("cellChanged", cellChanged)
    tes3ui.suppressTooltip(true)

    logger:debug("togglePlacement: showing guide")
    Positioner.updateGuide()

    State.beginPlacement()
    event.register("simulate", simulatePlacement)

    local handle = {}
    function handle.endPlacement()
        if Positioner.handle == handle then endPlacement(true) end
    end
    Positioner.handle = handle
    event.trigger("CraftingFramework:StartPlacement", { reference = target, handle = handle })
    if Positioner.handle == handle then return handle end
end

--pre-declared above
endPlacement = function(cancel)
    if not Positioner.active then return end
    State.endPlacement(Positioner, simulatePlacement, cellChanged, settings, cancel)
end


-- Create event handler closures
local onLoad = EventHandlers.createLoadHandler(Positioner, function() endPlacement() end)
local rotateKeyDown = EventHandlers.createRotateKeyDownHandler(Positioner)
local rotateKeyUp = EventHandlers.createRotateKeyUpHandler(Positioner)
local toggleMode = EventHandlers.createToggleModeHandler(Positioner, settings)
Positioner.setUpAxis = function(upAxis) setUpAxis(Positioner, upAxis) end
local swapUpAxis = EventHandlers.createSwapUpAxisHandler(Positioner, Geometry.UpAxis)
local onMouseScroll = EventHandlers.createMouseScrollHandler(Positioner)
local blockActivation = EventHandlers.createBlockActivationHandler()
local onActiveKey = EventHandlers.createActivateKeyHandler(Positioner, function() Positioner.togglePlacement() end)

local function onInitialized()
    Positioner.shadow_model = tes3.loadMesh("craftingFramework/shadow.nif")
    Positioner.id_guide = tes3ui.registerID("ObjectPlacement:GuideMenu")

    -- Register all event handlers
    event.register("load", onLoad)
    event.register("keyDown", rotateKeyDown, { priority = -100})
    event.register("keyUp", rotateKeyUp)
    event.register("keyDown", toggleMode)
    event.register("keyDown", swapUpAxis)
    event.register("mouseWheel", onMouseScroll)
    event.register("activate", blockActivation, { priority = 500 })
    event.register("keyDown", onActiveKey, { priority = 100 })
    event.register("mouseButtonDown", onActiveKey, { priority = 100 })
end
event.register("initialized", onInitialized)


---@class Positioner.startPositioning.params
---@field target tes3reference
---@field nonCrafted? boolean
---@field pinToWall? boolean
---@field placementSetting? CraftingFramework.Positioner.PlacementSetting
---@field blockToggle? boolean
---@field doFloat? boolean
---@field floatOffset? number
---@field maxSteepness? number Zero places the object upright with no pitch or roll. Positive values cap terrain alignment angles in radians.

---@class Positioner.Handle
---@field endPlacement fun() Cancel the current placement operation

---@param e Positioner.startPositioning.params
---@return Positioner.Handle|nil handle A handle to control the placement, or nil if placement didn't start
Positioner.startPositioning = function(e)
    if Positioner.active then return nil end
    return Positioner.togglePlacement(e)
end

Positioner.endPlacement = endPlacement

event.register("CraftingFramework:startPositioning", function(e)
    Positioner.startPositioning(e)
end)

return Positioner
