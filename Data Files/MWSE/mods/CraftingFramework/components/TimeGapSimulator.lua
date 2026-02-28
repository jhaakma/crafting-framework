local common = require("mer.ashfall.common.common")
local logger = common.createLogger("TimeGapSimulator")

---Generic utility for simulating time-based property changes over large time gaps.
---Handles stepping through time in small slices with callbacks for each step.
---@class CraftingFramework.TimeGapSimulator
local TimeGapSimulator = {}

---@class TimeGapSimulator.StepEvent
---@field tHours number -- elapsed time since the start of advance
---@field dtHours number -- duration of this step
---@field oldValue number -- property value at start of step
---@field newValue number -- property value at end of step
---@field targetValue number -- target value for this step

---@class TimeGapSimulator.Options
---@field stepHours number? -- size of each time slice (default 0.25)
---@field targetValueAt fun(tHours: number): number -- function returning target value at time t
---@field getCurrentValue fun(): number -- function returning current property value
---@field stepTowardTarget fun(currentValue: number, targetValue: number, dtHours: number, timestamp: number) -- function to advance value toward target over dt
---@field onStep fun(e: TimeGapSimulator.StepEvent): (boolean|nil)? -- callback for each step, return false to stop early
---@field startTimestamp number? -- simulation timestamp for t=0

---Advance a property over a time gap by stepping in small slices.
---@param hoursElapsed number
---@param opts TimeGapSimulator.Options
function TimeGapSimulator.advance(hoursElapsed, opts)
    local total = math.max(hoursElapsed or 0, 0)
    if total <= 0 then
        return
    end

    -- Validate required callbacks
    if type(opts.targetValueAt) ~= "function" then
        logger:error("TimeGapSimulator.advance() requires opts.targetValueAt")
        return
    end
    if type(opts.getCurrentValue) ~= "function" then
        logger:error("TimeGapSimulator.advance() requires opts.getCurrentValue")
        return
    end
    if type(opts.stepTowardTarget) ~= "function" then
        logger:error("TimeGapSimulator.advance() requires opts.stepTowardTarget")
        return
    end

    local stepHours = opts.stepHours or 0.25
    if stepHours <= 0 then
        stepHours = total
    end

    local startTimestamp = opts.startTimestamp or tes3.getSimulationTimestamp()
    local onStep = opts.onStep

    local remaining = total
    local t = 0

    while remaining > 0 do
        local dt = math.min(stepHours, remaining)
        local targetValue = opts.targetValueAt(t)
        local oldValue = opts.getCurrentValue()
        local stepTimestamp = startTimestamp + t + dt

        -- Let the caller advance the value toward the target
        opts.stepTowardTarget(oldValue, targetValue, dt, stepTimestamp)
        local newValue = opts.getCurrentValue()

        -- Fire step callback
        if onStep then
            local continue = onStep({
                tHours = t,
                dtHours = dt,
                oldValue = oldValue,
                newValue = newValue,
                targetValue = targetValue,
            })
            if continue == false then
                break
            end
        end

        remaining = remaining - dt
        t = t + dt
    end
end

return TimeGapSimulator
