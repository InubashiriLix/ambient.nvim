local t     = require("tests.testlib")
local rules = require("ambient.context.rules")

---@param raw table
---@return AmbientContextCompiledRule[]
local function compile(raw)
    local compiled = rules.compile(raw)
    t.truthy(compiled.ok, tostring(compiled.err))
    return compiled.value
end

---@param overrides? table
---@return AmbientContextSnapshot
local function snapshot(overrides)
    overrides = overrides or {}
    return {
        at      = 0,
        weather = overrides.weather,
        time    = overrides.time or {
            hour           = 12,
            minute         = 0,
            minutes_of_day = 12 * 60,
            weekday        = 1,
            night          = false,
        },
        focus   = overrides.focus or { active = false, phase = "IDLE" },
    }
end

---@param weather table
---@return AmbientWeatherSnapshot
local function weather(weather)
    weather.stale = weather.stale == true
    weather.conditions = weather.conditions or { weather.condition }
    return weather
end

t.test("rules compile in descending priority order", function()
    local compiled = compile({
        { name = "low", priority = 1, playlist = "a" },
        { name = "high", priority = 10, playlist = "b" },
        { name = "same-first", priority = 5, playlist = "c" },
        { name = "same-second", priority = 5, playlist = "d" },
    })

    t.eq(compiled[1].name, "high")
    t.eq(compiled[2].name, "same-first")
    t.eq(compiled[3].name, "same-second")
    t.eq(compiled[4].name, "low")
end)

t.test("weather conditions are OR and numeric bounds are AND", function()
    local compiled = compile({
        {
            name     = "rain",
            playlist = "rain",
            when     = {
                weather = {
                    conditions           = { "rain", "drizzle" },
                    precipitation_min_mm = 0.5,
                    temperature_max_c    = 20,
                },
            },
        },
    })

    local rule = compiled[1]

    t.truthy(rules.matches(rule, snapshot({
        weather = weather({ condition = "drizzle", precipitation_mm = 0.8, temperature_c = 18 }),
    })))
    t.falsy(rules.matches(rule, snapshot({
        weather = weather({ condition = "drizzle", precipitation_mm = 0.1, temperature_c = 18 }),
    })))
    t.falsy(rules.matches(rule, snapshot({
        weather = weather({ condition = "snow", precipitation_mm = 2, temperature_c = -1 }),
    })))
    t.falsy(rules.matches(rule, snapshot({
        weather = weather({ condition = "rain", precipitation_mm = 1, temperature_c = 26 }),
    })))
end)

t.test("stale weather never matches weather rules", function()
    local compiled = compile({
        { name = "rain", playlist = "rain", when = { weather = { conditions = { "rain" } } } },
    })

    t.falsy(rules.matches(compiled[1], snapshot({
        weather = weather({ condition = "rain", stale = true }),
    })))
end)

t.test("time rules support windows that cross midnight", function()
    local compiled = compile({
        {
            name     = "night",
            playlist = "night",
            when     = { time = { after = "22:00", before = "06:00" } },
        },
    })
    local rule = compiled[1]

    local function at(hour, minute)
        return snapshot({
            time = {
                hour           = hour,
                minute         = minute,
                minutes_of_day = hour * 60 + minute,
                weekday        = 1,
                night          = hour >= 20 or hour < 6,
            },
        })
    end

    t.truthy(rules.matches(rule, at(23, 30)))
    t.truthy(rules.matches(rule, at(2, 0)))
    t.falsy(rules.matches(rule, at(6, 0)))
    t.falsy(rules.matches(rule, at(12, 0)))
end)

t.test("time rules support after only, before only, weekdays and night", function()
    local after = compile({
        { name = "late", playlist = "a", when = { time = { after = "21:00" } } },
    })[1]
    local before = compile({
        { name = "early", playlist = "a", when = { time = { before = "07:00" } } },
    })[1]
    local weekday = compile({
        { name = "monday", playlist = "a", when = { time = { weekdays = { 1 } } } },
    })[1]
    local night = compile({
        { name = "nightly", playlist = "a", when = { time = { night = true } } },
    })[1]

    local late_snapshot = snapshot({
        time = { hour = 21, minute = 30, minutes_of_day = 21 * 60 + 30, weekday = 2, night = true },
    })
    local morning_snapshot = snapshot({
        time = { hour = 6, minute = 30, minutes_of_day = 6 * 60 + 30, weekday = 2, night = false },
    })

    t.truthy(rules.matches(after, late_snapshot))
    t.falsy(rules.matches(after, morning_snapshot))
    t.truthy(rules.matches(before, morning_snapshot))
    t.falsy(rules.matches(before, late_snapshot))
    t.falsy(rules.matches(weekday, late_snapshot))
    t.truthy(rules.matches(night, late_snapshot))
    t.falsy(rules.matches(night, morning_snapshot))
end)

t.test("focus rules match phase lists and active state", function()
    local compiled = compile({
        {
            name     = "focus",
            playlist = "focus",
            when     = { focus = { phase = { "FOCUS", "RELAX" }, active = true } },
        },
    })
    local rule = compiled[1]

    t.truthy(rules.matches(rule, snapshot({ focus = { active = true, phase = "FOCUS" } })))
    t.truthy(rules.matches(rule, snapshot({ focus = { active = true, phase = "RELAX" } })))
    t.falsy(rules.matches(rule, snapshot({ focus = { active = false, phase = "IDLE" } })))
end)

t.test("namespaces are ANDed together", function()
    local compiled = compile({
        {
            name     = "rainy night",
            playlist = "rain",
            when     = {
                weather = { conditions = { "rain" } },
                time    = { after = "22:00", before = "06:00" },
            },
        },
    })
    local rule = compiled[1]

    local at_noon = snapshot({
        weather = weather({ condition = "rain" }),
    })
    local at_night = snapshot({
        weather = weather({ condition = "rain" }),
        time    = {
            hour           = 23,
            minute         = 0,
            minutes_of_day = 23 * 60,
            weekday        = 1,
            night          = true,
        },
    })

    t.falsy(rules.matches(rule, at_noon))
    t.truthy(rules.matches(rule, at_night))
end)

t.test("rules with an empty when clause match everything", function()
    local compiled = compile({ { name = "always", playlist = "a" } })
    t.truthy(rules.matches(compiled[1], snapshot({})))
end)

t.test("rules describe their conditions", function()
    local compiled = compile({
        {
            name     = "rain",
            priority = 10,
            playlist = "rain",
            when     = { weather = { conditions = { "rain" } } },
        },
    })

    local description = rules.describe(compiled[1])
    t.truthy(description:find("weather:", 1, true) ~= nil)

    local plain = compile({ { name = "always", playlist = "a" } })
    t.eq(rules.describe(plain[1]), "always")
end)

t.test("rule validation rejects malformed rules", function()
    local cases = {
        { { name = "", playlist = "a" }, "name" },
        { { name = "r" }, "playlist" },
        { { name = "r", playlist = "a", switch = "soon" }, "switch" },
        { { name = "r", playlist = "a", when = { weather = { conditions = {} } } }, "conditions" },
        { { name = "r", playlist = "a", when = { weather = { nope = 1 } } }, "nope" },
        { { name = "r", playlist = "a", when = { time = { after = "25:00" } } }, "HH:MM" },
        { { name = "r", playlist = "a", when = { time = { weekdays = { 9 } } } }, "weekdays" },
        { { name = "r", playlist = "a", when = { focus = { phase = 3 } } }, "phase" },
        { { name = "r", playlist = "a", when = { solar = {} } }, "namespace" },
    }

    for _, case in ipairs(cases) do
        local valid, err = rules.validate({ case[1] })
        t.falsy(valid, "expected invalid: " .. vim.inspect(case[1]))
        t.truthy(tostring(err):find(case[2], 1, true) ~= nil,
            "expected error to mention " .. case[2] .. ", got " .. tostring(err))
    end
end)

t.test("rule validation rejects duplicate names", function()
    local valid, err = rules.validate({
        { name = "same", playlist = "a" },
        { name = "same", playlist = "b" },
    })

    t.falsy(valid)
    t.truthy(tostring(err):find("duplicated", 1, true) ~= nil)
end)

t.test("compile reports the first validation error", function()
    local compiled = rules.compile({ { name = "r", playlist = "a", switch = "soon" } })
    t.falsy(compiled.ok)
    t.truthy(tostring(compiled.err):find("switch", 1, true) ~= nil)
end)
