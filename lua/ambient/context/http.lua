local M = {}

---@class AmbientHttpResponse
---@field ok boolean
---@field status? integer
---@field body? string
---@field err? string

---@class AmbientHttpResolved
---@field addresses string[]
---@field ttl integer

---@type table<string, { addresses: string[], expires_at: integer }>
local dns_cache = {}

---@param value string?
---@return string
local function trim(value)
    if type(value) ~= "string" then
        return ""
    end

    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param lines string[]?
---@return string
local function joinLines(lines)
    if type(lines) ~= "table" or #lines == 0 then
        return ""
    end

    -- jobstart hands us one entry per line plus a trailing empty entry
    return (table.concat(lines, "\n"):gsub("\n$", ""))
end

---Hostname of an http(s) URL.
---@param url string
---@return string?
function M.hostOf(url)
    if type(url) ~= "string" then
        return nil
    end

    local host = url:match("^https?://([^/:%?#]+)")
    if host == nil or host == "" then
        return nil
    end

    return host
end

---Build a DoH query URL for an A record.
---@param doh_url string
---@param host string
---@return string
function M.dohUrl(doh_url, host)
    local separator = doh_url:find("?", 1, true) ~= nil and "&" or "?"

    return doh_url .. separator .. "name=" .. host .. "&type=A"
end

---Extract every IPv4 address from a DoH JSON response.
---Supports the AliDNS/doh.pub/dns-google `Answer` shape.
---@param body string?
---@return AmbientHttpResolved?
function M.addresses(body)
    if type(body) ~= "string" or body == "" then
        return nil
    end

    local ok, decoded = pcall(vim.json.decode, body)
    if not ok or type(decoded) ~= "table" then
        return nil
    end

    local addresses = {}
    local ttl       = nil

    for _, answer in ipairs(decoded.Answer or {}) do
        if type(answer) == "table"
            and tonumber(answer.type) == 1
            and type(answer.data) == "string"
            and answer.data:match("^%d+%.%d+%.%d+%.%d+$") ~= nil
        then
            table.insert(addresses, answer.data)

            local answer_ttl = tonumber(answer.TTL)
            if answer_ttl ~= nil and (ttl == nil or answer_ttl < ttl) then
                ttl = answer_ttl
            end
        end
    end

    if #addresses == 0 then
        return nil
    end

    ttl = math.max(60, math.min(ttl or 600, 3600))

    return { addresses = addresses, ttl = ttl }
end

---Backward compatible helper: first IPv4 address only.
---@param body string?
---@return string?
function M.firstAddress(body)
    local resolved = M.addresses(body)
    if resolved == nil then
        return nil
    end

    return resolved.addresses[1]
end

---@param url string
---@param timeout_ms integer
---@param resolve? string `host:port:address` passed to curl --resolve.
---@param headers? string[] Extra `Name: value` headers.
---@param compressed? boolean Ask curl to decode gzip/deflate responses.
---@return string[]
function M.buildArgv(url, timeout_ms, resolve, headers, compressed)
    local seconds = tostring(math.max(1, math.ceil(timeout_ms / 1000)))

    -- argv only, never a shell string: the url may contain anything
    local argv = { "curl", "-fsS", "--max-time", seconds }

    if type(headers) == "table" then
        for _, header in ipairs(headers) do
            if type(header) == "string" and header ~= "" then
                table.insert(argv, "-H")
                table.insert(argv, header)
            end
        end
    end

    if type(resolve) == "string" and resolve ~= "" then
        table.insert(argv, "--resolve")
        table.insert(argv, resolve)
    end

    if compressed == true then
        table.insert(argv, "--compressed")
    end

    table.insert(argv, url)

    return argv
end

---@param doh_url string|string[]?
---@return string[]
local function dohEndpoints(doh_url)
    if type(doh_url) == "string" and doh_url ~= "" then
        return { doh_url }
    end

    local endpoints = {}
    if type(doh_url) == "table" then
        for _, item in ipairs(doh_url) do
            if type(item) == "string" and item ~= "" then
                table.insert(endpoints, item)
            end
        end
    end

    return endpoints
end

function M.clearDnsCache()
    dns_cache = {}
end

---@param host string
---@param opts { timeout_ms: integer, http?: function, doh_url?: string|string[], headers?: string[] }
---@param cb fun(resolved: AmbientHttpResolved?)
function M.resolve(host, opts, cb)
    local cached = dns_cache[host]
    local now    = os.time()

    if cached ~= nil and cached.expires_at > now then
        cb({ addresses = cached.addresses, ttl = cached.expires_at - now })
        return
    end

    local endpoints = dohEndpoints(opts.doh_url)
    if #endpoints == 0 then
        cb(nil)
        return
    end

    local index = 1

    local function attempt()
        local endpoint = endpoints[index]
        if endpoint == nil then
            cb(nil)
            return
        end

        M.get(M.dohUrl(endpoint, host), {
            timeout_ms   = opts.timeout_ms,
            http         = opts.http,
            _doh_attempt = true,
        }, function(resp)
            local resolved = resp.ok and M.addresses(resp.body) or nil
            if resolved ~= nil then
                dns_cache[host] = {
                    addresses  = resolved.addresses,
                    failures   = {},
                    expires_at = now + resolved.ttl,
                }
                cb(resolved)
                return
            end

            index = index + 1
            attempt()
        end)
    end

    attempt()
end

--- Async GET. The callback is always called exactly once and always from
--- `vim.schedule`, so it is safe to touch the buffer/UI from it.
---
--- When `opts.doh_url` is set, the hostname is resolved through DNS-over-HTTPS
--- (one or more endpoints), every returned A record is tried in parallel, and
--- the first successful response wins. This keeps the plugin working on
--- networks whose system resolver poisons the API host.
---@param url string
---@param opts {
---     timeout_ms: integer,
---     http?: fun(url: string, opts: table, cb: fun(resp: AmbientHttpResponse)),
---     resolve?: string,
---     headers?: string[],
---     doh_url?: string|string[],
---     _doh_attempt?: boolean,
--- }
---@param cb fun(resp: AmbientHttpResponse)
function M.get(url, opts, cb)
    if type(cb) ~= "function" then
        return
    end

    opts = opts or {}

    local timeout_ms = tonumber(opts.timeout_ms) or 10000
    local resolve    = opts.resolve

    if resolve == nil
        and opts._doh_attempt ~= true
        and type(opts.doh_url) ~= "nil"
    then
        local host = M.hostOf(url)
        if host ~= nil then
            M.resolve(host, {
                timeout_ms = timeout_ms,
                http       = opts.http,
                headers    = opts.headers,
                doh_url    = opts.doh_url,
            }, function(resolved)
                if resolved == nil or #resolved.addresses == 0 then
                    M.get(url, {
                        timeout_ms   = timeout_ms,
                        http         = opts.http,
                        headers      = opts.headers,
                        compressed   = opts.compressed,
                        _doh_attempt = true,
                    }, cb)
                    return
                end

                local pending  = #resolved.addresses
                local finished = false

                for _, address in ipairs(resolved.addresses) do
                    M.get(url, {
                        timeout_ms   = timeout_ms,
                        http         = opts.http,
                        headers      = opts.headers,
                        compressed   = opts.compressed,
                        resolve      = host .. ":443:" .. address,
                        _doh_attempt = true,
                    }, function(resp)
                        if finished then
                            return
                        end

                        local entry = dns_cache[host]

                        if resp.ok then
                            finished = true

                            if entry ~= nil then
                                entry.failures[address] = 0

                                local reordered = { address }
                                for _, item in ipairs(entry.addresses) do
                                    if item ~= address then
                                        table.insert(reordered, item)
                                    end
                                end
                                entry.addresses = reordered
                            end

                            cb(resp)
                            return
                        end

                        if entry ~= nil then
                            entry.failures[address] = (entry.failures[address] or 0) + 1

                            -- Drop addresses that keep timing out so the next
                            -- poll does not pay for them again.
                            if entry.failures[address] >= 2 and #entry.addresses > 1 then
                                local remaining = {}
                                for _, item in ipairs(entry.addresses) do
                                    if item ~= address then
                                        table.insert(remaining, item)
                                    end
                                end
                                entry.addresses = remaining
                            end
                        end

                        pending = pending - 1
                        if pending == 0 then
                            finished = true
                            -- Every pinned address failed: fall back to the
                            -- system resolver as a last resort.
                            M.get(url, {
                                timeout_ms   = timeout_ms,
                                http         = opts.http,
                                headers      = opts.headers,
                                compressed   = opts.compressed,
                                _doh_attempt = true,
                            }, cb)
                        end
                    end)
                end
            end)
            return
        end
    end

    local done = false

    ---@param resp AmbientHttpResponse
    local function finish(resp)
        if done then
            return
        end
        done = true

        vim.schedule(function()
            cb(resp)
        end)
    end

    if type(url) ~= "string" or url == "" then
        finish({ ok = false, err = "url is required" })
        return
    end

    local http_opts = {
        timeout_ms = timeout_ms,
        resolve    = resolve,
        headers    = opts.headers,
        compressed = opts.compressed,
    }

    -- injected transport, used by tests to stay offline
    if type(opts.http) == "function" then
        local called, call_err = pcall(opts.http, url, http_opts, finish)
        if not called then
            finish({ ok = false, err = "http handler failed: " .. tostring(call_err) })
        end
        return
    end

    local argv = M.buildArgv(url, timeout_ms, resolve, opts.headers, opts.compressed)

    if type(vim.system) == "function" then
        local started, start_err = pcall(vim.system, argv, { text = true }, function(obj)
            local body = obj and obj.stdout or ""
            local code = obj and obj.code or -1

            if code == 0 then
                finish({ ok = true, status = code, body = body })
                return
            end

            local stderr_text = trim(obj and obj.stderr)
            finish({
                ok     = false,
                status = code,
                body   = body,
                err    = stderr_text ~= "" and stderr_text
                    or ("curl exited with code " .. tostring(code)),
            })
        end)

        if not started then
            finish({ ok = false, err = "curl failed to start: " .. tostring(start_err) })
        end
        return
    end

    -- older Neovim: no vim.system
    local stdout_lines = {}
    local stderr_lines = {}

    local spawned, job = pcall(vim.fn.jobstart, argv, {
        stdout_buffered = true,
        stderr_buffered = true,
        on_stdout       = function(_, data)
            stdout_lines = data or {}
        end,
        on_stderr       = function(_, data)
            stderr_lines = data or {}
        end,
        on_exit         = function(_, code)
            local body = joinLines(stdout_lines)

            if code == 0 then
                finish({ ok = true, status = code, body = body })
                return
            end

            local stderr_text = trim(joinLines(stderr_lines))
            finish({
                ok     = false,
                status = code,
                body   = body,
                err    = stderr_text ~= "" and stderr_text
                    or ("curl exited with code " .. tostring(code)),
            })
        end,
    })

    if not spawned or type(job) ~= "number" or job <= 0 then
        finish({ ok = false, err = "failed to start curl: " .. tostring(job) })
    end
end

return M
