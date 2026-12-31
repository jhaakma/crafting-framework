local Util = require("CraftingFramework.util.Util")
local PreviewCamera = require("CraftingFramework.components.PreviewCamera")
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
local previewPlaceholder

local function setPreviewProperties(node)
    local vertexColorProperty = niVertexColorProperty.new()
    vertexColorProperty.source = 2
    node:attachProperty(vertexColorProperty)

    local zBufferProperty = niZBufferProperty.new()
    zBufferProperty:setFlag(true, 0)
    zBufferProperty:setFlag(true, 1)
    node:attachProperty(zBufferProperty)
end

local function getOrientation(axis)
    if axis == 'x' or axis == '-x' then
        local sign = axis == 'x' and 1 or -1
        m1:toRotationZ(math.rad(-15 * sign))
        m2:toRotationY(math.rad(90 * sign))
    elseif axis == 'y' or axis == '-y' then
        local sign = axis == 'y' and 1 or -1
        m1:toRotationZ(math.rad(-15 * sign))
        m2:toRotationX(math.rad(-90 * sign))
    else
        m1:toRotationX(math.rad(axis == '-z' and 15 or -15))
        m2:toIdentity()
    end
    return m1 * m2
end

local function findImageShape(image)
    for node in Util.traverseRoots{ image.sceneNode } do
        local property = node.texturingProperty
        if property and property.baseMap and node:isOfType(tes3.niType.NiTriShape) then
            return node, property.baseMap
        end
    end
end

local function updateImageSurface(preview, projection)
    local shape, map = findImageShape(preview.image)
    if not shape then return false end

    if shape ~= preview.imageShape or shape.data ~= preview.imageData then
        preview.imageShape = shape
        preview.originalImageData = shape.data
        preview.imageData = shape.data:copy()
        shape.data = preview.imageData
    end
    local texturing = shape.texturingProperty
    local replace = ni.texturingPropertyApplyMode.replace
    if map.texture ~= preview.texture or texturing.applyMode ~= replace then
        map.texture = preview.texture
        texturing.applyMode = replace
        shape:updateProperties()
    end

    -- Native layout can rewrite UVs on the same geometry object, so compare
    -- the actual coordinates rather than caching the last projection alone.
    local original = preview.originalImageData.texCoords
    local texCoords = preview.imageData.texCoords
    local changed = false
    for i, uv in ipairs(original) do
        local u = projection.left + uv.x * (projection.right - projection.left)
        local v = projection.top + uv.y * (projection.bottom - projection.top)
        local current = texCoords[i]
        if math.abs(current.x - u) > 0.0001 or math.abs(current.y - v) > 0.0001 then
            texCoords[i] = tes3vector2.new(u, v)
            changed = true
        end
    end
    if changed then
        preview.imageData:markAsChanged()
    end
    return true
end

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

function PreviewPane:drawOffscreenPreview()
    local preview = self.offscreenPreview
    local projection = PreviewCamera.getProjection(self.width, self.height)
    if not projection then return false, "Offscreen camera unavailable" end
    local element = self.nifElement
    local node = element and element.sceneNode
    if not node or node ~= preview.scene or not node.parent then
        return false, "Native preview scene unavailable"
    end

    preview.backingNode.appCulled = true
    local parent = node.parent
    local inverse, invertible = parent.worldTransform:copy():invert()
    if not invertible then return false, "Native preview parent transform is singular" end
    local original = tes3transform.new(node.rotation:copy(), node.translation:copy(), node.scale)
    local unitsPerPixel = projection.unitsPerPixel
    local sphereRadius = math.abs(original.scale) * unitsPerPixel * preview.radius
    local position = original.translation - preview.anchor
    position.z = position.z + preview.height
    local maxDepthOffset = projection.radiusLimit / 4
    local depthOffset = math.max(-maxDepthOffset, math.min(maxDepthOffset, position.y * unitsPerPixel))
    position.y = depthOffset / unitsPerPixel
    local drawDepth = projection.distance + depthOffset
    local perspectiveFit = 1 / math.sqrt(1 + (sphereRadius / drawDepth) ^ 2)
    local safeRadius = math.min(projection.radiusLimit,
        (drawDepth - projection.near) * 0.9, (projection.backdropDistance - drawDepth) * 0.9)
    local fit = math.min(perspectiveFit, safeRadius / math.max(sphereRadius, 0.00001))
    local rotation = projection.rotation * original.rotation
    local translation = projection.center + projection.rotation * position * unitsPerPixel
    local transform = tes3transform.new(rotation, translation, original.scale * unitsPerPixel * fit)

    local stage = preview.backdropStage
    stage.translation = projection.center
    stage.rotation = projection.rotation
    local backdropFit = preview.backdropFit
    if not backdropFit or backdropFit.distance ~= projection.distance
        or backdropFit.backdropDistance ~= projection.backdropDistance
        or backdropFit.halfWidth ~= projection.halfWidth or backdropFit.halfHeight ~= projection.halfHeight then
        PreviewCamera.fitBackdrop(preview.backdrop, projection)
        preview.backdropFit = projection
    end
    stage:update()

    local light = preview.light
    light.translation = projection.center + projection.rotation * tes3vector3.new(-25, -50, 55)
    light:update()
    local lit = false
    local ok, drawn, reason = pcall(function()
        node:copyTransforms(inverse * transform)
        lit = true
        light:attachAffectedNode(node)
        node:updateEffects()
        node:update()
        return PreviewCamera.draw(projection, stage, preview.texture, node)
    end)

    -- Restore each part of the live model independently. A lighting error
    -- must not prevent restoring the node's UI transform or updating its tree.
    local cleanupError
    local function restore(name, action)
        local restored, err = pcall(action)
        if not restored then
            local message = name .. ": " .. tostring(err)
            cleanupError = cleanupError and (cleanupError .. " | " .. message) or message
        end
        return restored
    end
    local lightRestored = true
    if lit then
        lightRestored = restore("detach preview light", function() light:detachAffectedNode(node) end)
        if not lightRestored then
            local removed = restore("detach model effect", function() node:detachEffect(light) end)
            local disabled = restore("disable preview light", function() light.enabled = false end)
            lightRestored = removed or disabled
        end
    end
    local transformRestored = restore("restore model transform", function() node:copyTransforms(original) end)
    if not transformRestored then
        local rotationRestored = restore("restore model rotation", function() node.rotation = original.rotation end)
        local translationRestored = restore("restore model translation", function() node.translation = original.translation end)
        local scaleRestored = restore("restore model scale", function() node.scale = original.scale end)
        transformRestored = rotationRestored and translationRestored and scaleRestored
    end
    local effectsUpdated = restore("update restored effects", function() node:updateEffects() end)
    local transformUpdated = restore("update restored model", function() node:update() end)
    preview.nativeSafe = lightRestored and transformRestored and effectsUpdated and transformUpdated
    if cleanupError then return false, cleanupError end
    if not ok then return false, drawn end
    if not drawn then return false, reason end
    if not updateImageSurface(preview, projection) then return false, "Preview image geometry unavailable" end
    preview.projection = projection
    return true
end

function PreviewPane:registerOffscreenScrollSync()
    local menu = self.parentElement:getTopLevelMenu()
    local sync
    sync = function(e)
        if e.property ~= tes3.uiProperty.scrollUp and e.property ~= tes3.uiProperty.scrollDown then return end
        local preview = self.offscreenPreview
        if self.offscreenScrollSync ~= sync or not preview or not e.source or e.source:getTopLevelMenu() ~= menu then return end
        -- The scroll widget can lay out the menu again after enterFrame.
        -- Reapply only UI presentation; the render target already holds this frame.
        preview.backingNode.appCulled = true
        updateImageSurface(preview, preview.projection)
    end
    event.register("uiEvent", sync)
    self.offscreenScrollSync = sync
end

function PreviewPane:unregisterOffscreenScrollSync()
    local sync = self.offscreenScrollSync
    self.offscreenScrollSync = nil
    if sync then
        local ok, err = pcall(event.unregister, "uiEvent", sync)
        if not ok then log:warn("Could not unregister preview scroll sync: %s", err) end
    end
end

function PreviewPane:createOffscreenPreview(subject, data)
    local projection = PreviewCamera.getProjection(self.width, self.height)
    if not projection then return false end

    -- The backing suppresses drawing in the main UI scene. The model element
    -- stays a real createNif child and its own appCull state remains public.
    local backing = assert(self.previewBlock:createNif{ id = "PreviewPane_ModelBacking",
        path = "craftingFramework\\empty.nif" })
    self.offscreenBacking = backing
    local element = assert(backing:createNif{ id = uiids.nif, path = "craftingFramework\\empty.nif" })
    self.parentElement:getTopLevelMenu():updateLayout()
    local backingNode = assert(backing.sceneNode, "Native preview backing unavailable")
    local node = assert(element.sceneNode, "Native preview model unavailable")
    local ancestor = node.parent
    while ancestor and ancestor ~= backingNode do ancestor = ancestor.parent end
    assert(ancestor == backingNode, "Preview model escaped its native backing")
    backingNode.appCulled = true

    local model = niNode.new()
    node:attachChild(model)
    model:attachChild(subject)
    Util.removeLight(model)
    self:removeCollision(model)
    model:update()
    local bounds = model:createBoundingBox{ observeAppCullFlag = true, onlyActiveChildren = true, accurateSkinned = true }
    local size = bounds.max - bounds.min
    local center = (bounds.min + bounds.max) * 0.5
    local radius = math.max(size:length() / 2, 0.001)
    model.translation = center * -1
    node.scale = math.min(self.width, self.height) * 0.8 / (2 * radius) * (data.previewScale or 1)
    node.rotation = getOrientation(self.rotationAxis)
    setPreviewProperties(node)
    node:updateProperties()

    local light = niPointLight.new()
    light.ambient = tes3vector3.new(0.62, 0.62, 0.62)
    light.diffuse = tes3vector3.new(1, 1, 1)
    light:setAttenuationForRadius(400)

    self.previewTexture = self.previewTexture or PreviewCamera.createTexture(self.width, self.height, projection)
    assert(self.previewTexture, "Preview texture unavailable")
    if not previewPlaceholder then
        local pixels = niPixelData.new(2, 2)
        pixels:fill{ 0, 0, 0, 0 }
        previewPlaceholder = pixels:createSourceTexture()
    end

    local image = self.previewBlock:createBlock{ id = uiids.previewImage }
    image.texture = previewPlaceholder
    image.color = { 1, 1, 1 }
    image.width, image.height = self.width, self.height
    image.absolutePosAlignX, image.absolutePosAlignY = 0, 0
    image.scaleMode = true
    self.parentElement:getTopLevelMenu():updateLayout()

    local imageShape = assert(findImageShape(image), "Preview image geometry unavailable")
    local backdrop = PreviewCamera.createBackdrop(imageShape.texturingProperty)
    local backdropStage = niNode.new()
    backdropStage:attachChild(backdrop)
    backdropStage:updateProperties()

    self.nifElement = element
    self.offscreenPreview = {
        scene = node,
        backingNode = backingNode,
        anchor = node.translation:copy(),
        backdropStage = backdropStage,
        backdrop = backdrop,
        light = light,
        image = image,
        texture = self.previewTexture,
        height = self.yOffset - self.height / 2 + (data.previewHeight or 0),
        radius = radius,
    }
    local ok, err = self:drawOffscreenPreview()
    assert(ok, err)
    self:registerOffscreenScrollSync()
    return true
end

function PreviewPane:restoreNativePreview()
    self:unregisterOffscreenScrollSync()
    local preview = self.offscreenPreview
    self.offscreenPreview = nil
    self.previewTexture = nil
    self.offscreenUnavailable = true
    local imageRemoved, removeError = pcall(function() preview.image:destroy() end)
    if not imageRemoved then
        pcall(function() preview.image.visible = false end)
        log:warn("Could not remove the failed preview image: %s", removeError)
    end
    if preview.nativeSafe == false then
        -- Keep a model whose native state could not be restored hidden. The
        -- next selection uses the published preview path with a fresh mesh.
        self.nifElement = nil
        self:stopRotation()
        return
    end
    preview.backingNode.appCulled = false
    local node = preview.scene
    local translation = node.translation:copy()
    translation.z = translation.z + preview.height
    node.translation = translation
    node:update()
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

    self.rotationAxis = self:getRotationAxis(item, data.rotationAxis, isSheathMesh)
    if not self.offscreenUnavailable then
        local ok, ready = pcall(self.createOffscreenPreview, self, childNif, data)
        if ok and ready then
            self:startRotation()
            return
        end
        if not ok then
            log:warn("Offscreen preview unavailable: %s", ready)
            self.offscreenUnavailable = true
            self.offscreenPreview = nil
            self.previewTexture = nil
            if childNif.parent then childNif.parent:detachChild(childNif) end
            if self.offscreenBacking then self.offscreenBacking:destroy() end
            self.offscreenBacking = nil
            self.nifElement = nil
            local image = self.previewBlock:findChild(uiids.previewImage)
            if image then image:destroy() end
        end
    end

    local nif = self.previewBlock:createNif{ id = uiids.nif, path = "craftingFramework\\empty.nif"}
    if not nif then
        log:error("No nif found")
        return
    end
    self.nifElement = nif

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

    setPreviewProperties(node)

    do --Apply rotation and positioning
        -- Calculate offset to center the mesh vertically
        -- The offset needs to account for where the mesh's origin is relative to its bounding box
        local verticalCenter = 0
        local offset = 0

        if self.rotationAxis == 'x' or self.rotationAxis == '-x' then
            verticalCenter = (bb.min.x + bb.max.x) / 2
        elseif self.rotationAxis == 'y' or self.rotationAxis == '-y' then
            verticalCenter = (bb.min.y + bb.max.y) / 2
        else
            verticalCenter = (bb.min.z + bb.max.z) / 2
        end
        offset = -verticalCenter * node.scale

        -- Pull the mesh toward the camera to make it visible
        -- Scale this by the preview pane size for consistency

        log:debug("Applying offset with previewHeight=%s", data.previewHeight or "nil")
        node.translation = tes3vector3.new(
            node.translation.x,
            node.translation.y,
            node.translation.z + offset
        )
        node.rotation = node.rotation * getOrientation(self.rotationAxis)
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
        self:clearPreview()
        if self.previewBorder then
            self.previewBorder.visible = false
        end
        return
    end

    if self.previewBorder then
        self.previewBorder.visible = true
    end

    -- Stop rotation before destroying children (in case we're switching from mesh to image)
    self:clearPreview()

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
    previewBorder:registerBefore("destroy", function()
        self:releaseBorder(previewBorder)
    end)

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
        if self.offscreenPreview then
            local ok, drawn, err = pcall(self.drawOffscreenPreview, self)
            if not ok or not drawn then
                log:warn("Could not refresh offscreen preview: %s", ok and err or drawn)
                self:restoreNativePreview()
                if not self.nifElement then self:stopRotation() end
            end
        else
            node:update()
        end
    end
end

---Start the rotation animation for 3D mesh previews
function PreviewPane:startRotation()
    -- Stop any existing rotation
    self:stopRotation()

    local rotate
    rotate = function(e)
        if self.rotationCallback == rotate then self:rotate(e.delta) end
    end
    local onLoad = function()
        if self.rotationCallback == rotate then self:stopRotation() end
    end
    self.rotationCallback = rotate
    self.unregisterOnLoad = onLoad
    event.register("enterFrame", rotate)
    event.register("load", onLoad)
end

---Stop rotation and make even a callback already queued for dispatch inert.
function PreviewPane:stopRotation()
    local rotate, onLoad = self.rotationCallback, self.unregisterOnLoad
    self.rotationCallback = nil
    self.unregisterOnLoad = nil
    if rotate then
        local ok, err = pcall(event.unregister, "enterFrame", rotate)
        if not ok then log:warn("Could not unregister preview rotation: %s", err) end
    end
    if onLoad then
        local ok, err = pcall(event.unregister, "load", onLoad)
        if not ok then log:warn("Could not unregister preview load handler: %s", err) end
    end
end

---Clear the preview pane content without destroying the container.
---The border element remains visible and retains its size, so the layout
---space is preserved. Any pending image callbacks are invalidated.
function PreviewPane:clearPreview()
    self:unregisterOffscreenScrollSync()
    -- Invalidate any pending image update callbacks
    self.updateVersion = self.updateVersion + 1
    self:stopRotation()
    self.nifElement = nil
    self.offscreenPreview = nil
    self.offscreenBacking = nil
    if self.previewBlock then
        self.previewBlock:destroyChildren()
    end
    -- Keep previewBorder visible but empty so it holds its space in layout
    if self.previewBorder then
        self.previewBorder.visible = true
    end
end

---Drop the pane's references without destroying its native children.
function PreviewPane:releaseBorder(border)
    if self.previewBorder ~= border then return end
    self:unregisterOffscreenScrollSync()
    self.updateVersion = self.updateVersion + 1
    self:stopRotation()
    self.previewBorder = nil
    self.previewBlock = nil
    self.nifElement = nil
    self.offscreenPreview = nil
    self.offscreenBacking = nil
    self.previewTexture = nil
end

---Destroy the preview pane. A parent destroy invokes the same release hook.
function PreviewPane:destroy()
    local border = self.previewBorder
    if not border then return end
    self:releaseBorder(border)
    border:destroy()
end

return PreviewPane
