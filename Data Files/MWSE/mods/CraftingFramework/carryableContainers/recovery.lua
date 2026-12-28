-- Full world scans are reserved for the console and failed interactions.
-- Normal inventory enumeration, tooltips and crafting never scan cells.
local config = require("CraftingFramework.carryableContainers.config")
local Storage = require("CraftingFramework.carryableContainers.storage")
local data = config.persistent
local Recovery = {}
local attempted = {}
event.register("loaded", function() attempted = {} end, {priority=600})

local function scan()
    local refs, duplicates, claims, owners, seen = {}, {}, {}, {}, {}
    for item, id in pairs(data.miscCopyToContainerMapping) do
        claims[id] = claims[id] or {}
        table.insert(claims[id], item)
    end
    local meshes = {}
    for id in pairs(config.registeredContainers) do
        local obj = tes3.getObject(id)
        if obj and obj.mesh then meshes[obj.mesh:lower()] = true end
    end
    for _, cell in ipairs(tes3.dataHandler.nonDynamicData.cells) do
        for ref in cell:iterateReferences(tes3.objectType.container, true) do
            local base = ref.baseObject
            local id = base.id:lower()
            -- Include disabled legacy containers with the same generated object
            -- shape and mesh. This is a candidate for inspection, never proof of ownership.
            if not ref.deleted and (claims[id] or data.containerToMiscCopyMapping[id] or not base.sourceMod) then
                if seen[id] then duplicates[id] = true end
                seen[id] = true
                local record = ref.data.carryableContainer
                local legacy = ref.disabled and ref.persistent and id:match("^%d+$")
                    and base.mesh and meshes[base.mesh:lower()]
                if record or legacy or claims[id] or data.containerToMiscCopyMapping[id] then
                    refs[id] = ref
                    if record and record.itemId then
                        owners[record.itemId] = owners[record.itemId] or {}
                        table.insert(owners[record.itemId], id)
                    end
                end
            end
        end
    end
    return refs, duplicates, claims, owners
end

local function canRetrieve(id, ref, claims)
    local owner = data.containerToMiscCopyMapping[id]
    local items = claims[id]
    if not owner and not items then return true end
    -- A shared base ID is not a unique owner. Never expose a storage
    -- reference that any real copy still claims.
    if items and (#items ~= 1 or (owner and items[1] ~= owner)) then return false end
    return Storage.legacyBase(ref, owner or items[1])
end

local function describe(ref)
    local contents = {}
    for _, stack in pairs(ref.object.inventory) do
        contents[#contents+1] = string.format("%s x%d", stack.object.id, stack.count)
    end
    return string.format("%s in %s [%s]", ref.baseObject.name or "", tostring(ref.cell.id), table.concat(contents, ", "))
end

-- UI Expansion prints tostring(result). Keep the full array available to Lua callers.
local function formatAudit(report, summary)
    if #report == 0 then return summary end
    local lines = {summary}
    for i = 1, math.min(#report, 5) do
        local line = report[i]
        lines[#lines+1] = #line > 150 and line:sub(1, 147) .. "..." or line
    end
    lines[#lines+1] = "See MWSE.log for the full report."
    return table.concat(lines, "\n")
end

function Recovery.audit()
    local refs, duplicates, claims, owners = scan()
    local report = {}
    local checked, verified = 0, 0
    local function issue(fmt, ...)
        local line = string.format(fmt, ...)
        table.insert(report, line)
        mwse.log("[Crafting Framework] %s", line)
    end
    local items = {}
    for item in pairs(data.miscCopyToBaseMapping) do items[item] = true end
    for item in pairs(data.miscCopyToContainerMapping) do items[item] = true end
    for item in pairs(items) do
        local id = data.miscCopyToContainerMapping[item]
        if not data.retiredCopies[item] or id then
            checked = checked + 1
            local ref, reason = Storage.resolve(item)
            if reason then issue("Item %s -> %s (%s)", item, tostring(id), reason) end
            if not tes3.getObject(item) then
                issue("Missing item %s", item)
            elseif ref and refs[id] == ref and not duplicates[id] and not (owners[item] and #owners[item] > 1) then
                verified = verified + 1
            end
        end
        if id and not tes3.getObject(id) then issue("Missing container object %s", id) end
        if id and not refs[id] then issue("Missing world reference %s", id) end
    end
    for id, item in pairs(data.containerToMiscCopyMapping) do
        if data.miscCopyToContainerMapping[item] ~= id then
            issue("Unmatched reverse link %s -> %s", id, item)
            if not refs[id] then issue("Missing world reference %s", id) end
        end
    end
    for item, ids in pairs(owners) do
        if #ids > 1 then issue("Multiple owner records for %s (%s)", item, table.concat(ids, ", ")) end
    end
    for id, ref in pairs(refs) do
        local record = ref.data.carryableContainer
        if duplicates[id] then issue("Multiple references for %s", id) end
        if not duplicates[id] and canRetrieve(id, ref, claims) then
            issue("Orphan candidate %s, recorded owner %s, %s", id,
                record and record.itemId or "unknown", describe(ref))
        elseif claims[id] and #claims[id] > 1 then
            issue("Storage %s claimed by %s", id, table.concat(claims[id], ", "))
        end
    end
    local summary = string.format("Storage audit - %d item%s checked, %d verified link%s, %d issue%s",
        checked, checked == 1 and "" or "s", verified, verified == 1 and "" or "s",
        #report, #report == 1 and "" or "s")
    mwse.log("[Crafting Framework] %s", summary)
    return setmetatable(report, {__tostring = function(lines) return formatAudit(lines, summary) end})
end

function Recovery.repair(item)
    if type(item) ~= "string" then return false end
    item = item:lower()
    local base = config.getCopyBase(item)
    if not base or not config.registeredContainers[base] or data.retiredCopies[item] then return false end
    local refs, duplicates, _, owners = scan()
    local candidates = {}
    local id = data.miscCopyToContainerMapping[item]
    if id then candidates[id] = true end
    for target, owner in pairs(data.containerToMiscCopyMapping) do
        if owner == item then candidates[target] = true end
    end
    for _, target in ipairs(owners[item] or {}) do candidates[target] = true end
    id = next(candidates)
    if not id or next(candidates,id) or duplicates[id] or not refs[id] then return false end
    if not Storage.bind(item, id, nil, refs[id]) then return false end
    Storage.remember(id, refs[id])
    mwse.log("[Crafting Framework] Verified storage %s for item %s", id, item)
    return true
end

function Recovery.ensure(item)
    local ref, reason = Storage.resolve(item)
    if not reason then return true, ref end
    if not attempted[item] and reason ~= "ownership transferred" then
        attempted[item] = true
        if Recovery.repair(item) then return true, Storage.resolve(item) end
    end
    Storage.warn(item, reason)
    return false
end

-- Explicitly open a unique candidate without an individual owner for manual retrieval.
-- Never relink it by name, mesh, or inventory value.
function Recovery.openOrphan(id)
    if type(id) ~= "string" then return false end
    id = id:lower()
    local refs, duplicates, claims = scan()
    local ref = refs[id]
    if duplicates[id] or not Storage.matches(ref, id) or not canRetrieve(id, ref, claims) then return false end
    mwse.log("[Crafting Framework] Opening unclaimed storage %s, %s", id, describe(ref))
    tes3.player:activate(ref)
    return true
end

return Recovery
