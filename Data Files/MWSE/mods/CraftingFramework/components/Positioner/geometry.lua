---@class CraftingFramework.Positioner.Geometry
local Geometry = {}

---@alias CraftingFramework.UpAxis
---| 0  # Z-up (normal horizontal placement)
---| 1  # Y-up (vertical/standing placement, direction 0)
---| 2  # X-up (side placement, direction -1)
---| 3  # Y-down (upside down vertical, direction 2)
---| 4  # X-down (side placement, direction 1)

---Up axis constants
Geometry.UpAxis = {
    Z = 0,  -- Normal horizontal (Z-up)
    Y = 1,  -- Vertical/standing (Y-up)
    X = 2,  -- Side (X-up)
    Y_DOWN = 3,  -- Upside down (Y-down)
    X_DOWN = 4   -- Side (X-down)
}

---@class CraftingFramework.UpAxisData
---@field upAxis CraftingFramework.UpAxis
---@field height number

---Wrap angle to 0-2π range
---@param x number
---@return number
function Geometry.wrapRadians(x)
    return x % (2 * math.pi)
end

---Calculate the width of an object based on Positioner bounds
---Use the larger of the X and Y dimensions
---@param positioner CraftingFramework.Positioner
---@return number
function Geometry.getWidth(positioner)
    if not (positioner and positioner.boundMax) then
        return 0
    end
    return math.max(
        positioner.boundMax.x - positioner.boundMin.x,
        positioner.boundMax.y - positioner.boundMin.y
    )
end

---Calculate up axis from an orientation (pure function)
---@param orient tes3vector3
---@param threshold number
---@param boundMin tes3vector3
---@param boundMax tes3vector3
---@return CraftingFramework.UpAxisData
function Geometry.calculateUpAxis(orient, threshold, boundMin, boundMax)
    if math.abs(orient.x) > threshold then
        local directionIndex = math.floor(0.5 + orient.z / (0.5 * math.pi))
        if directionIndex == 0 then
            return { upAxis = Geometry.UpAxis.Y, height = -boundMin.y }
        elseif directionIndex == -1 then
            return { upAxis = Geometry.UpAxis.X, height = -boundMin.x }
        elseif directionIndex == 2 then
            return { upAxis = Geometry.UpAxis.Y_DOWN, height = boundMax.y }
        elseif directionIndex == 1 then
            return { upAxis = Geometry.UpAxis.X_DOWN, height = boundMax.x }
        end
    end
    return { upAxis = Geometry.UpAxis.Z, height = -boundMin.z }
end

---Match up axis from an orientation (wrapper that mutates positioner)
---@param orient tes3vector3
---@param positioner CraftingFramework.Positioner
function Geometry.matchUpAxis(orient, positioner)
    local result = Geometry.calculateUpAxis(
        orient,
        positioner.VERTICAL_MODE_THRESHOLD,
        positioner.boundMin,
        positioner.boundMax
    )
    positioner.upAxis = result.upAxis
    positioner.height = result.height
end

---Check if up axis is Z (horizontal/normal)
---@param upAxis CraftingFramework.UpAxis
---@return boolean
function Geometry.isZUp(upAxis)
    return upAxis == Geometry.UpAxis.Z
end

---Calculate orientation to align with a wall normal
---@param wallNormal tes3vector3
---@param upVector tes3vector3?
---@return tes3vector3
function Geometry.calculateWallOrientation(wallNormal, upVector)
    upVector = upVector or tes3vector3.new(0, 0, 1)

    -- Calculate the angle to rotate around the Z axis to face the wall
    -- The wall normal points away from the wall, so we want to face it
    local yaw = math.atan2(-wallNormal.x, -wallNormal.y)

    -- Calculate pitch to align flat against the wall
    -- Project the normal onto the XY plane to get horizontal component
    local horizontalLength = math.sqrt(wallNormal.x * wallNormal.x + wallNormal.y * wallNormal.y)
    local pitch = math.atan2(wallNormal.z, horizontalLength)

    -- Return orientation (pitch, 0, yaw)
    return tes3vector3.new(pitch, 0, yaw)
end

return Geometry
