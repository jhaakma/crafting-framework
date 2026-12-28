-- The saved link points to the base ID of a unique generated container.
-- Its reference and its inventory can have a suffixed instance ID.
local config = require("CraftingFramework.carryableContainers.config")
local data = config.persistent
local Storage = {}
local recovered = {}
local reported = {}
event.register("loaded", function()
    recovered, reported = {}, {}
end, {priority = 600})

function Storage.reference(id)
    local handle = recovered[id]
    if handle and handle:valid() then return handle:getObject() end
    return tes3.getReference(id)
end

function Storage.matches(ref, id)
    return ref and not ref.deleted and ref.cell and ref.baseObject
        and not ref.baseObject.sourceMod
        and ref.baseObject.objectType == tes3.objectType.container
        and ref.baseObject.id:lower() == id and ref.object.inventory ~= nil
end

-- Verify both directions before writing either one. A conflicting claim is
-- evidence for recovery, including when one of the two objects is missing.
function Storage.conflict(item, id, previous)
    local forward, reverse = data.miscCopyToContainerMapping, data.containerToMiscCopyMapping
    if forward[item] and forward[item] ~= id then return "item already linked" end
    if reverse[id] and reverse[id] ~= (previous or item) then return "storage already linked" end
    for other, target in pairs(forward) do
        if target == id and other ~= item and other ~= previous then return "duplicate storage claim" end
    end
    for other, owner in pairs(reverse) do
        if other ~= id and (owner == item or owner == previous) then return "duplicate item claim" end
    end
end

-- A legacy base ID cannot identify an individual bag. Keep these links for
-- recovery, but an empty old container should not block every new bag.
function Storage.legacyBase(ref, item)
    if not config.registeredContainers[item] or not ref or ref.deleted or not ref.disabled
        or ref.baseObject.sourceMod or ref.data.carryableContainer then return false end
    local obj = tes3.getObject(item)
    local mesh = ref.baseObject.mesh
    return obj and obj.mesh and mesh and mesh:lower() == obj.mesh:lower()
end

local function emptyLegacy(item, id)
    local ref = Storage.reference(id)
    if not Storage.matches(ref, id) or not Storage.legacyBase(ref, item) then return false end
    for _ in pairs(ref.object.inventory) do return false end
    return true
end

-- nil without a reason means a pristine base item or a newly created copy.
function Storage.resolve(item)
    local id = data.miscCopyToContainerMapping[item]
    if data.retiredCopies[item] then return nil, "ownership transferred" end
    local base = config.getCopyBase(item)
    if not base then
        if id and not emptyLegacy(item, id) then return nil, "storage on base item" end
        for target, owner in pairs(data.containerToMiscCopyMapping) do
            if owner == item and target ~= id and not emptyLegacy(item, target) then
                return nil, "storage on base item"
            end
        end
        return nil
    end
    if not id then
        for _, owner in pairs(data.containerToMiscCopyMapping) do
            if owner == item then return nil, "missing forward link" end
        end
        if not data.pendingStorage[item] then
            return nil, "missing storage link"
        end
        return nil
    end
    if data.containerToMiscCopyMapping[id] ~= item then return nil, "reverse link mismatch" end
    local reason = Storage.conflict(item, id)
    if reason then return nil, reason end
    local ref = Storage.reference(id)
    if not Storage.matches(ref, id) then return nil, "missing or invalid reference" end
    local record = ref.data.carryableContainer
    if record and (record.itemId ~= item or record.baseId ~= base) then
        return nil, "reference owner mismatch"
    end
    return ref
end

function Storage.bind(item, id, previous, ref)
    item, id = item:lower(), id:lower()
    previous = previous and previous:lower()
    local base = config.getCopyBase(item)
    if not base or not config.registeredContainers[base] or data.retiredCopies[item]
        or config.registeredContainers[item]
        or not tes3.getObject(item) then return false end
    if Storage.conflict(item, id, previous) then return false end
    ref = ref or Storage.reference(id)
    if not Storage.matches(ref, id) then return false end
    local record = ref.data.carryableContainer
    if record and (record.itemId ~= (previous or item) or record.baseId ~= base) then return false end
    if previous then
        if previous == item or config.getCopyBase(previous) ~= base
            or data.miscCopyToContainerMapping[previous] ~= id
            or data.containerToMiscCopyMapping[id] ~= previous then return false end
    end

    ref.data.carryableContainer = { itemId = item, baseId = base }
    ref.persistent = true
    if previous then
        data.miscCopyToContainerMapping[previous] = nil
        data.retiredCopies[previous] = true
    end
    data.miscCopyToContainerMapping[item] = id
    data.containerToMiscCopyMapping[id] = item
    data.pendingStorage[item] = nil
    reported[item] = nil
    return true
end

function Storage.newCopy(source, item)
    if data.miscCopyToBaseMapping[item] or data.retiredCopies[item]
        or data.miscCopyToContainerMapping[item] then return false end
    local base = config.getCopyBase(source)
    data.miscCopyToBaseMapping[item] = base or source
    local ref, reason = Storage.resolve(source)
    if reason then return false end
    if ref then
        if not base then return false end
        return Storage.bind(item, ref.baseObject.id, source, ref)
    end
    data.pendingStorage[item] = true
    return true
end

function Storage.remember(id, ref)
    recovered[id] = tes3.makeSafeObjectHandle(ref)
end

function Storage.warn(item, reason)
    if reported[item] == reason then return end
    reported[item] = reason
    mwse.log("[Crafting Framework] Inaccessible carryable item %s, base %s, storage %s (%s). Run CraftingFramework.CarryableContainer.audit()",
        item, tostring(data.miscCopyToBaseMapping[item]), tostring(data.miscCopyToContainerMapping[item]), reason)
    tes3.messageBox("Container storage unavailable. Its link has been preserved. See MWSE.log for recovery details.")
end

return Storage
