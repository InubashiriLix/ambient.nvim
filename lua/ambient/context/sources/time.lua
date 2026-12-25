--- Local clock snapshot used by environment rules.

local M = {}

---@class AmbientTimeSnapshot
---@field hour integer 0-23
---@field minute integer 0-59
---@field minutes_of_day integer
---@field weekday integer ISO weekday, 1 = Monday .. 7 = Sunday
---@field date string YYYY-MM-DD
---@field night boolean True between 20:00 and 05:59.

---@param now? integer Unix seconds. Defaults to os.time().
---@return AmbientTimeSnapshot
function M.snapshot(now)
    now = now or os.time()

    local date  = os.date("*t", now)
    local wday  = date.wday -- 1 = Sunday
    local hours = date.hour

    return {
        hour           = hours,
        minute         = date.min,
        minutes_of_day = hours * 60 + date.min,
        weekday        = wday == 1 and 7 or wday - 1,
        date           = os.date("%Y-%m-%d", now),
        night          = hours < 6 or hours >= 20,
    }
end

return M
