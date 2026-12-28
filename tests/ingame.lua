-- Run via mwseMCP in a fresh test process at the main menu. See ingame.md.
-- Never load this as a mod. Test-only registrations last until the process exits.
local lfs = require("lfs")
local cf = require("CraftingFramework")
local cc = cf.CarryableContainer
local T = {runs = {}, loads = 0, sss = {}}
local steps = {}

local function check(label, run, delay) steps[#steps + 1] = {label = label, run = run, delay = delay or 0.25} end

local function reload(file)
    T.waiting = file:lower():gsub("%.ess$", "")
    timer.start {
        duration = 0.15,
        type = timer.real,
        callback = function() if T.running and T.waiting then tes3.loadGame(file) end end
    }
end

check("Save preflight", function(p)
    tes3.messageBox("Crafting Framework tests running on a disposable save.")
    T.star = "Misc_SoulGem_Azura"
    T.gem = "Misc_SoulGem_Petty"
    T.ring = "ring of aversion"
    function T.count(id, ref) return tes3.getItemCount {reference = ref or tes3.player, item = id} end
    function T.add(id, n, ref, soul)
        local a, obj, d = tes3.addItem {
            reference = ref or tes3.player,
            item = id,
            count = n or 1,
            soul = soul,
            playSound = false
        }
        assert(a == (n or 1), id)
        return obj, d
    end
    function T.stack(id) return tes3.player.object.inventory:findItemStack(tes3.getObject(id)) end
    function T.button(id)
        local m = assert(tes3ui.findMenu("MenuMessage"), "No confirmation menu")
        local b = assert(m:findChild(id), "No button")
        b:triggerEvent("mouseClick")
    end
    function T.recharge(id, cancel)
        assert(not tes3ui.findMenu("MenuMessage"))
        local s = T.stack(id)
        local r = T.stack(T.ring)
        local target = {item = r.object, itemData = r.variables[1]}
        local held = {item = s.object, itemData = s.variables[1]}
        assert(held.itemData.soul and target.itemData.charge < target.item.enchantment.maxCharge)
        for _, d in pairs(cf.TileDropper.registeredTileDroppers) do
            if d.name == "SoulGemRecharge" then
                assert(d.isValidTarget(target) and d.canDrop {held = held, target = target})
                d.onDrop {target = target, held = held, reference = tes3.player}
                T.button(cancel and "MenuMessage_CancelButton" or "MenuMessage_Button")
                return
            end
        end
        error("Recharge not registered")
    end
    function T.checkStar()
        local stack = assert(T.stack(T.star))
        assert(stack.count == 1 and (not stack.variables or #stack.variables == 0), "Star has leftover data")
        local tip = assert(tes3ui.createTooltipMenu {object = stack.object})
        return tip ~= nil
    end
    return {
        star = T.count(T.star),
        ring = T.count(T.ring),
        gem = T.count(T.gem),
        hp = tes3.mobilePlayer.health.current,
        menu = tes3ui.menuMode(),
        bags = #cc.getCarryableContainersInInventory()
    }
end)

check("009,042 cancel and failed Star recharge", function(p)
    assert(T.count(T.star) + T.count(T.ring) + T.count(T.gem) == 0)
    T.add(T.star, 1, nil, "rat")
    T.add(T.gem, 1, nil, "rat")
    T.add(T.ring)
    local ringData = assert(tes3.addItemData {to = p, item = T.ring})
    ringData.charge = 0
    T.recharge(T.star, true)
    assert(T.stack(T.star).variables[1].soul and ringData.charge == 0)
    local skill = tes3.mobilePlayer.enchant
    local old = skill.current
    local luck = tes3.mobilePlayer.luck
    local intelligence = tes3.mobilePlayer.intelligence
    local l, i = luck.current, intelligence.current
    luck.current = 0
    intelligence.current = 0
    skill.current = 0
    T.recharge(T.star, false)
    skill.current = old
    luck.current = l
    intelligence.current = i
    assert(ringData.charge == 0, "expected a failed roll")
    assert(T.count(T.star) == 1)
    return {star = T.count(T.star), charge = ringData.charge, menu = tes3ui.menuMode()}
end)

check("009,042 native Star tooltip and ordinary gem", function(p)
    assert(T.checkStar())
    local r = T.stack(T.ring).variables[1]
    r.charge = 0
    T.recharge(T.gem, false)
    assert(T.count(T.gem) == 0)
    return {star = T.count(T.star), gem = T.count(T.gem), tooltip = true, charge = r.charge}
end)

check("009 successful recharge and tooltip", function(p)
    assert(T.checkStar())
    local r = T.stack(T.ring).variables[1]
    local old = tes3.mobilePlayer.enchant.current
    tes3.mobilePlayer.enchant.current = 150
    local ok, msg = pcall(function()
        assert(tes3.removeItem {reference = p, item = T.star, count = 1} == 1)
        T.add(T.star, 1, nil, "rat")
        r.charge = 0
        T.recharge(T.star, false)
        assert(T.count(T.star) == 1 and r.charge > 0)
    end)
    tes3.mobilePlayer.enchant.current = old
    assert(ok, msg)
    return {charge = r.charge, star = T.count(T.star), tooltip = T.checkStar()}
end)

check("006 two independent replacement packs", function(p)
    T.pack = "ashfall_pack_04"
    T.hide = "ingred_guar_hide_01"
    T.alit = "ingred_alit_hide_01"
    T.leather = "ashfall_leather"
    function T.bag(id) return assert(cc:new{item = assert(tes3.getObject(id)), ownerRef = tes3.player}) end
    function T.makeBag()
        local item = T.add(T.pack)
        local b = assert(cc:new{item = item, ownerRef = tes3.player})
        assert(b:replaceInInventory())
        assert(b.id ~= T.pack and b:getCreateContainerRef())
        return b
    end
    function T.bags()
        local a = T.bag(T.first)
        local b = T.bag(T.second)
        local x = assert(a:getContainerRef())
        local y = assert(b:getContainerRef())
        assert(x ~= y)
        return a, b, x, y
    end
    assert(T.count(T.pack) == 0)
    T.first = T.makeBag().id
    T.second = T.makeBag().id
    local a, b, x, y = T.bags()
    T.add(T.hide, 5, x)
    T.add(T.alit, 5, y)
    a:updateStats()
    b:updateStats()
    assert(T.count(T.hide, x) == 5 and T.count(T.alit, y) == 5)
    return {
        audit = tostring(cc.audit()),
        base = T.count(T.pack),
        a = a.item.weight,
        b = b.item.weight,
        first = T.first,
        second = T.second,
        hides = cc.getItemCount {item = T.hide},
        alit = cc.getItemCount {item = T.alit}
    }
end)

check("034,035 save recipe and packs", function(p)
    local a, b, x, y = T.bags()
    assert(T.checkStar())
    assert(T.count(T.hide, x) == 5 and T.count(T.alit, y) == 5)
    local r = assert(cf.Recipe.getRecipe("bushcraft:ashfall_leather_hide"))
    T.known = r:isKnown()
    r:unlearn()
    assert(not r:isKnown())
    T.saved = tes3.saveGame {file = T.save, name = "CF test - disposable"}
    assert(T.saved and T.known)
    reload(T.base)
    return {saved = T.saved, known = T.known, loads = T.loads}
end)

check("034,035 original save isolation", function(p)
    assert(T.loads > 1)
    assert(T.count(T.star) == 0 and not tes3.getObject(T.first) and not tes3.getObject(T.second))
    assert(cf.Recipe.getRecipe("bushcraft:ashfall_leather_hide"):isKnown() == T.known)
    assert(#cc.audit() == 0)
    reload(T.save .. ".ess")
    return {loads = T.loads, items = #cc.getCarryableContainersInInventory()}
end)

check("006,040,041,052 load and open saved pack", function(p)
    local a, b, x, y = T.bags()
    assert(T.count(T.hide, x) == 5 and T.count(T.alit, y) == 5 and T.count(T.hide, y) == 0)
    assert(not cf.Recipe.getRecipe("bushcraft:ashfall_leather_hide"):isKnown())
    assert(T.checkStar())
    assert(#cc.audit() == 0)
    assert(a:openFromInventory())
    return {
        loads = T.loads,
        first = a.item.weight,
        second = b.item.weight,
        opened = tes3ui.menuMode(),
        audit = tostring(cc.audit())
    }
end, 0.5)

check("006,040 contents menu ownership", function(p)
    local a, b, x, y = T.bags()
    local m = assert(tes3ui.findMenu("MenuContents"))
    assert(m:getPropertyObject("MenuContents_ObjectRefr") == x)
    assert(m:findChild("MenuContents_closebutton")):triggerEvent("mouseClick")
    local menus = {}
    for id in pairs(cf.MenuActivator.registeredMenuActivators) do
        if id:lower():find("tanning") then T.rack = id end
    end
    return {rack = T.rack, menu = tes3ui.menuMode(), count = T.count(T.hide, x)}
end, 0.5)

check("015-017,039,064,065 transfers and nesting", function(p)
    assert(not tes3ui.menuMode(), "Busy")
    local a, b, x, y = T.bags()
    local function move(id, from, to, n, d)
        return cc.transferItem {item = id, from = from, to = to, count = n, itemData = d, playSound = false}
    end
    local id = "ingred_kagouti_hide_01"
    local before = cc.getItemCount {item = id}
    T.add(id, 3, x)
    assert(move(id, p, y, 2) == 2 and T.count(id, y) == 2 and T.count(id, x) == 1)
    assert(cc.getItemCount {item = id} == before + 3)
    assert(move(T.second, p, x, 1) == 1)
    assert(move(T.first, p, y, 1) == 0, "cycle")
    local _, owner = cc.findItemStack {reference = x, item = T.alit}
    assert(owner == y, "inner owner")
    local old = a.item.weight
    assert(cc.removeItem {reference = x, item = T.alit, count = 1} == 1)
    assert(T.count(T.alit, y) == 4 and a.item.weight < old, "weight")
    local d = T.stack(T.ring).variables[1]
    assert(move(T.ring, p, y, 1, d) == 1)
    assert(cc.getItemCount {item = T.ring, itemData = d} == 1)
    local _, src = cc.findItemStack {item = T.ring, itemData = d}
    assert(src == y, "metadata")
    assert(move(T.second, x, p, 1) == 1)
    return {before = old, after = a.item.weight, links = tostring(cc.audit())}
end)

check("012,027,047,066 timed tanning", function(p)
    local r = assert(cf.interop.getRecipe("BushCraft:Ashfall_Leather_Hide"))
    local rack = cf.MenuActivator.registeredMenuActivators[T.rack]
    local m = require("CraftingFramework.components.CraftingMenu"):new(rack)
    m.recipes = {r}
    local leather = cf.Material.getMaterial(T.leather)
    assert(not m:getRecipeForMaterial(leather))
    r:learn()
    assert(m:getRecipeForMaterial(leather) == r)
    T.m = m
    m:openCraftingMenu()
    m.searchText = "["
    assert(not m:recipeMatchesSearch(r))
    m.searchText = ""
    m.selectedRecipe = r
    T.mats = cf.Material.getMaterial("HiDe")
    T.nm = T.mats:getCount()
    T.nl = T.count(T.leather)
    T.before = tes3.findGlobal("gameHour").value
    T.ctrl = tes3.mobilePlayer.controlsDisabled
    m:craftItem{}
    return {
        ingredients = T.nm,
        leather = T.nl,
        timed = r.isCrafting,
        control = tes3.mobilePlayer.controlsDisabled
    }
end, 2)

check("001,004,029,031,062 consume and interrupt", function(p)
    local m = T.m
    local r = cf.Recipe.getRecipe("bushcraft:ashfall_leather_hide")
    assert(T.mats:getCount() == T.nm - 1 and T.count(T.leather) == T.nl + 1)
    assert(not m.pendingRecipe and not r.isCrafting and tes3.mobilePlayer.controlsDisabled == T.ctrl)
    local elapsed = tes3.findGlobal("gameHour").value - T.before
    assert(elapsed > 0.32)
    if not tes3ui.menuMode() then m:openCraftingMenu() end
    m.selectedRecipe = r
    m:craftItem{}
    assert(r.isCrafting)
    m:closeMenu()
    assert(not r.isCrafting and tes3.mobilePlayer.controlsDisabled == T.ctrl)
    return {elapsed = elapsed, leather = T.count(T.leather), materials = T.mats:getCount(), cancel = true}
end, 1.5)

check("022,055,056 permissions and mode", function(p)
    assert(T.count(T.leather) == T.nl + 1 and not T.m.pendingRecipe)
    T.cfg = require("CraftingFramework.config").persistent
    T.state = require("CraftingFramework.components.Positioner.state")
    function T.spawn(id, offset)
        return assert(tes3.createReference {
            cell = tes3.player.cell,
            object = id,
            position = tes3.getPlayerEyePosition() + tes3.getPlayerEyeVector() * (offset or 65),
            orientation = tes3vector3.new(0, 0, 0)
        })
    end
    local ref = T.spawn(T.hide)
    assert(ref.sceneNode)
    T.pos = ref
    T.old = ref.position:copy()
    local old = T.cfg.placementSetting
    tes3.setOwner {reference = ref, owner = "Fargoth"}
    assert(not cf.Positioner.startPositioning {target = ref, nonCrafted = true, placementSetting = "free"})
    assert(not T.state.blocksActivation() and old == T.cfg.placementSetting)
    tes3.setOwner {reference = ref, remove = true}
    ref.hasNoCollision = true
    T.handle = assert(cf.Positioner.startPositioning {
        target = ref,
        nonCrafted = true,
        placementSetting = "ground",
        maxSteepness = 0
    })
    assert(T.state.blocksActivation() and cf.Positioner.active == ref)
    assert(T.cfg.placementSetting == "align" and cf.Positioner.maxSteepness == 0)
    return {mode = T.cfg.placementSetting, slope = cf.Positioner.maxSteepness, active = true}
end, 0.3)

check("045,057 collision and stale handles", function(p)
    local r = T.pos
    assert(cf.Positioner.active == r)
    T.handle.endPlacement()
    assert(not cf.Positioner.active and r.hasNoCollision and r.position:distance(T.old) < 0.1)
    r.hasNoCollision = false
    local h = assert(cf.Positioner.startPositioning {target = r, nonCrafted = true, placementSetting = "wall"})
    T.handle.endPlacement()
    assert(cf.Positioner.handle == h and T.state.blocksActivation())
    cf.Positioner.endPlacement(false)
    assert(not r.hasNoCollision and not cf.Positioner.active)
    return {mode = T.cfg.placementSetting, done = true}
end)

check("005 save during placement", function(p)
    assert(not T.state.blocksActivation())
    local r = T.pos
    assert(cf.Positioner.startPositioning {target = r, nonCrafted = true, placementSetting = "free"})
    T.posId = r.id
    T.pos = nil
    assert(tes3.saveGame {file = T.save, name = "CF test - placement"})
    reload(T.save .. ".ess")
    return {saved = true, id = T.posId, active = cf.Positioner.active ~= nil}
end)

check("005 activation and nested item persistence", function(p)
    assert(not cf.Positioner.active and not T.state.blocksActivation() and
               not tes3.mobilePlayer.mouseLookDisabled)
    local a, b, x, y = T.bags()
    local _, src = cc.findItemStack {item = T.ring}
    assert(src == y)
    assert(T.checkStar())
    return {loaded = T.loads, storage = tostring(cc.audit())}
end)

check("024,037,060 storage radius, locks and ownership", function(p)
    local S = cf.MaterialStorage
    local box = T.spawn("crate_01")
    T.box = box
    local function has(radius, all, ignore)
        for _, r in ipairs(S.getNearbyMaterials {
            maxDistance = radius,
            searchAllContainers = all,
            ignoreNearbyContainers = ignore
        }) do if r.storedIn == box and r.item.id:lower() == T.alit then return true end end
        return false
    end
    T.add(T.alit, 3, box)
    assert(has(300, true) and not has(1, true) and not has(300, true, true), "radius/scope")
    local spec = S:new{id = "CFtest", isStorage = function(_, r) return r == T.box end}
    S.referenceManager:addReference(box)
    S.clearNearbyMaterialsCache()
    assert(has(300, false), "registered")
    tes3.lock {reference = box, level = 30}
    S.clearNearbyMaterialsCache()
    assert(not has(300, false), "locked")
    tes3.unlock {reference = box}
    tes3.setOwner {reference = box, owner = "Fargoth"}
    S.clearNearbyMaterialsCache()
    assert(not has(300, false), "owned")
    tes3.setOwner {reference = box, remove = true}
    S.clearNearbyMaterialsCache()
    assert(has(300, false), "accessible")
    return {stock = T.count(T.alit, box), registered = spec.id}
end)

check("021 static placement excludes containers", function(p)
    local target = tes3.getPlayerTarget()
    if not target then
        local hit = tes3.rayTest {
            position = tes3.getPlayerEyePosition(),
            direction = tes3.getPlayerEyeVector(),
            ignore = {p},
            maxDistance = tes3.getPlayerActivationDistance(),
            accurateSkinned = true
        }
        target = hit and hit.reference
    end
    assert(target == T.box and target.object.objectType == tes3.objectType.container,
           "Aim at the ordinary crate")
    local settings = require("CraftingFramework.config").mcm
    local old = settings.placementStaticsEnabled
    settings.placementStaticsEnabled = true
    local b = settings.placementHotkey
    assert(settings.placementHotkeyEnabled and
               not (b.isAltDown or b.isShiftDown or b.isControlDown or b.isSuperDown))
    local result = event.trigger("keyDown", {
        keyCode = b.keyCode,
        isShiftDown = false,
        isControlDown = false,
        isAltDown = false,
        isSuperDown = false
    })
    settings.placementStaticsEnabled = old
    assert(not result.block and not cf.Positioner.active, "static option incorrectly grabbed a container")
    return {excluded = target.baseObject.id}
end)

check("010,013,032,036 tool wear, salvage and skill progress", function(p)
    local id = "iron dagger"
    local weapon = T.add(id, 2)
    local broken = assert(tes3.addItemData {to = p, item = weapon})
    broken.condition = 0
    T.tool = cf.Tool:new{id = "cftest_knife", name = "Test blade", ids = {id}}
    local req = require("CraftingFramework.components.ToolRequirement"):new{
        tool = "cftest_knife",
        count = 1,
        conditionPerUse = 1
    }
    assert(req:hasTool() and req:use(), "tool")
    assert(broken.condition == 0)
    local _, working = T.tool:findUsable()
    assert(working and working.condition == weapon.maxCondition - 1, "wear")
    assert(tes3.mobilePlayer:equip{item = weapon, itemData = working})
    req.equipped = true
    assert(req:hasTool() and req:use() and working.condition == weapon.maxCondition - 2, "equip")
    local sk = tes3.skill.armorer
    local xp = tes3.mobilePlayer.skillProgress
    local prev, neighbor = xp[sk + 1], xp[sk + 2]
    local s = cf.SkillRequirement:new{skill = "armorer", requirement = 1, progress = 1}
    s:progressSkill()
    assert(xp[sk + 1] > prev and xp[sk + 2] == neighbor, "xp")
    T.broken = true
    broken.data.materialsUsed = {[T.hide] = 2}
    broken.data.materialRecovery = 100
    local n = T.count(T.hide)
    local total = T.count(id)
    event.trigger("equip", {reference = p, item = weapon, itemData = broken})
    T.button("MenuMessage_Button")
    assert(T.count(id) == total - 1 and T.count(T.hide) == n + 2, "salvage")
    return {armorer = xp[sk + 1], neighbor = xp[sk + 2], salvage = 2, condition = working.condition}
end)

check("002,003,027,050 overlapping stock and refunds", function(p)
    local m = cf.Material:new{id = "CFTeSt_Hides", name = "Mixed hides", ids = {T.alit, T.hide}}
    assert(cf.interop.getMaterials("cftest_HIDES") == m and m:itemIsMaterial(T.hide:upper()))
    cf.MaterialStorage.clearNearbyMaterialsCache()
    local specific = cf.Material.getMaterial(T.alit)
    local n = specific:getCount()
    local total = m:getCount()
    assert(total > n and n > 0)
    local Plan = require("CraftingFramework.components.MaterialPlan")
    local plan = assert(Plan.build({{material = m.id, count = total - n}, {material = T.alit, count = n}}))
    assert(not Plan.build({{material = m.id, count = total - n + 1}, {material = T.alit, count = n}}))
    local before = T.count(T.alit, T.box)
    local used = assert(plan:consume())
    assert(m:getCount() == 0)
    plan:refund()
    assert(m:getCount() == total and T.count(T.alit, T.box) == before)
    local r = cf.Recipe:new{
        id = "cftest_output",
        craftableId = "cftest_missing",
        materials = {{material = m.id, count = 1}},
        persist = false
    }
    assert(not r:craft{} and m:getCount() == total)
    T.lastSnapshot = assert(cf.MaterialStorage.getNearbyMaterialsCache())
    return {paid = used, after = m:getCount(), before = total}
end)

check("002 delayed payment setup", function(p)
    local id = "misc_com_bottle_03"
    assert(tes3.getObject(id) and T.count(id) == 0)
    assert(cf.MaterialStorage.getNearbyMaterialsCache() ~= T.lastSnapshot, "Previous menu snapshot did not expire")
    T.lastSnapshot = nil
    assert(cf.Material.getMaterial(id):getCount() == 0)
    T.add(id, 2)
    T.stockRecipe = cf.Recipe:new{
        id = "cf_test_stock",
        craftableId = "misc_com_bottle_04",
        persist = false,
        timeTaken = 0.5,
        materials = {{material = id, count = 2}}
    }
    T.stockOutput = T.count("misc_com_bottle_04")
    T.stockFailed = false
    assert(T.stockRecipe:craft{timePasses = true, onFailure = function() T.stockFailed = true end})
    assert(tes3.removeItem {reference = p, item = id, count = 1} == 1)
    return {started = true}
end, 1.75)

check("002 changed stock after waiting", function(p)
    assert(T.stockFailed and not T.stockRecipe.isCrafting)
    assert(T.count("misc_com_bottle_03") == 1 and T.count("misc_com_bottle_04") == T.stockOutput)
    assert(not tes3.mobilePlayer.controlsDisabled)
    return {debitPrevented = true}
end)

check("046 live HUD and placement", function(p)
    if tes3ui.menuMode() and tes3ui.getMenuOnTop().name == "MenuMap" then tes3ui.leaveMenuMode() end
    local Live = require("CraftingFramework.components.LiveCrafting.LiveCraftingMenu")
    local r = cf.Recipe:new{
        id = "cftest_live",
        craftableId = "misc_com_bottle_01",
        placedObject = "furn_ex_ashl_guarskin",
        uncarryable = true,
        persist = false,
        previewScale = 0.9,
        skillRequirements = {{skill = "armorer", requirement = 1}}
    }
    local l = Live:new(cf.MenuActivator.registeredMenuActivators[T.rack])
    T.live = l
    T.liver = r
    l.recipes = {r}
    l.doesTimePass = function() return false end
    l:open()
    assert(l.isActive and l.hud:isActive() and l.navigation.currentRecipe == r, "menu")
    l.hud:requirementsChanged(r)
    local old = tes3.mobilePlayer.armorer.current
    tes3.mobilePlayer.armorer.current = old + 1
    local changed = l.hud:requirementsChanged(r)
    tes3.mobilePlayer.armorer.current = old
    assert(changed, "hud")
    T.callback = false
    r.craftable.positionCallback = function() T.callback = true end
    l:craftCurrent()
    return {
        active = l.isActive,
        called = T.callback,
        id = r.craftable:getPlacedObjectId(),
        menu = Live.getActiveMenu() ~= nil
    }
end, 0.4)

check("025,033 callback and matched resumption", function(p)
    local Live = require("CraftingFramework.components.LiveCrafting.LiveCraftingMenu")
    local l = T.live
    assert(cf.Positioner.active and cf.Positioner.handle and not Live.getActiveMenu(), "pending")
    event.trigger("CraftingFramework:EndPlacement", {handle = {}})
    assert(not Live.getActiveMenu(), "unrelated")
    cf.Positioner.endPlacement(false)
    local ok = l.isActive and Live.getActiveMenu() == l
    if l.isActive then l:close() end
    assert(ok and T.callback, "resume")
    return {placementCallback = T.callback, liveResumed = ok, closed = Live.getActiveMenu() == nil}
end)

check("011 merchant enable and disable", function(p)
    local merchant
    for _, cell in pairs(tes3.getActiveCells()) do
        for ref in cell:iterateReferences(tes3.objectType.npc) do
            if ref ~= p and not ref.deleted then
                merchant = ref
                break
            end
        end
        if merchant then break end
    end
    assert(merchant)
    local enabled = false
    local m = cf.MerchantManager.new {
        modName = "CFTestMerchant",
        logger = assert(cf.Util.loggers.Util),
        containers = {
            {
                merchantId = merchant.baseObject.id,
                contents = {[T.hide] = 1},
                enabled = function() return enabled end
            }
        }
    }
    assert(m:getContainerData(merchant))
    m:processMerchant(merchant)
    m:processMerchant(merchant)
    assert(not m:getExistingContainer(merchant), "disabled")
    enabled = true
    m:processMerchant(merchant)
    local ref = assert(m:getExistingContainer(merchant), "enabled")
    assert(T.count(T.hide, ref) == 1, "stock")
    enabled = false
    m:processMerchant(merchant)
    m:processMerchant(merchant)
    local after = m:getExistingContainer(merchant)
    assert(not after or after.deleted, "removed")
    return {disabled = true, merchant = merchant.baseObject.id}
end)

check("008,059,061 world data and excess items", function(p)
    local ref = T.spawn(T.pack, 80)
    tes3.setOwner {reference = ref, owner = "Fargoth"}
    local b = assert(cc:new{reference = ref})
    assert(not b:replaceInWorld() and not ref.deleted, "owned")
    tes3.setOwner {reference = ref, remove = true}
    ref.data.cfTestMark = 34
    b:replaceInWorld()
    assert(b.reference ~= ref and b.reference.data.cfTestMark == 34, "world data")
    T.world = b.id
    local r = T.spawn(T.alit, 50)
    local d = r.itemData or tes3.addItemData {reference = r}
    d.count = 4
    local n = T.count(T.alit)
    local swapped
    cf.RefDropper:new{
        droppedObjectId = T.alit,
        replacerId = T.hide,
        returnExcess = false,
        onDrop = function(_, v) swapped = v.baseObject.id end
    }:drop(r)
    assert(
        swapped and swapped:lower() == T.hide and not r.deleted and r.itemData.count == 3 and T.count(T.alit) ==
            n, "drop")
    return {world = T.world, remaining = r.itemData.count}
end, 0.5)

check("007 copy, link audit and repair", function(p)
    local bag = T.makeBag()
    local ref = assert(bag:getContainerRef())
    T.add(T.hide, 2, ref)
    local copied = assert(bag.item:createCopy{})
    T.copy = copied.id:lower()
    local b = T.bag(T.copy)
    assert(b:getContainerRef() == ref and not bag:getContainerRef(), "owner")
    T.add(T.copy)
    assert(tes3.removeItem {item = bag.item, reference = p, count = 1} == 1)
    local maps = require("CraftingFramework.carryableContainers.config").persistent
    local key = assert(maps.miscCopyToContainerMapping[T.copy])
    maps.miscCopyToContainerMapping[T.copy] = nil
    local issues = cc.audit()
    assert(#issues > 0 and tostring(issues):find(key, 1, true) and not maps.miscCopyToContainerMapping[T.copy])
    assert(cc.repair(T.copy) and b:getContainerRef() == ref and T.count(T.hide, ref) == 2)
    assert(#cc.audit() == 0)
    return {found = #issues, copy = T.copy, after = tostring(cc.audit())}
end)

check("019,038 equipped instance and raw capacity", function(p)
    local bag = T.bag(T.copy)
    local ref = bag:getContainerRef()
    local id = "iron dagger"
    T.add(id, 2)
    local n = T.count(id)
    local moved = bag:transferPlayerToContainer{itemIds = {id}}
    assert(moved == n - 1 and T.count(id) == 1 and p.object:hasItemEquipped(tes3.getObject(id)),
           "spares " .. moved .. "/" .. n)
    local extra = math.floor((ref.object.capacity - ref.object.inventory:calculateWeight()) /
                                 tes3.getObject(T.alit).weight) + 1
    T.add(T.alit, extra)
    assert(bag:transferPlayerToContainer{itemIds = {T.alit}} == 0, "capacity")
    local gem = T.add(T.gem, 1, ref, "rat")
    T.add("apparatus_a_mortar_01", 1, ref)
    return {moved = moved, capacity = ref.object.capacity, gem = gem.name}
end)

check("018 mortar filter", function(p)
    function T.filter(filter, side)
        cf.InventorySelectMenu.open {title = "CF test", filter = filter, callback = function() end}
        local m = assert(tes3ui.findMenu("MenuInventorySelect"), "menu")
        local s = tes3ui.findMenu("CraftingFramework:InventorySelectMenu")
        assert((s ~= nil) == side, "sidebar " .. tostring(filter))
        assert(m:findChild("MenuInventorySelect_button_cancel"), "cancel"):triggerEvent("mouseClick")
    end
    T.filter("mortar", true)
    return {mortar = true}
end)

check("018,051 gem filter and player-only list", function(p)
    T.filter("soulGemFilled", true)
    T.filter(nil, true)
    T.filter(function(e) return e.item.id:lower() == T.star:lower() end, false)
    return {selection = true}
end)

check("043-045,054 controls and guide", function(p)
    local pos = cf.Positioner
    local settings = require("CraftingFramework.config").mcm
    local old = tes3.mobilePlayer.mouseLookDisabled
    tes3.mobilePlayer.mouseLookDisabled = true
    local r = T.spawn(T.hide)
    local h = assert(pos.startPositioning {target = r, nonCrafted = true, blockToggle = true})
    local E = require("CraftingFramework.components.Positioner.eventHandlers")
    local guide = assert(tes3ui.findHelpLayerMenu(pos.id_guide))
    local function scan(node, label)
        if node.text == label then return true end
        for _, child in ipairs(node.children) do if scan(child, label) then return true end end
        return false
    end
    assert(guide.visible and scan(guide, "Rotate") and not scan(guide, "Cycle Drop Mode"))
    local key = {keyCode = settings.keybindRotate.keyCode}
    E.createRotateKeyDownHandler(pos)(key)
    E.createRotateKeyUpHandler(pos)(key)
    assert(tes3.mobilePlayer.mouseLookDisabled)
    tes3.mobilePlayer.mouseLookDisabled = old
    assert(not cf.Util.isKeyPressed({keyCode = 46}, {keyCode = 46, isAltDown = true}))
    assert(cf.Util.isKeyPressed({keyCode = 46, isAltDown = true}, {keyCode = 46, isAltDown = true}))
    tes3.mobilePlayer.weaponReady = true
    return {guide = guide.visible, ready = tes3.mobilePlayer.weaponReady}
end, 0.4)

check("023,043 angled ray and weapon cleanup", function(p)
    assert(not cf.Positioner.active, "weapon")
    tes3.mobilePlayer.weaponReady = false
    local pl = require("CraftingFramework.components.Positioner.placement")
    local r = T.spawn(T.hide)
    local center = p.position + tes3vector3.new(0, 0, 360)
    local box = tes3.createReference {
        object = "crate_01",
        cell = p.cell,
        position = center,
        orientation = tes3vector3.new(0, 0, 0)
    }
    local bb = box.object.boundingBox
    local aim = center + (bb.min + bb.max) * 0.5
    local eye = aim + tes3vector3.new(140, -200, 0)
    local ray = pl.performRayTest(eye, (aim - eye):normalized(), 300, {p, r})
    assert(ray.hit and ray.reference == box, "test ray missed crate")
    local pos, norm = pl.applyWallPinning(aim, eye, 300, r, r.object.boundingBox.min, p, 0)
    local expected = math.max(math.abs(r.object.boundingBox.min.y), math.abs(r.object.boundingBox.max.y)) *
                         r.scale
    local depth = (pos - ray.position):dot(norm)
    assert(math.abs(depth - expected) < 0.01)
    return {actual = depth, expected = expected}
end)

check("049,058 normal preview and tooltip", function(p)
    local rack = cf.MenuActivator.registeredMenuActivators[T.rack]
    local m = require("CraftingFramework.components.CraftingMenu"):new(rack)
    local r = cf.Recipe.getRecipe("bushcraft:ashfall_leather_hide")
    m.recipes = {r}
    m.collapseByDefault = true
    m.previewYOffset = 7
    m:openCraftingMenu()
    m.selectedRecipe = r
    local old = r.craftable.previewScale
    r.craftable.previewScale = 1
    m:updatePreviewPane()
    local scale = m.previewPane.nifElement.sceneNode.scale
    r.craftable.previewScale = 2
    m:updatePreviewPane()
    local scale2 = m.previewPane.nifElement.sceneNode.scale
    local y = m.previewPane.previewBlock.childOffsetY
    r.craftable.previewScale = old
    local req = require("CraftingFramework.components.ToolRequirement"):new{tool = "cftest_knife"}
    m:createToolTooltip(req)
    local tip = tes3ui.findHelpLayerMenu("HelpMenu")
    m:closeMenu()
    assert(math.abs(scale2 - 2 * scale) < 0.001 and y == 7, "preview")
    assert(tip, "tool tooltip")
    return {scale = scale, scale2 = scale2, y = y, tip = tip ~= nil}
end)

check("014,020,026,028,048,053 API behavior and missing integrations", function(p)
    local rack = cf.MenuActivator.registeredMenuActivators[T.rack]
    local m = require("CraftingFramework.components.CraftingMenu"):new(
                  setmetatable({collapseByDefault = true}, {__index = rack}))
    assert(m.collapseCategories)
    local r = cf.Recipe:new{
        id = "cftest_explicit",
        craftable = {id = "iron dagger", craftedOnly = false},
        craftedOnly = true,
        persist = false,
        toolRequirements = {{tool = "cf_unknown"}, {tool = "cftest_knife", count = 200}}
    }
    assert(r.craftable.craftedOnly == false and not r:meetsToolRequirements(), "optional")
    assert(cf.Material.registeredMaterials.testmaterial == nil)
    local item = T.add("misc_com_bottle_02")
    local activator = cf.MenuActivator:new{id = item.id, type = "equip", name = "Test", blockEvent = false}
    local result = event.trigger("equip", {reference = p, item = item})
    assert(not result.block, "blocked")
    local unknown = cf.SkillRequirement:new{skill = "cf_uninstalled_skill", requirement = 10}
    local hud = require("CraftingFramework.components.LiveCrafting.LiveCraftingHUD"):new()
    r.skillRequirements = {unknown}
    r.toolRequirements = {}
    hud:createHUD()
    hud:updateRequirements(r, true)
    hud:destroyHUD()
    return {blocked = result.block == true, optional = true}
end)

check("030 MWSE dispatch for actors", function(p)
    local E = require("CraftingFramework.components.Positioner.eventHandlers")
    local npc
    for _, cell in pairs(tes3.getActiveCells()) do
        for ref in cell:iterateReferences(tes3.objectType.npc) do
            if ref ~= p and not ref.deleted then
                npc = ref
                break
            end
        end
        if npc then break end
    end
    assert(npc, "NPC")
    local r = T.spawn(T.hide)
    local h = assert(cf.Positioner.startPositioning {target = r, nonCrafted = true})
    local key = "CFTestActivation" .. tostring(T.loads)
    bridge.registerHook(key, E.createBlockActivationHandler())
    local a = event.trigger(key, {activator = p, target = r})
    local b = event.trigger(key, {activator = npc, target = r})
    h.endPlacement()
    assert(a.block and not b.block, "NPC activation blocked")
    return {player = a.block == true, npc = b.block == true}
end)

check("007 save copied pack", function(p)
    local copy = T.bag(T.copy)
    local ref = assert(copy:getContainerRef())
    assert(T.count(T.hide, ref) == 2)
    local old = cf.MaterialStorage.referenceManager
    old:removeReference(T.box)
    T.box = nil
    assert(#cc.audit() == 0)
    assert(tes3.saveGame {file = T.save, name = "CF test - copied storage"})
    reload(T.save .. ".ess")
    return {copy = T.copy}
end)

check("007,009,041 copied owner and Star after reload", function(p)
    local b = T.bag(T.copy)
    local ref = assert(b:getContainerRef())
    assert(T.count(T.hide, ref) == 2 and T.count(T.copy) == 1)
    assert(T.checkStar() and #cc.audit() == 0)
    assert(not cf.Positioner.active and not T.state.blocksActivation())
    return {copy = T.copy, link = ref.baseObject.id, tooltip = true, links = tostring(cc.audit())}
end)

check("052 delete a dropped pack before deferred replacement", function(p)
    local stale = T.spawn(T.pack, 70)
    local bag = assert(cc:new{reference = stale})
    assert(bag:replaceInWorld())
    local r = bag.reference
    T.staleId = bag.id
    r:disable()
    r:delete()
    return {id = T.staleId}
end)

check("052 stale drop never created storage", function(p)
    local b = T.bag(T.staleId)
    assert(not b:getContainerRef(), "deleted drop spawned storage")
    return {staleDropIgnored = true}
end)

local function start(base, slot)
    assert(bridge and not tes3.player and not (Agent and Agent.cfTest),
           "Start at the main menu in a new process")
    assert(base:match("^CFtest_%w+%.ess$") and slot:match("^CFprobe_%w+$"), "Use dedicated test slots")
    assert(lfs.attributes("Saves/" .. base) and not lfs.attributes("Saves/" .. slot .. ".ess"),
           "Missing test copy or occupied output")
    local cfg = require("Sophisticated Save System.config")
    Agent = Agent or {modules = {}, hooks = {}, questState = {}}
    Agent.cfTest = T
    T.base, T.save, T.running = base, slot, true
    for _, k in ipairs({
        "maxSaveCount", "saveOnCombatStart", "saveOnCombatEnd", "saveOnTimer", "saveOnCellChange"
    }) do
        T.sss[k] = cfg[k]
        cfg[k] = k == "maxSaveCount" and 0 or false
    end
    -- Block incidental quicksaves, autosaves and attempts to save over the test input.
    bridge.registerHook("save", function(e)
        if not T.running or e.filename:lower() ~= slot:lower() then return false end
    end)
    local function finish(reason)
        if not T.running then return end
        T.running = false
        T.error = reason
        for k, v in pairs(T.sss) do cfg[k] = v end
        mwse.log("[CF test] %d/%d complete. %s", #T.runs, #steps, reason or "PASS")
    end
    T.stop = finish
    local deadline, due = os.clock() + 180, 0
    bridge.registerHook("loaded", function(e)
        if not T.running then return end
        if not e.filename or e.filename:lower():gsub("%.ess$", "") ~= T.waiting then
            finish("Unexpected save loaded")
            return
        end
        T.waiting = nil
        T.loads = T.loads + 1
        due = os.clock() + 1.5
    end)
    bridge.registerHook("enterFrame", function()
        if not T.running then return end
        if os.clock() > deadline then
            return finish("Timed out waiting for " .. tostring(T.waiting or T.step))
        end
        if T.waiting or os.clock() < due then return end
        local step = steps[#T.runs + 1]
        if not step then return finish() end
        T.step = step.label
        mwse.log("[CF test] Running %s", step.label)
        local ok, result = xpcall(function() return step.run(assert(tes3.player)) end, debug.traceback)
        if not ok then return finish(result) end
        T.runs[#T.runs + 1] = {label = step.label, result = result}
        mwse.log("[CF test] Passed %s", step.label)
        due = os.clock() + step.delay
    end)
    T.total = #steps
    reload(base)
    return #steps
end

return start
