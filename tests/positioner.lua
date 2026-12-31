-- Standalone LuaJIT runner. Arguments are UnitWind's library directory and the Data Files root.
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
suite:start("Crafting Framework placement sessions")

local function noop() end
local function fixture(showGuide)
    local callbacks, pending = {}, {}
    local event = {}
    function event.register(name, fn)
        callbacks[name] = callbacks[name] or {}
        table.insert(callbacks[name], fn)
    end
    function event.unregister(name, fn)
        for i, registered in ipairs(callbacks[name]) do
            if registered == fn then table.remove(callbacks[name], i) return end
        end
    end
    function event.trigger(name, data)
        for _, fn in ipairs(callbacks[name] or {}) do
            -- MWSE claims and blocks an event for any non-nil callback result.
            if fn(data) ~= nil then return false end
        end
    end

    -- A zero transform is sufficient for session tests. The wall test uses real offsets.
    local zero = { x = 0, y = 0, z = 0 }
    local function vector() return zero end
    zero.copy, zero.transpose = vector, vector
    zero.dot, zero.distance = function() return 0 end, function() return 0 end
    setmetatable(zero, { __add = vector, __sub = vector, __mul = vector })
    local function player(data)
        return { data = data or {}, tempData = {}, orientation = zero }
    end
    local names = setmetatable({}, { __index = function(_, key) return key end })
    local tes3 = {
        player = player(), mobilePlayer = { mouseLookDisabled = false }, objectType = names, keybind = names,
        scanCode = { lShift = 42, lAlt = 56, z = 44, c = 46 },
        getPlayerActivationDistance = function() return 100 end,
        getPlayerEyePosition = vector, getPlayerEyeVector = vector,
        hasOwnershipAccess = function() return true end,
        loadMesh = vector, playSound = noop, messageBox = noop, rayTest = noop,
        getPlayerTarget = noop, getInputBinding = function() return { device = 0, code = 57 } end,
        makeSafeObjectHandle = function(ref)
            return { valid = function() return not ref.deleted end, getObject = function() return ref end }
        end,
        gmst = { sKeyName_00 = 0 }, findGMST = function(id) return { value = tostring(id) } end,
        worldController = {
            armCamera = { cameraRoot = { worldTransform = { rotation = zero } } },
            inputController = { keybindTest = function() return false end, isKeyDown = function() return false end },
        },
    }
    local modules = {
        ["CraftingFramework.components.logger"] = { new = function()
            return { debug = noop, trace = noop, info = noop, warn = noop }
        end },
        ["CraftingFramework.util.validator"] = { validate = noop },
        ["CraftingFramework.components.SoundType"] = {},
        ["CraftingFramework.components.RefDropper"] = {},
        ["CraftingFramework.components.Indicator"] = { disable = noop },
        ["CraftingFramework.components.Decals"] = { applyDecals = noop },
        ["CraftingFramework.components.Positioner.ui"] = { updateGuide = noop, hideGuide = noop },
        ["CraftingFramework.components.Positioner.snapping"] = { isSnappingEnabled = function() return false end },
    }
    local env = setmetatable({
        tes3 = tes3, event = event, include = noop,
        timer = { delayOneFrame = function(fn) table.insert(pending, fn) end },
        mwse = {
            loadConfig = function(_, defaults) return defaults end, saveConfig = noop,
            mcm = { getKeyComboName = function(key)
                return (key.isAltDown and "Alt - " or "") .. tostring(key.keyCode)
            end },
        },
        tes3ui = { suppressTooltip = noop, registerID = noop, menuMode = function() return false end },
        tes3matrix33 = { new = vector }, tes3vector3 = { new = vector },
    }, { __index = _G })
    local labels = {}
    if showGuide then
        modules["CraftingFramework.components.Positioner.ui"] = nil
        local menu = { destroyChildren = noop, destroy = noop, updateLayout = noop }
        function menu:createLabel(e) labels[e.text] = true return {} end
        function menu:createBlock() return { createLabel = menu.createLabel } end
        function menu:createDivider() return {} end
        env.tes3ui.findHelpLayerMenu = function() return menu end
    end
    function env.require(name)
        if not modules[name] then
            local chunk = assert(loadfile(root .. "/MWSE/mods/" .. name:gsub("%.", "/") .. ".lua"))
            modules[name] = setfenv(chunk, env)()
        end
        return modules[name]
    end
    local positioner = env.require("CraftingFramework.components.Positioner")
    local static = env.require("CraftingFramework.components.StaticActivator")
    modules.CraftingFramework = { Positioner = positioner }
    env.require("CraftingFramework.components.Positioner.keyPressEventHandler")
    event.trigger("initialized")
    local f = { positioner = positioner, tes3 = tes3, event = event, require = env.require, labels = labels, env = env }
    function f.frame()
        local due = pending
        pending = {}
        for _, fn in ipairs(due) do fn() end
    end
    function f.load(data, newGame, keepTimers)
        event.trigger("load", { newGame = newGame })
        if not keepTimers then pending = {} end
        tes3.player = player(data)
        event.trigger("loaded", { newGame = newGame })
    end
    function f.ref(kind)
        local obj = { id = "prop", objectType = kind or "miscItem", boundingBox = { min = zero, max = zero } }
        local data = { crafted = true }
        return {
            object = obj, baseObject = obj, scale = 1, orientation = zero, position = zero,
            sceneNode = { getObjectByName = noop }, data = data, itemData = { data = data },
            supportsLuaData = true, disable = noop, enable = noop,
            hasNoCollision = false, cell = { isInterior = true, iterateReferences = function() return noop end },
        }
    end
    function f.start()
        local ref = f.ref()
        assert(positioner.startPositioning{ target = ref, placementSetting = "free" })
        return ref
    end
    function f.expectBlocked(blocked)
        suite:expect(event.trigger("activate", { activator = tes3.player }) == false).toBe(blocked)
        suite:expect(event.trigger("activate", { activator = {} }) == false).toBe(false)
        local queried = false
        static.getLookingAt = function() queried = true end
        static.doTriggerActivate()
        suite:expect(queried).toBe(not blocked)
    end
    return f
end

suite:test("Legacy save made while placing allows activation and preserves the selected mode", function()
    local f = fixture()
    local saved = { positioningActive = true, placementSetting = "free", knownRecipes = { stool = true } }
    f.load({ craftingFramework = saved }, false)
    f.expectBlocked(false)
    suite:expect(saved.positioningActive).toBe(nil)
    f.event.trigger("keyDown", { keyCode = f.tes3.scanCode.lAlt })
    suite:expect(saved.placementSetting).toBe("free")
    suite:expect(saved.knownRecipes.stool).toBe(true)
end)

suite:test("Active placement blocks player activation without setting a save flag", function()
    local f = fixture()
    f.start()
    f.frame()
    f.expectBlocked(true)
    suite:expect(f.tes3.player.data.craftingFramework.positioningActive).toBe(nil)
end)

suite:test("Drop blocks activation for two frames and then releases it", function()
    local f = fixture()
    f.start()
    f.frame()
    f.positioner.endPlacement()
    f.expectBlocked(true)
    f.frame()
    f.expectBlocked(true)
    f.frame()
    f.expectBlocked(false)
end)

suite:test("Previous drop cannot unblock a new placement of another item", function()
    local f = fixture()
    f.start()
    f.positioner.endPlacement()
    local second = f.start()
    f.frame()
    f.frame()
    f.expectBlocked(true)
    suite:expect(f.positioner.active).toBe(second)
end)

suite:test("A new game releases placement even if load discards the pending timers", function()
    local f = fixture()
    f.start()
    f.load({}, true)
    suite:expect(f.positioner.active).toBe(nil)
    f.expectBlocked(false)
end)

suite:test("Placement controls stay inactive during the post-drop activation block", function()
    local f = fixture()
    f.start()
    f.frame()
    f.positioner.endPlacement()
    f.event.trigger("keyDown", { keyCode = f.tes3.scanCode.lAlt })
    suite:expect(f.tes3.player.data.craftingFramework.placementSetting).toBe("free")
    local attempts = 0
    f.tes3.worldController.inputController.keybindTest = function() return true end
    f.positioner.togglePlacement = function() attempts = attempts + 1 end
    f.event.trigger("keyDown", { keyCode = "space" })
    suite:expect(attempts).toBe(0)
end)

suite:test("A delayed drop from a prior save cannot release the current activation block", function()
    local f = fixture()
    f.start()
    f.frame()
    f.positioner.endPlacement()
    f.frame()
    f.load({ craftingFramework = { placementSetting = "free" } }, false, true)
    f.expectBlocked(false)
    f.start()
    f.frame()
    f.expectBlocked(true)
end)

suite:test("Legacy modes resolve after per-item and direct overrides", function()
    for _, mode in ipairs({ "wall", "ground", "smart", "free", "align" }) do
        local f = fixture()
        local config = f.require("CraftingFramework.components.PositioningConfig")
        config.registeredConfigs.prop = { placementSetting = mode }
        f.positioner.startPositioning{ target = f.ref(), blockToggle = true }
        local expected = mode == "free" and "free" or "align"
        suite:expect(f.positioner.config.persistent.placementSetting).toBe(expected)
        f.positioner.endPlacement()
        config.registeredConfigs.prop.placementSetting = "free"
        f.positioner.startPositioning{ target = f.ref(), placementSetting = mode }
        suite:expect(f.positioner.config.persistent.placementSetting).toBe(expected)
    end
end)

suite:test("Refusal leaves weapon, settings and activation alone", function()
    local f = fixture()
    f.tes3.hasOwnershipAccess = function() return false end
    f.tes3.mobilePlayer.weaponReady = true
    f.positioner.config.persistent.placementSetting = "align"
    local result = f.positioner.startPositioning{ target = f.ref(), placementSetting = "free" }
    suite:expect(result).toBe(nil)
    suite:expect(f.tes3.mobilePlayer.weaponReady).toBe(true)
    suite:expect(f.positioner.config.persistent.placementSetting).toBe("align")
    f.expectBlocked(false)
end)

suite:test("Craftable reports a declined placement without putting the player's hands away", function()
    local f = fixture()
    f.tes3.hasOwnershipAccess = function() return false end
    f.tes3.mobilePlayer.castReady = true
    local started = false
    f.require("CraftingFramework.components.Craftable").position({ id = "prop" }, f.ref(),
        function(handle) started = handle end)
    f.frame()
    suite:expect(f.tes3.mobilePlayer.castReady).toBe(true)
    suite:expect(started).toBe(nil)
end)

suite:test("Craftable forwards the actual session handle and a zero reference slope limit", function()
    local f = fixture()
    local started, finished
    local ref = f.ref()
    ref.data.positionerMaxSteepness = 0
    f.event.register("CraftingFramework:EndPlacement", function(e) finished = e.handle end)
    f.require("CraftingFramework.components.Craftable").position({ id = "prop", placementSetting = "free" }, ref,
        function(handle) started = handle end)
    f.frame()
    suite:expect(f.positioner.maxSteepness).toBe(0)
    assert(started)
    f.positioner.endPlacement()
    suite:expect(finished).toBe(started)
end)

suite:test("Explicit slope overrides reference and reference overrides registered slope", function()
    local f = fixture()
    local ref = f.ref()
    f.require("CraftingFramework.components.PositioningConfig").registeredConfigs.prop = { maxSteepness = 0.7 }
    ref.data.positionerMaxSteepness = 0
    f.positioner.startPositioning{ target = ref, placementSetting = "free" }
    suite:expect(f.positioner.maxSteepness).toBe(0)
    f.positioner.endPlacement()
    f.positioner.startPositioning{ target = ref, maxSteepness = 0.1 }
    suite:expect(f.positioner.maxSteepness).toBe(0.1)
end)

suite:test("Static opt-in allows statics but excludes ordinary doors and containers", function()
    local f = fixture()
    local ref = f.ref("door")
    ref.data = {}
    f.tes3.getPlayerTarget = function() return ref end
    f.positioner.config.mcm.placementStaticsEnabled = true
    for _, kind in ipairs({ "door", "container", "npc", "creature", "light" }) do
        ref.object.objectType = kind
        f.event.trigger("keyDown", { keyCode = f.tes3.scanCode.c })
        suite:expect(f.positioner.active).toBe(nil)
    end
    ref.object.objectType = "static"
    f.event.trigger("keyDown", { keyCode = f.tes3.scanCode.c })
    suite:expect(f.positioner.active).toBe(ref)
end)

suite:test("A modified hotkey requires exact modifiers while retaining Shift cancellation", function()
    local f = fixture()
    local ref = f.ref()
    local original = ref.position
    f.tes3.getPlayerTarget = function() return ref end
    f.positioner.config.mcm.placementHotkey = { keyCode = 46, isAltDown = true }
    f.event.trigger("keyDown", { keyCode = 46 })
    suite:expect(f.positioner.active).toBe(nil)
    f.event.trigger("keyDown", { keyCode = 46, isAltDown = true })
    suite:expect(f.positioner.active).toBe(ref)
    ref.position = {}
    f.event.trigger("keyDown", { keyCode = 46, isAltDown = true, isShiftDown = true })
    suite:expect(f.positioner.active).toBe(nil)
    suite:expect(ref.position).toBe(original)
end)

suite:test("Shift in the configured hotkey still allows finishing placement", function()
    local f = fixture()
    local ref = f.start()
    local moved = {}
    ref.position = moved
    f.tes3.worldController.inputController.isKeyDown = function() return true end
    f.positioner.config.mcm.placementHotkey = { keyCode = 46, isShiftDown = true }
    f.event.trigger("keyDown", { keyCode = 46, isShiftDown = true })
    suite:expect(f.positioner.active).toBe(nil)
    suite:expect(ref.position).toBe(moved)
end)

suite:test("A weapon readied by another actor leaves placement alone", function()
    local f = fixture()
    local ref = f.start()
    f.event.trigger("weaponReadied", { reference = {} })
    suite:expect(f.positioner.active).toBe(ref)
end)

for _, field in ipairs({ "weaponReady", "castReady" }) do
    suite:test("Player " .. field .. " ends placement even with the hotkey disabled", function()
        local f = fixture()
        f.positioner.config.mcm.placementHotkeyEnabled = false
        f.start()
        f.tes3.mobilePlayer[field] = true
        f.event.trigger("simulate")
        suite:expect(f.positioner.active).toBe(nil)
    end)
end

suite:test("Rotation and cleanup preserve existing mouse and collision settings", function()
    for _, initial in ipairs({ true, false }) do
        local f = fixture()
        local ref = f.ref()
        f.tes3.mobilePlayer.mouseLookDisabled = initial
        ref.hasNoCollision = initial
        f.positioner.startPositioning{ target = ref, placementSetting = "free" }
        f.event.trigger("keyDown", { keyCode = 42 })
        f.event.trigger("keyDown", { keyCode = 42 })
        suite:expect(f.tes3.mobilePlayer.mouseLookDisabled).toBe(true)
        f.event.trigger("keyUp", { keyCode = 42 })
        suite:expect(f.tes3.mobilePlayer.mouseLookDisabled).toBe(initial)
        f.event.trigger("keyDown", { keyCode = 42 })
        f.positioner.endPlacement()
        suite:expect(ref.hasNoCollision).toBe(initial)
        suite:expect(f.tes3.mobilePlayer.mouseLookDisabled).toBe(initial)
    end
end)

suite:test("A cancel handle restores its own item once and cannot affect the next session", function()
    local f = fixture()
    local ref = f.ref()
    local initial = ref.position
    local handle = f.positioner.startPositioning{ target = ref, placementSetting = "free" }
    ref.position = {}
    handle.endPlacement()
    suite:expect(ref.position).toBe(initial)
    handle.endPlacement()
    local second = f.positioner.startPositioning{ target = ref, placementSetting = "free" }
    handle.endPlacement()
    suite:expect(f.positioner.active).toBe(ref)
    second.endPlacement()
    suite:expect(f.positioner.active).toBe(nil)
end)

suite:test("A rejected second start does not end the active placement", function()
    local f = fixture()
    local ref = f.start()
    suite:expect(f.positioner.startPositioning{ target = f.ref() }).toBe(nil)
    suite:expect(f.positioner.active).toBe(ref)
end)

suite:test("Guide hides unavailable controls and falls back to Activate without a placement key", function()
    local f = fixture(true)
    f.positioner.config.mcm.placementHotkeyEnabled = false
    f.positioner.startPositioning{ target = f.ref("static"), blockToggle = true }
    suite:expect(f.labels["Cycle Drop Mode"]).toBe(nil)
    suite:expect(f.labels["Swap Up Axis"]).toBe(nil)
    suite:expect(f.labels["Press Activate"]).toBe(true)
    suite:expect(f.labels["Hold Shift + Activate"]).toBe(true)
end)

suite:test("Guide shows available controls and the full placement key combination", function()
    local f = fixture(true)
    f.positioner.config.mcm.placementHotkey = { keyCode = 46, isAltDown = true }
    f.start()
    suite:expect(f.labels["Cycle Drop Mode"]).toBe(true)
    suite:expect(f.labels["Swap Up Axis"]).toBe(true)
    suite:expect(f.labels["Press Alt - 46"]).toBe(true)
end)

suite:test("Oblique and head-on rays leave the same clearance against a vertical wall", function()
    local f = fixture()
    local placement = f.require("CraftingFramework.components.Positioner.placement")
    local mt = {}
    local function xy(x, y) return setmetatable({ x = x, y = y, z = 0 }, mt) end
    mt.__add = function(a,b) return xy(a.x + b.x, a.y + b.y) end
    mt.__sub = function(a,b) return xy(a.x - b.x, a.y - b.y) end
    mt.__mul = function(a,b) return xy(a.x * b, a.y * b) end
    mt.__index = { normalized = function(a) return a * (1 / math.sqrt(a.x*a.x + a.y*a.y)) end }
    local ref = f.ref()
    ref.object.boundingBox = { min = xy(-2,-10), max = xy(2,10) }
    for _, x in ipairs({ 0, 40 }) do
        local hit = xy(x,30)
        f.tes3.rayTest = function()
            return { intersection = hit, normal = xy(0,-1), distance = math.sqrt(x*x + 900) }
        end
        local result = placement.applyWallPinning(hit, xy(0,0), 100, ref, nil, f.tes3.player, 0)
        suite:expect(result.y).toBe(20)
    end
end)

suite:test("Mouse Activate finishes when the placement hotkey is disabled", function()
    local f = fixture()
    f.positioner.config.mcm.placementHotkeyEnabled = false
    f.tes3.getInputBinding = function() return { device = 1, code = 2 } end
    local ref = f.start()
    f.event.trigger("mouseButtonDown", { button = 1 })
    suite:expect(f.positioner.active).toBe(ref)
    f.event.trigger("mouseButtonDown", { button = 2 })
    suite:expect(f.positioner.active).toBe(nil)
end)

suite:test("Reach uses the new target bounds and stays unchanged on refusal", function()
    local f = fixture()
    local ref = f.ref()
    local max = { x = 42, y = 12, z = 0 }
    ref.object.boundingBox.max = setmetatable(max, { __mul = function() return max end })
    f.positioner.startPositioning{ target = ref, placementSetting = "free" }
    suite:expect(f.positioner.maxReach).toBe(142)
    f.positioner.endPlacement()
    f.tes3.hasOwnershipAccess = function() return false end
    f.positioner.startPositioning{ target = f.ref() }
    suite:expect(f.positioner.maxReach).toBe(142)
    f.tes3.hasOwnershipAccess = function() return true end
    f.start()
    suite:expect(f.positioner.maxReach).toBe(100)
end)

suite:test("Craftable options inherit from the placed object unless explicitly overridden", function()
    local f = fixture()
    local configs = f.require("CraftingFramework.components.PositioningConfig").registeredConfigs
    configs.prop = { floats = true, floatOffset = 3, pinToWall = true, blockPlacementSettingToggle = true }
    local craftable = f.require("CraftingFramework.components.Craftable")
    local options = { id = "carried_item", placementSetting = "free" }
    craftable.position(options, f.ref())
    f.frame()
    suite:expect(f.positioner.doFloat).toBe(true)
    suite:expect(f.positioner.floatOffset).toBe(3)
    suite:expect(f.positioner.pinToWall).toBe(true)
    suite:expect(f.positioner.blockToggle).toBe(true)
    f.positioner.endPlacement()
    options.floats, options.pinToWall, options.blockPlacementSettingToggle = false, false, false
    craftable.position(options, f.ref())
    f.frame()
    suite:expect(f.positioner.doFloat).toBe(false)
    suite:expect(f.positioner.pinToWall).toBe(false)
    suite:expect(f.positioner.blockToggle).toBe(false)
end)

suite:test("Losing the active item cleans up without recreating a deleted reference", function()
    local f = fixture()
    local ref = f.start()
    ref.deleted = true
    ref.disable = function() error("deleted reference passed to recreation") end
    f.event.trigger("simulate")
    suite:expect(f.positioner.active).toBe(nil)
    f.frame()
    f.frame()
    f.expectBlocked(false)
end)

suite:test("Activate finishes on the bound key and Shift plus Activate restores position", function()
    for _, shift in ipairs({ false, true }) do
        local f = fixture()
        local ref = f.start()
        local original = ref.position
        local moved = {}
        ref.position = moved
        f.tes3.worldController.inputController.isKeyDown = function() return shift end
        f.tes3.worldController.inputController.keybindTest = function(_, binding) return binding == "activate" end
        f.event.trigger("keyDown", { keyCode = 57, isShiftDown = shift })
        suite:expect(f.positioner.active).toBe(nil)
        suite:expect(ref.position).toBe(shift and original or moved)
    end
end)

suite:test("An invalidated deferred target reports no placement exactly once", function()
    local f = fixture()
    local ref, calls = f.ref(), 0
    f.require("CraftingFramework.components.Craftable").position({ id = "prop" }, ref, function(handle)
        calls = calls + 1
        suite:expect(handle).toBe(nil)
    end)
    ref.deleted = true
    f.frame()
    suite:expect(calls).toBe(1)
    suite:expect(f.positioner.active).toBe(nil)
end)

suite:test("Forced resets skip ground alignment after restoring original placement", function()
    for _, cause in ipairs({ "cellChanged", "lostNode" }) do
        local f = fixture()
        local ref = f.ref()
        local original = ref.position
        f.positioner.startPositioning{ target = ref, placementSetting = "align" }
        ref.position = {}
        local ground = f.require("CraftingFramework.components.Positioner.placement")
        ground.applyGroundOrientation = function() ref.position = {} end
        if cause == "cellChanged" then
            f.event.trigger("cellChanged", { cell = { isInterior = true } })
        else
            ref.sceneNode = nil
            f.event.trigger("simulate")
        end
        suite:expect(ref.position).toBe(original)
        suite:expect(f.positioner.active).toBe(nil)
    end
end)

local function tiltPlacementFixture(showGuide)
    local f = fixture(showGuide)
    local v
    local mt = { __index = {} }
    function v(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, mt) end
    mt.__add = function(a, b) return v(a.x + b.x, a.y + b.y, a.z + b.z) end
    mt.__sub = function(a, b) return v(a.x - b.x, a.y - b.y, a.z - b.z) end
    mt.__mul = function(a, k) return v(a.x * k, a.y * k, a.z * k) end
    function mt.__index:copy() return v(self.x, self.y, self.z) end
    function mt.__index:dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
    function mt.__index:length() return math.sqrt(self:dot(self)) end
    function mt.__index:distance(b) return (self - b):length() end
    function mt.__index:normalized() return self * (1 / self:length()) end
    function mt.__index:normalize()
        local out = self:normalized()
        self.x, self.y, self.z = out.x, out.y, out.z
    end
    function mt.__index:cross(b) return v(self.y*b.z-self.z*b.y, self.z*b.x-self.x*b.z, self.x*b.y-self.y*b.x) end
    f.env.tes3vector3.new = v
    f.env.tes3matrix33.new = function()
        return { toRotation = noop, toEulerXYZ = function() return v(0.4, -0.3, 0) end }
    end
    f.env.math = setmetatable({ clamp = function(value, low, high) return math.max(low, math.min(value, high)) end },
        { __index = math })
    f.tes3.player.orientation = v()
    f.tes3.getPlayerEyePosition = function() return v() end
    f.tes3.getPlayerEyeVector = function() return v(0, 1, 0) end
    f.tes3.worldController.armCamera.cameraRoot.worldTransform.rotation = {
        transpose = function()
            return setmetatable({}, { __mul = function(_, value) return value end })
        end,
    }
    f.v = v

    local ref = f.ref()
    ref.position, ref.orientation, ref.scale = v(0, 20, 5), v(0.2, -0.1, 0.3), 2
    ref.object.boundingBox = { min = v(-2, -2, -2), max = v(2, 2, 3) }
    local config = f.require("CraftingFramework.components.PositioningConfig")
    f.env.table = setmetatable({ copy = deepcopy }, { __index = table })
    ref.baseObject.id = "registered-platform"
    config.register{ id = ref.baseObject.id, maxSteepness = 0 }
    f.lockedRef = ref
    return f
end

suite:test("A registered zero limit disables up-axis changes while allowing yaw and movement", function()
    local f = tiltPlacementFixture(true)
    local ref = f.lockedRef
    local positioner, config = f.positioner, f.positioner.config
    assert(positioner.startPositioning{ target = ref, placementSetting = "free" })
    suite:expect(f.labels["Swap Up Axis"]).toBe(nil)
    f.event.trigger("keyDown", { keyCode = config.mcm.keybindSwapUpAxis.keyCode })
    positioner.setUpAxis(1)
    suite:expect(ref.orientation.x).toBe(0.2)
    suite:expect(ref.orientation.y).toBe(-0.1)
    suite:expect(positioner.upAxis).toBe(0)

    f.tes3.worldController.inputController.mouseState = { x = 10 }
    f.event.trigger("keyDown", { keyCode = config.mcm.keybindRotate.keyCode })
    local originalY = ref.position.y
    f.event.trigger("mouseWheel", { delta = 5 })
    f.event.trigger("simulate")
    assert(ref.position.y ~= originalY)
    assert(math.abs(ref.orientation.z - 0.45) < 1e-9)
    suite:expect(ref.orientation.x).toBe(0)
    suite:expect(ref.orientation.y).toBe(0)
    suite:expect(ref.scale).toBe(2)
    f.event.trigger("keyUp", { keyCode = config.mcm.keybindRotate.keyCode })
    positioner.endPlacement(false)

    local noMesh = f.ref()
    noMesh.baseObject.id = "unconfigured"
    assert(positioner.startPositioning{ target = noMesh, placementSetting = "free" })
    f.event.trigger("keyDown", { keyCode = config.mcm.keybindSwapUpAxis.keyCode })
    suite:expect(positioner.upAxis).toBe(1)
end)

suite:test("A zero-limit object follows a slope vertically without copying its pitch or roll", function()
    local f = tiltPlacementFixture()
    local ref, positioner = f.lockedRef, f.positioner
    f.tes3.rayTest = function(e)
        if e.direction.z ~= -1 then return end
        return { intersection = f.v(0, 20, 0), normal = f.v(0, 0.6, 0.8) }
    end
    assert(positioner.startPositioning{ target = ref, placementSetting = "align" })
    f.event.trigger("simulate")
    suite:expect(ref.position.z).toBe(4)
    suite:expect(ref.orientation.x).toBe(0)
    suite:expect(ref.orientation.y).toBe(0)
    ref.position.z = 10
    positioner.endPlacement(false)
    suite:expect(ref.position.z).toBe(4)
    suite:expect(ref.orientation.x).toBe(0)
    suite:expect(ref.orientation.y).toBe(0)
    suite:expect(ref.orientation.z).toBe(0.3)
end)

suite:test("Wall and snap placement stay upright and cancellation restores its pose", function()
    local f = tiltPlacementFixture()
    local ref, positioner = f.lockedRef, f.positioner
    ref.orientation.x = 1.1
    local originalPosition, originalOrientation = ref.position:copy(), ref.orientation:copy()
    local snapping = f.require("CraftingFramework.components.Positioner.snapping")
    snapping.isSnappingEnabled = function() return true end
    snapping.findSnapTarget = function() return {} end
    snapping.applySnap = function() return f.v(1, 2, 3), f.v(0.8, -0.6, 1.2) end
    local placement = f.require("CraftingFramework.components.Positioner.placement")
    local calculate = placement.calculatePlacement
    placement.calculatePlacement = function(...)
        local result = calculate(...)
        result.didHitWall = true
        result.wallNormal = f.v(-0.8, -0.4, 0.2)
        return result
    end

    local handle = assert(positioner.startPositioning{ target = ref, placementSetting = "align" })
    f.event.trigger("simulate")
    suite:expect(ref.orientation.x).toBe(0)
    suite:expect(ref.orientation.y).toBe(0)
    assert(math.abs(ref.orientation.z - math.atan2(0.8, 0.4)) < 1e-9)

    f.event.trigger("keyDown", { keyCode = positioner.config.mcm.keybindModeCycle.keyCode })
    f.event.trigger("simulate")
    suite:expect(ref.orientation.x).toBe(0)
    suite:expect(ref.orientation.y).toBe(0)
    suite:expect(ref.orientation.z).toBe(1.2)
    suite:expect(ref.position.z).toBe(3)
    handle.endPlacement()
    suite:expect(ref.position:distance(originalPosition)).toBe(0)
    suite:expect(ref.orientation:distance(originalOrientation)).toBe(0)
end)

suite:test("A picked-up reference still valid but disabled never moves or re-enables when placement ends", function()
    for _, finish in ipairs({ "simulate", "activate", "cancel" }) do
        local f = fixture()
        local ref = f.start()
        local ending, enables, disables = 0, 0, 0
        local moved = {}
        ref.position = moved
        ref.disable = function() disables = disables + 1 end
        ref.enable = function() enables = enables + 1 ref.disabled = false end
        f.event.register("CraftingFramework:EndPlacement", function(e)
            assert(e.reference == ref)
            ending = ending + 1
        end)
        ref.disabled = true
        if finish == "simulate" then
            f.event.trigger("simulate")
        elseif finish == "activate" then
            f.event.trigger("keyDown", { keyCode = 57 })
        else
            f.positioner.handle.endPlacement()
        end
        suite:expect(f.positioner.active).toBe(nil)
        suite:expect(ref.position).toBe(moved)
        suite:expect(ending).toBe(1)
        suite:expect(enables + disables).toBe(0)
        suite:expect(ref.disabled).toBe(true)
        suite:expect(ref.hasNoCollision).toBe(false)
    end
end)

suite:test("Per-reference positioning config does not change registered defaults", function()
    local f = tiltPlacementFixture()
    local ref = f.lockedRef
    ref.baseObject.id = "dynamic-tilt"
    local config = f.require("CraftingFramework.components.PositioningConfig")
    config.register{ id = ref.baseObject.id, maxSteepness = 0.2 }
    local calls = 0
    f.event.register("CraftingFramework:PositioningConfig", function(e)
        calls = calls + 1
        if e.reference == ref then e.config.maxSteepness = 0 end
    end)
    local untouched = setmetatable({}, {
        __index = function(_, key)
            assert(key ~= "data", "Query allocated item data on an untouched reference")
        end,
    })
    suite:expect(config.getConfigForObject(ref.baseObject.id, untouched).maxSteepness).toBe(0.2)
    suite:expect(config.getConfigForObject(ref.baseObject.id, ref).maxSteepness).toBe(0.2)
    suite:expect(calls).toBe(0)
    assert(f.positioner.startPositioning{ target = ref, placementSetting = "free" })
    suite:expect(calls).toBe(1)
    suite:expect(f.positioner.keepUpright).toBe(true)
    suite:expect(f.positioner.maxSteepness).toBe(0)
    f.positioner.endPlacement(false)
    assert(f.positioner.startPositioning{ target = ref, placementSetting = "free", maxSteepness = 0.1 })
    suite:expect(f.positioner.keepUpright).toBe(false)
    suite:expect(calls).toBe(2)
    f.positioner.endPlacement(false)
    local other = f.ref()
    other.baseObject.id = ref.baseObject.id
    suite:expect(config.getConfigForObject(other.baseObject.id, other).maxSteepness).toBe(0.2)
end)

suite:test("Lights default to zero allowed tilt", function()
    local f = tiltPlacementFixture()
    local ref, positioner = f.lockedRef, f.positioner
    ref.baseObject.id = "unconfigured-light"
    ref.baseObject.objectType = f.tes3.objectType.light
    assert(positioner.startPositioning{ target = ref, placementSetting = "free" })
    f.event.trigger("simulate")
    suite:expect(positioner.maxSteepness).toBe(0)
    suite:expect(ref.orientation.x).toBe(0)
    suite:expect(ref.orientation.y).toBe(0)
end)

suite:test("A positive limit still clamps ground alignment and permits snapping to a tilted target", function()
    local f = tiltPlacementFixture()
    local ref, positioner = f.lockedRef, f.positioner
    f.tes3.rayTest = function(e)
        if e.direction.z ~= -1 then return end
        return { intersection = f.v(0, 20, 0), normal = f.v(0, 0.6, 0.8) }
    end
    local snapping = f.require("CraftingFramework.components.Positioner.snapping")
    snapping.isSnappingEnabled = function() return true end
    assert(positioner.startPositioning{ target = ref, placementSetting = "align", maxSteepness = 0.25 })
    f.event.trigger("simulate")
    suite:expect(ref.orientation.x).toBe(0.25)
    suite:expect(ref.orientation.y).toBe(-0.25)

    snapping.findSnapTarget = function() return {} end
    snapping.applySnap = function() return f.v(1, 2, 3), f.v(0.8, -0.6, 1.2) end
    f.event.trigger("keyDown", { keyCode = positioner.config.mcm.keybindModeCycle.keyCode })
    f.event.trigger("simulate")
    suite:expect(ref.orientation.x).toBe(0.8)
    suite:expect(ref.orientation.y).toBe(-0.6)
    suite:expect(ref.orientation.z).toBe(1.2)
end)

local passed = suite.totalTests > 0 and suite.testsFailed == 0
suite:finish()
assert(passed, "Crafting Framework placement tests failed")
