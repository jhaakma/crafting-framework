-- Standalone LuaJIT tests. Optional arguments are UnitWind root and Data Files root.
local lib, root = arg[1] or "MWSE/lib", arg[2] or "."
package.path = lib .. "/?/init.lua;" .. lib .. "/?.lua;MWSE/core/lib/?.lua;" .. package.path
local function deepcopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = deepcopy(v) end
    return copy
end
table.deepcopy = table.deepcopy or deepcopy
local suite = require("unitwind").new{ highlight = false }
suite:start("Carryable container replacement")

local function noop() end
local function fixture()
    local prefix = "CraftingFramework.carryableContainers."
    local logger = setmetatable({ assert = function(_, cond, msg) assert(cond, msg) end },
        { __index = function() return noop end })
    local cfg = {
        registeredContainers = { pack = { itemId = "pack" } },
        persistent = { miscCopyToBaseMapping = {}, miscCopyToContainerMapping = {}, containerToMiscCopyMapping = {} },
    }
    cfg.getCopyBase = function(id) return cfg.persistent.miscCopyToBaseMapping[id] end
    local f = { bag = {id = "pack"}, copy = {id = "copy"}, queue = {}, refs = {}, added = 0, transfers = 0 }
    local function owner(id)
        local inv = { item = f.bag }
        function inv:contains(item, data)
            return self.item == item and (not data or self.data == data)
        end
        function inv:findItemStack(item, data)
            if self:contains(item, data) then
                return {object = item, count = 1, variables = self.data and {self.data}}
            end
        end
        return { id = id, object = { inventory = inv } }
    end
    f.player, f.chest = owner("player"), owner("chest")
    local modules = {
        ["CraftingFramework.util.Util"] = { createLogger = function() return logger end },
        ["CraftingFramework.util.RefStack"] = { new = noop },
        ["CraftingFramework.copiedObjects"] = {},
        ["CraftingFramework.components.TileDropper"] = { register = function(d) f.dropper = d end },
        [prefix .. "config"] = cfg,
        [prefix .. "storage"] = {},
        [prefix .. "recovery"] = {},
        [prefix .. "components.ItemFilter"] = {},
        [prefix .. "components.Container"] = {
            getMiscIdfromReference = function() return "copy" end,
            hide = function(ref) ref.hidden = true end,
        },
    }
    local env = setmetatable({
        require = function(name) return assert(modules[name], name) end,
        event = {
            register = function(name, listener) f[name] = listener end,
            unregister = function(name) f[name] = nil end,
        },
        timer = { frame = { delayOneFrame = function(cb) table.insert(f.queue, cb) end } },
        tes3ui = {
            registerID = noop,
            findMenu = function()
                return {visible = f.menu, getPropertyObject = function() return f.chest end}
            end,
        },
        tes3 = {
            player = f.player, objectType = { container = 1 },
            hasOwnershipAccess = function(e) return not e.target.denied end,
            getReference = function(id) return f.refs[id] end,
            getObject = function(id) if id == "copy" then return f.copy end end,
            makeSafeObjectHandle = function(r)
                return { valid = function() return not r.deleted end, getObject = function() return r end }
            end,
            createReference = function(e)
                if f.noRef then return end
                return {object = e.object, baseObject = e.object, data = {}}
            end,
            removeItem = function(e)
                local inv = e.reference.object.inventory
                if f.removeFails or not inv:contains(e.item, e.itemData) then return 0 end
                inv.item, inv.data = nil, nil
                return 1
            end,
            addItem = function(e)
                if f.addFails and e.item == f.copy then return 0 end
                f.added = f.added + 1
                local inv = e.reference.object.inventory
                -- tes3.addItem clears the old owner and can discard stackable data.
                if e.itemData then e.itemData.owner = nil end
                inv.item, inv.data = e.item, e.itemData
                return 1, inv.item, inv.data
            end,
        },
    }, { __index = _G })
    local function load(name)
        local path = root .. "/MWSE/mods/" .. (prefix .. name):gsub("%.", "/") .. ".lua"
        modules[prefix .. name] = setfenv(assert(loadfile(path)), env)()
        return modules[prefix .. name]
    end
    load("components.ItemInstance")
    local C = load("components.CarryableContainer")
    load("eventHandlers.tiledrop")
    function C:createCopy()
        if f.noCopy then return end
        cfg.persistent.miscCopyToBaseMapping.copy = "pack"
        return f.copy
    end
    function C:ensureAccessible() return not f.broken end
    function C:getContainerRef() return f.backing, f.broken end
    function C:getCreateContainerRef() return nil end
    function C:transferPlayerToContainerWithDetails() f.transfers = f.transfers + 1 end
    f.C, f.cfg = C, cfg
    f.world = {object = f.bag, baseObject = f.bag, delete = function(self) self.deleted = true end}
    return f
end

suite:test("Player bag stays distinct from same-ID world bag and open chest bag", function()
    local f = fixture()
    f.menu, f.refs.pack = true, f.world
    local c = f.C:new{item = f.bag}
    suite:expect(c.reference).toBe(nil)
    suite:expect(c:replace()).toBe(c)
    suite:expect(f.player.object.inventory.item).toBe(f.copy)
    suite:expect(f.chest.object.inventory.item).toBe(f.bag)
    suite:expect(f.world.deleted).toBe(nil)
end)
suite:test("Explicit owner and item data survive replacement with the menu closed", function()
    local f = fixture()
    local owner = {id = "owner"}
    local data = {data = {carryableMisc = {marker = 23}}, owner = owner}
    f.chest.object.inventory.data = data
    local c = f.C:new{item = f.bag, itemData = data, ownerRef = f.chest}
    c:replaceInInventory()
    suite:expect(f.player.object.inventory.item).toBe(f.bag)
    suite:expect(f.chest.object.inventory.item).toBe(f.copy)
    suite:expect(f.chest.object.inventory.data).toBe(data)
    suite:expect(data.owner).toBe(owner)
    suite:expect(c.data.marker).toBe(23)
end)
suite:test("A refused removal never grants a copy or transfers the dropped item", function()
    local f = fixture()
    f.removeFails = true
    f.dropper.onDrop{reference = f.player, target = {item = f.bag}, held = {item = {id = "ore"}, count = 1}}
    for _, cb in ipairs(f.queue) do cb() end
    suite:expect(f.added).toBe(0)
    suite:expect(f.transfers).toBe(0)
end)
suite:test("An unavailable copy leaves the original untouched", function()
    local f = fixture()
    f.noCopy = true
    suite:expect(f.C:new{item = f.bag}:replaceInInventory()).toBe(nil)
    suite:expect(f.player.object.inventory.item).toBe(f.bag)
    suite:expect(f.added).toBe(0)
end)
suite:test("A rejected addition restores the original item", function()
    local f = fixture()
    f.addFails = true
    suite:expect(f.C:new{item = f.bag}:replaceInInventory()).toBe(nil)
    suite:expect(f.player.object.inventory.item).toBe(f.bag)
end)
suite:test("A broken storage link prevents replacement", function()
    local f = fixture()
    f.broken = "missing storage"
    suite:expect(f.C:new{item = f.bag}:replaceInInventory()).toBe(nil)
    suite:expect(f.added).toBe(0)
end)
suite:test("A stale unmarked tile leaves a marked bag untouched", function()
    local f = fixture()
    f.player.object.inventory.data = {data = {marker = true}}
    suite:expect(f.C:new{item = f.bag}:replaceInInventory()).toBe(nil)
    suite:expect(f.added).toBe(0)
end)
suite:test("Access denied on a placed pack prevents changing its identity", function()
    local f = fixture()
    f.world.denied = true
    suite:expect(f.C:new{reference = f.world}:replaceInWorld()).toBe(nil)
    suite:expect(f.world.deleted).toBe(nil)
end)
suite:test("Only explicit backing references resolve a placed copy", function()
    local f = fixture()
    f.cfg.persistent.miscCopyToBaseMapping.copy = "pack"
    f.refs.copy = {baseObject = f.copy}
    suite:expect(f.C:new{item = f.copy}.reference).toBe(nil)
    suite:expect(f.C:new{containerRef = {}}.reference).toBe(f.refs.copy)
end)
suite:test("Placed replacement preserves the original item data and ignores a stale frame", function()
    local f = fixture()
    local data = { data = {carryableMisc = { marker = 9 }, other = "preserved"}, condition = 37 }
    f.world.itemData, f.world.data = data, data.data
    local c = f.C.getCarryableFromReference(f.world)
    suite:expect(c.reference).toBe(f.world)
    suite:expect(c:replaceInWorld()).toBe(c)
    suite:expect(c.reference.itemData).toBe(data)
    suite:expect(f.world.itemData).toBe(nil)
    suite:expect(f.world.deleted).toBe(true)
    c.reference.deleted = true
    f.queue[1]()
end)
suite:test("A failed world copy leaves the original reference in place", function()
    local f = fixture()
    f.noRef = true
    suite:expect(f.C:new{reference = f.world}:replaceInWorld()).toBe(nil)
    suite:expect(f.world.deleted).toBe(nil)
end)
suite:test("Unavailable backing storage leaves a solid pack visible", function()
    local f = fixture()
    f.cfg.registeredContainers.pack.hasCollision = true
    local c = f.C:new{reference = f.world}
    c:replaceInWorld()
    f.queue[1]()
    suite:expect(c.reference.deleted).toBe(nil)
end)

suite:test("Pickup cannot hide a pack if the activation never transfers it", function()
    local f = fixture()
    f.backing, f.player.activate = {}, noop
    f.player.object.inventory.item = nil
    f.C:new{reference = f.world}:pickup()
    f.queue[1]()
    suite:expect(f.backing.hidden).toBe(nil)
    suite:expect(f.activate).toBe(nil)
    suite:expect(f.addSound).toBe(nil)
end)
suite:test("After pickup only the associated storage is hidden", function()
    local f = fixture()
    f.backing = {}
    f.player.object.inventory.item = nil
    function f.player:activate(ref)
        self.object.inventory.item = ref.baseObject
    end
    f.C:new{reference = f.world}:pickup()
    f.queue[1]()
    suite:expect(f.backing.hidden).toBe(true)
end)
suite:test("A tile drop follows the explicit chest owner and rechecks access next frame", function()
    local f = fixture()
    f.dropper.onDrop{reference = f.chest, target = {item = f.bag}, held = {item = {id = "ore"}, count = 1}}
    f.chest.denied = true
    f.queue[1]()
    suite:expect(f.chest.object.inventory.item).toBe(f.copy)
    suite:expect(f.transfers).toBe(0)
end)
suite:test("A valid drop onto a fresh pack transfers once after replacement", function()
    local f = fixture()
    f.dropper.onDrop{reference = f.player, target = {item = f.bag}, held = {item = {id = "ore"}, count = 1}}
    suite:expect(f.transfers).toBe(0)
    f.queue[1]()
    suite:expect(f.player.object.inventory.item).toBe(f.copy)
    suite:expect(f.transfers).toBe(1)
end)

local passed = suite.totalTests > 0 and suite.testsFailed == 0
suite:finish()
assert(passed, "Container replacement regressions")
