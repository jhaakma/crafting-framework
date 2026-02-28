local Async = {}

---@param object any The object to build
function Async:new(object)
    object = object or {}
    local commands = {}
    return setmetatable({
        object = object,
        commands = commands,
        isCancelled = false,
    }, self)
end

function Async.__index(tbl, key)
    local object = rawget(tbl, "object")
    local commands = rawget(tbl, "commands")
    local command = object[key]
    if command then
        --logger:debug("Adding step '%s' to commands queue", key)
        return function(self)
            table.insert(commands, {
                name = key,
                command = function(next)
                    command(object, next)
                end
            })
            return self
        end
    else
        return getmetatable(tbl)[key]
    end
end

--[[
    Define a custom step. Takes the next step as a parameter,
    so it can be called manually. If this custom step does
    call the next step, it should return true.
    Also receives a cancel callback to stop the chain early.
]]
function Async:step(name, customCallback)
    if not customCallback then return self end
    --logger:debug("Adding custom step '%s' to commands queue", name)
    table.insert(self.commands, {
        name = name,
        command = function(next, cancel)
            local didCallNext = false
            if customCallback then
                didCallNext = customCallback(next, cancel)
            end
            if not didCallNext then
                next()
            end
        end
    })
    return self
end

--[[
    Register a custom build step that can be added to the queue in a builder pattern
]]
---@param name string The name of the custom step
---@param command function The function to execute for this step
function Async:registerStep(name, command)
    if self[name] then
        --logger:error("Cannot register step '%s', it already exists", name)
        return self
    end
    --logger:debug("Registering step '%s'", name)
    self[name] = function(self)
        self:step(name, command)
        return self
    end
    return self
end

---@param e { type: integer, duration: number }
function Async:wait(e)
    local timerType = e.type
    local duration = e.duration
    if not duration then
        --logger:error("No duration provided for wait command")
        return self
    end
    --logger:debug("Adding wait command for %s seconds", duration)
    table.insert(self.commands, {
        name = "wait",
        command = function(next, cancel)
            timer.start{
                duration = duration,
                type = timerType,
                callback = next
            }
            return true
        end
    })
    return self
end

---Cancel the async chain, preventing further commands from executing
function Async:cancel()
    self.isCancelled = true
    return self
end

function Async:start(buildCallback)
    --logger:debug("Building object")
    local commands = self.commands
    local object = self.object
    local asyncSelf = self
    local function cancelChain()
        asyncSelf.isCancelled = true
        commands = {} -- Clear remaining commands
    end
    local function finishExecution()
        -- Check for finish on both the async wrapper and the object
        local finishFunc = asyncSelf.finish or object.finish
        if finishFunc then
            finishFunc(asyncSelf, function()
                if buildCallback then
                    --logger:debug("Calling buildCallback")
                    buildCallback(object)
                end
                --logger:debug("Object built")
            end)
        elseif buildCallback then
            buildCallback(object)
            --logger:debug("Object built")
        end
    end
    local function executeCommands()
        -- Check if cancelled before executing next command
        if asyncSelf.isCancelled then
            --logger:debug("Async chain cancelled, calling finish")
            finishExecution()
            return
        end
        local command = table.remove(commands, 1)
        if command then
            --logger:debug("Executing command: %s", command.name)
            command.command(executeCommands, cancelChain)
        else
            finishExecution()
        end
    end
    executeCommands()
    return object
end

return Async