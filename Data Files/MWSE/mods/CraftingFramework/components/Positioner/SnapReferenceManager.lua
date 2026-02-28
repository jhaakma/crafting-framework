local ReferenceManager = require("CraftingFramework.components.ReferenceManager")
local SnapRegistry = require("CraftingFramework.components.Positioner.SnapRegistry")
local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("Positioner.SnapReferenceManager")

---@class CraftingFramework.Positioner.SnapReferenceData
---@field snapPoints niNode[] Array of snap point nodes found on this reference

---@class CraftingFramework.Positioner.SnapReferenceManager
local SnapReferenceManager = {}

-- The global snap manager instance
local manager = ReferenceManager:new{
    id = "PositionerSnapManager",
    requirements = function(_, ref)
        if not ref.sceneNode then return false end
        if not ref.object.mesh then return false end
        return SnapRegistry.isSnapMesh(ref.object.mesh)
    end,
    onActivated = function(self, ref)
        -- Find and cache snap points
        local snapData = self.references[ref]
        snapData.snapPoints = SnapReferenceManager.findSnapPoints(ref)
        logger:debug("Registered snap reference: %s with %d snap points",
            ref.object.id, #snapData.snapPoints)
    end
}


---Find all snap point nodes on a reference
---@param reference tes3reference
---@return niNode[]
function SnapReferenceManager.findSnapPoints(reference)
    local snapPoints = {}
    local snapNodeNames = SnapRegistry.getSnapNodeNames(reference.object.mesh)
    if not snapNodeNames then return snapPoints end

    ---@param node niNode
    local function searchNode(node)
        if not node then return end

        for _, snapName in ipairs(snapNodeNames) do
            if node.name and node.name:upper() == snapName:upper() then
                table.insert(snapPoints, node)
                logger:trace("Found snap point: %s on %s", node.name, reference.object.id)
            end
        end

        -- Recurse through children
        if node.children then
            for _, child in pairs(node.children) do
                searchNode(child)
            end
        end
    end

    searchNode(reference.sceneNode)
    return snapPoints
end

---@class CraftingFramework.Positioner.NearbySnapData
---@field reference tes3reference
---@field distance number
---@field snapPoints niNode[]

---Get all snap references within a given radius
---@param position tes3vector3
---@param radius number
---@return CraftingFramework.Positioner.NearbySnapData[]
function SnapReferenceManager.getNearbySnapReferences(position, radius)
    local nearby = {}

    manager:iterateReferences(function(ref, refData)
        local distance = ref.position:distance(position)
        if distance <= radius then
            table.insert(nearby, {
                reference = ref,
                distance = distance,
                snapPoints = refData.snapPoints or {}
            })
        end
    end)

    -- Sort by distance (closest first)
    table.sort(nearby, function(a, b) return a.distance < b.distance end)

    logger:trace("Found %d nearby snap references within radius %.2f", #nearby, radius)
    return nearby
end


return SnapReferenceManager
