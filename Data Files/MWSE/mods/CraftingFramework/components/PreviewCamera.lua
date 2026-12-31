-- Capture an isolated stage with the engine's offscreen splash camera.
-- Its projection, pose, viewport and usual render target are left intact.
local PreviewCamera = {}
local drawing = false

local function getCamera()
    local world = tes3.worldController
    local offscreen = tes3.player and world and world.splashscreenCamera
    return offscreen and offscreen.cameraData.camera
end

function PreviewCamera.getProjection(width, height)
    local camera = getCamera()
    if not (camera and camera.renderer) then return nil end

    local forward, right, up = camera.worldDirection, camera.worldRight, camera.worldUp
    local origin = camera.worldTransform.translation
    local planes = camera.cullingPlanes
    local function opticalDepth(plane)
        local normal = tes3vector3.new(plane.x, plane.y, plane.z)
        local direction = normal:dot(forward)
        if math.abs(direction) < 0.00001 then return nil end
        return (plane.w - normal:dot(origin)) / direction
    end

    -- CameraData can report a different range from the splash camera's
    -- actual frustum. Use the near and far planes that define the draw.
    local near, far = opticalDepth(planes[1]), opticalDepth(planes[2])
    if not (near and far) then return nil end
    if near > far then near, far = far, near end
    if near <= 0 or far <= near then return nil end
    local span = far - near
    local distance = near + span / 2
    local backdropDistance = near + span * 0.95
    local radiusLimit = span * 0.4

    local function clipEdge(plane, axis)
        local normal = tes3vector3.new(plane.x, plane.y, plane.z)
        local lateral = normal:dot(axis)
        if math.abs(lateral) < 0.00001 then return nil end
        return -distance * normal:dot(forward) / lateral
    end

    -- Use the splash camera's culling aperture so all model geometry fits.
    local left, rightEdge = clipEdge(planes[3], right), clipEdge(planes[4], right)
    local top, bottom = clipEdge(planes[5], up), clipEdge(planes[6], up)
    if not (left and rightEdge and top and bottom) then return nil end
    if left > rightEdge then left, rightEdge = rightEdge, left end
    if bottom > top then bottom, top = top, bottom end
    if not (left < 0 and rightEdge > 0 and bottom < 0 and top > 0) then return nil end

    local port = camera.port
    local viewportWidth, viewportHeight = tes3.getViewportSize()
    if viewportWidth <= 0 or viewportHeight <= 0 then return nil end
    local rasterAspect = viewportHeight / viewportWidth
    local cullingDU = (port.y - port.x) / (rightEdge - left)
    -- The splash draw retains the physical viewport's horizontal projection
    -- adjustment in a square target. Its culling planes omit that adjustment.
    local du = cullingDU * rasterAspect
    local dv = (port.z - port.w) / (top - bottom)
    local u = port.x - left * cullingDU
    local v = 1 - port.z + top * dv
    local halfWidth = math.min(-left, rightEdge) / math.max(1, rasterAspect)
    local unitsPerPixel = 2 * math.min(halfWidth / width, math.min(-bottom, top) / height)
    -- Crop the usable aperture when the camera's shallow depth range limits
    -- the rotating bounding sphere, keeping the model readable in the pane.
    unitsPerPixel = math.min(unitsPerPixel, 2 * radiusLimit / (0.8 * math.min(width, height)))
    if unitsPerPixel <= 0 then return nil end

    local cropWidth = unitsPerPixel * width * du
    local cropHeight = unitsPerPixel * height * dv
    return {
        camera = camera,
        center = origin + forward * distance,
        rotation = tes3matrix33.new(right, forward, up):transpose(),
        near = near,
        distance = distance,
        backdropDistance = backdropDistance,
        radiusLimit = radiusLimit,
        halfWidth = math.max(-left, rightEdge) / rasterAspect,
        halfHeight = math.max(-bottom, top),
        unitsPerPixel = unitsPerPixel,
        left = u - cropWidth / 2,
        right = u + cropWidth / 2,
        top = v - cropHeight / 2,
        bottom = v + cropHeight / 2,
    }
end

function PreviewCamera.createBackdrop(imageTexturingProperty)
    -- The renderer's normal clear color can be opaque. Draw transparent pixels
    -- behind the model without changing the renderer's global clear color.
    local backdrop = niTriShape.new(4, false, false, 1, 2)
    backdrop.data.triangles[1] = niTriangle.new(0, 1, 2)
    backdrop.data.triangles[2] = niTriangle.new(0, 2, 3)

    -- Lua cannot construct NiTexturingProperty. The image already has one
    -- using a transparent texture, which the backdrop can keep independently.
    local texturing = imageTexturingProperty:clone()
    texturing.applyMode = ni.texturingPropertyApplyMode.replace
    backdrop.texturingProperty = texturing
    local depth = niZBufferProperty.new()
    depth:setFlag(true, 0)
    depth:setFlag(true, 1)
    backdrop.zBufferProperty = depth
    return backdrop
end

function PreviewCamera.fitBackdrop(backdrop, projection)
    local depth = projection.backdropDistance - projection.distance
    local distanceRatio = projection.backdropDistance / projection.distance
    -- Overscan the real aperture, including the portion outside the UI crop.
    local halfWidth = projection.halfWidth * distanceRatio * 1.05
    local halfHeight = projection.halfHeight * distanceRatio * 1.05
    local vertices = backdrop.data.vertices
    vertices[1] = tes3vector3.new(-halfWidth, depth, halfHeight)
    vertices[2] = tes3vector3.new(-halfWidth, depth, -halfHeight)
    vertices[3] = tes3vector3.new(halfWidth, depth, -halfHeight)
    vertices[4] = tes3vector3.new(halfWidth, depth, halfHeight)
    backdrop.data:updateModelBound()
    backdrop.data:markAsChanged()
end

function PreviewCamera.createTexture(width, height, projection)
    local size = 64
    local needed = math.max(width / (projection.right - projection.left),
        height / (projection.bottom - projection.top))
    while size < needed and size < 1024 do
        size = size * 2
    end
    return niRenderedTexture.create(size, size)
end

function PreviewCamera.draw(projection, stage, texture, model)
    if drawing then return false, "An offscreen preview is already drawing" end
    local camera = projection.camera
    local renderer = camera.renderer
    local originalScene = camera.scene
    local targetBound = false
    drawing = true
    local ok, err = pcall(function()
        targetBound = renderer:setRenderTarget(texture)
        assert(targetBound, "Could not bind the preview texture")
        camera.scene = stage
        camera:clear()
        camera:click()
        if model then
            camera.scene = model
            camera:click()
        end
    end)
    -- Restore the splash scene before the renderer switches
    -- back to the display. Never present this intermediate draw to the player.
    local sceneOK, sceneErr = pcall(function() camera.scene = originalScene end)
    local targetOK, reset = true, true
    if targetBound then
        targetOK, reset = pcall(renderer.setRenderTarget, renderer, nil)
    end
    drawing = false
    local targetError = (not targetOK or not reset) and "Could not restore the default render target"
    if not sceneOK then
        local reason = "Could not restore the splash scene: " .. tostring(sceneErr)
        return false, targetError and (reason .. " | " .. targetError) or reason
    end
    if targetError then return false, targetError end
    return ok, err
end

return PreviewCamera
