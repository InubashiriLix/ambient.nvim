--- Weather source: polling, caching, staleness and backoff around a provider.

local M = {}

local result     = require("ambient.common.result")
local auto        = require("ambient.context.providers.auto")
local open_meteo  = require("ambient.context.providers.open_meteo")
local qweather    = require("ambient.context.providers.qweather")
local weather_cn  = require("ambient.context.providers.weather_cn")

local providers = {
    auto       = auto,
    open_meteo = open_meteo,
    qweather   = qweather,
    weather_cn = weather_cn,
}

---@class AmbientWeatherSnapshot
---@field condition string
---@field conditions string[]
---@field temperature_c? number
---@field feels_like_c? number
---@field humidity? number
---@field precipitation_mm number
---@field precipitation_next_60m_mm? number
---@field rain_incoming_within_min? integer
---@field wind_kph? number
---@field cloud_cover? number
---@field is_day boolean
---@field weather_code? integer
---@field observed_at? integer
---@field provider? string
---@field location_name? string
---@field stale boolean
---@field fetched_at? integer
---@field error? string

local State = {
    config     = nil,
    provider   = open_meteo,
    data       = nil,
    fetched_at = nil,
    stale      = true,
    error      = nil,
    failures   = 0,
    in_flight  = false,
    clock      = os.time,
    cache_path = nil,
}

---@param value any
---@return boolean
local function canWriteCache(value)
    return type(value) == "table" and value.fetched_at ~= nil
end

local function defaultCachePath()
    local ok, cache_dir = pcall(vim.fn.stdpath, "cache")
    if not ok or type(cache_dir) ~= "string" then
        return nil
    end

    return cache_dir .. "/ambient/weather.json"
end

---@param path string
---@return table?
local function readCache(path)
    local ok, file = pcall(io.open, path, "r")
    if not ok or file == nil then
        return nil
    end

    local content = file:read("*a")
    file:close()
    if type(content) ~= "string" or content == "" then
        return nil
    end

    local decoded_ok, decoded = pcall(vim.json.decode, content)
    if not decoded_ok or type(decoded) ~= "table" then
        return nil
    end

    return decoded
end

---@param path string
---@param payload table
local function writeCache(path, payload)
    if not canWriteCache(payload) then
        return
    end

    local ok, dir = pcall(vim.fn.fnamemodify, path, ":h")
    if ok and type(dir) == "string" then
        pcall(vim.fn.mkdir, dir, "p")
    end

    local encoded_ok, encoded = pcall(vim.json.encode, payload)
    if not encoded_ok then
        return
    end

    pcall(vim.fn.writefile, { encoded }, path)
end

---@param opts? { provider?: table, clock?: fun(): integer, cache_path?: string }
---@return AmbientResult<nil, string>
function M.setup(self, config, opts)
    opts = opts or {}

    State.config     = config
    State.clock      = opts.clock or os.time
    State.cache_path = opts.cache_path or defaultCachePath()
    State.data       = nil
    State.fetched_at = nil
    State.stale      = true
    State.error      = nil
    State.failures   = 0
    State.in_flight  = false

    if config == nil then
        return result.err("weather config is missing")
    end

    local provider_name = config.provider or "open_meteo"
    State.provider_name = provider_name

    State.provider = opts.provider
    if State.provider == nil then
        State.provider = providers[provider_name]
    end
    if State.provider == nil then
        return result.err("unknown weather provider: " .. tostring(config.provider))
    end

    if State.cache_path ~= nil then
        local cached = readCache(State.cache_path)
        if cached ~= nil
            and type(cached.data) == "table"
            and (opts.provider ~= nil
                or cached.data.provider == nil
                or provider_name == "auto"
                or cached.data.provider == provider_name)
        then
            State.data       = cached.data
            State.fetched_at = cached.fetched_at
            State.stale      = true

            local age_ms = (State.clock() - (cached.fetched_at or 0)) * 1000
            if age_ms >= 0 and age_ms <= (config.cache_ttl_ms or 0) then
                State.stale = false
            end

            -- auto prefers Open-Meteo; a cached weather_cn result should not
            -- suppress the first better-data refresh after startup.
            if provider_name == "auto" and cached.data.provider ~= "open_meteo" then
                State.stale = true
            end
        end
    end

    return result.ok(nil)
end

---@return AmbientWeatherSnapshot
function M.snapshot(self)
    local data = State.data
    return {
        condition                = data and data.condition or nil,
        conditions               = data and data.conditions or {},
        temperature_c            = data and data.temperature_c or nil,
        feels_like_c             = data and data.feels_like_c or nil,
        humidity                 = data and data.humidity or nil,
        precipitation_mm         = data and data.precipitation_mm or 0,
        precipitation_next_60m_mm = data and data.precipitation_next_60m_mm or nil,
        rain_incoming_within_min = data and data.rain_incoming_within_min or nil,
        wind_kph                 = data and data.wind_kph or nil,
        cloud_cover              = data and data.cloud_cover or nil,
        is_day                   = data and data.is_day or true,
        weather_code             = data and data.weather_code or nil,
        observed_at              = data and data.observed_at or nil,
        provider                 = data and data.provider or nil,
        location_name            = data and data.location_name or nil,
        stale                    = State.stale,
        fetched_at               = State.fetched_at,
        error                    = State.error,
    }
end

---@return table?
function M.data(self)
    return State.data
end

---@return boolean
function M.isStale(self)
    return State.stale
end

---@return integer
function M.failureCount(self)
    return State.failures
end

---@return boolean
function M.isInFlight(self)
    return State.in_flight
end

---@return integer?
function M.fetchedAt(self)
    return State.fetched_at
end

---@return string?
function M.lastError(self)
    return State.error
end

---@param location AmbientWeatherLocation
function M.setLocation(self, location)
    if State.config == nil then
        return
    end

    State.config.location = location
    State.error           = nil
end

---@param city string
function M.setCity(self, city)
    M.setLocation(self, { city = city })
end

---@param latitude number
---@param longitude number
function M.setCoordinates(self, latitude, longitude)
    M.setLocation(self, { latitude = latitude, longitude = longitude })
end

---@return AmbientWeatherLocation?
function M.location(self)
    if State.config == nil then
        return nil
    end

    return State.config.location
end

---@return boolean
function M.needsRefresh(self)
    if State.data == nil or State.fetched_at == nil or State.stale then
        return true
    end

    local refresh_ms = (State.config and State.config.refresh_ms) or 0
    local age_ms     = (State.clock() - State.fetched_at) * 1000
    return age_ms >= refresh_ms
end

---Delay until the next attempt. Grows on consecutive failures, capped at 1h.
---@return integer
function M.nextDelayMs(self)
    local base = (State.config and State.config.refresh_ms) or (15 * 60 * 1000)
    if State.failures <= 0 then
        return base
    end

    local factor = math.min(2 ^ (State.failures - 1), 16)
    return math.min(base * factor, 60 * 60 * 1000)
end

---@param cb? fun(res: AmbientResult<AmbientWeatherData, string>)
---@return AmbientResult<nil, string>
function M.refresh(self, cb)
    if State.config == nil then
        if cb ~= nil then
            cb(result.err("weather config is missing"))
        end
        return result.err("weather config is missing")
    end

    if State.in_flight then
        if cb ~= nil then
            cb(result.err("weather request already in flight"))
        end
        return result.err("weather request already in flight")
    end

    local location = State.config.location
    if location == nil then
        State.stale = true
        State.error = "weather location is not configured"
        if cb ~= nil then
            cb(result.err(State.error))
        end
        return result.err(State.error)
    end

    if State.provider_name == "open_meteo"
        and location.latitude == nil
        and location.city == nil
    then
        State.stale = true
        State.error = "weather location is not configured"
        if cb ~= nil then
            cb(result.err(State.error))
        end
        return result.err(State.error)
    end

    if State.provider_name == "weather_cn" and location.city_code == nil then
        State.stale = true
        State.error = "weather_cn requires location.city_code"
        if cb ~= nil then
            cb(result.err(State.error))
        end
        return result.err(State.error)
    end

    if State.provider_name == "qweather"
        and location.city_code == nil
        and (location.latitude == nil or location.longitude == nil)
    then
        State.stale = true
        State.error = "qweather requires location.city_code or latitude/longitude"
        if cb ~= nil then
            cb(result.err(State.error))
        end
        return result.err(State.error)
    end

    if State.provider_name == "auto"
        and location.latitude == nil
        and location.city == nil
        and location.city_code == nil
    then
        State.stale = true
        State.error = "auto weather requires location.city, latitude/longitude, or city_code"
        if cb ~= nil then
            cb(result.err(State.error))
        end
        return result.err(State.error)
    end

    State.in_flight = true

    State.provider.fetch({
        location   = location,
        timeout_ms = State.config.timeout_ms or 8000,
        doh_url    = State.config.doh_url,
        api_host   = State.config.api_host,
        key        = State.config.key,
        now        = State.clock(),
    }, function(res)
        State.in_flight = false

        if not res.ok then
            State.failures = State.failures + 1
            State.stale    = true
            State.error    = tostring(res.err)
            if cb ~= nil then
                cb(result.err(State.error))
            end
            return
        end

        State.data       = res.value
        State.fetched_at = State.clock()
        State.stale      = false
        State.error      = nil
        State.failures   = 0

        if State.cache_path ~= nil then
            writeCache(State.cache_path, {
                fetched_at = State.fetched_at,
                data       = State.data,
            })
        end

        if cb ~= nil then
            cb(result.ok(State.data))
        end
    end)

    return result.ok(nil)
end

---Inject a snapshot without touching the network. Used by `:Ambient weather test`.
---@param data table
function M.inject(self, data)
    State.data       = data
    State.fetched_at = State.clock()
    State.stale      = false
    State.error      = nil
    State.failures   = 0
end

---Forget the current snapshot and cache state.
function M.reset(self)
    State.data       = nil
    State.fetched_at = nil
    State.stale      = true
    State.error      = nil
    State.failures   = 0
    State.in_flight  = false
end

---Test hook: replace the provider.
---@param provider table
function M.setProvider(self, provider)
    State.provider = provider
end

return M
