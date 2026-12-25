local t      = require("tests.testlib")
local result = require("ambient.common.result")

local playlist_module      = require("ambient.models.playlist")
local original_playlist_new = playlist_module.new

---@param path string
---@param names string[]
---@return table
local function makePlaylist(path, names)
    local musics = {}
    for _, name in ipairs(names) do
        table.insert(musics, { name = name, abs_path = path .. "/" .. name .. ".wav" })
    end

    local item = {
        abs_path       = path,
        name           = path:match("([^/]+)$"),
        musics         = musics,
        sorted_indices = {},
        cursor         = 1,
        sort_field     = "name",
        sort_direction = "asc",
    }

    for index = 1, #musics do
        item.sorted_indices[index] = index
    end

    function item:isEmpty()
        return #self.musics == 0
    end

    function item:getCurrent()
        return self.musics[self.sorted_indices[self.cursor]]
    end

    function item:hasNext()
        return self.cursor < #self.sorted_indices
    end

    function item:next()
        if not self:hasNext() then
            return nil
        end
        self.cursor = self.cursor + 1
        return self:getCurrent()
    end

    function item:hasPrev()
        return self.cursor > 1
    end

    function item:prev()
        if not self:hasPrev() then
            return nil
        end
        self.cursor = self.cursor - 1
        return self:getCurrent()
    end

    function item:reset()
        self.cursor = 1
    end

    function item:sort()
        self.sorted_indices = {}
        for index = 1, #self.musics do
            self.sorted_indices[index] = index
        end
    end

    function item:setCursor(index)
        if index < 1 or index > #self.sorted_indices then
            return result.err("INVALID_INDEX")
        end
        self.cursor = index
        return result.ok(nil)
    end

    function item:getSortMethod()
        return self.sort_field, self.sort_direction
    end

    function item:setSortMethod(field, direction)
        self.sort_field     = field
        self.sort_direction = direction
    end

    return item
end

---@return table
local function loadSchedule()
    local playlists = {
        ["/music/ambient"] = makePlaylist("/music/ambient", { "a", "b" }),
        ["/music/rain"]    = makePlaylist("/music/rain", { "r1", "r2" }),
        ["/music/empty"]   = makePlaylist("/music/empty", {}),
    }

    local player = {
        state = {
            current        = nil,
            state          = "READY",
            default_volume = 50,
        },
        STATE  = { NOT_READY = "NOT_READY", READY = "READY" },
        played = {},
    }

    function player:setup()
    end

    function player:shutdown()
        self.state.current = nil
    end

    function player:play(music)
        self.state.current = music
        self.state.state   = "PLAYING"
        table.insert(self.played, music.name)
        return nil
    end

    function player:drainEvents()
        return {}
    end

    function player:pause()
        self.state.state = "PAUSED"
        return nil
    end

    function player:resume()
        self.state.state = "PLAYING"
        return nil
    end

    local playlist_module = require("ambient.models.playlist")
    playlist_module.new   = function(_, path)
        local item = playlists[path]
        if item == nil then
            return result.err("PATH_NOT_EXIST")
        end
        return result.ok(item)
    end

    package.loaded["ambient.models.playlist"] = playlist_module
    package.loaded["ambient.player"]          = player
    t.clearModules("ambient.schedule")

    local schedule = require("ambient.schedule")
    local config   = {
        playlists = {
            {
                abs_path        = "/music/ambient",
                ext             = { "wav" },
                recursive_depth = 1,
                sort_field      = "name",
                sort_direction  = "asc",
            },
            {
                abs_path        = "/music/rain",
                ext             = { "wav" },
                recursive_depth = 1,
                sort_field      = "name",
                sort_direction  = "asc",
            },
            {
                abs_path        = "/music/empty",
                ext             = { "wav" },
                recursive_depth = 1,
                sort_field      = "name",
                sort_direction  = "asc",
            },
        },
        mode      = "without_interval_sequential",
        interval  = { min_ms = 2000, max_ms = 2000 },
        volume    = 50,
    }

    return schedule, player, config
end

t.test("requestPlaylist stores a pending switch while playing", function()
    local schedule, player, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))
    t.truthy(schedule:start().ok)

    local requested = schedule:requestPlaylist("/music/rain", { switch = "next_track" })

    t.truthy(requested.ok, tostring(requested.err))
    t.eq(requested.value.mode, "pending")
    t.eq(schedule:getPendingSwitch().abs_path, "/music/rain")
    t.eq(schedule:currentPlaylistPath(), "/music/ambient")
    t.eq(player.played, { "a" })
end)

t.test("pending switch is applied on the next track boundary", function()
    local schedule, player, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))
    t.truthy(schedule:start().ok)

    t.truthy(schedule:requestPlaylist("/music/rain", { switch = "next_track" }).ok)
    t.truthy(schedule:next().ok)

    t.eq(schedule:currentPlaylistPath(), "/music/rain")
    t.eq(schedule:getPendingSwitch(), nil)
    t.eq(player.played, { "a", "r1" })
end)

t.test("immediate switch replaces the current track while playing", function()
    local schedule, player, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))
    t.truthy(schedule:start().ok)

    local requested = schedule:requestPlaylist("/music/rain", { switch = "immediate" })

    t.truthy(requested.ok, tostring(requested.err))
    t.eq(requested.value.mode, "applied")
    t.eq(schedule:currentPlaylistPath(), "/music/rain")
    t.eq(player.played, { "a", "r1" })
end)

t.test("idle scheduler keeps the switch pending unless autoplay is enabled", function()
    local schedule, player, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))

    local requested = schedule:requestPlaylist("/music/rain", {
        switch   = "immediate",
        autoplay = false,
    })

    t.truthy(requested.ok, tostring(requested.err))
    t.eq(requested.value.mode, "pending")
    t.eq(#player.played, 0)

    local started = schedule:requestPlaylist("/music/rain", {
        switch   = "next_track",
        autoplay = true,
    })

    t.truthy(started.ok, tostring(started.err))
    t.eq(started.value.mode, "applied")
    t.eq(schedule:currentPlaylistPath(), "/music/rain")
    t.eq(player.played, { "r1" })
end)

t.test("never only validates the target playlist", function()
    local schedule, player, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))

    local requested = schedule:requestPlaylist("/music/rain", { switch = "never" })

    t.truthy(requested.ok, tostring(requested.err))
    t.eq(requested.value.mode, "recorded")
    t.eq(schedule:getPendingSwitch(), nil)
    t.eq(schedule:currentPlaylistPath(), "/music/ambient")
    t.eq(#player.played, 0)
end)

t.test("manual playlist selection clears a pending switch", function()
    local schedule, _, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))
    t.truthy(schedule:start().ok)

    t.truthy(schedule:requestPlaylist("/music/rain", { switch = "next_track" }).ok)
    t.eq(schedule:getPendingSwitch().abs_path, "/music/rain")

    t.truthy(schedule:selectPlaylistByPath("/music/ambient").ok)
    t.eq(schedule:getPendingSwitch(), nil)
    t.eq(schedule:currentPlaylistPath(), "/music/ambient")
end)

t.test("requestPlaylist rejects unknown playlists and invalid modes", function()
    local schedule, _, config = loadSchedule()
    t.truthy(schedule:setup(config).ok, tostring(schedule:get_error_message()))

    local unknown = schedule:requestPlaylist("/music/nope", { switch = "next_track" })
    t.falsy(unknown.ok)
    t.eq(unknown.err, schedule.Error.PLAYLIST_NOT_FOUND)

    local invalid = schedule:requestPlaylist("/music/rain", { switch = "soon" })
    t.falsy(invalid.ok)
    t.eq(invalid.err, schedule.Error.INVALID_SWITCH)

    local empty = schedule:requestPlaylist("/music/empty", { switch = "next_track" })
    t.falsy(empty.ok)
    t.eq(empty.err, schedule.Error.EMPTY_PLAYLIST)
end)

t.test("schedule context spec restores the playlist module", function()
    playlist_module.new = original_playlist_new
    t.truthy(true)
end)
