local t       = require("tests.testlib")
local result  = require("ambient.common.result")
local weather = require("ambient.context.sources.weather")

local function weatherData(condition)
    return {
        condition      = condition,
        conditions     = { condition },
        is_day         = true,
        precipitation_mm = 0,
        provider       = "test",
        observed_at    = 100,
    }
end

local function providerWith(queue)
    local provider = { calls = 0 }

    function provider.fetch(_, cb)
        provider.calls = provider.calls + 1
        local item = table.remove(queue, 1)
        if item == nil then
            cb(result.err("no response queued"))
            return
        end
        cb(item)
    end

    return provider
end

local function baseConfig()
    return {
        location     = { latitude = 31.23, longitude = 121.47 },
        refresh_ms   = 900000,
        timeout_ms   = 8000,
        cache_ttl_ms = 1800000,
    }
end

t.test("weather refresh stores a fresh snapshot and writes a cache", function()
    local clock     = { value = 1000 }
    local queue     = { result.ok(weatherData("rain")) }
    local provider  = providerWith(queue)
    local cache     = vim.fn.tempname() .. "/weather.json"

    local setup = weather:setup(baseConfig(), {
        provider   = provider,
        clock      = function()
            return clock.value
        end,
        cache_path = cache,
    })
    t.truthy(setup.ok, tostring(setup.err))

    local done = false
    local refreshed = weather:refresh(function(res)
        done = true
        t.truthy(res.ok, tostring(res.err))
    end)

    t.truthy(refreshed.ok, tostring(refreshed.err))
    t.truthy(done)

    local snapshot = weather:snapshot()
    t.eq(snapshot.condition, "rain")
    t.eq(snapshot.stale, false)
    t.eq(snapshot.fetched_at, 1000)
    t.falsy(weather:needsRefresh())
    t.eq(weather:nextDelayMs(), 900000)
    t.eq(provider.calls, 1)

    local file = io.open(cache, "r")
    t.truthy(file ~= nil, "expected the weather cache to be written")
    local content = file:read("*a")
    file:close()
    t.truthy(content:find("rain", 1, true) ~= nil)
end)

t.test("weather failures mark the snapshot stale and back off", function()
    local clock    = { value = 1000 }
    local queue    = { result.err("timeout"), result.err("timeout") }
    local provider = providerWith(queue)

    weather:setup(baseConfig(), {
        provider   = provider,
        clock      = function()
            return clock.value
        end,
        cache_path = vim.fn.tempname() .. "/weather.json",
    })

    weather:refresh()
    t.eq(weather:isStale(), true)
    t.eq(weather:failureCount(), 1)
    t.eq(weather:nextDelayMs(), 900000)

    weather:refresh()
    t.eq(weather:failureCount(), 2)
    t.eq(weather:nextDelayMs(), 1800000)

    local snapshot = weather:snapshot()
    t.eq(snapshot.stale, true)
    t.eq(snapshot.error, "timeout")
end)

t.test("setup reuses a cached snapshot inside its ttl", function()
    local cache = vim.fn.tempname() .. "/weather.json"
    local clock = { value = 5000 }
    local queue = { result.ok(weatherData("snow")) }
    local provider = providerWith(queue)

    weather:setup(baseConfig(), {
        provider   = provider,
        clock      = function()
            return clock.value
        end,
        cache_path = cache,
    })
    weather:refresh()

    clock.value = 5000 + 60

    local third = providerWith({ result.ok(weatherData("clear")) })
    weather:setup(baseConfig(), {
        provider   = third,
        clock      = function()
            return clock.value
        end,
        cache_path = cache,
    })

    local snapshot = weather:snapshot()
    t.eq(snapshot.condition, "snow")
    t.eq(snapshot.stale, false)
    t.eq(third.calls, 0)
end)

t.test("expired cached snapshots are reused but marked stale", function()
    local cache = vim.fn.tempname() .. "/weather.json"
    local clock = { value = 5000 }
    local queue = { result.ok(weatherData("fog")) }
    local provider = providerWith(queue)

    weather:setup(baseConfig(), {
        provider   = provider,
        clock      = function()
            return clock.value
        end,
        cache_path = cache,
    })
    weather:refresh()

    clock.value = 5000 + 4000

    local second = providerWith({})
    weather:setup(baseConfig(), {
        provider   = second,
        clock      = function()
            return clock.value
        end,
        cache_path = cache,
    })

    local snapshot = weather:snapshot()
    t.eq(snapshot.condition, "fog")
    t.eq(snapshot.stale, true)
    t.truthy(weather:needsRefresh())
end)

t.test("injection marks the snapshot fresh without a request", function()
    local provider = providerWith({})

    weather:setup(baseConfig(), {
        provider   = provider,
        clock      = function()
            return 2000
        end,
        cache_path = vim.fn.tempname() .. "/weather.json",
    })

    weather:inject(weatherData("thunder"))

    local snapshot = weather:snapshot()
    t.eq(snapshot.condition, "thunder")
    t.eq(snapshot.stale, false)
    t.eq(provider.calls, 0)
end)

t.test("refresh rejects missing locations without calling the provider", function()
    local provider = providerWith({})
    local config   = baseConfig()
    config.location = {}

    weather:setup(config, {
        provider   = provider,
        clock      = function()
            return 1000
        end,
        cache_path = vim.fn.tempname() .. "/weather.json",
    })

    local refreshed = weather:refresh()

    t.falsy(refreshed.ok)
    t.eq(provider.calls, 0)
    t.eq(weather:isStale(), true)
end)
