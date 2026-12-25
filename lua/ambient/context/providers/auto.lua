--- Automatic weather provider: prefer Open-Meteo, fall back to weather_cn.
---
--- Open-Meteo has current conditions plus 15 minute precipitation, which is
--- what `rain_incoming_within_min` needs. On networks where the API host is
--- poisoned or blocked, weather_cn is a domestic, current-conditions-only
--- fallback. A fallback result is still tagged with the provider that produced
--- it, so cache and status output stay honest.

local result      = require("ambient.common.result")
local open_meteo  = require("ambient.context.providers.open_meteo")
local weather_cn  = require("ambient.context.providers.weather_cn")

local M = {}

---@param err string?
---@param fallback string
---@return string
local function shortError(err, fallback)
    local text = tostring(err or ""):gsub("%s+", " ")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then
        return fallback
    end
    if #text > 120 then
        text = text:sub(1, 117) .. "..."
    end
    return text
end

---@param opts table
---@param cb fun(res: AmbientResult<AmbientWeatherData, string>)
function M.fetch(opts, cb)
    if type(cb) ~= "function" then
        return
    end

    open_meteo.fetch(opts, function(primary)
        if primary ~= nil and primary.ok then
            cb(primary)
            return
        end

        weather_cn.fetch(opts, function(fallback)
            if fallback ~= nil and fallback.ok then
                cb(fallback)
                return
            end

            cb(result.err(string.format(
                "open_meteo failed: %s; weather_cn failed: %s",
                shortError(primary and primary.err, "no response"),
                shortError(fallback and fallback.err, "no response")
            )))
        end)
    end)
end

return M
