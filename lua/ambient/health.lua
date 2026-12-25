local M = {}

local config = require("ambient.config")

local health = vim.health
local start  = health.start or health.report_start
local ok     = health.ok or health.report_ok
local warn   = health.warn or health.report_warn
local error  = health.error or health.report_error
local info   = health.info or health.report_info

local function checkExecutable(name, required)
    if vim.fn.executable(name) == 1 then
        ok(name .. " is installed")
        return
    end

    if required then
        error(name .. " is not installed")
    else
        warn(name .. " is not installed")
    end
end

function M.check()
    start("ambient.nvim")

    checkExecutable("mpv", true)
    checkExecutable("ffprobe", false)
    -- check 3rd/image.nvim's status
    local ok_img, err_img = pcall(require, "image")
    if ok_img then
        ok(
            "3rd/image.nvim is installed, providing cover display (if you have set image.nvim's config correctly and make sure your terminal simulator support image.nvim's protocol)")
    else
        warn("3rd/image.nvim is not installed, install it if you want better track-popup experience")
    end


    local cfg = config.get()
    if not cfg.ok then
        warn("ambient.nvim has not been configured yet")
        return
    end

    info("mode: " .. cfg.value.mode)
    info("volume: " .. tostring(cfg.value.volume or cfg.value.volumn_percentage))

    for _, item in ipairs(cfg.value.playlists or {}) do
        local stat = vim.uv.fs_stat(item.abs_path)
        if stat == nil then
            error("music directory does not exist: " .. item.abs_path)
        elseif stat.type ~= "directory" then
            error("music path is not a directory: " .. item.abs_path)
        else
            ok("music directory exists: " .. item.abs_path)
        end
    end

    local ctx = cfg.value.context
    if ctx == nil or not ctx.enable then
        info("context switching is disabled")
        return
    end

    start("ambient.nvim context")
    checkExecutable("curl", true)

    local location = (ctx.weather and ctx.weather.location) or {}
    local provider = (ctx.weather and ctx.weather.provider) or "open_meteo"

    info("weather provider: " .. provider)

    if provider == "qweather" then
        info("weather provider: qweather")
        if type(ctx.weather.api_host) == "string" and ctx.weather.api_host ~= "" then
            ok("QWeather API Host: " .. ctx.weather.api_host)
        else
            error("QWeather api_host is not configured")
        end
        if type(ctx.weather.key) == "string" and ctx.weather.key ~= "" then
            ok("QWeather key is configured")
        else
            error("QWeather key is not configured")
        end
        if location.city_code ~= nil then
            ok("QWeather location id: " .. tostring(location.city_code))
        elseif type(location.latitude) == "number" and type(location.longitude) == "number" then
            ok(string.format("QWeather coordinates: %.4f, %.4f", location.latitude, location.longitude))
        else
            warn("QWeather location is not configured (set city_code or latitude/longitude)")
        end
    elseif provider == "auto" then
        info("auto: Open-Meteo primary, weather_cn fallback")
        if type(location.latitude) == "number" and type(location.longitude) == "number" then
            ok(string.format("Open-Meteo location: %.4f, %.4f", location.latitude, location.longitude))
        elseif type(location.city) == "string" and location.city:match("%S") ~= nil then
            ok("Open-Meteo location city: " .. location.city)
        else
            warn("Open-Meteo needs latitude/longitude or city; only the weather_cn fallback can run")
        end

        if location.city_code ~= nil then
            ok("weather_cn fallback city code: " .. tostring(location.city_code))
        else
            info("weather_cn fallback disabled: no city_code")
        end
    elseif provider == "weather_cn" then
        if location.city_code ~= nil then
            ok("weather city code: " .. tostring(location.city_code))
        else
            warn("weather city_code is not configured for provider weather_cn")
        end
    elseif type(location.latitude) == "number" and type(location.longitude) == "number" then
        ok(string.format("weather location: %.4f, %.4f", location.latitude, location.longitude))
    elseif type(location.city) == "string" and location.city:match("%S") ~= nil then
        ok("weather location city: " .. location.city)
    else
        warn("weather location is not configured (set city or latitude/longitude)")
    end

    if provider == "open_meteo" and ctx.weather and ctx.weather.doh_url ~= nil then
        if type(ctx.weather.doh_url) == "table" then
            info("weather DoH endpoints: " .. table.concat(ctx.weather.doh_url, ", "))
        else
            info("weather DoH endpoint: " .. tostring(ctx.weather.doh_url))
        end
    end

    for _, rule in ipairs(ctx.rules or {}) do
        local path = rule.playlist_path
        if path ~= nil then
            local stat = vim.uv.fs_stat(path)
            if stat == nil then
                error(string.format("context rule %s playlist does not exist: %s", rule.name, path))
            elseif stat.type ~= "directory" then
                error(string.format("context rule %s playlist is not a directory: %s", rule.name, path))
            end
        end
    end

    local context_status = require("ambient.context").status()
    local weather        = context_status.weather
    if weather == nil or weather.condition == nil then
        warn("weather has not been fetched yet")
    elseif weather.stale then
        warn("weather snapshot is stale: " .. tostring(weather.error or "waiting for the next refresh"))
    else
        ok(string.format("weather: %s", tostring(weather.condition)))
        if weather.fetched_at ~= nil then
            info("weather updated at " .. os.date("%Y-%m-%d %H:%M", weather.fetched_at))
        end
        if weather.rain_incoming_within_min ~= nil then
            info(string.format("rain expected in %d minutes", weather.rain_incoming_within_min))
        end
    end

    info(string.format(
        "context: %d rule(s), switch=%s, autoplay=%s",
        context_status.rule_count,
        tostring(context_status.switch),
        tostring(context_status.autoplay)
    ))
    if context_status.active_rule ~= nil then
        info("active rule: " .. tostring(context_status.active_rule))
    end
end

return M
