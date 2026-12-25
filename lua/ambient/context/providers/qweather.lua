--- QWeather (和风天气) provider.
---
--- QWeather requires a per-account API Host and key. It provides observed
--- current conditions, a 5-minute precipitation series for the next two hours,
--- and hourly forecasts. The minutely endpoint is what makes
--- `rain_incoming_within_min` meaningful; when it is unavailable the current
--- conditions still load and the incoming field stays nil.

local result     = require("ambient.common.result")
local http       = require("ambient.context.http")
local weather_cn = require("ambient.context.providers.weather_cn")

local M = {}

local DEFAULT_TIMEOUT_MS = 8000

---@type table<integer, AmbientWeatherCondition>
local CONDITION_BY_ICON = {
    [100] = "clear",
    [150] = "clear",
    [101] = "cloudy",
    [151] = "cloudy",
    [102] = "partly_cloudy",
    [152] = "partly_cloudy",
    [103] = "partly_cloudy",
    [153] = "partly_cloudy",
    [104] = "overcast",

    [300] = "rain",
    [301] = "heavy_rain",
    [302] = "thunder",
    [303] = "thunder",
    [304] = "hail",
    [305] = "drizzle",
    [306] = "rain",
    [307] = "heavy_rain",
    [308] = "heavy_rain",
    [309] = "drizzle",
    [310] = "heavy_rain",
    [311] = "heavy_rain",
    [312] = "heavy_rain",
    [313] = "freezing_rain",
    [314] = "rain",
    [315] = "rain",
    [316] = "heavy_rain",
    [317] = "heavy_rain",
    [318] = "heavy_rain",
    [399] = "rain",

    [400] = "snow",
    [401] = "snow",
    [402] = "snow",
    [403] = "snow",
    [404] = "snow",
    [405] = "snow",
    [406] = "snow",
    [407] = "snow",
    [408] = "snow",
    [409] = "snow",
    [410] = "snow",
    [499] = "snow",

    [500] = "fog",
    [501] = "fog",
    [502] = "fog",
    [503] = "fog",
    [504] = "fog",
    [507] = "fog",
    [508] = "fog",
    [509] = "fog",
    [510] = "fog",
    [511] = "fog",
    [512] = "fog",
    [513] = "fog",
    [514] = "fog",
    [515] = "fog",
}

---@param value string?
---@return string
local function trim(value)
    if type(value) ~= "string" then
        return ""
    end
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param value string?
---@return string
local function shortError(value)
    local text = tostring(value or ""):gsub("%s+", " ")
    text = trim(text)
    if #text > 160 then
        text = text:sub(1, 157) .. "..."
    end
    if text == "" then
        return "no response"
    end
    return text
end

---Normalize an API Host into a scheme + host without a trailing slash.
---@param value string?
---@return string?
function M.normalizeHost(value)
    local host = trim(value)
    if host == "" then
        return nil
    end
    if host:match("^https?://") == nil then
        host = "https://" .. host
    end
    return host:gsub("/+$", "")
end

---@param value string
---@return string
local function encode(value)
    if type(vim.uri_encode) == "function" then
        return vim.uri_encode(value)
    end
    return (tostring(value):gsub("([^%w%-%._~])", function(char)
        return string.format("%%%02X", char:byte())
    end))
end

---Map a QWeather icon code to the plugin's condition vocabulary.
---Falls back to the Chinese text mapping when the icon is unknown.
---@param icon string|number?
---@param text string?
---@return { condition: AmbientWeatherCondition, conditions: AmbientWeatherCondition[] }
function M.mapIcon(icon, text)
    local code      = tonumber(icon)
    local condition = code and CONDITION_BY_ICON[code] or nil

    if condition == nil then
        return weather_cn.mapText(text)
    end

    ---@type AmbientWeatherCondition[]
    local conditions = { condition }

    if condition == "heavy_rain" or condition == "freezing_rain" then
        table.insert(conditions, "rain")
    end
    if code == 302 or code == 303 then
        table.insert(conditions, "rain")
    end
    if code == 304 then
        table.insert(conditions, "thunder")
    end

    return { condition = condition, conditions = conditions }
end

---@param body string
---@return table?
---@return string?
local function decodeResponse(body)
    if type(body) ~= "string" or body == "" then
        return nil, "empty QWeather response"
    end

    local ok, decoded = pcall(vim.json.decode, body)
    if not ok or type(decoded) ~= "table" then
        return nil, "invalid QWeather JSON: " .. tostring(decoded)
    end

    local code = tostring(decoded.code or "")
    if code ~= "200" then
        local detail = decoded.error and decoded.error.detail or decoded.error
        return nil, "QWeather error " .. (code ~= "" and code or "unknown")
            .. (detail ~= nil and (": " .. tostring(detail)) or "")
    end

    return decoded, nil
end

---@param now table
---@param opts { now?: integer, location_name?: string }
---@return AmbientWeatherData
local function currentData(now, opts)
    local mapped = M.mapIcon(now.icon, now.text)
    local icon   = tonumber(now.icon)

    local is_day = true
    if icon ~= nil then
        if icon >= 150 and icon <= 153 then
            is_day = false
        end
    else
        local hour = tonumber(os.date("%H")) or 12
        is_day = hour >= 6 and hour < 18
    end

    return {
        condition                 = mapped.condition,
        conditions                = mapped.conditions,
        temperature_c             = tonumber(now.temp),
        feels_like_c              = tonumber(now.feelsLike),
        humidity                  = tonumber(now.humidity),
        precipitation_mm          = tonumber(now.precip) or 0,
        precipitation_next_60m_mm = 0,
        rain_incoming_within_min  = nil,
        wind_kph                  = tonumber(now.windSpeed),
        cloud_cover               = tonumber(now.cloud),
        is_day                    = is_day,
        observed_at               = tonumber(opts.now) or os.time(),
        provider                  = "qweather",
        location_name             = opts.location_name,
    }
end

---Turn a QWeather current-conditions payload into AmbientWeatherData.
---@param body string
---@param opts? { now?: integer, location_name?: string }
---@return AmbientResult<AmbientWeatherData, string>
function M.parse(body, opts)
    opts = opts or {}

    local decoded, decode_err = decodeResponse(body)
    if decoded == nil then
        return result.err(decode_err)
    end
    if type(decoded.now) ~= "table" then
        return result.err("QWeather response is missing now conditions")
    end

    return result.ok(currentData(decoded.now, opts))
end

---Normalize the 5-minute precipitation series and find the first future rain
---bucket. QWeather starts the series at the current five-minute window, so a
---wet bucket at index i means rain in about i * 5 minutes.
---@param body string
---@param current_precipitation number?
---@return AmbientResult<{ next_60m_mm: number, incoming_min: integer? }, string>
function M.parseMinutely(body, current_precipitation)
    local decoded, decode_err = decodeResponse(body)
    if decoded == nil then
        return result.err(decode_err)
    end

    local series = decoded.minutely
    if type(series) ~= "table" then
        return result.err("QWeather response is missing minutely precipitation")
    end

    local values = {}
    for index, item in ipairs(series) do
        values[index] = tonumber(item and item.precip) or 0
    end

    local next_60m_mm = 0
    for index = 1, math.min(12, #values) do
        next_60m_mm = next_60m_mm + values[index]
    end
    next_60m_mm = tonumber(string.format("%.2f", next_60m_mm)) or 0

    local incoming_min = nil
    if (tonumber(current_precipitation) or 0) < 0.1 then
        for index = 1, math.min(12, #values) do
            if values[index] >= 0.1 then
                incoming_min = index * 5
                break
            end
        end
    end

    return result.ok({
        next_60m_mm = next_60m_mm,
        incoming_min = incoming_min,
    })
end

---@param host string
---@param path string
---@param location string
---@return string
function M.buildUrl(host, path, location)
    return host
        .. path
        .. "?location=" .. encode(location)
end

---@param location AmbientWeatherLocation
---@return string?
local function nowLocation(location)
    if type(location.city_code) == "string" or type(location.city_code) == "number" then
        return tostring(location.city_code)
    end

    local latitude  = tonumber(location.latitude)
    local longitude = tonumber(location.longitude)
    if latitude ~= nil and longitude ~= nil then
        return string.format("%.4f,%.4f", longitude, latitude)
    end

    return nil
end

---@param location AmbientWeatherLocation
---@return string?
local function coordinateLocation(location)
    local latitude  = tonumber(location.latitude)
    local longitude = tonumber(location.longitude)
    if latitude == nil or longitude == nil then
        return nil
    end
    return string.format("%.4f,%.4f", longitude, latitude)
end

---@param opts {
---     api_host: string,
---     key: string,
---     location: AmbientWeatherLocation,
---     timeout_ms?: integer,
---     now?: integer,
---     http?: function,
---     doh_url?: string|string[],
--- }
---@param cb fun(res: AmbientResult<AmbientWeatherData, string>)
function M.fetch(opts, cb)
    if type(cb) ~= "function" then
        return
    end

    opts = opts or {}

    local host = M.normalizeHost(opts.api_host)
    local key  = trim(opts.key)
    if host == nil then
        cb(result.err("qweather requires context.weather.api_host"))
        return
    end
    if key == "" then
        cb(result.err("qweather requires context.weather.key"))
        return
    end

    local location   = opts.location or {}
    local timeout_ms = tonumber(opts.timeout_ms) or DEFAULT_TIMEOUT_MS
    local now_place  = nowLocation(location)
    if now_place == nil then
        cb(result.err("qweather requires location.city_code or latitude/longitude"))
        return
    end

    local done = false

    ---@param res AmbientResult<AmbientWeatherData, string>
    local function finish(res)
        if done then
            return
        end
        done = true
        cb(res)
    end

    local function request(path, place, on_response)
        http.get(M.buildUrl(host, path, place), {
            timeout_ms = timeout_ms,
            compressed = true,
            headers    = { "X-QW-Api-Key: " .. key },
            http       = opts.http,
            doh_url    = opts.doh_url,
        }, on_response)
    end

    request("/v7/weather/now", now_place, function(resp)
        if resp == nil or not resp.ok then
            finish(result.err("QWeather request failed: " .. shortError(resp and resp.err)))
            return
        end

        local parsed = M.parse(resp.body, {
            now           = opts.now,
            location_name = location.name or location.city,
        })
        if not parsed.ok then
            finish(parsed)
            return
        end

        local coords = coordinateLocation(location)
        if coords == nil then
            finish(parsed)
            return
        end

        request("/v7/minutely/5m", coords, function(minutely_resp)
            local data = parsed.value

            if minutely_resp ~= nil and minutely_resp.ok then
                local summary = M.parseMinutely(minutely_resp.body, data.precipitation_mm)
                if summary.ok then
                    data.precipitation_next_60m_mm = summary.value.next_60m_mm
                    data.rain_incoming_within_min  = summary.value.incoming_min
                end
            end

            finish(result.ok(data))
        end)
    end)
end

return M
