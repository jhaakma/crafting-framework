local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("Recharge")
local TileDropper = require("CraftingFramework.components.TileDropper")

local function doRecharge(e)
    local item = e.target.item --[[@as tes3weapon]]
    local gem, target = e.held, e.target
    local owner = e.reference
    if not owner or owner.deleted or (owner ~= tes3.player and not tes3.hasOwnershipAccess{target=owner}) then return end
    if not gem.itemData or not target.itemData
        or not tes3.player.object.inventory:contains(gem.item, gem.itemData)
        or not owner.object.inventory:contains(item, target.itemData) then return end
    local soul = gem.itemData.soul
    if not soul or not item.enchantment or not target.itemData.charge
        or target.itemData.charge >= item.enchantment.maxCharge then return end
    local strength = soul.soul
    local reusable = gem.item.id:lower() == "misc_soulgem_azura"
    if reusable then
        -- Consuming the soul removes the whole record. Leave a customized Star intact.
        local data = gem.itemData
        if data.owner or data.script or next(data.data or {}) or next(data.tempData or {}) then
            tes3.messageBox("Recharge cancelled to preserve the extra data on Azura's Star.")
            return
        end
    end
    local luck = tes3.mobilePlayer.luck.current
    local intelligence = tes3.mobilePlayer.intelligence.current
    local fatigue = tes3.mobilePlayer.fatigue.current
    local fatigueBase = tes3.mobilePlayer.fatigue.base
    local normalisedFatigue = fatigue / fatigueBase
    local fFatigueBase = tes3.findGMST(tes3.gmst.fFatigueBase).value
    local fFatigueMult = tes3.findGMST(tes3.gmst.fFatigueMult).value
    local pcEnchant = tes3.mobilePlayer.enchant.current

    local luckTerm = math.clamp(luck, 1, 100) * 0.1
    local intelligenceTerm = math.clamp(intelligence, 0, 100) * 0.2
    local fatigueTerm = fFatigueBase - fFatigueMult * (1 - normalisedFatigue)

    local x = (pcEnchant + intelligenceTerm + luckTerm) * fatigueTerm
    local roll = math.random(1, 100)

    logger:debug("Recharge roll: %s, x: %s", roll, x)
    -- The held tile comes from the player, even when the target is in a container.
    if reusable then
        -- An empty Star is a plain item. Setting soul to nil leaves a null
        -- pointer that Morrowind dereferences when building the tooltip.
        -- Force is required because the attached record still contains a soul.
        if not tes3.removeItemData{ from = tes3.player, item = gem.item,
            itemData = gem.itemData, force = true, updateGUI = true } then
            tes3.messageBox("Could not empty Azura's Star. Recharge cancelled.")
            return
        end
    elseif tes3.removeItem{ reference = tes3.player, item = gem.item,
        itemData = gem.itemData, count = 1, playSound = false } ~= 1 then
        return
    end
    local message
    if roll < x then
        --Add charge
        local charge = e.target.itemData.charge
        local maxCharge = item.enchantment.maxCharge
        local refill = strength * math.clamp(roll / x, 0, 1)
        refill = math.clamp(refill, 0, maxCharge - charge)
        logger:debug("Refilling %s charge", refill)
        e.target.itemData.charge = charge + refill
        tes3.playSound{ sound = "enchant success"}
    else
        logger:debug("Recharge failed")
        tes3.playSound{ sound = "enchant fail"}
        message = "Recharge failed."
    end
    if not reusable then
        local usedUp = string.format(tes3.findGMST(tes3.gmst.sNotifyMessage51).value, gem.item.name)
        message = message and (message .. " " .. usedUp) or usedUp
    end
    if message then
        tes3.messageBox("%s", message)
    end
end

TileDropper.register{
    name = "SoulGemRecharge",
    --purple
    highlightColor = {0.5, 0, 0.5},
    isValidTarget = function(target)
        local item = target.item --[[@as tes3weapon]]

        return item
            and target.itemData
            and target.itemData.charge
            and item.enchantment
            and target.itemData.charge < item.enchantment.maxCharge
    end,
    canDrop = function(params)
        return params.held.itemData and params.held.itemData.soul ~= nil
    end,
    onDrop = function(e)
        tes3ui.showMessageMenu{
            message = string.format("Recharge %s?", e.target.item.name),
            buttons = {
                { text = "Recharge", callback = function()
                    doRecharge(e)
                end},
            },
            cancels = true
        }
    end
}
