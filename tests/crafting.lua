local lib, root = arg[1] or "MWSE/lib", arg[2] or "."
package.path = lib .. "/?/init.lua;" .. lib .. "/?.lua;MWSE/core/lib/?.lua;" .. package.path
local function clone(x)
    if type(x) ~= "table" then return x end
    local t = {}
    for k,v in pairs(x) do t[k]=clone(v) end
    return t
end
table.deepcopy = table.deepcopy or clone
local suite = require("unitwind").new{highlight=false}
suite:start("CF crafting and integration regressions")
local function noop() end
local function copy(src, t)
    t = t or {}
    for k,v in pairs(src) do t[k]=v end
    return t
end
local function fixture()
    local f = { output=0, paid=0, xp=0, stock=2, labels={}, events={}, queue={}, hour={value=10} }
    local logger=setmetatable({assert=function(_,ok,msg) assert(ok,msg) end},{__index=function() return noop end})
    local function identity(x) return x end
    local function enum() return setmetatable({}, {__index=function(_,k) return k end}) end
    local inventory = {contains=function() return true end}
    local tes3={
        player={object={inventory=inventory}, data={},tempData={}},worldController={flagMenuMode=true},
        mobilePlayer={controlsDisabled=false,magicDisabled=true,jumpingDisabled=false,attackDisabled=false,mouseLookDisabled=false},
        scanCode=enum(),keyCode=enum(),event=enum(),gmst=enum(),objectType=enum(),palette=enum(),
        getObject=function(id) if id~="missing" then return {id=id,name=id,objectType="miscItem"} end end,
        addItem=function(e) f.output=f.output+(e.count or 1) return e.count or 1 end,
        messageBox=noop,playSound=noop,runLegacyScript=noop,fadeIn=function() f.faded=true end,fadeOut=noop,
        findGlobal=function() return f.hour end,findGMST=function()return {value=1}end,
        getItemCount=function() return 1 end,
    }
    local function node()
        return {createBlock=node,createLabel=function(_,params) table.insert(f.labels,params.text) return {} end,
            createImage=node,createThinBorder=node,destroyChildren=noop,updateLayout=noop}
    end
    local env=setmetatable({
        tes3=tes3,tes3ui={registerID=identity,getPalette=identity,forcePlayerInventoryUpdate=noop,createTooltipMenu=function() f.tooltip=true return node() end,
            showMessageMenu=function(m) f.confirm=m.buttons[1].callback end,findMenu=noop},
        tes3matrix33={new=node},include=noop,math=setmetatable({clamp=function(x,a,b)return math.max(a,math.min(x,b))end},{__index=math}),
        table=setmetatable({copy=copy},{__index=table}),mwse={loadConfig=function(_,d)return d end},
        event={
            register=function(k,fn) f.events[k]=fn end,
            unregister=function(k,fn) if f.events[k]==fn then f.events[k]=nil end end,
            trigger=function(k,e) if f.events[k] then return f.events[k](e) end end,
        },
        timer={real=1,start=function(request)
            request.cancel=function(t)t.stopped=true end
            table.insert(f.queue,request)
            return request
        end,delayOneFrame=function(fn) fn() end}
    },{__index=_G})
    function f.tick()
        local t=assert(table.remove(f.queue,1),"no timer")
        if not t.stopped then for i=1,(t.iterations or 1) do t.callback() end end
        return t
    end
    function f.drain() while #f.queue>0 do f.tick() end end
    local mat={hasValidIngredient=function()return true end, checkHasIngredient=function()return f.stock>=2 end,
        use=function()f.paid=math.min(2,f.stock) return {hide=f.paid}end}
    local plan={}
    function plan:consume()
        if f.stock<2 then return nil,"out of stock" end
        return mat:use()
    end
    function plan:refund() f.paid=0 end
    local mods={
        logger={new=function()return logger end},
        Material={getMaterial=function()return mat end,registeredMaterials={hide=mat}},
        MaterialPlan={build=function() if f.stock>=2 then return plan end return nil,"missing" end},
        TileDropper={register=function(d)f.drop=d end},
        MaterialStorage={clearNearbyMaterialsCache=noop},
        config={mcm={},persistent={knownRecipes={}}},
    }
    function env.require(name) return mods[name:match("[^.]+$")] or {} end
    function f.load(path)
        local chunk=assert(loadfile(root.."/MWSE/mods/CraftingFramework/"..path..".lua"))
        local result=setfenv(chunk,env)()
        mods[path:match("[^/]+$")]=result
        return result
    end
    f.node,f.env,f.mods,f.t=node,env,mods,tes3
    local util=f.load("util/Util")
    util.validate=noop
    util.convertListTypes=identity
    f.load("util/Async")
    f.pass=f.load("util/PassTime")
    f.c=f.load("components/Craftable")
    f.R=f.load("components/Recipe")
    local output=setmetatable({id="result",playCraftingSound=noop},{__index=f.c})
    f.r=setmetatable({id="test",craftable=output,knownByDefault=true,materials={{material="hide",count=2}},
        toolRequirements={},customRequirements={},timeTaken=0.5,skillRequirements={{requirement=1,check=function()return true end,
        progressSkill=function()f.xp=f.xp+1 end}}},{__index=f.R})
    return f
end
local function test(name,fn)
    suite:test(name,function() fn(fixture()) end)
end

test("CF-002 stock disappears during crafting",function(f)
    f.r:craft{timePasses=true}
    f.stock=1
    f.drain()
    assert(f.output==0 and f.xp==0 and f.paid==0 and not f.r.isCrafting)
end)
test("CF-003 missing output costs nothing",function(f)
    f.r.craftable.id="missing"
    pcall(function() f.r:craft{} end)
    assert(f.paid==0 and f.xp==0 and f.output==0)
end)
test("CF-003 noResult callbacks remain supported",function(f)
    f.r.craftable.id="missing"
    f.r.craftable.noResult=true
    local done
    f.r.craftable.craftCallback=function()done=true end
    f.r:craft{}
    assert(f.paid==2 and done and f.xp==1)
end)
test("CF-004 callback errors cannot strand controls",function(f)
    f.r:craft{timePasses=true,afterCallback=function()error("callback failure") end}
    assert(f.t.mobilePlayer.controlsDisabled)
    pcall(f.drain)
    assert(not f.t.mobilePlayer.controlsDisabled and f.t.mobilePlayer.magicDisabled and not f.r.isCrafting)
end)
for _,timed in ipairs({true,false}) do
    test("CF-004 callback errors release the "..(timed and "timed" or "instant").." menu",function(f)
        local menu=f.load("components/CraftingMenu"):new{}
        menu.selectedRecipe=f.r
        menu.doesTimePass=function()return timed end
        menu.updateMenu=noop
        f.r.craftable.craftCallback=function() error("mod callback failure") end
        local ok,err=pcall(function() menu:craftItem{} f.drain() end)
        assert(not ok and tostring(err):find("mod callback failure"))
        assert(not menu.pendingRecipe and not f.r.isCrafting and not f.t.mobilePlayer.controlsDisabled)
        assert(f.paid==2 and f.output==1)
    end)
end
test("CF-004 load stops time, callbacks and grants",function(f)
    f.r:craft{timePasses=true}
    f.env.event.trigger("load",{})
    f.drain()
    assert(not f.r.isCrafting and not f.t.mobilePlayer.controlsDisabled and f.output==0 and f.hour.value==10)
end)
test("CF-004 concurrent timed craft cannot overwrite control snapshot",function(f)
    f.r:craft{timePasses=true}
    f.r:craft{timePasses=true}
    f.drain()
    assert(f.output==1 and f.t.mobilePlayer.magicDisabled)
end)
test("CF-029 fractional duration advances the exact number of hours",function(f)
    f.pass.new{duration=0.25,hoursPassed=0.5}:run()
    local t=f.tick()
    assert(t.iterations%1==0 and math.abs(f.hour.value-10.5)<0.00001)
end)
test("CF-031 completion follows the fade-in wait",function(f)
    f.r:craft{timePasses=true}
    f.tick()
    f.tick()
    assert(f.faded and f.output==0)
    f.drain()
    assert(f.output==1 and f.paid==2 and f.xp==1 and f.t.mobilePlayer.magicDisabled)
end)
test("CF-014 missing tool registration does not bypass later requirements",function(f)
    f.r.toolRequirements={{},{tool={},hasTool=function()return false end}}
    assert(not f.r:meetsToolRequirements())
end)
test("CF-026 explicit false survives inherited craftable fields",function(f)
    f.c.new=function(_,data)return data end
    local r=f.R:new{id="example",craftable={id="result",craftedOnly=false},craftedOnly=true}
    assert(r.craftable.craftedOnly==false)
end)
test("CF-062 closing an interrupted menu cancels the scheduled craft",function(f)
    local menu=f.load("components/CraftingMenu"):new{}
    menu.selectedRecipe=f.r
    menu.doesTimePass=function()return true end
    menu.updateMenu=noop
    f.env.tes3ui.findMenu=function()return {destroy=noop}end
    f.env.tes3ui.leaveMenuMode=noop
    menu:craftItem{}
    menu:closeMenu()
    f.drain()
    assert(f.paid==0 and f.output==0 and not f.r.isCrafting)
end)
local function charge(f, reusable, consume, roll)
    f.load("tileDrops/recharge")
    f.messages={}
    f.t.messageBox=function(fmt,...)
        table.insert(f.messages,string.format(fmt,...))
    end
    f.t.findGMST=function(id)
        if id=="sNotifyMessage51" then return {value="The %s has been used up."} end
        return {value=1}
    end
    f.t.mobilePlayer.luck={current=5}
    f.t.mobilePlayer.intelligence={current=5}
    f.t.mobilePlayer.fatigue={current=1,base=1}
    f.t.mobilePlayer.enchant={current=50}
    f.env.math.random=function() return roll end
    local target={item={id="sword",name="Sword",enchantment={maxCharge=100}},itemData={charge=5}}
    local gem={item={name="gem",id=reusable and "Misc_SoulGem_Azura" or "gem"},itemData={soul={soul=100},data={},tempData={}}}
    f.attached=gem.itemData
    f.t.removeItemData=function(e)
        assert(reusable and e.from==f.t.player and e.item==gem.item and e.itemData==f.attached)
        assert(e.force and f.attached.soul and e.updateGUI~=false)
        if consume==0 then return false end
        f.attached=nil
        return true
    end
    f.removed=0
    f.t.removeItem=function(e)
        assert(e.item==gem.item and e.itemData==gem.itemData and e.reference==f.t.player)
        f.removed=f.removed+1
        return consume
    end
    f.drop.onDrop{reference=f.t.player,target=target,held=gem}
    return target,gem
end
for _,roll in ipairs({10,95}) do
    test("CF-009 Azura's Star stays in inventory after roll "..roll,function(f)
        local target=charge(f,true,1,roll)
        assert(#f.messages==0)
        f.confirm()
        -- Vanilla's tooltip dereferences an attached null soul. The empty
        -- Star must be a plain inventory item after either roll.
        assert(f.attached==nil and f.removed==0 and f.output==0)
        assert((target.itemData.charge>5)==(roll==10))
        if roll==95 then
            assert(#f.messages==1 and f.messages[1]=="Recharge failed.")
        else
            assert(#f.messages==0)
        end
    end)
    test("Disposable gem is consumed exactly once after roll "..roll,function(f)
        local target=charge(f,false,1,roll)
        f.confirm()
        assert(f.removed==1 and (target.itemData.charge>5)==(roll==10))
        local prefix=roll==95 and "Recharge failed. " or ""
        assert(#f.messages==1 and f.messages[1]==prefix.."The gem has been used up.")
    end)
end
test("CF-009 refused Star data removal keeps the soul and grants no charge",function(f)
    local target=charge(f,true,0,10)
    f.confirm()
    assert(f.attached.soul and f.removed==0 and target.itemData.charge==5)
end)
test("CF-009 a Star with other mod data cannot lose it during recharge",function(f)
    local target=charge(f,true,1,10)
    f.attached.data.custom=true
    f.confirm()
    assert(f.attached.data.custom and f.attached.soul and target.itemData.charge==5)
end)
test("CF-009 a Star with ownership or temporary data stays intact",function(f)
    local target=charge(f,true,1,10)
    f.attached.owner={}
    f.confirm()
    assert(f.attached and f.attached.soul and target.itemData.charge==5)
    f.attached.owner=nil
    f.attached.tempData.marker=true
    f.confirm()
    assert(f.attached and f.attached.soul and target.itemData.charge==5)
end)
test("CF-009 a stale Star cannot spend another soul",function(f)
    local target,gem=charge(f,true,1,10)
    f.t.player.object.inventory.contains=function(_,item) return item~=gem.item end
    f.confirm()
    assert(f.attached.soul and f.removed==0 and target.itemData.charge==5)
end)
test("CF-042 failed soul gem debit cannot recharge",function(f)
    local target=charge(f,false,0,10)
    f.confirm()
    assert(target.itemData.charge==5 and #f.messages==0)
end)
test("CF-042 stale target does not consume a gem",function(f)
    local target=charge(f,false,1,10)
    f.t.player.object.inventory.contains=function(_,item) return item~=target.item end
    f.confirm()
    assert(f.removed==0 and target.itemData.charge==5)
end)
local function salvage(f,actor,removed)
    f.load("components/RecoverMaterials")
    f.c.recoverMaterials=function()f.output=f.output+1 end
    f.c.playDeconstructionSound=noop
    f.t.removeItem=function() return removed end
    f.env.event.trigger("equip",{reference=actor,item={name="axe"},itemData={condition=0,data={materialsUsed={hide=1}}}})
end
test("CF-032 no salvage prompt for NPCs",function(f)
    salvage(f,{},1)
    assert(not f.confirm)
end)
test("CF-032 failed salvage debit grants nothing",function(f)
    salvage(f,f.t.player,0)
    f.confirm()
    assert(f.output==0)
end)
test("CF-032 successful salvage pays once",function(f)
    salvage(f,f.t.player,1)
    f.confirm()
    assert(f.output==1)
end)
test("CF-011 disabled merchants stay empty across repeated processing",function(f)
    local m=f.load("components/MerchantManager")
    local merchant=setmetatable({logger={debug=noop},getContainerData=function()return{}end,
        getExistingContainer=noop,enabledForMerchant=function()return false end,
        createContainer=function()f.output=f.output+1 return {}end,populateContainer=noop},{__index=m})
    merchant:processMerchant({})
    merchant:processMerchant({})
    assert(f.output==0)
end)
test("CF-025 placed ID receives position callback",function(f)
    f.load("components/CraftingEvents")
    f.c.craftablesIdexedByPlacedObject.placed={positionCallback=function() f.output=1 end}
    f.env.event.trigger("CraftingFramework:EndPlacement",{reference={baseObject={id="Placed"}}})
    assert(f.output==1)
end)
test("CF-028 optional equip blocking",function(f)
    local activator=f.load("components/MenuActivator")
    local a={type="equip",id="station",blockEvent=false,openMenu=function()f.output=f.output+1 end}
    activator.registerEvents(a)
    assert(f.env.event.trigger("equip",{item={id="station"},reference=f.t.player})==nil and f.output==1)
    a.blockEvent=true
    assert(f.env.event.trigger("equip",{item={id="station"},reference=f.t.player})==false)
end)
test("CF-053 disabled fixture never registers content",function(f)
    f.env.include=function()return {new=function() return {start=noop,test=noop,finish=noop} end}end
    f.mods.Material.new=function()f.output=1 end
    f.mods.Tool={new=f.mods.Material.new}
    f.load("test/components/recipe")
    assert(f.output==0)
end)
test("CF-059 unreturned excess stays in world",function(f)
    f.load("util/RefStack")
    local swap=f.load("components/RefDropper"):new{droppedObjectId="bag",replacerId="other",returnExcess=false}
    f.env.require=(function(old) return function(name)
        if name=="logging.logger" then error("No mod folder for a console caller") end
        return old(name)
    end end)(f.env.require)
    local vec={copy=noop}
    local ref={object={},attachments={variables={count=3}},position=vec,orientation=vec,delete=function(self) self.deleted=true end}
    f.t.createReference=function()return {}end
    swap:drop(ref)
    assert(not ref.deleted and ref.attachments.variables.count==2 and f.output==0)
end)
test("CF-066 and CF-027 legacy interop resolves mixed case keys",function(f)
    local api=f.load("interop")
    f.R.registeredRecipes.example=f.r
    assert(api.getRecipe("ExAmPle")==f.r and api.getMaterials("HiDE"))
end)
test("CF-012 intermediate recipes require knowledge",function(f)
    local m=f.load("components/CraftingMenu"):new{recipes={f.r}}
    f.r.knownByDefault=false
    f.r.craftable.getName=function()return "test"end
    assert(not m:getRecipeForMaterial{getName=f.r.craftable.getName,itemIsMaterial=function()return true end})
end)
test("CF-047 search treats pattern characters literally",function(f)
    local m=f.load("components/CraftingMenu"):new{}
    f.r.craftable.getName=function()return "[50%] Bag" end
    for _,text in ipairs({"[","%","Bag"}) do m.searchText=text assert(m:recipeMatchesSearch(f.r)) end
    m.searchText=".*"
    assert(not m:recipeMatchesSearch(f.r))
end)
test("CF-048 category default honored",function(f)
    local m=f.load("components/CraftingMenu"):new{collapseByDefault=true}
    assert(m.collapseCategories)
end)
test("CF-049 dictionary tool IDs show a tooltip",function(f)
    local m=f.load("components/CraftingMenu"):new{}
    f.t.getObject=noop
    local tool={ids={hammer=true},getToolIds=function(self)return self.ids end}
    m:createToolTooltip{tool=tool}
    assert(f.tooltip)
end)
test("CF-058 author preview overrides reach the pane",function(f)
    local seen
    f.mods.PreviewPane={new=function(_,args)seen=args return {create=noop,updatePreview=function(_,d)seen.data=d end} end}
    local m=f.load("components/CraftingMenu"):new{previewYOffset=-123,previewHeight=300}
    m:createPreviewPane(f.node())
    m.selectedRecipe=f.r
    f.r.craftable.previewScale=1.75
    m:updatePreviewPane()
    assert(seen.yOffset==177 and seen.data.previewScale==1.75)
end)
test("CF-020 mixed skill availability does not break HUD",function(f)
    local hud=f.load("components/LiveCrafting/LiveCraftingHUD"):new()
    hud.requirementsBlock=f.node()
    f.r.materials={}
    f.r.skillRequirements={{getCurrent=function()return 12 end,requirement=15,getSkillName=function()return "Block" end,check=noop},
        {getCurrent=noop,check=noop,getSkillName=noop,requirement=10}}
    hud:updateRequirements(f.r)
    assert(table.concat(f.labels):find("Block"))
end)
test("CF-046 skill and hidden requirement changes refresh the HUD",function(f)
    local hud=f.load("components/LiveCrafting/LiveCraftingHUD"):new()
    local value,allowed=10,true
    f.r.skillRequirements={{getCurrent=function()return value end,check=function()return true end}}
    f.r.customRequirements={{showInMenu=false,check=function()return allowed end}}
    assert(hud:requirementsChanged(f.r) and not hud:requirementsChanged(f.r))
    value=11
    assert(hud:requirementsChanged(f.r))
    allowed=false
    assert(hud:requirementsChanged(f.r))
end)
local function liveMenu(f,handle)
    local m=f.load("components/LiveCrafting/LiveCraftingMenu"):new{id="test"}
    m.navigation={currentRecipe=f.r}
    m.isActive=true
    m.suspend=noop
    m.reopen=function() f.output=f.output+1 end
    f.r.craft=function(_,e) if e.onPlacementStarted then e.onPlacementStarted(handle) end end
    m:craftCurrent()
    return m
end
test("CF-033 only the matching placement can reopen a menu",function(f)
    local h={}
    liveMenu(f,h)
    f.env.event.trigger("CraftingFramework:EndPlacement",{handle={}})
    assert(f.output==0)
    f.env.event.trigger("CraftingFramework:EndPlacement",{handle=h})
    assert(f.output==1)
end)
test("CF-033 rejected placement restores immediately and leaves no listener",function(f)
    liveMenu(f,nil)
    assert(f.output==1 and not f.events["CraftingFramework:EndPlacement"])
end)
test("An opted-in nearby tool appears in the standard tooltip and is rechecked on completion", function(f)
    local ids = function(t)
        local keys = {}
        for key in pairs(t) do keys[#keys + 1] = key end
        return keys
    end
    f.env.table.keys, f.env.table.size = ids, function(t) return #ids(t) end
    f.mods.MaterialStorage.defaultSearchDistance = 1000
    local Tool = f.load("components/Tool")
    local Requirement = f.load("components/ToolRequirement")
    local hammer = { id = "hammer", name = "Hammer", icon = "", objectType = "miscItem", maxCondition = 100 }
    local unrelated = { id = "saw", objectType = "miscItem" }
    local previousGet = f.t.getObject
    f.t.getObject = function(id) if id == hammer.id then return hammer end return previousGet(id) end
    local held
    f.t.player.object.inventory = setmetatable({}, { __index = {
        findItemStack = function(_, obj) if obj == hammer then return held end end,
    } })
    f.t.getItemCount = function() return held and held.count or 0 end
    local cell, room = { isInterior = true }, { isInterior = true }
    local scans = 0
    local refs = {}
    cell.iterateReferences = function(_, type, disabled)
        assert(type == hammer.objectType and disabled == false)
        scans = scans + 1
        local i = 0
        return function() i = i + 1 return refs[i] end
    end
    room.iterateReferences = function() error("Scanned a different interior") end
    f.t.player.cell = cell
    f.t.player.position = { distance = function(_, d) return d end }
    f.t.getActiveCells = function() return { cell, room } end
    f.t.hasOwnershipAccess = function(e) return not e.target.owned end
    local function world(object, distance)
        return { baseObject = object, cell = cell, position = distance, sceneNode = {}, stackSize = 1 }
    end
    local good, far, owned, disabled, broken = world(hammer, 300), world(hammer, 1001),
        world(hammer, 100), world(hammer, 200), world(hammer, 250)
    owned.owned, disabled.disabled, broken.itemData = true, true, { condition = 0 }
    refs = { world(unrelated, 10), far, owned, disabled, broken, good }
    Tool:new{ id = "hammer", name = "Hammer", ids = { "hammer" } }
    local req = Requirement:new{ tool = "hammer", allowNearby = true }
    assert(req:hasTool() and req:getNearbyToolCount(hammer) == 1)
    assert(not Requirement:new{ tool = "hammer" }:hasTool())
    assert(not Requirement:new{ tool = "hammer", allowNearby = true, equipped = true }:hasTool())
    assert(not Requirement:new{ tool = "hammer", allowNearby = true, conditionPerUse = 1 }:hasTool())
    Tool:new{ id = "predicate", requirement = function(stack) return stack.object == hammer end }
    assert(not Requirement:new{ tool = "predicate", allowNearby = true }:hasTool())

    local menu = f.load("components/CraftingMenu"):new{}
    menu:createToolTooltip(req)
    assert(f.labels[#f.labels] == "Hammer (0 carried, 1 nearby)")
    held = { count = 1, object = hammer }
    local previousScans = scans
    assert(req:hasTool() and scans == previousScans)
    assert(Requirement:new{ tool = "hammer", allowNearby = true, count = 2 }:hasTool())
    held = nil

    f.r.toolRequirements = { req }
    f.r:craft{ timePasses = true }
    good.deleted = true
    f.drain()
    assert(f.output == 0 and f.paid == 0)
    good.deleted = false
    f.r:craft{ timePasses = true }
    f.env.event.trigger("load", {})
    f.drain()
    assert(f.output == 0 and f.paid == 0)
    f.r:craft{ timePasses = true }
    f.drain()
    assert(f.output == 1 and f.paid == 2 and good.stackSize == 1 and good.itemData == nil)
end)

local passed=suite.totalTests>0 and suite.testsFailed==0
suite:finish()
assert(passed,"Crafting Framework regression tests failed")
