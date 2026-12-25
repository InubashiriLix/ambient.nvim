local t    = require("tests.testlib")
local http = require("ambient.context.http")

local FORECAST = "https://api.open-meteo.com/v1/forecast?latitude=31.23&longitude=121.47"
local DOH      = "https://dns.alidns.com/resolve"
local DOH_ALT  = "https://doh.pub/dns-query"

local RESPONSE_ONE = '{"Status":0,"Answer":[{"type":1,"TTL":600,"data":"167.114.211.86"}]}'
local RESPONSE_TWO = '{"Status":0,"Answer":['
    .. '{"type":1,"TTL":600,"data":"188.40.99.226"},'
    .. '{"type":1,"TTL":600,"data":"167.114.211.86"}]}'

t.test("http extracts hosts and builds doh queries", function()
    t.eq(http.hostOf(FORECAST), "api.open-meteo.com")
    t.eq(http.hostOf("http://example.com:8080/a"), "example.com")
    t.eq(http.hostOf("not a url"), nil)
    t.eq(http.dohUrl(DOH, "api.open-meteo.com"), DOH .. "?name=api.open-meteo.com&type=A")
    t.eq(http.dohUrl(DOH .. "?x=1", "a.b"), DOH .. "?x=1&name=a.b&type=A")
end)

t.test("http parses every A record and the ttl", function()
    local resolved = http.addresses(RESPONSE_TWO)
    t.truthy(resolved ~= nil)
    t.eq(resolved.addresses, { "188.40.99.226", "167.114.211.86" })
    t.eq(resolved.ttl, 600)

    t.eq(http.firstAddress(RESPONSE_ONE), "167.114.211.86")
    t.eq(http.firstAddress('{"Answer":[{"type":28,"data":"2001:db8::1"},{"type":1,"data":"1.2.3.4"}]}'), "1.2.3.4")
    t.eq(http.firstAddress("not json"), nil)
    t.eq(http.firstAddress('{"Answer":[]}'), nil)

    local clamped = http.addresses('{"Answer":[{"type":1,"TTL":5,"data":"1.2.3.4"}]}')
    t.eq(clamped.ttl, 60)
end)

t.test("http argv pins resolved addresses", function()
    local argv = http.buildArgv(FORECAST, 8000, "api.open-meteo.com:443:1.2.3.4")
    t.eq(argv[1], "curl")
    t.eq(argv[2], "-fsS")
    t.eq(argv[3], "--max-time")
    t.eq(argv[4], "8")
    t.eq(argv[5], "--resolve")
    t.eq(argv[6], "api.open-meteo.com:443:1.2.3.4")
    t.eq(argv[7], FORECAST)
end)

t.test("http can ask curl to decode compressed responses", function()
    local argv = http.buildArgv("https://example.com", 1000, nil, nil, true)
    t.truthy(vim.tbl_contains(argv, "--compressed"))

    local seen
    http.get("https://example.com", {
        timeout_ms = 1000,
        compressed = true,
        http = function(_, opts, cb)
            seen = opts
            cb({ ok = true, body = "{}" })
        end,
    }, function() end)
    t.eq(seen.compressed, true)
end)

t.test("http resolves through doh before the real request", function()
    http.clearDnsCache()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        if url:find(DOH, 1, true) then
            cb({ ok = true, body = RESPONSE_ONE })
            return
        end
        cb({ ok = true, body = "{}" })
    end

    local done   = false
    local result = nil
    http.get(FORECAST, { timeout_ms = 1000, doh_url = DOH, http = fake }, function(resp)
        done   = true
        result = resp
    end)

    t.truthy(vim.wait(1000, function()
        return done
    end, 10))

    t.truthy(result.ok)
    t.eq(#calls, 2)
    t.eq(calls[1].url, DOH .. "?name=api.open-meteo.com&type=A")
    t.eq(calls[2].url, FORECAST)
    t.eq(calls[2].opts.resolve, "api.open-meteo.com:443:167.114.211.86")
end)

t.test("http tries every resolved address until one works", function()
    http.clearDnsCache()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        if url:find(DOH, 1, true) then
            cb({ ok = true, body = RESPONSE_TWO })
            return
        end
        if opts.resolve ~= nil and opts.resolve:find("188.40.99.226", 1, true) then
            cb({ ok = false, err = "curl: (28) timeout" })
            return
        end
        cb({ ok = true, body = "{}" })
    end

    local done   = false
    local result = nil
    http.get(FORECAST, { timeout_ms = 1000, doh_url = DOH, http = fake }, function(resp)
        done   = true
        result = resp
    end)

    t.truthy(vim.wait(1000, function()
        return done
    end, 10))

    t.truthy(result.ok)
    t.eq(#calls, 3)
    t.truthy(calls[2].opts.resolve ~= calls[3].opts.resolve)
    t.truthy(calls[3].opts.resolve:find("167.114.211.86", 1, true) ~= nil
        or calls[2].opts.resolve:find("167.114.211.86", 1, true) ~= nil)
end)

t.test("http caches doh answers between requests", function()
    http.clearDnsCache()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        if url:find(DOH, 1, true) then
            cb({ ok = true, body = RESPONSE_ONE })
            return
        end
        cb({ ok = true, body = "{}" })
    end

    local done = 0
    http.get(FORECAST, { timeout_ms = 1000, doh_url = DOH, http = fake }, function()
        done = done + 1
    end)
    t.truthy(vim.wait(1000, function()
        return done == 1
    end, 10))

    http.get(FORECAST, { timeout_ms = 1000, doh_url = DOH, http = fake }, function()
        done = done + 1
    end)
    t.truthy(vim.wait(1000, function()
        return done == 2
    end, 10))

    local doh_calls = 0
    for _, call in ipairs(calls) do
        if call.url:find(DOH, 1, true) then
            doh_calls = doh_calls + 1
        end
    end
    t.eq(doh_calls, 1)
    t.eq(#calls, 3)
end)

t.test("http falls back to the next doh endpoint", function()
    http.clearDnsCache()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        if url:find(DOH_ALT, 1, true) then
            cb({ ok = true, body = RESPONSE_ONE })
            return
        end
        if url:find(DOH, 1, true) then
            cb({ ok = false, err = "doh timed out" })
            return
        end
        cb({ ok = true, body = "{}" })
    end

    local done   = false
    local result = nil
    http.get(FORECAST, {
        timeout_ms = 1000,
        doh_url    = { DOH, DOH_ALT },
        http       = fake,
    }, function(resp)
        done   = true
        result = resp
    end)

    t.truthy(vim.wait(1000, function()
        return done
    end, 10))

    t.truthy(result.ok)
    t.eq(#calls, 3)
    t.eq(calls[1].url, DOH .. "?name=api.open-meteo.com&type=A")
    t.eq(calls[2].url, DOH_ALT .. "?name=api.open-meteo.com&type=A")
    t.eq(calls[3].url, FORECAST)
end)

t.test("http falls back to a plain request when doh fails", function()
    http.clearDnsCache()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        if url:find(DOH, 1, true) then
            cb({ ok = false, err = "doh timed out" })
            return
        end
        cb({ ok = true, body = "{}" })
    end

    local done   = false
    local result = nil
    http.get(FORECAST, { timeout_ms = 1000, doh_url = DOH, http = fake }, function(resp)
        done   = true
        result = resp
    end)

    t.truthy(vim.wait(1000, function()
        return done
    end, 10))

    t.truthy(result.ok)
    t.eq(#calls, 2)
    t.eq(calls[2].url, FORECAST)
    t.eq(calls[2].opts.resolve, nil)
end)

t.test("http uses a manual resolve without asking doh", function()
    http.clearDnsCache()
    local calls = {}

    local fake = function(url, opts, cb)
        table.insert(calls, { url = url, opts = opts })
        cb({ ok = true, body = "{}" })
    end

    local done = false
    http.get(FORECAST, {
        timeout_ms = 1000,
        doh_url    = DOH,
        resolve    = "api.open-meteo.com:443:1.2.3.4",
        http       = fake,
    }, function()
        done = true
    end)

    t.truthy(vim.wait(1000, function()
        return done
    end, 10))

    t.eq(#calls, 1)
    t.eq(calls[1].url, FORECAST)
    t.eq(calls[1].opts.resolve, "api.open-meteo.com:443:1.2.3.4")
end)
