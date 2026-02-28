local Util = require("CraftingFramework.util.Util")
local Geometry = require("CraftingFramework.components.Positioner.geometry")
local SnapReferenceManager = require("CraftingFramework.components.Positioner.SnapReferenceManager")
local SnapRegistry = require("CraftingFramework.components.Positioner.SnapRegistry")
local logger = Util.createLogger("Positioner.Snapping")

---@class CraftingFramework.Positioner.Snapping
local Snapping = {}

---@param ref tes3reference
---@return number width, number height
local function getRefDimensions(ref)
    if not (ref and ref.object and ref.object.boundingBox) then
        return 0, 0
    end

    local max = ref.object.boundingBox.max * ref.scale
    local min = ref.object.boundingBox.min * ref.scale
    local width = math.max(max.x - min.x, max.y - min.y)
    local height = max.z - min.z

    return width, height
end

---@param ref tes3reference
---@return number
local function getRefBoundingRadius(ref)
    if not (ref and ref.object and ref.object.boundingBox) then
        return 0
    end

    local max = ref.object.boundingBox.max * ref.scale
    local min = ref.object.boundingBox.min * ref.scale
    local dx = max.x - min.x
    local dy = max.y - min.y
    local dz = max.z - min.z
    local diagonal = math.sqrt(dx * dx + dy * dy + dz * dz)
    return diagonal * 0.5
end

---@class CraftingFramework.Positioner.UnifiedSnapPoint
---@field name string The name of the snap point
---@field snapRule string The snap rule for this point
---@field node niNode? The actual node (if node-based)
---@field configuredData CraftingFramework.Positioner.ConfiguredSnapPoint? The configured data (if configured)
---@field isConfigured boolean True if this is a configured snap point
---@field reference tes3reference The reference this snap point belongs to

---@class CraftingFramework.Positioner.SnapResult
---@field position tes3vector3 The snapped position
---@field orientation tes3vector3 The snapped orientation
---@field targetRef tes3reference The reference we're snapping to
---@field sourceSnapPoint CraftingFramework.Positioner.UnifiedSnapPoint The snap point on the object being placed
---@field targetSnapPoint CraftingFramework.Positioner.UnifiedSnapPoint The snap point on the target reference
---@field distance number Distance between snap points

---Check if snapping is enabled and the active reference is a snap mesh
---@param positioner CraftingFramework.Positioner
---@return boolean
function Snapping.isSnappingEnabled(positioner)
    if not positioner.active then
        logger:trace("Snapping not enabled: no active reference")
        return false
    end
    if not positioner.active.object.mesh then
        logger:trace("Snapping not enabled: active reference has no mesh")
        return false
    end
    if not positioner.config.mcm.snappingEnabled then
        logger:trace("Snapping not enabled: snapping is disabled in config")
        return false
    end
    if not SnapRegistry.isSnapMesh(positioner.active.object.mesh) then
        logger:trace("Snapping not enabled: active reference mesh '%s' is not registered for snapping",
            positioner.active.object.mesh)
        return false
    end

    return true
end

---Round angle to nearest angle
---@param angle number Angle in radians
---@return number
function Snapping.roundToNearestAngle(angle)
    local segments = 8
    local segment = (math.pi * 2) / segments
    return math.floor((angle / segment) + 0.5) * segment
end

---Get snap points from the active reference being placed
---@param positioner CraftingFramework.Positioner
---@return niNode[]
function Snapping.getActiveSnapPoints(positioner)
    if not positioner.active then return {} end
    return SnapReferenceManager.findSnapPoints(positioner.active)
end

---Transform a local position to world space based on reference transform
---@param localPos tes3vector3 Position relative to mesh origin
---@param ref tes3reference The reference to transform relative to
---@return tes3vector3
local function transformLocalToWorld(localPos, ref)
    -- Create a transformation matrix from reference orientation
    local matrix = tes3matrix33.new()
    matrix:fromEulerXYZ(ref.orientation.x, ref.orientation.y, ref.orientation.z)

    -- Scale and rotate the local position, then add reference position
    local scaledPos = localPos * ref.scale
    local rotatedPos = matrix * scaledPos
    return ref.position + rotatedPos
end

---Get all snap points (both node-based and configured) for a reference
---@param ref tes3reference
---@return CraftingFramework.Positioner.UnifiedSnapPoint[]
function Snapping.getAllSnapPoints(ref)
    if not (ref and ref.object and ref.object.mesh) then
        return {}
    end

    local snapPoints = {}
    local meshPath = ref.object.mesh

    -- Get node-based snap points
    local nodes = SnapReferenceManager.findSnapPoints(ref)
    for _, node in ipairs(nodes) do
        local nodeName = node.name and node.name:upper() or ""
        local snapRule = SnapRegistry.getNodeSnapRule(meshPath, nodeName)
        if snapRule then
            table.insert(snapPoints, {
                name = node.name or "unnamed",
                snapRule = snapRule,
                node = node,
                configuredData = nil,
                isConfigured = false,
                reference = ref,
            })
        end
    end

    -- Get configured snap points
    local configuredPoints = SnapRegistry.getConfiguredSnapPoints(meshPath)
    if configuredPoints then
        for pointName, pointData in pairs(configuredPoints) do
            table.insert(snapPoints, {
                name = pointData.name,
                snapRule = pointData.snapRule,
                node = nil,
                configuredData = pointData,
                isConfigured = true,
                reference = ref,
            })
        end
    end

    return snapPoints
end

---Calculate world position of a snap point (node-based or configured)
---@param snapPoint CraftingFramework.Positioner.UnifiedSnapPoint|niNode
---@return tes3vector3
function Snapping.getWorldPosition(snapPoint)
    -- Handle legacy direct niNode usage
    if snapPoint.worldTransform then
        ---@cast snapPoint niNode
        return snapPoint.worldTransform.translation:copy()
    end

    ---@cast snapPoint CraftingFramework.Positioner.UnifiedSnapPoint
    -- Unified snap point structure
    if snapPoint.isConfigured then
        -- Transform configured position to world space
        return transformLocalToWorld(snapPoint.configuredData.position, snapPoint.reference)
    else
        -- Use node's world position
        return snapPoint.node.worldTransform.translation:copy()
    end
end

---Find the best snap match within collision distance
---@param positioner CraftingFramework.Positioner
---@param currentPosition tes3vector3 The position where the object would be without snapping
---@return CraftingFramework.Positioner.SnapResult?
function Snapping.findSnapTarget(positioner, currentPosition)
    if not Snapping.isSnappingEnabled(positioner) then
        logger:trace("Snapping not enabled or active reference is not a snap mesh")
        return nil
    end

    -- Get all snap points (both node-based and configured)
    local activeSnapPoints = Snapping.getAllSnapPoints(positioner.active)
    if #activeSnapPoints == 0 then
        logger:trace("No snap points on active reference")
        return nil
    end

    -- Log active snap point names for debugging
    for i, snapPoint in ipairs(activeSnapPoints) do
        logger:trace("Active snap point %d: %s (%s)", i, snapPoint.name,
            snapPoint.isConfigured and "configured" or "node")
    end

    -- Search radius for nearby references (larger to find candidates)
    local width = Geometry.getWidth(positioner)
    local searchRadius = math.max(width * 3, positioner.config.mcm.snapSearchRadius or 200)
    local snapThreshold = positioner.config.mcm.snapSearchRadius or 200

    logger:trace("Searching for snap targets within radius %.2f", searchRadius)

    local nearbyRefs = SnapReferenceManager.getNearbySnapReferences(
        currentPosition,
        searchRadius
    )

    -- Find closest snap point pair based on hypothetical unsnapped position
    local bestMatch = nil
    local bestDistance = math.huge

    logger:trace("Found %d nearby references to check", #nearbyRefs)

    for _, nearbyData in ipairs(nearbyRefs) do
        -- Skip self
        if nearbyData.reference ~= positioner.active then
            -- Get all snap points for nearby reference
            local targetSnapPoints = Snapping.getAllSnapPoints(nearbyData.reference)

            logger:trace("Checking reference %s with %d snap points",
                nearbyData.reference.object.id, #targetSnapPoints)

            for _, targetSnapPoint in ipairs(targetSnapPoints) do
                logger:trace("  Target snap point: %s (%s)",
                    targetSnapPoint.name,
                    targetSnapPoint.isConfigured and "configured" or "node")
                local targetWorldPos = Snapping.getWorldPosition(targetSnapPoint)

                for _, activeSnapPoint in ipairs(activeSnapPoints) do
                    -- Check snap compatibility using unified point system
                    if not SnapRegistry.canSnapPoints(
                        positioner.active.object.mesh,
                        nearbyData.reference.object.mesh,
                        activeSnapPoint.name,
                        targetSnapPoint.name
                    ) then
                        logger:trace("Skipping snap - rules don't allow: '%s' -> '%s'",
                            activeSnapPoint.name, targetSnapPoint.name)
                        goto continue
                    end

                    logger:trace("Checking snap match: %s <-> %s",
                        activeSnapPoint.name, targetSnapPoint.name)

                    -- Calculate where this snap point WOULD be if object was at unsnapped position
                    -- Get the local offset of this snap point from object center
                    local currentActiveWorldPos = Snapping.getWorldPosition(activeSnapPoint)
                    local snapPointOffset = currentActiveWorldPos - positioner.active.position

                    -- Calculate where snap point would be at the unsnapped position
                    local hypotheticalSnapPos = currentPosition + snapPointOffset
                    local distance = hypotheticalSnapPos:distance(targetWorldPos)

                    logger:trace("    Distance check: %.2f (threshold: %.2f) - hypothetical: %s, target: %s",
                        distance, snapThreshold, hypotheticalSnapPos, targetWorldPos)
                    logger:trace("    Current active pos: %s, offset: %s, currentPosition: %s",
                        currentActiveWorldPos, snapPointOffset, currentPosition)

                    -- Check if within snap distance
                    if distance < bestDistance and distance < snapThreshold then
                        bestDistance = distance
                        bestMatch = {
                            targetRef = nearbyData.reference,
                            targetSnapPoint = targetSnapPoint,
                            sourceSnapPoint = activeSnapPoint,
                            distance = distance
                        }
                    else
                        logger:trace("Skipping - distance %.2f >= threshold %.2f", distance, snapThreshold)
                    end

                    ::continue::
                end
            end
        end
    end

    if bestMatch then
        logger:debug("Found snap target: %s at distance %.2f",
            bestMatch.targetRef.object.id, bestMatch.distance)
    end

    return bestMatch
end

---Apply snapping transformation to position and orientation
---@param positioner CraftingFramework.Positioner
---@param snapMatch CraftingFramework.Positioner.SnapResult
---@param currentOrientation tes3vector3
---@return tes3vector3 position
---@return tes3vector3 orientation
function Snapping.applySnap(positioner, snapMatch, currentOrientation)
    -- Get world positions (works for both node-based and configured snap points)
    local targetWorldPos = Snapping.getWorldPosition(snapMatch.targetSnapPoint)
    local sourceWorldPos = Snapping.getWorldPosition(snapMatch.sourceSnapPoint)

    -- Get target object's orientation as base
    local targetOrientation = snapMatch.targetRef.orientation

    -- Calculate relative angle from current to target
    local relativeAngle = currentOrientation.z - targetOrientation.z

    -- Round relative angle to nearest 90 degrees
    local snappedRelativeAngle = Snapping.roundToNearestAngle(relativeAngle)

    -- Apply snapped relative angle back to target's orientation
    local snappedOrientation = tes3vector3.new(
        targetOrientation.x,
        targetOrientation.y,
        Geometry.wrapRadians(targetOrientation.z + snappedRelativeAngle)
    )

    -- Calculate offset from active reference center to its snap point (in world space)
    local localOffset = sourceWorldPos - positioner.active.position

    -- Position so snap points overlap
    local snappedPosition = targetWorldPos - localOffset

    logger:debug("Snapping: target=%s, distance=%.2f, targetOri=%.2f, relAngle=%.2f, snappedOri=%.2f",
        snapMatch.targetRef.object.id, snapMatch.distance,
        math.deg(targetOrientation.z), math.deg(relativeAngle), math.deg(snappedOrientation.z))

    return snappedPosition, snappedOrientation
end

return Snapping
