--- Declarative environment rules for ambient.nvim.
---
--- A rule matches when every namespace present in `when` matches:
---     weather AND time AND focus
--- Inside a namespace every field must match (AND), except `conditions`
--- where any listed condition may match (OR).
---
--- Rules are evaluated in descending priority order; the first match wins.

local M = {}

local result = require("ambient.common.result")

---@enum AmbientContextSwitch
M.Switch = {
    immediate  = "immediate",
    next_track = "next_track",
    never      = "never",
}

local valid_switch = {
    immediate  = true,
    next_track = true,
    never      = true,
}

local valid_namespaces = {
    weather = true,
    time    = true,
    focus   = true,
}

--- Fields compared numerically against a field of the weather snapshot.
--- `min` means snapshot value must be >= configured value.
local weather_bounds = {
    temperature_min_c        = { field = "temperature_c", mode = "min" },
    temperature_max_c        = { field = "temperature_c", mode = "max" },
    feels_like_min_c         = { field = "feels_like_c", mode = "min" },
    feels_like_max_c         = { field = "feels_like_c", mode = "max" },
    precipitation_min_mm     = { field = "precipitation_mm", mode = "min" },
    precipitation_max_mm     = { field = "precipitation_mm", mode = "max" },
    wind_min_kph             = { field = "wind_kph", mode = "min" },
    wind_max_kph             = { field = "wind_kph", mode = "max" },
    humidity_min             = { field = "humidity", mode = "min" },
    humidity_max             = { field = "humidity", mode = "max" },
    cloud_min                = { field = "cloud_cover", mode = "min" },
    cloud_max                = { field = "cloud_cover", mode = "max" },
    rain_incoming_within_min = { field = "rain_incoming_within_min", mode = "max" },
}

local weather_flags = {
    is_day = true,
}

local valid_time_keys = {
    after    = true,
    before   = true,
    weekdays = true,
    night    = true,
}

local valid_focus_keys = {
    active = true,
    phase  = true,
}

---@param value any
---@return integer?
local function parseClock(value)
    if type(value) ~= "string" then
        return nil
    end

    local hour, minute = value:match("^(%d%d?):(%d%d)$")
    if hour == nil then
        return nil
    end

    hour   = tonumber(hour)
    minute = tonumber(minute)
    if hour == nil or minute == nil or hour > 23 or minute > 59 then
        return nil
    end

    return hour * 60 + minute
end

M.parseClock = parseClock

---@param value any
---@return boolean
local function isNumberList(value)
    if type(value) ~= "table" then
        return false
    end

    for _, item in ipairs(value) do
        if type(item) ~= "number" or item % 1 ~= 0 then
            return false
        end
    end

    return true
end

---@param value any
---@return boolean
local function isNonEmptyString(value)
    return type(value) == "string" and value:match("%S") ~= nil
end

---@param value any
---@return string[]
local function toStringList(value)
    if type(value) == "string" then
        return { value }
    end

    return value
end

---@param when table
---@param path string
---@return string?
local function validateWeather(when, path)
    if type(when) ~= "table" then
        return path .. " must be a table"
    end

    for key, value in pairs(when) do
        if key == "conditions" then
            if type(value) ~= "table" or #value == 0 then
                return path .. ".conditions must be a non-empty list of strings"
            end
            for _, item in ipairs(value) do
                if not isNonEmptyString(item) then
                    return path .. ".conditions must be a non-empty list of strings"
                end
            end
        elseif weather_bounds[key] ~= nil then
            if type(value) ~= "number" then
                return string.format("%s.%s must be a number", path, key)
            end
        elseif weather_flags[key] ~= nil then
            if type(value) ~= "boolean" then
                return string.format("%s.%s must be a boolean", path, key)
            end
        else
            return string.format("%s.%s is not a supported weather condition", path, tostring(key))
        end
    end

    return nil
end

---@param when table
---@param path string
---@return string?
local function validateTime(when, path)
    if type(when) ~= "table" then
        return path .. " must be a table"
    end

    for key, value in pairs(when) do
        if not valid_time_keys[key] then
            return string.format("%s.%s is not a supported time condition", path, tostring(key))
        elseif key == "after" or key == "before" then
            if parseClock(value) == nil then
                return string.format("%s.%s must look like HH:MM", path, key)
            end
        elseif key == "weekdays" then
            if not isNumberList(value) then
                return path .. ".weekdays must be a list of integers"
            end
            for _, day in ipairs(value) do
                if day < 1 or day > 7 then
                    return path .. ".weekdays values must be between 1 (Monday) and 7 (Sunday)"
                end
            end
        elseif key == "night" then
            if type(value) ~= "boolean" then
                return path .. ".night must be a boolean"
            end
        end
    end

    return nil
end

---@param when table
---@param path string
---@return string?
local function validateFocus(when, path)
    if type(when) ~= "table" then
        return path .. " must be a table"
    end

    for key, value in pairs(when) do
        if not valid_focus_keys[key] then
            return string.format("%s.%s is not a supported focus condition", path, tostring(key))
        elseif key == "active" then
            if type(value) ~= "boolean" then
                return path .. ".active must be a boolean"
            end
        elseif key == "phase" then
            local phases = toStringList(value)
            if type(phases) ~= "table" or #phases == 0 then
                return path .. ".phase must be a string or a non-empty list of strings"
            end
            for _, phase in ipairs(phases) do
                if not isNonEmptyString(phase) then
                    return path .. ".phase must be a string or a non-empty list of strings"
                end
            end
        end
    end

    return nil
end

---@param rule any
---@param index integer
---@return string?
local function validateRule(rule, index)
    local path = string.format("context.rules[%d]", index)

    if type(rule) ~= "table" then
        return path .. " must be a table"
    end

    if not isNonEmptyString(rule.name) then
        return path .. ".name must be a non-empty string"
    end

    if rule.priority ~= nil and type(rule.priority) ~= "number" then
        return path .. ".priority must be a number"
    end

    if rule.switch ~= nil and not valid_switch[rule.switch] then
        return path .. ".switch must be immediate, next_track, or never"
    end

    if rule.autoplay ~= nil and type(rule.autoplay) ~= "boolean" then
        return path .. ".autoplay must be a boolean"
    end

    if not isNonEmptyString(rule.playlist) then
        return path .. ".playlist must be a non-empty string"
    end

    if rule.when == nil then
        return nil
    end

    if type(rule.when) ~= "table" then
        return path .. ".when must be a table"
    end

    for namespace in pairs(rule.when) do
        if not valid_namespaces[namespace] then
            return string.format(
                "%s.when.%s is not a supported namespace (weather, time, focus)",
                path,
                tostring(namespace)
            )
        end
    end

    if rule.when.weather ~= nil then
        local err = validateWeather(rule.when.weather, path .. ".when.weather")
        if err ~= nil then
            return err
        end
    end

    if rule.when.time ~= nil then
        local err = validateTime(rule.when.time, path .. ".when.time")
        if err ~= nil then
            return err
        end
    end

    if rule.when.focus ~= nil then
        local err = validateFocus(rule.when.focus, path .. ".when.focus")
        if err ~= nil then
            return err
        end
    end

    return nil
end

---Validate raw rules without compiling them.
---@param raw_rules any
---@return boolean, string?
function M.validate(raw_rules)
    if raw_rules == nil then
        return true, nil
    end

    if type(raw_rules) ~= "table" then
        return false, "context.rules must be a list of rules"
    end

    local seen = {}
    for index, rule in ipairs(raw_rules) do
        local err = validateRule(rule, index)
        if err ~= nil then
            return false, err
        end

        if seen[rule.name] then
            return false, string.format("context.rules[%d].name is duplicated: %s", index, rule.name)
        end
        seen[rule.name] = true
    end

    return true, nil
end

---Compile and sort rules.
---@param raw_rules any
---@return AmbientResult<AmbientContextCompiledRule[], string>
function M.compile(raw_rules)
    local valid, err = M.validate(raw_rules)
    if not valid then
        return result.err(err)
    end

    local compiled = {}
    for index, raw in ipairs(raw_rules or {}) do
        table.insert(compiled, {
            name          = raw.name,
            priority      = raw.priority or 0,
            switch        = raw.switch,
            autoplay      = raw.autoplay,
            playlist      = raw.playlist,
            playlist_path = raw.playlist_path,
            when          = raw.when or {},
            order         = index,
        })
    end

    table.sort(compiled, function(a, b)
        if a.priority ~= b.priority then
            return a.priority > b.priority
        end
        return a.order < b.order
    end)

    return result.ok(compiled)
end

---@param rule AmbientContextCompiledRule
---@return boolean
function M.hasWeatherDependency(rule)
    return rule ~= nil and rule.when ~= nil and rule.when.weather ~= nil
end

---@param allowed string[]
---@param weather AmbientWeatherSnapshot
---@return boolean
local function conditionsMatch(allowed, weather)
    local available = {}
    if weather.condition ~= nil then
        available[weather.condition] = true
    end
    for _, item in ipairs(weather.conditions or {}) do
        available[item] = true
    end

    for _, item in ipairs(allowed) do
        if available[item] then
            return true
        end
    end

    return false
end

---@param constraints table
---@param weather AmbientWeatherSnapshot
---@return boolean
local function matchesWeather(constraints, weather)
    for key, value in pairs(constraints) do
        if key == "conditions" then
            if not conditionsMatch(value, weather) then
                return false
            end
        elseif key == "is_day" then
            if weather.is_day ~= value then
                return false
            end
        else
            local spec = weather_bounds[key]
            local observed = weather[spec.field]
            if type(observed) ~= "number" then
                return false
            end
            if spec.mode == "min" then
                if observed < value then
                    return false
                end
            elseif observed > value then
                return false
            end
        end
    end

    return true
end

---@param constraints table
---@param time AmbientTimeSnapshot
---@return boolean
local function matchesTime(constraints, time)
    if time == nil or type(time.minutes_of_day) ~= "number" then
        return false
    end

    local minutes = time.minutes_of_day
    local after   = constraints.after ~= nil and parseClock(constraints.after) or nil
    local before  = constraints.before ~= nil and parseClock(constraints.before) or nil

    if constraints.after ~= nil and after == nil then
        return false
    end
    if constraints.before ~= nil and before == nil then
        return false
    end

    if after ~= nil and before ~= nil then
        local inside
        if after == before then
            inside = true
        elseif after < before then
            inside = minutes >= after and minutes < before
        else
            inside = minutes >= after or minutes < before
        end
        if not inside then
            return false
        end
    elseif after ~= nil then
        if minutes < after then
            return false
        end
    elseif before ~= nil then
        if minutes >= before then
            return false
        end
    end

    if constraints.weekdays ~= nil then
        local matched = false
        for _, day in ipairs(constraints.weekdays) do
            if day == time.weekday then
                matched = true
                break
            end
        end
        if not matched then
            return false
        end
    end

    if constraints.night ~= nil and time.night ~= constraints.night then
        return false
    end

    return true
end

---@param constraints table
---@param focus AmbientFocusSnapshot
---@return boolean
local function matchesFocus(constraints, focus)
    if focus == nil then
        return false
    end

    if constraints.active ~= nil and (focus.active == true) ~= constraints.active then
        return false
    end

    if constraints.phase ~= nil then
        local phases  = toStringList(constraints.phase)
        local matched = false
        for _, phase in ipairs(phases) do
            if phase == focus.phase then
                matched = true
                break
            end
        end
        if not matched then
            return false
        end
    end

    return true
end

---@param rule AmbientContextCompiledRule
---@param snapshot AmbientContextSnapshot
---@return boolean
function M.matches(rule, snapshot)
    local when = rule.when or {}
    snapshot   = snapshot or {}

    if when.weather ~= nil then
        local weather = snapshot.weather
        if weather == nil or weather.stale then
            return false
        end
        if not matchesWeather(when.weather, weather) then
            return false
        end
    end

    if when.time ~= nil and not matchesTime(when.time, snapshot.time) then
        return false
    end

    if when.focus ~= nil and not matchesFocus(when.focus, snapshot.focus) then
        return false
    end

    return true
end

---@param compiled AmbientContextCompiledRule[]
---@param snapshot AmbientContextSnapshot
---@return AmbientContextCompiledRule?
function M.match(compiled, snapshot)
    for _, rule in ipairs(compiled or {}) do
        if M.matches(rule, snapshot) then
            return rule
        end
    end

    return nil
end

---@param rule AmbientContextCompiledRule
---@return string
function M.describe(rule)
    local when = rule.when or {}
    local parts = {}

    if when.weather ~= nil then
        local weather = {}
        if when.weather.conditions ~= nil then
            table.insert(weather, table.concat(when.weather.conditions, "|"))
        end
        for key, value in pairs(when.weather) do
            if key ~= "conditions" then
                table.insert(weather, string.format("%s=%s", key, tostring(value)))
            end
        end
        table.sort(weather)
        table.insert(parts, "weather:" .. table.concat(weather, ","))
    end

    if when.time ~= nil then
        local time = {}
        if when.time.after ~= nil then
            table.insert(time, "after " .. when.time.after)
        end
        if when.time.before ~= nil then
            table.insert(time, "before " .. when.time.before)
        end
        if when.time.weekdays ~= nil then
            table.insert(time, "weekdays=" .. table.concat(when.time.weekdays, "/"))
        end
        if when.time.night ~= nil then
            table.insert(time, "night=" .. tostring(when.time.night))
        end
        table.insert(parts, "time:" .. table.concat(time, " "))
    end

    if when.focus ~= nil then
        local focus = {}
        if when.focus.phase ~= nil then
            table.insert(focus, "phase=" .. table.concat(toStringList(when.focus.phase), "|"))
        end
        if when.focus.active ~= nil then
            table.insert(focus, "active=" .. tostring(when.focus.active))
        end
        table.insert(parts, "focus:" .. table.concat(focus, " "))
    end

    if #parts == 0 then
        return "always"
    end

    return table.concat(parts, "; ")
end

return M
