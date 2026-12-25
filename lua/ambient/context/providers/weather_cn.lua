--- China Weather (weather.com.cn) provider.
---
--- Uses the public `d1.weather.com.cn` endpoint that powers weather.com.cn.
--- It is a domestic Chinese host, reachable from mainland networks without a
--- proxy or API key. Only current conditions are used; there is no minute-level
--- precipitation data, so `rain_incoming_within_min` stays nil.

local M = {}

local result = require("ambient.common.result")

local BASE_URL       = "https://d1.weather.com.cn/sk_2d/"
local REFERER        = "https://www.weather.com.cn/"
local USER_AGENT     = "Mozilla/5.0 (X11; Linux x86_64) ambient.nvim/0.1"
local DEFAULT_TIMEOUT_MS = 8000

local HEADERS = {
    "Referer: " .. REFERER,
    "User-Agent: " .. USER_AGENT,
}

---Map a Chinese weather description to the plugin condition vocabulary.
---@param text string?
---@return { condition: AmbientWeatherCondition, conditions: AmbientWeatherCondition[] }
function M.mapText(text)
    text = tostring(text or "")

    ---@type AmbientWeatherCondition
    local condition = "unknown"
    local conditions = {}

    local function add(value)
        for _, item in ipairs(conditions) do
            if item == value then
                return
            end
        end
        table.insert(conditions, value)
    end

    if text:find("雷", 1, true) ~= nil then
        add("thunder")
        condition = "thunder"
        if text:find("雨", 1, true) ~= nil then
            add("rain")
        end
    elseif text:find("雹", 1, true) ~= nil then
        add("hail")
        condition = "hail"
    elseif text:find("雪", 1, true) ~= nil then
        add("snow")
        condition = "snow"
    elseif text:find("暴雨", 1, true) ~= nil or text:find("大雨", 1, true) ~= nil then
        add("heavy_rain")
        add("rain")
        condition = "heavy_rain"
    elseif text:find("雨", 1, true) ~= nil then
        if text:find("小雨", 1, true) ~= nil
            or text:find("毛毛雨", 1, true) ~= nil
            or text:find("细雨", 1, true) ~= nil
        then
            add("drizzle")
            condition = "drizzle"
        else
            add("rain")
            condition = "rain"
        end
    elseif text:find("雾", 1, true) ~= nil or text:find("霾", 1, true) ~= nil then
        add("fog")
        condition = "fog"
    elseif text:find("阴", 1, true) ~= nil then
        add("overcast")
        condition = "overcast"
    elseif text:find("多云", 1, true) ~= nil or text:find("少云", 1, true) ~= nil then
        add("cloudy")
        condition = "cloudy"
    elseif text:find("晴", 1, true) ~= nil then
        add("clear")
        condition = "clear"
    else
        add("unknown")
    end

    return { condition = condition, conditions = conditions }
end

---@param city_code string|number
---@return string
function M.buildUrl(city_code)
    return BASE_URL .. tostring(city_code) .. ".html"
end

---@param body string
---@param opts? { now?: integer, location_name?: string }
---@return AmbientResult<AmbientWeatherData, string>
function M.parse(body, opts)
    opts = opts or {}

    if type(body) ~= "string" or body == "" then
        return result.err("empty weather response")
    end

    local json = body:match("dataSK%s*=%s*(%b{})")
    if json == nil then
        return result.err("weather response is missing dataSK")
    end

    local decoded_ok, data = pcall(vim.json.decode, json)
    if not decoded_ok or type(data) ~= "table" then
        return result.err("invalid weather JSON: " .. tostring(data))
    end

    local now    = tonumber(opts.now) or os.time()
    local hour   = tonumber(os.date("%H", now)) or 12
    local mapped = M.mapText(data.weather)

    local temperature = tonumber(data.temp)
    local humidity    = tonumber((tostring(data.SD or ""):gsub("%%", "")))
    local wind_kph    = tonumber((tostring(data.wse or ""):gsub("[^%d%.]", "")))
    local precipitation = tonumber(data.rain) or 0

    ---@type AmbientWeatherData
    local parsed = {
        condition                 = mapped.condition,
        conditions                = mapped.conditions,
        temperature_c             = temperature,
        feels_like_c              = nil,
        humidity                  = humidity,
        precipitation_mm          = precipitation,
        precipitation_next_60m_mm = nil,
        rain_incoming_within_min  = nil,
        wind_kph                  = wind_kph,
        cloud_cover               = nil,
        is_day                    = hour >= 6 and hour < 18,
        weather_code              = tonumber(data.weathercode),
        observed_at               = now,
        provider                  = "weather_cn",
        location_name             = opts.location_name or data.cityname,
    }

    return result.ok(parsed)
end

---@param opts { location: AmbientWeatherLocation, timeout_ms: integer, http?: function, now?: integer }
---@param cb fun(res: AmbientResult<AmbientWeatherData, string>)
function M.fetch(opts, cb)
    if type(cb) ~= "function" then
        return
    end

    opts = opts or {}

    local location = opts.location or {}
    local city_code = location.city_code

    if city_code == nil or tostring(city_code):match("^%d+$") == nil then
        cb(result.err("weather_cn requires location.city_code"))
        return
    end

    local timeout_ms = tonumber(opts.timeout_ms) or DEFAULT_TIMEOUT_MS

    require("ambient.context.http").get(M.buildUrl(city_code), {
        timeout_ms = timeout_ms,
        http       = opts.http,
        headers    = HEADERS,
    }, function(resp)
        if not resp or not resp.ok then
            cb(result.err("weather request failed: " .. tostring(resp and resp.err or "no response")))
            return
        end

        cb(M.parse(resp.body, {
            now           = opts.now,
            location_name = location.name,
        }))
    end)
end

M.Headers = HEADERS

return M
