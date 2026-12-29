-- Reading progress of every book, in one small file. Books read in KOReader before keep their percentage.
local Json = require("json")

local Shelf = { books = {}, path = nil }

function Shelf.load(path)
    Shelf.path = path
    local f = io.open(path, "rb")
    if not f then return end
    local ok, data = pcall(Json.decode, f:read("*a"))
    f:close()
    if ok and type(data) == "table" then Shelf.books = data else os.rename(path, path .. ".bad") end
end

function Shelf.save()
    local f = io.open(Shelf.path .. ".new", "wb")
    if not f then return false end
    local ok = f:write(Json.encode(Shelf.books))
    ok = f:close() and ok
    return ok and os.rename(Shelf.path .. ".new", Shelf.path)
end

function Shelf.get(path)
    if Shelf.books[path] then return Shelf.books[path] end
    local stem, ext = path:match("^(.*)%.([^%.]+)$")
    local chunk = stem and loadfile(stem .. ".sdr/metadata." .. ext .. ".lua")
    if not chunk then return nil end
    setfenv(chunk, {})
    local ok, old = pcall(chunk)
    if ok and type(old) == "table" and type(old.percent_finished) == "number" then
        return { percent = old.percent_finished, title = type(old.doc_props) == "table" and type(old.doc_props.title) == "string" and old.doc_props.title or nil }
    end
end

function Shelf.set(path, fields)
    local book = Shelf.books[path] or {}
    for key, value in pairs(fields) do book[key] = value end
    Shelf.books[path] = book
end

-- Newest first.
function Shelf.history()
    local out = {}
    for path, book in pairs(Shelf.books) do
        if type(book) == "table" and book.time then out[#out + 1] = { file = path, time = book.time } end
    end
    table.sort(out, function(a, b) return a.time > b.time end)
    return out
end

return Shelf
