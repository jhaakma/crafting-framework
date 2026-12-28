local Util = require("CraftingFramework.util.Util")
local PreviewPane = require("CraftingFramework.components.PreviewPane")
local log = Util.createLogger("LiveCraftingHUD")
local Material = require("CraftingFramework.components.Material")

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
---@field requirementsBlock tes3uiElement? The requirements and materials block
---@field cachedRequirementsState table? Cached state of requirements for change detection
local LiveCraftingHUD = {
    previewSizeActive = 140,
    previewSizeInactive = 80,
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
    requirementsBlock = tes3ui.registerID("LiveCraftingHUD_RequirementsBlock"),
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
    instance.requirementsBlock = nil
    instance.cachedRequirementsState = nil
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
        menu:destroyChildren()
        menu.alpha = 0.8
        menu.paddingAllSides = 12
        menu.disabled = true  -- Allow input to pass through
        menu.absolutePosAlignX = 0.5  -- Center horizontally
        menu.absolutePosAlignY = 0.95  -- Align to bottom
        menu.positionY = -150
        menu.autoWidth = true
        menu.autoHeight = true
        menu.minWidth = 500
        menu.flowDirection = "top_to_bottom"
        menu.childAlignX = 0.5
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
    self.categoryLabel.color = tes3ui.getPalette(tes3.palette.headerColor)

    -- Recipe label
    self.recipeLabel = infoBlock:createLabel({ id = uiids.recipeLabel, text = "" })
    self.recipeLabel.color = {1.0, 1.0, 1.0}

    -- Craftability status label
    self.statusLabel = infoBlock:createLabel({ id = uiids.statusLabel, text = "" })
    self.statusLabel.color = {0.7, 0.7, 0.7}

    -- Preview container (holds 3 previews side by side)
    local previewContainer = menu:createBlock({ id = uiids.previewContainer })
    previewContainer.flowDirection = "left_to_right"
    previewContainer.autoWidth = true
    previewContainer.autoHeight = true
    previewContainer.childAlignY = 0.5
    previewContainer.childAlignX = 0.5
    previewContainer.paddingTop = 10

    -- Left preview (smaller)
    local leftPreviewBlock = previewContainer:createThinBorder({ id = uiids.leftPreviewBlock })
    leftPreviewBlock.autoHeight = true
    leftPreviewBlock.autoWidth = true
    leftPreviewBlock.paddingAllSides = self.previewSizeInactive * 0.3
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
    centerPreviewBlock.paddingAllSides = self.previewSizeActive * 0.3

    self.centerPreview = PreviewPane:new({
        width = self.previewSizeActive,
        height = self.previewSizeActive,
        parentElement = centerPreviewBlock
    })
    self.centerPreview:create()

    -- Right preview (smaller)
    local rightPreviewBlock = previewContainer:createThinBorder({ id = uiids.rightPreviewBlock })
    rightPreviewBlock.autoHeight = true
    rightPreviewBlock.autoWidth = true
    rightPreviewBlock.paddingAllSides = self.previewSizeInactive * 0.3

    self.rightPreviewBlock = rightPreviewBlock

    self.rightPreview = PreviewPane:new({
        width = self.previewSizeInactive,
        height = self.previewSizeInactive,
        parentElement = rightPreviewBlock
    })
    self.rightPreview:create()


    -- Requirements block
    local requirementsBlock = menu:createBlock({ id = uiids.requirementsBlock })
    requirementsBlock.flowDirection = "left_to_right"
    requirementsBlock.autoHeight = true
    requirementsBlock.autoWidth = true
    requirementsBlock.paddingAllSides = 10
    requirementsBlock.childAlignX = 0.5
    requirementsBlock.minHeight = 130
    self.requirementsBlock = requirementsBlock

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
    self:updateStatusLabel(currentRecipe)

    -- Update center preview
    if self.centerPreview and currentRecipe then
        self.centerPreview:updatePreview({
            previewImage = currentRecipe.previewImage,
            previewMesh = currentRecipe.previewMesh,
            item = tes3.getObject(currentRecipe.craftable.id),
            rotationAxis = currentRecipe.rotationAxis,
            previewHeight = currentRecipe.craftable.previewHeight or currentRecipe.previewHeight,
            previewScale = currentRecipe.craftable.previewScale,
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
                previewHeight = leftRecipe.craftable.previewHeight or leftRecipe.previewHeight,
                previewScale = leftRecipe.craftable.previewScale,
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
                previewHeight = rightRecipe.craftable.previewHeight or rightRecipe.previewHeight,
                previewScale = rightRecipe.craftable.previewScale,
            })
        else
            self.rightPreview:clearPreview()
        end
    end

    -- Update requirements (force update on full HUD update)
    self:updateRequirements(currentRecipe, true)

    -- Update layout
    if self.hudElement then
        self.hudElement:updateLayout()
    end
end

---Check if requirements have changed since last check
---@param recipe CraftingFramework.Recipe? The current recipe
---@return boolean changed
function LiveCraftingHUD:requirementsChanged(recipe)
    if not recipe then
        local changed = self.cachedRequirementsState ~= nil
        if changed then
            self.cachedRequirementsState = nil
        end
        return changed
    end

    local Material = require("CraftingFramework.components.Material")
    local currentState = { recipe = recipe }
    currentState.canCraft, currentState.reason = recipe:meetsAllRequirements()

    -- Check materials
    if recipe.materials then
        for i, materialReq in ipairs(recipe.materials) do
            local material = Material.getMaterial(materialReq.material)
            if material and material:hasValidIngredient() then
                currentState["mat_" .. i] = material:checkHasIngredient(materialReq.count)
            end
        end
    end

    -- Check skills
    if recipe.skillRequirements then
        for i, skillReq in ipairs(recipe.skillRequirements) do
            local current = skillReq:getCurrent()
            if current then
                currentState["value_" .. i] = current
                currentState["skill_" .. i] = skillReq:check()
            end
        end
    end

    -- Check tools
    if recipe.toolRequirements then
        for i, toolReq in ipairs(recipe.toolRequirements) do
            currentState["tool_" .. i] = toolReq:hasTool()
        end
    end

    -- Check custom requirements
    if recipe.customRequirements then
        for i, customReq in ipairs(recipe.customRequirements) do
            if customReq.showInMenu ~= false then
                currentState["custom_" .. i] = customReq:check()
            end
        end
    end

    -- Compare with cached state
    if not self.cachedRequirementsState then
        self.cachedRequirementsState = currentState
        return true
    end

    for key, value in pairs(currentState) do
        if self.cachedRequirementsState[key] ~= value then
            self.cachedRequirementsState = currentState
            return true
        end
    end

    for key in pairs(self.cachedRequirementsState) do
        if currentState[key] == nil then
            self.cachedRequirementsState = currentState
            return true
        end
    end

    return false
end

---@param parent tes3uiElement
local function createRequirementBlock(parent)
    local block = parent:createBlock()
    block.flowDirection = "top_to_bottom"
    block.autoHeight = true
    block.minWidth = 200
    block.autoWidth = true
    block.childAlignX = 0.5
    block.paddingLeft = 5
    block.paddingRight = 5
    return block
end


---Update the requirements section with current recipe data
---@param recipe CraftingFramework.Recipe? The current recipe
---@param forceUpdate boolean? Force update even if requirements haven't changed
function LiveCraftingHUD:updateRequirements(recipe, forceUpdate)
    if not self.requirementsBlock then return end

    -- Check if requirements changed (always call to update cache, but ignore result if forcing)
    local changed = self:requirementsChanged(recipe)
    if not forceUpdate and not changed then
        return
    end

    -- Clear existing requirements
    self.requirementsBlock:destroyChildren()

    if not recipe then return end

    -- Materials section
    if recipe.materials and #recipe.materials > 0 then
        local matBlock = createRequirementBlock(self.requirementsBlock)
        local materialsLabel = matBlock:createLabel({ text = "Materials:" })
        materialsLabel.color = tes3ui.getPalette(tes3.palette.headerColor)

        for _, materialReq in ipairs(recipe.materials) do
            local material = Material.getMaterial(materialReq.material)
            if material and material:hasValidIngredient() then
                local materialText = string.format("%s x %G", material:getName(), materialReq.count)
                local label = matBlock:createLabel({ text = materialText })

                -- Color based on availability
                if material:checkHasIngredient(materialReq.count) then
                    label.color = {0.4, 0.9, 0.4}  -- Green if available
                else
                    label.color = {0.9, 0.4, 0.4}  -- Red if not available
                end
            end
        end
    end

    -- Skill requirements section
    if recipe.skillRequirements and #recipe.skillRequirements > 0 then
        for _, skillReq in ipairs(recipe.skillRequirements) do
            local current = skillReq:getCurrent()
            if current then
                local skillsBlock = createRequirementBlock(self.requirementsBlock)

                local skillsLabel = skillsBlock:createLabel({ text = "Skills:" })
                skillsLabel.color = tes3ui.getPalette(tes3.palette.headerColor)

                local skillName = skillReq:getSkillName()
                local required = skillReq.requirement
                local skillText = string.format("%s: %d/%d", skillName, current, required)
                local label = skillsBlock:createLabel({ text = skillText })

                -- Color based on meeting requirement
                if skillReq:check() then
                    label.color = {0.4, 0.9, 0.4}  -- Green if met
                else
                    label.color = {0.9, 0.4, 0.4}  -- Red if not met
                end
            end
        end
    end

    -- Tool requirements section
    if recipe.toolRequirements and #recipe.toolRequirements > 0 then
        local toolsBlock = createRequirementBlock(self.requirementsBlock)

        local toolsLabel = toolsBlock:createLabel({ text = "Tools:" })
        toolsLabel.color = tes3ui.getPalette(tes3.palette.headerColor)

        for _, toolReq in ipairs(recipe.toolRequirements) do
            local tool = toolReq.tool
            if tool then
                local toolText = "  " .. tool.name
                if toolReq.count and toolReq.count > 1 then
                    toolText = string.format("%s x %G", tool.name, toolReq.count)
                end
                if toolReq.equipped then
                    toolText = toolText .. " (Must be equipped)"
                end

                local label = toolsBlock:createLabel({ text = toolText })

                -- Color based on availability
                if toolReq:hasTool() then
                    label.color = {0.4, 0.9, 0.4}  -- Green if available
                else
                    label.color = {0.9, 0.4, 0.4}  -- Red if not available
                end
            end
        end
    end

    -- Custom requirements section
    if recipe.customRequirements and #recipe.customRequirements > 0 then
        local hasVisibleRequirements = false
        for _, customReq in ipairs(recipe.customRequirements) do
            if customReq.showInMenu ~= false then
                hasVisibleRequirements = true
                break
            end
        end
        if hasVisibleRequirements then
            local customBlock = createRequirementBlock(self.requirementsBlock)

            local customLabel = customBlock:createLabel({ text = "Requirements:" })
            customLabel.color = tes3ui.getPalette(tes3.palette.headerColor)

            for _, customReq in ipairs(recipe.customRequirements) do
                if customReq.showInMenu ~= false then
                    local reqText = customReq:getLabel()
                    local label = customBlock:createLabel({ text = reqText })

                    -- Color based on meeting requirement
                    local meetsReq = customReq:check()
                    if meetsReq then
                        label.color = {0.4, 0.9, 0.4}  -- Green if met
                    else
                        label.color = {0.9, 0.4, 0.4}  -- Red if not met
                    end
                end
            end
        end
    end

    --update status label
    self:updateStatusLabel(recipe)

    --update
    if self.hudElement then
        self.hudElement:updateLayout()
    end
end

---@param recipe CraftingFramework.Recipe
function LiveCraftingHUD:updateStatusLabel(recipe)
    if self.statusLabel then
        if recipe then
            local state = self.cachedRequirementsState
            local canCraft, reason
            if state and state.recipe == recipe then
                canCraft, reason = state.canCraft, state.reason
            else
                canCraft, reason = recipe:meetsAllRequirements()
            end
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
    self.requirementsBlock = nil
    self.cachedRequirementsState = nil
end

---Check if the HUD is currently active
---@return boolean
function LiveCraftingHUD:isActive()
    return self.hudElement ~= nil
end

return LiveCraftingHUD
