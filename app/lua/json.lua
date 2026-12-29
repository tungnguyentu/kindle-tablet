-- JSON with the interface that client.lua expects (encode, decode, null).
local Json = { null = setmetatable({}, { __tostring = function() return "null" end }) }

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function quote(s)
    return '"' .. s:gsub('[%c"\\]', function(c) return ESC[c] or string.format("\\u%04x", c:byte()) end) .. '"'
end

function Json.encode(v)
    local t = type(v)
    if v == nil or v == Json.null then return "null" end
    if t == "boolean" then return tostring(v) end
    if t == "string" then return quote(v) end
    if t == "number" then
        assert(v == v and v ~= math.huge and v ~= -math.huge, "bad number")
        return v % 1 == 0 and string.format("%.0f", v) or string.format("%.14g", v)
    end
    assert(t == "table", "cannot encode " .. t)
    local out = {}
    if #v > 0 or next(v) == nil then
        for i, item in ipairs(v) do out[i] = Json.encode(item) end
        return "[" .. table.concat(out, ",") .. "]"
    end
    for key, item in pairs(v) do out[#out + 1] = quote(tostring(key)) .. ":" .. Json.encode(item) end
    return "{" .. table.concat(out, ",") .. "}"
end

local function utf8(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
        0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end
Json.utf8 = utf8

local UNESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

function Json.decode(s)
    local pos, value = 1, nil
    local function skip() pos = s:find("%S", pos) or #s + 1 end
    local function fail() error("bad JSON at " .. pos, 0) end
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local stop = s:find('["\\]', pos) or fail()
            out[#out + 1] = s:sub(pos, stop - 1)
            if s:sub(stop, stop) == '"' then pos = stop + 1 return table.concat(out) end
            local c = s:sub(stop + 1, stop + 1)
            pos = stop + 2
            if c == "u" then
                local cp = tonumber(s:match("^%x%x%x%x", pos) or fail(), 16)
                pos = pos + 4
                local low = cp >= 0xD800 and cp < 0xDC00 and s:match("^\\u([dD][c-fC-F]%x%x)", pos)
                if low then
                    cp = 0x10000 + (cp - 0xD800) * 1024 + tonumber(low, 16) - 0xDC00
                    pos = pos + 6
                end
                out[#out + 1] = (cp >= 0xD800 and cp < 0xE000) and "\239\191\189" or utf8(cp)
            else
                out[#out + 1] = UNESC[c] or fail()
            end
        end
    end
    function value(depth)
        if depth > 60 then fail() end
        skip()
        local c = s:sub(pos, pos)
        if c == '"' then return str() end
        if c == "{" or c == "[" then
            local out, close = {}, c == "{" and "}" or "]"
            pos = pos + 1
            skip()
            if s:sub(pos, pos) == close then pos = pos + 1 return out end
            while true do
                local key = #out + 1
                if c == "{" then
                    skip()
                    if s:sub(pos, pos) ~= '"' then fail() end
                    key = str()
                    skip()
                    if s:sub(pos, pos) ~= ":" then fail() end
                    pos = pos + 1
                end
                out[key] = value(depth + 1)
                skip()
                local sep = s:sub(pos, pos)
                pos = pos + 1
                if sep == close then return out end
                if sep ~= "," then fail() end
            end
        end
        for word, v in pairs({ ["true"] = true, ["false"] = false, null = Json.null }) do
            if s:sub(pos, pos + #word - 1) == word then pos = pos + #word return v end
        end
        local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        local n = num and tonumber(num) or fail()
        pos = pos + #num
        return n
    end
    local out = value(0)
    skip()
    if pos <= #s then fail() end
    return out
end

return Json
