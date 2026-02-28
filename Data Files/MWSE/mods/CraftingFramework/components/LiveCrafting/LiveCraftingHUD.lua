local Util = require("CraftingFramework.util.Util")
local PreviewPane = require("CraftingFramework.components.PreviewPane")
local log = Util.createLogger("LiveCraftingHUD")

---@class CraftingFramework.LiveCraftingHUD
---@field hudElement tes3uiElement? The root HUD element
---@field centerPreview CraftingFramework.PreviewPane? The center preview pane
---@field leftPreview CraftingFramework.PreviewPane? The left preview pane
---@field rightPreview CraftingFramework.PreviewPane? The right preview pane
---@field leftPreviewBlock tes3uiElement? Parent block for the left preview
---@field rightPreviewBlock tes3uiElement? Parent block for the right preview
---@field categoryLabel tes3uiElement? The category name label
---@field recipeLabel tes3uiElement? The recipe name label
---@field statusLabel tes3uiElement? Craftability status label
local LiveCraftingHUD = {
    previewSizeActive = 150,
    previewSizeInactive = 50,
}



local uiids = {
    hudMenu = tes3ui.registerID("LiveCraftingHUD_Menu"),
    previewContainer = tes3ui.registerID("LiveCraftingHUD_PreviewContainer"),
    centerPreviewBlock = tes3ui.registerID("LiveCraftingHUD_CenterPreview"),
    leftPreviewBlock = tes3ui.registerID("LiveCraftingHUD_LeftPreview"),
    rightPreviewBlock = tes3ui.registerID("LiveCraftingHUD_RightPreview"),
    infoBlock = tes3ui.registerID("LiveCraftingHUD_InfoBlock"),
    categoryLabel = tes3ui.registerID("LiveCraftingHUD_CategoryLabel"),
    recipeLabel = tes3ui.registerID("LiveCraftingHUD_RecipeLabel"),
    statusLabel = tes3ui.registerID("LiveCraftingHUD_StatusLabel"),
}

---Create a new HUD instance
---@return CraftingFramework.LiveCraftingHUD
function LiveCraftingHUD:new()
    local instance = setmetatable({}, { __index = self })
    instance.hudElement = nil
    instance.centerPreview = nil
    instance.leftPreview = nil
    instance.rightPreview = nil
    instance.leftPreviewBlock = nil
    instance.rightPreviewBlock = nil
    instance.statusLabel = nil
    return instance
end

---Create the HUD UI elements
function LiveCraftingHUD:createHUD()
    log:debug("Creating Live Crafting HUD")

    -- Remove existing HUD if present
    self:destroyHUD()

    -- Find or create help layer menu
    local menu = tes3ui.findHelpLayerMenu(uiids.hudMenu)

    if menu then
        menu:destroyChildren()
    else
        menu = tes3ui.createHelpLayerMenu({ id = uiids.hudMenu, fixedFrame = true })
        menu.disabled = true  -- Allow input to pass through
        menu.absolutePosAlignX = 0.5  -- Center horizontally
        menu.absolutePosAlignY = 0.95  -- Align to bottom
        menu.positionY = -150
        menu.autoWidth = true
        menu.autoHeight = true
        menu.minWidth = 500
        menu.flowDirection = "top_to_bottom"
        menu:getContentElement().childAlignX = 0.5
    end

    self.hudElement = menu

    -- Info block (category and recipe name)
    local infoBlock = menu:createBlock({ id = uiids.infoBlock })
    infoBlock.flowDirection = "top_to_bottom"
    infoBlock.autoHeight = true
    infoBlock.autoWidth = true
    infoBlock.childAlignX = 0.5

    -- Category label
    self.categoryLabel = infoBlock:createLabel({ id = uiids.categoryLabel, text = "" })
    self.categoryLabel.color = {0.8, 0.8, 0.5}

    -- Recipe label
    self.recipeLabel = infoBlock:createLabel({ id = uiids.recipeLabel, text = "" })
    self.recipeLabel.color = {1.0, 1.0, 1.0}

    -- Craftability status label
    self.statusLabel = infoBlock:createLabel({ id = uiids.statusLabel, text = "" })
    self.statusLabel.color = {0.7, 0.7, 0.7}

    -- Preview container (holds 3 previews side by side)
    local previewContainer = menu:createBlock({ id = uiids.previewContainer })
    previewContainer.flowDirection = "left_to_right"
    previewContainer.width = self.previewSizeActive * 3
    previewContainer.autoHeight = true
    previewContainer.childAlignY = 0.5
    previewContainer.childAlignX = 0.5
    previewContainer.paddingTop = 10

    -- Left preview (smaller)
    local leftPreviewBlock = previewContainer:createBlock({ id = uiids.leftPreviewBlock })
    leftPreviewBlock.autoHeight = true
    leftPreviewBlock.autoWidth = true
    leftPreviewBlock.paddingAllSides = 25
    self.leftPreviewBlock = leftPreviewBlock

    self.leftPreview = PreviewPane:new({
        width = self.previewSizeInactive,
        height = self.previewSizeInactive,
        parentElement = leftPreviewBlock
    })
    self.leftPreview:create()

    -- Center preview (larger)
    local centerPreviewBlock = previewContainer:createThinBorder({ id = uiids.centerPreviewBlock })
    centerPreviewBlock.autoHeight = true
    centerPreviewBlock.autoWidth = true
    centerPreviewBlock.paddingAllSides = self.previewSizeActive * 0.25

    self.centerPreview = PreviewPane:new({
        width = self.previewSizeActive,
        height = self.previewSizeActive,
        parentElement = centerPreviewBlock
    })
    self.centerPreview:create()

    -- Right preview (smaller)
    local rightPreviewBlock = previewContainer:createBlock({ id = uiids.rightPreviewBlock })
    rightPreviewBlock.autoHeight = true
    rightPreviewBlock.autoWidth = true
    rightPreviewBlock.paddingAllSides = self.previewSizeInactive * 0.25

    self.rightPreviewBlock = rightPreviewBlock

    self.rightPreview = PreviewPane:new({
        width = self.previewSizeInactive,
        height = self.previewSizeInactive,
        parentElement = rightPreviewBlock
    })
    self.rightPreview:create()

    -- Help text
    local helpLine = menu:createLabel({ text = "Left/Right: Navigate | Up/Down: Category | Enter: Craft | Right Click: Exit" })
    helpLine.color = {0.5, 0.5, 0.5}
    helpLine.paddingTop = 10

    menu.visible = true
    menu:updateLayout()
    log:debug("HUD created successfully")
end

---Update the HUD with current recipe data
---@param currentRecipe CraftingFramework.Recipe? The current recipe
---@param leftRecipe CraftingFramework.Recipe? The left (previous) recipe
---@param rightRecipe CraftingFramework.Recipe? The right (next) recipe
---@param categoryName string? The current category name
function LiveCraftingHUD:updateHUD(currentRecipe, leftRecipe, rightRecipe, categoryName)
    if not self.hudElement then return end

    log:debug("Updating HUD")

    -- Update labels
    if self.categoryLabel then
        self.categoryLabel.text = categoryName or "Unknown Category"
    end

    if self.recipeLabel then
        self.recipeLabel.text = currentRecipe and currentRecipe.craftable:getName() or "No Recipe"
    end

    -- Update craftability status
    if self.statusLabel then
        if currentRecipe then
            local canCraft, reason = currentRecipe:meetsAllRequirements()
            if canCraft then
                self.statusLabel.text = "Can craft"
                self.statusLabel.color = { 0.4, 0.9, 0.4 }
                if self.recipeLabel then
                    self.recipeLabel.color = { 1.0, 1.0, 1.0 }
                end
            else
                self.statusLabel.text = reason or "Cannot craft"
                self.statusLabel.color = { 0.9, 0.4, 0.4 }
                if self.recipeLabel then
                    self.recipeLabel.color = { 0.8, 0.6, 0.6 }
                end
            end
        else
            self.statusLabel.text = ""
        end
    end

    -- Update center preview
    if self.centerPreview and currentRecipe then
        self.centerPreview:updatePreview({
            previewImage = currentRecipe.previewImage,
            previewMesh = currentRecipe.previewMesh,
            item = tes3.getObject(currentRecipe.craftable.id),
            rotationAxis = currentRecipe.rotationAxis,
            previewHeight = currentRecipe.previewHeight
        })
    end

    -- Update left preview
    -- Always keep the block visible so layout width is preserved;
    -- clearPreview() empties the content while holding the reserved space.
    if self.leftPreview then
        if leftRecipe then
            self.leftPreview:updatePreview({
                previewImage = leftRecipe.previewImage,
                previewMesh = leftRecipe.previewMesh,
                item = tes3.getObject(leftRecipe.craftable.id),
                rotationAxis = leftRecipe.rotationAxis,
                previewHeight = leftRecipe.previewHeight
            })
        else
            self.leftPreview:clearPreview()
        end
    end

    -- Update right preview
    if self.rightPreview then
        if rightRecipe then
            self.rightPreview:updatePreview({
                previewImage = rightRecipe.previewImage,
                previewMesh = rightRecipe.previewMesh,
                item = tes3.getObject(rightRecipe.craftable.id),
                rotationAxis = rightRecipe.rotationAxis,
                previewHeight = rightRecipe.previewHeight
            })
        else
            self.rightPreview:clearPreview()
        end
    end

    -- Update layout
    if self.hudElement then
        self.hudElement:updateLayout()
    end
end

---Destroy the HUD and clean up resources
function LiveCraftingHUD:destroyHUD()
    log:debug("Destroying Live Crafting HUD")

    -- Clean up preview panes
    if self.centerPreview then
        self.centerPreview:destroy()
        self.centerPreview = nil
    end

    if self.leftPreview then
        self.leftPreview:destroy()
        self.leftPreview = nil
    end

    if self.rightPreview then
        self.rightPreview:destroy()
        self.rightPreview = nil
    end

    -- Remove HUD element
    if self.hudElement then
        self.hudElement:destroy()
        self.hudElement = nil
    end

    self.categoryLabel = nil
    self.recipeLabel = nil
    self.statusLabel = nil
    self.leftPreviewBlock = nil
    self.rightPreviewBlock = nil
end

---Check if the HUD is currently active
---@return boolean
function LiveCraftingHUD:isActive()
    return self.hudElement ~= nil
end

return LiveCraftingHUD
