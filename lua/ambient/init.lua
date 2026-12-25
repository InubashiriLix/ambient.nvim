local M = {}

require("ambient.typedef")

local result          = require("ambient.common.result")
local config          = require("ambient.config")
local music           = require("ambient.models.music")
local player          = require("ambient.player")
local progress        = require("ambient.components.progress")
local schedule        = require("ambient.schedule")
local resume_state    = require("ambient.resume_state")
local selection       = require("ambient.selection")
local track_popup     = require("ambient.components.track_popup")
local progress_window = require("ambient.components.progress_window")
local context         = require("ambient.context")
local context_rules   = require("ambient.context.rules")

-- bonus
local focus    = require("ambient.bonus.focus")
local sysiphus = require("ambient.bonus.sysiphus")

local commands_registered     = false
local popup_events_registered = false

local function stopPlaybackOnExit()
    local snapshot = schedule:exportResumeState()
    if snapshot.ok then
        resume_state.save(snapshot.value)
    end
    track_popup:close("exit")
    progress_window:close("exit")
    pcall(schedule.stop, schedule)
end

local function registerPopupEvents()
    if popup_events_registered then
        return
    end

    popup_events_registered = true
    local group             = vim.api.nvim_create_augroup("ambient_track_popup", { clear = true })

    vim.api.nvim_create_autocmd("User", {
        group    = group,
        pattern  = "AmbientTrackWillChange",
        desc     = "Release the current popup image before its temporary cover is removed",
        callback = function()
            track_popup:close("track-changing")
            if not progress_window.navigating then
                progress_window:close("track-changing")
            end
        end,
    })

    vim.api.nvim_create_autocmd("User", {
        group    = group,
        pattern  = "AmbientTrackChanged",
        desc     = "Show the ambient.nvim track popup",
        callback = function()
            local item = player.state.current or schedule.current_music
            if item ~= nil then
                track_popup:show(item)
            end
        end,
    })

    vim.api.nvim_create_autocmd("User", {
        group    = group,
        pattern  = "AmbientTrackInfoUpdated",
        desc     = "Refresh ambient.nvim track metadata and cover art",
        callback = function()
            local item = player.state.current or schedule.current_music
            if item == nil
                or not track_popup:is_open()
                or track_popup.current_key ~= (item.abs_path or item.name)
            then
                return
            end

            local updated = track_popup:update(item)
            if updated.ok then
                track_popup:refresh()
            end
        end,
    })

    vim.api.nvim_create_autocmd("User", {
        group    = group,
        pattern  = "AmbientStateChanged",
        desc     = "Close the ambient.nvim track popup when playback ends",
        callback = function()
            if player.state.current == nil and schedule.current_music == nil then
                track_popup:close("playback-ended")
                progress_window:close("playback-ended")
            end
        end,
    })

    vim.api.nvim_create_autocmd("User", {
        group    = group,
        pattern  = "AmbientFocusStateChanged",
        desc     = "Re-evaluate ambient context rules when the focus phase changes",
        callback = function()
            context.onFocusStateChanged()
        end,
    })
end

---@param message string
---@param level? integer
---@param key? string
local function notify(message, level, key)
    local cfg = config.get()
    if cfg.ok then
        local notification = cfg.value.show_notification
        if notification.disable_all or (key ~= nil and notification[key] == false) then
            return
        end
    end

    vim.notify(message, level or vim.log.levels.INFO, { title = "ambient.nvim" })
end

---@param status AmbientScheduleStatus
---@return string
local function formatStatus(status)
    if status.state == schedule.State.PLAYING and status.current_music_name ~= nil then
        return string.format("Ambient: %s (%s)", status.state, status.current_music_name)
    end

    if status.state == schedule.State.INTERVAL and status.next_due_in_ms ~= nil then
        return string.format("Ambient: %s, next in %ds", status.state,
            math.ceil(status.next_due_in_ms / 1000))
    end

    if status.last_error ~= nil then
        return string.format("Ambient: %s (%s)", status.state, status.last_error)
    end

    return string.format(
        "Ambient: %s, %d tracks in %d playlist(s)",
        status.state,
        status.total_music_count,
        status.playlist_count
    )
end

---@param values string[]
---@param prefix string
---@return string[]
local function filterByPrefix(values, prefix)
    local matches = {}
    for _, value in ipairs(values) do
        if value:sub(1, #prefix) == prefix then
            table.insert(matches, value)
        end
    end
    table.sort(matches)
    return matches
end

---@return string
local function formatWeatherStatus()
    local status  = context.status()
    local weather = status.weather

    if weather == nil or (weather.condition == nil and weather.error == nil) then
        return "Ambient weather: no data yet"
    end

    local parts = {}
    if weather.condition ~= nil then
        table.insert(parts, "condition: " .. tostring(weather.condition))
    end
    if weather.temperature_c ~= nil then
        table.insert(parts, string.format("temperature: %.1fC", weather.temperature_c))
    end
    if weather.precipitation_mm ~= nil then
        table.insert(parts, string.format("precipitation: %.1fmm", weather.precipitation_mm))
    end
    if weather.rain_incoming_within_min ~= nil then
        table.insert(parts, string.format("rain in %dmin", weather.rain_incoming_within_min))
    end
    if weather.location_name ~= nil then
        table.insert(parts, tostring(weather.location_name))
    end
    table.insert(parts, weather.stale and "stale" or "fresh")
    if weather.fetched_at ~= nil then
        table.insert(parts, "fetched " .. os.date("%H:%M", weather.fetched_at))
    end
    if weather.error ~= nil then
        table.insert(parts, "error: " .. tostring(weather.error))
    end

    return "Ambient weather: " .. table.concat(parts, ", ")
end

---@return string
local function formatContextStatus()
    local status = context.status()

    if not status.ready then
        return "Ambient context: not ready"
    end
    if not status.enabled then
        return "Ambient context: disabled"
    end

    local lines = {
        string.format(
            "Ambient context: %s, %d rule(s), switch=%s, autoplay=%s",
            status.running and "running" or "stopped",
            status.rule_count,
            tostring(status.switch),
            tostring(status.autoplay)
        ),
        formatWeatherStatus(),
    }

    if status.active_rule ~= nil then
        table.insert(lines, string.format(
            "active rule: %s -> %s (%s)",
            status.active_rule,
            tostring(status.active_playlist),
            tostring(status.active_mode)
        ))
    else
        table.insert(lines, "active rule: none")
    end

    if status.pending ~= nil then
        table.insert(lines, "pending switch: " .. tostring(status.pending.abs_path))
    end
    if status.manual_override then
        table.insert(lines, "manual override: on (weather will not switch playlists)")
    end
    if status.last_error ~= nil then
        table.insert(lines, "last error: " .. tostring(status.last_error))
    end

    return table.concat(lines, "\n")
end

---@return string
local function formatContextRules()
    local compiled = context.rules()
    if #compiled == 0 then
        return "Ambient context: no rules configured"
    end

    local status = context.status()
    local lines  = { "Ambient context rules (priority high -> low):" }
    for _, rule in ipairs(compiled) do
        local marker = status.active_rule == rule.name and "*" or " "
        table.insert(lines, string.format(
            "%s %-14s p=%-4d -> %-30s [%s]",
            marker,
            rule.name,
            rule.priority,
            tostring(rule.playlist_path or rule.playlist),
            context_rules.describe(rule)
        ))
    end

    return table.concat(lines, "\n")
end

---@generic T
---@param action fun(config: AmbientConfig): AmbientResult<T, any>
---@return AmbientResult<T, any>
local function withReady(action)
    if not config.is_ready() then
        local configured = M.setup()
        if not configured.ok then
            return configured
        end
        return action(configured.value)
    end

    local cfg = config.get()
    if not cfg.ok then
        return cfg
    end

    if not schedule:is_ready() then
        local scheduled = schedule:setup(cfg.value)
        if not scheduled.ok then
            return scheduled
        end
    end

    return action(cfg.value)
end

---@param r AmbientResult<any, any>
---@param ok_message? string
local function reportResult(r, ok_message)
    if r.ok then
        if ok_message ~= nil then
            notify(ok_message)
        end
        return
    end

    notify("Ambient error: " .. tostring(r.err), vim.log.levels.ERROR)
end

---@return string[]
local function contextPresetNames()
    local names = {}
    for name in pairs(context.presets) do
        table.insert(names, name)
    end
    table.sort(names)
    return names
end

---@param preset string
local function runContextTest(preset)
    local value = vim.trim(preset)
    if value == "" then
        notify("Ambient weather test requires a preset name", vim.log.levels.ERROR)
        return
    end

    local tested = context.testWeather(value)
    if not tested.ok then
        reportResult(tested)
        return
    end

    if tested.value.rule ~= nil then
        notify(string.format(
            "Ambient weather test: %s -> rule %s",
            value,
            tested.value.rule
        ))
    else
        notify(string.format("Ambient weather test: %s -> no rule matched", value))
    end
end

---@param message? string
local function refreshContext(message)
    local requested = context.refresh(function(res)
        if res.ok then
            notify(message or ("Ambient weather refreshed. " .. formatWeatherStatus()))
        else
            notify(
                "Ambient weather refresh failed: " .. tostring(res.err),
                vim.log.levels.WARN
            )
        end
    end)

    if not requested.ok then
        reportResult(requested)
    end
end

function M.register_commands()
    if commands_registered then
        return
    end

    commands_registered = true
    local group         = vim.api.nvim_create_augroup("ambient_lifecycle", { clear = true })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group    = group,
        desc     = "Stop ambient.nvim playback before Neovim exits",
        callback = stopPlaybackOnExit,
    })
    vim.api.nvim_create_autocmd("UILeave", {
        group    = group,
        desc     = "Stop ambient.nvim playback when the last UI disconnects",
        callback = function()
            if #vim.api.nvim_list_uis() == 0 then
                stopPlaybackOnExit()
            end
        end,
    })

    ---@class AmbientCommandNode
    ---@field run? fun(arg?: string)
    ---@field raw_arg? boolean
    ---@field complete? fun(arg_lead: string): string[]
    ---@field children? table<string, AmbientCommandNode>

    ---@type AmbientCommandNode
    local command_root = {
        children = {
            start    = {
                run = function()
                    reportResult(M.start())
                end,
            },
            stop     = {
                run = function()
                    reportResult(M.stop(), "Ambient stopped")
                end,
            },
            pause    = {
                run = function()
                    reportResult(M.pause(), "Ambient paused")
                end,
            },
            next     = {
                run = function()
                    reportResult(M.next())
                end,
            },
            play     = {
                -- raw_arg: consumes the rest of `opts.args` verbatim (may contain spaces),
                -- so it is special-cased in the dispatch loop instead of being tokenized.
                raw_arg = true,
                run     = function(path)
                    reportResult(M.play(path))
                end,
            },
            previous = {
                run = function()
                    reportResult(M.previous())
                end,
            },
            resume   = {
                run = function()
                    reportResult(M.resume())
                end,
            },
            status   = {
                run = function()
                    notify(formatStatus(schedule:getStatus()))
                end,
            },
            display  = {
                run = function()
                    reportResult(M.show_current_track())
                end,
            },
            toggle   = {
                children = {
                    pause = {
                        run = function()
                            reportResult(M.toggle_pause_resume())
                        end,
                    },
                    stop  = {
                        run = function()
                            reportResult(M.toggle_start_stop())
                        end,
                    },
                },
            },
            select   = {
                children = {
                    playlist                   = {
                        run = function()
                            reportResult(M.select_playlist_ui())
                        end,
                    },
                    music                      = {
                        run = function()
                            reportResult(M.select_music_item())
                        end,
                    },
                    ["current-playlist-music"] = {
                        run = function()
                            reportResult(M.select_current_playlist_music_item())
                        end,
                    },
                },
            },
            progress = {
                children = {
                    toggle = {
                        run = function()
                            local toggled = M.toggle_progress()
                            if toggled.ok then
                                notify("Ambient progress " .. (toggled.value and "shown" or "hidden"))
                            else
                                reportResult(toggled)
                            end
                        end,
                    },
                    window = {
                        run = function()
                            local toggled = M.toggle_progress_window()
                            if not toggled.ok then reportResult(toggled) end
                        end,
                    },
                },
            },
            context  = {
                run = function()
                    notify(formatContextStatus())
                end,
                children = {
                    on      = {
                        run = function()
                            reportResult(context.setEnabled(true), "Ambient context enabled")
                        end,
                    },
                    off     = {
                        run = function()
                            reportResult(context.setEnabled(false), "Ambient context disabled")
                        end,
                    },
                    toggle  = {
                        run = function()
                            local enabled = not context.status().enabled
                            local toggled = context.setEnabled(enabled)
                            if toggled.ok then
                                notify("Ambient context " .. (enabled and "enabled" or "disabled"))
                            else
                                reportResult(toggled)
                            end
                        end,
                    },
                    refresh = {
                        run = function()
                            refreshContext()
                        end,
                    },
                    switch  = {
                        raw_arg  = true,
                        complete = function(arg_lead)
                            return filterByPrefix(
                                { "immediate", "next_track", "never" },
                                arg_lead
                            )
                        end,
                        run      = function(mode)
                            local value = vim.trim(mode)
                            local set   = context.setSwitch(value)
                            reportResult(
                                set,
                                set.ok and ("Ambient context switch mode: " .. value) or nil
                            )
                        end,
                    },
                    autoplay = {
                        raw_arg  = true,
                        complete = function(arg_lead)
                            return filterByPrefix({ "on", "off" }, arg_lead)
                        end,
                        run      = function(value)
                            local normalized = vim.trim(value)
                            if normalized ~= "on" and normalized ~= "off" then
                                notify(
                                    "Ambient context autoplay expects on or off",
                                    vim.log.levels.ERROR
                                )
                                return
                            end
                            local set = context.setAutoplay(normalized == "on")
                            reportResult(
                                set,
                                set.ok and ("Ambient context autoplay: " .. normalized) or nil
                            )
                        end,
                    },
                    rules   = {
                        run = function()
                            notify(formatContextRules())
                        end,
                    },
                    apply   = {
                        raw_arg  = true,
                        complete = function(arg_lead)
                            local names = {}
                            for _, rule in ipairs(context.rules()) do
                                table.insert(names, rule.name)
                            end
                            return filterByPrefix(names, arg_lead)
                        end,
                        run      = function(name)
                            local applied = context.applyRule(vim.trim(name))
                            if applied.ok then
                                notify("Ambient context applied rule: " .. applied.value.name)
                            else
                                reportResult(applied)
                            end
                        end,
                    },
                    clear   = {
                        run = function()
                            reportResult(
                                context.clearOverride(),
                                "Ambient context override cleared"
                            )
                        end,
                    },
                    test    = {
                        raw_arg  = true,
                        complete = function(arg_lead)
                            return filterByPrefix(contextPresetNames(), arg_lead)
                        end,
                        run      = runContextTest,
                    },
                },
            },
            weather  = {
                run = function()
                    notify(formatWeatherStatus())
                end,
                children = {
                    refresh  = {
                        run = function()
                            refreshContext()
                        end,
                    },
                    test     = {
                        raw_arg  = true,
                        complete = function(arg_lead)
                            return filterByPrefix(contextPresetNames(), arg_lead)
                        end,
                        run      = runContextTest,
                    },
                    city     = {
                        raw_arg = true,
                        run     = function(city)
                            local value = vim.trim(city)
                            if value == "" then
                                notify(
                                    "Ambient weather city requires a city name",
                                    vim.log.levels.ERROR
                                )
                                return
                            end
                            reportResult(
                                context.setCity(value),
                                "Ambient weather city: " .. value
                            )
                        end,
                    },
                    location = {
                        raw_arg = true,
                        run     = function(args)
                            local latitude, longitude = args:match(
                                "^%s*(%-?%d+%.?%d*)%s+(%-?%d+%.?%d*)%s*$"
                            )
                            local lat = tonumber(latitude)
                            local lon = tonumber(longitude)
                            if lat == nil or lon == nil then
                                notify(
                                    "Ambient weather location expects <latitude> <longitude>",
                                    vim.log.levels.ERROR
                                )
                                return
                            end
                            reportResult(
                                context.setCoordinates(lat, lon),
                                string.format("Ambient weather location: %.4f, %.4f", lat, lon)
                            )
                        end,
                    },
                },
            },
            -- change the volume
            volume   = {
                children = {
                    up     = {
                        run = function()
                            local success, vol = player:setVolume(math.min(
                                player:getVolume() + 5,
                                100))
                            if success and vol ~= nil then
                                notify("Volume set to " .. vol)
                            else
                                notify("Volume not set, mpv not started or other error",
                                    vim.log.levels.WARN)
                            end
                        end,
                    },
                    down   = {
                        run = function()
                            local success, vol = player:setVolume(math.max(player:getVolume() - 5))
                            if success and vol ~= nil then
                                notify("Volume set to " .. vol)
                            else
                                notify("Volume not set, mpv not started or other error",
                                    vim.log.levels.WARN)
                            end
                        end,
                    },
                    silent = {
                        run = function()
                            local success, vol = player:setVolume(0)
                            if success and vol ~= nil then
                                notify("Ambient silent now")
                            else
                                notify("Volume not set, mpv not started or other error",
                                    vim.log.levels.WARN)
                            end
                        end,
                    },
                    resume = {
                        run = function()
                            local success, vol = player:setVolume(player.state.default_volume)
                            if success and vol ~= nil then
                                notify("Volume set to " .. vol)
                            else
                                notify("Volume not set, mpv not started or other error",
                                    vim.log.levels.WARN)
                            end
                        end,
                    },
                    set    = {
                        raw_arg = true,
                        ---@param target_vol string
                        run     = function(target_vol)
                            local target_vol_integer = tonumber(target_vol)
                            if target_vol_integer == nil or target_vol_integer > 100 or target_vol_integer < 0 then
                                notify(
                                    "Invalid volume percentage: " ..
                                    target_vol .. ", pls use a number between 0 and 100",
                                    vim.log.levels.ERROR)
                                return
                            end
                            local success, vol = player:setVolume(target_vol_integer)
                            if success then
                                notify("Volume set to " .. vol)
                            else
                                notify("Volume not set, mpv not started or other error",
                                    vim.log.levels.WARN)
                            end
                        end,
                    },
                },
            },
            -- bonus
            focus    = {
                run = function()
                    reportResult(M.start_focus_epoch(), "Ambient focus epoch started")
                end,
            },
            sisyphus = {
                run = function()
                    reportResult(sysiphus:display())
                end,
            },

        },
    }

    vim.api.nvim_create_user_command(
    -- cmd name
        "Ambient",
        -- cmd
        function(opts)
            local node = command_root
            local args = opts.args

            local search_pos = 1
            while true do
                local match_start, _match_end, token, token_end = args:find("(%S+)()", search_pos)
                if match_start == nil then
                    break
                end

                if node.children == nil or node.children[token] == nil then
                    notify("Unknown Ambient command: " .. args, vim.log.levels.ERROR)
                    return
                end
                node       = node.children[token]
                search_pos = token_end

                if node.raw_arg then
                    local rest = args:sub(search_pos):match("^%s*(.-)%s*$")
                    if node.run == nil then
                        notify("Ambient subcommand requires an argument", vim.log.levels.ERROR)
                        return
                    end
                    node.run(rest)
                    return
                end
            end

            if node.run == nil then
                local available = {}
                for name in pairs(node.children or {}) do
                    table.insert(available, name)
                end
                table.sort(available)
                notify("Ambient subcommand required: " .. table.concat(available, ", "),
                    vim.log.levels.ERROR)
                return
            end

            node.run()
        end,
        -- opts
        {
            nargs    = "*",
            desc     = "Control ambient.nvim",
            force    = true,
            complete = function(arg_lead, cmd_line, cursor_pos)
                local before_cursor = cmd_line:sub(1, cursor_pos)
                local args          = before_cursor:match("^%s*:?[Aa]mbient%s?(.*)$") or ""
                local tokens        = {}
                for token in args:gmatch("%S+") do
                    table.insert(tokens, token)
                end

                -- The last token is the partial argument represented by arg_lead.
                if args:match("%S$") then
                    table.remove(tokens)
                end

                local node = command_root
                for _, token in ipairs(tokens) do
                    if node.children == nil or node.children[token] == nil then
                        return {}
                    end
                    node = node.children[token]
                    if node.complete ~= nil then
                        return node.complete(arg_lead)
                    end
                    if node.raw_arg then
                        return vim.fn.getcompletion(arg_lead, "file")
                    end
                end

                local matches = {}
                for name in pairs(node.children or {}) do
                    if name:sub(1, #arg_lead) == arg_lead then
                        table.insert(matches, name)
                    end
                end
                table.sort(matches)
                return matches
            end,
        })
end

---@param opts? AmbientConfig
---@return AmbientResult<AmbientConfig, any>
function M.setup(opts)
    M.register_commands()

    local cfg = config.setup(opts)
    if not cfg.ok then
        notify("Invalid config: " .. tostring(config.get_error_message()), vim.log.levels.ERROR)
        return cfg
    end

    local scheduled = schedule:setup(cfg.value)
    if not scheduled.ok then
        local detail  = schedule:get_error_message()
        local message = "Schedule setup failed: " .. tostring(scheduled.err)
        if detail ~= nil and detail ~= tostring(scheduled.err) then
            message = message .. " (" .. detail .. ")"
        end
        notify(message, vim.log.levels.ERROR)
        return scheduled
    end

    for _, warning in ipairs(schedule:getStatus().playlist_warnings or {}) do
        notify(
            string.format("Skipped playlist %s: %s", warning.path, warning.error),
            vim.log.levels.WARN
        )
    end

    local progress_ready = progress:setup(cfg.value)
    if not progress_ready.ok then
        notify("Progress setup failed: " .. tostring(progress_ready.err), vim.log.levels.ERROR)
        return progress_ready
    end
    local progress_window_ready = progress_window:setup()
    if not progress_window_ready.ok then
        return progress_window_ready
    end

    local popup_ready = track_popup:setup(cfg.value.track_popup)
    if not popup_ready.ok then
        notify("Track popup setup failed: " .. tostring(popup_ready.err), vim.log.levels.ERROR)
        return popup_ready
    end
    registerPopupEvents()

    local context_ready = context.setup(cfg.value.context)
    if not context_ready.ok then
        notify(
            "Context setup failed: " .. tostring(context_ready.err),
            vim.log.levels.WARN
        )
    end

    if cfg.value.show_notification.when_finish_setup then
        notify("Ambient setup finished", vim.log.levels.INFO, "when_finish_setup")
    end

    if cfg.value.show_notification.when_show_total_music_count then
        local status = schedule:getStatus()
        notify(
            string.format("Ambient found %d tracks", status.total_music_count),
            vim.log.levels.INFO,
            "when_show_total_music_count"
        )
    end

    return cfg
end

---@return AmbientResult<AmbientConfig, AmbientConfigError>
function M.get_config()
    return config.get()
end

---@return AmbientResult<nil, any>
function M.start()
    local started = withReady(function(cfg)
        if cfg.enable == false then
            return result.err("disabled")
        end
        return schedule:start()
    end)
    progress:refresh()
    if started.ok then
        local status = schedule:getStatus()
        if status.current_music_name ~= nil then
            notify(
                "Ambient playing: " .. status.current_music_name,
                vim.log.levels.INFO,
                "when_start_playing"
            )
        end
    end

    return started
end

---@return AmbientResult<nil, any>
function M.stop()
    local stopped = schedule:stop()
    progress:refresh()
    return stopped
end

---@return AmbientResult<nil, any>
function M.pause()
    local paused = schedule:pause()
    progress:refresh()
    return paused
end

---@return AmbientResult<nil, any>
function M.toggle_pause_resume()
    local toggled = withReady(function()
        return schedule:togglePauseResumeOrStartNow()
    end)
    progress:refresh()
    if toggled.ok then
        notify(formatStatus(schedule:getStatus()), vim.log.levels.INFO, "when_toggle_playing_state")
    end
    return toggled
end

---@return AmbientResult<nil, any>
function M.toggle_start_stop()
    local toggled = withReady(function()
        return schedule:toggleStartStop()
    end)
    progress:refresh()
    if toggled.ok then
        notify(formatStatus(schedule:getStatus()), vim.log.levels.INFO, "when_toggle_playing_state")
    end
    return toggled
end

---@return AmbientResult<nil, any>
function M.next()
    local nexted = withReady(function()
        return schedule:next()
    end)
    progress:refresh()
    return nexted
end

---@param path string
---@return AmbientResult<nil, any>
function M.play(path)
    if type(path) ~= "string" or path:match("^%s*$") ~= nil then
        return result.err("PLAY_PATH_REQUIRED")
    end

    local played = withReady(function()
        local abs_path     = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
        local music_result = music:new(abs_path)
        if not music_result.ok then
            return music_result
        end

        return schedule:playFile(music_result.value)
    end)
    progress:refresh()
    if played.ok then
        context.note_manual_action()
        notify("Ambient playing: " .. path, vim.log.levels.INFO, "when_start_playing")
    end
    return played
end

---@return AmbientResult<nil, any>
function M.resume()
    local resumed = withReady(function()
        local saved = resume_state.load()
        if not saved.ok then
            return saved
        end
        return schedule:restoreResumeState(saved.value)
    end)
    progress:refresh()
    if resumed.ok then
        context.note_manual_action()
        local status = schedule:getStatus()
        if status.current_music_name ~= nil then
            notify("Ambient playing: " .. status.current_music_name, vim.log.levels.INFO,
                "when_start_playing")
        end
    end
    return resumed
end

---@return AmbientResult<nil, any>
function M.previous()
    local previous = withReady(function()
        return schedule:previous()
    end)
    progress:refresh()
    return previous
end

---@param duration_ms? integer
---@return AmbientResult<nil, any>
function M.show_current_track(duration_ms)
    local item = player.state.current or schedule.current_music
    if item == nil then
        return result.err("NO_CURRENT_MUSIC")
    end

    return track_popup:show(item, duration_ms)
end

---@return AmbientResult<nil, any>
function M.start_focus_epoch()
    local stopped = schedule:stop()
    if not stopped.ok then
        return stopped
    end

    if not focus.initialized then
        local initialized = focus:init()
        if not initialized.ok then
            return initialized
        end
    end

    return focus:startOneFocusEpoch()
end

---@param index integer
---@return AmbientResult<nil, any>
function M.select_playlist(index)
    local selected = withReady(function()
        return schedule:selectPlaylist(index)
    end)
    if selected.ok then
        context.note_manual_action()
    end
    progress:refresh()

    return selected
end

---@return AmbientResult<nil, any>
function M.select_playlist_ui()
    local selected = withReady(function()
        return selection.select_playlist(notify)
    end)
    if selected.ok then
        context.note_manual_action()
    end
    return selected
end

---@return AmbientResult<nil, any>
function M.select_music_item()
    local selected = withReady(function()
        return selection.select_music(notify)
    end)
    if selected.ok then
        context.note_manual_action()
    end
    return selected
end

---@return AmbientResult<nil, any>
function M.select_current_playlist_music_item()
    local selected = withReady(function()
        return selection.select_current_playlist_music(notify)
    end)
    if selected.ok then
        context.note_manual_action()
    end
    return selected
end

---@return AmbientResult<boolean, any>
function M.toggle_progress()
    return progress:toggle()
end

---@return AmbientResult<boolean, any>
function M.toggle_progress_window()
    return withReady(function()
        return progress_window:toggle()
    end)
end

---@return AmbientResult<nil, any>
function M.show_progress()
    return progress:show()
end

---@return AmbientResult<nil, any>
function M.hide_progress()
    return progress:hide()
end

---@return string
function M.statusline()
    return progress:statusline()
end

---@return AmbientResult<AmbientScheduleStatus, any>
function M.status()
    return schedule:get()
end

---Current context engine status (weather snapshot, active rule, pending switch).
---@return table
function M.context_status()
    return context.status()
end

---Force a weather refresh and rule evaluation.
---@param cb? fun(res: AmbientResult<any, string>)
---@return AmbientResult<nil, string>
function M.context_refresh(cb)
    return context.refresh(cb)
end

---Enable or disable automatic context switching at runtime.
---@param enabled boolean
---@return AmbientResult<nil, string>
function M.context_set_enabled(enabled)
    return context.setEnabled(enabled)
end

---Undo the current context override and return to the previous playlist.
---@return AmbientResult<nil, string>
function M.context_clear()
    return context.clearOverride()
end

---Inject a fake weather snapshot. Mainly for demos and tests.
---@param preset string
---@return AmbientResult<{ preset: string, rule: string? }, string>
function M.context_test_weather(preset)
    return context.testWeather(preset)
end

return M
