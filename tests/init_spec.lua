local t      = require("tests.testlib")
local result = require("ambient.common.result")

local function loadAmbient(options)
    options               = options or {}
    local commands        = {}
    local command_options = {}
    local notifications   = {}
    local autocmds        = {}
    local refresh_count   = 0
    local cfg             = options.config
        or {
            enable            = true,
            show_notification = {
                disable_all                 = true,
                when_finish_setup           = false,
                when_show_total_music_count = false,
            },
        }

    local config = {
        ready = options.ready ~= false,
    }
    function config.is_ready()
        return config.ready
    end
    function config.get()
        return options.config_result or result.ok(cfg)
    end
    function config.setup()
        config.ready = true
        return options.setup_result or result.ok(cfg)
    end
    function config.get_error_message()
        return "invalid config"
    end

    local schedule = {
        State        = { PLAYING = "PLAYING", INTERVAL = "INTERVAL" },
        ready        = options.schedule_ready ~= false,
        status_value = {
            state              = "PLAYING",
            playlist_count     = 1,
            total_music_count  = 3,
            current_music_name = "a",
            playlist_warnings  = options.playlist_warnings or {},
        },
    }
    function schedule:is_ready()
        return self.ready
    end
    function schedule:setup()
        self.ready = true
        return options.schedule_setup_result or result.ok(nil)
    end
    function schedule:start()
        return options.start_result or result.ok(nil)
    end
    function schedule:stop()
        return result.ok(nil)
    end
    function schedule:pause()
        return result.ok(nil)
    end
    function schedule:next()
        return options.next_result or result.ok(nil)
    end
    function schedule:previous()
        return options.previous_result or result.ok(nil)
    end
    function schedule:togglePauseResumeOrStartNow()
        return result.ok(nil)
    end
    function schedule:toggleStartStop()
        return result.ok(nil)
    end
    function schedule:selectPlaylist(index, field, direction, expected_playlist)
        self.selected_playlist = {
            index             = index,
            field             = field,
            direction         = direction,
            expected_playlist = expected_playlist,
        }
        return options.select_playlist_result or result.ok(nil)
    end
    function schedule:playSelectedMusic(playlist, source_index)
        self.selected_music = {
            playlist     = playlist,
            source_index = source_index,
        }
        return options.play_selected_result
            or result.ok(playlist.musics[source_index])
    end
    function schedule:exportResumeState()
        self.export_count = (self.export_count or 0) + 1
        return options.export_resume_result or result.ok({
            playlist_path  = "/music",
            sort_field     = "name",
            sort_direction = "asc",
            track_path     = "/music/a.wav",
        })
    end
    function schedule:restoreResumeState(snapshot)
        self.restored_snapshot = snapshot
        return options.restore_resume_result or result.ok(nil)
    end
    function schedule:getStatus()
        return self.status_value
    end
    function schedule:get()
        return result.ok(self.status_value)
    end
    function schedule:get_error_message()
        return options.schedule_last_error
    end

    local player = {
        state = {
            current = nil,
        },
    }

    local progress = {}
    function progress:setup()
        return result.ok(nil)
    end
    function progress:refresh()
        refresh_count = refresh_count + 1
    end
    function progress:toggle()
        return result.ok(true)
    end
    function progress:show()
        return result.ok(nil)
    end
    function progress:hide()
        return result.ok(nil)
    end
    function progress:statusline()
        return "statusline"
    end

    local progress_window = { open = false, navigating = false }
    function progress_window:setup() return result.ok(nil) end
    function progress_window:close()
        self.open = false; return result.ok(nil)
    end
    function progress_window:toggle()
        self.open = not self.open; return result.ok(self.open)
    end

    local focus = {
        initialized = options.focus_initialized == true,
        init_count  = 0,
        start_count = 0,
    }

    function focus:init()
        self.init_count   = self.init_count + 1
        local initialized = options.focus_init_result or result.ok(nil)
        if initialized.ok then
            self.initialized = true
        end
        return initialized
    end

    function focus:startOneFocusEpoch()
        self.start_count = self.start_count + 1
        return options.focus_start_result or result.ok(nil)
    end

    local display = {
        current_key   = nil,
        shown         = {},
        open          = false,
        refresh_count = 0,
    }
    function display:setup(display_config)
        self.config = display_config
        return result.ok(nil)
    end
    function display:show(item, duration_ms)
        table.insert(self.shown, {
            item        = item,
            duration_ms = duration_ms,
        })
        self.current_key = item.abs_path or item.name
        self.open        = true
        return result.ok(nil)
    end
    function display:update(item)
        self.current_key = item.abs_path or item.name
        return result.ok(nil)
    end
    function display:refresh()
        self.refresh_count = self.refresh_count + 1
        return result.ok(nil)
    end
    function display:close()
        self.open = false
        return result.ok(nil)
    end
    function display:is_open()
        return self.open
    end

    local selection = {
        calls = {
            playlist      = 0,
            music         = 0,
            current_music = 0,
        },
    }

    local resume_state = { saved = {} }
    function resume_state.save(snapshot)
        table.insert(resume_state.saved, snapshot)
        return result.ok(nil)
    end
    function resume_state.load()
        return options.resume_load_result or result.ok({
            playlist_path  = "/music",
            sort_field     = "name",
            sort_direction = "asc",
            track_path     = "/music/a.wav",
        })
    end

    function selection.select_playlist(notify_fn)
        selection.calls.playlist = selection.calls.playlist + 1
        selection.notify         = notify_fn
        return options.select_playlist_ui_result or result.ok(nil)
    end

    function selection.select_music(notify_fn)
        selection.calls.music = selection.calls.music + 1
        selection.notify      = notify_fn
        return options.select_music_ui_result or result.ok(nil)
    end

    function selection.select_current_playlist_music(notify_fn)
        selection.calls.current_music = selection.calls.current_music + 1
        selection.notify              = notify_fn
        return options.select_current_music_ui_result or result.ok(nil)
    end

    _G.vim = {
        g      = {},
        log    = { levels = { INFO = 1, ERROR = 2 } },
        notify = function(message)
            table.insert(notifications, message)
        end,
        api    = {
            nvim_create_augroup      = function()
                return 1
            end,
            nvim_create_autocmd      = function(event, autocmd)
                table.insert(autocmds, {
                    event = event,
                    value = autocmd,
                })
            end,
            nvim_list_uis            = function()
                return { {} }
            end,
            nvim_create_user_command = function(name, callback, command_opts)
                commands[name]        = callback
                command_options[name] = command_opts
            end,
        },
    }

    package.loaded["ambient.config"]                     = config
    package.loaded["ambient.schedule"]                   = schedule
    package.loaded["ambient.resume_state"]               = resume_state
    package.loaded["ambient.player"]                     = player
    package.loaded["ambient.selection"]                  = selection
    package.loaded["ambient.components.progress"]        = progress
    package.loaded["ambient.components.progress_window"] = progress_window
    package.loaded["ambient.components.track_popup"]     = display
    package.loaded["ambient.bonus.focus"]                = focus
    t.clearModules("ambient.init")
    local ambient = require("ambient.init")
    return ambient,
        schedule,
        commands,
        notifications,
        function()
            return refresh_count
        end,
        command_options,
        display,
        autocmds,
        selection,
        focus,
        player,
        resume_state
end

t.test("init replaces flat commands with the Ambient command tree", function()
    local ambient, schedule, commands = loadAmbient()
    ambient.register_commands()
    t.truthy(commands.Ambient)
    t.falsy(commands.AmbientPrevious)
    t.falsy(commands.AmbientSelectMusic)

    local calls = 0
    function schedule:previous()
        calls = calls + 1
        return result.ok(nil)
    end
    commands.Ambient({ args = "previous" })
    t.eq(calls, 1)
end)

t.test("track events show and refresh the popup", function()
    local ambient, schedule, _, _, _, _, display, autocmds, _, _, player = loadAmbient()
    t.truthy(ambient.setup().ok)

    local callbacks = {}
    for _, autocmd in ipairs(autocmds) do
        if autocmd.event == "User" and type(autocmd.value.pattern) == "string" then
            callbacks[autocmd.value.pattern] = autocmd.value.callback
        end
    end

    schedule.current_music = {
        name     = "Night Drive",
        abs_path = "/music/night-drive.mp3",
    }
    callbacks.AmbientTrackChanged()
    t.eq(#display.shown, 1)
    callbacks.AmbientTrackWillChange()
    t.falsy(display.open)
    callbacks.AmbientTrackChanged()
    t.eq(#display.shown, 2)

    schedule.current_music.artist_name = "Ambient Unit"
    callbacks.AmbientTrackInfoUpdated()
    t.eq(display.refresh_count, 1)

    schedule.current_music = nil
    callbacks.AmbientStateChanged()
    t.falsy(display.open)

    player.state.current = {
        name      = "Focus",
        abs_path  = "/bonus/focus.ogg",
        cover_pic = {
            path = "/tmp/focus-cover.png",
        },
    }
    callbacks.AmbientTrackChanged()
    t.eq(#display.shown, 3)
    t.eq(display.shown[3].item, player.state.current)

    callbacks.AmbientTrackInfoUpdated()
    t.eq(display.refresh_count, 2)

    callbacks.AmbientStateChanged()
    t.truthy(display.open)
end)

t.test("init routes sorted and current-playlist music commands separately", function()
    local ambient, _, commands, _, _, _, _, _, selection = loadAmbient()
    ambient.register_commands()

    commands.Ambient({ args = "select music" })
    commands.Ambient({ args = "select current-playlist-music" })
    t.eq(selection.calls.music, 1)
    t.eq(selection.calls.current_music, 1)
end)

t.test("init selection entry points only delegate the workflow", function()
    local ambient, _, _, _, refreshCount, _, _, _, selection = loadAmbient()
    t.truthy(ambient.select_playlist_ui().ok)
    t.truthy(ambient.select_music_item().ok)
    t.truthy(ambient.select_current_playlist_music_item().ok)
    t.eq(selection.calls.playlist, 1)
    t.eq(selection.calls.music, 1)
    t.eq(selection.calls.current_music, 1)
    t.eq(refreshCount(), 0)
end)

t.test("Ambient command reports an immediate selection setup failure", function()
    local ambient, _, commands, notifications = loadAmbient({
        config                 = {
            enable            = true,
            show_notification = { disable_all = false },
        },
        select_music_ui_result = result.err("SELECTION_NOT_READY"),
    })
    ambient.register_commands()

    commands.Ambient({ args = "select music" })
    t.eq(#notifications, 1)
    t.truthy(notifications[1]:match("SELECTION_NOT_READY"))
end)

t.test("Ambient command completion follows the command tree", function()
    local ambient, _, commands, _, _, command_options = loadAmbient()
    ambient.register_commands()
    local complete = command_options.Ambient.complete

    t.eq(complete("", "Ambient ", 8), {
        "context",
        "display",
        "focus",
        "next",
        "pause",
        "play",
        "previous",
        "progress",
        "resume",
        "select",
        "sisyphus",
        "start",
        "status",
        "stop",
        "toggle",
        "volume",
        "weather",
    })
    t.eq(complete("p", "Ambient p", 9), { "pause", "play", "previous", "progress" })
    t.eq(complete("", "Ambient toggle ", 15), { "pause", "stop" })
    t.eq(complete("current", "Ambient select current", 22), { "current-playlist-music" })
    t.eq(complete("", "Ambient progress ", 17), { "toggle", "window" })
    t.eq(complete("", "Ambient context ", 16), {
        "apply",
        "autoplay",
        "clear",
        "off",
        "on",
        "refresh",
        "rules",
        "switch",
        "test",
        "toggle",
    })
    t.eq(complete("im", "Ambient context switch im", 25), { "immediate" })
    t.eq(complete("", "Ambient weather ", 16), { "city", "location", "refresh", "test" })
    t.eq(complete("", "Ambient status ", 15), {})
    t.truthy(commands.Ambient)
end)

t.test("Ambient progress window command and Lua API toggle the focused controller", function()
    local ambient, _, commands = loadAmbient()
    ambient.register_commands()

    local opened = ambient.toggle_progress_window()
    t.truthy(opened.ok)
    t.truthy(opened.value)

    commands.Ambient({ args = "progress window" })
    local controller = package.loaded["ambient.components.progress_window"]
    t.falsy(controller.open)
end)

t.test("Ambient resume delegates saved state and refreshes progress", function()
    local ambient, schedule, commands, _, refresh = loadAmbient()
    ambient.register_commands()

    commands.Ambient({ args = "resume" })

    t.eq(schedule.restored_snapshot.track_path, "/music/a.wav")
    t.eq(refresh(), 1)
end)

t.test("exit snapshots the playlist state before stopping playback", function()
    local ambient, schedule, _, _, _, _, _, autocmds, _, _, _, resume_state = loadAmbient()
    ambient.register_commands()
    local callback
    for _, autocmd in ipairs(autocmds) do
        if autocmd.event == "VimLeavePre" then callback = autocmd.value.callback end
    end

    callback()

    t.eq(schedule.export_count, 1)
    t.eq(#resume_state.saved, 1)
    t.eq(resume_state.saved[1].track_path, "/music/a.wav")
end)

t.test("Ambient focus initializes and starts a focus epoch", function()
    local ambient, _, commands, _, _, _, _, _, _, focus = loadAmbient()
    ambient.register_commands()

    commands.Ambient({ args = "focus" })

    t.eq(focus.init_count, 1)
    t.eq(focus.start_count, 1)
end)

t.test("Ambient focus reports initialization errors without starting", function()
    local ambient, _, commands, notifications, _, _, _, _, _, focus = loadAmbient({
        config            = {
            enable            = true,
            show_notification = { disable_all = false },
        },
        focus_init_result = result.err("FOCUS_INIT_FAILED"),
    })
    ambient.register_commands()

    commands.Ambient({ args = "focus" })

    t.eq(focus.start_count, 0)
    t.truthy(notifications[1]:match("FOCUS_INIT_FAILED"))
end)

t.test("init can show the current track on demand", function()
    local ambient, schedule, _, _, _, _, display = loadAmbient()
    schedule.current_music                       = {
        name     = "Night Drive",
        abs_path = "/music/night-drive.mp3",
    }

    local shown = ambient.show_current_track(1250)
    t.truthy(shown.ok)
    t.eq(display.shown[1], {
        item        = schedule.current_music,
        duration_ms = 1250,
    })

    schedule.current_music = nil
    t.eq(ambient.show_current_track().err, "NO_CURRENT_MUSIC")
end)

t.test("Ambient command reports incomplete and unknown paths", function()
    local ambient, _, commands, notifications = loadAmbient({
        config = {
            enable            = true,
            show_notification = { disable_all = false },
        },
    })
    ambient.register_commands()

    commands.Ambient({ args = "select" })
    commands.Ambient({ args = "does-not-exist" })

    t.truthy(notifications[1]:match("subcommand required"))
    t.truthy(notifications[1]:match("current%-playlist%-music, music, playlist"))
    t.truthy(notifications[2]:match("Unknown Ambient command"))
end)

t.test("init forwards scheduler failures without re-wrapping them", function()
    local scheduler_error = result.err("PLAYER_ERROR")
    local ambient         = loadAmbient({ previous_result = scheduler_error })
    local returned        = ambient.previous()
    t.eq(returned, scheduler_error)
end)

t.test("setup reports skipped playlists and detailed fatal playlist errors", function()
    local cfg                          = {
        enable            = true,
        show_notification = {
            disable_all                 = false,
            when_finish_setup           = false,
            when_show_total_music_count = false,
        },
    }
    local ambient, _, _, notifications = loadAmbient({
        config            = cfg,
        playlist_warnings = {
            {
                path  = "/missing",
                error = "PATH_NOT_EXIST",
            },
        },
    })

    t.truthy(ambient.setup(cfg).ok)
    t.truthy(notifications[1]:match("Skipped playlist /missing: PATH_NOT_EXIST"))

    ambient, _, _, notifications = loadAmbient({
        config                = cfg,
        schedule_setup_result = result.err("PLAYLIST_CONFIG_ERROR"),
        schedule_last_error   = "/missing: PATH_NOT_EXIST",
    })

    local configured = ambient.setup(cfg)
    t.falsy(configured.ok)
    t.truthy(notifications[1]:match("PLAYLIST_CONFIG_ERROR"))
    t.truthy(notifications[1]:match("/missing: PATH_NOT_EXIST"))
end)

t.test("ready orchestration is shared by next and previous and refreshes once", function()
    local ambient, _, _, _, refreshCount = loadAmbient({ schedule_ready = false })
    t.truthy(ambient.next().ok)
    t.truthy(ambient.previous().ok)
    t.eq(refreshCount(), 2)
end)

t.test("disabled config blocks start at the public boundary", function()
    local ambient = loadAmbient({
        config = {
            enable            = false,
            show_notification = { disable_all = true },
        },
    })
    local started = ambient.start()
    t.falsy(started.ok)
    t.eq(started.err, "disabled")
end)
