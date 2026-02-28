-- ---This class generates icons by attaching a mesh to a stage template,
-- ---attaching the camera and rendering a screenshot to a texture
-- ---@class CraftingFramework.IconGenerator
-- ---@field camera niCamera
-- ---@field stage niNode
-- ---@field texture niRenderedTexture
-- ---@field pixelData niPixelData
-- local IconGenerator = {}

-- ---Path to the stage mesh used for icon generation
-- IconGenerator.STAGE_MESH = "craftingFramework/stageMesh.nif"
-- IconGenerator.ATTACH_SUBJECT_ID = "ATTACH_SUBJECT"
-- IconGenerator.ATTACH_CAMERA_ID = "ATTACH_CAMERA"
-- IconGenerator.ATTACH_LIGHTING_ID = "ATTACH_LIGHTING"

-- function IconGenerator.new()
--     local iconGenerator = setmetatable({}, {__index = IconGenerator})
--     iconGenerator.camera = tes3.worldController.worldCamera.cameraData.camera
--     iconGenerator.stage = tes3.loadMesh(IconGenerator.STAGE_MESH):clone()
--     iconGenerator.texture = niRenderedTexture.create(32, 32)
--     iconGenerator.pixelData = niPixelData.new(32, 32)

--     IconGenerator.current = iconGenerator
--     return iconGenerator
-- end




-- ---@param subject niNode
-- function IconGenerator:attachSubject(subject)
--     ---Clear and attach subject
--     local subjectNode = self.stage:getObjectByName(IconGenerator.ATTACH_SUBJECT_ID)
--     subjectNode:detachAllChildren()
--     subjectNode:attachChild(subject, true)

--     --Create a new light and attach to lighting node
--     local lightNode = niPointLight.new()
--     lightNode.ambient = tes3vector3.new(0,0,0) --[[@as niColor]]
--     lightNode.diffuse = tes3vector3.new(1.0, 1.0, 1.0) --[[@as niColor]]

--     lightNode:setAttenuationForRadius(512)

--     local lightingNode = self.stage:getObjectByName(IconGenerator.ATTACH_LIGHTING_ID)
--     lightingNode:detachAllChildren()
--     lightingNode:attachChild(lightNode)
-- end

-- ---@param subject niNode
-- function IconGenerator:capture(subject)
--     self:attachSubject(subject)

--     self.camera.renderer:setRenderTarget(self.texture)
--     self.camera:clear()
--     self.camera:click()
--     self.camera:swapBuffers()
--     self.camera.renderer:setRenderTarget(nil)
--     assert(self.texture:readback(self.pixelData))
--     tes3.messageBox("Icon captured!")
-- end

-- function IconGenerator:debugTexture()

--     tes3.messageBox("Debugging icon texture...")
--     local ref = tes3.createReference{
--         cell = tes3.player.cell,
--         position = tes3.getCameraPosition() + tes3.getCameraVector() * 256,
--         orientation = tes3.player.orientation,
--         object = tes3.createObject({
--             objectType = tes3.objectType.static,
--             mesh = "craftingFramework\\debug.nif",
--         })
--     }
--     ref.sceneNode.texturingProperty.maps[1].texture = self.pixelData:createSourceTexture()
-- end

-- return IconGenerator