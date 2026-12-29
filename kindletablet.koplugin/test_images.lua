-- Plain luajit tests for post pictures: luajit test_images.lua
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

-- normalize_blocks: valid images, dropped images, text order -------------------
local raw_blocks = {
    { kind = "p", text = "Trước" },
    { kind = "image", n = 0, w = 680, h = 383 },
    { kind = "image", n = 1, w = 680, h = 383, text = "ignore" },
    { kind = "image", n = 99, w = 10, h = 20 },
    { kind = "image", n = 100, w = 10, h = 20 },
    { kind = "image", n = -1, w = 10, h = 20 },
    { kind = "image", n = 1.5, w = 10, h = 20 },
    { kind = "image", n = "2", w = 10, h = 20 },
    { kind = "image", n = 2, w = 0, h = 20 },
    { kind = "image", n = 2, w = -5, h = 20 },
    { kind = "image", n = 2, w = 10, h = 0 / 0 },
    { kind = "image", n = 2, w = 10, h = math.huge },
    { kind = "image", n = 2, w = 10001, h = 20 },
    { kind = "image", n = 2 },
    { kind = "image", text = "no number" },
    { kind = "image", n = 0, w = 10000, h = 20 },
    { kind = "p", text = "Sau" },
    "junk",
}
local blocks = Feed.normalize_blocks(raw_blocks)
eq(#blocks, 6, "normalize_blocks keeps text and valid images only")
eq(blocks[1].kind, "p", "first block text")
eq(blocks[1].text, "Trước", "first text value")
eq(blocks[2].kind, "image", "second block image")
eq(blocks[2].n, 0, "image n kept")
eq(blocks[2].w, 680, "image w kept")
eq(blocks[2].h, 383, "image h kept")
eq(blocks[2].text, nil, "image has no text field")
eq(blocks[3].n, 1, "image n 1 with extra text kept")
eq(blocks[4].n, 99, "image n 99 kept")
eq(blocks[5].w, 10000, "image max side accepted")
eq(blocks[6].text, "Sau", "text after images kept")
eq(#Feed.normalize_blocks({ { kind = "image", n = 2 } }, nil), 0, "bad image dropped when no post")

-- normalize_post images list presence and shape ---------------------------------
local no_images = Feed.normalize_post({ id = "123" })
check(no_images.images == nil, "missing images stays nil")
local empty_images = Feed.normalize_post({ id = "123", images = {} })
check(type(empty_images.images) == "table", "empty images list kept")
eq(#empty_images.images, 0, "empty images count")
local with_images = Feed.normalize_post({
    id = 123,
    images = { { url = "https://pbs.twimg.com/a.jpg", video = true, quote = false }, "bad", { video = true } },
})
check(type(with_images.images) == "table", "images list normalized")
eq(#with_images.images, 2, "images junk dropped")
eq(with_images.images[1].url, "https://pbs.twimg.com/a.jpg", "image url kept")
eq(with_images.images[1].video, true, "image video kept")
eq(with_images.images[1].quote, false, "image quote kept")
eq(with_images.images[2].video, true, "image missing flags normalized")
check(Feed.normalize_images("bad") == nil, "non-table images is missing")

-- Plain text for AI summary ignores pictures -----------------------------------
local plain = Feed.post_plain_text({
    { kind = "p", text = "Một" },
    { kind = "image", n = 0, w = 680, h = 383 },
    { kind = "image", n = 1, w = 10, h = 10 },
    { kind = "p", text = "Hai" },
})
eq(plain, "Một\n\nHai", "post_plain_text skips images")

-- Picture boxes: keep shape, cap height, shrink only when needed -----------------
local w, h = Feed.image_box(680, 383, 552, 624)
eq(w, 552, "wide image uses full width")
check(math.abs(h - 552 * 383 / 680) < 0.001, "wide image keeps shape")
w, h = Feed.image_box(383, 680, 552, 624)
check(math.abs(w - 624 * 383 / 680) < 0.001, "tall image shrinks width")
eq(h, 624, "tall image caps height at one page")
check(w < 552, "tall image smaller than column")
w, h = Feed.image_box(100, 100, 552, 624)
eq(w, 552, "square image full width")
eq(h, 552, "square image square")
w, h = Feed.image_box(1000, 1000, 552, 552)
eq(h, 552, "exact ratio cap")
eq(w, 552, "exact ratio cap width")
eq(select("#", Feed.image_box(0, 100, 552, 624)), 2, "invalid image box still returns two values")
w, h = Feed.image_box(0, 100, 552, 624)
eq(w, 0, "zero width gives zero box")
eq(h, 0, "zero width gives zero height")

-- Pagination: a picture is one unsplittable item with a paragraph gap -----------
local lines = {
    { id = "text1", height = 150 },
    { id = "pic", kind = "image", height = 300, gap_before = 10 },
    { id = "text2", height = 100, gap_before = 10 },
}
local pages = Feed.paginate_lines(lines, 450)
eq(#pages, 2, "picture + text take two pages")
eq(#pages[1], 1, "page 1 keeps text before picture")
eq(pages[1][1].id, "text1", "page 1 text id")
eq(#pages[2], 2, "page 2 starts with whole picture")
eq(pages[2][1].id, "pic", "picture is unsplittable and first on page 2")
eq(pages[2][2].id, "text2", "text follows picture")
local pages2 = Feed.paginate_lines({
    { id = "pic", kind = "image", height = 624, gap_before = 20 },
}, 624)
eq(#pages2, 1, "one-page-tall picture fits one page")
eq(#pages2[1], 1, "one-page-tall picture not split")
eq(pages2[1][1].id, "pic", "one-page-tall picture kept")
local with_pic = Feed.paginate_lines({
    { id = "t1", height = 100 },
    { id = "img", kind = "image", height = 200, gap_before = 10 },
    { id = "t2", height = 100, gap_before = 10 },
}, 400)
eq(#with_pic, 2, "picture height reserves space and pushes later text")
eq(#with_pic[1], 2, "page 1 has text and whole picture")
eq(with_pic[1][2].id, "img", "picture stays on page 1 when it fits")
eq(with_pic[2][1].id, "t2", "following text starts page 2")

-- Offline picture file names and atomic save -----------------------------------
local tmp = os.tmpname()
os.remove(tmp)
local path = Cache.image_path(tmp, "1234567890123456789", 0)
eq(path, tmp .. "/posts/1234567890123456789-0.jpg", "image path from numeric id and n")
eq(Cache.image_path(tmp, "1234567890123456789", 99), tmp .. "/posts/1234567890123456789-99.jpg", "image n 99 path")
for _, bad_id in ipairs({ "", "abc", "12/34", "12 34", "12-34", "12.34", "12\0", string.rep("9", 41), nil, 12345 }) do
    check(Cache.image_path(tmp, bad_id, 0) == nil, "image path rejects bad id " .. tostring(bad_id))
end
for _, bad_n in ipairs({ -1, 100, 1.5, "0", nil, 0 / 0, math.huge }) do
    check(Cache.image_path(tmp, "12345", bad_n) == nil, "image path rejects bad n " .. tostring(bad_n))
end
local jpeg = "\255\216\255\224test-jpeg"
check(Cache.save_image(tmp, "12345", 0, jpeg), "save_image writes bytes")
local f = io.open(Cache.image_path(tmp, "12345", 0), "rb")
eq(f and f:read("*a"), jpeg, "saved image bytes exact")
if f then f:close() end
f = io.open(Cache.image_path(tmp, "12345", 0) .. ".tmp", "rb")
check(f == nil, "no temporary image left after save")
if f then f:close() end
check(not Cache.save_image(tmp, "12345", 0, ""), "save_image rejects empty bytes")
check(not Cache.save_image(tmp, "abc", 0, jpeg), "save_image rejects bad id")
check(not Cache.save_image(tmp, "12345", 100, jpeg), "save_image rejects bad n")

-- Saved post keeps pictures and images list; old file has no images field -------
local post = {
    id = "12345", handle = "h", author = "A", time = "2026-12-29T00:00:00.000Z",
    text = "Một", quote = "", article = "", media = true, more = false,
    images = { { url = "u1", video = true, quote = false }, { url = "u2", video = false, quote = true } },
    blocks = {
        { kind = "p", text = "Một" },
        { kind = "image", n = 0, w = 680, h = 383 },
        { kind = "note", text = "Video, xem trên X" },
        { kind = "image", n = 1, w = 383, h = 680 },
    },
}
check(Cache.write_post(tmp, post.id, post), "write_post with pictures")
local saved = Cache.read_post(tmp, post.id)
check(saved and type(saved.images) == "table", "read_post returns images list")
eq(#saved.images, 2, "read_post images count")
eq(saved.images[1].url, "u1", "read_post image url")
eq(saved.images[1].video, true, "read_post image video")
eq(saved.images[2].quote, true, "read_post image quote")
eq(#saved.blocks, 4, "read_post keeps image blocks and note")
eq(saved.blocks[2].kind, "image", "read_post image block kind")
eq(saved.blocks[2].n, 0, "read_post image block n")
eq(saved.blocks[2].w, 680, "read_post image block w")
eq(saved.blocks[2].h, 383, "read_post image block h")
eq(saved.blocks[4].n, 1, "read_post second image n")
local content = io.open(tmp .. "/posts/12345.lua", "rb"):read("*a")
check(content:find("kind = \"image\", n = 0, w = 680, h = 383", 1, true) ~= nil, "saved post file has image block")
check(content:find("images = {", 1, true) ~= nil, "saved post file has images list")

cache_empty = {
    id = "12346", handle = "h", author = "A", time = "",
    text = "x", quote = "", article = "", media = false, more = false, images = {},
    blocks = { { kind = "p", text = "x" } },
}
check(Cache.write_post(tmp, cache_empty.id, cache_empty), "write_post with empty images")
saved = Cache.read_post(tmp, cache_empty.id)
check(type(saved.images) == "table" and #saved.images == 0, "empty images list kept")

local old_post = {
    id = "12347", handle = "h", author = "A", time = "",
    text = "cũ", quote = "", article = "", media = false, more = false,
    blocks = { { kind = "p", text = "cũ" } },
}
check(Cache.write_post(tmp, old_post.id, old_post), "write_post old-style post")
local old_content = io.open(tmp .. "/posts/12347.lua", "rb"):read("*a")
check(old_content:find("images =", 1, true) == nil, "old-style post has no images field")
saved = Cache.read_post(tmp, old_post.id)
check(saved.images == nil, "read_post old post images nil")

-- Removing an old saved post removes its pictures too --------------------------
local old_max = Cache.MAX_POSTS
Cache.MAX_POSTS = 2
check(Cache.save_image(tmp, "20001", 0, jpeg), "image for post 20001 n0")
check(Cache.save_image(tmp, "20001", 2, jpeg), "image for post 20001 n2")
local function small_post(id)
    return { id = id, handle = "h", author = "A", time = "", text = id, quote = "",
        article = "", media = false, more = false, images = {}, blocks = { { kind = "p", text = id } } }
end
check(Cache.write_post(tmp, "20001", small_post("20001")), "write post 20001")
check(Cache.write_post(tmp, "20002", small_post("20002")), "write post 20002")
check(Cache.save_image(tmp, "20002", 0, jpeg), "image for post 20002 n0")
check(Cache.write_post(tmp, "20003", small_post("20003")), "write post 20003 evicts 20001")
check(io.open(tmp .. "/posts/20001.lua", "rb") == nil, "evicted post file removed")
check(io.open(Cache.image_path(tmp, "20001", 0), "rb") == nil, "evicted picture n0 removed")
check(io.open(Cache.image_path(tmp, "20001", 2), "rb") == nil, "evicted picture n2 removed")
check(io.open(tmp .. "/posts/20002.lua", "rb") ~= nil, "newer post kept")
check(io.open(Cache.image_path(tmp, "20002", 0), "rb") ~= nil, "newer post picture kept")
Cache.MAX_POSTS = old_max

os.execute("rm -rf '" .. tmp:gsub("'", "'\\''") .. "'")

print(string.format("image helpers: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
