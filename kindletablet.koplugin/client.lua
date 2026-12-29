-- HTTP client for the Kindle Tablet host service on the PC. Config comes from
-- config.lua in the plugin folder: { url = "http://127.0.0.1:8779", token = "..." }.
-- An optional proxy = "http://127.0.0.1:1056" goes through the Kindle's local
-- Tailscale HTTP proxy. Every request has a 10 second total timeout. Busy work
-- is asked again every 2 seconds for at most 3 minutes, and stops when the
-- screen closes or suspends.
local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local rapidjson = require("rapidjson")
local logger = require("logger")

local Client = {}

Client.NO_PC = "Chưa kết nối được máy tính."
Client.TOTAL_TIMEOUT = 10
Client.POLL_INTERVAL = 2
Client.MAX_WAIT = 180

function Client.parse_config(raw)
    if type(raw) ~= "table" then return nil end
    local url = raw.url
    if type(url) ~= "string" then return nil end
    url = url:match("^%s*(.-)%s*$")
    if url == "" or url:find("%s") or not url:match("^https?://[^/]+") then
        return nil
    end
    url = url:gsub("/+$", "")
    local token = raw.token
    if type(token) ~= "string" then return nil end
    if #token < 32 or #token > 128 or not token:match("^[A-Za-z0-9_%-]+$") then
        return nil
    end
    local proxy = raw.proxy
    if proxy ~= nil then
        -- Only the local proxy is allowed: a remote proxy would see the token.
        if type(proxy) ~= "string" then return nil end
        local digits = proxy:match("^http://127%.0%.0%.1:(%d+)/?$")
        if not digits then return nil end
        local port = tonumber(digits)
        if not port or port < 1 or port > 65535 then return nil end
        proxy = "http://127.0.0.1:" .. port
    end
    return { url = url, token = token, proxy = proxy }
end

function Client.load_config(plugin_path)
    if type(plugin_path) ~= "string" or plugin_path == "" then return nil end
    local path = plugin_path:gsub("/+$", "") .. "/config.lua"
    local ok, raw = pcall(dofile, path)
    if not ok then return nil end
    return Client.parse_config(raw)
end

function Client.has_network()
    local ok, connected = pcall(function() return NetworkMgr:isConnected() end)
    if ok then
        if connected == true then return true end
        if connected == false then return false end
    end
    local dok, desktop = pcall(function()
        return Device:isDesktop() or Device:isEmulator()
    end)
    if dok and desktop then
        local ok2, value = pcall(function()
            return G_reader_settings:nilOrTrue("emulator_fake_wifi_connected")
        end)
        if ok2 then return value == true end
        return true
    end
    -- Unknown network manager: try the request and show the same message on failure.
    return true
end

Client.MAX_IMAGE_BYTES = 2 * 1024 * 1024

local function header_value(headers, name)
    if type(headers) ~= "table" then return nil end
    local want = name:lower()
    for key, value in pairs(headers) do
        if type(key) == "string" and key:lower() == want then
            if type(value) == "table" then value = value[1] end
            if type(value) == "string" then return value end
        end
    end
    return nil
end

local function is_jpeg_content_type(value)
    if type(value) ~= "string" then return false end
    value = value:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    return value == "image/jpeg" or value:match("^image/jpeg%s*;") ~= nil
end

-- Shared HTTP transport: config, token, proxy, timeouts and the request sink.
-- Callers decide how to validate the returned bytes.
local function http_request_bytes(plugin, method, path, body, timeout, accept, max_bytes)
    local ok, raw, err, kind = pcall(function()
        local config = Client.load_config(plugin and plugin.path)
        if not config or not Client.has_network() then
            return nil, Client.NO_PC, "net"
        end
        local payload
        if body ~= nil then
            local eok, encoded = pcall(rapidjson.encode, body)
            if not eok or type(encoded) ~= "string" then
                return nil, "Tin nhắn không hợp lệ", "host"
            end
            payload = encoded
        end
        local chunks = {}
        local total = 0
        local too_big = false
        local sink
        if max_bytes then
            sink = function(chunk)
                if chunk then
                    total = total + #chunk
                    if total > max_bytes then
                        too_big = true
                        return nil
                    end
                    chunks[#chunks + 1] = chunk
                end
                return 1
            end
        else
            sink = socketutil.table_sink(chunks)
        end
        local req = {
            url = config.url .. path,
            method = method,
            redirect = false,
            headers = {
                ["Accept"] = accept or "application/json",
                ["Authorization"] = "Bearer " .. config.token,
            },
        }
        if payload then
            req.source = ltn12.source.string(payload)
            req.headers["Content-Type"] = "application/json"
            req.headers["Content-Length"] = tostring(#payload)
        end
        local prev_block = socketutil.block_timeout
        local prev_total = socketutil.total_timeout
        local saved_proxy = http.PROXY
        local rok, code, headers, status = pcall(function()
            http.PROXY = config.proxy
            socketutil:set_timeout(timeout or Client.TOTAL_TIMEOUT, timeout or Client.TOTAL_TIMEOUT)
            req.sink = sink
            return socket.skip(1, http.request(req))
        end)
        http.PROXY = saved_proxy
        pcall(function() socketutil:set_timeout(prev_block, prev_total) end)
        if too_big then
            return nil, "Ảnh quá lớn", "host"
        end
        if not rok or type(code) ~= "number" then
            return nil, Client.NO_PC, "net"
        end
        local response = table.concat(chunks)
        if max_bytes and #response > max_bytes then
            return nil, "Ảnh quá lớn", "host"
        end
        return {
            body = response,
            code = code,
            headers = type(headers) == "table" and headers or {},
            config = config,
            status = status,
        }
    end)
    if not ok then
        logger.warn("KindleTablet client:", raw)
        return nil, Client.NO_PC, "net"
    end
    return raw, err, kind
end

-- Returns data_table or nil, error_message, error_kind ("net" or "host").
function Client.request(plugin, method, path, body, timeout)
    local ok, result, err, kind = pcall(function()
        local raw, herr, hkind = http_request_bytes(plugin, method, path, body, timeout, "application/json", nil)
        if not raw then return nil, herr, hkind end
        local response = raw.body or ""
        local decoded = nil
        if response ~= "" then
            local dok, data = pcall(rapidjson.decode, response)
            if dok and data ~= nil and data ~= rapidjson.null then decoded = data end
        end
        if raw.code == 200 then
            if type(decoded) ~= "table" then
                return nil, "Lỗi máy chủ", "host"
            end
            return decoded
        end
        if type(decoded) == "table" and type(decoded.error) == "string" and decoded.error ~= "" then
            return nil, decoded.error, "host"
        end
        if raw.config and raw.config.proxy and (raw.code == 502 or raw.code == 503 or raw.code == 504) then
            -- The Tailscale userspace proxy sends these when the PC is unreachable.
            return nil, Client.NO_PC, "net"
        end
        return nil, "Lỗi máy chủ", "host"
    end)
    if not ok then
        logger.warn("KindleTablet client:", result)
        return nil, Client.NO_PC, "net"
    end
    return result, err, kind
end

-- Returns JPEG bytes or nil, error_message, error_kind.
function Client.image(plugin, path, timeout)
    local ok, result, err, kind = pcall(function()
        local raw, herr, hkind = http_request_bytes(plugin, "GET", path, nil, timeout, "image/jpeg", Client.MAX_IMAGE_BYTES)
        if not raw then return nil, herr, hkind end
        local body = raw.body or ""
        if raw.code == 200 then
            if not is_jpeg_content_type(header_value(raw.headers, "content-type")) then
                return nil, "Không phải ảnh JPEG", "host"
            end
            if #body < 2 or body:byte(1) ~= 0xFF or body:byte(2) ~= 0xD8 then
                return nil, "Dữ liệu ảnh không hợp lệ", "host"
            end
            return body
        end
        local decoded = nil
        if body ~= "" then
            local dok, data = pcall(rapidjson.decode, body)
            if dok and type(data) == "table" then decoded = data end
        end
        if type(decoded) == "table" and type(decoded.error) == "string" and decoded.error ~= "" then
            return nil, decoded.error, "host"
        end
        if raw.config and raw.config.proxy and (raw.code == 502 or raw.code == 503 or raw.code == 504) then
            return nil, Client.NO_PC, "net"
        end
        return nil, "Lỗi máy chủ", "host"
    end)
    if not ok then
        logger.warn("KindleTablet client:", result)
        return nil, Client.NO_PC, "net"
    end
    return result, err, kind
end
Client.get_image = Client.image

-- Poll request_fn until data.busy is not true. on_done(data) or
-- on_error(message, kind) runs once; stop() cancels quietly.
function Client.wait(view, request_fn, on_done, on_error)
    local stopped, timer = false, nil
    local handle = {}
    function handle.stop()
        if stopped then return end
        stopped = true
        if timer then
            UIManager:unschedule(timer)
            timer = nil
        end
    end
    local start = os.time()
    local function finish_done(data)
        if stopped then return end
        handle.stop()
        on_done(data)
    end
    local function finish_error(message, kind)
        if stopped then return end
        handle.stop()
        on_error(message, kind or "host")
    end
    local tick
    local function schedule_next()
        timer = function()
            timer = nil
            tick()
        end
        UIManager:scheduleIn(Client.POLL_INTERVAL, timer)
    end
    local seen_good, net_errors = false, 0
    tick = function()
        timer = nil
        if stopped then return end
        if view and (view.closed or view.suspended) then return end
        local data, err, kind = request_fn()
        if stopped then return end
        if view and (view.closed or view.suspended) then return end
        if err then
            -- After one good answer, up to 2 net errors in a row are asked
            -- again; the third ends the wait with the error.
            if kind == "net" and seen_good and net_errors < 2 then
                if os.time() - start >= Client.MAX_WAIT then
                    return finish_error("Máy tính trả lời quá lâu.", "net")
                end
                net_errors = net_errors + 1
                schedule_next()
                return
            end
            return finish_error(err, kind)
        end
        if type(data) ~= "table" then return finish_error("Lỗi máy chủ", "host") end
        seen_good = true
        net_errors = 0
        if type(data.error) == "string" and data.error ~= "" then
            return finish_error(data.error, "host")
        end
        if data.busy == true then
            if os.time() - start >= Client.MAX_WAIT then
                return finish_error("Máy tính trả lời quá lâu.", "net")
            end
            schedule_next()
            return
        end
        finish_done(data)
    end
    timer = function()
        timer = nil
        tick()
    end
    UIManager:scheduleIn(0, timer)
    return handle
end

return Client
