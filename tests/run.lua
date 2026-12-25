package.path = table.concat({
    "./lua/?.lua",
    "./lua/?/init.lua",
    "./tests/?.lua",
    "./?/init.lua",
    package.path,
}, ";")

-- Context and weather specs run first: older specs replace the global `vim`
-- table, which breaks any later `require`.
require("tests.context_rules_spec")
require("tests.context_engine_spec")
require("tests.http_spec")
require("tests.weather_provider_spec")
require("tests.auto_provider_spec")
require("tests.qweather_spec")
require("tests.weather_cn_spec")
require("tests.weather_source_spec")
require("tests.schedule_context_spec")
require("tests.player_spec")
require("tests.music_spec")
require("tests.mpv_ipc_spec")
require("tests.track_popup_spec")
require("tests.playlist_selector_spec")
require("tests.selection_spec")
require("tests.schedule_spec")
require("tests.init_spec")
require("tests.testlib").run()
