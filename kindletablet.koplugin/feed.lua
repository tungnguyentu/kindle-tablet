-- Pure helpers for the reading and chat screens: post fields, ages, UTF-8
-- cuts, text wrapping, line paging and conversation limits. No KOReader
-- modules here, so test_feed.lua runs with plain luajit.
local Feed = {}

Feed.MAX_IMAGE_N = 99
Feed.MAX_IMAGE_SIDE = 10000

-- Text helpers ---------------------------------------------------------------

function Feed.trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function newlines(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("\r\n", "\n"):gsub("\r", "\n"))
end

function Feed.clean_text(s)
    return Feed.trim(newlines(s))
end

local function utf8_decode(s, i)
    local b1 = s:byte(i)
    if not b1 then return nil end
    if b1 < 0x80 then return b1, i + 1 end
    local len, cp, min
    if b1 >= 0xC2 and b1 <= 0xDF then
        len, cp, min = 2, b1 - 0xC0, 0x80
    elseif b1 >= 0xE0 and b1 <= 0xEF then
        len, cp, min = 3, b1 - 0xE0, 0x800
    elseif b1 >= 0xF0 and b1 <= 0xF4 then
        len, cp, min = 4, b1 - 0xF0, 0x10000
    else
        return 0xFFFD, i + 1
    end
    if i + len - 1 > #s then return 0xFFFD, i + 1 end
    for k = 1, len - 1 do
        local b = s:byte(i + k)
        if not b or b < 0x80 or b > 0xBF then return 0xFFFD, i + 1 end
        cp = cp * 64 + (b - 0x80)
    end
    if cp < min or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
        return 0xFFFD, i + 1
    end
    return cp, i + len
end

-- Cut a string to at most max_bytes, keeping whole UTF-8 characters.
function Feed.cut_utf8(s, max_bytes)
    if type(s) ~= "string" then return "" end
    max_bytes = math.floor(tonumber(max_bytes) or 0)
    if max_bytes <= 0 then return "" end
    if #s <= max_bytes then return s end
    local out, used, i = {}, 0, 1
    while i <= #s do
        local _, ni = utf8_decode(s, i)
        local n = ni - i
        if used + n > max_bytes then break end
        out[#out + 1] = s:sub(i, ni - 1)
        used = used + n
        i = ni
    end
    return table.concat(out)
end

local function dropped_codepoint(cp)
    return (cp >= 0x1F000 and cp <= 0x1FAFF)
        or (cp >= 0x2600 and cp <= 0x27BF)
        or (cp >= 0x2B00 and cp <= 0x2BFF)
        or (cp >= 0xFE00 and cp <= 0xFE0F)
        or (cp >= 0xE0000 and cp <= 0xE007F)
        or cp == 0x200D or cp == 0x20E3 or cp == 0xFFFD
        or cp == 0x200B or cp == 0xFEFF
        or (cp < 0x20 and cp ~= 9 and cp ~= 10 and cp ~= 13)
        or cp == 0x7F
end

-- Text from the network may hold emoji the e-ink font has no glyph for.
-- Drop those code points and invalid bytes so no empty boxes are drawn.
function Feed.sanitize_text(s)
    if type(s) ~= "string" then return "" end
    local out, i = {}, 1
    while i <= #s do
        local cp, ni = utf8_decode(s, i)
        if not dropped_codepoint(cp) then
            out[#out + 1] = s:sub(i, ni - 1)
        end
        i = ni
    end
    return table.concat(out)
end

-- Time and age ---------------------------------------------------------------

-- ISO 8601 UTC time, e.g. "2026-12-28T02:41:00.000Z", to a unix timestamp.
function Feed.parse_time(s)
    if type(s) ~= "string" then return nil end
    local y, mo, d, h, mi, se =
        s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)")
    if not y then return nil end
    y, mo, d, h, mi, se =
        tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi), tonumber(se)
    if mo < 1 or mo > 12 or d < 1 or d > 31 or h > 23 or mi > 59 or se > 60 then
        return nil
    end
    -- os.time reads the fields as local time; add the zone offset back.
    local local_ts = os.time{ year = y, month = mo, day = d, hour = h, min = mi, sec = se }
    if not local_ts then return nil end
    local lt = os.date("*t", local_ts)
    local ut = os.date("!*t", local_ts)
    local offset = os.difftime(os.time(lt), os.time(ut))
    return local_ts + offset
end

function Feed.age_text(ts, now)
    ts, now = tonumber(ts), tonumber(now)
    if not ts or not now then return nil end
    local diff = now - ts
    if diff < 0 then diff = 0 end
    local minutes = math.floor(diff / 60)
    if minutes < 1 then return "vừa xong" end
    if minutes < 60 then return string.format("%d phút", minutes) end
    local hours = math.floor(minutes / 60)
    if hours < 24 then return string.format("%d giờ", hours) end
    return string.format("%d ngày", math.floor(hours / 24))
end

-- Age split into the number and unit shown in the news margin.
-- Older dates become months and years; a missing or invalid time gives nil.
function Feed.age_parts(ts, now)
    ts, now = tonumber(ts), tonumber(now)
    if not ts or not now or ts <= 0 then return nil end
    local diff = now - ts
    if diff < 0 then diff = 0 end
    local minutes = math.floor(diff / 60)
    if minutes < 60 then
        return { number = tostring(minutes), unit = "phút" }
    end
    local hours = math.floor(minutes / 60)
    if hours < 24 then
        return { number = tostring(hours), unit = "giờ" }
    end
    local days = math.floor(hours / 24)
    if days < 30 then
        return { number = tostring(days), unit = "ngày" }
    end
    if days < 365 then
        return { number = tostring(math.floor(days / 30)), unit = "tháng" }
    end
    return { number = tostring(math.max(1, math.floor(days / 365))), unit = "năm" }
end

function Feed.author_of(post)
    if type(post) ~= "table" then return "" end
    local author = Feed.trim(Feed.sanitize_text(post.author))
    if author ~= "" then return author end
    local handle = Feed.trim(Feed.sanitize_text(post.handle))
    if handle ~= "" then return "@" .. handle end
    return ""
end

function Feed.is_long(post)
    if type(post) ~= "table" then return false end
    return Feed.clean_text(Feed.sanitize_text(post.article)) ~= "" or post.more == true
end

function Feed.row_title(post)
    if type(post) ~= "table" then return "" end
    local article = Feed.clean_text(Feed.sanitize_text(post.article))
    if article ~= "" then return article end
    return Feed.clean_text(Feed.sanitize_text(post.text))
end

-- News list title: the article title, or the first paragraph of a short post.
function Feed.news_title(post)
    if type(post) ~= "table" then return "" end
    local article = Feed.clean_text(Feed.sanitize_text(post.article))
    if article ~= "" then return article end
    local text = Feed.clean_text(Feed.sanitize_text(post.text))
    local first = text:match("^[^\n]*") or ""
    return Feed.trim(first)
end

-- The line under a news title: author, with ", bài dài" for a full article.
function Feed.news_byline(post)
    if type(post) ~= "table" then return "Bài viết" end
    local author = Feed.author_of(post)
    if author == "" then author = "Bài viết" end
    if Feed.is_long(post) then return author .. ", bài dài" end
    return author
end

function Feed.meta_line(post, now)
    if type(post) ~= "table" then return "" end
    local parts = {}
    local author = Feed.author_of(post)
    if author ~= "" then parts[#parts + 1] = author end
    local age = Feed.age_text(Feed.parse_time(post.time), now)
    if age then parts[#parts + 1] = age end
    if Feed.is_long(post) then parts[#parts + 1] = "Bài dài" end
    return table.concat(parts, " · ")
end

-- Post fields ----------------------------------------------------------------

function Feed.normalize_post(raw)
    if type(raw) ~= "table" then return nil end
    local function str(value)
        if type(value) ~= "string" then return "" end
        return Feed.sanitize_text(newlines(value))
    end
    local id = raw.id
    if type(id) == "number" then
        id = string.format("%.0f", id)
    elseif type(id) ~= "string" then
        id = nil
    end
    if id then
        id = Feed.trim(id)
        if id == "" then id = nil end
    end
    local time = raw.time
    if type(time) ~= "string" then time = "" end
    return {
        id = id,
        handle = Feed.trim(str(raw.handle)),
        author = Feed.trim(str(raw.author)),
        time = Feed.trim(time),
        text = str(raw.text),
        quote = str(raw.quote),
        article = str(raw.article),
        media = raw.media == true,
        more = raw.more == true,
        images = Feed.normalize_images(raw.images),
    }
end

-- A missing images list (nil) means a post saved by an older version; an
-- empty list means a newer saved post that has no pictures.
function Feed.normalize_images(raw)
    if type(raw) ~= "table" then return nil end
    local out = {}
    for _, item in ipairs(raw) do
        if type(item) == "table" then
            local image = { video = item.video == true, quote = item.quote == true }
            if type(item.url) == "string" then image.url = Feed.trim(item.url) end
            out[#out + 1] = image
        end
    end
    return out
end

function Feed.normalize_feed(raw)
    local out = { time = 0, posts = {} }
    if type(raw) ~= "table" then return out end
    local t = tonumber(raw.time)
    if t and t == t and t > 0 and t < math.huge then
        out.time = math.floor(t)
    end
    if type(raw.posts) == "table" then
        for _, item in ipairs(raw.posts) do
            local post = Feed.normalize_post(item)
            if post then out.posts[#out.posts + 1] = post end
        end
    end
    return out
end

local BLOCK_KINDS = {
    title = true, h = true, p = true, li = true,
    code = true, quote = true, note = true,
}

local function split_lines(text)
    local out, pos = {}, 1
    while true do
        local nl = text:find("\n", pos, true)
        if not nl then
            out[#out + 1] = text:sub(pos)
            break
        end
        out[#out + 1] = text:sub(pos, nl - 1)
        pos = nl + 1
    end
    return out
end
Feed.split_lines = split_lines

local function blocks_from_post(post)
    local out = {}
    local article = Feed.clean_text(post.article or "")
    if article ~= "" then out[#out + 1] = { kind = "title", text = article } end
    local text = newlines(post.text or "")
    for line in text:gmatch("[^\n]+") do
        local clean = Feed.trim(Feed.sanitize_text(line))
        if clean ~= "" then out[#out + 1] = { kind = "p", text = clean } end
    end
    local quote = Feed.clean_text(post.quote or "")
    if quote ~= "" then out[#out + 1] = { kind = "quote", text = quote } end
    if post.media == true then
        out[#out + 1] = { kind = "note", text = "Bài có ảnh hoặc video, chỉ xem được trên X" }
    end
    return out
end

local function valid_side(v)
    return type(v) == "number" and v == v and v > 0 and v < math.huge
        and v <= Feed.MAX_IMAGE_SIDE
end

function Feed.image_block_valid(block)
    if type(block) ~= "table" or block.kind ~= "image" then return false end
    local n = block.n
    if type(n) ~= "number" or n ~= n or n < 0 or n > Feed.MAX_IMAGE_N
        or n ~= math.floor(n) then
        return false
    end
    return valid_side(block.w) and valid_side(block.h)
end

-- Fit an image into a column and a page height without changing its shape.
function Feed.image_box(w, h, max_width, max_height)
    w, h = tonumber(w), tonumber(h)
    if not w or not h or w <= 0 or h <= 0 then return 0, 0 end
    local out_w = max_width
    local out_h = out_w * h / w
    if out_h > max_height then
        out_h = max_height
        out_w = out_h * w / h
    end
    return out_w, out_h
end

function Feed.normalize_blocks(raw_blocks, post)
    local out = {}
    if type(raw_blocks) == "table" then
        for _, block in ipairs(raw_blocks) do
            if type(block) == "table" and block.kind == "image" then
                if Feed.image_block_valid(block) then
                    out[#out + 1] = {
                        kind = "image",
                        n = math.floor(block.n),
                        w = block.w,
                        h = block.h,
                    }
                end
            elseif type(block) == "table" and type(block.text) == "string" then
                local kind = BLOCK_KINDS[block.kind] and block.kind or "p"
                local text = newlines(block.text)
                if kind ~= "code" then text = Feed.clean_text(text) else
                    text = text:gsub("%s+$", "")
                end
                text = Feed.sanitize_text(text)
                if text ~= "" then out[#out + 1] = { kind = kind, text = text } end
            end
        end
    end
    if #out > 0 then return out end
    if type(post) == "table" then
        local fallback = blocks_from_post(post)
        for _, block in ipairs(fallback) do
            local text = Feed.sanitize_text(block.text)
            if text ~= "" then out[#out + 1] = { kind = block.kind, text = text } end
        end
    end
    return out
end

function Feed.post_plain_text(blocks, post)
    local parts = {}
    if type(blocks) == "table" then
        for _, block in ipairs(blocks) do
            if type(block) == "table" and block.kind ~= "image"
                and type(block.text) == "string" and block.text ~= "" then
                parts[#parts + 1] = block.text
            end
        end
    end
    if #parts == 0 and type(post) == "table" then
        local fallback = blocks_from_post(post)
        for _, block in ipairs(fallback) do parts[#parts + 1] = block.text end
    end
    return table.concat(parts, "\n\n")
end

function Feed.summary_question(plain_text)
    return "Tóm tắt bài này trong 5 ý ngắn:\n" .. Feed.cut_utf8(plain_text or "", 30000)
end

-- Text wrapping and line paging ---------------------------------------------

local function wrap_chars(word, max_width, measure)
    local chunks, current = {}, ""
    local i = 1
    while i <= #word do
        local _, ni = utf8_decode(word, i)
        local ch = word:sub(i, ni - 1)
        local candidate = current .. ch
        if current ~= "" and measure(candidate) > max_width then
            chunks[#chunks + 1] = current
            current = ch
        else
            current = candidate
        end
        i = ni
    end
    if current ~= "" then chunks[#chunks + 1] = current end
    return chunks
end

-- Word-wrap prose to max_width; measure(string) returns the pixel width.
function Feed.wrap_text(text, max_width, measure)
    if type(text) ~= "string" or text == "" then return {} end
    local lines, line = {}, ""
    local words = {}
    for word in text:gmatch("%S+") do words[#words + 1] = word end
    for _, word in ipairs(words) do
        local candidate = line == "" and word or (line .. " " .. word)
        if measure(candidate) <= max_width then
            line = candidate
        else
            if line ~= "" then lines[#lines + 1] = line end
            if measure(word) <= max_width then
                line = word
            else
                local chunks = wrap_chars(word, max_width, measure)
                for i = 1, #chunks - 1 do lines[#lines + 1] = chunks[i] end
                line = chunks[#chunks] or ""
            end
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

-- Break one line of code to width by characters, keeping its spaces.
function Feed.wrap_code_line(line, max_width, measure)
    line = type(line) == "string" and line or ""
    if line == "" then return { "" } end
    local out, current = {}, ""
    local i = 1
    while i <= #line do
        local _, ni = utf8_decode(line, i)
        local ch = line:sub(i, ni - 1)
        local candidate = current .. ch
        if current ~= "" and measure(candidate) > max_width then
            out[#out + 1] = current
            current = ch
        else
            current = candidate
        end
        i = ni
    end
    out[#out + 1] = current
    return out
end

function Feed.truncate_to_width(text, max_width, measure, ellipsis)
    text = type(text) == "string" and text or ""
    ellipsis = ellipsis or "…"
    if measure(text) <= max_width then return text end
    local best, i = "", 1
    while i <= #text do
        local _, ni = utf8_decode(text, i)
        local candidate = best .. text:sub(i, ni - 1)
        if measure(candidate .. ellipsis) > max_width then break end
        best = candidate
        i = ni
    end
    return best .. ellipsis
end

-- Put pre-wrapped lines on pages by height; a line is never split.
-- Each line has height and optional gap_before (ignored at the top of a page).
-- Lines with keep (headings) at the end of a page move on with the next line.
function Feed.paginate_lines(lines, page_height)
    page_height = math.max(1, tonumber(page_height) or 1)
    local pages, page, used = {}, nil, 0
    for _, line in ipairs(lines or {}) do
        local height = tonumber(line.height) or 1
        local gap = tonumber(line.gap_before) or 0
        local need = height + (page and page[#page] and gap or 0)
        if page and used + need > page_height then
            local moved = {}
            while #page > 1 and page[#page].keep do table.insert(moved, 1, table.remove(page)) end
            if page[1].keep and #page == 1 then page, moved = {}, { page[1], unpack(moved) } end
            if #page > 0 then pages[#pages + 1] = page end
            page, used = nil, 0
            need = height
            local moved_height = 0
            for i, item in ipairs(moved) do
                moved_height = moved_height + (tonumber(item.height) or 1) + (i > 1 and tonumber(item.gap_before) or 0)
            end
            if #moved > 0 and moved_height + gap + height <= page_height then
                page, used, need = moved, moved_height, height + gap
            elseif #moved > 0 then -- too large to stay together
                pages[#pages + 1] = moved
            end
        end
        if not page then page = {} end
        page[#page + 1] = line
        used = used + need
    end
    if page and #page > 0 then pages[#pages + 1] = page end
    return pages
end

-- Conversation helpers -------------------------------------------------------

function Feed.valid_chat_id(id)
    return type(id) == "string" and #id >= 8 and #id <= 32 and id:match("^[a-z0-9]+$") ~= nil
end

function Feed.make_chat_id()
    local alphabet = "abcdefghijklmnopqrstuvwxyz0123456789"
    local bytes
    local file = io.open("/dev/urandom", "rb")
    if file then
        bytes = file:read(16)
        file:close()
    end
    if type(bytes) ~= "string" or #bytes < 12 then
        bytes = ""
        for _ = 1, 16 do
            bytes = bytes .. string.char(math.random(0, 255))
        end
    end
    local out = {}
    for i = 1, 16 do
        local b = bytes:byte(i) or 0
        local pos = (b % #alphabet) + 1
        out[#out + 1] = alphabet:sub(pos, pos)
    end
    return table.concat(out)
end

-- Keep the last 20 messages of an alternating conversation ending with the
-- user. Returns plain {role, text} rows for the host, or nil if none fit.
function Feed.chat_payload(messages)
    if type(messages) ~= "table" then return nil end
    local out = {}
    local expected = "user"
    for i = #messages, 1, -1 do
        if #out >= 20 then break end
        local message = messages[i]
        if type(message) ~= "table" or message.role ~= expected
            or type(message.text) ~= "string" or Feed.trim(message.text) == "" then
            break
        end
        out[#out + 1] = { role = message.role, text = message.text }
        expected = expected == "user" and "assistant" or "user"
    end
    if #out == 0 or out[1].role ~= "user" then return nil end
    local ordered = {}
    for i = #out, 1, -1 do ordered[#ordered + 1] = out[i] end
    return ordered
end

-- Split a chat answer into paragraphs and numbered steps. Pure structure;
-- ChatView wraps each block with the measured font width.
function Feed.answer_blocks(text)
    local out = {}
    local clean = Feed.clean_text(Feed.sanitize_text(text))
    for _, line in ipairs(Feed.split_lines(clean)) do
        local trimmed = Feed.trim(line)
        if trimmed ~= "" then
            local number, rest = trimmed:match("^(%d+)[%.%)]%s*(.+)$")
            if number and rest and rest ~= "" then
                out[#out + 1] = { kind = "li", number = number, text = rest }
            else
                out[#out + 1] = { kind = "p", text = trimmed }
            end
        end
    end
    return out
end

function Feed.normalize_chat(raw)
    local list = raw
    if type(raw) == "table" and type(raw.messages) == "table" then list = raw.messages end
    if type(list) ~= "table" then return {} end
    local out = {}
    local expected = "user"
    for _, item in ipairs(list) do
        if type(item) == "table" and item.role == expected and type(item.text) == "string" then
            local text = Feed.clean_text(Feed.sanitize_text(item.text))
            if text ~= "" then
                local msg = { role = item.role, text = text }
                if item.role == "user" then
                    if type(item.display) == "string" then
                        local display = Feed.clean_text(Feed.sanitize_text(item.display))
                        if display ~= "" then msg.display = display end
                    end
                    if Feed.valid_chat_id(item.id) then msg.id = item.id end
                    if type(item.error) == "string" and item.error ~= "" then
                        msg.error = item.error
                        msg.error_kind = item.error_kind == "net" and "net" or "host"
                    end
                end
                out[#out + 1] = msg
                expected = expected == "user" and "assistant" or "user"
            end
        end
    end
    return out
end

return Feed
