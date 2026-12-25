local t        = require("tests.testlib")
local qweather = require("ambient.context.providers.qweather")

local NOW = '{"code":"200","now":{"obsTime":"2026-11-11T11:00+08:00",'
    .. '"temp":"19","feelsLike":"18","icon":"305","text":"小雨",'
    .. '"wind360":"90","windDir":"东风","windScale":"2","windSpeed":"12",'
    .. '"humidity":"80","precip":"0.4","pressure":"1015","vis":"10","cloud":"90"}}'

local MINUTELY = '{"code":"200","summary":"未来两小时有小雨",'
    .. '"minutely":['
    .. '{"fxTime":"2026-11-11T11:05+08:00","precip":"0","type":"rain"},'
    .. '{"fxTime":"2026-11-11T11:10+08:00","precip":"0.2","type":"rain"},'
    .. '{"fxTime":"2026-11-11T11:15+08:00","precip":"0.3","type":"rain"}'
    .. ']}'

t.test("qweather normalizes API hosts", function()
    t.eq(qweather.normalizeHost("abc.re.qweatherapi.com"), "https://abc.re.qweatherapi.com")
    t.eq(qweather.normalizeHost("https://abc.re.qweatherapi.com/"), "https://abc.re.qweatherapi.com")
    t.eq(qweather.normalizeHost("  "), nil)
end)

t.test("qweather maps icon codes and falls back to Chinese text", function()
    local rain = qweather.mapIcon("305", "小雨")
    t.eq(rain.condition, "drizzle")
    t.eq(rain.conditions, { "drizzle" })

    local heavy = qweather.mapIcon(307, "大雨")
    t.eq(heavy.condition, "heavy_rain")
    t.truthy(vim.tbl_contains(heavy.conditions, "rain"))

    local storm = qweather.mapIcon("302", "雷阵雨")
    t.eq(storm.condition, "thunder")
    t.truthy(vim.tbl_contains(storm.conditions, "rain"))

    local hail = qweather.mapIcon(304, "雷阵雨伴有冰雹")
    t.eq(hail.condition, "hail")
    t.truthy(vim.tbl_contains(hail.conditions, "thunder"))

    local unknown = qweather.mapIcon("999", "未知")
    t.eq(unknown.condition, "unknown")
    t.eq(qweather.mapIcon(nil, "小雪").condition, "snow")
    t.eq(qweather.mapIcon(150, "晴").condition, "clear")
end)

t.test("qweather parses current conditions", function()
    local parsed = qweather.parse(NOW, { now = 1000, location_name = "Shanghai" })
    t.truthy(parsed.ok, parsed.err)

    local data = parsed.value
    t.eq(data.condition, "drizzle")
    t.eq(data.temperature_c, 19)
    t.eq(data.feels_like_c, 18)
    t.eq(data.humidity, 80)
    t.eq(data.precipitation_mm, 0.4)
    t.eq(data.wind_kph, 12)
    t.eq(data.cloud_cover, 90)
    t.eq(data.provider, "qweather")
    t.eq(data.location_name, "Shanghai")
    t.eq(data.observed_at, 1000)
end)

t.test("qweather parses the 5 minute precipitation series", function()
    local dry = qweather.parseMinutely(MINUTELY, 0)
    t.truthy(dry.ok, dry.err)
    t.eq(dry.value.next_60m_mm, 0.5)
    t.eq(dry.value.incoming_min, 10)

    local wet = qweather.parseMinutely(MINUTELY, 0.4)
    t.truthy(wet.ok)
    t.eq(wet.value.incoming_min, nil)

    local missing = qweather.parseMinutely('{"code":"200"}', 0)
    t.falsy(missing.ok)
end)

t.test("qweather keeps current conditions when minutely is unavailable", function()
    local fake = function(url, _, cb)
        if url:find("/v7/weather/now", 1, true) then
            cb({ ok = true, body = NOW })
            return
        end
        cb({ ok = false, err = "403 no permission" })
    end

    local captured
    qweather.fetch({
        api_host   = "https://abc.re.qweatherapi.com",
        key        = "secret",
        location   = { city_code = "101020100", latitude = 31.2304, longitude = 121.4737 },
        timeout_ms = 1000,
        http       = fake,
    }, function(res)
        captured = res
    end)

    t.truthy(vim.wait(1000, function()
        return captured ~= nil
    end, 10))
    t.truthy(captured.ok, captured.err)
    t.eq(captured.value.precipitation_mm, 0.4)
    t.eq(captured.value.precipitation_next_60m_mm, 0)
    t.eq(captured.value.rain_incoming_within_min, nil)
end)

t.test("qweather fetch requires an API host and key", function()
    local called = false
    qweather.fetch({ location = { city_code = "101020100" } }, function(res)
        called = true
        t.falsy(res.ok)
        t.truthy(res.err:find("api_host", 1, true) ~= nil)
    end)
    t.truthy(called)

    called = false
    qweather.fetch({
        api_host = "https://example.com",
        location = { city_code = "101020100" },
    }, function(res)
        called = true
        t.falsy(res.ok)
        t.truthy(res.err:find("key", 1, true) ~= nil)
    end)
    t.truthy(called)
end)

t.test("qweather reports API error codes", function()
    local parsed = qweather.parse('{"code":"401","error":{"detail":"bad key"}}', {})
    t.falsy(parsed.ok)
    t.truthy(parsed.err:find("401", 1, true) ~= nil)
    t.truthy(parsed.err:find("bad key", 1, true) ~= nil)
end)

t.test("qweather fetch loads now then minutely", function()
    local calls = {}
    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        if url:find("/v7/weather/now", 1, true) then
            cb({ ok = true, body = NOW })
            return
        end
        cb({ ok = true, body = MINUTELY })
    end

    local captured
    qweather.fetch({
        api_host   = "abc.re.qweatherapi.com",
        key        = "secret",
        location   = {
            city_code = "101020100",
            latitude  = 31.2304,
            longitude = 121.4737,
            name      = "Shanghai",
        },
        timeout_ms = 1000,
        http       = fake,
        now        = 2000,
    }, function(res)
        captured = res
    end)

    t.truthy(vim.wait(1000, function()
        return captured ~= nil
    end, 10), "qweather fetch callback did not run")
    t.truthy(captured.ok, captured.err)
    t.eq(captured.value.provider, "qweather")
    t.eq(captured.value.precipitation_next_60m_mm, 0.5)
    t.eq(captured.value.rain_incoming_within_min, nil) -- now is already wet
    t.eq(#calls, 2)
    t.truthy(calls[1].url:find("https://abc.re.qweatherapi.com/v7/weather/now", 1, true) ~= nil)
    t.truthy(calls[1].url:find("location=101020100", 1, true) ~= nil)
    t.falsy(calls[1].url:find("key=secret", 1, true))
    t.truthy(calls[1].opts.compressed)
    t.eq(calls[1].opts.headers, { "X-QW-Api-Key: secret" })
    t.truthy(calls[2].url:find("/v7/minutely/5m", 1, true) ~= nil)
end)
