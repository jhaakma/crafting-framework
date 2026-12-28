local Util = require("CraftingFramework.util.Util")
local log = Util.createLogger("PreviewPane")

---@class CraftingFramework.PreviewPane.config
---@field width number The width of the preview pane
---@field height number The height of the preview pane
---@field yOffset number? The Y offset for positioning the preview (optional, defaults to 0)
---@field parentElement tes3uiElement The parent UI element to attach the preview to

---@class CraftingFramework.PreviewPane.PreviewData
---@field previewImage string? Path to preview image
---@field previewMesh string? Path to preview mesh
---@field item tes3object|tes3armor|tes3weapon? The item object for rotation logic
---@field rotationAxis craftingFrameworkRotationAxis? Override rotation axis
---@field previewHeight number? Additional height offset for the preview
---@field previewScale number? Multiplier applied after fitting the mesh

---@class CraftingFramework.PreviewPane
---@field width number
---@field height number
---@field yOffset number
---@field parentElement tes3uiElement
---@field previewBorder tes3uiElement?
---@field previewBlock tes3uiElement?
---@field nifElement tes3uiElement?
---@field rotationAxis craftingFrameworkRotationAxis
---@field updateVersion number Counter to track update operations
---@field rotationCallback function? The rotation event callback function
local PreviewPane = {}

local uiids = {
    previewBorder = "PreviewPane_Border",
    nifPreviewBlock = "PreviewPane_NifBlock",
    nif = "PreviewPane_Nif",
    previewImage = "PreviewPane_Image",
}

local m1 = tes3matrix33.new()
local m2 = tes3matrix33.new()

---Create a new PreviewPane instance
---@param config CraftingFramework.PreviewPane.config
---@return CraftingFramework.PreviewPane
function PreviewPane:new(config)
    local instance = setmetatable({}, { __index = self })
    instance.width = config.width or 200
    instance.height = config.height or 200
    -- Default yOffset to center of preview pane if not specified
    instance.yOffset = config.yOffset or (instance.height / 2)
    instance.parentElement = config.parentElement
    instance.rotationAxis = 'z'
    instance.updateVersion = 0
    instance.rotationCallback = nil
    return instance
end

---Remove collision nodes from a scene node
---@param sceneNode niNode
function PreviewPane:removeCollision(sceneNode)
    for node in Util.traverseRoots{sceneNode} do
        if node:isInstanceOfType(tes3.niType.RootCollisionNode) then
            node.appCulled = true
        end
    end
end

---Get the rotation axis for an item
---@param item tes3object|tes3armor? The item to determine rotation for
---@param rotationAxisOverride craftingFrameworkRotationAxis? Override rotation axis
---@param isSheathMesh boolean
---@return craftingFrameworkRotationAxis
function PreviewPane:getRotationAxis(item, rotationAxisOverride, isSheathMesh)
    if not item then return 'z' end

    local rotationObjectTypes = {
        [tes3.objectType.weapon] = 'y',
        [tes3.objectType.ammunition] = 'y',
        [tes3.objectType.lockpick] = 'y',
        [tes3.objectType.probe] = 'y',
    }
    local clothingSlots = {
        [tes3.clothingSlot.amulet] = 'y'
    }
    local armorSlots = {
       -- [tes3.armorSlot.cuirass] = 'y',
    }

    if item.objectType == tes3.objectType.weapon and isSheathMesh then
        return '-y'
    elseif rotationAxisOverride then
        return rotationAxisOverride
    elseif rotationObjectTypes[item.objectType] then
        return rotationObjectTypes[item.objectType]
    elseif item.objectType == tes3.objectType.clothing and clothingSlots[item.slot] then
        return clothingSlots[item.slot]
    elseif item.objectType == tes3.objectType.armor and armorSlots[item.slot] then
        return armorSlots[item.slot]
    else
        return 'z'
    end
end

---Update the preview with an image
---@param imagePath string Path to the image
function PreviewPane:updatePreviewImage(imagePath)
    -- Increment version to invalidate any pending callbacks
    self.updateVersion = self.updateVersion + 1
    local currentVersion = self.updateVersion

    timer.frame.delayOneFrame(function()
        -- Check if this callback is still valid
        if currentVersion ~= self.updateVersion then
            log:debug("Skipping stale image update callback")
            return
        end

        -- Validate that preview elements still exist and are attached
        if not self.previewBlock or not self.previewBlock.parent then
            log:debug("Preview Block no longer valid, skipping image creation")
            return
        end
        if not self.previewBorder or not self.previewBorder.parent then
            log:debug("Preview Border no longer valid, skipping image creation")
            return
        end

        log:assert(type(imagePath) == "string", "No preview image found")
        local previewImage = self.previewBlock:createImage{
            id = uiids.previewImage,
            path = imagePath
        }
        previewImage.width = self.width
        previewImage.height = self.height
        previewImage.absolutePosAlignX = 0
        previewImage.absolutePosAlignY = 0
        previewImage.scaleMode = true
    end)
end

---Update the preview with a 3D mesh
---@param data CraftingFramework.PreviewPane.PreviewData
function PreviewPane:updatePreviewMesh(data)
    local item = data.item
    if item == nil and not data.previewMesh then
        log:debug("No item or preview mesh, nothing to render")
        return
    end

    --[[
        Morrowind UI has a weird bug where if a mesh does not have two parent
            niNodes above the trishape, it will be rendered incorrectly.

        To get around this, we create the UI Nif with an empty niNode, then
            attach the object's mesh as a child of that.
    ]]
    -- Update parent layouts to ensure proper positioning before creating the nif
    self.parentElement:getTopLevelMenu():updateLayout()


    local nif = self.previewBlock:createNif{ id = uiids.nif, path = "craftingFramework\\empty.nif"}
    if not nif then
        log:error("No nif found")
        return
    end
    self.nifElement = nif

    local mesh = data.previewMesh or (item and item.mesh)
    if not mesh then
        log:error("No mesh found")
        return
    end

    local isSheathMesh = false
    --Get sheath mesh if item is a weapon
    if item and item.objectType == tes3.objectType.weapon then
        local sheathMesh = mesh:sub(1, -5) .. "_sh.nif"
        if tes3.getFileExists("meshes\\" .. sheathMesh) then
            mesh = sheathMesh
            isSheathMesh = true
        end
    end

    --Avoid popups/CTDs if the mesh is missing.
    if not tes3.getFileExists(string.format("Meshes\\%s", mesh)) then
        log:error("Mesh does not exist: %s", mesh)
        return
    end
    log:debug("Loading mesh: %s", mesh)
    local childNif = tes3.loadMesh(mesh, false)
    log:debug("Mesh loaded: %s", childNif)
    if not childNif then
        log:error("No child nif found")
        return
    end

    --Update the layout so the sceneNode becomes available
    self.previewBlock:updateLayout()
    local node = nif.sceneNode ---@type niNode
    --Attach the object's mesh to the empty niNode
    node:attachChild(childNif)

    --Remove parts of the mesh that interfere with bounding box calculations
    Util.removeLight(node)
    self:removeCollision(node)
    node:update()

    --get size from bounding box
    local maxDimension
    local bb = node:createBoundingBox()
    local height = bb.max.z - bb.min.z
    local width = bb.max.y - bb.min.y
    local depth = bb.max.x - bb.min.x
    maxDimension = math.max(width, depth, height)

    --Scale mesh to fit in preview pane (use 80% of height to leave some margin)
    local smallestDimension = math.min(self.width, self.height)
    local targetHeight = smallestDimension * 0.8
    node.scale = targetHeight / math.max(maxDimension, 0.001) * (data.previewScale or 1)

    do --add properties
        ---@diagnostic disable-next-line: undefined-field
        local vertexColorProperty = niVertexColorProperty.new()
        vertexColorProperty.name = "vcol yo"
        vertexColorProperty.source = 2
        node:attachProperty(vertexColorProperty)

        ---@diagnostic disable-next-line: undefined-global
        local zBufferProperty = niZBufferProperty.new()
        zBufferProperty.name = "zbuf yo"
        zBufferProperty:setFlag(true, 0)
        zBufferProperty:setFlag(true, 1)
        node:attachProperty(zBufferProperty)
    end

    do --Apply rotation and positioning
        self.rotationAxis = self:getRotationAxis(item, data.rotationAxis, isSheathMesh)

        -- Calculate offset to center the mesh vertically
        -- The offset needs to account for where the mesh's origin is relative to its bounding box
        local verticalCenter = 0
        local offset = 0

        if self.rotationAxis == 'x' then
            m1:toRotationZ(math.rad(-15))
            -- Center the mesh: calculate midpoint of bounding box
            verticalCenter = (bb.min.x + bb.max.x) / 2
            -- Offset to center it in view, scaled by node scale
            offset = -verticalCenter * node.scale
            m2:toRotationY(math.rad(90))
        elseif self.rotationAxis == 'y' then
            m1:toRotationZ(math.rad(-15))
            verticalCenter = (bb.min.y + bb.max.y) / 2
            offset = -verticalCenter * node.scale
            m2:toRotationX(math.rad(270))
        elseif self.rotationAxis == 'z' then
            m1:toRotationX(math.rad(-15))
            verticalCenter = (bb.min.z + bb.max.z) / 2
            offset = -verticalCenter * node.scale
            m2:toIdentity()
        --Vertically flipped
        elseif self.rotationAxis == '-x' then
            m1:toRotationZ(math.rad(15))
            verticalCenter = (bb.min.x + bb.max.x) / 2
            offset = -verticalCenter * node.scale
            m2:toRotationY(math.rad(-90))
        elseif self.rotationAxis == '-y' then
            m1:toRotationZ(math.rad(15))
            verticalCenter = (bb.min.y + bb.max.y) / 2
            offset = -verticalCenter * node.scale
            m2:toRotationX(math.rad(90))
        elseif self.rotationAxis == '-z' then
            m1:toRotationX(math.rad(15))
            verticalCenter = (bb.min.z + bb.max.z) / 2
            offset = -verticalCenter * node.scale
            m2:toIdentity()
        end

        -- Pull the mesh toward the camera to make it visible
        -- Scale this by the preview pane size for consistency

        log:debug("Applying offset with previewHeight=%s", data.previewHeight or "nil")
        node.translation = tes3vector3.new(
            node.translation.x,
            node.translation.y,
            node.translation.z + offset
        )
        node.rotation = node.rotation * m1:copy() * m2:copy()
        -- Apply previewHeight via childOffsetY, which actually affects screen position
        self.previewBlock.childOffsetY = (self.yOffset - self.height) + (data.previewHeight or 0)
    end
    node.appCulled = false
    node:updateProperties()
    node:update()

    -- Start rotation
    self:startRotation()
end

---Update the preview pane with preview data
---@param data CraftingFramework.PreviewPane.PreviewData? Preview data (nil to hide)
function PreviewPane:updatePreview(data)
    log:debug("Updating preview pane with previewHeight=%s", data and data.previewHeight or "nil")

    if not self.previewBlock then
        log:debug("No preview block found")
        return
    end

    if not data or (not data.previewImage and not data.previewMesh and not data.item) then
        log:debug("No preview data, hiding preview pane")
        self:stopRotation()
        if self.previewBorder then
            self.previewBorder.visible = false
        end
        return
    end

    if self.previewBorder then
        self.previewBorder.visible = true
    end

    -- Stop rotation before destroying children (in case we're switching from mesh to image)
    self:stopRotation()
    self.previewBlock:destroyChildren()

    if data.previewImage then
        self:updatePreviewImage(data.previewImage)
    else
        self:updatePreviewMesh(data)
    end
end

---Create the preview pane UI element
function PreviewPane:create()
    local previewBorder = self.parentElement:createBlock{ id = uiids.previewBorder }
    previewBorder.flowDirection = "top_to_bottom"
    previewBorder.widthProportional = 1
    previewBorder.autoWidth = true
    previewBorder.autoHeight = true
    previewBorder.childAlignX = 0.5
    previewBorder.minWidth = self.width
    previewBorder.minHeight = self.height

    local previewBlock = previewBorder:createBlock{ id = uiids.nifPreviewBlock }
    previewBlock.width = self.width
    previewBlock.height = self.height
    previewBlock.childOffsetX = self.width / 2
    -- Position at center of preview window plus the height to account for the mesh being above

    previewBlock.childOffsetY = self.yOffset - self.height
    previewBlock.paddingAllSides = 2

    self.previewBorder = previewBorder
    self.previewBlock = previewBlock

    return previewBorder
end

function PreviewPane:getNifElement()
    return self.nifElement
end

---Rotate the 3D mesh preview (call this in enterFrame event)
---@param delta number The delta time from the enterFrame event
function PreviewPane:rotate(delta)
    if self.nifElement and self.nifElement.sceneNode then
        local node = self.nifElement.sceneNode
        if self.rotationAxis == 'x' or self.rotationAxis == '-x' then
            m2:toRotationX(math.rad(15) * delta)
        elseif self.rotationAxis == 'y' or self.rotationAxis == '-y' then
            m2:toRotationY(math.rad(15) * delta)
        elseif self.rotationAxis == 'z' or self.rotationAxis == '-z' then
            m2:toRotationZ(math.rad(15) * delta)
        end

        node.rotation = node.rotation * m2
        node:update()
    end
end

---Start the rotation animation for 3D mesh previews
function PreviewPane:startRotation()
    -- Stop any existing rotation
    self:stopRotation()

    -- Create and store the callback
    self.rotationCallback = function(e)
        self:rotate(e.delta)
    end

    -- Register new rotation event
    event.register("enterFrame", self.rotationCallback)

    self.unregisterOnLoad = function()
        self:stopRotation()
    end
    event.register("load", self.unregisterOnLoad)
end

---Stop the rotation animation
function PreviewPane:stopRotation()
    if self.rotationCallback then
        event.unregister("enterFrame", self.rotationCallback)
        event.unregister("load", self.unregisterOnLoad)
        self.rotationCallback = nil
    end
end

---Clear the preview pane content without destroying the container.
---The border element remains visible and retains its size, so the layout
---space is preserved. Any pending image callbacks are invalidated.
function PreviewPane:clearPreview()
    -- Invalidate any pending image update callbacks
    self.updateVersion = self.updateVersion + 1
    self:stopRotation()
    self.nifElement = nil
    if self.previewBlock then
        self.previewBlock:destroyChildren()
    end
    -- Keep previewBorder visible but empty so it holds its space in layout
    if self.previewBorder then
        self.previewBorder.visible = true
    end
end

---Destroy the preview pane
function PreviewPane:destroy()
    self:stopRotation()
    -- Increment version to invalidate any pending image callbacks
    self.updateVersion = self.updateVersion + 1

    if self.previewBorder then
        self.previewBorder:destroy()
        self.previewBorder = nil
        self.previewBlock = nil
        self.nifElement = nil
    end
end

return PreviewPane
