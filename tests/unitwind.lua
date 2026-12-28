-- Standalone LuaJIT runner. From Morrowind's Data Files, pass the UnitWind
-- library directory and the Data Files tree under test (both default to live).
local lib, root = arg[1] or "MWSE/lib", arg[2] or "."
package.path = lib .. "/?/init.lua;" .. lib .. "/?.lua;MWSE/core/lib/?.lua;" .. package.path

local function deepcopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, child in pairs(value) do copy[key] = deepcopy(child) end
    return copy
end
table.deepcopy = table.deepcopy or deepcopy
local suite = require("unitwind").new{ highlight = false }
suite:start("Crafting Framework")

local function noop() end
local function checkUsage(count, sources, expected)
    local items, stacks, requests = {}, {}, {}
    local modules = {
        ["CraftingFramework.util.Util"] = {
            createLogger = function() return { debug = noop, trace = noop, assert = noop } end,
            validate = noop,
        },
        ["CraftingFramework.components.ReferenceManager"] = { new = noop },
        ["CraftingFramework.carryableContainers.components.CarryableContainer"] = {
            getCarryableContainersInInventory = function() return {} end,
            refreshInventoryStats = noop,
        },
    }
    local env = setmetatable({
        require = function(name) return assert(modules[name], name) end,
        table = setmetatable({ copy = deepcopy }, { __index = table }),
        tes3ui = { forcePlayerInventoryUpdate = noop },
        tes3 = {
            player = { tempData = { nearbyMaterials = stacks } },
            getObject = function(id) return items[id] end,
            removeItem = function(e)
                requests[#requests + 1] = e.count
                local inventory = e.reference.object.inventory
                local id = e.item.id
                -- MWSE's tes3.removeItem takes the absolute count, with a minimum of one.
                local removed = math.min(inventory[id], math.max(1, math.abs(e.count)))
                inventory[id] = inventory[id] - removed
                return removed
            end,
        },
    }, { __index = _G })

    local function loadComponent(name)
        local chunk = assert(loadfile(root .. "/MWSE/mods/CraftingFramework/components/" .. name .. ".lua"))
        local component = setfenv(chunk, env)()
        modules["CraftingFramework.components." .. name] = component
        return component
    end
    local storage = loadComponent("MaterialStorage")
    local Material = loadComponent("Material")
    local ids = {}
    for i, source in ipairs(sources) do
        local ref = { object = { name = "source" .. i, inventory = deepcopy(source) } }
        for id, available in pairs(source) do
            if not items[id] then
                items[id] = { id = id, name = id }
                ids[#ids + 1] = id
            end
            stacks[#stacks + 1] = {
                storedIn = ref, storageInstance = storage, item = items[id], count = available,
            }
        end
    end

    local material = Material:new{ id = "hide", name = "Hide", ids = ids }
    local used = material:use(count)
    -- Choice among alternatives is unordered. Check conservation for every item.
    local total, removed = 0, {}
    for _, stack in ipairs(stacks) do
        local id = stack.item.id
        local delta = stack.count - stack.storedIn.object.inventory[id]
        total = total + delta
        removed[id] = (removed[id] or 0) + delta
    end
    suite:expect(total).toBe(expected)
    for id, delta in pairs(removed) do suite:expect(used[id] or 0).toBe(delta) end
    for _, amount in ipairs(requests) do assert(amount > 0, "Nonpositive removal request") end
end

suite:test("One leather consumes only one of several eligible hides", function()
    checkUsage(1, {{ ingred_alit_hide_01 = 1, ingred_guar_hide_01 = 1 }}, 1)
end)
suite:test("Several stocked alternatives cannot drive the remaining count negative", function()
    checkUsage(1, {{ alit = 3, guar = 3, kagouti = 3, scamp = 3 }}, 1)
end)
suite:test("A request can span different ingredient types and stop at the quota", function()
    checkUsage(2, {{ alit = 1, guar = 1, kagouti = 1 }}, 2)
end)
suite:test("A request can span two sources of the same ingredient", function()
    checkUsage(3, {{ guar = 1 }, { guar = 4 }}, 3)
end)
suite:test("Insufficient stock reports only what was removed", function()
    checkUsage(5, {{ guar = 1 }, { alit = 2 }}, 3)
end)
suite:test("A zero request never reaches storage", function()
    checkUsage(0, {{ guar = 2 }}, 0)
end)

local passed = suite.totalTests > 0 and suite.testsFailed == 0
suite:finish()
assert(passed, "Crafting Framework regression tests failed")
