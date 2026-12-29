-- Plain luajit tests for client.lua with stubbed KOReader/socket modules:
-- luajit test_client.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
package.path = dir .. "/?.lua;" .. package.path

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1 else
        failed = failed + 1
        io.write("FAIL: ", name, "\n")
    end
end
local function eq(a, b, name)
    check(a == b, string.format("%s (got %s, want %s)", name, tostring(a), tostring(b)))
end

-- Stubs -----------------------------------------------------------------------
local ui = { entries = {}, delays = {} }
ui.scheduleIn = function(self, delay, fn)
    self.entries[#self.entries + 1] = { delay = delay, fn = fn }
    self.delays[#self.delays + 1] = delay
end
ui.unschedule = function(self, fn)
    for i, entry in ipairs(self.entries) do
        if entry.fn == fn then table.remove(self.entries, i); return end
    end
end
local function run_next()
    local entry = table.remove(ui.entries, 1)
    if not entry then return nil end
    entry.fn()
    return entry.delay
end
local function reset_ui()
    ui.entries, ui.delays = {}, {}
end

local decode_map = {}
local http = { PROXY = nil }
local http_calls = {}
local responses = {}
local real_http_request = function(req)
    http_calls[#http_calls + 1] = {
        proxy = http.PROXY, url = req.url, method = req.method,
        headers = req.headers,
    }
    local r = table.remove(responses, 1)
    if not r then r = { code = 500, body = "" } end
    if r.throws then error("connection refused") end
    if req.sink then req.sink(r.body or "") end
    return "", r.code, r.headers or {}, {}
end

package.loaded["device"] = {
    isDesktop = function() return false end,
    isEmulator = function() return false end,
}
package.loaded["ui/network/manager"] = {
    isConnected = function() return true end,
}
package.loaded["ui/uimanager"] = ui
package.loaded["socket.http"] = http
package.loaded["ltn12"] = {
    source = { string = function(s) return s end },
}
package.loaded["socket"] = {
    skip = function(n, ...)
        return select(n + 1, ...)
    end,
}
local socketutil = {
    block_timeout = 3,
    total_timeout = 4,
    timeouts = {},
    set_timeout = function(self, block, total)
        self.timeouts[#self.timeouts + 1] = { block = block, total = total }
    end,
    table_sink = function(data)
        return function(chunk)
            if chunk then data[#data + 1] = chunk end
        end
    end,
}
package.loaded["socketutil"] = socketutil
package.loaded["rapidjson"] = {
    null = {},
    encode = function(t) return "{}" end,
    decode = function(s)
        local v = decode_map[s]
        if v == nil then error("bad json") end
        return v
    end,
}
package.loaded["logger"] = {
    warn = function() end,
    info = function() end,
}

http.request = real_http_request
local Client = require("client")

local TOKEN = string.rep("a", 32)
local function json(text, value)
    decode_map[text] = value
    return text
end
local function queue(code, body, throws, headers)
    responses[#responses + 1] = { code = code, body = body, throws = throws, headers = headers }
end
local function reset_http()
    http.PROXY = nil
    http_calls, responses = {}, {}
end
local current_config = nil
Client.load_config = function() return current_config end
local function request(method, path, body, timeout)
    return Client.request({ path = "/tmp" }, method or "GET", path or "/feed", body, timeout)
end

-- 1. parse_config: optional local proxy --------------------------------------
local function config_with(extra)
    local raw = { url = "http://127.0.0.1:8779", token = TOKEN }
    for k, v in pairs(extra or {}) do raw[k] = v end
    return raw
end

local plain = Client.parse_config(config_with())
check(plain ~= nil, "parse_config accepts config without proxy")
eq(plain and plain.proxy, nil, "parse_config leaves proxy nil")
eq(plain and plain.url, "http://127.0.0.1:8779", "parse_config url unchanged")

local with_proxy = Client.parse_config(config_with({ proxy = "http://127.0.0.1:1056" }))
check(with_proxy ~= nil, "parse_config accepts local proxy")
eq(with_proxy and with_proxy.proxy, "http://127.0.0.1:1056", "parse_config returns proxy")
local slash_proxy = Client.parse_config(config_with({ proxy = "http://127.0.0.1:1056/" }))
check(slash_proxy ~= nil, "parse_config accepts proxy with slash")
eq(slash_proxy and slash_proxy.proxy, "http://127.0.0.1:1056", "parse_config drops trailing slash")
eq(Client.parse_config(config_with({ proxy = "http://127.0.0.1:1" })).proxy,
    "http://127.0.0.1:1", "parse_config accepts port 1")
eq(Client.parse_config(config_with({ proxy = "http://127.0.0.1:65535" })).proxy,
    "http://127.0.0.1:65535", "parse_config accepts port 65535")

local bad_proxies = {
    1056, true, false, {}, "",
    "http://127.0.0.1", "http://127.0.0.1:", "http://127.0.0.1:0",
    "http://127.0.0.1:65536", "http://127.0.0.1:-1", "http://127.0.0.1:10a",
    "http://127.0.0.1:1056//", "http://127.0.0.1:1056/x",
    "http://127.0.0.1:1056?x", "http://user@127.0.0.1:1056",
    "https://127.0.0.1:1056", "http://localhost:1056", "http://127.0.0.2:1056",
    "http://127.0.0.01:1056", "HTTP://127.0.0.1:1056",
    "socks5://127.0.0.1:1056", " http://127.0.0.1:1056",
    "http://127.0.0.1:1056 ",
}
for _, bad in ipairs(bad_proxies) do
    eq(Client.parse_config(config_with({ proxy = bad })), nil,
        "parse_config rejects proxy " .. tostring(bad))
end
eq(Client.parse_config({ url = "http://127.0.0.1:8779", token = "short",
    proxy = "http://127.0.0.1:1056" }), nil, "parse_config still rejects short token")
eq(Client.parse_config({ url = "bad", token = TOKEN, proxy = "http://127.0.0.1:1056" }),
    nil, "parse_config still rejects bad url")

-- 2. Client.request sets http.PROXY for the request and restores it -----------
check(Client.TOTAL_TIMEOUT == 10, "TOTAL_TIMEOUT is 10")
check(Client.POLL_INTERVAL == 2, "POLL_INTERVAL is 2")
check(Client.MAX_WAIT == 180, "MAX_WAIT is 180")

reset_http()
http.PROXY = "http://old.proxy:9999"
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(200, json('{"ok":true}', { ok = true }))
local data, err, kind = request("GET", "/feed")
eq(err, nil, "proxied request succeeds")
eq(data and data.ok, true, "proxied request returns data")
eq(http_calls[1] and http_calls[1].proxy, "http://127.0.0.1:1056",
    "http.PROXY is the config proxy during request")
eq(http.PROXY, "http://old.proxy:9999", "http.PROXY restored after request")

reset_http()
http.PROXY = "http://old.proxy:9999"
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, json('{"ok":true}', { ok = true }))
request("GET", "/feed")
eq(http_calls[1] and http_calls[1].proxy, nil, "http.PROXY is nil without proxy")
eq(http.PROXY, "http://old.proxy:9999", "http.PROXY restored without proxy")

reset_http()
http.PROXY = "http://old.proxy:9999"
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(200, "", true)
data, err, kind = request("GET", "/feed")
eq(data, nil, "throwing request returns nil")
eq(err, Client.NO_PC, "throwing request returns NO_PC")
eq(kind, "net", "throwing request kind is net")
eq(http.PROXY, "http://old.proxy:9999", "http.PROXY restored after error")

reset_http()
http.PROXY = "http://old.proxy:9999"
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(500, "not json")
data, err, kind = request("GET", "/feed")
eq(data, nil, "500 returns nil")
eq(err, "Lỗi máy chủ", "500 returns server error text")
eq(kind, "host", "500 kind is host")
eq(http.PROXY, "http://old.proxy:9999", "http.PROXY restored after 500")

-- 3. Proxy 502/503/504 become NO_PC / net ------------------------------------
for _, code in ipairs({ 502, 503, 504 }) do
    reset_http()
    current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
        proxy = "http://127.0.0.1:1056" }
    queue(code, "")
    data, err, kind = request("GET", "/feed")
    eq(data, nil, code .. " empty body returns nil")
    eq(err, Client.NO_PC, code .. " empty body returns NO_PC")
    eq(kind, "net", code .. " empty body kind is net")

    reset_http()
    current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
        proxy = "http://127.0.0.1:1056" }
    queue(code, "<html>bad gateway</html>")
    data, err, kind = request("GET", "/feed")
    eq(err, Client.NO_PC, code .. " html body returns NO_PC")
    eq(kind, "net", code .. " html body kind is net")

    reset_http()
    current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
        proxy = "http://127.0.0.1:1056" }
    queue(code, json('{"x":1}', { x = 1 }))
    data, err, kind = request("GET", "/feed")
    eq(err, Client.NO_PC, code .. " json without error returns NO_PC")
    eq(kind, "net", code .. " json without error kind is net")

    reset_http()
    current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
        proxy = "http://127.0.0.1:1056" }
    queue(code, json('{"error":""}', { error = "" }))
    data, err, kind = request("GET", "/feed")
    eq(err, Client.NO_PC, code .. " empty error returns NO_PC")
    eq(kind, "net", code .. " empty error kind is net")

    reset_http()
    current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
        proxy = "http://127.0.0.1:1056" }
    queue(code, json('{"error":"Máy tính bận"}', { error = "Máy tính bận" }))
    data, err, kind = request("GET", "/feed")
    eq(err, "Máy tính bận", code .. " with error text keeps host message")
    eq(kind, "host", code .. " with error text kind is host")

    reset_http()
    current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
    queue(code, "<html>bad gateway</html>")
    data, err, kind = request("GET", "/feed")
    eq(err, "Lỗi máy chủ", code .. " without proxy stays server error")
    eq(kind, "host", code .. " without proxy kind stays host")
end

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(500, "<html>oops</html>")
data, err, kind = request("GET", "/feed")
eq(err, "Lỗi máy chủ", "proxy 500 stays server error")
eq(kind, "host", "proxy 500 kind stays host")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(400, json('{"error":"Sai mã truy cập"}', { error = "Sai mã truy cập" }))
data, err, kind = request("GET", "/feed")
eq(err, "Sai mã truy cập", "proxy 400 with error text keeps message")
eq(kind, "host", "proxy 400 with error text kind is host")

-- 4. Client.image: JPEG bytes, size, content type and marker checks ----------
local GOOD_JPEG = "\255\216\255\224hello"
local function image_request(path)
    return Client.image({ path = "/tmp" }, path or "/image?id=1234567890&n=0")
end

reset_http()
http.PROXY = "http://old.proxy:9999"
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(200, GOOD_JPEG, false, { ["Content-Type"] = "image/jpeg" })
local bytes, ierr, ikind = image_request()
eq(bytes, GOOD_JPEG, "image success returns bytes")
eq(ierr, nil, "image success no error")
eq(ikind, nil, "image success no kind")
eq(http_calls[1] and http_calls[1].method, "GET", "image request is GET")
eq(http_calls[1] and http_calls[1].url, "http://127.0.0.1:8779/image?id=1234567890&n=0",
    "image request url")
eq(http_calls[1] and http_calls[1].proxy, "http://127.0.0.1:1056",
    "image request uses proxy")
eq(http_calls[1] and http_calls[1].headers.Accept, "image/jpeg",
    "image request asks for JPEG")
eq(http_calls[1] and http_calls[1].headers.Authorization, "Bearer " .. TOKEN,
    "image request carries token")
eq(http.PROXY, "http://old.proxy:9999", "image request restores http.PROXY")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, GOOD_JPEG, false, { ["content-type"] = "IMAGE/JPEG; charset=binary" })
bytes, ierr, ikind = image_request()
eq(bytes, GOOD_JPEG, "image accepts content type case and parameters")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, GOOD_JPEG, false, { ["Content-Type"] = "image/png" })
bytes, ierr, ikind = image_request()
check(bytes == nil, "image rejects other content type")
eq(ikind, "host", "other content type is host error")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, GOOD_JPEG, false, {})
bytes, ierr, ikind = image_request()
check(bytes == nil, "image rejects missing content type")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, "not a jpeg", false, { ["Content-Type"] = "image/jpeg" })
bytes, ierr, ikind = image_request()
check(bytes == nil, "image rejects non-JPEG bytes")
eq(ikind, "host", "non-JPEG is host error")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, "\137PNG\13\10", false, { ["Content-Type"] = "image/jpeg" })
bytes, ierr, ikind = image_request()
check(bytes == nil, "image rejects PNG header even with JPEG type")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(200, string.rep("x", Client.MAX_IMAGE_BYTES + 1), false, { ["Content-Type"] = "image/jpeg" })
bytes, ierr, ikind = image_request()
check(bytes == nil, "image rejects body over 2 MB")
eq(ikind, "host", "over 2 MB is host error")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
local exact = GOOD_JPEG .. string.rep("x", Client.MAX_IMAGE_BYTES - #GOOD_JPEG)
queue(200, exact, false, { ["Content-Type"] = "image/jpeg" })
bytes, ierr, ikind = image_request()
eq(bytes and #bytes, Client.MAX_IMAGE_BYTES, "image accepts exactly 2 MB")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN }
queue(400, json('{"error":"Không có ảnh này"}', { error = "Không có ảnh này" }),
    false, { ["Content-Type"] = "application/json" })
bytes, ierr, ikind = image_request()
check(bytes == nil, "image error status returns nil")
eq(ierr, "Không có ảnh này", "image error status keeps JSON error text")
eq(ikind, "host", "image error status kind host")

reset_http()
current_config = { url = "http://127.0.0.1:8779", token = TOKEN,
    proxy = "http://127.0.0.1:1056" }
queue(503, "", false, {})
bytes, ierr, ikind = image_request()
eq(ierr, Client.NO_PC, "image proxy 503 gives NO_PC")
eq(ikind, "net", "image proxy 503 kind net")

-- 5. Client.wait: net retries after a good answer -----------------------------
local function wait_case(steps, view)
    reset_ui()
    local calls = 0
    local done_data, err_msg, err_kind, done_count, err_count
    local handle = Client.wait(view, function()
        calls = calls + 1
        local step = steps[calls]
        if not step then error("unexpected request " .. calls) end
        return step[1], step[2], step[3]
    end, function(d)
        done_data, done_count = d, (done_count or 0) + 1
    end, function(message, k)
        err_msg, err_kind = message, k
        err_count = (err_count or 0) + 1
    end)
    local function state()
        return calls, done_data, done_count, err_msg, err_kind, err_count
    end
    return handle, state
end
local BUSY = { { { busy = true } } }
local NET = function(msg) return { nil, msg or Client.NO_PC, "net" } end
local HOST = function(msg) return { nil, msg or "Lỗi máy chủ", "host" } end
local DONE = { { { busy = false, text = "xong" } } }

-- Net error before any good answer ends at once.
local _, state = wait_case({ NET() })
eq(run_next(), 0, "initial wait tick uses delay 0")
local calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 1, "first net error makes one request")
eq(err_msg, Client.NO_PC, "first net error returns message")
eq(err_kind, "net", "first net error kind is net")
eq(err_count, 1, "first net error calls on_error once")
eq(#ui.entries, 0, "first net error schedules nothing")
eq(done_count, nil, "first net error does not call on_done")

-- Host error ends at once after a good answer.
_, state = wait_case({ BUSY[1], HOST("Sai mã truy cập") })
eq(run_next(), 0, "busy wait tick uses delay 0")
eq(run_next(), Client.POLL_INTERVAL, "busy wait polls after POLL_INTERVAL")
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 2, "host error makes no retry")
eq(err_msg, "Sai mã truy cập", "host error returns its message")
eq(err_kind, "host", "host error keeps kind host")
eq(#ui.entries, 0, "host error schedules nothing")

-- Up to two net errors in a row are retried, then the answer succeeds.
_, state = wait_case({ BUSY[1], NET(), NET(), DONE[1] })
eq(run_next(), 0, "retry test initial tick")
eq(run_next(), Client.POLL_INTERVAL, "first net error retries after POLL_INTERVAL")
eq(run_next(), Client.POLL_INTERVAL, "second net error retries after POLL_INTERVAL")
eq(run_next(), Client.POLL_INTERVAL, "answer tick after retries")
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 4, "two net errors are retried then success")
eq(done_data and done_data.text, "xong", "success data returned after retries")
eq(done_count, 1, "on_done called once after retries")
eq(err_count, nil, "on_error not called after retries")
eq(#ui.entries, 0, "no timer left after success")

-- The third net error in a row ends with the error.
_, state = wait_case({ BUSY[1], NET("lỗi 1"), NET("lỗi 2"), NET("lỗi 3") })
run_next()
run_next()
run_next()
run_next()
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 4, "third net error is not retried")
eq(err_msg, "lỗi 3", "third net error returns its message")
eq(err_kind, "net", "third net error kind is net")
eq(err_count, 1, "third net error calls on_error once")
eq(#ui.entries, 0, "third net error schedules nothing")

-- A good answer resets the net error count.
_, state = wait_case({ BUSY[1], NET(), BUSY[1], NET(), NET(), DONE[1] })
run_next()
run_next()
run_next()
run_next()
run_next()
run_next()
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 6, "net error streak resets after a good answer")
eq(done_data and done_data.text, "xong", "reset streak reaches success")
eq(done_count, 1, "reset streak on_done once")
eq(err_count, nil, "reset streak on_error not called")

-- A host error after a net retry still ends at once.
_, state = wait_case({ BUSY[1], NET(), HOST("lỗi máy chủ") })
run_next()
run_next()
run_next()
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 3, "host error after net retry not retried")
eq(err_msg, "lỗi máy chủ", "host error after net retry message")
eq(err_kind, "host", "host error after net retry kind")

-- stop() cancels a scheduled net retry.
local handle, stop_state = wait_case({ BUSY[1], NET() })
run_next()
run_next()
handle.stop()
eq(#ui.entries, 0, "stop removes the scheduled retry timer")
calls, done_data, done_count, err_msg, err_kind, err_count = stop_state()
eq(calls, 2, "stop before the next tick prevents more requests")
eq(err_count, nil, "stop does not call on_error")
eq(done_count, nil, "stop does not call on_done")

-- A closed or suspended view stops a scheduled net retry.
local view = {}
_, state = wait_case({ BUSY[1], NET() }, view)
run_next()
run_next()
view.closed = true
run_next()
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 2, "closed view stops before retry request")
eq(#ui.entries, 0, "closed view schedules nothing")
eq(err_count, nil, "closed view does not call on_error")

-- MAX_WAIT still holds for busy work and for net retries.
local real_time = os.time
local now = 1000
os.time = function() return now end
_, state = wait_case({ BUSY[1], BUSY[1], BUSY[1] })
run_next()
now = now + Client.MAX_WAIT - 1
run_next()
now = 1000 + Client.MAX_WAIT
run_next()
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 3, "busy MAX_WAIT ends the wait")
eq(err_msg, "Máy tính trả lời quá lâu.", "busy MAX_WAIT message")
eq(err_kind, "net", "busy MAX_WAIT kind")
eq(#ui.entries, 0, "busy MAX_WAIT schedules nothing")

now = 1000
_, state = wait_case({ BUSY[1], NET() })
run_next()
now = 1000 + Client.MAX_WAIT
run_next()
calls, done_data, done_count, err_msg, err_kind, err_count = state()
eq(calls, 2, "net retry MAX_WAIT ends the wait")
eq(err_msg, "Máy tính trả lời quá lâu.", "net retry MAX_WAIT message")
eq(err_kind, "net", "net retry MAX_WAIT kind")
eq(#ui.entries, 0, "net retry MAX_WAIT schedules nothing")
os.time = real_time

io.write(string.format("%d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
