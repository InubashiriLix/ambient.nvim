--- Focus (tomato clock) snapshot used by environment rules.
---
--- The bonus module is loaded lazily so the context engine stays usable when
--- the bonus focus feature was never initialized.

local M = {}

---@class AmbientFocusSnapshot
---@field active boolean
---@field phase "IDLE" | "FOCUS" | "RELAX"

---@return AmbientFocusSnapshot
function M.snapshot()
    local loaded, focus = pcall(require, "ambient.bonus.focus")
    if not loaded or type(focus) ~= "table" then
        return { active = false, phase = "IDLE" }
    end

    local phase = focus.state
    if type(phase) ~= "string" then
        phase = "IDLE"
    end

    return {
        active = phase ~= "IDLE",
        phase  = phase,
    }
end

return M
