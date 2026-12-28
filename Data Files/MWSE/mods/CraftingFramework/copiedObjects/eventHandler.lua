
local CopiedObjects = require("CraftingFramework.copiedObjects")
local initialized

local function dispatch(callback, original, copy, loading)
    if not callback then return end
    -- Some older integrations (Magic Staves) implement onLoad(copy).
    local singleArgument = loading and debug.getinfo(callback, "u").nparams == 1
    local previous = CopiedObjects.registeringCopy
    CopiedObjects.registeringCopy = copy.id:lower()
    local ok, err
    if singleArgument then
        ok, err = pcall(callback, copy)
    else
        ok, err = pcall(callback, original, copy)
    end
    CopiedObjects.registeringCopy = previous
    if not ok then
        CopiedObjects.logger:error("Failed registering copy %s from %s: %s", copy.id, original.id, err)
    end
end

event.register("objectCreated", function(e)
    if not initialized or not e.copiedFrom then return end
    local original = e.copiedFrom
    local tracked = CopiedObjects.getTrackedObjectData(original.id)
    if tracked then
        CopiedObjects.persistCopy(original.id, e.object.id)
        dispatch(tracked.onCopied, original, e.object, false)
    end
end)
event.register("initialized", function() initialized = true end)
event.register("loaded", function()
    CopiedObjects.trackedCopies = {}
    local copies = CopiedObjects.getPersistedCopies()
    local visited = {}
    -- Restore parents before descendants, even if an enchanted copy was saved first.
    local function restore(id)
        if visited[id] then return end
        local tracked = CopiedObjects.getTrackedObjectData(id)
        if not tracked then return end
        visited[id] = true
        local original = tes3.getObject(id)
        if not original then return end
        for child in pairs(copies[id] or {}) do
            local copy = tes3.getObject(child)
            if copy and not visited[child] then
                dispatch(tracked.onLoad, original, copy, true)
                restore(child)
            end
        end
    end
    for id in pairs(copies) do restore(id) end
end, { priority = 500})
