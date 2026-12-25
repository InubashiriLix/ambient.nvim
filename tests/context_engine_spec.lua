local t       = require("tests.testlib")
local result  = require("ambient.common.result")
local context = require("ambient.context")

---@param condition string
---@param extra? table
---@return table
local function weatherData(condition, extra)
    local data = {
        condition     = condition,
        conditions    = { condition },
        is_day        = true,
        precipitation_mm = 0,
        provider      = "test",
        observed_at   = 0,
    }

    for key, value in pairs(extra or {}) do
        data[key] = value
    end

    return data
end

---@param hour integer
---@param minute? integer
---@return table
local function timeAt(hour, minute)
    minute = minute or 0
    return {
        hour           = hour,
        minute         = minute,
        minutes_of_day = hour * 60 + minute,
        weekday        = 1,
        night          = hour >= 20 or hour < 6,
    }
end

---@param data table
---@param stale? boolean
---@return table
local function makeWeather(data, stale)
    local weather = {
        data       = data,
        stale      = stale == true,
        refresh_count = 0,
    }

    function weather:setup()
        return result.ok(nil)
    end

    function weather:snapshot()
        local item = self.data
        return {
            condition                = item.condition,
            conditions               = item.conditions,
            temperature_c            = item.temperature_c,
            feels_like_c             = item.feels_like_c,
            humidity                 = item.humidity,
            precipitation_mm         = item.precipitation_mm or 0,
            precipitation_next_60m_mm = item.precipitation_next_60m_mm,
            rain_incoming_within_min = item.rain_incoming_within_min,
            wind_kph                 = item.wind_kph,
            cloud_cover              = item.cloud_cover,
            is_day                   = item.is_day ~= false,
            weather_code             = item.weather_code,
            observed_at              = item.observed_at,
            provider                 = item.provider,
            location_name            = item.location_name,
            stale                    = self.stale,
            fetched_at               = 1000,
            error                    = self.error,
        }
    end

    function weather:refresh(cb)
        self.refresh_count = self.refresh_count + 1
        if cb ~= nil then
            cb(result.ok(self.data))
        end
        return result.ok(nil)
    end

    function weather:nextDelayMs()
        return 900000
    end

    function weather:needsRefresh()
        return false
    end

    function weather:fetchedAt()
        return 1000
    end

    function weather:inject(injected)
        self.data  = injected
        self.stale = false
    end

    function weather:setCity(city)
        self.city = city
    end

    function weather:setCoordinates(latitude, longitude)
        self.latitude  = latitude
        self.longitude = longitude
    end

    return weather
end

---@param state? string
---@param current? string
---@return table
local function makeScheduler(state, current)
    local scheduler = {
        state   = state or "READY",
        current = current or "/music/ambient",
        calls   = {},
        pending = nil,
    }

    function scheduler:requestPlaylist(path, opts)
        table.insert(self.calls, { path = path, opts = opts })

        if opts ~= nil and opts.switch == "never" then
            return result.ok({ mode = "recorded" })
        end

        if self.state == "PLAYING" and opts ~= nil and opts.switch == "immediate" then
            self.current = path
            return result.ok({ mode = "applied" })
        end

        if opts ~= nil and opts.autoplay == true
            and (self.state == "READY" or self.state == "STOPPED")
        then
            self.current = path
            self.state   = "PLAYING"
            return result.ok({ mode = "applied" })
        end

        self.pending = { abs_path = path }
        return result.ok({ mode = "pending" })
    end

    function scheduler:currentPlaylistPath()
        return self.current
    end

    function scheduler:getPendingSwitch()
        return self.pending
    end

    return scheduler
end

---@param overrides? table
---@return table
local function makeConfig(overrides)
    local config = {
        enable               = true,
        switch               = "next_track",
        autoplay             = false,
        respect_manual       = true,
        restore_previous     = true,
        suspend_during_focus = true,
        notify_on_switch     = false,
        tick                 = { interval_ms = 60000 },
        settle               = { polls = 2, min_dwell_ms = 0 },
        weather              = {
            enable       = true,
            provider     = "open_meteo",
            location     = { latitude = 31.23, longitude = 121.47 },
            refresh_ms   = 900000,
            timeout_ms   = 8000,
            cache_ttl_ms = 1800000,
        },
        playlists            = {
            { name = "ambient", abs_path = "/music/ambient" },
            { name = "rain", abs_path = "/music/rain" },
            { name = "storm", abs_path = "/music/storm" },
            { name = "night", abs_path = "/music/night" },
            { name = "focus", abs_path = "/music/focus" },
        },
        rules                = {
            {
                name     = "storm",
                priority = 100,
                playlist = "storm",
                when     = { weather = { conditions = { "thunder" } } },
            },
            {
                name     = "rain",
                priority = 90,
                playlist = "rain",
                when     = { weather = { conditions = { "rain", "drizzle" } } },
            },
            {
                name     = "night",
                priority = 20,
                playlist = "night",
                when     = { time = { after = "22:00", before = "06:00" } },
            },
        },
    }

    for key, value in pairs(overrides or {}) do
        config[key] = value
    end

    return config
end

---@param opts? table
---@return table
local function setup(opts)
    opts = opts or {}

    local clock     = { value = opts.now or 1000000 }
    local scheduler = makeScheduler(opts.state, opts.current)
    local weather   = makeWeather(opts.data or weatherData("clear"), opts.stale)

    local time = opts.time or function()
        return timeAt(12, 0)
    end

    local focus = opts.focus or function()
        return { active = false, phase = "IDLE" }
    end

    local config = makeConfig(opts.config)
    local ready  = context.setup(config, {
        schedule  = scheduler,
        weather   = weather,
        clock     = function()
            return clock.value
        end,
        time      = time,
        focus     = focus,
        timers    = false,
        autostart = false,
    })

    t.truthy(ready.ok, tostring(ready.err))

    return {
        clock     = clock,
        scheduler = scheduler,
        weather   = weather,
        config    = config,
        time      = time,
        focus     = focus,
    }
end

t.test("weather rules require consecutive stable evaluations", function()
    local env = setup({ data = weatherData("rain") })

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 0)
    t.eq(context.status().candidate_count, 1)

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/rain")
    t.eq(env.scheduler.calls[1].opts.switch, "next_track")
    t.eq(context.status().active_rule, "rain")
    t.eq(context.status().pending.abs_path, "/music/rain")
end)

t.test("higher priority rules win when several match", function()
    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 0 } },
        data   = weatherData("thunder", { conditions = { "rain", "thunder" } }),
    })

    context.evaluate("test")

    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/storm")
end)

t.test("minimum dwell time blocks rapid switching", function()
    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 600000 } },
        data   = weatherData("rain"),
    })

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)

    env.weather.data = weatherData("thunder")
    env.clock.value  = env.clock.value + 100
    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)

    env.clock.value = env.clock.value + 600
    context.evaluate("test")
    t.eq(#env.scheduler.calls, 2)
    t.eq(env.scheduler.calls[2].path, "/music/storm")
end)

t.test("clearing the condition restores the previous playlist", function()
    local env = setup({
        config = { settle = { polls = 2, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
    })

    context.evaluate("test")
    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)

    env.weather.data = weatherData("clear")
    env.clock.value  = env.clock.value + 1000

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)
    context.evaluate("test")

    t.eq(#env.scheduler.calls, 2)
    t.eq(env.scheduler.calls[2].path, "/music/ambient")
    t.eq(context.status().active_rule, nil)
end)

t.test("manual selection blocks restore until the condition really changes", function()
    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
    })

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)

    context.note_manual_action()

    env.weather.data = weatherData("clear")
    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)
    t.truthy(context.status().manual_override)

    env.weather.data = weatherData("thunder")
    context.evaluate("test")
    t.eq(#env.scheduler.calls, 2)
    t.eq(env.scheduler.calls[2].path, "/music/storm")
end)

t.test("focus mode suspends automatic playlist switching", function()
    local focus_active = { active = true, phase = "FOCUS" }

    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
        focus  = function()
            return focus_active
        end,
    })

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 0)

    focus_active = { active = false, phase = "IDLE" }
    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/rain")
end)

t.test("rules that target the focus phase still apply during focus", function()
    local env = setup({
        data  = weatherData("clear"),
        focus = function()
            return { active = true, phase = "FOCUS" }
        end,
        config = {
            settle = { polls = 1, min_dwell_ms = 0 },
            rules  = {
                {
                    name     = "focus",
                    priority = 50,
                    playlist = "focus",
                    when     = { focus = { phase = "FOCUS" } },
                },
            },
        },
    })

    context.evaluate("test")

    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/focus")
end)

t.test("stale weather blocks weather rules without touching playback", function()
    local env = setup({
        config = { settle = { polls = 2, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
        stale  = true,
    })

    context.evaluate("test")
    context.evaluate("test")
    context.evaluate("test")

    t.eq(#env.scheduler.calls, 0)
    t.eq(context.status().active_rule, nil)
end)

t.test("stale weather still allows time based rules", function()
    local env = setup({
        data   = weatherData("rain"),
        stale  = true,
        time   = function()
            return timeAt(23, 0)
        end,
        config = {
            settle = { polls = 1, min_dwell_ms = 0 },
            rules  = {
                {
                    name     = "night",
                    priority = 20,
                    playlist = "night",
                    when     = { time = { after = "22:00", before = "06:00" } },
                },
            },
        },
    })

    context.evaluate("test")

    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/night")
end)

t.test("switch never records the rule without requesting playback", function()
    local env = setup({
        config = {
            switch = "never",
            settle = { polls = 1, min_dwell_ms = 0 },
        },
        data   = weatherData("rain"),
    })

    context.evaluate("test")

    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].opts.switch, "never")
    t.eq(context.status().active_rule, "rain")

    env.weather.data = weatherData("clear")
    context.evaluate("test")

    t.eq(#env.scheduler.calls, 1)
    t.eq(context.status().active_rule, nil)
end)

t.test("autoplay starts playback when the scheduler is idle", function()
    local env = setup({
        config = {
            autoplay = true,
            settle   = { polls = 1, min_dwell_ms = 0 },
        },
        state  = "READY",
        data   = weatherData("rain"),
    })

    context.evaluate("test")

    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].opts.autoplay, true)
    t.eq(env.scheduler.state, "PLAYING")
    t.eq(env.scheduler.current, "/music/rain")
end)

t.test("weather test presets apply immediately", function()
    local env = setup({})

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 0)

    local tested = context.testWeather("rain")
    t.truthy(tested.ok, tostring(tested.err))
    t.eq(tested.value.rule, "rain")
    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/rain")
    t.eq(context.status().active_rule, "rain")
end)

t.test("unknown weather test presets fail with the available names", function()
    setup({})

    local tested = context.testWeather("meteor")
    t.falsy(tested.ok)
    t.truthy(tostring(tested.err):find("rain", 1, true) ~= nil)
end)

t.test("apply rule bypasses dwell, focus and manual gates", function()
    local env = setup({
        data  = weatherData("clear"),
        focus = function()
            return { active = true, phase = "FOCUS" }
        end,
        config = {
            settle = { polls = 2, min_dwell_ms = 600000 },
        },
    })

    context.note_manual_action()
    local applied = context.applyRule("rain")

    t.truthy(applied.ok, tostring(applied.err))
    t.eq(#env.scheduler.calls, 1)
    t.eq(env.scheduler.calls[1].path, "/music/rain")
    t.eq(env.scheduler.calls[1].opts.autoplay, true)
end)

t.test("clear override returns to the previous playlist", function()
    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
    })

    context.evaluate("test")
    t.eq(#env.scheduler.calls, 1)

    local cleared = context.clearOverride()
    t.truthy(cleared.ok, tostring(cleared.err))

    t.eq(#env.scheduler.calls, 2)
    t.eq(env.scheduler.calls[2].path, "/music/ambient")
    t.eq(context.status().active_rule, nil)
    t.falsy(context.status().manual_override)
end)

t.test("runtime switch mode overrides the config default", function()
    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
    })

    local switched = context.setSwitch("immediate")
    t.truthy(switched.ok)

    context.evaluate("test")

    t.eq(env.scheduler.calls[1].opts.switch, "immediate")

    local invalid = context.setSwitch("sometimes")
    t.falsy(invalid.ok)
end)

t.test("refresh fetches through the weather source and re-evaluates", function()
    local env = setup({
        config = { settle = { polls = 1, min_dwell_ms = 0 } },
        data   = weatherData("rain"),
    })

    env.weather.data = weatherData("clear")

    local done = false
    local refreshed = context.refresh(function(res)
        done = true
        t.truthy(res.ok, tostring(res.err))
    end)

    t.truthy(refreshed.ok, tostring(refreshed.err))
    t.truthy(done)
    t.eq(env.weather.refresh_count, 1)
end)

t.test("runtime location overrides are forwarded to the weather source", function()
    local env = setup({})

    t.truthy(context.setCity("Reykjavik").ok)
    t.eq(env.weather.city, "Reykjavik")

    t.truthy(context.setCoordinates(64.15, -21.94).ok)
    t.eq(env.weather.latitude, 64.15)
    t.eq(env.weather.longitude, -21.94)

    t.falsy(context.setCity("").ok)
    t.falsy(context.setCoordinates(120, 10).ok)
end)

t.test("status exposes rules, weather and settle configuration", function()
    local env = setup({ data = weatherData("rain", { temperature_c = 18.4 }) })

    local status = context.status()
    t.eq(status.ready, true)
    t.eq(status.enabled, true)
    t.eq(status.rule_count, 3)
    t.eq(status.settle.polls, 2)
    t.eq(status.switch, "next_track")
    t.eq(status.weather.condition, "rain")
    t.eq(status.weather.temperature_c, 18.4)
    t.eq(#context.rules(), 3)
    t.truthy(env.weather.data ~= nil)

    local found = context.findRule("rain")
    t.truthy(found ~= nil)
    t.eq(found.playlist_path, "/music/rain")
end)
