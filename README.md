# ambient.nvim

<!-- /𝙋𝙍⃟𝙏𝙎/ -->

[中文](./README.zh-CN.md) | [vimdoc](./doc/ambient.txt)

Game-style ambient music for Neovim.

`ambient.nvim` plays local music through `mpv`. It can act like quiet game
background music: play one track, stay silent for a while, then schedule the
next one. It can also run as a lightweight continuous music player inside
Neovim.

## Features

- Local playback through `mpv`.
- Interval or continuous playback.
- Pause and resume the current track.
- Random or sequential track selection.
- Single directory, multiple directories, or explicit playlists.
- Context rules that switch playlists based on weather, local time, and focus state.
- A short-lived corner popup with title, artist, album, and cover art.
- Optional `lualine.nvim` progress component.
- User commands and `:checkhealth ambient`.
- A bonus Sisyphus animation with music.

## Feature Demos

### Playlists

Load music from one directory, multiple directories, or explicit playlists,
then choose the active playlist and its playback sorting method interactively.

<!-- AMBIENT_DEMO_PLAYLISTS -->

<https://github.com/user-attachments/assets/eac41a34-67a3-41bc-9829-b81bedac1b90>

### Track selection and sorting

Choose a display sort order, select a track, or browse from the active
playlist's current playback position.

<!-- AMBIENT_DEMO_TRACK_SELECTION -->

<https://github.com/user-attachments/assets/cdee5e17-bb9c-4316-ac77-94c221d5a0ce>

### Current-track popup

Show the track title, artist, album, and cover art in a short-lived corner
popup, either automatically or on demand.

<!-- AMBIENT_DEMO_TRACK_POPUP -->

<https://github.com/user-attachments/assets/0d403588-c8da-40d8-9ddf-19079b143cf4>

### Statusline progress

Display track title, elapsed time, progress, scrolling text, built-in bar
styles, and runtime show/hide behavior through `lualine.nvim`.

<!-- AMBIENT_DEMO_STATUSLINE_PROGRESS -->

<https://github.com/user-attachments/assets/43689280-f75f-4a6d-8507-93c3feb7331e>

### Commands, completion, status, and notifications

Use the `:Ambient` command tree and its completion, inspect scheduler status,
and receive configurable lifecycle notifications.

<https://github.com/user-attachments/assets/aed74d1e-7a12-4fe2-a9fd-03f5411f18ed>

### Health check

Inspect the `mpv`, optional dependency, and configured music-directory checks
provided by `:checkhealth ambient`.

### Sisyphus

Run the bonus animation and its music with `:Ambient sisyphus`.
This is a bunny egg. Try it yourself pls :)

## Requirements

- Neovim
- `mpv`
- `curl`, for context rules with the weather source
- `ffprobe`, optional, for accurate track duration and progress
- `image.nvim` or `img2txt`, optional, for cover rendering in the track popup
- `lualine.nvim`, optional, for the statusline progress component

## Installation

With lazy.nvim, add a plugin spec such as
`~/.config/nvim/lua/plugins/ambient.lua`:

```lua
---@type AmbientProgressConfig
local progress = {
    enabled = true,
    layout = {
        width = 24, -- fixed width of ambient's statusline text
    },
    track = {
        enabled = true, -- show the current track title
        width = 18, -- max display width for the current track name
        scroll = true,
        scroll_separator = " ",
    },
    bar = {
        enabled = true, -- show the progress bar and percentage
        style = "block",
        width = 6, -- progress body width, excluding bar.left/right
    },
    time = {
        enabled = true,
    },
    refresh = {
        interval_ms = 500,
    },
    component = {
        -- Text frame rendered inside layout.width. This is separate from
        -- bar.left/bar.right, which wrap only the progress bar itself.
        frame = {
            enabled = false,
            left = "",
            right = "",
            padding = " ",
        },
        -- Leave these unset to inherit your lualine global style.
        -- separator = { left = "", right = "" },
        -- padding = { left = 0, right = 0 },
    },
    highlight = {
        default = {
            fg = "#7CA0F1",
            bg = "#1e2032",
            gui = "bold",
        },
        states = {
            playing = {
                fg = "#C2E78D",
                bg = "#1e2032",
                gui = "italic",
            },
            interval = {
                fg = "#7CA0F1",
                bg = "#1e2032",
                gui = "none",
            },
            stopped = {
                fg = "#7CA0F1",
                bg = "#1e2032",
                gui = "none",
            },
            error = {
                fg = "#000000",
                bg = "#f38ba8",
                gui = "bold",
            },
        },
    },
}

---@type AmbientConfig
local opts = {
    music_dirs = {
        "~/Music/ambient", -- change this to your music directory
    },
    mode = "interval_random",
    volume = 80,
    progress = progress,
}

return {
    {
        "InubashiriLix/ambient.nvim",
        name = "ambient.nvim",
        main = "ambient",
        event = "VeryLazy",
        cmd = "Ambient",
        opts = opts,
        config = function(_, opts)
            require("ambient").setup(opts)
        end,
    },
}
```

Set `music_dirs` to real directory paths. Avoid angle-bracket placeholder text
in your config because Neovim treats it as a special filename expansion pattern.

Then start playback:

```vim
:Ambient start
```

## Playback Modes

| Mode                          | Behavior                                                         |
| ----------------------------- | ---------------------------------------------------------------- |
| `interval_random`             | Random tracks with a random quiet interval after each track.     |
| `interval_sequential`         | Sequential tracks with a random quiet interval after each track. |
| `without_interval_random`     | Random continuous playback.                                      |
| `without_interval_sequential` | Sequential continuous playback.                                  |
| `intermittently`              | Alias for `interval_random`.                                     |
| `continuous`                  | Alias for `without_interval_random`.                             |

Interval modes use:

```lua
interval = {
    min_ms = 2 * 60 * 1000,
    max_ms = 8 * 60 * 1000,
}
```

## Context Rules

`ambient.nvim` can switch playlists based on the environment. Three sources are
supported:

- `weather` — current conditions from Open-Meteo (keyless), including the next
  hour of precipitation.
- `time` — local clock windows, weekdays, and night.
- `focus` — the bonus tomato clock phase.

Rules are declarative. Every namespace present in `when` must match (AND).
Inside a namespace every field must match, except `conditions`, which is OR.
Rules are sorted by `priority` (descending) and then by declaration order; the
first match wins.

```lua
require("ambient").setup({
    music_dir = "~/music/ambient",
    context = {
        enable           = true,
        switch           = "next_track", -- immediate | next_track | never
        autoplay         = false,
        respect_manual   = true,
        restore_previous = true,
        settle           = { polls = 2, min_dwell_ms = 10 * 60 * 1000 },
        weather          = {
            -- city is geocoded once and cached, or pass latitude/longitude
            location = { city = "Shanghai" },
            -- Optional: resolve the API host through DoH when your system DNS
            -- poisons it (common for api.open-meteo.com in some networks).
            -- doh_url = {
            --     "https://dns.alidns.com/resolve",
            --     "https://doh.pub/dns-query",
            -- },
        },
        playlists = {
            { name = "rain",  path = "~/music/weather/rain" },
            { name = "storm", path = "~/music/weather/storm" },
            { name = "night", path = "~/music/weather/night" },
        },
        rules = {
            {
                name     = "storm",
                priority = 100,
                playlist = "storm",
                when     = { weather = { conditions = { "thunder", "hail" } } },
            },
            {
                name     = "rain",
                priority = 90,
                playlist = "rain",
                when     = {
                    weather = {
                        conditions           = { "rain", "drizzle" },
                        precipitation_min_mm = 0.2,
                    },
                },
            },
            {
                name     = "rain_incoming",
                priority = 80,
                playlist = "rain",
                when     = { weather = { rain_incoming_within_min = 30 } },
            },
            {
                name     = "night",
                priority = 20,
                playlist = "night",
                when     = { time = { after = "22:00", before = "06:00" } },
            },
        },
    },
})
```

`context.playlists` entries are merged into the normal playlist list; they are
scanned like any other playlist and can be selected manually.

### Rule fields

| Source    | Field                                          | Meaning                                                                                                                  |
| --------- | ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `weather` | `conditions`                                   | OR list: `clear`, `mainly_clear`, `partly_cloudy`, `cloudy`, `overcast`, `fog`, `drizzle`, `rain`, `heavy_rain`, `freezing_rain`, `snow`, `thunder`, `hail`. |
| `weather` | `is_day`                                       | Boolean.                                                                                                                 |
| `weather` | `temperature_min_c` / `temperature_max_c`      | Celsius bounds.                                                                                                          |
| `weather` | `feels_like_min_c` / `feels_like_max_c`        | Apparent temperature bounds.                                                                                             |
| `weather` | `precipitation_min_mm` / `precipitation_max_mm` | Current precipitation bounds.                                                                                           |
| `weather` | `wind_min_kph` / `wind_max_kph`                | Wind bounds.                                                                                                             |
| `weather` | `humidity_min` / `humidity_max`                | Relative humidity bounds.                                                                                                |
| `weather` | `cloud_min` / `cloud_max`                      | Cloud cover bounds.                                                                                                      |
| `weather` | `rain_incoming_within_min`                     | Matches when rain starts within N minutes.                                                                               |
| `time`    | `after` / `before`                             | `HH:MM` window; wraps across midnight.                                                                                   |
| `time`    | `weekdays`                                     | List of ISO weekdays, `1` = Monday … `7` = Sunday.                                                                       |
| `time`    | `night`                                        | Boolean; night is 20:00–05:59.                                                                                           |
| `focus`   | `phase`                                        | `IDLE`, `FOCUS`, `RELAX`, or a list of them.                                                                              |
| `focus`   | `active`                                       | Boolean.                                                                                                                 |

### Switching behavior

| Scheduler state     | `immediate`                          | `next_track`                  | `never`      |
| ------------------- | ------------------------------------ | ----------------------------- | ------------ |
| `PLAYING`           | Switch and start now.                | Apply before the next track.  | Record only. |
| `PAUSED`            | Pending.                             | Pending.                      | Record only. |
| `INTERVAL` / `NEXT` | Pending.                             | Pending.                      | Record only. |
| `READY` / `STOPPED` | Pending, or start now if `autoplay`. | Same.                         | Record only. |

Safety behavior:

- Weather rules need `settle.polls` consecutive matching evaluations, and no
  switch happens within `settle.min_dwell_ms` of the previous one.
- Failed or expired weather requests mark the snapshot `stale`. Stale data never
  creates a new decision, so a network outage cannot flip your playlist.
- Selecting a playlist manually (`:Ambient select playlist`, `:Ambient select
  music`, `:Ambient play`) sets a manual override. The engine keeps recording
  but does not switch again until a different rule starts matching or you run
  `:Ambient context clear`.
- While the focus clock is running, automatic switching is suspended unless the
  rule explicitly targets `focus`.
- When no rule matches anymore, `restore_previous` returns to the playlist that
  was active before the override.

### Context commands

| Command                                                | Action                                                                    |
| ------------------------------------------------------ | ------------------------------------------------------------------------- |
| `:Ambient context`                                     | Show the weather snapshot, active rule, and pending switch.               |
| `:Ambient context on` / `off` / `toggle`               | Enable or disable automatic switching at runtime.                         |
| `:Ambient context refresh`                             | Fetch weather immediately and re-evaluate rules.                          |
| `:Ambient context switch immediate\|next_track\|never` | Change the switch policy for this session.                                |
| `:Ambient context autoplay on\|off`                    | Allow or forbid starting playback when idle.                              |
| `:Ambient context rules`                               | List rules, priorities, and the active one.                               |
| `:Ambient context apply <rule>`                        | Force a rule now, bypassing settle and dwell.                             |
| `:Ambient context clear`                               | Undo the override and return to the previous playlist.                    |
| `:Ambient context test <preset>`                       | Inject a fake snapshot; useful for demos.                                 |
| `:Ambient weather`                                     | Show only the weather part of the context status.                         |
| `:Ambient weather refresh`                             | Same as `context refresh`.                                                |
| `:Ambient weather test <preset>`                       | Presets: `clear`, `night`, `cloudy`, `overcast`, `fog`, `drizzle`, `rain`, `rain_incoming`, `heavy_rain`, `snow`, `thunder`, `hot`, `cold`. |
| `:Ambient weather city <name>`                         | Override the location with a city name for this session.                  |
| `:Ambient weather location <lat> <lon>`                | Override the location with coordinates for this session.                  |

Weather data comes from Open-Meteo, so no API key is required. Requests are made
with `curl` and are fully asynchronous; Neovim never blocks. On mainland
networks where the API hostname is poisoned, point `context.weather.doh_url` at
AliDNS/doh.pub; `provider = "auto"` keeps Open-Meteo first and falls back to
weather_cn only when it cannot connect.

### Weather providers

| Provider | Notes |
| -------- | ----- |
| `auto` | Tries `open_meteo` first, then `weather_cn`. Best default when the network may block the Open-Meteo host: you keep 15-minute precipitation when it works, and still get current conditions when it does not. Set both `location.latitude`/`longitude` and `location.city_code` so either branch can serve. |
| `open_meteo` (default) | Global, keyless, includes 15-minute precipitation (`rain_incoming_within_min`). If your network poisons or blocks `api.open-meteo.com`, set `context.weather.doh_url` (see below). |
| `qweather` | QWeather (和风天气), observed current conditions plus 5-minute precipitation for the next two hours. Requires your own API Host and key (`context.weather.api_host`, `context.weather.key`) and latitude/longitude for the minutely endpoint. Best rain detection in mainland China. |
| `weather_cn` | China Weather (`d1.weather.com.cn`), keyless, domestic and fast. Requires `context.weather.location.city_code`, for example `101020100` for Shanghai. No short-range forecast, so `rain_incoming_within_min` never matches. |

`doh_url` accepts one endpoint or a list. Ambient resolves the API hostname
through DoH, tries every returned A record in parallel, drops addresses that
keep timing out, and caches the result until its TTL expires.

## Commands

| Command                                  | Action                                                                |
| ---------------------------------------- | --------------------------------------------------------------------- |
| `:Ambient start`                         | Start scheduling and playback.                                        |
| `:Ambient stop`                          | Stop scheduling and the current track.                                |
| `:Ambient pause`                         | Pause the current track.                                              |
| `:Ambient next`                          | Play the next track now.                                              |
| `:Ambient previous`                      | Play the previous track in the active playlist.                       |
| `:Ambient resume`                        | Restore and restart the playlist track saved on the last exit.        |
| `:Ambient status`                        | Show the current scheduler status.                                    |
| `:Ambient display`                       | Show the current-track popup again.                                   |
| `:Ambient toggle pause`                  | Pause, resume, or start playback immediately.                         |
| `:Ambient toggle stop`                   | Toggle between active playback/scheduling and stopped.                |
| `:Ambient select playlist`               | Select the active playlist and its playback sorting method.           |
| `:Ambient select music`                  | Choose a display sort, then select and play a track.                  |
| `:Ambient select current-playlist-music` | Select and play from the active playlist's current playback position. |
| `:Ambient progress toggle`               | Show or hide the statusline progress component.                       |
| `:Ambient progress window`               | Toggle the focused playback-progress control window.                  |
| `:Ambient focus`                         | Run one focus/relax cycle with the bundled music.                     |
| `:Ambient sisyphus`                      | Run the bonus Sisyphus animation and music.                           |
| `:Ambient context ...`                   | Environment rules and weather. See [Context Rules](#context-rules).   |
| `:Ambient weather ...`                   | Weather status, refresh, and test presets.                            |

Subcommands support completion at each level. For example, completing after
`:Ambient select` offers all selection commands.

### Playback progress window

Use `:Ambient progress window` or `require("ambient").toggle_progress_window()`
to open a focused bottom playback bar. It displays the current track,
elapsed/total time, percentage, and a live progress bar refreshed every 500 ms.
Press `h`/`l` to seek back/forward five seconds, `j`/`k` for next/previous
track, and `q` or `Esc` to close. The window also closes when it loses focus,
playback stops, or the track changes outside these controls.

### Command Migration

Legacy flat commands such as `:AmbientStart` and `:AmbientSelectMusic` are no
longer registered. Use the corresponding `:Ambient ...` command tree entries
shown above.

The `:AmbientToggle` command and `require("ambient").toggle()` API have been
removed. Replace them with `:Ambient toggle stop` and
`require("ambient").toggle_start_stop()` to preserve the previous start/stop
behavior. Use `:Ambient toggle pause` or
`require("ambient").toggle_pause_resume()` when you want pause/resume behavior.

When multiple playlists are configured, the first non-empty one is active after
setup. `:Ambient select playlist` uses `vim.ui.select()` to choose another
playlist and then its playback sorting method. The current playback or interval
is stopped, and the scheduler returns to `READY` with the selected playlist.

`:Ambient resume` (or `require("ambient").resume()`) explicitly restores the
playlist, sort method, and playlist track saved during the last normal exit.
The track starts again at 0:00. Random playlists are reshuffled while keeping
the saved track current. Setup never resumes automatically; missing, corrupt,
or unavailable saved state reports an Ambient error without starting another song.

`:Ambient select music` first prompts for a display sort order, then prompts for
a track from the active playlist and plays it immediately.

`:Ambient select current-playlist-music` keeps the active playlist in playback
order and moves the selector cursor to the playing track, or to the playlist
cursor when no track is playing. The selected track is played immediately.

## Current-track popup

By default, a non-focusable popup appears in the bottom-right corner for three
seconds whenever the track changes. It shows the title immediately, then
refreshes in place when mpv finishes loading the artist, album, and cover.

```lua
track_popup = {
    enabled = true,
    duration_ms = 3000, -- zero keeps it open until explicitly closed
    position = "bottom_right", -- top_left, top_right, bottom_left, bottom_right
    width = 46,
    height = 9,
    margin = { row = 1, col = 1 },
    border = "rounded",
    title = " 󰎈 Now Playing ",
    cover = {
        enabled = true,
        width = 14,
        backend = "auto", -- auto, image.nvim, ascii, none
    },
}
```

`auto` uses `image.nvim` when available, otherwise tries `img2txt`, then falls
back to a built-in record placeholder. Call
`require("ambient").show_current_track(duration_ms)` or `:Ambient display` to
show it manually.

Before releasing a track's temporary cover, the plugin synchronously emits
`User AmbientTrackWillChange`. It emits `User AmbientTrackChanged` when a new
track starts and `User AmbientTrackInfoUpdated` when its metadata or cover
becomes available.

## Statusline Progress

When `lualine.nvim` is available, `ambient.nvim` registers a component in
`lualine_x`.

To make the component match the rest of your lualine, leave
`progress.component.separator` and `progress.component.padding` unset. Set them
only when ambient should override lualine's global component separators or
padding.

`progress.component.separator` uses lualine's transition separator mechanism.
It may be invisible when both sides have the same background. For a separator
that should always be visible, use `progress.component.frame.left/right`.

```lua
progress = {
    enabled = true,
    layout = {
        width = 42,
    },
    track = {
        enabled = true,
        width = 18,
        scroll = false,
        scroll_separator = "  ",
    },
    bar = {
        enabled = true,
        style = "braille",
        width = 10,
    },
    time = {
        enabled = true,
    },
    refresh = {
        interval_ms = 500,
    },
    component = {
        frame = {
            enabled = false,
            left = "",
            right = "",
            padding = " ",
        },
        -- Stable visible text frame:
        -- frame = { enabled = true, left = "", right = "", padding = " " },
        -- separator = { left = "", right = "" },
        -- padding = { left = 0, right = 0 },
    },
    highlight = {
        default = {
            fg = "#ffffff",
            bg = "#5c7fe5",
            gui = "bold",
        },
        states = {
            playing = { bg = "#5c7fe5" },
            interval = { bg = "#7c6f64" },
            stopped = { bg = "#6c7086" },
            error = { bg = "#f38ba8" },
        },
    },
}
```

Built-in progress styles:

| Style        | Shape                        |
| ------------ | ---------------------------- |
| `braille`    | Sparse, borderless `⠶⠶⠶⠄⠄⠄`  |
| `block`      | Dense, borderless `███░░░`   |
| `line`       | Thin, borderless `━━━───`    |
| `dots`       | Dot-based `●●●○○○`           |
| `squares`    | Square-based `■■■□□□`        |
| `diamonds`   | Diamond-based `◆◆◆◇◇◇`       |
| `pipes`      | Vertical bar `▮▮▮▯▯▯`        |
| `ascii`      | Plain ASCII `[===---]`       |
| `brackets`   | Classic bracketed `[███░░░]` |
| `angle`      | Angle-wrapped `〈━━━───〉`   |
| `powerline`  | Bar wrapper with ``         |
| `separators` | Bar wrapper with ``         |
| `rounded`    | Bar wrapper with `` and `` |
| `slanted`    | Bar wrapper with `` and `` |

Aliases include `default`/`sparse` for `braille`, `blocks`/`dense` for
`block`, `classic`/`old`/`bracket` for `brackets`, `separator`/`segment` for
`separators`, and `bubble`/`round` for `rounded`. Styles only change the
progress bar characters and its own wrapper; `progress.component.frame`
remains an explicit text-frame setting.

If you do not use lualine, you can wire `require("ambient").statusline()` into
your own statusline.

## Configuration Reference

Top-level options:

| Option                                          | Meaning                                                                  |
| ----------------------------------------------- | ------------------------------------------------------------------------ |
| `enable`                                        | Disable the plugin when `false`.                                         |
| `music_dir`                                     | Single music directory used when `music_dirs` and `playlists` are unset. |
| `music_dirs`                                    | List of music directories. Overrides `music_dir`.                        |
| `playlists`                                     | Explicit playlist definitions. Overrides `music_dir` and `music_dirs`.   |
| `extensions`                                    | File extensions scanned in directory playlists.                          |
| `recursive_depth`                               | Directory scan depth.                                                    |
| `mode`                                          | Playback mode. See [Playback Modes](#playback-modes).                    |
| `volume`                                        | `mpv --volume` value, `0` to `100`.                                      |
| `interval.min_ms`                               | Minimum silent interval after a track.                                   |
| `interval.max_ms`                               | Maximum silent interval after a track.                                   |
| `show_notifications`                            | Boolean shorthand for enabling/disabling all notifications.              |
| `show_notification.disable_all`                 | Disable every notification.                                              |
| `show_notification.when_finish_setup`           | Notify after setup finishes.                                             |
| `show_notification.when_show_total_music_count` | Notify with the number of discovered tracks.                             |
| `show_notification.when_start_playing`          | Notify when playback starts.                                             |
| `show_notification.when_toggle_playing_state`   | Notify when playback is toggled.                                         |
| `track_popup.enabled`                           | Show the current-track popup on track changes.                           |
| `track_popup.duration_ms`                       | Popup lifetime in milliseconds; `0` disables auto-close.                 |
| `track_popup.position`                          | Popup corner: `top_left`, `top_right`, `bottom_left`, or `bottom_right`. |
| `track_popup.width` / `height`                  | Preferred popup size in terminal cells.                                  |
| `track_popup.margin.row` / `.col`               | Distance from the selected corner.                                       |
| `track_popup.cover.backend`                     | `auto`, `image.nvim`, `ascii`, or `none`.                                |

Playlist options:

| Option            | Meaning                                            |
| ----------------- | -------------------------------------------------- |
| `abs_path`        | Playlist root directory.                           |
| `ext`             | Extensions for this playlist.                      |
| `recursive_depth` | Scan depth for this playlist.                      |
| `sort_field`      | `name`, `modify_time`, `create_time`, or `random`. |
| `sort_direction`  | `asc` or `desc`.                                   |

Unavailable playlist directories are skipped with a warning when at least one
configured playlist can be loaded. Setup fails when none of them are usable.

Context options:

| Option                                          | Meaning                                                                                   |
| ----------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `context.enable`                                | Enable environment rules.                                                                 |
| `context.switch`                                | Default policy: `immediate`, `next_track`, or `never`.                                    |
| `context.autoplay`                              | Start playback when a rule applies while the scheduler is idle.                           |
| `context.respect_manual`                        | Keep manual playlist choices until conditions change.                                     |
| `context.restore_previous`                      | Return to the previous playlist when no rule matches anymore.                             |
| `context.suspend_during_focus`                  | Suspend automatic switching while the focus clock runs.                                   |
| `context.notify_on_switch`                      | Notify when a rule switches playlists.                                                    |
| `context.tick.interval_ms`                      | Rule re-evaluation interval, at least 5000 ms.                                            |
| `context.settle.polls`                          | Consecutive matching evaluations required for weather rules.                              |
| `context.settle.min_dwell_ms`                   | Minimum time between automatic switches.                                                  |
| `context.weather.enable`                        | Enable the weather source.                                                                |
| `context.weather.provider`                      | `auto`, `open_meteo` (default), `qweather`, or `weather_cn`.                              |
| `context.weather.api_host`                      | QWeather API Host, for example `https://xxxx.re.qweatherapi.com`; required for `qweather`. |
| `context.weather.key`                           | QWeather API key; required for `qweather`. Prefer `os.getenv("QWEATHER_KEY")`.             |
| `context.weather.location.city`                 | City name for Open-Meteo; geocoded once and cached.                                       |
| `context.weather.location.city_code`            | Location id for `weather_cn`/`qweather`, for example `101020100`.                          |
| `context.weather.location.latitude` / `.longitude` | Explicit coordinates. Takes precedence over `city`; both must be set together.         |
| `context.weather.refresh_ms`                    | Weather poll interval, at least 300000 ms (5 minutes).                                    |
| `context.weather.timeout_ms`                    | `curl` request timeout.                                                                   |
| `context.weather.cache_ttl_ms`                  | How long a cached snapshot still counts as fresh.                                         |
| `context.weather.doh_url`                       | Optional DoH endpoint or list of endpoints used to pin the API hostname on poisoned networks. |
| `context.playlists[]`                           | `{ name, path }` definitions merged into the normal playlist list.                        |
| `context.rules[]`                               | `{ name, priority, switch?, autoplay?, playlist, when }` rules.                          |

Progress options:

| Option                               | Meaning                                                                                          |
| ------------------------------------ | ------------------------------------------------------------------------------------------------ |
| `progress.enabled`                   | Show the statusline component after setup.                                                       |
| `progress.layout.width`              | Fixed display width of the ambient component text.                                               |
| `progress.track.enabled`             | Show the current track title.                                                                    |
| `progress.track.width`               | Maximum width reserved for the current track name.                                               |
| `progress.track.scroll`              | Scroll long track names instead of truncating them.                                              |
| `progress.track.scroll_separator`    | Text between repeated track names while scrolling.                                               |
| `progress.bar.enabled`               | Show the progress bar and percentage.                                                            |
| `progress.bar.style`                 | Built-in progress bar preset or alias.                                                           |
| `progress.bar.width`                 | Width of the progress bar body.                                                                  |
| `progress.bar.filled`                | Filled progress character, one display cell.                                                     |
| `progress.bar.empty`                 | Empty progress character, one display cell.                                                      |
| `progress.bar.left`                  | Left wrapper around the progress bar only.                                                       |
| `progress.bar.right`                 | Right wrapper around the progress bar only.                                                      |
| `progress.time.enabled`              | Show elapsed/total time.                                                                         |
| `progress.refresh.interval_ms`       | Statusline refresh interval in milliseconds.                                                     |
| `progress.component.frame.enabled`   | Enable the text frame rendered inside `layout.width`.                                            |
| `progress.component.frame.left`      | Left text frame string.                                                                          |
| `progress.component.frame.right`     | Right text frame string.                                                                         |
| `progress.component.frame.padding`   | Text inserted between the frame and the content.                                                 |
| `progress.component.separator.left`  | Optional lualine left separator override. Omit `separator` to inherit lualine.                   |
| `progress.component.separator.right` | Optional lualine right separator override. Omit `separator` to inherit lualine.                  |
| `progress.component.padding`         | Optional lualine padding override, as a number or `{ left = N, right = N }`.                     |
| `progress.highlight.default.fg`      | Default foreground color.                                                                        |
| `progress.highlight.default.bg`      | Default background color.                                                                        |
| `progress.highlight.default.gui`     | Default font style: `none`, `bold`, `italic`, `underline`, `undercurl`, or `strikethrough`.      |
| `progress.highlight.states`          | Per-state color overrides: `ready`, `playing`, `interval`, `stopped`, `paused`, `next`, `error`. |

## Health Check

```vim
:checkhealth ambient
```

This checks `mpv`, optional `ffprobe`, and configured music directories. When
context rules are enabled it also checks `curl`, the weather location, weather
playlist directories, and the age of the last weather snapshot.

## Documentation

```vim
:help ambient.nvim
:help ambient-commands
:help ambient-config
:help ambient-progress
```

The repository also includes `default_assets/ambient-test.wav` for a quick playback
test.
