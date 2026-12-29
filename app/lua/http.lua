-- The part of LuaSocket's http.request that client.lua uses. Requests go in one piece over one
-- connection, plain HTTP only: the way to the PC is already encrypted by Tailscale.
local kt = require("kt")

local Http = { timeout = 10, MAX = 16 * 1024 * 1024 }

local function dechunk(body)
    local out, pos = {}, 1
    while true do
        local a, b, size = body:find("^(%x+)[^\r\n]*\r\n", pos)
        if not a then return nil end
        size = tonumber(size, 16)
        if size == 0 then return table.concat(out) end
        if b + size > #body then return nil end
        out[#out + 1] = body:sub(b + 1, b + size)
        pos = b + size + 3
    end
end

function Http.parse(raw)
    local head, body = raw:match("^(.-\r\n)\r\n(.*)$")
    if not head then return nil, "closed" end
    local code = tonumber(head:match("^HTTP/%d%.%d (%d%d%d)"))
    if not code then return nil, "bad answer" end
    local headers = {}
    for key, value in head:gmatch("\r\n([^:\r\n]+):[ \t]*([^\r\n]*)") do headers[key:lower()] = value end
    if (headers["transfer-encoding"] or ""):lower() == "chunked" then
        body = dechunk(body)
        if not body then return nil, "closed" end
    elseif tonumber(headers["content-length"]) then
        local length = tonumber(headers["content-length"])
        if #body < length then return nil, "closed" end
        body = body:sub(1, length)
    end
    return { code = code, headers = headers, body = body, status = head:match("^[^\r\n]*") }
end

function Http.request(req)
    local host, port, path = req.url:match("^http://([^/:]+):?(%d*)(.*)$")
    if not host then return nil, "bad address" end
    port = port ~= "" and port or "80"
    local where = path == "" and "/" or path
    local to_host, to_port = host, port
    if Http.PROXY then
        to_host, to_port = Http.PROXY:match("^http://([^/:]+):(%d+)")
        if not to_host then return nil, "bad proxy" end
        where = "http://" .. host .. ":" .. port .. where
    end
    local body = {}
    if req.source then
        while true do
            local chunk = req.source()
            if not chunk then break end
            body[#body + 1] = chunk
        end
    end
    body = table.concat(body)
    local lines = { (req.method or "GET") .. " " .. where .. " HTTP/1.1", "Host: " .. host .. ":" .. port, "Connection: close" }
    for key, value in pairs(req.headers or {}) do
        assert(not (key .. value):find("[\r\n]"), "bad header")
        if key:lower() ~= "content-length" then lines[#lines + 1] = key .. ": " .. value end
    end
    if body ~= "" or req.method == "POST" then lines[#lines + 1] = "Content-Length: " .. #body end
    local raw, err = kt.tcp(to_host, to_port, table.concat(lines, "\r\n") .. "\r\n\r\n" .. body, Http.timeout, Http.MAX)
    if not raw then return nil, err end
    local answer, bad = Http.parse(raw)
    if not answer then return nil, bad end
    if req.sink then
        local ok, sink_err = req.sink(answer.body)
        if not ok then return nil, sink_err or "refused" end
        req.sink(nil)
    end
    return 1, answer.code, answer.headers, answer.status
end

return Http
