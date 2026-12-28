-- Run from Data Files with LuaJIT. Optional arguments select library and Data Files roots.
local lib, root = arg[1] or "MWSE/lib", arg[2] or "."
package.path = lib .. "/?/init.lua;" .. lib .. "/?.lua;MWSE/core/lib/?.lua;" .. package.path
local function clone(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k,v in pairs(value) do copy[k] = clone(v) end
    return copy
end
table.deepcopy = table.deepcopy or clone
local function copyMissing(t, defaults)
    for k,v in pairs(defaults) do
        if t[k] == nil then t[k] = v
        elseif type(t[k]) == "table" and type(v) == "table" then copyMissing(t[k], v) end
    end
end
local suite = require("unitwind").new{ highlight = false }
suite:start("Crafting Framework save isolation and recovery")
local function noop() end
local function fixture()
    local f = { objects = {}, refs = {}, world = {}, created = 0, activated = 0 }
    local logger = setmetatable({assert = function(_, c, msg) assert(c, msg) end}, {__index=function() return noop end})
    local handlers, modules = {}, {}
    local cell = {id = "test", iterateReferences = function(_, kind, disabled)
        assert(kind == 1 and disabled)
        local i = 0
        return function() i = i+1 return f.world[i] end
    end}
    local t = {
        scanCode = {}, objectType = {container = 1}, dataHandler = {nonDynamicData = {cells={cell}}},
        hasOwnershipAccess = function(e) return not e.target.denied end,
        getObject = function(id) return f.objects[id] end,
        getReference = function(id) return f.refs[id] end,
        makeSafeObjectHandle = function(ref) return {valid=function() return not ref.deleted end, getObject=function() return ref end} end,
        createObject = function()
            f.created = f.created+1
            return f.item("new"..f.created, 1)
        end,
        createReference = function(e) return f.storage(e.object.id) end,
        messageBox = noop,
    }
    local env = setmetatable({
        tes3=t, mwse={loadConfig=function(_,v) return v end, log=noop},
        tes3ui={findMenu=noop,findHelpLayerMenu=noop},
        timer={delayOneFrame=function(fn) fn() end},
        table=setmetatable({copymissing=copyMissing,copy=clone},{__index=table}),
        event={register=function(k,fn,opt)
            handlers[k] = handlers[k] or {}
            table.insert(handlers[k], {fn=fn, p=opt and opt.priority or 0})
        end},
    }, {__index=_G})
    function f.emit(k,e)
        local h = handlers[k] or {}
        table.sort(h,function(a,b) return a.p>b.p end)
        for _,v in ipairs(h) do v.fn(e or {}) end
    end
    env.event.trigger=f.emit
    modules["CraftingFramework.util.Util"]={createLogger=function() return logger end}
    modules["CraftingFramework.components.ReferenceManager"]={new=noop}
    for _,name in ipairs({"util.Async","util.PassTime","util.RefStack","components.Material","components.Craftable",
        "components.CustomRequirement","components.SkillRequirement","components.ToolRequirement","components.Positioner",
        "carryableContainers.components.ItemFilter"}) do modules["CraftingFramework."..name]={} end
    modules["mwse.common"]={}
    function env.require(name)
        if modules[name] then return modules[name] end
        local file = root.."/MWSE/mods/"..name:gsub("%.","/")
        local chunk = loadfile(file..".lua") or assert(loadfile(file.."/init.lua"))
        modules[name] = setfenv(chunk,env)() or true
        return modules[name]
    end
    function f.load(data)
        t.player = {data=data or {},tempData={},position={},cell=cell,object={inventory={}},
            activate=function(_,ref) f.activated=f.activated+1 f.opened=ref end}
        f.emit("loaded")
        return t.player.data
    end
    function f.item(id,kind)
        local o={id=id,name=id,weight=1,value=2,mesh="pack.nif",objectType=kind or 2,inventory={}}
        f.objects[id]=o
        return o
    end
    function f.storage(id)
        local o=f.item(id,1)
        local r={id=id.."00000000",baseObject=o,object=o,data={},cell=cell,persistent=true,
            disabled=true,enable=noop,disable=noop}
        f.refs[id]=r
        table.insert(f.world,r)
        return r
    end
    local function cf(name) return env.require("CraftingFramework."..name) end
    f.t=t
    f.cfg=cf("config").persistent
    f.cc=cf("carryableContainers.components.CarryableContainer")
    f.cc.recalculateEncumbrance=noop
    f.maps=cf("carryableContainers.config").persistent
    f.copies=cf("copiedObjects")
    f.cf=cf
    cf("copiedObjects.eventHandler")
    cf("carryableContainers.eventHandlers.carryableEvents")
    f.emit("initialized")
    f.item("pack")
    f.cc.register{itemId="pack"}
    f.load()
    function f.bag(id)
        return f.cc:new{item=f.objects[id] or f.item(id)}
    end
    function f.copy(source,id)
        f.emit("objectCreated",{copiedFrom=f.objects[source],object=f.item(id)})
        return f.bag(id)
    end
    function f.link(id,store)
        local r=f.storage(store)
        f.maps.miscCopyToBaseMapping[id]="pack"
        f.maps.miscCopyToContainerMapping[id]=store
        f.maps.containerToMiscCopyMapping[store]=id
        f.copies.persistCopy("pack",id)
        return f.bag(id),r
    end
    return f
end

local function test(name,fn)
    suite:test(name,function() fn(fixture()) end)
end
test("Fresh characters do not inherit recipes or placement mode",function(f)
    f.cfg.knownRecipes.foo=true
    f.cfg.placementSetting="snap"
    f.load()
    assert(not f.cfg.knownRecipes.foo and f.cfg.placementSetting=="align")
end)
test("Unlearning a default recipe affects only its owner",function(f)
    local r=setmetatable({id="test",knownByDefault=true},{__index=f.cf("components.Recipe")})
    r:unlearn()
    assert(not r:isKnown())
    local a=f.t.player.data
    f.load()
    assert(r:isKnown())
    f.load(a)
    assert(not r:isKnown())
    r:learn()
    assert(r:isKnown())
end)
test("Partial legacy saves keep settings and receive missing tables",function(f)
    f.load{craftingFramework={placementSetting="float",extra=false}}
    assert(f.cfg.placementSetting=="float" and f.cfg.extra==false and f.cfg.knownRecipes)
end)
test("Fresh container mappings do not share any tables",function(f)
    local first=f.t.player.data.carryableContainers
    f.load()
    for k,v in pairs(first) do assert(f.maps[k]~=v,k) end
end)
test("An earlier save keeps its filled pack after a leaked base association",function(f)
    local _,ref=f.link("copy","original")
    local old=clone(f.t.player.data)
    f.maps.miscCopyToContainerMapping.pack="missing"
    f.maps.containerToMiscCopyMapping.missing="pack"
    f.load(old)
    assert(f.bag("copy"):getContainerRef()==ref)
    assert(not f.maps.miscCopyToContainerMapping.pack)
end)
test("Load callbacks never transfer storage, even with legacy base mappings",function(f)
    local _,ref=f.link("copy","full")
    f.maps.miscCopyToContainerMapping.pack="other"
    f.maps.containerToMiscCopyMapping.other="pack"
    f.load(clone(f.t.player.data))
    assert(f.bag("copy"):getContainerRef()==ref)
    assert(f.maps.miscCopyToContainerMapping.pack=="other")
end)
test("Registration is per save and static registrations survive",function(f)
    f.copy("pack","first")
    assert(f.copies.getTrackedObjectData("first"))
    f.load()
    assert(not f.copies.getTrackedObjectData("first") and not f.bag("first") and f.bag("pack"))
end)
test("Magic Staves style one argument load callback gets the copy",function(f)
    local loaded
    f.copies.register{id="staff",onLoad=function(copy) loaded=copy end}
    f.item("staff")
    local copy=f.item("staff2")
    f.copies.persistCopy("staff","staff2")
    f.emit("loaded")
    assert(loaded==copy)
end)
test("A base item cannot create storage",function(f)
    assert(not f.bag("pack"):getCreateContainerRef() and f.created==0)
end)
test("Fresh storage carries an owner record",function(f)
    local c=f.copy("pack","copy")
    local ref=c:getCreateContainerRef()
    assert(ref and ref.data.carryableContainer.itemId=="copy" and ref.data.carryableContainer.baseId=="pack")
    assert(c:getCreateContainerRef()==ref and f.created==1)
end)
test("Enchanting transfers the existing reference and survives reload",function(f)
    local _,ref=f.link("copy","full")
    f.emit("loaded")
    local nextBag=f.copy("copy","enchanted")
    assert(nextBag:isCopy() and nextBag:getContainerRef()==ref)
    assert(ref.data.carryableContainer.itemId=="enchanted" and not f.maps.miscCopyToContainerMapping.copy)
    f.load(clone(f.t.player.data))
    assert(f.bag("enchanted"):getContainerRef()==ref and f.created==0)
end)
test("Mapping conflicts preserve both inventories",function(f)
    local a,ar=f.link("a","s1")
    local b,br=f.link("b","s2")
    f.cc.mapItemToContainer("a","s2")
    assert(a:getContainerRef()==ar and b:getContainerRef()==br)
end)
test("Missing references cannot reset stats, allocate storage or be crafted away",function(f)
    local bag,ref=f.link("lost","gone")
    ref.deleted=true
    f.refs.gone=nil
    bag.item.value=72
    bag:updateStats()
    assert(not bag:getCreateContainerRef() and bag.item.value==72 and f.created==0)
    assert(not f.cf("components.MaterialStorage").isValidStoredMaterial{item=bag.item})
    assert(f.maps.miscCopyToContainerMapping.lost=="gone")
end)
test("Previously linked copies with both mappings gone never receive replacement storage",function(f)
    local bag=f.link("lost","gone")
    f.maps.containerToMiscCopyMapping.gone=nil
    f.maps.miscCopyToContainerMapping.lost=nil
    assert(not bag:getCreateContainerRef() and f.created==0)
end)
test("A unique disabled reference remains available when the normal lookup fails",function(f)
    local bag,ref=f.link("copy","full")
    f.refs.full=nil
    assert(bag:getCreateContainerRef()==ref and bag:getContainerRef()==ref and f.created==0)
end)
test("Console audit distinguishes an empty save from verified storage",function(f)
    assert(tostring(f.cc.audit()):find("0 items checked",1,true))
    f.link("first","one")
    f.link("second","two")
    local report=f.cc.audit()
    assert(#report==0)
    assert(tostring(report):find("2 items checked, 2 verified links, 0 issues",1,true))
end)
test("Console audit shows broken links and preserves the full issue array",function(f)
    f.link("copy","47415042664914169")
    f.refs["47415042664914169"].deleted=true
    local report=f.cc.audit()
    local shown=tostring(report)
    assert(shown:find("1 item checked, 0 verified links, 2 issues",1,true))
    assert(#report==2 and shown:find(report[1],1,true) and shown:find(report[2],1,true))
    assert(shown:find("47415042664914169",1,true) and shown:find("MWSE.log",1,true))
end)
test("Console audit limits the preview without losing full inventories",function(f)
    for i=1,8 do
        local ref=f.storage(tostring(i))
        ref.object.inventory={{object=f.item(string.rep("a",500)),count=1}}
    end
    local report=f.cc.audit()
    assert(#report==8 and #report[1]>500)
    local shown=tostring(report)
    assert(#shown<1000 and shown:find("8 issues",1,true) and shown:find("MWSE.log",1,true))
end)
test("Audit is read only and repair restores an unambiguous reverse link",function(f)
    local bag,ref=f.link("copy","full")
    f.maps.miscCopyToContainerMapping.copy=nil
    assert(f.cc.audit() and not f.maps.miscCopyToContainerMapping.copy)
    assert(f.cc.repair("copy") and bag:getContainerRef()==ref)
end)
test("Duplicate claimants prevent repair and normal lookup",function(f)
    local bag=f.link("copy","full")
    f.maps.miscCopyToBaseMapping.other="pack"
    f.maps.miscCopyToContainerMapping.other="full"
    assert(not bag:getContainerRef() and not f.cc.repair("copy"))
end)
test("Orphan recovery requires unique, unclaimed storage",function(f)
    local _,ref=f.link("copy","full")
    ref.data.carryableContainer={itemId="copy",baseId="pack"}
    assert(not f.cc.openOrphan("full"))
    f.maps.miscCopyToContainerMapping.copy=nil
    f.maps.containerToMiscCopyMapping.full=nil
    assert(f.cc.openOrphan("full") and f.opened==ref)
    f.storage("full")
    assert(not f.cc.openOrphan("full") and f.activated==1)
end)
test("Legacy enchanted copies retain links even without a saved base field",function(f)
    f.link("copy","full")
    f.item("enchanted")
    f.copies.persistCopy("copy","enchanted")
    f.maps.miscCopyToContainerMapping.copy=nil
    f.maps.miscCopyToContainerMapping.enchanted="full"
    f.maps.containerToMiscCopyMapping.full="enchanted"
    f.load(clone(f.t.player.data))
    local bag=f.bag("enchanted")
    assert(bag:isCopy() and bag:getBaseId()=="pack")
    assert(bag:getContainerRef()==f.refs.full and not f.maps.miscCopyToContainerMapping.copy)
end)
test("An owner marker can recover missing links without guessing by mesh",function(f)
    local bag,ref=f.link("a","s1")
    ref.data.carryableContainer={itemId="a",baseId="pack"}
    f.maps.miscCopyToContainerMapping.a=nil
    f.maps.containerToMiscCopyMapping.s1=nil
    assert(f.cc.repair("a") and bag:getContainerRef()==ref)
end)
test("A mismatched owner marker blocks an otherwise reciprocal mapping",function(f)
    local bag,ref=f.link("a","s1")
    ref.data.carryableContainer={itemId="other",baseId="pack"}
    assert(not bag:getCreateContainerRef() and f.created==0 and not f.cc.repair("a"))
    assert(ref.data.carryableContainer.itemId=="other")
end)
test("A reverse link alone cannot displace an existing mapping",function(f)
    local bag=f.link("a","s1")
    f.storage("s2")
    f.maps.containerToMiscCopyMapping.s2="a"
    assert(not bag:getCreateContainerRef() and not f.cc.repair("a"))
    assert(f.maps.miscCopyToContainerMapping.a=="s1")
end)
test("Pending storage survives save and initializes once",function(f)
    f.copy("pack","copy")
    f.load(clone(f.t.player.data))
    local bag=f.bag("copy")
    local ref=bag:getCreateContainerRef()
    assert(ref and bag:getCreateContainerRef()==ref and f.created==1)
end)
test("Broken nested storage cannot hide other inventory or recurse forever",function(f)
    local good,ref=f.link("good","s1")
    local bad,gone=f.link("bad","s2")
    gone.deleted=true
    table.insert(f.t.player.object.inventory,{object=good.item,count=1})
    table.insert(ref.object.inventory,{object=bad.item,count=1})
    table.insert(ref.object.inventory,{object=good.item,count=1})
    local bags=f.cc.getCarryableContainersInInventory()
    assert(#bags==1 and bags[1].item==good.item)
end)
test("A disabled unmarked legacy orphan is available only for manual retrieval",function(f)
    local ref=f.storage("12345678912345678")
    assert(f.cc.openOrphan(ref.baseObject.id) and f.opened==ref)
    assert(not f.cc.openOrphan(12345678912345678))
    assert(not f.maps.containerToMiscCopyMapping[ref.baseObject.id])
end)
test("Deleted references and duplicate IDs cannot be recovered by scanning",function(f)
    local bag=f.link("a","s1")
    f.storage("s1")
    f.refs.s1=nil
    assert(not bag:getCreateContainerRef() and f.created==0 and not f.cc.repair("a"))
end)
test("Empty legacy links cannot block or transfer to new packs of the same type",function(f)
    local old=f.storage("1234")
    f.maps.containerToMiscCopyMapping["1234"]="pack"
    f.maps.miscCopyToContainerMapping.pack="1234"
    local copy=f.copy("pack","copy")
    local ref=copy:getCreateContainerRef()
    assert(ref and ref~=old and f.maps.miscCopyToContainerMapping.pack=="1234")
    assert(f.maps.containerToMiscCopyMapping["1234"]=="pack")
end)
test("Filled legacy base link allows explicit retrieval only",function(f)
    local old=f.storage("1234")
    table.insert(old.object.inventory,{object=f.item("gold"),count=5})
    f.maps.containerToMiscCopyMapping["1234"]="pack"
    assert(not f.bag("pack"):ensureAccessible())
    assert(f.cc.openOrphan("1234") and f.opened==old)
    assert(not f.maps.miscCopyToContainerMapping.pack and f.created==0)
end)
test("Load restores a surviving enchanted item even if the source object is gone",function(f)
    local _,ref=f.link("copy","full")
    f.emit("loaded")
    f.copy("copy","enchanted")
    f.objects.copy=nil
    f.load(clone(f.t.player.data))
    assert(f.copies.getTrackedObjectData("enchanted"))
    assert(f.copy("enchanted","again"):getContainerRef()==ref)
end)
test("Inventory open creates exactly one private copy despite a matching world item",function(f)
    local base=f.objects.pack
    local world={object=base, baseObject=base,cell=f.t.player.cell}
    f.refs.pack=world
    local stack={object=base,count=1}
    function f.t.player.object.inventory:findItemStack(item)
        if stack.object==item then return stack end
    end
    function base:createCopy() return f.copy("pack","fresh").item end
    f.t.removeItem=function(e)
        assert(e.item==stack.object)
        stack.object=nil
        return 1
    end
    f.t.addItem=function(e) stack.object=e.item return 1,e.item end
    local bag=f.bag("pack")
    assert(bag:openFromInventory() and stack.object==bag.item and bag:isCopy())
    assert(f.opened==bag:getContainerRef() and not f.maps.miscCopyToContainerMapping.pack)
    assert(bag:openFromInventory() and f.created==1 and f.activated==2)
    assert(world.object==base and not world.deleted)
end)
test("A blocked activation exemption is local and cleared even after an error",function(f)
    local container=f.cf("carryableContainers.components.Container")
    local ref=f.storage("test")
    f.t.player.activate=function(_,r)
        assert(container.isOpening(ref) and not container.isOpening({}))
        error("simulated activation error")
    end
    assert(not pcall(container.open,ref))
    assert(not container.isOpening(ref))
end)
test("Recovery rejects plugin chests even if stale data points at one",function(f)
    local bag,ref=f.link("copy","chest")
    ref.baseObject.sourceMod="Morrowind.esm"
    assert(not bag:getCreateContainerRef() and not f.cc.repair("copy"))
    assert(not ref.data.carryableContainer and f.created==0)
end)
test("CF-041 legacy copy registration hooks restore without moving storage",function(f)
    local count=0
    f.cc.register{itemId="pack",onCopyCreated=function(_,e)
        assert(e.copy.id=="copy")
        count=count+1
    end}
    f.copy("pack","copy")
    assert(count==1)
    local _,ref=f.link("copy","full")
    f.load(clone(f.t.player.data))
    assert(count==2 and f.bag("copy"):getContainerRef()==ref)
end)
local passed=suite.totalTests>0 and suite.testsFailed==0
suite:finish()
assert(passed,"Storage regression tests failed")
