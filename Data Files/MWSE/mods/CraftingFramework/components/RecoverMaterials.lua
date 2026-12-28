local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("RecoverMaterials")
local Craftable = require("CraftingFramework.components.Craftable")
--[[
    When the player equips a crafted tool which has no durability,
    give the option to deconstruct it for materials
]]
---@param e equipEventData
local function recoverBrokenToolMaterials(e)
    logger:debug("Recovering broken tool materials")
    if e.reference ~= tes3.player or not tes3.player.object.inventory:contains(e.item, e.itemData)
        or not e.itemData.condition or e.itemData.condition > 0 then return end
    local materialsUsed = e.itemData.data.materialsUsed
    local materialRecovery = e.itemData.data.materialRecovery
    if not materialsUsed or tes3.removeItem{
        reference = tes3.player, item = e.item, itemData = e.itemData, count = 1, playSound = false,
    } ~= 1 then return end
    local recoverMessage = Craftable:recoverMaterials(materialsUsed, materialRecovery)
    if recoverMessage then
        tes3.messageBox(recoverMessage)
    else
        tes3.messageBox("No materials recovered.")
    end
    Craftable:playDeconstructionSound()
end

local function showRecoverMaterialsMessage(e)
    if e.reference ~= tes3.player or not e.itemData then
        return
    end
    local isBroken = e.itemData.condition and e.itemData.condition <= 0
    local materialsUsed = e.itemData.data.materialsUsed

    if isBroken and materialsUsed then
        logger:debug("Item is broken, showing recover materials message")
        local selected = { reference = e.reference, item = e.item, itemData = e.itemData }
        tes3ui.showMessageMenu{
            message = string.format("%s is broken.", e.item.name),
            buttons = {
                {
                    text = "Recover Materials",
                    callback = function()
                        recoverBrokenToolMaterials(selected)
                    end
                }
            },
            cancels = true,
        }
        return false
    end
end

event.register("equip", showRecoverMaterialsMessage, { priority = 500 })
