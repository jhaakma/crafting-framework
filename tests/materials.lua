-- Run from Data Files with LuaJIT. Optional arguments select UnitWind and Data Files.
local lib, root = arg[1] or "MWSE/lib", arg[2] or "."
package.path = lib .. "/?/init.lua;" .. lib .. "/?.lua;MWSE/core/lib/?.lua;" .. package.path
local function clone(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, child in pairs(v) do t[k] = clone(child) end
    return t
end
table.deepcopy = table.deepcopy or clone
local suite = require("unitwind").new{ highlight = false }
suite:start("Crafting Framework materials and requirements")
local function noop() end
local function keys(t)
    local result = {}
    for k in pairs(t) do result[#result+1] = k end
    return result
end
local function copy(t, out)
    out = out or {}
    for k,v in pairs(t) do out[k] = v end
    return out
end

local function fixture()
    local f = { items = {}, carried = {}, world = {}, refs = {}, requests = {}, callbacks = {} }
    function f.ref(id, distance)
        local obj = { id = id, name = id, inventory = {}, objectType = 1 }
        return { object = obj, baseObject = obj, position = distance, tempData = {} }
    end
    local player = f.ref("player")
    f.player = player
    player.position = { distance = function(_, d) return d end }
    function f.item(id)
        f.items[id] = f.items[id] or { id = id, name = id }
        return f.items[id]
    end
    local function find(inventory, obj) return inventory[obj.id] end
    function f.stock(id, count, ref)
        local stack = { object = f.item(id), count = count }
        (ref or player).object.inventory[id] = stack
        return stack
    end
    setmetatable(player.object.inventory, {__index={findItemStack=find}})
    function player.object:hasItemEquipped(item, data)
        return f.equipped and f.equipped.object == item and (not data or f.equipped.itemData == data) or false
    end
    local tes3 = {
        player = player, objectType = { container = 1 }, messageBox = noop,
        getObject = function(id) return f.items[id:lower()] end,
        getItemCount = function(e) return (find(e.reference.object.inventory,e.item) or {}).count or 0 end,
        getEquippedItem = function() return f.equipped end,
        getLocked = function(e) return e.reference.locked end,
        getTrap = function(e) return e.reference.trap end,
        hasOwnershipAccess = function(e) return not e.target.forbidden end,
        getOwner = function(e) return e.reference.owner end,
        getActiveCells = function()
            return {{iterateReferences = function()
                local i = 0
                return function() i=i+1 return f.world[i] end
            end}}
        end,
        removeItem = function(e)
            assert(e.count > 0)
            f.requests[#f.requests+1] = e.count
            local stack = find(e.reference.object.inventory, e.item)
            if not stack then return 0 end
            local n = math.min(e.count, stack.count)
            stack.count = stack.count - n
            return n
        end,
        addItem = function(e)
            local stack = find(e.reference.object.inventory, e.item) or f.stock(e.item.id, 0, e.reference)
            stack.count = stack.count + e.count
            return e.count
        end,
        addItemData = function(e)
            local stack = find(e.to.object.inventory, e.item)
            stack.variables = stack.variables or {}
            assert(#stack.variables < stack.count)
            local data = { condition = e.item.maxCondition }
            table.insert(stack.variables, data)
            return data
        end,
        skill = { block = 0, handToHand = 26 }, gmst = { sSkillBlock = 80 },
        findGMST = function(id) return { value = tostring(id) } end,
        mobilePlayer = { exerciseSkill = function(_,id) f.skill = id end, skills = {{current=30}} },
    }
    local logger = setmetatable({assert = function(_,ok) assert(ok) end}, {__index=function() return noop end})
    local modules = {
        ["CraftingFramework.util.Util"] = { createLogger = function() return logger end, validate = noop },
        ["CraftingFramework.config"] = { persistent = { knownRecipes = {} } },
        ["CraftingFramework.components.Craftable"] = {},
        ["CraftingFramework.util.Async"] = {},
        ["CraftingFramework.util.PassTime"] = {},
        ["CraftingFramework.components.ReferenceManager"] = { new = function()
            return { references = f.refs, iterateReferences = function(_,callback)
                for ref in pairs(f.refs) do callback(ref) end
            end }
        end },
        ["CraftingFramework.carryableContainers.components.CarryableContainer"] = {
            isBrokenStorage = function(ref) return ref.broken end, new = noop,
            refreshInventoryStats = noop,
            getCarryableContainersInInventory = function() return f.carried end,
        },
    }
    local env = setmetatable({
        tes3 = tes3, tes3ui = {forcePlayerInventoryUpdate=noop}, include = noop,
        event = { register = noop }, timer = {real="real",delayOneFrame=function(fn,kind)
            f.timerType=kind
            table.insert(f.callbacks,fn)
        end},
        table = setmetatable({copy=copy, keys=keys, size=function(t) return #keys(t) end}, {__index=table}),
    }, {__index=_G})
    function env.require(name)
        if not modules[name] then
            local path = root .. "/MWSE/mods/" .. name:gsub("%.", "/") .. ".lua"
            modules[name] = setfenv(assert(loadfile(path)),env)()
        end
        return modules[name]
    end
    function f.component(name) return env.require("CraftingFramework.components." .. name) end
    f.storage, f.material = f.component("MaterialStorage"), f.component("Material")
    function f.tool(ids, opts)
        f.component("Tool"):new{id="knife",ids=ids}
        opts = opts or {}
        opts.tool = "knife"
        return f.component("ToolRequirement"):new(opts)
    end
    function f.recipe(needs)
        f.item("result")
        return setmetatable({ materials = needs, id = "test", knownByDefault = true,
            toolRequirements = {}, skillRequirements = {}, customRequirements = {},
            craftable = {id="result", isCarryable=function() return true end, playCraftingSound=noop,
                getPlacedObjectId=noop, craft=function(_,used) f.used=used return true end},
        }, {__index=f.component("Recipe")})
    end
    return f
end
local function test(name, fn) suite:test(name, function() fn(fixture()) end) end

test("Mixed case material registration merges under a single key", function(f)
    local m = f.material:new{id="HIDE",ids={"Alit"}}
    f.material:new{id="hide",ids={"guar"}}
    assert(f.material.getMaterial("Hide") == m and m.ids.guar and m.ids.alit)
end)
test("Reverse lookup finds a registered ingredient", function(f)
    local m = f.material:new{id="hide",ids={"alit"}}
    assert(f.material.getMaterialOfItem("ALIT") == m)
    assert(not f.material.getMaterialOfItem("other"))
end)
test("A direct material use invalidates the frame count", function(f)
    f.stock("alit", 2)
    local m = f.material.getMaterial("alit")
    assert(m:getCount()==2)
    assert(m:use(1).alit==1 and m:getCount()==1)
end)
test("Cache distinguishes radius, inventory-only and all-container queries", function(f)
    local chest = f.ref("chest", 70)
    f.stock("wood",1,chest)
    f.storage:new{ids={chest=true}}
    f.refs[chest] = true
    local query = {maxDistance=100}
    assert(#f.storage.getNearbyMaterials(query)==1)
    query.ignoreNearbyContainers = true
    assert(#f.storage.getNearbyMaterials(query)==0)
    assert(#f.storage.getNearbyMaterials{maxDistance=60}==0)
    assert(#f.storage.getNearbyMaterials{maxDistance=100}==1)
    local crate = f.ref("crate",10)
    f.stock("wood",1,crate)
    f.world = {chest, crate}
    assert(#f.storage.getNearbyMaterials{maxDistance=100,searchAllContainers=true}==2)
end)
test("Menu inventory snapshots expire while simulation is paused", function(f)
    f.storage.getNearbyMaterials{maxDistance=1000}
    assert(f.timerType=="real")
    f.callbacks[1]()
    assert(not f.storage.getNearbyMaterialsCache())
end)
test("A craft sees newly acquired ingredients in the same frame", function(f)
    local wood=f.stock("wood",1)
    local recipe=f.recipe({{material="wood",count=2}})
    assert(not recipe:hasMaterials())
    wood.count=2
    assert(recipe:craft{} and f.used.wood==2)
end)
test("An old expiry cannot discard a newer cache", function(f)
    f.storage.getNearbyMaterials{maxDistance=60}
    f.storage.clearNearbyMaterialsCache()
    local nextCache = f.storage.getNearbyMaterials{maxDistance=60}
    f.callbacks[1]()
    assert(f.storage.getNearbyMaterials{maxDistance=60}==nextCache)
end)
test("All-container scan respects distance, locks and deleted references", function(f)
    for i, property in ipairs({"locked","trap","deleted","disabled","broken","far","ok"}) do
        local ref = f.ref(property, property=="far" and 99 or 10)
        f.stock("wood",1,ref)
        ref[property]=true
        f.world[i]=ref
    end
    local stock = f.storage.getNearbyMaterials{maxDistance=10, searchAllContainers=true}
    assert(#stock==1 and stock[1].storedIn.ok)
end)
test("Registered containers require access and ignore broken stores", function(f)
    f.storage:new{ids={chest=true}}
    for _, key in ipairs({"locked","trap","forbidden","broken","disabled","ok"}) do
        local chest = f.ref("chest",1)
        f.stock("wood",1,chest)
        chest[key]=true
        f.refs[chest]=true
    end
    local stock = f.storage.getNearbyMaterials{maxDistance=10}
    assert(#stock==1 and stock[1].storedIn.ok)
end)
test("One item cannot satisfy two overlapping requirements", function(f)
    local alit = f.stock("alit",1)
    f.material:new{id="hide",ids={"alit","guar"}}
    local recipe = f.recipe({{material="hide",count=1},{material="alit",count=1}})
    assert(not recipe:hasMaterials() and alit.count==1 and #f.requests==0)
end)
test("Optional materials with no installed ingredient still pass", function(f)
    f.material:new{id="optional",ids={"missing"}}
    assert(f.recipe({{material="optional",count=4}}):hasMaterials())
end)
test("A broad requirement leaves enough specific stock across player and bag", function(f)
    local bag=f.ref("bag")
    f.carried={{getContainerRef=function() return bag end,updateStats=noop}}
    local alit,guar=f.stock("alit",2,bag),f.stock("guar",2)
    local hide=f.material:new{id="hide",ids={"alit","guar"}}
    local recipe=f.recipe({{material="hide",count=2},{material=next(hide.ids),count=2}})
    recipe:craft{}
    assert(f.used.alit==2 and f.used.guar==2 and alit.count==0 and guar.count==0)
end)
test("Changed stock after validation leaves remaining resources untouched", function(f)
    local wood,stone=f.stock("wood",1),f.stock("stone",1)
    local recipe=f.recipe({{material="wood",count=1},{material="stone",count=1}})
    assert(recipe:hasMaterials())
    stone.count=0
    recipe:craft{}
    assert(not f.used and wood.count==1 and #f.requests==0)
end)
test("A short custom removal returns only what was removed and grants no output", function(f)
    local ref=f.ref("stack",5)
    f.refs[ref]=true
    local remaining=2
    f.item("wood")
    f.storage:new{ids={stack=true},getMaterials=function(self)
        return {{item=f.item("wood"),count=remaining,storedIn=ref,storageInstance=self}}
    end,removeItem=function() remaining=remaining-1 return 1 end}
    f.recipe({{material="wood",count=2}}):craft{}
    assert(not f.used and remaining==1 and f.player.object.inventory.wood.count==1)
end)
test("Failed output restores each native withdrawal to its source", function(f)
    local chest=f.ref("chest",5)
    f.refs[chest]=true
    f.storage:new{ids={chest=true}}
    local stored,held=f.stock("wood",1,chest),f.stock("wood",2)
    local recipe=f.recipe({{material="wood",count=3}})
    local attempted=false
    recipe.craftable.craft=function(_,used)
        assert(used.wood==3 and stored.count==0 and held.count==0)
        attempted=true
        return false
    end
    recipe:craft{}
    assert(attempted and stored.count==1 and held.count==2)
end)
test("One source seen as carried and nearby is only counted once", function(f)
    local bag=f.ref("bag",1)
    f.refs[bag]=true
    f.storage:new{ids={bag=true}}
    f.carried={{getContainerRef=function() return bag end}}
    f.stock("wood",1,bag)
    assert(not f.recipe({{material="wood",count=2}}):hasMaterials())
end)
test("A working spare cannot stand in for a broken equipped knife", function(f)
    local stack=f.stock("knife",2)
    stack.object.maxCondition=20
    stack.variables={{condition=0},{condition=10}}
    f.equipped={object=stack.object,itemData=stack.variables[1]}
    local req=f.tool({"knife"},{equipped=true})
    assert(not req:hasTool() and not req:hasToolCondition() and req:hasToolEquipped())
end)
test("Vanilla XP uses the enum while the array and GMST use their own offsets", function(f)
    local skill = f.component("SkillRequirement"):new{skill="block",requirement=20}
    assert(skill:getCurrent()==30 and skill:getSkillName()=="80")
    skill:progressSkill()
    assert(f.skill==0)
    skill.skill="handToHand"
    skill:progressSkill()
    assert(f.skill==26)
end)
test("An unrelated equipped weapon cannot substitute for a carried knife", function(f)
    f.stock("knife",1)
    f.equipped={object=f.item("other")}
    local req=f.tool({"knife"},{equipped=true})
    assert(not req:hasTool())
    f.equipped.object=f.item("knife")
    assert(req:hasTool())
end)
test("A pristine tool alongside a broken copy remains usable", function(f)
    local stack=f.stock("knife",2)
    stack.object.maxCondition=20
    stack.variables={{condition=0}}
    local req=f.tool({"knife"})
    assert(req:hasTool() and req:hasToolCondition())
    req.tool:use(4)
    assert(stack.variables[1].condition==0 and stack.variables[2].condition==16)
end)
test("Broken alternatives do not hide or spare a working tool", function(f)
    local req=f.tool({"steel","glass"})
    local ids=req.tool:getToolIds()
    req.tool.getToolIds=function() return ids end
    local first=next(ids)
    local broken, good=f.stock(first,1), f.stock(next(ids,first),1)
    broken.object.maxCondition, good.object.maxCondition=20,20
    broken.variables, good.variables={{condition=0}},{{condition=9}}
    assert(req:hasTool() and req:hasToolCondition())
    req.tool:use(5)
    assert(good.variables[1].condition==4)
end)
test("Only the equipped instance loses condition", function(f)
    local stack=f.stock("knife",2)
    stack.object.maxCondition=20
    stack.variables={{condition=10},{condition=7}}
    f.equipped={object=stack.object,itemData=stack.variables[2]}
    local recipe=f.recipe({})
    recipe.toolRequirements={f.tool({"knife"},{equipped=true,conditionPerUse=3})}
    recipe:craft{}
    assert(f.used and stack.variables[1].condition==10 and stack.variables[2].condition==4)
end)

local ok = suite.totalTests > 0 and suite.testsFailed == 0
suite:finish()
os.exit(ok and 0 or 1)
