local t = require("tests.testlib")

local http            = require("ambient.context.http")
local geocode         = require("ambient.context.providers.geocode")
local open_meteo      = require("ambient.context.providers.open_meteo")

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

---@param name string
---@return string
local function fixture(name)
    local lines = vim.fn.readfile(root .. "/tests/fixtures/" .. name)
    return table.concat(lines, "\n")
end

local GEOCODE_BODY =
    '{"results":[{"id":1850147,"name":"Tokyo","latitude":35.6762,'
    .. '"longitude":139.6503,"country":"Japan","admin1":"Tokyo"}],"generationtime_ms":0.5}'

--- Spin the event loop until `predicate` holds (scheduled callbacks included).
---@param predicate fun(): boolean
---@return boolean
local function waitFor(predicate)
    vim.wait(2000, predicate, 5)
    return predicate()
end

---@param list string[]
---@param value string
---@return boolean
local function includes(list, value)
    for _, item in ipairs(list or {}) do
        if item == value then
            return true
        end
    end

    return false
end

---@param haystack string
---@param needle string
---@return boolean
local function contains(haystack, needle)
    return type(haystack) == "string" and haystack:find(needle, 1, true) ~= nil
end

t.test("mapWeatherCode maps WMO codes to ambient conditions", function()
    local expected = {
        [0]   = "clear",
        [3]   = "overcast",
        [45]  = "fog",
        [51]  = "drizzle",
        [61]  = "rain",
        [65]  = "heavy_rain",
        [66]  = "freezing_rain",
        [71]  = "snow",
        [80]  = "rain",
        [82]  = "heavy_rain",
        [95]  = "thunder",
        [96]  = "thunder",
        [999] = "unknown",
    }

    for code, condition in pairs(expected) do
        local mapped = open_meteo.mapWeatherCode(code)
        t.eq(mapped.condition, condition)
        t.eq(mapped.conditions[1], condition)
    end

    t.eq(open_meteo.mapWeatherCode(96).conditions, { "thunder", "hail" })
    t.eq(open_meteo.mapWeatherCode(999).conditions, { "unknown" })
    t.eq(open_meteo.mapWeatherCode(65).conditions, { "heavy_rain", "rain" })
    t.eq(open_meteo.mapWeatherCode(nil).condition, "unknown")
end)

t.test("buildUrl keeps the forecast parameters stable", function()
    local url = open_meteo.buildUrl({ latitude = 51.5, longitude = -0.1276 })

    t.truthy(contains(url, "https://api.open-meteo.com/v1/forecast?"))
    t.truthy(contains(url, "latitude=51.5"))
    t.truthy(contains(url, "longitude=-0.1276"))
    t.truthy(contains(url, "current=temperature_2m,apparent_temperature,relative_humidity_2m"))
    t.truthy(contains(url, "weather_code,cloud_cover,wind_speed_10m"))
    t.truthy(contains(url, "minutely_15=precipitation"))
    t.truthy(contains(url, "timezone=auto"))
end)

t.test("summarize reports the next hour of rain", function()
    local dry = open_meteo.summarize({ precipitation = { 0, 0, 0, 0, 0, 0, 0, 0 } }, 0)
    t.eq(dry.next_60m_mm, 0)
    t.eq(dry.incoming_min, nil)

    local later = open_meteo.summarize({ precipitation = { 0, 0.3, 0, 0, 0, 0, 0, 0 } }, 0)
    t.eq(later.next_60m_mm, 0.3)
    t.eq(later.incoming_min, 15)

    local wet = open_meteo.summarize({ precipitation = { 1.2, 0.5, 0.2, 0, 0, 0, 0, 0 } }, 1.2)
    t.eq(wet.next_60m_mm, 1.9)
    t.eq(wet.incoming_min, nil)

    local missing = open_meteo.summarize(nil, 0)
    t.eq(missing.next_60m_mm, 0)
    t.eq(missing.incoming_min, nil)

    local bare = open_meteo.summarize({ 0, 0.4, 0, 0 }, 0)
    t.eq(bare.incoming_min, 15)

    local far_away = open_meteo.summarize({ 0, 0, 0, 0, 0, 0, 0.5, 0 }, 0)
    t.eq(far_away.next_60m_mm, 0)
    t.eq(far_away.incoming_min, nil)
end)

t.test("parse normalizes a rain payload", function()
    local res = open_meteo.parse(fixture("open_meteo_rain.json"), { now = 1000 })

    t.truthy(res.ok, res.err)

    local data = res.value
    t.eq(data.condition, "rain")
    t.eq(data.conditions[1], "rain")
    t.eq(data.is_day, false)
    t.eq(data.temperature_c, 18.4)
    t.eq(data.feels_like_c, 17.9)
    t.eq(data.humidity, 86)
    t.eq(data.precipitation_mm, 1.2)
    t.eq(data.precipitation_next_60m_mm, 0)
    t.eq(data.rain_incoming_within_min, nil)
    t.eq(data.wind_kph, 14.8)
    t.eq(data.cloud_cover, 100)
    t.eq(data.weather_code, 61)
    t.eq(data.provider, "open_meteo")
    t.eq(data.observed_at, 1000)
end)

t.test("parse keeps thunder together with hail", function()
    local res = open_meteo.parse(fixture("open_meteo_thunder.json"), {
        now           = 2000,
        location_name = "Testville",
    })

    t.truthy(res.ok, res.err)

    local data = res.value
    t.eq(data.condition, "thunder")
    t.eq(data.conditions[1], "thunder")
    t.truthy(includes(data.conditions, "hail"))
    t.eq(data.temperature_c, 22.1)
    t.eq(data.precipitation_mm, 0)
    t.eq(data.precipitation_next_60m_mm, 1.2)
    t.eq(data.rain_incoming_within_min, 15)
    t.eq(data.weather_code, 96)
    t.eq(data.is_day, false)
    t.eq(data.location_name, "Testville")
end)

t.test("parse rejects malformed payloads", function()
    local broken = open_meteo.parse("{ not json", { now = 1 })
    t.falsy(broken.ok)
    t.truthy(broken.err)

    local missing = open_meteo.parse('{"latitude":1,"longitude":2}', {})
    t.falsy(missing.ok)
    t.truthy(missing.err)

    local empty = open_meteo.parse("", {})
    t.falsy(empty.ok)
end)

t.test("fetch requests the forecast and normalizes the response", function()
    local urls = {}
    local fake = function(url, _, cb)
        table.insert(urls, url)
        cb({ ok = true, status = 200, body = fixture("open_meteo_rain.json") })
    end

    local captured
    local done = false

    open_meteo.fetch({
        location   = { latitude = 51.5, longitude = -0.1276 },
        timeout_ms = 1000,
        http       = fake,
        now        = 42,
    }, function(res)
        captured = res
        done     = true
    end)

    t.truthy(waitFor(function()
        return done
    end), "fetch callback did not run")

    t.eq(#urls, 1)
    t.truthy(contains(urls[1], "latitude=51.5"))
    t.truthy(contains(urls[1], "longitude=-0.1276"))
    t.truthy(captured.ok, captured.err)
    t.eq(captured.value.condition, "rain")
    t.eq(captured.value.temperature_c, 18.4)
    t.eq(captured.value.observed_at, 42)
    t.eq(captured.value.provider, "open_meteo")

    local failed
    local failed_done = false

    open_meteo.fetch({
        location   = { latitude = 0, longitude = 0 },
        timeout_ms = 1000,
        http       = function(_, _, cb)
            cb({ ok = false, status = 28, err = "curl: (28) Operation timed out" })
        end,
    }, function(res)
        failed      = res
        failed_done = true
    end)

    t.truthy(waitFor(function()
        return failed_done
    end), "fetch failure callback did not run")

    t.falsy(failed.ok)
    t.truthy(contains(failed.err, "timed out"))
end)

t.test("fetch resolves a city before requesting the forecast", function()
    local urls = {}
    local fake = function(url, _, cb)
        table.insert(urls, url)
        if contains(url, "geocoding-api") then
            cb({ ok = true, status = 200, body = GEOCODE_BODY })
            return
        end

        cb({ ok = true, status = 200, body = fixture("open_meteo_thunder.json") })
    end

    local captured
    local done = false

    open_meteo.fetch({
        location   = { city = "Tokyo" },
        timeout_ms = 1000,
        http       = fake,
    }, function(res)
        captured = res
        done     = true
    end)

    t.truthy(waitFor(function()
        return done
    end), "city fetch callback did not run")

    t.eq(#urls, 2)
    t.truthy(contains(urls[1], "geocoding-api.open-meteo.com/v1/search"))
    t.truthy(contains(urls[1], "name=Tokyo"))
    t.truthy(contains(urls[2], "api.open-meteo.com/v1/forecast"))
    t.truthy(contains(urls[2], "latitude=35.6762"))
    t.truthy(contains(urls[2], "longitude=139.6503"))
    t.truthy(captured.ok, captured.err)
    t.eq(captured.value.location_name, "Tokyo")
    t.eq(captured.value.condition, "thunder")
end)

t.test("fetch rejects a location without coordinates or city", function()
    local captured
    local done = false

    open_meteo.fetch({ location = {}, timeout_ms = 100 }, function(res)
        captured = res
        done     = true
    end)

    t.truthy(waitFor(function()
        return done
    end))
    t.falsy(captured.ok)
    t.truthy(captured.err)
end)

t.test("geocode parses results and caches them on disk", function()
    local parsed = geocode.parse(GEOCODE_BODY)
    t.truthy(parsed.ok, parsed.err)
    t.eq(parsed.latitude, 35.6762)
    t.eq(parsed.longitude, 139.6503)
    t.eq(parsed.name, "Tokyo")

    local no_results = geocode.parse('{"results":[]}')
    t.falsy(no_results.ok)
    t.truthy(no_results.err)

    local broken = geocode.parse("not json at all")
    t.falsy(broken.ok)
    t.truthy(broken.err)

    t.eq(geocode.normalizeKey("  New   York  "), "new york")
    t.truthy(contains(geocode.buildUrl("New York"), "name=New%20York"))

    local directory  = vim.fn.tempname()
    local cache_path = directory .. "/geocode.json"
    local calls      = 0

    local fake = function(_, _, cb)
        calls = calls + 1
        cb({ ok = true, status = 200, body = GEOCODE_BODY })
    end

    local first
    local first_done = false
    geocode.resolve("  Tokyo  ", {
        timeout_ms = 1000,
        http       = fake,
        cache_path = cache_path,
        now        = 1000000,
    }, function(res)
        first      = res
        first_done = true
    end)

    t.truthy(waitFor(function()
        return first_done
    end), "geocode resolve did not run")
    t.truthy(first.ok, first.err)
    t.eq(first.name, "Tokyo")
    t.eq(calls, 1)
    t.eq(vim.fn.filereadable(cache_path), 1)

    local second
    local second_done = false
    geocode.resolve("tokyo", {
        timeout_ms = 1000,
        http       = fake,
        cache_path = cache_path,
        now        = 1001000,
    }, function(res)
        second      = res
        second_done = true
    end)

    t.truthy(waitFor(function()
        return second_done
    end), "cached geocode resolve did not run")
    t.truthy(second.ok, second.err)
    t.eq(second.latitude, 35.6762)
    t.eq(calls, 1)

    -- expired entry goes back to the network
    local third_done = false
    geocode.resolve("tokyo", {
        timeout_ms = 1000,
        http       = fake,
        cache_path = cache_path,
        now        = 2000000,
        ttl_ms     = 500,
    }, function()
        third_done = true
    end)

    t.truthy(waitFor(function()
        return third_done
    end), "expired geocode resolve did not run")
    t.eq(calls, 2)

    -- a corrupt cache must not break anything
    vim.fn.writefile({ "{ definitely not json" }, cache_path)
    local fourth
    local fourth_done = false
    geocode.resolve("Tokyo", {
        timeout_ms = 1000,
        http       = fake,
        cache_path = cache_path,
        now        = 2000000,
    }, function(res)
        fourth      = res
        fourth_done = true
    end)

    t.truthy(waitFor(function()
        return fourth_done
    end), "corrupt cache resolve did not run")
    t.truthy(fourth.ok, fourth.err)
    t.eq(calls, 3)

    vim.fn.delete(directory, "rf")
end)

t.test("http.get delegates to an injected handler exactly once", function()
    local seen = {}
    local responses = {}

    http.get("https://example.test/weather", {
        timeout_ms = 500,
        http       = function(url, opts, cb)
            table.insert(seen, { url = url, timeout_ms = opts.timeout_ms })
            cb({ ok = true, status = 200, body = "first" })
            cb({ ok = true, status = 200, body = "second" })
        end,
    }, function(resp)
        table.insert(responses, resp)
    end)

    t.truthy(waitFor(function()
        return #responses > 0
    end), "http callback did not run")
    -- give any (wrong) second invocation a chance to show up
    vim.wait(50)

    t.eq(#seen, 1)
    t.eq(seen[1].url, "https://example.test/weather")
    t.eq(seen[1].timeout_ms, 500)
    t.eq(#responses, 1)
    t.eq(responses[1].ok, true)
    t.eq(responses[1].body, "first")
end)

t.test("http.get reports an invalid url without calling the network", function()
    local captured
    local called = false

    http.get("", {
        timeout_ms = 100,
        http       = function()
            called = true
        end,
    }, function(resp)
        captured = resp
    end)

    t.truthy(waitFor(function()
        return captured ~= nil
    end))
    t.falsy(called)
    t.falsy(captured.ok)
    t.truthy(captured.err)
end)
