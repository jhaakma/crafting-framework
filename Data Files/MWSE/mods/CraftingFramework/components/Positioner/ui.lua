local config = require("CraftingFramework.config")
local Util = require("CraftingFramework.util.Util")
local EventHandlers = require("CraftingFramework.components.Positioner.eventHandlers")

---@class CraftingFramework.Positioner.UI
local UI = {}

---Get the display name for a keybind scancode
---@param scancode number
---@return string
local function getKeybindName(scancode)
    return tes3.findGMST(tes3.gmst.sKeyName_00 + scancode).value
end

---Get a friendly name for the placement mode
---@param mode string
---@return string
local function getPlacementModeName(mode)
    local names = {
        free = "Free",
        align = "Ground/Wall",
        snap = "Snapping"
    }
    return names[mode] or mode
end

---Build a key representing the current UI-relevant state
---@param positioner CraftingFramework.Positioner
---@return string
local function buildStateKey(positioner)
    local placementMode = config.persistent.placementSetting or "align"
    local rotate = positioner.rotateMode and "1" or "0"
    local snap = positioner.currentSnapMatch and "1" or "0"
    local shift = Util.isShiftDown() and "1" or "0"
    local wallPin = positioner.pinToWall and "1" or "0"
    local upAxis = tostring(positioner.upAxis or 0)
    return table.concat({ placementMode, rotate, snap, shift, wallPin, upAxis }, "|")
end

local function initMenu(menu, positioner)

    menu:destroyChildren()
    menu.disabled = true
    menu.absolutePosAlignX = 0.02
    menu.absolutePosAlignY = 0.04
    menu.color = {0, 0, 0}
    menu.alpha = positioner.GUIDE_MENU_ALPHA
    menu.width = positioner.GUIDE_MENU_WIDTH
    menu.autoWidth = false
    menu.autoHeight = true
    menu.paddingAllSides = positioner.GUIDE_MENU_PADDING
    menu.paddingLeft = positioner.GUIDE_MENU_PADDING_HORIZONTAL
    menu.paddingRight = positioner.GUIDE_MENU_PADDING_HORIZONTAL
    menu.flowDirection = "top_to_bottom"
end

---Show keybind help overlay
---@param positioner CraftingFramework.Positioner
function UI.showGuide(positioner)
    local menu = tes3ui.findHelpLayerMenu(positioner.id_guide)

    if not menu then
        menu = tes3ui.createHelpLayerMenu{ id = positioner.id_guide, fixedFrame = true }
    end
    initMenu(menu, positioner)

    -- Status section
    local statusHeader = menu:createLabel{ text = "Status:" }
    statusHeader.color = {0.8, 0.8, 0.8}
    statusHeader.borderBottom = 6

    local function addStatusLine(label, value, color)
        local row = menu:createBlock{}
        row.widthProportional = 1.0
        row.autoHeight = true
        row.borderTop = 4
        row.borderBottom = 4
        local labelText = row:createLabel{ text = label .. ": " }
        labelText.color = {0.7, 0.7, 0.7}
        local valueText = row:createLabel{ text = value }
        valueText.color = color or {1.0, 1.0, 1.0}
        valueText.absolutePosAlignX = 1.0
    end

    -- Current placement mode
    local placementMode = config.persistent.placementSetting or "align"
    addStatusLine("Mode", getPlacementModeName(placementMode), {0.6, 0.9, 1.0})

    -- Rotate mode status
    if positioner.rotateMode then
        addStatusLine("Rotate Mode", "ACTIVE", {1.0, 0.8, 0.2})
    end

    -- Snap mode status
    if positioner.currentSnapMatch then
        addStatusLine("Snapping", "ACTIVE", {0.2, 1.0, 0.2})
    end

    -- Shift key status (cancel placement)
    if Util.isShiftDown() then
        addStatusLine("Cancel", "Restore to original position", {1.0, 0.4, 0.4})
    end

    -- Additional placement options
    if positioner.pinToWall then
        addStatusLine("Wall Pin", "Enabled", {0.8, 1.0, 0.8})
    end

    -- Display up axis status
    local upAxisNames = { [0] = "Z (Horizontal)", [1] = "Y (Vertical)", [2] = "X (Side)", [3] = "Y-Down", [4] = "X-Down" }
    local upAxisName = upAxisNames[positioner.upAxis] or "Z (Horizontal)"
    if positioner.upAxis ~= 0 then
        addStatusLine("Up Axis", upAxisName, {0.9, 0.7, 1.0})
    end

    -- Add separator
    local separator = menu:createDivider{}
    separator.widthProportional = 1.0
    separator.borderTop = positioner.GUIDE_MENU_ROW_BORDER

    -- Controls section
    local controlsHeader = menu:createLabel{ text = "Controls:" }
    controlsHeader.color = {0.8, 0.8, 0.8}
    controlsHeader.borderBottom = 6

    ---@param line string
    ---@param verb string
    ---@param scancode number? tes3.scanCode
    local function addLine(line, verb, scancode)
        local row = menu:createBlock{}
        row.widthProportional = 1.0
        row.autoHeight = true
        row.borderTop = positioner.GUIDE_MENU_ROW_BORDER
        row.borderBottom = positioner.GUIDE_MENU_ROW_BORDER
        row:createLabel{ text = line }
        local keybindText = verb .. (scancode and getKeybindName(scancode) or "")
        local bind = row:createLabel{ text = keybindText }
        bind.absolutePosAlignX = 1.0
    end

    addLine("Rotate", "Hold ", config.mcm.keybindRotate.keyCode)
    addLine("Move backwards/forwards", "Scroll MouseWheel")
    if not positioner.blockToggle then
        addLine("Cycle Drop Mode", "Press ", config.mcm.keybindModeCycle.keyCode)
    end
    if EventHandlers.canSwapUpAxis(positioner) then
        addLine("Swap Up Axis", "Press ", config.mcm.keybindSwapUpAxis.keyCode)
    end
    local binding = config.mcm.placementHotkey
    local finish = config.mcm.placementHotkeyEnabled and mwse.mcm.getKeyComboName(binding) or "Activate"
    local cancel = binding.isShiftDown and "Activate" or finish
    addLine("Cancel", "Hold Shift + " .. cancel)
    addLine("Finish", "Press " .. finish)

    menu.visible = true
    menu:updateLayout()
end

---Update the guide only when state changes
---@param positioner CraftingFramework.Positioner
function UI.updateGuide(positioner)
    if not positioner.active then
        return
    end

    local stateKey = buildStateKey(positioner)
    local menu = tes3ui.findHelpLayerMenu(positioner.id_guide)
    if stateKey ~= positioner._guideStateKey or not menu then
        UI.showGuide(positioner)
        positioner._guideStateKey = stateKey
    end
end

---Hide the guide menu
---@param positioner CraftingFramework.Positioner
function UI.hideGuide(positioner)
    local menu = tes3ui.findHelpLayerMenu(positioner.id_guide)
    if menu then
        menu:destroy()
    end
    positioner._guideStateKey = nil
end

return UI
