local result   = require("ambient.common.result")
local playlist = require("ambient.models.playlist")
local selector = require("ambient.playlist_selector")
local player   = require("ambient.player")

local uv = vim.uv or vim.loop

---@alias AmbientPlayerScheduleMode "interval_random" | "interval_sequential" | "without_interval_random" | "without_interval_sequential" | "intermittently" | "continuous" | "continously"

---@enum AmbientScheduleError
local Error = {
    CONFIG_NOT_READY           = "CONFIG_NOT_READY",
    PLAYLIST_CONFIG_ERROR      = "PLAYLIST_CONFIG_ERROR",
    PLAYLIST_SELECTOR_ERROR    = "PLAYLIST_SELECTOR_ERROR",
    EMPTY_PLAYLIST             = "EMPTY_PLAYLIST",
    PLAYER_ERROR               = "PLAYER_ERROR",
    TIMER_CREATE_FAILED        = "TIMER_CREATE_FAILED",
    NO_PREVIOUS_MUSIC          = "NO_PREVIOUS_MUSIC",
    INVALID_RESUME_STATE       = "INVALID_RESUME_STATE",
    SAVED_PLAYLIST_UNAVAILABLE = "SAVED_PLAYLIST_UNAVAILABLE",
    SAVED_TRACK_UNAVAILABLE    = "SAVED_TRACK_UNAVAILABLE",
    PLAYLIST_NOT_FOUND         = "PLAYLIST_NOT_FOUND",
    INVALID_SWITCH             = "INVALID_SWITCH",
}

---@enum ScheduleState
local State = {
    INIT     = "INIT",
    LOADING  = "LOADING",
    READY    = "READY",
    STOPPED  = "STOPPED",
    PAUSED   = "PAUSED",
    PLAYING  = "PLAYING",
    INTERVAL = "INTERVAL",
    NEXT     = "NEXT",
    ERROR    = "ERROR",
    FINISH   = "FINISH",
}

---@class AmbientScheduleStatus
---@field state ScheduleState
---@field mode? AmbientPlayerScheduleMode
---@field playlist_count integer
---@field total_music_count integer
---@field current_playlist_name? string
---@field current_playlist_path? string
---@field current_playlist_music_count? integer
---@field current_music_name? string
---@field current_music_path? string
---@field current_artist_name? string|string[]
---@field current_album_name? string
---@field current_cover_pic? AmbientCoverPicture
---@field current_time_ms? integer
---@field duration_ms? integer
---@field progress_percentage? integer
---@field next_due_in_ms? integer
---@field last_error? string
---@field playlist_warnings AmbientPlaylistWarning[]

---@class AmbientPlaylistWarning
---@field path string
---@field error AmbientPlayListError

---@class AmbientTimer
---@field start fun(self: AmbientTimer, timeout: integer, repeat_ms: integer, callback: fun())
---@field stop fun(self: AmbientTimer)
---@field is_closing fun(self: AmbientTimer): boolean
---@field close fun(self: AmbientTimer)

---@class AmbientSchedule
---@field Error table<string, AmbientScheduleError>
---@field State table<string, ScheduleState>
---@field state ScheduleState
---@field config? AmbientConfig
---@field playlists AmbientPlayList[]
---@field current_music? AmbientMusic
---@field has_current_position boolean Whether the selected playlist cursor identifies a track that has already played.
---@field current_music_from_playlist boolean Whether the current track was started through the selected playlist.
---@field total_music_count integer
---@field interval_timer? AmbientTimer
---@field event_timer? AmbientTimer
---@field next_due_time_ms? integer
---@field last_error? string
---@field playlist_warnings AmbientPlaylistWarning[]
---@field random_seed_initialized boolean
---@field pending_switch? { abs_path: string, rule?: string } A playlist switch requested for the next track boundary.
---@field selectPlaylist fun(self: AmbientSchedule, index: integer, sort_field?: SortField, sort_direction?: SortDirection, expected_playlist?: AmbientPlayList): AmbientResult<nil, AmbientPlayListSelectorError>
---@field playSelectedMusic fun(self: AmbientSchedule, selected_playlist: AmbientPlayList, source_index: integer): AmbientResult<AmbientMusic, AmbientPlayListSelectorError|AmbientScheduleError>
local M = {
    Error                       = Error,
    State                       = State,
    state                       = State.INIT,
    playlists                   = {},
    has_current_position        = false,
    current_music_from_playlist = false,
    total_music_count           = 0,
    playlist_warnings           = {},
    random_seed_initialized     = false,
    pending_switch              = nil,
}

local playNow
local scheduleNext

---@param pattern string
local function emitUserEvent(pattern)
    vim.schedule(function()
        pcall(vim.api.nvim_exec_autocmds, "User", {
            pattern  = pattern,
            modeline = false,
        })
    end)
end

---@param state ScheduleState
local function setState(state)
    M.state = state
    emitUserEvent("AmbientStateChanged")
end

---@param timer_name "interval_timer" | "event_timer"
local function closeTimer(timer_name)
    ---@type AmbientTimer?
    local timer
    if timer_name == "interval_timer" then
        timer = M.interval_timer
    else
        timer = M.event_timer
    end
    if timer ~= nil then
        pcall(function()
            timer:stop()
            if not timer:is_closing() then
                timer:close()
            end
        end)
    end
    if timer_name == "interval_timer" then
        M.interval_timer = nil
    else
        M.event_timer = nil
    end
end

local function closeAllTimers()
    closeTimer("interval_timer")
    closeTimer("event_timer")
    M.next_due_time_ms = nil
end

local function resetToReadyAfterPlaylistSelection()
    closeAllTimers()
    player:shutdown()
    M.current_music               = nil
    M.has_current_position        = false
    M.current_music_from_playlist = false
    M.next_due_time_ms            = nil
    M.last_error                  = nil
    M.pending_switch              = nil
    setState(M.State.READY)
end

---@param err AmbientScheduleError
---@param message? string
---@return AmbientErr<AmbientScheduleError>
local function fail(err, message)
    closeAllTimers()
    M.last_error = message or err
    setState(M.State.ERROR)
    return result.err(err)
end

---@param item AmbientPlayList
---@param direction "current" | "next" | "previous"
---@return AmbientResult<AmbientMusic, AmbientScheduleError>
local function takeMusicFromPlaylist(item, direction)
    if item:isEmpty() then
        return result.err(M.Error.EMPTY_PLAYLIST)
    end

    if direction == "previous" then
        if not M.has_current_position or not item:hasPrev() then
            return result.err(M.Error.NO_PREVIOUS_MUSIC)
        end
        item:prev()
    elseif direction == "next" and M.has_current_position then
        if item:hasNext() then
            item:next()
        elseif item.sort_field == playlist.SortField.random then
            item:sort()
        else
            item:reset()
        end
    end

    local current = item:getCurrent()
    if current == nil then
        item:reset()
        current = item:getCurrent()
    end

    if current == nil then
        return result.err(M.Error.EMPTY_PLAYLIST)
    end

    return result.ok(current)
end

---@return AmbientResult<nil, AmbientScheduleError>
local function startEventTimer()
    closeTimer("event_timer")

    local timer = uv.new_timer()
    if timer == nil then
        return fail(M.Error.TIMER_CREATE_FAILED)
    end

    M.event_timer = timer
    timer:start(500, 500, vim.schedule_wrap(function()
        if M.state ~= M.State.PLAYING then
            return
        end

        local events = player:drainEvents()
        for _, event in ipairs(events) do
            if event.event == "end-file" then
                if event.reason ~= "stop" and event.reason ~= "replaced" then
                    M.current_music = nil

                    if event.reason == "error" then
                        M.last_error = "mpv failed to play current file"
                        scheduleNext(0)
                        return
                    end

                    local mode = M.config.mode
                    if mode == "without_interval_random"
                        or mode == "without_interval_sequential"
                        or mode == "continuous"
                        or mode == "continously"
                    then
                        scheduleNext(0)
                    else
                        local interval = M.config.interval
                        local delay_ms = interval.min_ms
                        if interval.min_ms ~= interval.max_ms then
                            delay_ms = math.random(interval.min_ms, interval.max_ms)
                        end
                        scheduleNext(delay_ms)
                    end
                    return
                end
            elseif event.event == "shutdown" then
                fail(M.Error.PLAYER_ERROR, "mpv was closed")
                return
            end
        end
    end))

    return result.ok(nil)
end

---@param delay_ms integer
---@return AmbientResult<nil, AmbientScheduleError>
scheduleNext = function(delay_ms)
    closeTimer("event_timer")
    closeTimer("interval_timer")

    if M.state == M.State.STOPPED then
        return result.ok(nil)
    end

    if delay_ms <= 0 then
        M.next_due_time_ms = nil
        setState(M.State.NEXT)
        vim.schedule(function()
            if M.state ~= M.State.STOPPED then
                playNow()
            end
        end)
        return result.ok(nil)
    end

    local timer = uv.new_timer()
    if timer == nil then
        return fail(M.Error.TIMER_CREATE_FAILED)
    end

    M.interval_timer   = timer
    M.next_due_time_ms = uv.now() + delay_ms
    setState(M.State.INTERVAL)

    timer:start(delay_ms, 0, vim.schedule_wrap(function()
        closeTimer("interval_timer")
        if M.state ~= M.State.STOPPED then
            playNow()
        end
    end))

    return result.ok(nil)
end

---@param direction "current" | "next" | "previous"
---@return AmbientResult<nil, AmbientScheduleError>
local function playAdjacent(direction)
    local selected = selector:current()
    if not selected.ok then
        return fail(M.Error.EMPTY_PLAYLIST)
    end

    local taken = takeMusicFromPlaylist(selected.value, direction)
    if not taken.ok then
        return result.err(taken.err)
    end

    closeTimer("interval_timer")
    closeTimer("event_timer")
    player:drainEvents()

    local player_error = player:play(taken.value)
    if player_error ~= nil then
        return fail(M.Error.PLAYER_ERROR, player_error)
    end

    M.has_current_position        = true
    M.current_music_from_playlist = true
    M.current_music               = taken.value
    M.next_due_time_ms            = nil
    M.last_error                  = nil
    setState(M.State.PLAYING)
    emitUserEvent("AmbientTrackChanged")

    return startEventTimer()
end

---@return AmbientResult<nil, AmbientScheduleError>
playNow = function()
    local pending = M.pending_switch
    if pending ~= nil then
        M.pending_switch = nil
        local selected = M:selectPlaylistByPath(pending.abs_path)
        if not selected.ok then
            M.last_error = "requested playlist unavailable: " .. tostring(selected.err)
        end
    end

    return playAdjacent("next")
end

---@param config AmbientConfig
---@return AmbientResult<nil, AmbientScheduleError>
function M:setup(config)
    if not self.random_seed_initialized then
        math.randomseed(os.time() + (uv.hrtime() % 1000000))
        math.random()
        self.random_seed_initialized = true
    end
    closeAllTimers()
    player:shutdown()

    self.config                      = config
    self.playlists                   = {}
    self.current_music               = nil
    self.has_current_position        = false
    self.current_music_from_playlist = false
    self.total_music_count           = 0
    self.last_error                  = nil
    self.playlist_warnings           = {}
    selector:reset()
    self.pending_switch = nil

    for _, playlist_config in ipairs(config.playlists or {}) do
        local created = playlist:new(
            playlist_config.abs_path,
            playlist_config.ext,
            playlist_config.recursive_depth,
            playlist_config.sort_field,
            playlist_config.sort_direction
        )

        if not created.ok then
            table.insert(self.playlist_warnings, {
                path  = playlist_config.abs_path,
                error = created.err,
            })
        else
            local added = selector:add(created.value)
            if not added.ok then
                return fail(self.Error.PLAYLIST_SELECTOR_ERROR, tostring(added.err))
            end

            table.insert(self.playlists, created.value)
            self.total_music_count = self.total_music_count + #created.value.musics
        end
    end

    if #self.playlists == 0 and #self.playlist_warnings > 0 then
        local details = {}
        for _, warning in ipairs(self.playlist_warnings) do
            table.insert(details, warning.path .. ": " .. tostring(warning.error))
        end
        return fail(self.Error.PLAYLIST_CONFIG_ERROR, table.concat(details, "; "))
    elseif #self.playlists == 0 or self.total_music_count == 0 then
        return fail(self.Error.EMPTY_PLAYLIST)
    end

    local selector_ready = selector:setup()
    if not selector_ready.ok then
        return fail(self.Error.PLAYLIST_SELECTOR_ERROR, tostring(selector_ready.err))
    end

    player:setup(config)

    setState(self.State.READY)
    return result.ok(nil)
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:start()
    if self.config == nil or #self.playlists == 0 then
        return fail(self.Error.CONFIG_NOT_READY)
    end

    if self.state == self.State.PLAYING or self.state == self.State.INTERVAL or self.state == self.State.NEXT then
        return result.ok(nil)
    end

    if self.state == self.State.PAUSED then
        local player_error = player:resume()
        if player_error ~= nil then
            return fail(self.Error.PLAYER_ERROR, player_error)
        end
        setState(self.State.PLAYING)
        return startEventTimer()
    end

    return playNow()
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:stop()
    closeAllTimers()
    player:shutdown()
    self.current_music               = nil
    self.current_music_from_playlist = false
    self.next_due_time_ms            = nil
    setState(self.State.STOPPED)
    return result.ok(nil)
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:pause()
    if self.state ~= self.State.PLAYING then
        return result.ok(nil)
    end

    local player_error = player:pause()
    if player_error ~= nil then
        return fail(self.Error.PLAYER_ERROR, player_error)
    end

    setState(self.State.PAUSED)
    return result.ok(nil)
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:restart()
    self:stop()
    return self:start()
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:next()
    if self.config == nil or #self.playlists == 0 then
        return fail(self.Error.CONFIG_NOT_READY)
    end

    return playNow()
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:previous()
    if self.config == nil or #self.playlists == 0 then
        return fail(self.Error.CONFIG_NOT_READY)
    end

    return playAdjacent("previous")
end

--- Plays a specific track outside of any playlist (e.g. from `:Ambient play <path>`).
--- The playlist cursor is left untouched, so `next`/`previous` keep working against
--- whatever playlist was selected before this call.
---@param music AmbientMusic
---@return AmbientResult<nil, AmbientScheduleError>
function M:playFile(music)
    closeTimer("interval_timer")
    closeTimer("event_timer")
    player:drainEvents()

    local player_error = player:play(music)
    if player_error ~= nil then
        return fail(self.Error.PLAYER_ERROR, player_error)
    end

    self.current_music               = music
    self.current_music_from_playlist = false
    self.next_due_time_ms            = nil
    self.last_error                  = nil
    setState(self.State.PLAYING)
    emitUserEvent("AmbientTrackChanged")

    return startEventTimer()
end

---@param field SortField
---@param direction SortDirection
---@return boolean
local function isValidSortMethod(field, direction)
    local valid_field     = field == playlist.SortField.name
        or field == playlist.SortField.modify_time
        or field == playlist.SortField.create_time
        or field == playlist.SortField.random
    local valid_direction = direction == playlist.SortDirection.asc
        or direction == playlist.SortDirection.desc
    return valid_field and valid_direction
end

---@param index integer
---@param sort_field? SortField
---@param sort_direction? SortDirection
---@param expected_playlist? AmbientPlayList
---@return AmbientResult<nil, AmbientPlayListSelectorError>
function M:selectPlaylist(index, sort_field, sort_direction, expected_playlist)
    if (sort_field == nil) ~= (sort_direction == nil) then
        return result.err("INVALID_SORT")
    end

    if sort_field ~= nil then
        ---@cast sort_direction SortDirection
        if not isValidSortMethod(sort_field, sort_direction) then
            return result.err("INVALID_SORT")
        end
    end

    if expected_playlist ~= nil then
        local snapshot = selector:snapshot()
        if not snapshot.ok then
            return result.err(snapshot.err)
        end
        if snapshot.value.playlists[index] ~= expected_playlist then
            return result.err("INVALID_INDEX")
        end
    end

    local selected = selector:select(index)
    if not selected.ok then
        return selected
    end

    if sort_field ~= nil then
        ---@cast sort_direction SortDirection
        local current = selector:current()
        if not current.ok then
            return result.err(current.err)
        end
        current.value:setSortMethod(sort_field, sort_direction)
    end

    resetToReadyAfterPlaylistSelection()
    return result.ok(nil)
end

---@param abs_path string
---@return AmbientResult<integer, AmbientPlayListSelectorError|AmbientScheduleError>
local function findPlaylistIndexByPath(abs_path)
    if type(abs_path) ~= "string" or abs_path == "" then
        return result.err(M.Error.PLAYLIST_NOT_FOUND)
    end

    local snapshot = selector:snapshot()
    if not snapshot.ok then
        return result.err(snapshot.err)
    end

    for index, item in ipairs(snapshot.value.playlists) do
        if item.abs_path == abs_path then
            return result.ok(index)
        end
    end

    return result.err(M.Error.PLAYLIST_NOT_FOUND)
end

---Select a playlist by its absolute path.
---@param abs_path string
---@param sort_field? SortField
---@param sort_direction? SortDirection
---@return AmbientResult<nil, AmbientPlayListSelectorError|AmbientScheduleError>
function M:selectPlaylistByPath(abs_path, sort_field, sort_direction)
    local found = findPlaylistIndexByPath(abs_path)
    if not found.ok then
        return result.err(found.err)
    end

    return self:selectPlaylist(found.value, sort_field, sort_direction)
end

---Request a playlist switch according to the requested policy.
---
---* `immediate` while playing: switch and start the target playlist now.
---* `next_track` (or any mode while paused/interval): remember the target and
---  apply it right before the next track starts.
---* `never`: only validate and record, do not touch playback.
---
---When `autoplay` is true and the scheduler is idle (READY/STOPPED), the
---target playlist starts immediately.
---@param abs_path string
---@param opts? { switch?: "immediate"|"next_track"|"never", autoplay?: boolean, rule?: string }
---@return AmbientResult<{ mode: "applied"|"pending"|"recorded" }, AmbientPlayListSelectorError|AmbientScheduleError>
function M:requestPlaylist(abs_path, opts)
    opts = opts or {}

    local mode = opts.switch or "next_track"
    if mode ~= "immediate" and mode ~= "next_track" and mode ~= "never" then
        return result.err(M.Error.INVALID_SWITCH)
    end

    local found = findPlaylistIndexByPath(abs_path)
    if not found.ok then
        return result.err(found.err)
    end

    local snapshot = selector:snapshot()
    if not snapshot.ok then
        return result.err(snapshot.err)
    end

    local target = snapshot.value.playlists[found.value]
    if target == nil or target:isEmpty() then
        return result.err(M.Error.EMPTY_PLAYLIST)
    end

    if mode == "never" then
        return result.ok({ mode = "recorded" })
    end

    if self.state == State.PLAYING and mode == "immediate" then
        local selected = self:selectPlaylistByPath(abs_path)
        if not selected.ok then
            return selected
        end

        local played = playNow()
        if not played.ok then
            return played
        end

        return result.ok({ mode = "applied" })
    end

    local can_start = self.state == State.READY or self.state == State.STOPPED
    if opts.autoplay == true and can_start then
        local selected = self:selectPlaylistByPath(abs_path)
        if not selected.ok then
            return selected
        end

        local started = self:start()
        if not started.ok then
            return started
        end

        return result.ok({ mode = "applied" })
    end

    self.pending_switch = {
        abs_path = abs_path,
        rule     = opts.rule,
    }

    return result.ok({ mode = "pending" })
end

---@return { abs_path: string, rule?: string }?
function M:getPendingSwitch()
    return self.pending_switch
end

function M:clearPendingSwitch()
    self.pending_switch = nil
end

---@return string?
function M:currentPlaylistPath()
    local current = selector:current()
    if not current.ok then
        return nil
    end

    return current.value.abs_path
end

---@param selected_playlist AmbientPlayList
---@param source_index integer
---@return AmbientResult<AmbientMusic, AmbientPlayListSelectorError|AmbientScheduleError>
function M:playSelectedMusic(selected_playlist, source_index)
    local current = selector:current()
    if not current.ok then
        return result.err(current.err)
    end

    if current.value ~= selected_playlist
        or type(source_index) ~= "number"
        or source_index % 1 ~= 0
        or selected_playlist.musics[source_index] == nil then
        return result.err("INVALID_INDEX")
    end

    local cursor = nil
    for position, item_index in ipairs(selected_playlist.sorted_indices) do
        if item_index == source_index then
            cursor = position
            break
        end
    end

    if cursor == nil then
        return result.err("INVALID_INDEX")
    end

    local positioned = selected_playlist:setCursor(cursor)
    if not positioned.ok then
        return result.err("INVALID_INDEX")
    end

    local music  = selected_playlist.musics[source_index]
    local played = playAdjacent("current")
    if not played.ok then
        return result.err(played.err)
    end

    return result.ok(music)
end

---@return AmbientResult<table, AmbientScheduleError>
function M:exportResumeState()
    local selected = selector:current()
    if not selected.ok or self.current_music == nil or not self.current_music_from_playlist then
        return result.err(self.Error.SAVED_TRACK_UNAVAILABLE)
    end

    local current             = selected.value
    local belongs_to_playlist = false
    for _, music in ipairs(current.musics) do
        if music.abs_path == self.current_music.abs_path then
            belongs_to_playlist = true
            break
        end
    end
    if not belongs_to_playlist then
        return result.err(self.Error.SAVED_TRACK_UNAVAILABLE)
    end

    return result.ok({
        playlist_path  = current.abs_path,
        sort_field     = current.sort_field,
        sort_direction = current.sort_direction,
        track_path     = self.current_music.abs_path,
    })
end

---@param snapshot table
---@return AmbientResult<nil, AmbientScheduleError>
function M:restoreResumeState(snapshot)
    local valid_sort = snapshot ~= nil
        and (snapshot.sort_field == playlist.SortField.name
            or snapshot.sort_field == playlist.SortField.modify_time
            or snapshot.sort_field == playlist.SortField.create_time
            or snapshot.sort_field == playlist.SortField.random)
        and (snapshot.sort_direction == playlist.SortDirection.asc
            or snapshot.sort_direction == playlist.SortDirection.desc)
    if type(snapshot) ~= "table"
        or type(snapshot.playlist_path) ~= "string"
        or type(snapshot.track_path) ~= "string"
        or not valid_sort then
        return result.err(self.Error.INVALID_RESUME_STATE)
    end

    local target_config
    for _, configured in ipairs(self.config and self.config.playlists or {}) do
        if configured.abs_path == snapshot.playlist_path then
            target_config = configured
            break
        end
    end
    if target_config == nil then
        return result.err(self.Error.SAVED_PLAYLIST_UNAVAILABLE)
    end

    -- Scan into a fresh object first, so unavailable saved data cannot alter the
    -- running scheduler.
    local refreshed = playlist:new(target_config.abs_path, target_config.ext,
        target_config.recursive_depth, snapshot.sort_field, snapshot.sort_direction)
    if not refreshed.ok then return result.err(self.Error.SAVED_PLAYLIST_UNAVAILABLE) end

    local source_index
    for index, music in ipairs(refreshed.value.musics) do
        if music.abs_path == snapshot.track_path then
            source_index = index
            break
        end
    end
    if source_index == nil then return result.err(self.Error.SAVED_TRACK_UNAVAILABLE) end

    local cursor
    for position, index in ipairs(refreshed.value.sorted_indices) do
        if index == source_index then
            cursor = position
            break
        end
    end
    if cursor == nil then return result.err(self.Error.SAVED_TRACK_UNAVAILABLE) end

    local target_index, target
    for index, item in ipairs(self.playlists) do
        if item.abs_path == snapshot.playlist_path then
            target_index, target = index, item
            break
        end
    end
    if target_index == nil or target == nil then
        return result.err(self.Error.SAVED_PLAYLIST_UNAVAILABLE)
    end

    -- Commit only after every recoverable validation has passed. A random
    -- playlist has been freshly shuffled above, with the saved item repositioned.
    target.musics         = refreshed.value.musics
    target.sorted_indices = refreshed.value.sorted_indices
    target.sort_field     = refreshed.value.sort_field
    target.sort_direction = refreshed.value.sort_direction
    target.cursor         = cursor
    local selected        = selector:select(target_index)
    if not selected.ok then return result.err(self.Error.SAVED_PLAYLIST_UNAVAILABLE) end
    return self:playSelectedMusic(target, source_index)
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:toggleStartStop()
    if self.state == self.State.PLAYING
        or self.state == self.State.PAUSED
        or self.state == self.State.INTERVAL
        or self.state == self.State.NEXT
    then
        return self:stop()
    end

    return self:start()
end

---@return AmbientResult<nil, AmbientScheduleError>
function M:togglePauseResumeOrStartNow()
    if self.state == self.State.PLAYING then
        return self:pause()
    end

    if self.state == self.State.INTERVAL then
        return playNow()
    end

    return self:start()
end

---@return AmbientScheduleStatus
function M:getStatus()
    local next_due_in_ms = nil
    if self.next_due_time_ms ~= nil then
        next_due_in_ms = math.max(0, self.next_due_time_ms - uv.now())
    end

    local current_time_ms              = nil
    local duration_ms                  = nil
    local progress_percentage          = nil
    local current_playlist_name        = nil
    local current_playlist_path        = nil
    local current_playlist_music_count = nil

    local current_playlist = selector:current()
    if current_playlist.ok then
        local playlist_value         = current_playlist.value
        ---@cast playlist_value AmbientPlayList
        current_playlist_name        = playlist_value.name
        current_playlist_path        = playlist_value.abs_path
        current_playlist_music_count = #playlist_value.musics
    end

    if self.state == self.State.PLAYING then
        local playback_progress = player:getProgress()
        if playback_progress ~= nil then
            current_time_ms     = playback_progress.time_ms
            duration_ms         = playback_progress.duration_ms
            progress_percentage = playback_progress.percentage
        end
    end

    return {
        state                        = self.state,
        mode                         = self.config and self.config.mode or nil,
        playlist_count               = #self.playlists,
        total_music_count            = self.total_music_count,
        current_playlist_name        = current_playlist_name,
        current_playlist_path        = current_playlist_path,
        current_playlist_music_count = current_playlist_music_count,
        current_music_name           = self.current_music and self.current_music.name or nil,
        current_music_path           = self.current_music and self.current_music.abs_path or nil,
        current_artist_name          = self.current_music and self.current_music.artist_name or nil,
        current_album_name           = self.current_music and self.current_music.album_name or nil,
        current_cover_pic            = self.current_music and self.current_music.cover_pic or nil,
        current_time_ms              = current_time_ms,
        duration_ms                  = duration_ms,
        progress_percentage          = progress_percentage,
        next_due_in_ms               = next_due_in_ms,
        last_error                   = self.last_error,
        playlist_warnings            = self.playlist_warnings,
    }
end

---@return AmbientResult<AmbientScheduleStatus, AmbientScheduleError>
function M:get()
    return result.ok(self:getStatus())
end

---@return boolean
function M:is_ready()
    return self.config ~= nil and #self.playlists > 0 and self.state ~= self.State.ERROR
end

---@return string?
function M:get_error_message()
    return self.last_error
end

return M
