local Util = require("CraftingFramework.util.Util")
local log = Util.createLogger("LiveCraftingNavigation")

---@class CraftingFramework.LiveCraftingNavigation.Category
---@field name string The name of the category
---@field recipes CraftingFramework.Recipe[] The recipes in the category
---@field currentIndex number The current recipe index within this category

---@class CraftingFramework.LiveCraftingNavigation
---@field categories CraftingFramework.LiveCraftingNavigation.Category[]
---@field currentCategoryIndex number The index of the current category
---@field currentRecipe CraftingFramework.Recipe? The currently selected recipe
local LiveCraftingNavigation = {}

---Create a new navigation instance
---@param recipes CraftingFramework.Recipe[] The list of recipes to navigate
---@return CraftingFramework.LiveCraftingNavigation
function LiveCraftingNavigation:new(recipes)
    local instance = setmetatable({}, { __index = self })
    instance.categories = {}
    instance.currentCategoryIndex = 1
    instance:buildCategories(recipes)
    instance:updateCurrentRecipe()
    return instance
end

---Filter recipes to only include placeable ones
---@param recipes CraftingFramework.Recipe[]
---@return CraftingFramework.Recipe[]
function LiveCraftingNavigation:filterPlaceableRecipes(recipes)
    local placeable = {}
    for _, recipe in ipairs(recipes) do
        -- Only include recipes that are NOT carryable (meaning they are placeable)
        if recipe.craftable and not recipe.craftable:isCarryable() then
            table.insert(placeable, recipe)
        end
    end
    return placeable
end

---Build categories from recipes
---@param recipes CraftingFramework.Recipe[]
function LiveCraftingNavigation:buildCategories(recipes)
    log:debug("Building categories from %d recipes", #recipes)

    -- Filter to only placeable recipes
    local placeableRecipes = self:filterPlaceableRecipes(recipes)
    log:debug("Found %d placeable recipes", #placeableRecipes)

    -- Group recipes by category
    local categoryMap = {}
    for _, recipe in ipairs(placeableRecipes) do
        local categoryName = recipe.category or "Other"
        if not categoryMap[categoryName] then
            categoryMap[categoryName] = {
                name = categoryName,
                recipes = {},
                currentIndex = 1
            }
        end
        table.insert(categoryMap[categoryName].recipes, recipe)
    end

    -- Convert to sorted array
    self.categories = {}
    for _, category in pairs(categoryMap) do
        table.insert(self.categories, category)
    end

    -- Sort categories alphabetically
    table.sort(self.categories, function(a, b)
        return a.name < b.name
    end)

    log:debug("Created %d categories", #self.categories)
end

---Update the current recipe based on navigation state
function LiveCraftingNavigation:updateCurrentRecipe()
    if #self.categories == 0 then
        self.currentRecipe = nil
        return
    end

    local category = self.categories[self.currentCategoryIndex]
    if category and #category.recipes > 0 then
        self.currentRecipe = category.recipes[category.currentIndex]
    else
        self.currentRecipe = nil
    end
end

---Get the current category
---@return CraftingFramework.LiveCraftingNavigation.Category?
function LiveCraftingNavigation:getCurrentCategory()
    return self.categories[self.currentCategoryIndex]
end

---Move to the next recipe
function LiveCraftingNavigation:nextRecipe()
    local category = self:getCurrentCategory()
    if not category or #category.recipes == 0 then return end

    category.currentIndex = category.currentIndex + 1
    if category.currentIndex > #category.recipes then
        category.currentIndex = 1
    end

    self:updateCurrentRecipe()
    log:debug("Moved to next recipe: %s", self.currentRecipe and self.currentRecipe.id or "none")
end

---Move to the previous recipe
function LiveCraftingNavigation:previousRecipe()
    local category = self:getCurrentCategory()
    if not category or #category.recipes == 0 then return end

    category.currentIndex = category.currentIndex - 1
    if category.currentIndex < 1 then
        category.currentIndex = #category.recipes
    end

    self:updateCurrentRecipe()
    log:debug("Moved to previous recipe: %s", self.currentRecipe and self.currentRecipe.id or "none")
end

---Move to the next category
function LiveCraftingNavigation:nextCategory()
    if #self.categories == 0 then return end

    self.currentCategoryIndex = self.currentCategoryIndex + 1
    if self.currentCategoryIndex > #self.categories then
        self.currentCategoryIndex = 1
    end

    self:updateCurrentRecipe()
    log:debug("Moved to next category: %s", self:getCurrentCategory().name)
end

---Move to the previous category
function LiveCraftingNavigation:previousCategory()
    if #self.categories == 0 then return end

    self.currentCategoryIndex = self.currentCategoryIndex - 1
    if self.currentCategoryIndex < 1 then
        self.currentCategoryIndex = #self.categories
    end

    self:updateCurrentRecipe()
    log:debug("Moved to previous category: %s", self:getCurrentCategory().name)
end

---Get the next recipe (for preview purposes, doesn't change selection).
---Returns nil when there is only one recipe (wrap would land on current).
---@return CraftingFramework.Recipe?
function LiveCraftingNavigation:peekNextRecipe()
    local category = self:getCurrentCategory()
    if not category or #category.recipes == 0 then return nil end

    local nextIndex = category.currentIndex + 1
    if nextIndex > #category.recipes then
        nextIndex = 1
    end

    -- Don't show a duplicate of the current recipe
    if nextIndex == category.currentIndex then return nil end

    return category.recipes[nextIndex]
end

---Get the previous recipe (for preview purposes, doesn't change selection).
---Returns nil only when there is exactly 1 recipe (wrap would land on current).
---With 2 recipes both sides intentionally show the same unselected recipe.
---@return CraftingFramework.Recipe?
function LiveCraftingNavigation:peekPreviousRecipe()
    local category = self:getCurrentCategory()
    if not category or #category.recipes == 0 then return nil end

    local prevIndex = category.currentIndex - 1
    if prevIndex < 1 then
        prevIndex = #category.recipes
    end

    -- Don't show a duplicate of the current recipe (only happens with 1 recipe)
    if prevIndex == category.currentIndex then return nil end

    return category.recipes[prevIndex]
end

---Check if there are any recipes available
---@return boolean
function LiveCraftingNavigation:hasRecipes()
    return #self.categories > 0 and self.currentRecipe ~= nil
end

return LiveCraftingNavigation
