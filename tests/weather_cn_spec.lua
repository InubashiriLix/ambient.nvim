local t          = require("tests.testlib")
local result     = require("ambient.common.result")
local weather_cn = require("ambient.context.providers.weather_cn")

local SAMPLE = 'var dataSK={"nameen":"shanghai","cityname":"上海","city":"101020100","temp":"19.3",'
    .. '"tempf":"66.7","WD":"东风","wde":"E","WS":"1级","wse":"3km/h","SD":"74%","qy":"1018",'
    .. '"njd":"19km","time":"20:10","rain":"0","rain24h":"0","aqi":"30","aqi_pm25":"30",'
    .. '"weather":"多云","weathere":"Cloudy","weathercode":"d01","date":"10月25日"}'

t.test("weather_cn maps Chinese descriptions to conditions", function()
    t.eq(weather_cn.mapText("晴").condition, "clear")
    t.eq(weather_cn.mapText("多云").condition, "cloudy")
    t.eq(weather_cn.mapText("阴").condition, "overcast")
    t.eq(weather_cn.mapText("雾").condition, "fog")
    t.eq(weather_cn.mapText("小雨").condition, "drizzle")
    t.eq(weather_cn.mapText("中雨").condition, "rain")
    t.eq(weather_cn.mapText("阵雨").condition, "rain")
    t.eq(weather_cn.mapText("大雨").condition, "heavy_rain")
    t.eq(weather_cn.mapText("暴雨").condition, "heavy_rain")
    t.eq(weather_cn.mapText("小雪").condition, "snow")
    t.eq(weather_cn.mapText("冰雹").condition, "hail")

    local thunder = weather_cn.mapText("雷阵雨")
    t.eq(thunder.condition, "thunder")
    t.truthy(vim.tbl_contains(thunder.conditions, "rain"))

    t.eq(weather_cn.mapText("未知现象").condition, "unknown")
end)

t.test("weather_cn parses the current conditions payload", function()
    local parsed = weather_cn.parse(SAMPLE, {
        now = os.time({ year = 2026, month = 10, day = 25, hour = 12, min = 0, sec = 0 }),
    })

    t.truthy(parsed.ok, tostring(parsed.err))

    local data = parsed.value
    t.eq(data.condition, "cloudy")
    t.eq(data.temperature_c, 19.3)
    t.eq(data.humidity, 74)
    t.eq(data.wind_kph, 3)
    t.eq(data.precipitation_mm, 0)
    t.eq(data.provider, "weather_cn")
    t.eq(data.location_name, "上海")
    t.eq(data.is_day, true)
    t.eq(data.rain_incoming_within_min, nil)
end)

t.test("weather_cn marks night from the local clock", function()
    local parsed = weather_cn.parse(SAMPLE, {
        now = os.time({ year = 2026, month = 10, day = 25, hour = 23, min = 0, sec = 0 }),
    })
    t.truthy(parsed.ok, tostring(parsed.err))
    t.eq(parsed.value.is_day, false)
end)

t.test("weather_cn rejects payloads without dataSK", function()
    local parsed = weather_cn.parse("var nothing = {};")
    t.falsy(parsed.ok)
    t.truthy(tostring(parsed.err):find("dataSK", 1, true) ~= nil)
end)

t.test("weather_cn fetch sends the referer and parses the body", function()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        cb({ ok = true, body = SAMPLE })
    end

    local done   = false
    local parsed = nil

    weather_cn.fetch({
        location   = { city_code = "101020100", name = "Shanghai" },
        timeout_ms = 1000,
        http       = fake,
        now        = os.time({ year = 2026, month = 10, day = 25, hour = 12, min = 0, sec = 0 }),
    }, function(res)
        done   = true
        parsed = res
    end)

    t.truthy(vim.wait(1000, function()
        return done
    end, 10))
    t.truthy(parsed.ok, tostring(parsed.err))
    t.eq(calls[1].url, "https://d1.weather.com.cn/sk_2d/101020100.html")
    t.truthy(calls[1].opts.headers ~= nil)

    local referer = false
    for _, header in ipairs(calls[1].opts.headers) do
        if header:find("Referer:", 1, true) then
            referer = true
        end
    end
    t.truthy(referer, "expected a Referer header")
end)

t.test("weather_cn fetch requires a city code", function()
    local called = false

    local done = false
    weather_cn.fetch({
        location = {},
        http     = function()
            called = true
        end,
    }, function(res)
        done = true
        t.falsy(res.ok)
        t.truthy(tostring(res.err):find("city_code", 1, true) ~= nil)
    end)

    t.truthy(done)
    t.falsy(called)
end)

t.test("config validates weather_cn city codes", function()
    local config = require("ambient.config")

    local missing = config.setup({
        music_dir = "/tmp/opencode/ambient-music",
        context   = {
            enable  = true,
            weather = { provider = "weather_cn" },
            rules   = {
                {
                    name     = "rain",
                    playlist = "/tmp/opencode/ambient-rain",
                    when     = { weather = { conditions = { "rain" } } },
                },
            },
        },
    })
    t.falsy(missing.ok)

    local valid = config.setup({
        music_dir = "/tmp/opencode/ambient-music",
        context   = {
            enable  = true,
            weather = {
                provider = "weather_cn",
                location = { city_code = "101020100" },
            },
            rules   = {
                {
                    name     = "rain",
                    playlist = "/tmp/opencode/ambient-rain",
                    when     = { weather = { conditions = { "rain" } } },
                },
            },
        },
    })
    t.truthy(valid.ok, tostring(valid.err))
end)
