--- Context engine: evaluates environment rules and switches playlists.
---
--- Sources: weather (Open-Meteo, optional weather_cn fallback), local time,
--- focus (tomato clock).
--- The engine never plays music on its own unless `autoplay` is enabled; it
--- asks `ambient.schedule` to switch, and schedule decides how to apply it.

local M = {}

local result        = require("ambient.common.result")
local rules         = require("ambient.context.rules")
local time_source   = require("ambient.context.sources.time")
local focus_source  = require("ambient.context.sources.focus")
local weather_source = require("ambient.context.sources.weather")

local State = {
    ready               = false,
    enabled             = false,
    running             = false,
    config              = nil,
    compiled            = {},
    overrides           = {},
    snapshot            = nil,
    active_rule         = nil,
    active_mode         = nil,
    previous_playlist   = nil,
    candidate_signature = nil,
    candidate_rule      = nil,
    candidate_count     = 0,
    manual_override     = false,
    manual_rule_name    = nil,
    last_switch_at      = nil,
    last_error          = nil,
    last_evaluation     = nil,
    tick_timer          = nil,
    weather_timer       = nil,
    retry_timer         = nil,
    retry_count         = 0,
}

local deps = {
    schedule  = nil,
    clock     = os.time,
    time      = time_source.snapshot,
    focus     = focus_source.snapshot,
    weather   = weather_source,
    timers    = true,
    autostart = true,
}

---@type table<string, table>
M.presets = {
    clear        = {
        condition = "clear", conditions = { "clear" }, is_day = true,
        temperature_c = 24, feels_like_c = 24, humidity = 45, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 8, cloud_cover = 5, weather_code = 0,
    },
    night        = {
        condition = "clear", conditions = { "clear" }, is_day = false,
        temperature_c = 19, feels_like_c = 19, humidity = 55, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 6, cloud_cover = 10, weather_code = 0,
    },
    cloudy       = {
        condition = "cloudy", conditions = { "cloudy" }, is_day = true,
        temperature_c = 20, feels_like_c = 20, humidity = 60, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 10, cloud_cover = 75, weather_code = 2,
    },
    overcast     = {
        condition = "overcast", conditions = { "overcast" }, is_day = true,
        temperature_c = 17, feels_like_c = 17, humidity = 72, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 11, cloud_cover = 100, weather_code = 3,
    },
    fog          = {
        condition = "fog", conditions = { "fog" }, is_day = true,
        temperature_c = 14, feels_like_c = 14, humidity = 95, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 3, cloud_cover = 90, weather_code = 45,
    },
    drizzle      = {
        condition = "drizzle", conditions = { "drizzle" }, is_day = true,
        temperature_c = 16, feels_like_c = 16, humidity = 88, precipitation_mm = 0.3,
        precipitation_next_60m_mm = 0.6, wind_kph = 7, cloud_cover = 95, weather_code = 51,
    },
    rain         = {
        condition = "rain", conditions = { "rain" }, is_day = true,
        temperature_c = 18.4, feels_like_c = 17.9, humidity = 86, precipitation_mm = 1.2,
        precipitation_next_60m_mm = 2.4, wind_kph = 12.3, cloud_cover = 100, weather_code = 61,
    },
    rain_incoming = {
        condition = "cloudy", conditions = { "cloudy" }, is_day = true,
        temperature_c = 19, feels_like_c = 19, humidity = 80, precipitation_mm = 0,
        precipitation_next_60m_mm = 0.8, rain_incoming_within_min = 15,
        wind_kph = 14, cloud_cover = 90, weather_code = 2,
    },
    heavy_rain   = {
        condition = "heavy_rain", conditions = { "heavy_rain", "rain" }, is_day = true,
        temperature_c = 17, feels_like_c = 16, humidity = 94, precipitation_mm = 6.5,
        precipitation_next_60m_mm = 9.0, wind_kph = 28, cloud_cover = 100, weather_code = 65,
    },
    snow         = {
        condition = "snow", conditions = { "snow" }, is_day = true,
        temperature_c = -2, feels_like_c = -5, humidity = 90, precipitation_mm = 0.8,
        precipitation_next_60m_mm = 1.6, wind_kph = 9, cloud_cover = 100, weather_code = 71,
    },
    thunder      = {
        condition = "thunder", conditions = { "thunder", "hail" }, is_day = true,
        temperature_c = 22.1, feels_like_c = 23, humidity = 88, precipitation_mm = 2.0,
        precipitation_next_60m_mm = 4.5, wind_kph = 35, cloud_cover = 100, weather_code = 95,
    },
    hot          = {
        condition = "clear", conditions = { "clear" }, is_day = true,
        temperature_c = 35, feels_like_c = 38, humidity = 40, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 5, cloud_cover = 0, weather_code = 0,
    },
    cold         = {
        condition = "clear", conditions = { "clear" }, is_day = true,
        temperature_c = -5, feels_like_c = -9, humidity = 55, precipitation_mm = 0,
        precipitation_next_60m_mm = 0, wind_kph = 12, cloud_cover = 10, weather_code = 0,
    },
}

---@return AmbientContextConfig?
local function config()
    return State.config
end

---@param level? integer
---@param message string
local function notify(message, level)
    if type(vim.notify) ~= "function" then
        return
    end

    pcall(vim.notify, message, level or vim.log.levels.INFO, { title = "ambient.nvim" })
end

---@param pattern string
local function emit(pattern)
    if vim.api == nil or type(vim.api.nvim_exec_autocmds) ~= "function" then
        return
    end

    vim.schedule(function()
        pcall(vim.api.nvim_exec_autocmds, "User", {
            pattern  = pattern,
            modeline = false,
        })
    end)
end

---@return AmbientSchedule?
local function scheduler()
    if deps.schedule ~= nil then
        return deps.schedule
    end

    local loaded, schedule = pcall(require, "ambient.schedule")
    if loaded and type(schedule) == "table" then
        deps.schedule = schedule
    end

    return deps.schedule
end

---@param field string
local function closeTimer(field)
    local timer = State[field]
    if timer == nil then
        return
    end

    pcall(function()
        timer:stop()
        if not timer:is_closing() then
            timer:close()
        end
    end)
    State[field] = nil
end

---@param field string
---@param delay_ms integer
---@param repeat_ms integer
---@param callback fun()
local function startTimer(field, delay_ms, repeat_ms, callback)
    if not deps.timers then
        return
    end

    closeTimer(field)

    local uv_ok, uv = pcall(function()
        return vim.uv
    end)
    if not uv_ok or uv == nil then
        return
    end

    local timer = uv.new_timer()
    if timer == nil then
        return
    end

    State[field] = timer
    timer:start(math.max(0, math.floor(delay_ms)), repeat_ms, vim.schedule_wrap(callback))
end

---@return integer
local function now()
    return deps.clock()
end

---@return table
local function settleConfig()
    local cfg = config() or {}
    return cfg.settle or {}
end

---@return integer
local function settlePolls()
    local polls = settleConfig().polls
    if type(polls) ~= "number" or polls < 1 then
        return 1
    end

    return math.floor(polls)
end

---@return integer
local function minDwellMs()
    local dwell = settleConfig().min_dwell_ms
    if type(dwell) ~= "number" or dwell < 0 then
        return 0
    end

    return dwell
end

---@param rule AmbientContextCompiledRule?
---@return "immediate" | "next_track" | "never"
local function effectiveSwitch(rule)
    local cfg = config() or {}

    if rule ~= nil and rule.switch ~= nil then
        return rule.switch
    end
    if State.overrides.switch ~= nil then
        return State.overrides.switch
    end

    return cfg.switch or rules.Switch.next_track
end

---@param rule AmbientContextCompiledRule?
---@return boolean
local function effectiveAutoplay(rule)
    local cfg = config() or {}

    if rule ~= nil and rule.autoplay ~= nil then
        return rule.autoplay == true
    end
    if State.overrides.autoplay ~= nil then
        return State.overrides.autoplay == true
    end

    return cfg.autoplay == true
end

---@param ref string
---@return boolean
local function isPathLike(ref)
    return ref:match("[/\\]") ~= nil
        or ref:sub(1, 1) == "~"
        or ref:sub(1, 1) == "."
        or ref:match("^%a:[/\\]") ~= nil
end

---@param cfg AmbientContextConfig
---@param ref string
---@return string?
local function resolvePlaylist(cfg, ref)
    if ref == nil then
        return nil
    end

    if isPathLike(ref) then
        local expanded = vim.fn.fnamemodify(vim.fn.expand(ref), ":p")
        return (expanded:gsub("[/\\]$", ""))
    end

    for _, item in ipairs(cfg.playlists or {}) do
        local name = item.name
        if name == nil and type(item.abs_path) == "string" then
            name = item.abs_path:match("([^/\\]+)$")
        end

        if name == ref and type(item.abs_path) == "string" then
            return item.abs_path
        end
    end

    return nil
end

---@param rule AmbientContextCompiledRule?
---@param snapshot AmbientContextSnapshot
---@return boolean
local function focusSuspended(rule, snapshot)
    local cfg = config() or {}
    if cfg.suspend_during_focus == false then
        return false
    end

    local phase = snapshot.focus and snapshot.focus.phase
    if phase == nil or phase == "IDLE" then
        return false
    end

    -- Rules that explicitly target the focus phase are allowed to run.
    if rule ~= nil and rule.when ~= nil and rule.when.focus ~= nil then
        return false
    end

    return true
end

---@param rule AmbientContextCompiledRule?
---@return boolean
local function manualBlocks(rule)
    local cfg = config() or {}
    if cfg.respect_manual == false or not State.manual_override then
        return false
    end

    -- Manual selection made while a rule was active: only a different rule
    -- (a genuinely new condition) may take over.
    if State.manual_rule_name == nil then
        return false
    end

    return rule == nil or rule.name == State.manual_rule_name
end

---@param at integer
---@return boolean
local function withinDwell(at)
    local dwell = minDwellMs()
    if dwell <= 0 or State.last_switch_at == nil then
        return false
    end

    return (at - State.last_switch_at) * 1000 < dwell
end

---@param a AmbientContextCompiledRule?
---@param b AmbientContextCompiledRule?
---@return boolean
local function sameRule(a, b)
    if a == nil or b == nil then
        return a == b
    end

    return a.name == b.name
end

---@return AmbientContextSnapshot
local function buildSnapshot()
    local at = now()
    return {
        at      = at,
        time    = deps.time(at),
        focus   = deps.focus(),
        weather = deps.weather:snapshot(),
    }
end

---@param rule AmbientContextCompiledRule
---@return string
local function playlistName(rule)
    local base = rule.playlist_path and rule.playlist_path:match("([^/\\]+)$")
    return base or rule.playlist
end

---@param rule AmbientContextCompiledRule
---@param mode string
local function notifyApplied(rule, mode)
    local cfg = config() or {}
    if cfg.notify_on_switch ~= true then
        return
    end

    notify(string.format("Ambient context: %s -> %s (%s)", rule.name, playlistName(rule), mode))
end

---@param rule AmbientContextCompiledRule
---@param snapshot AmbientContextSnapshot
---@param force? boolean
---@return AmbientResult<nil, string>
local function applyRule(rule, snapshot, force)
    if sameRule(rule, State.active_rule) then
        return result.ok(nil)
    end

    if not force then
        if manualBlocks(rule) then
            return result.err("manual override is active")
        end
        if focusSuspended(rule, snapshot) then
            return result.err("suspended during focus")
        end
        if withinDwell(snapshot.at) then
            return result.err("minimum dwell time has not elapsed")
        end
    end

    local sched = scheduler()
    if sched == nil then
        State.last_error = "schedule is not available"
        return result.err(State.last_error)
    end

    if rule.playlist_path == nil then
        State.last_error = string.format("rule %s has no resolved playlist", rule.name)
        return result.err(State.last_error)
    end

    local previous = State.previous_playlist
    if State.active_rule == nil and type(sched.currentPlaylistPath) == "function" then
        previous = sched:currentPlaylistPath()
    end

    local mode = effectiveSwitch(rule)
    local requested = sched:requestPlaylist(rule.playlist_path, {
        switch   = mode,
        autoplay = force and true or effectiveAutoplay(rule),
        rule     = rule.name,
    })

    if requested == nil or not requested.ok then
        State.last_error = requested ~= nil and tostring(requested.err) or "requestPlaylist failed"
        return result.err(State.last_error)
    end

    State.active_rule       = rule
    State.active_mode       = mode
    State.previous_playlist = previous
    State.last_error        = nil

    if force or mode ~= rules.Switch.never then
        State.last_switch_at = snapshot.at
    end

    notifyApplied(rule, mode)
    emit("AmbientContextChanged")

    return result.ok(nil)
end

---@param snapshot AmbientContextSnapshot
---@return AmbientResult<nil, string>
local function applyNoMatch(snapshot)
    if State.active_rule == nil then
        return result.ok(nil)
    end

    local cfg = config() or {}
    if manualBlocks(nil) then
        return result.err("manual override is active")
    end
    if focusSuspended(nil, snapshot) then
        return result.err("suspended during focus")
    end
    if withinDwell(snapshot.at) then
        return result.err("minimum dwell time has not elapsed")
    end

    local previous = State.previous_playlist
    local restore  = cfg.restore_previous ~= false
        and previous ~= nil
        and State.active_mode ~= rules.Switch.never

    if not restore then
        State.active_rule       = nil
        State.active_mode       = nil
        State.previous_playlist = nil
        emit("AmbientContextChanged")
        return result.ok(nil)
    end

    local sched = scheduler()
    if sched == nil then
        State.last_error = "schedule is not available"
        return result.err(State.last_error)
    end

    local requested = sched:requestPlaylist(previous, {
        switch   = effectiveSwitch(nil),
        autoplay = false,
        rule     = "<restore>",
    })

    if requested == nil or not requested.ok then
        State.last_error = requested ~= nil and tostring(requested.err) or "requestPlaylist failed"
        return result.err(State.last_error)
    end

    State.active_rule       = nil
    State.active_mode       = nil
    State.previous_playlist = nil
    State.last_switch_at    = snapshot.at
    State.last_error        = nil

    if cfg.notify_on_switch == true then
        notify("Ambient context: restored previous playlist")
    end
    emit("AmbientContextChanged")

    return result.ok(nil)
end

---@param reason string
---@return AmbientResult<AmbientContextSnapshot, string>
function M.evaluate(reason)
    if not State.ready then
        return result.err("context_not_ready")
    end
    if not State.enabled then
        return result.err("context_disabled")
    end

    local snapshot = buildSnapshot()
    State.snapshot = snapshot
    State.last_evaluation = {
        at     = snapshot.at,
        reason = reason or "manual",
    }

    local weather_stale = snapshot.weather == nil or snapshot.weather.stale == true
    if weather_stale and rules.hasWeatherDependency(State.active_rule) then
        -- Do not invent a decision from missing data; keep the current state.
        State.candidate_signature = nil
        State.candidate_rule      = nil
        State.candidate_count     = 0
        return result.ok(snapshot)
    end

    local matched = rules.match(State.compiled, snapshot)
    local signature = matched ~= nil and matched.name or "<none>"

    local involve_weather = rules.hasWeatherDependency(matched)
        or rules.hasWeatherDependency(State.active_rule)
    local required = involve_weather and settlePolls() or 1

    if signature == State.candidate_signature then
        State.candidate_count = State.candidate_count + 1
    else
        State.candidate_signature = signature
        State.candidate_count     = 1
    end
    State.candidate_rule = matched

    if State.candidate_count < required then
        return result.ok(snapshot)
    end

    if matched == nil then
        applyNoMatch(snapshot)
    else
        applyRule(matched, snapshot, false)
    end

    return result.ok(snapshot)
end

---@return integer
local function weatherRefreshDelay()
    local cfg = config() or {}
    local weather_cfg = cfg.weather or {}
    return weather_cfg.refresh_ms or (15 * 60 * 1000)
end

---@param delay_ms integer
local function scheduleWeatherRefresh(delay_ms)
    local cfg = config() or {}
    local weather_cfg = cfg.weather or {}
    if weather_cfg.enable == false then
        return
    end

    local jitter = 0
    if deps.timers then
        jitter = math.random(0, 120000)
    end

    startTimer("weather_timer", delay_ms + jitter, 0, function()
        M.refresh()
    end)
end

---@return boolean
local function weatherNeedsRefresh()
    if type(deps.weather.needsRefresh) ~= "function" then
        return false
    end

    local ok, needed = pcall(deps.weather.needsRefresh, deps.weather)
    return ok and needed == true
end

---@return integer?
local function weatherFetchedAt()
    if type(deps.weather.fetchedAt) ~= "function" then
        return nil
    end

    local ok, fetched = pcall(deps.weather.fetchedAt, deps.weather)
    if ok then
        return fetched
    end

    return nil
end

local function scheduleTick()
    local cfg = config() or {}
    local tick = cfg.tick or {}
    local interval = tick.interval_ms or 60000

    startTimer("tick_timer", interval, interval, function()
        M.evaluate("tick")
    end)
end

---@param cb? fun(res: AmbientResult<any, string>)
---@return AmbientResult<nil, string>
function M.refresh(cb)
    if not State.ready then
        local failed = result.err("context_not_ready")
        if cb ~= nil then
            cb(failed)
        end
        return failed
    end

    local cfg = config() or {}
    local weather_cfg = cfg.weather or {}
    if weather_cfg.enable == false then
        local failed = result.err("weather is disabled")
        if cb ~= nil then
            cb(failed)
        end
        return failed
    end

    if type(deps.weather.refresh) ~= "function" then
        local failed = result.err("weather source is not available")
        if cb ~= nil then
            cb(failed)
        end
        return failed
    end

    local requested = deps.weather:refresh(function(res)
        if res.ok then
            State.retry_count = 0
        elseif State.retry_count < 1 then
            -- Transient failures right after startup are common; retry once
            -- before entering the long backoff schedule.
            State.retry_count = State.retry_count + 1
            startTimer("retry_timer", 4000, 0, function()
                M.refresh()
            end)
        end

        if State.running then
            local delay = weatherRefreshDelay()
            if type(deps.weather.nextDelayMs) == "function" then
                local ok, next_delay = pcall(deps.weather.nextDelayMs, deps.weather)
                if ok and type(next_delay) == "number" then
                    delay = next_delay
                end
            end
            scheduleWeatherRefresh(delay)
        end

        M.evaluate("weather")

        if cb ~= nil then
            cb(res)
        end
    end)

    if requested == nil then
        return result.ok(nil)
    end

    return requested
end

---@return AmbientResult<nil, string>
function M.start()
    if not State.ready then
        return result.err("context_not_ready")
    end
    if not State.enabled then
        return result.err("context_disabled")
    end
    if State.running then
        return result.ok(nil)
    end

    State.running = true
    scheduleTick()

    local cfg = config() or {}
    local weather_cfg = cfg.weather or {}
    if weather_cfg.enable ~= false then
        if weatherNeedsRefresh() then
            M.refresh()
        else
            local refresh_ms = weatherRefreshDelay()
            local fetched_at = weatherFetchedAt()
            local elapsed    = fetched_at ~= nil and (now() - fetched_at) * 1000 or refresh_ms
            scheduleWeatherRefresh(math.max(0, refresh_ms - elapsed))
        end
    end

    M.evaluate("start")
    return result.ok(nil)
end

function M.stop()
    State.running = false
    closeTimer("tick_timer")
    closeTimer("weather_timer")
    closeTimer("retry_timer")
    State.retry_count         = 0
    State.candidate_signature = nil
    State.candidate_rule      = nil
    State.candidate_count     = 0
end

---@return boolean
function M.isReady()
    return State.ready
end

---@return boolean
function M.isRunning()
    return State.running
end

---@return boolean
function M.isEnabled()
    return State.enabled
end

---@param ctx_config AmbientContextConfig
---@param overrides? table
---@return AmbientResult<nil, string>
function M.setup(ctx_config, overrides)
    M.stop()

    if type(ctx_config) ~= "table" then
        State.ready = false
        return result.err("context config is missing")
    end

    overrides = overrides or {}

    State.config = ctx_config
    State.enabled = ctx_config.enable ~= false
    State.ready = false
    State.overrides = {}
    State.snapshot = nil
    State.active_rule = nil
    State.active_mode = nil
    State.previous_playlist = nil
    State.candidate_signature = nil
    State.candidate_rule = nil
    State.candidate_count = 0
    State.manual_override = false
    State.manual_rule_name = nil
    State.last_switch_at = nil
    State.last_error = nil
    State.retry_count = 0

    deps.schedule  = overrides.schedule
    deps.clock     = overrides.clock or os.time
    deps.time      = overrides.time or time_source.snapshot
    deps.focus     = overrides.focus or focus_source.snapshot
    deps.weather   = overrides.weather or weather_source
    deps.timers    = overrides.timers ~= false
    deps.autostart = overrides.autostart ~= false

    local compiled = rules.compile(ctx_config.rules)
    if not compiled.ok then
        State.ready = false
        return compiled
    end

    for _, rule in ipairs(compiled.value) do
        rule.playlist_path = resolvePlaylist(ctx_config, rule.playlist)
        if rule.playlist_path == nil then
            State.ready = false
            return result.err(string.format(
                "context rule %s references unknown playlist: %s",
                rule.name,
                rule.playlist
            ))
        end
    end
    State.compiled = compiled.value

    local weather_cfg = ctx_config.weather or {}
    if type(deps.weather.setup) == "function" then
        local weather_setup = deps.weather:setup(weather_cfg)
        if weather_setup ~= nil and weather_setup.ok == false then
            State.ready = false
            return weather_setup
        end
    end

    State.ready = true
    if State.enabled and deps.autostart then
        M.start()
    end

    return result.ok(nil)
end

---@param enabled boolean
---@return AmbientResult<nil, string>
function M.setEnabled(enabled)
    if not State.ready then
        return result.err("context_not_ready")
    end

    State.enabled = enabled == true
    if State.enabled then
        return M.start()
    end

    M.stop()
    return result.ok(nil)
end

---@param mode "immediate" | "next_track" | "never"
---@return AmbientResult<nil, string>
function M.setSwitch(mode)
    if not rules.Switch[mode] then
        return result.err("switch must be immediate, next_track, or never")
    end

    State.overrides.switch = mode
    return result.ok(nil)
end

---@param enabled boolean
---@return AmbientResult<nil, string>
function M.setAutoplay(enabled)
    State.overrides.autoplay = enabled == true
    return result.ok(nil)
end

---@param city string
---@return AmbientResult<nil, string>
function M.setCity(city)
    if type(city) ~= "string" or city:match("^%s*$") ~= nil then
        return result.err("city must be a non-empty string")
    end
    if type(deps.weather.setCity) ~= "function" then
        return result.err("weather source is not available")
    end

    deps.weather:setCity(city)
    State.last_error = nil
    M.refresh()
    return result.ok(nil)
end

---@param latitude number
---@param longitude number
---@return AmbientResult<nil, string>
function M.setCoordinates(latitude, longitude)
    if type(latitude) ~= "number" or type(longitude) ~= "number" then
        return result.err("latitude and longitude must be numbers")
    end
    if latitude < -90 or latitude > 90 or longitude < -180 or longitude > 180 then
        return result.err("latitude must be in [-90, 90] and longitude in [-180, 180]")
    end
    if type(deps.weather.setCoordinates) ~= "function" then
        return result.err("weather source is not available")
    end

    deps.weather:setCoordinates(latitude, longitude)
    State.last_error = nil
    M.refresh()
    return result.ok(nil)
end

---Remember that the user picked a playlist on purpose.
function M.note_manual_action()
    if not State.enabled then
        return
    end

    State.manual_override  = true
    State.manual_rule_name = State.active_rule and State.active_rule.name or nil
    State.candidate_signature = nil
    State.candidate_rule      = nil
    State.candidate_count     = 0
    State.last_switch_at      = nil
end

---@param name string
---@return AmbientContextCompiledRule?
function M.findRule(name)
    for _, rule in ipairs(State.compiled) do
        if rule.name == name then
            return rule
        end
    end

    return nil
end

---@param name string
---@return AmbientResult<AmbientContextCompiledRule, string>
function M.applyRule(name)
    if not State.ready then
        return result.err("context_not_ready")
    end

    local rule = M.findRule(name)
    if rule == nil then
        return result.err("unknown rule: " .. tostring(name))
    end

    local snapshot = buildSnapshot()
    State.snapshot = snapshot

    local applied = applyRule(rule, snapshot, true)
    if not applied.ok then
        return result.err(applied.err)
    end

    return result.ok(rule)
end

---@return AmbientResult<nil, string>
function M.clearOverride()
    if not State.ready then
        return result.err("context_not_ready")
    end

    local sched    = scheduler()
    local previous = State.previous_playlist
    if previous ~= nil and sched ~= nil and type(sched.requestPlaylist) == "function" then
        sched:requestPlaylist(previous, {
            switch   = effectiveSwitch(nil),
            autoplay = false,
            rule     = "<clear>",
        })
    end

    State.manual_override     = false
    State.manual_rule_name    = nil
    State.active_rule         = nil
    State.active_mode         = nil
    State.previous_playlist   = nil
    State.candidate_signature = nil
    State.candidate_rule      = nil
    State.candidate_count     = 0
    State.last_switch_at      = now()
    State.last_error          = nil

    emit("AmbientContextChanged")
    return result.ok(nil)
end

---@param preset_name string
---@return AmbientResult<{ preset: string, rule: string? }, string>
function M.testWeather(preset_name)
    if not State.ready then
        return result.err("context_not_ready")
    end

    local preset = M.presets[preset_name]
    if preset == nil then
        local names = {}
        for name in pairs(M.presets) do
            table.insert(names, name)
        end
        table.sort(names)
        return result.err("unknown weather preset, try: " .. table.concat(names, ", "))
    end

    local data = vim.deepcopy(preset)
    data.provider    = "test"
    data.observed_at = now()

    if type(deps.weather.inject) ~= "function" then
        return result.err("weather source does not support injection")
    end
    deps.weather:inject(data)

    State.candidate_signature = nil
    State.candidate_count     = 0

    local snapshot = buildSnapshot()
    State.snapshot = snapshot

    local matched = rules.match(State.compiled, snapshot)
    State.candidate_signature = matched ~= nil and matched.name or "<none>"
    State.candidate_count     = settlePolls()
    State.candidate_rule      = matched

    if matched == nil then
        applyNoMatch(snapshot)
    else
        applyRule(matched, snapshot, false)
    end

    return result.ok({
        preset = preset_name,
        rule   = matched and matched.name or nil,
    })
end

---@return AmbientContextCompiledRule[]
function M.rules()
    return State.compiled
end

function M.onFocusStateChanged()
    if State.running then
        M.evaluate("focus")
    end
end

---@return table
function M.status()
    local cfg = config() or {}
    local weather_snapshot = nil
    if type(deps.weather.snapshot) == "function" then
        local ok, snapshot = pcall(deps.weather.snapshot, deps.weather)
        if ok then
            weather_snapshot = snapshot
        end
    end

    local pending = nil
    local sched = scheduler()
    if sched ~= nil and type(sched.getPendingSwitch) == "function" then
        local ok, value = pcall(sched.getPendingSwitch, sched)
        if ok then
            pending = value
        end
    end

    local autoplay = cfg.autoplay == true
    if State.overrides.autoplay ~= nil then
        autoplay = State.overrides.autoplay
    end

    return {
        ready             = State.ready,
        enabled           = State.enabled,
        running           = State.running,
        switch            = State.overrides.switch or cfg.switch or rules.Switch.next_track,
        autoplay          = autoplay,
        settle            = {
            polls        = settlePolls(),
            min_dwell_ms = minDwellMs(),
        },
        weather           = weather_snapshot,
        active_rule       = State.active_rule and State.active_rule.name or nil,
        active_mode       = State.active_mode,
        active_playlist   = State.active_rule and State.active_rule.playlist_path or nil,
        previous_playlist = State.previous_playlist,
        pending           = pending,
        manual_override   = State.manual_override,
        candidate         = State.candidate_signature,
        candidate_count   = State.candidate_count,
        last_switch_at    = State.last_switch_at,
        last_error        = State.last_error,
        last_evaluation   = State.last_evaluation,
        rule_count        = #State.compiled,
    }
end

return M
