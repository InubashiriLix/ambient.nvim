local result = require("ambient.common.result")

---@alias AmbientWeatherCondition
---| "clear" | "mainly_clear" | "partly_cloudy" | "cloudy" | "overcast"
---| "fog" | "drizzle" | "rain" | "heavy_rain" | "freezing_rain"
---| "snow" | "thunder" | "hail" | "unknown"

---@class AmbientWeatherLocation
---@field latitude? number
---@field longitude? number
---@field city? string
---@field city_code? string|number weather.com.cn city code, used by the weather_cn provider
---@field name? string

---@class AmbientWeatherData
---@field condition AmbientWeatherCondition
---@field conditions AmbientWeatherCondition[]  -- all applicable conditions, primary first
---@field temperature_c? number
---@field feels_like_c? number
---@field humidity? number
---@field precipitation_mm number                  -- current, defaults 0
---@field precipitation_next_60m_mm number         -- sum of minutely_15 buckets
---@field rain_incoming_within_min? integer        -- nil when already precipitating or no rain in 60m
---@field wind_kph? number
---@field cloud_cover? number
---@field is_day boolean
---@field weather_code? integer
---@field observed_at integer                      -- os.time() at parse time (or opts.now)
---@field provider string                          -- "open_meteo"
---@field location_name? string

local M = {}

local FORECAST_URL       = "https://api.open-meteo.com/v1/forecast"
local DEFAULT_TIMEOUT_MS = 10000

local CURRENT_FIELDS = table.concat({
    "temperature_2m",
    "apparent_temperature",
    "relative_humidity_2m",
    "is_day",
    "precipitation",
    "rain",
    "showers",
    "snowfall",
    "weather_code",
    "cloud_cover",
    "wind_speed_10m",
}, ",")

---@type table<integer, AmbientWeatherCondition>
local CONDITION_BY_CODE = {
    [0]  = "clear",
    [1]  = "mainly_clear",
    [2]  = "partly_cloudy",
    [3]  = "overcast",
    [45] = "fog",
    [48] = "fog",
    [51] = "drizzle",
    [53] = "drizzle",
    [55] = "drizzle",
    [56] = "freezing_rain",
    [57] = "freezing_rain",
    [61] = "rain",
    [63] = "rain",
    [65] = "heavy_rain",
    [66] = "freezing_rain",
    [67] = "freezing_rain",
    [71] = "snow",
    [73] = "snow",
    [75] = "snow",
    [77] = "snow",
    [80] = "rain",
    [81] = "rain",
    [82] = "heavy_rain",
    [85] = "snow",
    [86] = "snow",
    [95] = "thunder",
    [96] = "thunder",
    [99] = "thunder",
}

---@param value string?
---@return string
local function trim(value)
    if type(value) ~= "string" then
        return ""
    end

    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param err string?
---@param fallback string
---@return string
local function shortError(err, fallback)
    local text = (err or ""):gsub("%s+", " ")
    text       = trim(text)

    if text == "" then
        return fallback
    end
    if #text > 160 then
        text = text:sub(1, 157) .. "..."
    end

    return text
end

--- Coordinate formatting kept stable for tests: 4 decimals, trailing zeros trimmed.
---@param value number
---@return string
local function formatCoord(value)
    local text = string.format("%.4f", value)
    text       = text:gsub("0+$", ""):gsub("%.$", "")

    if text == "-0" then
        return "0"
    end

    return text
end

--- Map a WMO weather code to the plugin's condition vocabulary.
--- `conditions` always starts with `condition`, adds "hail" for 96/99 and
--- "rain" for the heavy/freezing rain families.
---@param code integer?
---@return { condition: AmbientWeatherCondition, conditions: AmbientWeatherCondition[] }
function M.mapWeatherCode(code)
    local value     = tonumber(code)
    local condition = (value and CONDITION_BY_CODE[value]) or "unknown"

    ---@type AmbientWeatherCondition[]
    local conditions = { condition }

    if value == 96 or value == 99 then
        table.insert(conditions, "hail")
    end
    if condition == "heavy_rain" or condition == "freezing_rain" then
        table.insert(conditions, "rain")
    end

    return { condition = condition, conditions = conditions }
end

--- Normalize the minutely series into a plain array of numbers.
--- Accepts the raw API object (`{ precipitation = {...} }`), a bare array of
--- numbers, or a bare array of `{ precipitation = ... }` entries.
---@param minutely_15 table?
---@return number[]
local function precipitationSeries(minutely_15)
    local values = {}
    if type(minutely_15) ~= "table" then
        return values
    end

    local series = minutely_15.precipitation
    if type(series) ~= "table" then
        series = minutely_15
    end

    for index, entry in ipairs(series) do
        if type(entry) == "table" then
            entry = entry.precipitation
        end
        values[index] = tonumber(entry) or 0
    end

    return values
end

--- Sum the next four 15 minute buckets and find the first incoming rain bucket.
--- Bucket 1 is the bucket currently in progress, so scanning starts at bucket 2.
---@param minutely_15 table?   -- raw `minutely_15` object or a precipitation array
---@param current_precipitation number?  -- precipitation right now, in mm
---@return { next_60m_mm: number, incoming_min: integer? }
function M.summarize(minutely_15, current_precipitation)
    local values = precipitationSeries(minutely_15)

    local next_60m_mm = 0
    for index = 1, math.min(4, #values) do
        next_60m_mm = next_60m_mm + values[index]
    end
    -- keep float noise out of the reported value
    next_60m_mm = tonumber(string.format("%.2f", next_60m_mm)) or 0

    local incoming_min = nil
    local current      = tonumber(current_precipitation) or 0

    if current < 0.1 then
        for index = 2, math.min(5, #values) do
            if values[index] >= 0.1 then
                incoming_min = (index - 1) * 15
                break
            end
        end
    end

    return { next_60m_mm = next_60m_mm, incoming_min = incoming_min }
end

--- Turn a forecast payload into AmbientWeatherData.
---@param body string
---@param opts? { now?: integer, location_name?: string }
---@return AmbientResult<AmbientWeatherData, string>
function M.parse(body, opts)
    opts = opts or {}

    if type(body) ~= "string" or body == "" then
        return result.err("empty weather response")
    end

    local decoded_ok, decoded = pcall(vim.json.decode, body)
    if not decoded_ok then
        return result.err("invalid weather JSON: " .. tostring(decoded))
    end
    if type(decoded) ~= "table" then
        return result.err("invalid weather JSON: expected an object")
    end

    local current = decoded.current
    if type(current) ~= "table" then
        return result.err("weather response is missing current conditions")
    end

    local precipitation_mm = tonumber(current.precipitation) or 0
    local minutely_15      = type(decoded.minutely_15) == "table" and decoded.minutely_15 or nil
    local summary          = M.summarize(minutely_15, precipitation_mm)

    local mapped = M.mapWeatherCode(current.weather_code)

    ---@type AmbientWeatherData
    local data = {
        condition                 = mapped.condition,
        conditions                = mapped.conditions,
        temperature_c             = tonumber(current.temperature_2m),
        feels_like_c              = tonumber(current.apparent_temperature),
        humidity                  = tonumber(current.relative_humidity_2m),
        precipitation_mm          = precipitation_mm,
        precipitation_next_60m_mm = summary.next_60m_mm,
        rain_incoming_within_min  = summary.incoming_min,
        wind_kph                  = tonumber(current.wind_speed_10m),
        cloud_cover               = tonumber(current.cloud_cover),
        is_day                    = tonumber(current.is_day) == 1,
        weather_code              = tonumber(current.weather_code),
        observed_at               = tonumber(opts.now) or os.time(),
        provider                  = "open_meteo",
        location_name             = opts.location_name,
    }

    return result.ok(data)
end

--- Build the forecast request URL. Parameter order is stable on purpose.
---@param location AmbientWeatherLocation
---@param units? string  -- "imperial" switches to F/mph, anything else is metric
---@return string
function M.buildUrl(location, units)
    location = location or {}

    local latitude  = tonumber(location.latitude) or 0
    local longitude = tonumber(location.longitude) or 0

    local url = FORECAST_URL
        .. "?latitude=" .. formatCoord(latitude)
        .. "&longitude=" .. formatCoord(longitude)
        .. "&current=" .. CURRENT_FIELDS
        .. "&minutely_15=precipitation"
        .. "&timezone=auto"
        .. "&forecast_days=1"

    if units == "imperial" then
        url = url .. "&temperature_unit=fahrenheit&wind_speed_unit=mph"
    end

    return url
end

--- Fetch current weather (and the next hour of precipitation) for a location.
---@param opts { location: AmbientWeatherLocation, timeout_ms: integer, http?: function, doh_url?: string, now?: integer }
---@param cb fun(res: AmbientResult<AmbientWeatherData, string>)
function M.fetch(opts, cb)
    if type(cb) ~= "function" then
        return
    end

    opts = opts or {}

    local location   = opts.location or {}
    local timeout_ms = tonumber(opts.timeout_ms) or DEFAULT_TIMEOUT_MS
    local doh_url    = opts.doh_url
    local done       = false

    ---@param res AmbientResult<AmbientWeatherData, string>
    local function finish(res)
        if done then
            return
        end
        done = true

        cb(res)
    end

    ---@param place AmbientWeatherLocation
    local function request(place)
        require("ambient.context.http").get(M.buildUrl(place), {
            timeout_ms = timeout_ms,
            http       = opts.http,
            doh_url    = doh_url,
        }, function(resp)
            if not resp or not resp.ok then
                finish(result.err(
                    "weather request failed: " .. shortError(resp and resp.err, "no response")
                ))
                return
            end

            finish(M.parse(resp.body, {
                now           = opts.now,
                location_name = place.name or place.city,
            }))
        end)
    end

    local latitude  = tonumber(location.latitude)
    local longitude = tonumber(location.longitude)

    if latitude and longitude then
        request({
            latitude  = latitude,
            longitude = longitude,
            name      = location.name,
            city      = location.city,
        })
        return
    end

    local city = type(location.city) == "string" and trim(location.city) or ""
    if city == "" then
        finish(result.err("location requires latitude/longitude or a city"))
        return
    end

    require("ambient.context.providers.geocode").resolve(city, {
        timeout_ms = timeout_ms,
        http       = opts.http,
        doh_url    = doh_url,
    }, function(geo)
        if not geo or not geo.ok then
            finish(result.err(
                "geocoding failed: " .. shortError(geo and geo.err, "no results")
            ))
            return
        end

        request({
            latitude  = geo.latitude,
            longitude = geo.longitude,
            name      = geo.name,
            city      = city,
        })
    end)
end

return M
