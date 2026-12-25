# ambient.nvim

[English](./README.md) | [vimdoc](./doc/ambient.txt)

`ambient.nvim` 是一个给 Neovim 用的游戏式环境音乐插件。

它通过 `mpv` 播放本地音乐。默认目标不是一直播放 BGM，而是像游戏背景音乐一样：播放一首，安静一段时间，然后再播放下一首。也可以切到连续播放模式，把它当成轻量的 Neovim 播放器。

## 功能

- 通过本机 `mpv` 播放音乐。
- 支持间隔播放和连续播放。
- 支持暂停和恢复当前歌曲。
- 支持随机选歌和顺序选歌。
- 支持单目录、多目录、完整播放列表。
- 支持按天气、本地时间和番茄钟状态自动切换歌单的环境规则。
- 提供显示标题、艺术家、专辑和封面的短时角落提示窗。
- 支持 `lualine.nvim` 状态栏进度组件。
- 提供用户命令和 `:checkhealth ambient`。
- 提供带音乐的西西弗斯彩蛋动画。

## 功能演示

### 播放列表

从单个目录、多个目录或完整播放列表加载音乐，并交互式选择当前播放列表及其播放
排序方式。

<!-- AMBIENT_DEMO_PLAYLISTS -->

<https://github.com/user-attachments/assets/eac41a34-67a3-41bc-9829-b81bedac1b90>

### 选歌与排序

选择显示排序方式后选歌，或者从当前播放列表的播放位置开始浏览并播放。

<!-- AMBIENT_DEMO_TRACK_SELECTION -->

<https://github.com/user-attachments/assets/cdee5e17-bb9c-4316-ac77-94c221d5a0ce>

### 当前歌曲提示窗

自动或手动显示短时角落提示窗，其中包含歌曲标题、艺术家、专辑和封面。

<!-- AMBIENT_DEMO_TRACK_POPUP -->

<https://github.com/user-attachments/assets/0d403588-c8da-40d8-9ddf-19079b143cf4>

### 状态栏进度

通过 `lualine.nvim` 显示歌曲标题、时间、播放进度、滚动文本和内置进度条样式，
并支持运行时显示或隐藏。

<!-- AMBIENT_DEMO_STATUSLINE_PROGRESS -->

<https://github.com/user-attachments/assets/43689280-f75f-4a6d-8507-93c3feb7331e>

### 命令、补全、状态与通知

使用带补全的 `:Ambient` 命令树，查看调度器状态，并接收可配置的生命周期通知。

<!-- AMBIENT_DEMO_COMMANDS -->

<https://github.com/user-attachments/assets/aed74d1e-7a12-4fe2-a9fd-03f5411f18ed>

### 健康检查

使用 `:checkhealth ambient` 检查 `mpv`、可选依赖和配置的音乐目录。

### 西西弗斯

使用 `:Ambient sisyphus` 播放彩蛋动画和音乐。这是一个彩蛋, 可以自己去试试喵

## 依赖

- Neovim
- `mpv`
- `curl`，用于环境规则里的天气数据源
- `ffprobe`，可选，用于读取音频时长和进度
- `image.nvim` 或 `img2txt`，可选，用于在歌曲提示窗里渲染封面
- `lualine.nvim`，可选，用于状态栏进度组件

## 安装

lazy.nvim 示例。可以在 `~/.config/nvim/lua/plugins/ambient.lua` 中加入：

```lua
---@type AmbientProgressConfig
local progress = {
    enabled = true,
    layout = {
        width = 42, -- ambient 状态栏文本的固定宽度
    },
    track = {
        enabled = true, -- 显示当前歌曲标题
        width = 18, -- 当前歌曲名的最大显示宽度
        scroll = false,
        scroll_separator = "  ",
    },
    bar = {
        enabled = true, -- 显示进度条和百分比
        style = "braille",
        width = 10, -- 进度条主体宽度，不包含 bar.left/bar.right
    },
    time = {
        enabled = true,
    },
    refresh = {
        interval_ms = 500,
    },
    component = {
        -- 这里是 layout.width 内部的文本外框；
        -- 进度条自己的外框在 bar.left/bar.right。
        frame = {
            enabled = false,
            left = "",
            right = "",
            padding = " ",
        },
        -- 不设置时会继承 lualine 的全局样式。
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

---@type AmbientConfig
local opts = {
    music_dirs = {
        "~/Music/ambient", -- 改成你的音乐目录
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

`music_dirs` 需要写真实目录。不要在配置里保留尖括号占位文本，
因为 Neovim 会把它当成特殊文件名展开。

启动播放：

```vim
:Ambient start
```

## 播放模式

| 模式                          | 行为                                   |
| ----------------------------- | -------------------------------------- |
| `interval_random`             | 随机播放；每首结束后等待随机安静间隔。 |
| `interval_sequential`         | 顺序播放；每首结束后等待随机安静间隔。 |
| `without_interval_random`     | 随机连续播放。                         |
| `without_interval_sequential` | 顺序连续播放。                         |
| `intermittently`              | `interval_random` 的别名。             |
| `continuous`                  | `without_interval_random` 的别名。     |

间隔模式使用：

```lua
interval = {
    min_ms = 2 * 60 * 1000,
    max_ms = 8 * 60 * 1000,
}
```

## 环境规则

`ambient.nvim` 可以根据环境自动切换歌单，支持三类数据源：

- `weather` — Open-Meteo 实时天气（无需 API key），包含未来一小时降水。
- `time` — 本地时间窗口、星期、夜间。
- `focus` — 番茄钟阶段。

规则是声明式的：`when` 中出现的命名空间之间是 AND；命名空间内部每个字段都要匹配，只有 `conditions` 是 OR。规则按 `priority` 从大到小排序，同优先级按配置顺序，第一条命中的生效。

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
            -- 城市名只会解析一次并缓存，也可以直接写 latitude/longitude
            location = { city = "Shanghai" },
            -- 可选：系统 DNS 污染 api.open-meteo.com 时，用 DoH 解析真实 IP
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

`context.playlists` 会自动并入普通歌单列表，扫描方式和其它歌单一致，也可以手动选择。

### 规则字段

| 来源      | 字段                                             | 含义                                                                                                                     |
| --------- | ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------ |
| `weather` | `conditions`                                     | OR 列表：`clear`、`mainly_clear`、`partly_cloudy`、`cloudy`、`overcast`、`fog`、`drizzle`、`rain`、`heavy_rain`、`freezing_rain`、`snow`、`thunder`、`hail`。 |
| `weather` | `is_day`                                         | 布尔值。                                                                                                                 |
| `weather` | `temperature_min_c` / `temperature_max_c`        | 摄氏温度上下限。                                                                                                         |
| `weather` | `feels_like_min_c` / `feels_like_max_c`          | 体感温度上下限。                                                                                                         |
| `weather` | `precipitation_min_mm` / `precipitation_max_mm`  | 当前降水量上下限。                                                                                                       |
| `weather` | `wind_min_kph` / `wind_max_kph`                  | 风速上下限。                                                                                                             |
| `weather` | `humidity_min` / `humidity_max`                  | 湿度上下限。                                                                                                             |
| `weather` | `cloud_min` / `cloud_max`                        | 云量上下限。                                                                                                             |
| `weather` | `rain_incoming_within_min`                       | N 分钟内要开始下雨时命中。                                                                                               |
| `time`    | `after` / `before`                               | `HH:MM` 时间窗口，支持跨午夜。                                                                                           |
| `time`    | `weekdays`                                       | ISO 星期列表，`1` = 周一 … `7` = 周日。                                                                                  |
| `time`    | `night`                                          | 布尔值，夜间定义为 20:00–05:59。                                                                                         |
| `focus`   | `phase`                                          | `IDLE`、`FOCUS`、`RELAX`，或它们的列表。                                                                                 |
| `focus`   | `active`                                         | 布尔值。                                                                                                                 |

### 切换行为

| 调度器状态          | `immediate`                | `next_track`         | `never`    |
| ------------------- | -------------------------- | -------------------- | ---------- |
| `PLAYING`           | 立刻切换并开始播放。       | 下一首开始前应用。   | 仅记录。   |
| `PAUSED`            | 挂起。                     | 挂起。               | 仅记录。   |
| `INTERVAL` / `NEXT` | 挂起。                     | 挂起。               | 仅记录。   |
| `READY` / `STOPPED` | 挂起；`autoplay` 为真则起播。 | 同上。             | 仅记录。   |

安全策略：

- 天气规则需要连续 `settle.polls` 次匹配，且两次自动切换之间至少间隔 `settle.min_dwell_ms`。
- 天气请求失败或过期会把快照标记为 `stale`。`stale` 数据不会产生新的决策，所以断网不会把歌单切来切去。
- 手动选择歌单（`:Ambient select playlist`、`:Ambient select music`、`:Ambient play`）会进入手动覆盖；引擎继续记录，但直到另一条规则开始命中或执行 `:Ambient context clear` 才再次切换。
- 番茄钟运行期间暂停自动切换，除非规则显式针对 `focus`。
- 没有规则命中时，`restore_previous` 会回到覆盖前的歌单。

### 环境命令

| 命令                                                     | 作用                                                     |
| -------------------------------------------------------- | -------------------------------------------------------- |
| `:Ambient context`                                       | 查看天气快照、生效规则和待切换歌单。                     |
| `:Ambient context on` / `off` / `toggle`                 | 运行时开启/关闭自动切换。                                |
| `:Ambient context refresh`                               | 立即抓天气并重新评估规则。                               |
| `:Ambient context switch immediate\|next_track\|never`   | 修改当前会话的切换策略。                                 |
| `:Ambient context autoplay on\|off`                      | 允许/禁止空闲时自动开始播放。                            |
| `:Ambient context rules`                                 | 列出规则、优先级和当前生效项。                           |
| `:Ambient context apply <rule>`                          | 立即强制应用某条规则，跳过稳定判定和驻留。               |
| `:Ambient context clear`                                 | 撤销覆盖并回到之前的歌单。                               |
| `:Ambient context test <preset>`                         | 注入假快照，适合演示。                                   |
| `:Ambient weather`                                       | 只查看天气状态。                                         |
| `:Ambient weather refresh`                               | 等价于 `context refresh`。                               |
| `:Ambient weather test <preset>`                         | 预设：`clear`、`night`、`cloudy`、`overcast`、`fog`、`drizzle`、`rain`、`rain_incoming`、`heavy_rain`、`snow`、`thunder`、`hot`、`cold`。 |
| `:Ambient weather city <name>`                           | 当前会话内改用城市名定位。                               |
| `:Ambient weather location <lat> <lon>`                  | 当前会话内改用经纬度定位。                               |

天气数据默认来自 Open-Meteo，不需要 API key。如果所在网络污染或封锁 `api.open-meteo.com`，可以配置 `context.weather.doh_url`（建议同时填阿里 DNS `https://dns.alidns.com/resolve` 和腾讯 `https://doh.pub/dns-query`）；ambient 会并发试完所有 A 记录、淘汰持续超时的地址并缓存结果。

国内网络建议用 `provider = "auto"`：优先 Open-Meteo（有 15 分钟降水，`rain_incoming_within_min` 可命中），连不上时自动回退到 `weather_cn`（`d1.weather.com.cn`，只有实况）。同时填 `location.latitude`/`longitude` 和 `location.city_code`，两条路都能走。`weather_cn` 单独使用没有短临降水。

如果要用和风天气：在控制台拿到 **API Host** 和 **key** 后设置 `provider = "qweather"`、`api_host`、`key`。和风提供实况 + 未来两小时 5 分钟降水，`rain_incoming_within_min` 可用；**分钟级接口必须填经纬度**（用 `经度,纬度`），只填 `city_code` 也能取实况，但不会有短临降水。

## 命令

| 命令                                     | 作用                                     |
| ---------------------------------------- | ---------------------------------------- |
| `:Ambient start`                         | 开始调度并播放。                         |
| `:Ambient stop`                          | 停止调度，并停止当前歌曲。               |
| `:Ambient pause`                         | 暂停当前歌曲。                           |
| `:Ambient next`                          | 立刻播放下一首。                         |
| `:Ambient previous`                      | 播放当前列表中的上一首。                 |
| `:Ambient resume`                        | 恢复上次退出时保存的列表曲目并从头播放。 |
| `:Ambient status`                        | 显示当前状态。                           |
| `:Ambient display`                       | 再次显示当前歌曲提示窗。                 |
| `:Ambient toggle pause`                  | 暂停、恢复，或立即开始播放。             |
| `:Ambient toggle stop`                   | 在播放/等待和停止之间切换。              |
| `:Ambient select playlist`               | 选择当前播放列表及其播放排序方式。       |
| `:Ambient select music`                  | 先选择显示排序，再选择并播放歌曲。       |
| `:Ambient select current-playlist-music` | 从当前播放位置选择并播放歌曲。           |
| `:Ambient progress toggle`               | 显示或隐藏状态栏进度组件。               |
| `:Ambient progress window`               | 切换可聚焦的播放进度控制浮窗。           |
| `:Ambient focus`                         | 使用内置音乐进行一次专注休息周期。       |
| `:Ambient sisyphus`                      | 播放西西弗斯彩蛋动画和音乐。             |
| `:Ambient context ...`                   | 环境规则与天气，见[环境规则](#环境规则)。 |
| `:Ambient weather ...`                   | 天气状态、刷新和测试预设。               |

每一级子命令都支持补全。例如，在 `:Ambient select` 后触发补全会列出所有选择
命令。

### 播放进度浮窗

使用 `:Ambient progress window` 或 `require("ambient").toggle_progress_window()`
打开底部的可聚焦横向播放控制条。它显示当前歌曲、已播放/总时长、百分比和每 500 ms
刷新的实时进度条。按 `h`/`l` 后退/前进五秒，`j`/`k` 下一首/上一首，`q` 或 `Esc`
关闭。失去焦点、播放停止或通过窗口外方式切歌时，浮窗也会自动关闭。

### 命令迁移

`:AmbientStart`、`:AmbientSelectMusic` 等旧平铺命令不再注册，请改用上表对应的
`:Ambient ...` 树状命令。

`:AmbientToggle` 命令和 `require("ambient").toggle()` API 已移除。要保留原有的
开始/停止行为，请分别改用 `:Ambient toggle stop` 和
`require("ambient").toggle_start_stop()`；需要暂停/恢复时，请使用
`:Ambient toggle pause` 或 `require("ambient").toggle_pause_resume()`。

配置多个播放列表时，setup 后默认选择第一个非空列表。`:Ambient select playlist`
通过 `vim.ui.select()` 依次选择播放列表及其播放排序方式；当前播放或等待会停止，
调度器使用新列表回到 `READY` 状态。

`:Ambient resume`（或 `require("ambient").resume()`）会显式恢复上次正常退出时
保存的播放列表、排序方式和列表曲目，并从 0:00 重新播放。随机排序会重新洗牌，
但保存的曲目仍为当前曲目。setup 不会自动恢复；没有状态、状态损坏、列表或曲目
不可用时只会报告 Ambient 错误，不会改为播放其他歌曲。

`:Ambient select music` 会先选择列表的显示排序方式，再从当前播放列表选择歌曲并
立刻播放。

`:Ambient select current-playlist-music` 会保持当前播放列表的实际顺序不变，并把
选择器光标移动到正在播放的歌曲；没有歌曲正在播放时则移动到播放列表光标所指
的下一首。选中的歌曲会立刻播放。

## 当前歌曲提示窗

默认情况下，每次切歌都会在右下角显示一个不抢焦点的提示窗，三秒后自动关闭。
标题会立即出现；mpv 读完 artist、album 和 cover 后，提示窗会原位刷新。

```lua
track_popup = {
    enabled = true,
    duration_ms = 3000, -- 设为 0 时持续显示，直到主动关闭
    position = "bottom_right", -- top_left、top_right、bottom_left、bottom_right
    width = 46,
    height = 9,
    margin = { row = 1, col = 1 },
    border = "rounded",
    title = " 󰎈 Now Playing ",
    cover = {
        enabled = true,
        width = 14,
        backend = "auto", -- auto、image.nvim、ascii、none
    },
}
```

`auto` 会优先使用已安装的 `image.nvim`；不可用时尝试 `img2txt` 字符画；
仍不可用则显示内置唱片占位图。可以调用
`require("ambient").show_current_track(duration_ms)` 或执行
`:Ambient display` 手动显示。

旧歌曲的临时封面释放前会同步触发 `User AmbientTrackWillChange`；新歌曲开始播放时
会触发 `User AmbientTrackChanged`；元数据或封面准备好时会触发
`User AmbientTrackInfoUpdated`。

## 状态栏进度

如果安装了 `lualine.nvim`，`ambient.nvim` 会把播放进度注册到 `lualine_x`。
如果希望它和其它 lualine 组件保持一致，保留
`progress.component.separator` 和 `progress.component.padding` 为空即可；
只有想给 ambient 单独覆盖分隔符或 padding 时才需要设置它们。

`progress.component.separator` 走的是 lualine 的 transition separator 机制；
两侧背景色相同时可能不可见。需要稳定可见的分隔字符时，用
`progress.component.frame.left/right`。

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
        -- 稳定可见的文本边框：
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

内置进度样式：

| 样式         | 形态                      |
| ------------ | ------------------------- |
| `braille`    | 稀疏、无边框              |
| `block`      | 旧版块状进度条            |
| `line`       | 细线进度条                |
| `dots`       | 圆点进度条                |
| `squares`    | 方块进度条                |
| `diamonds`   | 菱形进度条                |
| `pipes`      | 竖条进度条                |
| `ascii`      | ASCII 方括号进度条        |
| `brackets`   | 经典方括号块状进度条      |
| `angle`      | 尖括号细线进度条          |
| `powerline`  | 使用 `` 的进度条外框     |
| `separators` | 使用 `` 的进度条外框     |
| `rounded`    | 使用 ``/`` 的进度条外框 |
| `slanted`    | 使用 ``/`` 的进度条外框 |

别名包括：`default`/`sparse` -> `braille`，`blocks`/`dense` -> `block`，
`classic`/`old`/`bracket` -> `brackets`，`separator`/`segment` -> `separators`，
`bubble`/`round` -> `rounded`。样式只改变进度条字符和进度条自己的外框；
整个 statusline component 的文本外框由 `progress.component.frame` 显式配置。

没有使用 lualine 时，也可以把 `require("ambient").statusline()` 接入自己的 statusline。

## 配置参考

顶层选项：

| 选项                                            | 含义                                                       |
| ----------------------------------------------- | ---------------------------------------------------------- |
| `enable`                                        | 为 `false` 时禁用插件。                                    |
| `music_dir`                                     | 单个音乐目录；未设置 `music_dirs` 和 `playlists` 时使用。  |
| `music_dirs`                                    | 多个音乐目录；会覆盖 `music_dir`。                         |
| `playlists`                                     | 显式播放列表；会覆盖 `music_dir` 和 `music_dirs`。         |
| `extensions`                                    | 扫描目录时使用的文件扩展名。                               |
| `recursive_depth`                               | 目录扫描深度。                                             |
| `mode`                                          | 播放模式，见“播放模式”。                                   |
| `volume`                                        | `mpv --volume`，范围 `0` 到 `100`。                        |
| `interval.min_ms`                               | 每首歌结束后的最短安静间隔。                               |
| `interval.max_ms`                               | 每首歌结束后的最长安静间隔。                               |
| `show_notifications`                            | 开关所有通知的简写。                                       |
| `show_notification.disable_all`                 | 禁用所有通知。                                             |
| `show_notification.when_finish_setup`           | setup 完成后通知。                                         |
| `show_notification.when_show_total_music_count` | 显示扫描到的曲目数量。                                     |
| `show_notification.when_start_playing`          | 开始播放时通知。                                           |
| `show_notification.when_toggle_playing_state`   | 切换播放状态时通知。                                       |
| `track_popup.enabled`                           | 切歌时是否显示当前歌曲提示窗。                             |
| `track_popup.duration_ms`                       | 显示时长（毫秒）；`0` 表示不自动关闭。                     |
| `track_popup.position`                          | `top_left`、`top_right`、`bottom_left` 或 `bottom_right`。 |
| `track_popup.width` / `height`                  | 浮窗期望宽高，单位为终端单元格。                           |
| `track_popup.margin.row` / `.col`               | 浮窗距所选角落的间距。                                     |
| `track_popup.cover.backend`                     | `auto`、`image.nvim`、`ascii` 或 `none`。                  |

播放列表选项：

| 选项              | 含义                                               |
| ----------------- | -------------------------------------------------- |
| `abs_path`        | 播放列表根目录。                                   |
| `ext`             | 当前播放列表的扩展名。                             |
| `recursive_depth` | 当前播放列表的扫描深度。                           |
| `sort_field`      | `name`、`modify_time`、`create_time` 或 `random`。 |
| `sort_direction`  | `asc` 或 `desc`。                                  |

只要至少有一个播放列表可用，不存在的播放列表目录会被跳过并给出警告；
所有配置目录都不可用时，setup 才会失败。

环境规则选项：

| 选项                                             | 含义                                                                         |
| ------------------------------------------------ | ---------------------------------------------------------------------------- |
| `context.enable`                                 | 启用环境规则。                                                               |
| `context.switch`                                 | 默认切换策略：`immediate`、`next_track` 或 `never`。                         |
| `context.autoplay`                               | 调度器空闲时，规则命中是否自动开始播放。                                     |
| `context.respect_manual`                         | 手动选择歌单后，直到条件变化前不自动切换。                                   |
| `context.restore_previous`                       | 没有规则命中时回到覆盖前的歌单。                                             |
| `context.suspend_during_focus`                   | 番茄钟运行期间暂停自动切换。                                                 |
| `context.notify_on_switch`                       | 规则切换歌单时通知。                                                         |
| `context.tick.interval_ms`                       | 规则重评估周期，至少 5000 毫秒。                                             |
| `context.settle.polls`                           | 天气规则需要的连续匹配次数。                                                 |
| `context.settle.min_dwell_ms`                    | 两次自动切换之间的最短间隔。                                                 |
| `context.weather.enable`                         | 启用天气数据源。                                                             |
| `context.weather.provider`                       | `auto`、`open_meteo`（默认）、`qweather` 或 `weather_cn`。                    |
| `context.weather.api_host`                       | 和风天气 API Host，例如 `https://xxxx.re.qweatherapi.com`；`qweather` 必填。  |
| `context.weather.key`                            | 和风天气 API key；`qweather` 必填，建议用 `os.getenv("QWEATHER_KEY")`。       |
| `context.weather.location.city`                  | Open-Meteo 使用的城市名，解析一次后缓存。                                    |
| `context.weather.location.city_code`             | `weather_cn`/`qweather` 使用的城市代码，例如上海是 `101020100`。             |
| `context.weather.location.latitude` / `.longitude` | 显式经纬度，优先于城市名；必须成对设置。                                   |
| `context.weather.refresh_ms`                     | 天气轮询周期，至少 300000 毫秒（5 分钟）。                                   |
| `context.weather.timeout_ms`                     | `curl` 请求超时。                                                            |
| `context.weather.cache_ttl_ms`                   | 磁盘缓存仍算新鲜的有效期。                                                   |
| `context.weather.doh_url`                        | 可选 DoH 地址或地址列表，用于 DNS 被污染时解析 API 真实 IP。                 |
| `context.playlists[]`                            | `{ name, path }`，会自动并入普通歌单列表。                                   |
| `context.rules[]`                                | `{ name, priority, switch?, autoplay?, playlist, when }` 规则。              |

进度组件选项：

| 选项                                 | 含义                                                                                   |
| ------------------------------------ | -------------------------------------------------------------------------------------- |
| `progress.enabled`                   | setup 后是否显示状态栏组件。                                                           |
| `progress.layout.width`              | ambient 组件文本的固定显示宽度。                                                       |
| `progress.track.enabled`             | 是否显示当前歌曲标题。                                                                 |
| `progress.track.width`               | 当前歌曲名最多占用的宽度。                                                             |
| `progress.track.scroll`              | 歌曲名过长时是否滚动显示。                                                             |
| `progress.track.scroll_separator`    | 滚动时重复歌曲名之间的分隔文本。                                                       |
| `progress.bar.enabled`               | 是否显示进度条和百分比。                                                               |
| `progress.bar.style`                 | 内置进度条样式或别名。                                                                 |
| `progress.bar.width`                 | 进度条主体宽度。                                                                       |
| `progress.bar.filled`                | 已播放部分字符，必须占一个显示单元。                                                   |
| `progress.bar.empty`                 | 未播放部分字符，必须占一个显示单元。                                                   |
| `progress.bar.left`                  | 只包裹进度条的左侧字符。                                                               |
| `progress.bar.right`                 | 只包裹进度条的右侧字符。                                                               |
| `progress.time.enabled`              | 是否显示已播放/总时长。                                                                |
| `progress.refresh.interval_ms`       | 状态栏刷新间隔，单位毫秒。                                                             |
| `progress.component.frame.enabled`   | 是否启用渲染在 `layout.width` 内部的文本外框。                                         |
| `progress.component.frame.left`      | 文本外框左侧字符串。                                                                   |
| `progress.component.frame.right`     | 文本外框右侧字符串。                                                                   |
| `progress.component.frame.padding`   | 文本外框和内容之间的填充。                                                             |
| `progress.component.separator.left`  | 当前 lualine 组件的左侧分隔符覆盖项；不设置 `separator` 则继承 lualine。               |
| `progress.component.separator.right` | 当前 lualine 组件的右侧分隔符覆盖项；不设置 `separator` 则继承 lualine。               |
| `progress.component.padding`         | 当前 lualine 组件的 padding 覆盖项，可为数字或 `{ left = N, right = N }`。             |
| `progress.highlight.default.fg`      | 默认前景色。                                                                           |
| `progress.highlight.default.bg`      | 默认背景色。                                                                           |
| `progress.highlight.default.gui`     | 默认字体样式：`none`、`bold`、`italic`、`underline`、`undercurl` 或 `strikethrough`。  |
| `progress.highlight.states`          | 各状态颜色覆盖：`ready`、`playing`、`interval`、`stopped`、`paused`、`next`、`error`。 |

## 检查

```vim
:checkhealth ambient
```

它会检查 `mpv`、可选的 `ffprobe`，以及配置的音乐目录。启用环境规则后，还会检查 `curl`、天气定位、天气歌单目录，以及最近一次天气快照的时间。

## 文档

```vim
:help ambient.nvim
:help ambient-commands
:help ambient-config
:help ambient-progress
```

仓库内也带了 `default_assets/ambient-test.wav`，可以用来快速测试播放和状态栏进度。
