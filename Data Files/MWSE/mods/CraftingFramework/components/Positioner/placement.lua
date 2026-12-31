local Util = require("CraftingFramework.util.Util")
local Geometry = require("CraftingFramework.components.Positioner.geometry")
local logger = Util.createLogger("Positioner.Placement")

---@class CraftingFramework.Positioner.Placement
local Placement = {}

---@class CraftingFramework.PlacementResult
---@field position tes3vector3
---@field orientation tes3vector3?
---@field wallNormal tes3vector3?
---@field didHitWall boolean
---@field distance number?

---@class CraftingFramework.RayTestResult
---@field hit boolean
---@field distance number?
---@field position tes3vector3?
---@field normal tes3vector3?
---@field reference tes3reference?

---Perform a ray test and return structured result
---@param eyePos tes3vector3
---@param direction tes3vector3
---@param maxDistance number
---@param ignore table
---@return CraftingFramework.RayTestResult
function Placement.performRayTest(eyePos, direction, maxDistance, ignore)
    local ray = tes3.rayTest{
        position = eyePos,
        direction = direction,
        ignore = ignore,
        maxDistance = maxDistance,
        accurateSkinned = true,
        returnNormal = true,
    }

    if ray and ray.intersection then
        return {
            hit = true,
            distance = ray.distance,
            position = ray.intersection,
            normal = ray.normal,
            reference = ray.reference
        }
    end

    return { hit = false }
end

---Check if wall pinning should be applied
---@param settings table
---@param positioner CraftingFramework.Positioner
---@return boolean
local function shouldPinToWall(settings, positioner)
    -- Only apply wall pinning in align mode or when explicitly enabled
    -- Snap mode should not use wall pinning
    return positioner.config.persistent.placementSetting == settings.align
    or positioner.pinToWall
end

---Apply wall pinning to position an object against surfaces
---@param targetPos tes3vector3
---@param eyePos tes3vector3
---@param currentReach number
---@param active tes3reference
---@param boundMin tes3vector3
---@param player tes3reference
---@param upAxis CraftingFramework.UpAxis
---@return tes3vector3, tes3vector3? # position, wallNormal
function Placement.applyWallPinning(targetPos, eyePos, currentReach, active, boundMin, player, upAxis)
    logger:trace("Pin to wall")
    local rayVec = (targetPos - eyePos):normalized()
    logger:trace("rayVec: %s", rayVec)

    local rayResult = Placement.performRayTest(eyePos, rayVec, currentReach, { active, player })

    if rayResult.hit then
        local boundMin = active.object.boundingBox.min * active.scale
        local boundMax = active.object.boundingBox.max * active.scale

        -- Get the depth of the object perpendicular to the wall
        -- This is the Y dimension for Z-up (horizontal), Z dimension for Y-up (vertical)
        local depth = Geometry.isZUp(upAxis)
            and math.max(math.abs(boundMin.y), math.abs(boundMax.y))
            or math.max(math.abs(boundMin.z), math.abs(boundMax.z))

        -- Add buffer to prevent clipping
        local buffer = 0.0
        local offset = depth + buffer

        logger:trace("boundMin: %s, boundMax: %s, depth: %s, offset: %s", boundMin, boundMax, depth, offset)

        -- Position object perpendicular to wall surface, not along ray direction
        -- This ensures consistent offset regardless of viewing angle
        local wallPos = rayResult.position
        local newPos = wallPos + rayResult.normal * offset

        logger:trace("new targetPos: %s, normal: %s", newPos, rayResult.normal)
        return newPos, rayResult.normal
    end

    return targetPos, nil
end

---Apply water floating constraints
---@param targetPos tes3vector3
---@param waterLevel number?
---@param floatOffset number
---@return tes3vector3
function Placement.applyWaterFloating(targetPos, waterLevel, floatOffset)
    if waterLevel and targetPos.z < waterLevel then
        targetPos.z = waterLevel - floatOffset
    end
    return targetPos
end

---Calculate rotation delta from mouse input
---@param mouseX number
---@param mouseSensitivity number
---@return number
function Placement.calculateMouseRotation(mouseX, mouseSensitivity)
    return mouseSensitivity * mouseX
end

---Calculate the placement result for the object being placed
---@param eyePos tes3vector3
---@param eyeVec tes3vector3
---@param currentReach number
---@param offset tes3vector3
---@param positioner CraftingFramework.Positioner
---@param settings table
---@return CraftingFramework.PlacementResult
function Placement.calculatePlacement(eyePos, eyeVec, currentReach, offset, positioner, settings)
    local adjustedReach = currentReach
    local wallNormal = nil
    local didHitWall = false

    -- For align mode only, check if there's an obstacle in the way and limit reach
    -- This prevents placing objects through walls/terrain
    -- Snap and free modes do not use obstacle detection
    if positioner.config.persistent.placementSetting == settings.align then
        logger:trace("Align mode: checking for obstacles")
        local rayResult = Placement.performRayTest(eyePos, eyeVec, currentReach, { positioner.active, tes3.player })

        if rayResult.hit then
            -- If there's an obstacle closer than currentReach, limit placement to that distance
            logger:trace("Obstacle detected at distance %s (currentReach: %s)", rayResult.distance, currentReach)
            adjustedReach = rayResult.distance
        end
    end

    local targetPos = eyePos + eyeVec * adjustedReach - offset
    logger:trace("targetPos: %s", targetPos)

    if shouldPinToWall(settings, positioner) then
        local newPos, normal = Placement.applyWallPinning(
            targetPos,
            eyePos,
            currentReach,
            positioner.active,
            positioner.boundMin,
            tes3.player,
            positioner.upAxis
        )
        targetPos = newPos
        wallNormal = normal
        didHitWall = normal ~= nil
    end

    if positioner.doFloat then
        local waterLevel = positioner.active.cell.waterLevel
        targetPos = Placement.applyWaterFloating(targetPos, waterLevel, positioner.floatOffset)
    end

    return {
        position = targetPos,
        wallNormal = wallNormal,
        didHitWall = didHitWall
    }
end

---Calculate orientation based on placement mode and context
---@param baseOrientation tes3vector3
---@param rotationDelta number
---@param placementResult CraftingFramework.PlacementResult
---@param settings table
---@param upAxis CraftingFramework.UpAxis
---@param pinToWall boolean
---@param placementSetting string
---@return tes3vector3
function Placement.calculateOrientation(baseOrientation, rotationDelta, placementResult, settings, upAxis, pinToWall, placementSetting)
    -- Thresholds for align mode angle detection
    local VERTICAL_THRESHOLD = 0.5  -- If |normal.z| < 0.5, surface is near-vertical (wall-like)
    local HORIZONTAL_THRESHOLD = 0.7  -- If |normal.z| > 0.7, surface is near-horizontal (ground-like)

    -- If we hit a wall and should align to it
    if placementResult.didHitWall and placementResult.wallNormal then
        local shouldAlignToWall = false

        if placementSetting == settings.align then
            -- Align mode: align to wall only if surface is near-vertical
            local normalZ = math.abs(placementResult.wallNormal.z)
            shouldAlignToWall = normalZ < VERTICAL_THRESHOLD
            logger:trace("Align mode: normal.z = %s, shouldAlignToWall = %s", normalZ, shouldAlignToWall)
        elseif placementSetting == settings.free then
            -- Free mode with pinToWall enabled
            shouldAlignToWall = pinToWall
        end
        -- Snap mode never applies wall alignment

        if shouldAlignToWall then
            if not Geometry.isZUp(upAxis) then
                -- Non-Z up axis: align vertically to wall
                local wallYaw = math.atan2(-placementResult.wallNormal.x, -placementResult.wallNormal.y)
                local finalY = Geometry.wrapRadians(wallYaw + rotationDelta)
                logger:trace(
                    "Aligning to wall (upAxis=%s). Wall yaw: %s, rotation delta: %s, final Y: %s",
                    upAxis,
                    wallYaw,
                    rotationDelta,
                    finalY
                )
                return tes3vector3.new(-0.5 * math.pi, finalY, 0)
            end

            -- Z-up: align flat to wall
            local wallOrientation = Geometry.calculateWallOrientation(placementResult.wallNormal)
            local finalZ = Geometry.wrapRadians(wallOrientation.z + rotationDelta)
            logger:trace("Aligning to wall. Wall orientation: %s, rotation delta: %s, final Z: %s", wallOrientation, rotationDelta, finalZ)
            return tes3vector3.new(wallOrientation.x, wallOrientation.y, finalZ)
        else
            logger:trace("Hit wall but not aligning (horizontal surface, snap mode, or free mode)")
        end
    end

    -- Apply rotation based on up axis
    if not Geometry.isZUp(upAxis) then
        -- Non-Z up: rotate around Y axis (vertical)
        local newY = Geometry.wrapRadians(baseOrientation.y + rotationDelta)
        return tes3vector3.new(-0.5 * math.pi, newY, 0)
    end

    -- Z-up: rotate around Z axis
    local newZ = Geometry.wrapRadians(baseOrientation.z + rotationDelta)

    -- Use flat orientation (terrain tilt only applied in align mode via applyGroundOrientation)
    -- This ensures terrain tilt is calculated fresh each frame, preventing stuck orientations
    return tes3vector3.new(0, 0, newZ)
end

---Get the bottom offset for the current upAxis
---Only Z-up (horizontal) and Y-up (vertical) are supported
---@param ref tes3reference
---@param upAxis CraftingFramework.UpAxis
---@return number
local function getBottomOffset(ref, upAxis)
    local bb = ref.object.boundingBox
    local scale = ref.scale

    if upAxis == Geometry.UpAxis.Z then
        -- Z-up (horizontal): bottom is min.z
        return bb.min.z * scale
    else
        -- Y-up (vertical): bottom is min.y
        return bb.min.y * scale
    end
end

---Get the top offset for raycast starting position
---Only Z-up (horizontal) and Y-up (vertical) are supported
---@param ref tes3reference
---@param upAxis CraftingFramework.UpAxis
---@return number
local function getTopOffset(ref, upAxis)
    local bb = ref.object.boundingBox
    local scale = ref.scale

    if upAxis == Geometry.UpAxis.Z then
        -- Z-up (horizontal): top is max.z
        return bb.max.z * scale
    else
        -- Y-up (vertical): top is max.y
        return bb.max.y * scale
    end
end

---Get ignore list for raycasts (NPCs, creatures, etc.)
---@param ref tes3reference
---@return table
local function getIgnoreList(ref)
    local ignoreList = { tes3.player, ref }
    for thisRef in ref.cell:iterateReferences() do
        local objType = thisRef.baseObject.objectType
        if objType == tes3.objectType.npc or objType == tes3.objectType.creature then
            table.insert(ignoreList, thisRef)
        end
    end
    return ignoreList
end

---Apply ground positioning and orientation for any upAxis
---@param ref tes3reference
---@param upAxis CraftingFramework.UpAxis
---@param maxVerticalDistance number?
---@param doFloat boolean?
---@param floatOffset number?
---@param maxSteepness number? Max angle in radians (default 50 degrees)
---@param keepUpright boolean? Keep pitch and roll at zero while placing on the surface
---@return boolean success
function Placement.applyGroundOrientation(ref, upAxis, maxVerticalDistance, doFloat, floatOffset, maxSteepness, keepUpright)
    logger:trace("applyGroundOrientation: upAxis=%s, maxSteepness=%s", upAxis, maxSteepness)

    local topOffset = getTopOffset(ref, upAxis)
    local startPos = ref.position + tes3vector3.new(0, 0, topOffset)
    local ignoreList = getIgnoreList(ref)

    -- Raycast downward
    local result = tes3.rayTest{
        position = startPos,
        direction = tes3vector3.new(0, 0, -1),
        ignore = ignoreList,
        returnNormal = true,
        useBackTriangles = false,
        accurateSkinned = true,
    }

    -- If no hit going down, try going up
    if not result then
        result = tes3.rayTest{
            position = startPos,
            direction = tes3vector3.new(0, 0, 1),
            ignore = ignoreList,
            returnNormal = true,
            useBackTriangles = true,
            accurateSkinned = true,
        }
    end

    if not result then
        logger:trace("applyGroundOrientation: no ground found")
        return false
    end

    -- Check if too far
    if maxVerticalDistance then
        -- Use 3x the widest dimension as tolerance
        -- Since maxVerticalDistance is now the widest bound, this properly scales with object size
        local tolerance = maxVerticalDistance + 20
        local tooFar = math.abs(result.intersection.z - ref.position.z) > tolerance
        if tooFar then
            logger:trace("applyGroundOrientation: too far from ground (distance: %s, tolerance: %s)",
                math.abs(result.intersection.z - ref.position.z), tolerance)
            return false
        end
    end

    -- Handle water floating
    local isFloating = false
    if doFloat then
        local waterLevel = ref.cell.waterLevel
        if waterLevel ~= nil and result.intersection.z < waterLevel then
            result.intersection.z = waterLevel + (floatOffset or 0)
            isFloating = true
        end
    end

    -- Position the object
    local bottomOffset = getBottomOffset(ref, upAxis)
    local newZ = result.intersection.z - bottomOffset
    ref.position = tes3vector3.new(ref.position.x, ref.position.y, newZ)
    logger:trace("applyGroundOrientation: positioned at z=%s (bottomOffset=%s)", newZ, bottomOffset)

    if keepUpright then return true end

    -- Orient the object to terrain (only for Z-up, which is normal horizontal placement)
    -- Vertical objects (Y-up, etc.) don't tilt to terrain - they just get positioned
    if not isFloating and Geometry.isZUp(upAxis) then
        local UP = tes3vector3.new(0, 0, 1)
        maxSteepness = maxSteepness or math.rad(50) -- Default steepness limit: 50 degrees

        -- Calculate rotation to align with surface normal
        local axis = UP:cross(result.normal)
        local norm = axis:length()

        if norm >= 1e-5 then
            local angle = math.asin(norm)
            if UP:dot(result.normal) < 0 then
                angle = math.pi - angle
            end
            axis:normalize()

            local m = tes3matrix33.new(1, 0, 0, 0, 1, 0, 0, 0, 1)
            m:toRotation(-angle, axis.x, axis.y, axis.z)
            local newOrientation = m:toEulerXYZ()

            -- Clamp steepness
            newOrientation.x = math.clamp(newOrientation.x, -maxSteepness, maxSteepness)
            newOrientation.y = math.clamp(newOrientation.y, -maxSteepness, maxSteepness)

            -- Preserve Z rotation (user's yaw)
            newOrientation.z = ref.orientation.z

            ref.orientation = newOrientation
            logger:trace("applyGroundOrientation: oriented to %s", newOrientation)
        end
    elseif isFloating and Geometry.isZUp(upAxis) then
        -- Floating Z-up: keep flat orientation but preserve rotation
        ref.orientation = tes3vector3.new(0, 0, ref.orientation.z)
    end
    -- For non-Z-up objects, keep current orientation unchanged (already set by placement logic)

    return true
end

---Legacy function for backwards compatibility
---@param eyePos tes3vector3
---@param eyeVec tes3vector3
---@param currentReach number
---@param offset tes3vector3
---@param positioner CraftingFramework.Positioner
---@param settings table
---@return tes3vector3
function Placement.calculateTargetPosition(eyePos, eyeVec, currentReach, offset, positioner, settings)
    local result = Placement.calculatePlacement(eyePos, eyeVec, currentReach, offset, positioner, settings)
    return result.position
end

return Placement
