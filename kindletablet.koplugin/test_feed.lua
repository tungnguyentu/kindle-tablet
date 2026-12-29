-- Plain luajit tests for feed.lua and cache.lua: luajit test_feed.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
package.path = dir .. "/?.lua;" .. package.path
local Feed = require("feed")
local Cache = require("offline")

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

-- Age -------------------------------------------------------------------------
local base = 1800000000
eq(Feed.age_text(base - 20 * 60, base), "20 phút", "age 20 minutes")
eq(Feed.age_text(base - 3 * 3600, base), "3 giờ", "age 3 hours")
eq(Feed.age_text(base - 2 * 86400, base), "2 ngày", "age 2 days")
eq(Feed.age_text(base - 30, base), "vừa xong", "age under a minute")
eq(Feed.age_text(base + 100, base), "vừa xong", "age future clamps")
eq(Feed.age_text(nil, base), nil, "age missing time")
eq(Feed.age_text(base - 61 * 60, base), "1 giờ", "age 61 minutes")
eq(Feed.age_text(base - 25 * 3600, base), "1 ngày", "age 25 hours")

-- Age parts for the news margin ------------------------------------------------
local ap = Feed.age_parts(base - 20 * 60, base)
eq(ap.number, "20", "age parts minutes number")
eq(ap.unit, "phút", "age parts minutes unit")
ap = Feed.age_parts(base - 3 * 3600, base)
eq(ap.number, "3", "age parts hours number")
eq(ap.unit, "giờ", "age parts hours unit")
ap = Feed.age_parts(base - 2 * 86400, base)
eq(ap.number, "2", "age parts days number")
eq(ap.unit, "ngày", "age parts days unit")
ap = Feed.age_parts(base - 45 * 86400, base)
eq(ap.number, "1", "age parts months number")
eq(ap.unit, "tháng", "age parts months unit")
ap = Feed.age_parts(base - 400 * 86400, base)
eq(ap.number, "1", "age parts years number")
eq(ap.unit, "năm", "age parts years unit")
check(Feed.age_parts(nil, base) == nil, "age parts missing time")
check(Feed.age_parts(0, base) == nil, "age parts zero time")
ap = Feed.age_parts(base - 30, base)
eq(ap.number, "0", "age parts under a minute")
eq(ap.unit, "phút", "age parts under a minute unit")

-- News title -----------------------------------------------------------------
eq(Feed.news_title({ article = "Tiêu đề", text = "Dòng 1\nDòng 2" }), "Tiêu đề", "news title uses article")
eq(Feed.news_title({ article = "", text = "Dòng 1\nDòng 2" }), "Dòng 1", "news title uses first line")
eq(Feed.news_title({}), "", "news title empty")

-- News byline ----------------------------------------------------------------
eq(Feed.news_byline({ author = "Minh Anh", article = "Dài" }), "Minh Anh, bài dài", "byline long article")
eq(Feed.news_byline({ author = "Hoàng Long", text = "Ngắn" }), "Hoàng Long", "byline short")
eq(Feed.news_byline({}), "Bài viết", "byline empty author")

-- Chat answer blocks ----------------------------------------------------------
local ab = Feed.answer_blocks("Bạn cần 3 bìa đậu.\n1. Nấu cơm trước.\n2) Rán đậu.")
eq(#ab, 3, "answer blocks count")
eq(ab[1].kind, "p", "answer block paragraph")
eq(ab[2].kind, "li", "answer block numbered")
eq(ab[2].number, "1", "answer block number")
eq(ab[2].text, "Nấu cơm trước.", "answer block number text")
eq(ab[3].number, "2", "answer block paren number")
eq(#Feed.answer_blocks("\n\n"), 0, "answer blocks empty")

-- Time parsing is UTC and zone independent -------------------------------------
local stamp = os.time{ year = 2026, month = 12, day = 28, hour = 9, min = 41, sec = 0 }
local iso = os.date("!%Y-%m-%dT%H:%M:%S.000Z", stamp)
eq(Feed.parse_time(iso), stamp, "parse_time UTC round trip")
eq(Feed.parse_time("1970-01-01T00:00:00.000Z"), 0, "parse_time epoch")
eq(Feed.parse_time("bad"), nil, "parse_time bad")
eq(Feed.parse_time(nil), nil, "parse_time nil")
check(Feed.parse_time("2026-13-01T00:00:00Z") == nil, "parse_time month out of range")

-- UTF-8 cut --------------------------------------------------------------------
local viet = "Xin chào thế giới tiếng Việt"
local cut = Feed.cut_utf8(viet, 12)
check(#cut <= 12, "cut within byte limit")
check(viet:sub(1, #cut) == cut, "cut is a prefix")
check(not cut:match("[\192-\255]$"), "cut does not split a lead byte")
local exact = Feed.cut_utf8("aệb", 4) -- a(1) + ệ(3)
eq(exact, "aệ", "cut on a character border")
eq(Feed.cut_utf8(viet, 0), "", "cut zero")
eq(Feed.cut_utf8(viet, 1000), viet, "cut longer limit")
local long = string.rep("ệ", 12000) -- 36000 bytes
local long_cut = Feed.cut_utf8(long, 30000)
check(#long_cut <= 30000 and #long_cut % 3 == 0, "summary limit on UTF-8 border")
eq(#long_cut, 30000, "summary cut uses full room")

-- Emoji cleanup ---------------------------------------------------------------
local clean = Feed.sanitize_text("Xin chào 😀👍🏽! ❤️")
eq(clean, "Xin chào ! ", "emoji removed, text kept")
eq(Feed.sanitize_text("Tiếng Việt, dấu câu: ạ, ơ, ư"), "Tiếng Việt, dấu câu: ạ, ơ, ư",
    "Vietnamese kept")
check(Feed.sanitize_text("a\0b") == "ab", "control byte dropped")

-- Post fields, title and meta --------------------------------------------------
local now = 1800000000
local post = {
    id = "1234567890123456789", handle = "tacgia_1", author = "Tác giả 1",
    time = os.date("!%Y-%m-%dT%H:%M:%S.000Z", now - 20 * 60),
    text = "Bài ngắn.\nDòng hai.", article = "", quote = "", media = false, more = false,
}
eq(Feed.row_title(post), "Bài ngắn.\nDòng hai.", "row title uses post text")
eq(Feed.meta_line(post, now), "Tác giả 1 · 20 phút", "meta line without long")
post.article = "Tiêu đề dài"
eq(Feed.row_title(post), "Tiêu đề dài", "row title prefers article")
eq(Feed.meta_line(post, now), "Tác giả 1 · 20 phút · Bài dài", "meta line with article")
post.article = ""
post.more = true
eq(Feed.meta_line(post, now), "Tác giả 1 · 20 phút · Bài dài", "meta line with more")
post.more = false
post.author = ""
eq(Feed.meta_line(post, now), "@tacgia_1 · 20 phút", "meta uses handle when author empty")
check(Feed.normalize_post("junk") == nil, "normalize_post bad")
check(Feed.normalize_post({ id = 5 }) ~= nil, "normalize_post minimal")
local nf = Feed.normalize_feed({ time = "12", posts = { post, "bad", { text = 4 } } })
eq(nf.time, 12, "normalize_feed time")
eq(#nf.posts, 2, "normalize_feed skips non-tables")

-- Blocks and plain text --------------------------------------------------------
local blocks = Feed.normalize_blocks({
    { kind = "title", text = "T" }, { kind = "h", text = "H" },
    { kind = "p", text = "P" }, { kind = "li", text = "L" },
    { kind = "code", text = "  x = 1\n\n  y = 2" },
    { kind = "quote", text = "Q" }, { kind = "note", text = "N" },
    { kind = "unknown", text = "U" }, "bad", { kind = "p", text = "" },
})
eq(#blocks, 8, "normalize_blocks keeps valid kinds")
eq(blocks[5].text, "  x = 1\n\n  y = 2", "code keeps line breaks and spaces")
eq(blocks[8].kind, "p", "unknown kind becomes p")
local plain = Feed.post_plain_text(blocks)
check(plain:find("T", 1, true) and plain:find("Q", 1, true), "plain text joins blocks")
local question = Feed.summary_question(string.rep("ộ", 20000))
check(question:find("^Tóm tắt bài này trong 5 ý ngắn:\n") ~= nil, "summary prompt prefix")
local body = question:match("\n(.*)$")
check(#body <= 30000 and #body % 3 == 0, "summary text cut on border")

-- Wrapping and line paging -----------------------------------------------------
local function measure(s) return #s * 10 end
local lines = Feed.wrap_text("một hai ba bốn năm sáu bảy", 60, measure)
check(#lines >= 2, "wrap takes several lines")
for _, line in ipairs(lines) do check(measure(line) <= 60, "wrapped line fits") end
local long_word = string.rep("ệ", 10)
local chars = Feed.wrap_text(long_word, 30, measure)
check(#chars >= 4, "long word is broken into chars")
local joined = table.concat(chars)
eq(joined, long_word, "long word keeps all characters")
local code_lines = Feed.wrap_code_line("  abcdef", 30, measure)
eq(table.concat(code_lines), "  abcdef", "code wrap keeps spaces")
eq(#Feed.wrap_code_line("", 30, measure), 1, "blank code line kept")

local page_lines = {}
for i = 1, 10 do
    page_lines[#page_lines + 1] = { id = i, height = 100, gap_before = (i == 1 and 0 or 0) }
end
local pages = Feed.paginate_lines(page_lines, 300)
eq(#pages, 4, "pagination 10 lines of 100 into 300")
eq(#pages[1], 3, "first page 3 lines")
eq(#pages[4], 1, "last page 1 line")
local seen = {}
for _, page in ipairs(pages) do
    local used = 0
    for _, line in ipairs(page) do
        check(not seen[line.id], "line appears once")
        seen[line.id] = true
        used = used + line.height
    end
    check(used <= 300, "page height limit")
end
eq(#seen, 10, "no line lost")
local gapped = {
    { id = 1, height = 100 }, { id = 2, height = 100, gap_before = 50 },
    { id = 3, height = 100 },
}
local gp = Feed.paginate_lines(gapped, 250)
eq(#gp, 2, "gap counts toward page height")
eq(gp[2][1].id, 3, "gap starts next page")
local headed = Feed.paginate_lines({
    { id = 1, height = 100 }, { id = 2, height = 100 }, { id = 3, height = 50, keep = true }, { id = 4, height = 100 },
}, 260)
eq(#headed, 2, "heading: two pages")
eq(headed[2][1].id, 3, "a heading moves to the page of its text")
eq(headed[2][2].id, 4, "text follows its heading")
eq(#Feed.paginate_lines({ { height = 200, keep = true }, { height = 200, keep = true }, { height = 200 } }, 260), 3,
    "long headings lose no line")
local giant = Feed.paginate_lines({ { id = 1, height = 500 } }, 300)
eq(#giant, 1, "line taller than page still on one page")
eq(#giant[1], 1, "giant line not split")

-- Conversation limits ----------------------------------------------------------
local conv = {}
for i = 1, 12 do
    conv[#conv + 1] = { role = "user", text = "hỏi " .. i, id = "abcdef0" .. i }
    if i < 12 then conv[#conv + 1] = { role = "assistant", text = "đáp " .. i } end
end
local payload = Feed.chat_payload(conv)
eq(#payload, 20, "payload capped at 20")
eq(payload[#payload].role, "user", "payload ends with user")
eq(payload[#payload].text, "hỏi 12", "payload last text")
eq(payload[1].role, "assistant", "payload starts with assistant after trim")
check(payload[1].text == "đáp 2", "payload trimmed oldest pair")
local bad = Feed.chat_payload({ { role = "user", text = "a" }, { role = "assistant", text = "b" } })
eq(bad, nil, "payload needs user last")
local clean_bad = Feed.chat_payload({ { role = "assistant", text = "b" }, { role = "user", text = "a" } })
eq(#clean_bad, 2, "payload accepts assistant then user")
local norm = Feed.normalize_chat({ messages = {
    { role = "assistant", text = "mồ côi" },
    { role = "user", text = "câu 😀 hỏi", id = "abcd1234", display = "Tóm tắt: A", error = "lỗi", error_kind = "net" },
    { role = "user", text = "hai" },
    { role = "assistant", text = "trả lời" },
    "junk",
} })
eq(#norm, 2, "normalize_chat alternating only")
eq(norm[1].text, "câu  hỏi", "normalize_chat sanitizes")
eq(norm[1].display, "Tóm tắt: A", "normalize_chat keeps display")
eq(norm[1].error, "lỗi", "normalize_chat keeps error")
eq(norm[1].error_kind, "net", "normalize_chat keeps error kind")
check(Feed.valid_chat_id("abcd1234"), "valid id")
check(not Feed.valid_chat_id("ABC"), "id lowercase only")
local made = Feed.make_chat_id()
check(Feed.valid_chat_id(made), "made id valid")

-- Offline cache files ----------------------------------------------------------
local tmp = os.tmpname()
os.remove(tmp)
local feed_in = { time = 123, posts = { post } }
check(Cache.write_feed(tmp, "saved", feed_in), "cache write feed")
local feed_out = Cache.read_feed(tmp, "saved")
eq(feed_out.time, 123, "cache feed time")
eq(#feed_out.posts, 1, "cache feed posts")
eq(Cache.read_feed(tmp, "home").time, 0, "cache missing feed empty")
local blocks_in = blocks
local post_in = { id = "7777777777777777777", handle = "h", author = "A", time = post.time,
    text = "text", quote = "", article = "", media = false, more = false, blocks = blocks_in }
check(Cache.write_post(tmp, post_in.id, post_in), "cache write post")
local post_out = Cache.read_post(tmp, post_in.id)
eq(post_out.id, post_in.id, "cache post id")
eq(#post_out.blocks, #blocks_in, "cache post blocks")
for i = 1, 51 do
    local id = "1000000000000" .. string.format("%04d", i)
    Cache.write_post(tmp, id, { id = id, handle = "h", author = "A", time = post.time,
        text = "t", quote = "", article = "", media = false, more = false,
        blocks = { { kind = "p", text = "t" } } })
end
check(Cache.read_post(tmp, post_in.id) == nil, "cache keeps only last 50 posts")
local newest = "1000000000000" .. string.format("%04d", 51)
check(Cache.read_post(tmp, newest) ~= nil, "cache newest post present")
local chat_in = { { role = "user", text = "hỏi", id = "abcd1234" }, { role = "assistant", text = "đáp" } }
check(Cache.write_chat(tmp, chat_in), "cache write chat")
local chat_out = Cache.read_chat(tmp)
eq(#chat_out, 2, "cache chat messages")
eq(chat_out[1].id, "abcd1234", "cache chat id")
eq(chat_out[2].text, "đáp", "cache chat answer")
os.execute("rm -rf '" .. tmp:gsub("'", "'\\''") .. "'")

io.write(string.format("%d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
