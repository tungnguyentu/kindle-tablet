-- Offline files of the reading and chat screens, each in its own file under
-- the KOReader settings directory. Keeps the last feed answer, the last 50
-- opened posts and the current conversation. Plain io only.
local Feed = require("feed")

local Cache = {}
Cache.MAX_POSTS = 50

local function quote(s)
    if type(s) ~= "string" then return '""' end
    return string.format("%q", s)
end

local function boolean(v) return v and "true" or "false" end

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function ensure_dir(dir)
    os.execute("mkdir -p " .. shell_quote(dir) .. " " .. shell_quote(dir .. "/posts"))
end

local function write_file(path, content)
    local tmp = path .. ".tmp"
    local file, err = io.open(tmp, "wb")
    if not file then return false, err end
    local ok, werr = file:write(content)
    if not ok then
        file:close()
        os.remove(tmp)
        return false, werr
    end
    file:flush()
    file:close()
    local renamed, rerr = os.rename(tmp, path)
    if not renamed then
        os.remove(tmp)
        return false, rerr
    end
    return true
end

local function load_lua(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local content = file:read("*a")
    file:close()
    if type(content) ~= "string" or content == "" then return nil end
    local loader = loadstring or load
    local fn = loader(content, "@" .. path)
    if not fn then return nil end
    if setfenv then setfenv(fn, {}) end
    local ok, data = pcall(fn)
    if not ok or type(data) ~= "table" then return nil end
    return data
end

local function valid_feed_name(name)
    return name == "saved" or name == "home"
end

local function valid_post_id(id)
    return type(id) == "string" and #id >= 1 and #id <= 40
        and id:match("^[0-9A-Za-z_-]+$") ~= nil
end

local function valid_image_id(id)
    return type(id) == "string" and #id >= 1 and #id <= 40
        and id:match("^[0-9]+$") ~= nil
end

local function valid_image_n(n)
    return type(n) == "number" and n == n and n >= 0 and n <= 99
        and n == math.floor(n)
end

local function feed_path(dir, name)
    return dir .. "/feed_" .. name .. ".lua"
end

local function post_path(dir, id)
    return dir .. "/posts/" .. id .. ".lua"
end

-- Pictures live beside their saved post, named only by a checked numeric post
-- id and a checked picture number.
function Cache.image_path(dir, id, n)
    if not valid_image_id(id) or not valid_image_n(n) then return nil end
    return dir .. "/posts/" .. id .. "-" .. string.format("%d", n) .. ".jpg"
end

local function remove_images(dir, id)
    if not valid_image_id(id) then return end
    for n = 0, 99 do
        local path = Cache.image_path(dir, id, n)
        if path then os.remove(path) end
    end
end

local function index_path(dir)
    return dir .. "/posts_index.lua"
end

local function chat_path(dir)
    return dir .. "/chat.lua"
end

local function serialize_feed(feed)
    local lines = {
        "return {",
        "  time = " .. string.format("%d", math.floor(tonumber(feed.time) or 0)) .. ",",
        "  posts = {",
    }
    for _, post in ipairs(feed.posts or {}) do
        lines[#lines + 1] = string.format(
            "    { id = %s, handle = %s, author = %s, time = %s, text = %s, quote = %s, article = %s, media = %s, more = %s },",
            post.id and quote(post.id) or "nil", quote(post.handle), quote(post.author),
            quote(post.time), quote(post.text), quote(post.quote), quote(post.article),
            boolean(post.media), boolean(post.more))
    end
    lines[#lines + 1] = "  },"
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

local function serialize_post(post)
    local lines = {
        "return {",
        string.format("  id = %s, handle = %s, author = %s, time = %s,",
            post.id and quote(post.id) or "nil", quote(post.handle), quote(post.author), quote(post.time)),
        string.format("  text = %s, quote = %s, article = %s, media = %s, more = %s,",
            quote(post.text), quote(post.quote), quote(post.article),
            boolean(post.media), boolean(post.more)),
    }
    if type(post.images) == "table" then
        lines[#lines + 1] = "  images = {"
        for _, image in ipairs(post.images) do
            lines[#lines + 1] = string.format(
                "    { url = %s, video = %s, quote = %s },",
                quote(image.url or ""), boolean(image.video), boolean(image.quote))
        end
        lines[#lines + 1] = "  },"
    end
    lines[#lines + 1] = "  blocks = {"
    for _, block in ipairs(post.blocks or {}) do
        if block.kind == "image" then
            lines[#lines + 1] = string.format(
                "    { kind = \"image\", n = %d, w = %s, h = %s },",
                block.n, tostring(block.w), tostring(block.h))
        else
            lines[#lines + 1] = string.format("    { kind = %s, text = %s },",
                quote(block.kind), quote(block.text))
        end
    end
    lines[#lines + 1] = "  },"
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

local function serialize_chat(messages)
    local lines = { "return {", "  messages = {" }
    for _, msg in ipairs(messages) do
        local fields = { "role = " .. quote(msg.role), "text = " .. quote(msg.text) }
        if msg.display and msg.display ~= "" then
            fields[#fields + 1] = "display = " .. quote(msg.display)
        end
        if msg.id and msg.id ~= "" then
            fields[#fields + 1] = "id = " .. quote(msg.id)
        end
        if msg.error and msg.error ~= "" then
            fields[#fields + 1] = "error = " .. quote(msg.error)
            fields[#fields + 1] = "error_kind = " .. quote(msg.error_kind or "host")
        end
        lines[#lines + 1] = "    { " .. table.concat(fields, ", ") .. " },"
    end
    lines[#lines + 1] = "  },"
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

function Cache.read_feed(dir, name)
    if not valid_feed_name(name) then return { time = 0, posts = {} } end
    return Feed.normalize_feed(load_lua(feed_path(dir, name)))
end

function Cache.write_feed(dir, name, feed)
    if not valid_feed_name(name) then return false end
    ensure_dir(dir)
    local normalized = Feed.normalize_feed(feed)
    return write_file(feed_path(dir, name), serialize_feed(normalized))
end

local function read_index(dir)
    local raw = load_lua(index_path(dir))
    local out, seen = {}, {}
    if type(raw) == "table" and type(raw.ids) == "table" then
        for _, id in ipairs(raw.ids) do
            if valid_post_id(id) and not seen[id] then
                seen[id] = true
                out[#out + 1] = id
            end
        end
    end
    return out
end

local function write_index(dir, ids)
    local lines = { "return {", "  ids = {" }
    for _, id in ipairs(ids) do
        lines[#lines + 1] = "    " .. quote(id) .. ","
    end
    lines[#lines + 1] = "  },"
    lines[#lines + 1] = "}"
    return write_file(index_path(dir), table.concat(lines, "\n") .. "\n")
end

local function touch(dir, id)
    local ids = read_index(dir)
    local out = { id }
    for _, old in ipairs(ids) do
        if old ~= id then out[#out + 1] = old end
    end
    while #out > Cache.MAX_POSTS do
        local removed = table.remove(out)
        if valid_post_id(removed) then
            os.remove(post_path(dir, removed))
            remove_images(dir, removed)
        end
    end
    write_index(dir, out)
    return out
end

function Cache.touch_post(dir, id)
    if not valid_post_id(id) then return end
    ensure_dir(dir)
    touch(dir, id)
end

function Cache.read_post(dir, id)
    if not valid_post_id(id) then return nil end
    local raw = load_lua(post_path(dir, id))
    if type(raw) ~= "table" then return nil end
    local post = Feed.normalize_post(raw)
    if not post then return nil end
    if not post.id then post.id = id end
    post.blocks = Feed.normalize_blocks(raw.blocks, post)
    return post
end

-- Save one picture atomically (temporary name first, then rename).
function Cache.save_image(dir, id, n, data)
    local path = Cache.image_path(dir, id, n)
    if not path then return false, "invalid image path" end
    if type(data) ~= "string" or #data == 0 then return false, "empty image" end
    ensure_dir(dir)
    return write_file(path, data)
end

function Cache.write_post(dir, id, post)
    if not valid_post_id(id) or type(post) ~= "table" then return false end
    ensure_dir(dir)
    local saved = Feed.normalize_post(post)
    if not saved then return false end
    saved.id = id
    saved.blocks = Feed.normalize_blocks(post.blocks, saved)
    if not write_file(post_path(dir, id), serialize_post(saved)) then return false end
    touch(dir, id)
    return true
end

function Cache.read_chat(dir)
    local raw = load_lua(chat_path(dir))
    return Feed.normalize_chat(raw or {})
end

function Cache.write_chat(dir, messages)
    ensure_dir(dir)
    local normalized = Feed.normalize_chat({ messages = messages })
    return write_file(chat_path(dir), serialize_chat(normalized))
end

return Cache
