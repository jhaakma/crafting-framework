local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("Positioner.SnapRegistry")

---@class CraftingFramework.Positioner.SnapRule.data
---@field name string The name of the snap rule/type
---@field compatibleWith table<string, boolean> Map of snap rule names this can snap to. Rules are cumulative: if this rule declares compatibility with another, the snap is allowed even if the other rule doesn't declare back.

---@class CraftingFramework.Positioner.ConfiguredSnapPoint
---@field name string The unique identifier for this snap point
---@field position tes3vector3 The position relative to mesh origin
---@field rotation tes3vector3? Optional rotation (euler angles)
---@field snapRule string The snap rule name for this point

---@class CraftingFramework.Positioner.SnapMesh.data
---@field meshPath string The mesh path to register for snapping
---@field snapNodes table<string, string>? Map of node name -> snap rule name
---@field configuredSnapPoints CraftingFramework.Positioner.ConfiguredSnapPoint[]? Array of configured snap points

---@class CraftingFramework.Positioner.RegisteredMesh
---@field meshPath string
---@field snapNodes table<string, string> key: node name, value: snap rule name
---@field configuredSnapPoints table<string, CraftingFramework.Positioner.ConfiguredSnapPoint> key: snap point name, value: snap point data

---@class CraftingFramework.Positioner.SnapRegistry
local SnapRegistry = {
    ---@type table<string, table<string, boolean>> Map of snap rule name -> compatible snap rule names
    snapRules = {},
    ---@type table<string, CraftingFramework.Positioner.RegisteredMesh> Map of mesh path -> registered mesh data
    registeredMeshes = {},
}

---Register a global snap rule
---@param data CraftingFramework.Positioner.SnapRule.data
function SnapRegistry.registerSnapRule(data)
    logger:assert(type(data.name) == "string", "name is required")
    logger:assert(type(data.compatibleWith) == "table", "compatibleWith is required")

    local ruleName = data.name:upper()
    local compatible = {}

    for targetName, enabled in pairs(data.compatibleWith) do
        if enabled and type(targetName) == "string" then
            compatible[targetName:upper()] = true
        end
    end

    SnapRegistry.snapRules[ruleName] = compatible

    local compatibleNames = {}
    for name in pairs(compatible) do
        table.insert(compatibleNames, name)
    end
    logger:debug("Registered snap rule: %s, compatible with: %s",
        ruleName,
        table.concat(compatibleNames, ", "))
end

---Register a mesh as snap-enabled
---@param data CraftingFramework.Positioner.SnapMesh.data
function SnapRegistry.registerMesh(data)
    logger:assert(type(data.meshPath) == "string", "meshPath is required")
    logger:assert(data.snapNodes ~= nil or data.configuredSnapPoints ~= nil, "Either snapNodes or configuredSnapPoints is required")

    local meshLower = data.meshPath:lower()
    local nodes = {}
    local configuredPoints = {}

    -- Process node-based snap points
    if data.snapNodes then
        for nodeName, snapRuleName in pairs(data.snapNodes) do
            if type(nodeName) == "string" and type(snapRuleName) == "string" then
                local nodeUpper = nodeName:upper()
                local ruleUpper = snapRuleName:upper()
                nodes[nodeUpper] = ruleUpper
            end
        end
    end

    -- Process configured snap points
    if data.configuredSnapPoints then
        for _, point in ipairs(data.configuredSnapPoints) do
            if type(point.name) == "string" and point.position and type(point.snapRule) == "string" then
                local pointNameUpper = point.name:upper()
                local ruleUpper = point.snapRule:upper()
                configuredPoints[pointNameUpper] = {
                    name = point.name,
                    position = point.position,
                    rotation = point.rotation,
                    snapRule = ruleUpper,
                }
            end
        end
    end

    SnapRegistry.registeredMeshes[meshLower] = {
        meshPath = data.meshPath,
        snapNodes = nodes,
        configuredSnapPoints = configuredPoints,
    }

    local nodeNames = {}
    for name in pairs(nodes) do
        table.insert(nodeNames, name)
    end
    local configuredNames = {}
    for name in pairs(configuredPoints) do
        table.insert(configuredNames, name)
    end

    local logParts = {}
    if #nodeNames > 0 then
        table.insert(logParts, string.format("nodes: %s", table.concat(nodeNames, ", ")))
    end
    if #configuredNames > 0 then
        table.insert(logParts, string.format("configured points: %s", table.concat(configuredNames, ", ")))
    end

    logger:debug("Registered snap mesh: %s with %s",
        data.meshPath,
        table.concat(logParts, ", "))
end

---Legacy register function (deprecated)
---@param data table
---@deprecated Use registerSnapRule and registerMesh instead
function SnapRegistry.register(data)
    logger:warn("SnapRegistry.register() is deprecated. Use registerSnapRule() and registerMesh() instead.")
    SnapRegistry.registerMesh(data)
end

---Check if a mesh is registered for snapping
---@param meshPath string
---@return boolean
function SnapRegistry.isSnapMesh(meshPath)
    if not meshPath then return false end
    return SnapRegistry.registeredMeshes[meshPath:lower()] ~= nil
end

---Get the snap node names for a mesh
---@param meshPath string
---@return string[]?
function SnapRegistry.getSnapNodeNames(meshPath)
    if not meshPath then return nil end
    local data = SnapRegistry.registeredMeshes[meshPath:lower()]
    if not data or not data.snapNodes then return nil end

    local nodeNames = {}
    for nodeName in pairs(data.snapNodes) do
        table.insert(nodeNames, nodeName)
    end
    return nodeNames
end

---Get the snap rule name for a specific node on a mesh
---@param meshPath string
---@param nodeName string
---@return string?
function SnapRegistry.getNodeSnapRule(meshPath, nodeName)
    if not (meshPath and nodeName) then return nil end
    local data = SnapRegistry.registeredMeshes[meshPath:lower()]
    if not data or not data.snapNodes then return nil end
    return data.snapNodes[nodeName:upper()]
end

---Check if two snap rules are compatible in either direction
---@param ruleA string
---@param ruleB string
---@return boolean
function SnapRegistry.areRulesCompatible(ruleA, ruleB)
    if not (ruleA and ruleB) then return false end

    local ruleAUpper = ruleA:upper()
    local ruleBUpper = ruleB:upper()

    local compatibleSetA = SnapRegistry.snapRules[ruleAUpper]
    if not compatibleSetA then return false end

    if compatibleSetA[ruleBUpper] == true then return true end

    --check other direction
    local compatibleSetB = SnapRegistry.snapRules[ruleBUpper]
    if not compatibleSetB then return false end
    return compatibleSetB[ruleAUpper] == true
end

---Check if a node can snap to another node on the same mesh
---@param meshPath string
---@param fromNode string
---@param toNode string
---@return boolean
---@deprecated This function is deprecated with the new snap rule system
function SnapRegistry.canSnap(meshPath, fromNode, toNode)
    if not (meshPath and fromNode and toNode) then
        return false
    end

    local ruleFrom = SnapRegistry.getNodeSnapRule(meshPath, fromNode)
    local ruleTo = SnapRegistry.getNodeSnapRule(meshPath, toNode)

    if not (ruleFrom and ruleTo) then
        return false
    end

    return SnapRegistry.areRulesCompatible(ruleFrom, ruleTo)
end

---Check if two nodes on different meshes can snap together.
---Rules are cumulative: if either rule declares compatibility with the other, the snap is allowed.
---@param meshPathA string
---@param meshPathB string
---@param nodeA string
---@param nodeB string
---@return boolean
function SnapRegistry.canSnapPair(meshPathA, meshPathB, nodeA, nodeB)
    if not (meshPathA and meshPathB and nodeA and nodeB) then
        return false
    end

    local ruleA = SnapRegistry.getNodeSnapRule(meshPathA, nodeA)
    local ruleB = SnapRegistry.getNodeSnapRule(meshPathB, nodeB)

    if not (ruleA and ruleB) then
        return false
    end

    return SnapRegistry.areRulesCompatible(ruleA, ruleB)
end

---Get a configured snap point by name
---@param meshPath string
---@param pointName string
---@return CraftingFramework.Positioner.ConfiguredSnapPoint?
function SnapRegistry.getConfiguredSnapPoint(meshPath, pointName)
    if not (meshPath and pointName) then return nil end
    local data = SnapRegistry.registeredMeshes[meshPath:lower()]
    if not data or not data.configuredSnapPoints then return nil end
    return data.configuredSnapPoints[pointName:upper()]
end

---Get all configured snap points for a mesh
---@param meshPath string
---@return table<string, CraftingFramework.Positioner.ConfiguredSnapPoint>?
function SnapRegistry.getConfiguredSnapPoints(meshPath)
    if not meshPath then return nil end
    local data = SnapRegistry.registeredMeshes[meshPath:lower()]
    if not data then return nil end
    return data.configuredSnapPoints
end

---Get the snap rule for a configured snap point
---@param meshPath string
---@param pointName string
---@return string?
function SnapRegistry.getConfiguredPointSnapRule(meshPath, pointName)
    local point = SnapRegistry.getConfiguredSnapPoint(meshPath, pointName)
    return point and point.snapRule
end

---Get all snap points (both node-based and configured) for a mesh
---Returns a table with 'nodes' and 'configured' keys
---@param meshPath string
---@return {nodes: table<string, string>, configured: table<string, CraftingFramework.Positioner.ConfiguredSnapPoint>}?
function SnapRegistry.getAllSnapPoints(meshPath)
    if not meshPath then return nil end
    local data = SnapRegistry.registeredMeshes[meshPath:lower()]
    if not data then return nil end

    return {
        nodes = data.snapNodes or {},
        configured = data.configuredSnapPoints or {},
    }
end

---Check if a snap point (node or configured) can snap to another
---@param meshPathA string
---@param meshPathB string
---@param pointNameA string The node or configured point name
---@param pointNameB string The node or configured point name
---@return boolean
function SnapRegistry.canSnapPoints(meshPathA, meshPathB, pointNameA, pointNameB)
    if not (meshPathA and meshPathB and pointNameA and pointNameB) then
        return false
    end

    -- Try to get rule from node first, then from configured point
    local ruleA = SnapRegistry.getNodeSnapRule(meshPathA, pointNameA)
        or SnapRegistry.getConfiguredPointSnapRule(meshPathA, pointNameA)

    local ruleB = SnapRegistry.getNodeSnapRule(meshPathB, pointNameB)
        or SnapRegistry.getConfiguredPointSnapRule(meshPathB, pointNameB)

    if not (ruleA and ruleB) then
        return false
    end

    return SnapRegistry.areRulesCompatible(ruleA, ruleB)
end

return SnapRegistry
