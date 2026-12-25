local t        = require("tests.testlib")
local auto     = require("ambient.context.providers.auto")
local open     = require("ambient.context.providers.open_meteo")
local weather  = require("ambient.context.providers.weather_cn")

local original_open_fetch    = open.fetch
local original_weather_fetch = weather.fetch

local function restore()
    open.fetch    = original_open_fetch
    weather.fetch = original_weather_fetch
end

t.test("auto prefers Open-Meteo when it succeeds", function()
    local calls = {}

    open.fetch = function(_, cb)
        table.insert(calls, "open_meteo")
        cb({ ok = true, value = { provider = "open_meteo", condition = "rain" } })
    end
    weather.fetch = function(_, cb)
        table.insert(calls, "weather_cn")
        cb({ ok = true, value = { provider = "weather_cn", condition = "clear" } })
    end

    local captured
    auto.fetch({ location = { latitude = 31.23, longitude = 121.47 } }, function(res)
        captured = res
    end)

    t.eq(calls, { "open_meteo" })
    t.truthy(captured.ok)
    t.eq(captured.value.provider, "open_meteo")
    restore()
end)

t.test("auto falls back to weather_cn with its own provider tag", function()
    local calls = {}

    open.fetch = function(_, cb)
        table.insert(calls, "open_meteo")
        cb({ ok = false, err = "connection timed out" })
    end
    weather.fetch = function(_, cb)
        table.insert(calls, "weather_cn")
        cb({ ok = true, value = { provider = "weather_cn", condition = "cloudy" } })
    end

    local captured
    auto.fetch({ location = { city_code = "101020100" } }, function(res)
        captured = res
    end)

    t.eq(calls, { "open_meteo", "weather_cn" })
    t.truthy(captured.ok)
    t.eq(captured.value.provider, "weather_cn")
    restore()
end)

t.test("auto reports both failures", function()
    open.fetch = function(_, cb)
        cb({ ok = false, err = "open timeout" })
    end
    weather.fetch = function(_, cb)
        cb({ ok = false, err = "cn timeout" })
    end

    local captured
    auto.fetch({ location = {} }, function(res)
        captured = res
    end)

    t.falsy(captured.ok)
    t.truthy(captured.err:find("open timeout", 1, true) ~= nil)
    t.truthy(captured.err:find("cn timeout", 1, true) ~= nil)
    restore()
end)
