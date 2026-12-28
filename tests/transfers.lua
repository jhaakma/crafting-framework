-- Standalone LuaJIT tests. Pass the UnitWind directory and Data Files root.
local lib, root = arg[1] or "MWSE/lib", arg[2] or "."
package.path = lib .. "/?/init.lua;" .. lib .. "/?.lua;MWSE/core/lib/?.lua;" .. package.path
local function clone(t)
    if type(t) ~= "table" then return t end
    local result = {}
    for k,v in pairs(t) do result[k] = clone(v) end
    return result
end
table.deepcopy = table.deepcopy or clone
local suite = require("unitwind").new{highlight = false}
suite:start("Container transfers and item selection")
local function noop() end
local function fixture()
    local f = {items={}, stores={}, equipped={}, messages={}, sounds=0, errors=0}
    local prefix = "CraftingFramework.carryableContainers."
    local cfg = {
        registeredContainers={pack={}}, registeredCopies={}, registeredItemFilters={},
        persistent={miscCopyToBaseMapping={}, miscCopyToContainerMapping={}, containerToMiscCopyMapping={}},
    }
    function cfg.getCopyBase(id) return cfg.persistent.miscCopyToBaseMapping[id] end
    local function resolve(id)
        if f.broken == id then return nil, "missing or invalid reference" end
        return f.stores[id]
    end
    local logger = setmetatable({
        error=function() f.errors=f.errors+1 end,
        assert=function(_, cond, msg) assert(cond, msg) end,
    }, {__index=function() return noop end})
    local modules = {
        ["CraftingFramework.util.Util"] = {createLogger=function() return logger end},
        ["CraftingFramework.util.RefStack"] = {},
        ["CraftingFramework.copiedObjects"] = {},
        ["CraftingFramework.components.Positioner"] = {},
        ["mwse.common"] = {},
        [prefix.."config"] = cfg,
        [prefix.."storage"] = {resolve=resolve},
        [prefix.."recovery"] = {ensure=function(id) return f.broken ~= id, resolve(id) end},
    }
    local function inventory()
        return setmetatable({}, {__index={
            calculateWeight=function(inv)
                local w=0
                for _,s in ipairs(inv) do w=w+s.count*s.object.weight end
                return w
            end,
            findItemStack=function(inv,item,data)
                for _,s in ipairs(inv) do
                    if s.object==item then
                        if not data then return s end
                        for _,d in ipairs(s.variables or {}) do if d==data then return s end end
                    end
                end
            end,
            contains=function(inv,item,data) return inv:findItemStack(item,data)~=nil end,
        }})
    end
    local function reference(id,kind)
        local o={inventory=inventory(),id=id,name=id,capacity=100,objectType=kind}
        function o:hasItemEquipped(item,data)
            return f.equipped[item]~=nil and (not data or f.equipped[item]==data)
        end
        return {id=id,object=o,baseObject=o,data={},tempData={}}
    end
    function f.item(id,weight)
        local item={id=id,weight=weight or 1,value=2,icon=id..".dds",objectType=3}
        f.items[id]=item
        return item
    end
    function f.stock(ref,item,count,data)
        local stack={object=item,count=count or 1,variables=data}
        table.insert(ref.object.inventory,stack)
        return stack
    end
    local function move(e)
        if f.refused then return 0 end
        local inv=(e.reference or e.from).object.inventory
        local item=type(e.item)=="string" and f.items[e.item] or e.item
        local s=inv:findItemStack(item,e.itemData)
        if not s then return 0 end
        local n=math.min(s.count, e.itemData and 1 or math.max(1,math.abs(e.count or 1)))
        if e.to and e.to~=f.player and e.limitCapacity~=false and item.weight>0 then
            n=math.min(n,math.floor((e.to.object.capacity-e.to.object.inventory:calculateWeight())/item.weight))
        end
        if n<=0 then return 0 end
        s.count=s.count-n
        if s.count==0 then
            for i,current in ipairs(inv) do if current==s then table.remove(inv,i) break end end
        end
        if e.to then f.stock(e.to,item,n,e.itemData and {e.itemData}) end
        return n
    end
    f.player=reference("player",2)
    f.destination=reference("dest",1)
    local env=setmetatable({
        table=setmetatable({copy=function(t) local c={} for k,v in pairs(t) do c[k]=v end return c end},{__index=table}),
        tes3={
            objectType={container=1,apparatus=4,ingredient=5,miscItem=3},
            apparatusType={mortarAndPestle=0,alembic=1,calcinator=2,retort=3},
            player=f.player, removeItem=move, transferItem=move,
            getObject=function(id) return f.items[id] end, getReference=noop,
            getValue=function(e) return e.item.value end,
            getEquippedItem=function() return f.sameSlot end,
            messageBox=function(msg) table.insert(f.messages,assert(msg)) end,
            playSound=function() f.sounds=f.sounds+1 end, updateInventoryGUI=noop,
            hasOwnershipAccess=function(e) return not e.target.denied end,
        },
        tes3ui={findMenu=noop,showInventorySelectMenu=function(e) f.selection=e end},
    },{__index=_G})
    function env.require(name)
        if not modules[name] then
            local path=root.."/MWSE/mods/"..name:gsub("%.","/")..".lua"
            modules[name]=setfenv(assert(loadfile(path)),env)()
        end
        return modules[name]
    end
    f.C=env.require(prefix.."components.CarryableContainer")
    f.container=env.require(prefix.."components.Container")
    f.C.recalculateEncumbrance=noop
    f.menu=env.require(prefix.."components.InventorySelectMenu")
    f.item("pack",0).value=0
    function f.bag(owner,id)
        local item=f.item(id,0)
        item.value=0
        local r=reference("store"..id,1)
        f.stores[id]=r
        cfg.persistent.miscCopyToBaseMapping[id]="pack"
        cfg.persistent.miscCopyToContainerMapping[id]=r.id
        cfg.persistent.containerToMiscCopyMapping[r.id]=id
        if owner then f.stock(owner,item) end
        return r, f.C:new{item=item,ownerRef=owner}
    end
    f.ore=f.item("ore",5)
    f.filter={name="ore",isValid=function(_,item) return item==f.ore end}
    return f
end
local function test(name,fn) suite:test(name,function() fn(fixture()) end) end

test("CF-015 transfer stops after matching a nested item before a sibling",function(f)
    local outer=f.bag(f.player,"outer")
    local inner=f.bag(outer,"inner")
    local other=f.bag(f.player,"other")
    f.stock(inner,f.ore)
    f.stock(other,f.ore)
    local n=f.C.transferItem{from=f.player,to=f.destination,item=f.ore,count=1}
    assert(n==1 and f.destination.object.inventory:calculateWeight()==5 and #other.object.inventory==1)
end)
test("CF-015 transfer sums partial sources and skips the destination",function(f)
    local dest=f.bag(f.player,"dest")
    f.stock(dest,f.ore)
    f.stock(f.player,f.ore,2)
    local n=f.C.transferItem{from=f.player,to=dest,item=f.ore,count=4}
    assert(n==2 and dest.object.inventory:calculateWeight()==15)
end)
test("Zero quantity cannot remove or move an item",function(f)
    f.stock(f.player,f.ore,2)
    assert(f.C.removeItem{reference=f.player,item=f.ore,count=0}==0)
    assert(f.C.transferItem{from=f.player,to=f.destination,item=f.ore,count=0}==0)
end)
test("CF-016 a nested stack retains its immediate owner",function(f)
    local inner=f.bag(f.bag(f.player,"outer"),"inner")
    local s=f.stock(inner,f.ore)
    local found,owner=f.C.findItemStack{item="ore"}
    assert(s==found and owner==inner)
end)
test("CF-017 plain stacks do not hide a later specific instance",function(f)
    f.stock(f.player,f.ore)
    local bag=f.bag(f.player,"bag")
    local data={}
    local s=f.stock(bag,f.ore,1,{data})
    assert(f.C.findItemStack{item=f.ore,itemData=data}==s)
end)
test("CF-064 itemData limits counts to the exact instance",function(f)
    local data={}
    f.stock(f.player,f.ore,3,{data})
    assert(f.C.getItemCount{item=f.ore}==3)
    assert(f.C.getItemCount{item=f.ore,itemData=data}==1)
    assert(f.C.getItemCount{item=f.ore,itemData={}}==0)
end)
test("CF-039 recursive removal updates both inner and outer value and weight",function(f)
    local outer,a=f.bag(f.player,"outer")
    local inner,b=f.bag(outer,"inner")
    f.stock(inner,f.ore)
    b:updateStats()
    a:updateStats()
    assert(a.item.weight==5 and a.item.value==2)
    assert(f.C.removeItem{reference=f.player,item=f.ore}==1)
    assert(a.item.weight==0 and b.item.weight==0 and a.item.value==0)
end)
test("CF-038 carry discounts cannot turn a refused full batch into a partial transfer",function(f)
    local bag,c=f.bag(f.player,"bag")
    bag.object.capacity=5
    c.containerConfig.weightModifier=0.5
    f.stock(f.player,f.ore,2)
    c:transferFiltered(f.filter)
    assert(#bag.object.inventory==0 and f.sounds==0)
end)
test("CF-038 rejected detailed transfer gives no success sound",function(f)
    local _,c=f.bag(f.player,"bag")
    f.stock(f.player,f.ore)
    f.refused=true
    c:transferPlayerToContainerWithDetails{items={{item=f.ore,count=1}}}
    assert(f.sounds==0 and #f.messages==1)
end)
test("CF-019 transfer excludes exact equipped instance but keeps a same-slot spare",function(f)
    local bag,c=f.bag(f.player,"bag")
    local worn,spare={},{}
    f.sameSlot={itemData=worn}
    f.equipped[f.ore]=worn
    f.stock(f.player,f.ore,2,{worn,spare})
    c:transferFiltered(f.filter)
    assert(#bag.object.inventory==1 and bag.object.inventory[1].variables[1]==spare)
end)
test("CF-019 equipped ammunition without itemData stays equipped",function(f)
    local bag,c=f.bag(f.player,"bag")
    f.equipped[f.ore]=true
    f.stock(f.player,f.ore,3)
    c:transferFiltered(f.filter)
    assert(#bag.object.inventory==0)
end)
test("Take all snapshots each stack before changing the inventory",function(f)
    local bag,c=f.bag(f.player,"bag")
    f.stock(bag,f.ore)
    f.stock(bag,f.item("wood"))
    c:takeAll()
    assert(#bag.object.inventory==0)
end)
test("CF-065 cyclic inventories never count the root twice",function(f)
    local a,first=f.bag(nil,"first")
    local b=f.bag(a,"second")
    f.stock(b,first.item)
    f.stock(a,f.ore)
    assert(f.C.getItemCount{reference=a,item=f.ore}==1)
    assert(f.C.removeItem{reference=a,item=f.item("absent")}==0)
end)
test("CF-065 direct tile-style transfer rejects self and ancestor",function(f)
    local outer,a=f.bag(f.player,"a")
    local inner,b=f.bag(outer,"b")
    b:transferPlayerToContainerWithDetails{items={{item=a.item,count=1}}}
    assert(#inner.object.inventory==0)
    a:transferPlayerToContainerWithDetails{items={{item=a.item,count=1}}}
    assert(#outer.object.inventory==1)
end)
test("A broken link cannot be traversed or used as a direct target",function(f)
    local bag=f.bag(f.player,"broken")
    f.broken="broken"
    f.stock(bag,f.ore)
    f.stock(f.player,f.ore)
    assert(f.C.getItemCount{item=f.ore}==1)
    assert(f.C.transferItem{from=f.player,to=bag,item=f.ore}==0)
    assert(f.C.removeItem{reference=bag,item=f.ore}==0)
end)
test("CF-061 denied placed bag leaves vanilla controls and contents untouched",function(f)
    local bag,c=f.bag(nil,"owned")
    c.reference={denied=true}
    f.stock(bag,f.ore)
    local modified=false
    local menu={findChild=function() modified=true end}
    f.container.addCarryableButtonsToMenu{carryable=c,menu=menu}
    assert(not modified)
    c:takeAll()
    assert(#bag.object.inventory==1 and f.sounds==0)
end)
for _,state in ipairs({"denied","locked","trapped"}) do
    test("CF-061 nested stock cannot bypass a "..state.." parent",function(f)
        local outer=f.bag(f.player,"outer")
        local inner=f.bag(outer,"inner")
        f.stock(inner,f.ore)
        outer.denied=state=="denied"
        outer.lockNode={locked=state=="locked",trap=state=="trapped" and {} or nil}
        assert(#f.C.getCarryableContainersInInventory()==0)
        assert(f.C.getItemCount{item=f.ore}==0)
        assert(f.C.removeItem{item=f.ore}==0 and #inner.object.inventory==1)
    end)
end
test("A hidden but accessible backing container remains usable",function(f)
    local bag=f.bag(f.player,"bag")
    bag.disabled=true
    f.stock(bag,f.ore)
    assert(#f.C.getCarryableContainersInInventory()==1)
    assert(f.C.getItemCount{item=f.ore}==1)
end)
test("CF-039 transferring into a nested bag refreshes the complete chain",function(f)
    local outer,a=f.bag(f.player,"outer")
    local _,b=f.bag(outer,"inner")
    f.stock(f.player,f.ore)
    b:transferPlayerToContainerWithDetails{items={{item=f.ore,count=1}}}
    assert(b.item.weight==5 and a.item.weight==5)
end)
test("CF-065 rejected self insertion leaves the original container intact",function(f)
    local outer,a=f.bag(f.player,"outer")
    local inner=f.bag(outer,"inner")
    assert(f.C.transferItem{from=f.player,to=inner,item=a.item}==0)
    assert(f.player.object.inventory:contains(a.item) and #inner.object.inventory==0)
end)
test("A delayed plain-item drop does not transfer an unexpected marked instance",function(f)
    local bag,c=f.bag(f.player,"bag")
    f.stock(f.player,f.ore,1,{{}})
    c:transferPlayerToContainerWithDetails{items={{item=f.ore,count=1}}}
    assert(#bag.object.inventory==0)
end)
for name,kind in pairs({mortar=0,alembic=1,calcinator=2,retort=3}) do
    test("CF-018 select "..name.." from a bag",function(f)
        local bag=f.bag(f.player,"bag")
        f.ore.objectType,f.ore.type=4,kind
        f.stock(bag,f.ore)
        f.menu.open{filter=name,title="test",noResultsText="empty"}
        assert(f.selection and f.selection.reference==bag)
    end)
end
test("CF-018 filled gem filter distinguishes empty and filled instances",function(f)
    f.ore.isSoulGem=true
    f.stock(f.player,f.ore)
    local bag=f.bag(f.player,"bag")
    f.stock(bag,f.ore,1,{{soul={}}})
    f.menu.open{filter="soulGemFilled",title="test",noResultsText="empty"}
    assert(f.selection and f.selection.reference==bag)
end)
test("CF-018 omitted filter supplies an accept-all function to MWSE",function(f)
    f.stock(f.player,f.ore)
    f.menu.open{title="test"}
    assert(f.selection.filter{item=f.ore})
end)
test("CF-051 player-only callback does not log missing sidebar",function(f)
    f.stock(f.player,f.ore)
    f.menu.open{title="test",filter=function() return true end}
    f.selection.callback{item=f.ore}
    assert(f.errors==0)
end)

local ok=suite.totalTests>0 and suite.testsFailed==0
suite:finish()
assert(ok,"Container transfer regression tests failed")
