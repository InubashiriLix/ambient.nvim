local M = {}

local SEARCH_URL         = "https://geocoding-api.open-meteo.com/v1/search"
local DEFAULT_TIMEOUT_MS = 10000
-- `ttl_ms` is legacy naming but the value is milliseconds, like `now`
local DEFAULT_TTL_MS     = 30 * 24 * 60 * 60 * 1000

---@param value string?
---@return string
local function trim(value)
    if type(value) ~= "string" then
        return ""
    end

    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param err string?
---@param fallback string
---@return string
local function shortError(err, fallback)
    local text = (err or ""):gsub("%s+", " ")
    text       = trim(text)

    if text == "" then
        return fallback
    end
    if #text > 160 then
        text = text:sub(1, 157) .. "..."
    end

    return text
end

--- Trim, collapse inner whitespace and lowercase, so "  New   York " == "new york".
---@param city string
---@return string
function M.normalizeKey(city)
    if type(city) ~= "string" then
        return ""
    end

    return trim(trim(city):gsub("%s+", " ")):lower()
end

---@param city string
---@return string
function M.buildUrl(city)
    return SEARCH_URL
        .. "?name="
        .. vim.uri_encode(city, "rfc3986")
        .. "&count=1&language=en&format=json"
end

--- Decode a geocoding payload into the first result.
---@param body string
---@return { ok: boolean, latitude?: number, longitude?: number, name?: string, err?: string }
function M.parse(body)
    if type(body) ~= "string" or body == "" then
        return { ok = false, err = "empty geocoding response" }
    end

    local decoded_ok, decoded = pcall(vim.json.decode, body)
    if not decoded_ok then
        return { ok = false, err = "invalid geocoding JSON: " .. tostring(decoded) }
    end
    if type(decoded) ~= "table" then
        return { ok = false, err = "invalid geocoding JSON: expected an object" }
    end

    local first = type(decoded.results) == "table" and decoded.results[1] or nil
    if type(first) ~= "table" then
        return { ok = false, err = "no geocoding results" }
    end

    local latitude  = tonumber(first.latitude)
    local longitude = tonumber(first.longitude)
    if not latitude or not longitude then
        return { ok = false, err = "geocoding result is missing coordinates" }
    end

    return {
        ok        = true,
        latitude  = latitude,
        longitude = longitude,
        name      = type(first.name) == "string" and first.name or nil,
    }
end

--- Read the cache file. Any problem (missing, unreadable, corrupt) means "no cache".
---@param path string
---@return table<string, table>?
local function readCache(path)
    local file = io.open(path, "r")
    if not file then
        return nil
    end

    local text = file:read("*a")
    file:close()

    if type(text) ~= "string" or text == "" then
        return nil
    end

    local decoded_ok, decoded = pcall(vim.json.decode, text)
    if not decoded_ok or type(decoded) ~= "table" or type(decoded.entries) ~= "table" then
        return nil
    end

    return decoded.entries
end

--- Best effort write: cache I/O must never fail a resolve.
---@param path string
---@param entries table<string, table>
---@return boolean
local function writeCache(path, entries)
    return pcall(function()
        local directory = vim.fn.fnamemodify(path, ":h")
        if type(directory) == "string" and directory ~= "" and directory ~= "." then
            vim.fn.mkdir(directory, "p")
        end

        vim.fn.writefile({ vim.json.encode({ entries = entries }) }, path)
    end)
end

--- Resolve a city name to coordinates, using a small on-disk cache when a
--- `cache_path` is given. A cache hit calls `cb` synchronously.
---@param city string
---@param opts { timeout_ms: integer, http?: function, cache_path?: string, doh_url?: string, now?: integer, ttl_ms?: integer }
---@param cb fun(res: { ok: boolean, latitude?: number, longitude?: number, name?: string, err?: string })
function M.resolve(city, opts, cb)
    if type(cb) ~= "function" then
        return
    end

    opts = opts or {}

    if type(city) ~= "string" or trim(city) == "" then
        cb({ ok = false, err = "city is required" })
        return
    end

    local timeout_ms = tonumber(opts.timeout_ms) or DEFAULT_TIMEOUT_MS
    local ttl_ms     = tonumber(opts.ttl_ms) or DEFAULT_TTL_MS
    local now_ms     = tonumber(opts.now) or (os.time() * 1000)
    local cache_path = type(opts.cache_path) == "string" and opts.cache_path ~= "" and opts.cache_path
        or nil
    local key        = M.normalizeKey(city)

    local entries
    if cache_path then
        entries = readCache(cache_path)

        local entry = entries and entries[key]
        if type(entry) == "table"
            and tonumber(entry.latitude)
            and tonumber(entry.longitude)
            and tonumber(entry.cached_at)
            and (now_ms - entry.cached_at) < ttl_ms
        then
            cb({
                ok        = true,
                latitude  = tonumber(entry.latitude),
                longitude = tonumber(entry.longitude),
                name      = type(entry.name) == "string" and entry.name or nil,
            })
            return
        end
    end

    require("ambient.context.http").get(M.buildUrl(city), {
        timeout_ms = timeout_ms,
        http       = opts.http,
        doh_url    = opts.doh_url,
    }, function(resp)
        if not resp or not resp.ok then
            cb({
                ok  = false,
                err = shortError(resp and resp.err, "geocoding request failed"),
            })
            return
        end

        local parsed = M.parse(resp.body)

        if parsed.ok and cache_path then
            entries         = entries or readCache(cache_path) or {}
            entries[key]    = {
                latitude  = parsed.latitude,
                longitude = parsed.longitude,
                name      = parsed.name,
                cached_at = now_ms,
            }
            writeCache(cache_path, entries)
        end

        cb(parsed)
    end)
end

return M
