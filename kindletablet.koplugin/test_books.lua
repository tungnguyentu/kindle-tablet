-- Plain luajit tests for the book list helpers in store.lua: luajit test_books.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
local Store = dofile(dir .. "/store.lua")

local passed, failed = 0, 0
local function check(cond, name)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.write("FAIL: ", name, "\n")
    end
end
local function eq(a, b, name)
    check(a == b, string.format("%s (got %s, want %s)", name, tostring(a), tostring(b)))
end

-- Filter ----------------------------------------------------------------------
check(Store.book_name_ok("Sách hay.epub"), "epub allowed")
check(Store.book_name_ok("notes.TXT"), "TXT extension allowed")
check(Store.book_name_ok("a.b.pdf"), "pdf with dots allowed")
check(not Store.book_name_ok(".hidden.epub"), "dot file skipped")
check(not Store.book_name_ok("book.sdr"), "sdr skipped")
check(not Store.book_name_ok("cover.png"), "image skipped")
check(not Store.book_name_ok("cover.JPG"), "image uppercase skipped")
check(not Store.book_name_ok("archive.zip"), "zip skipped")
check(not Store.book_name_ok("comic.cbz"), "cbz skipped")
check(not Store.book_name_ok("book.txt.zip"), "txt.zip archive skipped")
check(not Store.book_name_ok("page.html"), "html skipped")
check(not Store.book_name_ok("log.lua"), "lua skipped")
check(not Store.book_name_ok("broken.log"), "log skipped")
check(not Store.book_name_ok("kindle.kfx"), "kfx skipped")
check(not Store.book_name_ok("noext"), "no extension skipped")
check(Store.book_file_ok("a.epub", true), "file ok with provider")
check(not Store.book_file_ok("a.epub", false), "file skipped without provider")
check(not Store.book_file_ok("cover.png", true), "image rejected even with provider")
eq(Store.book_type("/docs/a/b.TXT"), "TXT", "type uppercase")
eq(Store.book_type("a.epub"), "EPUB", "type epub")

-- Title -----------------------------------------------------------------------
eq(Store.book_title("/docs/Sach_Hay_Lam.epub"), "Sach Hay Lam", "title from file name")
eq(Store.book_title("/docs/tieng_viet.pdf", { title = "  Tên thật  " }), "Tên thật", "title from doc_props")
eq(Store.book_title("/docs/a.txt", { title = " " }), "a", "blank doc_props falls back to name")
eq(Store.book_title("/docs/a.txt", { display_title = "Hiển thị" }), "Hiển thị", "display_title fallback")
eq(Store.book_title("/docs/a.txt", "bad"), "a", "bad props ignored")
eq(Store.book_title("/docs/noext"), "noext", "no extension kept")
eq(Store.book_title("/docs/one_two_three.fb2"), "one two three", "underscores are spaces")

-- Percent ---------------------------------------------------------------------
eq(Store.book_percent(0.34), 34, "percent 34")
eq(Store.book_percent(0.344), 34, "percent rounds down")
eq(Store.book_percent(0.345), 35, "percent rounds up")
eq(Store.book_percent(1), 100, "percent finished")
eq(Store.book_percent(1.5), 100, "percent clamped high")
eq(Store.book_percent(0), 0, "percent zero")
check(Store.book_percent(nil) == nil, "percent nil")
check(Store.book_percent("0.5") == nil, "percent string nil")
check(Store.book_percent(-0.1) == nil, "percent negative nil")
check(Store.book_percent(0 / 0) == nil, "percent nan nil")
eq(Store.book_meta("epub", 34), "EPUB · Đã đọc 34%", "meta with percent")
eq(Store.book_meta("txt", nil), "TXT", "meta without percent")

-- Order: history newest first, then other books by title ----------------------
local books = {
    { path = "/d/zeta.epub", title = "zeta" },
    { path = "/d/Alpha.txt", title = "Alpha" },
    { path = "/d/old.pdf", title = "old" },
    { path = "/d/new.mobi", title = "new" },
    { path = "/d/beta.epub", title = "beta" },
}
local ordered = Store.book_order(books, { "/d/new.mobi", "/d/old.pdf", "/d/gone.epub" })
eq(ordered[1].path, "/d/new.mobi", "newest history book first")
eq(ordered[2].path, "/d/old.pdf", "older history book second")
eq(ordered[3].path, "/d/Alpha.txt", "other book sorted case-insensitively 1")
eq(ordered[4].path, "/d/beta.epub", "other book sorted 2")
eq(ordered[5].path, "/d/zeta.epub", "other book sorted 3")
eq(books[1].path, "/d/zeta.epub", "order keeps input list")
local no_history = Store.book_order(books, {})
eq(no_history[1].path, "/d/Alpha.txt", "no history ordered by title")
local derived = {
    { path = "/d/bo_sach.txt" },
    { path = "/d/an_sach.txt" },
}
local d = Store.book_order(derived, { "/d/bo_sach.txt" })
eq(d[1].path, "/d/bo_sach.txt", "history first uses path")
eq(d[2].path, "/d/an_sach.txt", "rest after history")
local tie = Store.book_order({
    { path = "/d/b.epub", title = "Same" },
    { path = "/d/a.epub", title = "same" },
}, {})
eq(tie[1].path, "/d/a.epub", "tie sorted by path")

print(string.format("book helpers: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
