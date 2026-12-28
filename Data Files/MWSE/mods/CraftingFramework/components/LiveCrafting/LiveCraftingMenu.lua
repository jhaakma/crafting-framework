local LiveCraftingNavigation = require("CraftingFramework.components.LiveCrafting.LiveCraftingNavigation")
local LiveCraftingHUD = require("CraftingFramework.components.LiveCrafting.LiveCraftingHUD")
local Util = require("CraftingFramework.util.Util")
local logger = Util.createLogger("LiveCraftingMenu")

---@class CraftingFramework.LiveCraftingMenu : CraftingFramework.MenuActivator
---@field navigation CraftingFramework.LiveCraftingNavigation? The navigation controller
---@field hud CraftingFramework.LiveCraftingHUD? The HUD display
---@field keyDownEventId string The event ID for keyDown events
---@field isActive boolean Whether the menu is currently active
local LiveCraftingMenu = {}

---The currently active live crafting menu (singleton)
---@type CraftingFramework.LiveCraftingMenu?
local activeMenu = nil
local suspended

local function clearPending()
    if not suspended then return end
    if suspended.listener then
        event.unregister("CraftingFramework:EndPlacement", suspended.listener)
    end
    suspended = nil
end

event.register("load", function()
    clearPending()
    if activeMenu then activeMenu:close() end
end)

---Create a new live crafting menu instance
---@param menuActivator CraftingFramework.MenuActivator The menu activator configuration
---@return CraftingFramework.LiveCraftingMenu
function LiveCraftingMenu:new(menuActivator)
    local instance = setmetatable(table.copy(menuActivator), { __index = self })
    instance.navigation = nil
    instance.hud = nil
    instance.isActive = false
    instance.keyDownEventId = "LiveCraftingMenu_KeyDown_" .. menuActivator.id
    return instance
end

---Open the live crafting menu
function LiveCraftingMenu:open()
    clearPending()
    logger:debug("Opening Live Crafting Menu: %s", self.id)

    -- Close any existing menu
    if activeMenu then
        activeMenu:close()
    end

    -- Filter recipes to only known ones
    local knownRecipes = {}
    for _, recipe in ipairs(self.recipes) do
        if recipe:isKnown() then
            table.insert(knownRecipes, recipe)
        end
    end

    if #knownRecipes == 0 then
        tes3.messageBox("You don't know any placeable recipes")
        return
    end

    -- Initialize navigation
    self.navigation = LiveCraftingNavigation:new(knownRecipes)

    if not self.navigation:hasRecipes() then
        tes3.messageBox("No placeable recipes available")
        return
    end

    -- Initialize HUD
    self.hud = LiveCraftingHUD:new()
    self.hud:createHUD()

    -- Update HUD with initial state
    self:updateDisplay()

    -- Set active state
    self.isActive = true
    activeMenu = self

    -- Register keyboard events
    self:registerEvents()

    -- Call open callback if provided
    if self.openCallback then
        self:openCallback()
    end

    logger:debug("Live Crafting Menu opened successfully")
end

---Close the live crafting menu
function LiveCraftingMenu:close()
    if suspended and suspended.menu == self then clearPending() end
    logger:debug("Closing Live Crafting Menu")

    if not self.isActive then return end

    -- Unregister keyboard events
    self:unregisterEvents()

    -- Destroy HUD
    if self.hud then
        self.hud:destroyHUD()
        self.hud = nil
    end

    -- Clear navigation
    self.navigation = nil

    -- Clear active state
    self.isActive = false
    if activeMenu == self then
        activeMenu = nil
    end

    -- Call close callback if provided
    if self.closeCallback then
        self:closeCallback()
    end

    logger:debug("Live Crafting Menu closed")
end

---Update the HUD display with current navigation state
function LiveCraftingMenu:updateDisplay()
    if not self.navigation or not self.hud then return end

    local currentRecipe = self.navigation.currentRecipe
    local leftRecipe = self.navigation:peekPreviousRecipe()
    local rightRecipe = self.navigation:peekNextRecipe()
    local category = self.navigation:getCurrentCategory()
    local categoryName = category and category.name or ""

    self.hud:updateHUD(currentRecipe, leftRecipe, rightRecipe, categoryName)
end

---Create a bound keyDown handler and register it
function LiveCraftingMenu:registerEvents()
    logger:debug("Registering events")

    -- Single handler checks all keys internally, avoiding issues with nil scan codes
    ---@param e keyDownEventData
    self._keyDownHandler = function(e)
        if not self.isActive then return end

        local k = e.keyCode
        if k == tes3.scanCode.keyLeft then
            self.navigation:previousRecipe()
            self:updateDisplay()
        elseif k == tes3.scanCode.keyRight then
            self.navigation:nextRecipe()
            self:updateDisplay()
        elseif k == tes3.scanCode.keyUp then
            self.navigation:previousCategory()
            self:updateDisplay()
        elseif k == tes3.scanCode.keyDown then
            self.navigation:nextCategory()
            self:updateDisplay()
        elseif k == tes3.scanCode.enter then
            self:craftCurrent()
        end
    end
    event.register("keyDown", self._keyDownHandler, { priority = 100 })

    ---@param e mouseButtonDownEventData
    self._exitMenuHandler = function(e)
        if e.button == 1 then
            ---right click to exit menu
            self:close()
        end
    end
    event.register("mouseButtonDown", self._exitMenuHandler, { priority = 100 })

    -- Update requirements on simulate to reflect changing conditions (inventory, skills, etc.)
    self._simulateHandler = function()
        if not self.isActive then return end
        if self.hud and self.navigation and self.navigation.currentRecipe then
            self.hud:updateRequirements(self.navigation.currentRecipe)
        end
    end
    event.register("simulate", self._simulateHandler)

end

---Unregister the keyboard handler
function LiveCraftingMenu:unregisterEvents()
    logger:debug("Unregistering keyboard events")
    if self._keyDownHandler then
        event.unregister("keyDown", self._keyDownHandler)
        self._keyDownHandler = nil
    end

    if self._exitMenuHandler then
        event.unregister("mouseButtonDown", self._exitMenuHandler)
        self._exitMenuHandler = nil
    end

    if self._simulateHandler then
        event.unregister("simulate", self._simulateHandler)
        self._simulateHandler = nil
    end
end

---Suspend the menu during placement: tears down HUD and keyboard but preserves navigation state.
function LiveCraftingMenu:suspend()
    logger:debug("Suspending Live Crafting Menu")
    if not self.isActive then return end

    self:unregisterEvents()

    if self.hud then
        self.hud:destroyHUD()
        self.hud = nil
    end

    self.isActive = false
    if activeMenu == self then
        activeMenu = nil
    end
end

---Reopen the menu after placement, restoring the HUD from the preserved navigation state.
function LiveCraftingMenu:reopen()
    logger:debug("Reopening Live Crafting Menu")
    if self.isActive then return end
    if not self.navigation or not self.navigation:hasRecipes() then
        logger:debug("No valid navigation state, cannot reopen")
        return
    end

    if activeMenu then return end

    -- Recreate HUD
    self.hud = LiveCraftingHUD:new()
    self.hud:createHUD()
    self:updateDisplay()

    self.isActive = true
    activeMenu = self

    self:registerEvents()

    logger:debug("Live Crafting Menu reopened")
end

---Craft the currently selected recipe
function LiveCraftingMenu:craftCurrent()
    local recipe = self.navigation and self.navigation.currentRecipe
    if not recipe then return end

    logger:debug("Crafting recipe: %s", recipe.id)

    local canCraft, reason = recipe:meetsAllRequirements()
    if not canCraft then
        tes3.messageBox(reason or "You cannot craft this recipe")
        return
    end

    local menu = self

    clearPending()
    local pending = {menu = self}
    suspended = pending
    local function resume()
        if suspended ~= pending then return end
        clearPending()
        if not activeMenu then menu:reopen() end
    end
    local function onPlacementStarted(handle)
        if suspended ~= pending then return end
        if not handle then return resume() end
        pending.listener = function(e)
            if e.handle == handle then resume() end
        end
        event.register("CraftingFramework:EndPlacement", pending.listener, {priority = -100})
    end

    -- Hide HUD during placement but keep navigation state for reopen
    self:suspend()

    recipe:craft{
        onPlacementStarted = onPlacementStarted,
        onFailure = resume,
        defaultCraftTime = menu.defaultCraftTime,
        timePasses = menu.doesTimePass and menu:doesTimePass() or false,
        defaultSoundType = menu.defaultCraftSoundType
    }
end

---Get the currently active live crafting menu
---@return CraftingFramework.LiveCraftingMenu?
function LiveCraftingMenu.getActiveMenu()
    return activeMenu
end

return LiveCraftingMenu
