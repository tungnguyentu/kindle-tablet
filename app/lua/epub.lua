-- Books as plain blocks of text and pictures: EPUB and TXT. The blocks have the kinds that posts
-- use: title, h, p, li, quote, code, and image with a source name.
local kt = require("kt")
local utf8 = require("json").utf8

local Epub = {}

-- Zip ---------------------------------------------------------------------------

local function le(s, at, n)
    local v = 0
    for i = n - 1, 0, -1 do v = v * 256 + (s:byte(at + i) or 0) end
    return v
end

local Zip = {}
Zip.__index = Zip
function Epub.open_zip(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end")
    local tail_len = math.min(size, 65557)
    f:seek("set", size - tail_len)
    local tail = f:read(tail_len) or ""
    local at
    for i = #tail - 21, 1, -1 do
        if tail:sub(i, i + 3) == "PK\5\6" then at = i break end
    end
    if not at then f:close() return nil end
    f:seek("set", le(tail, at + 16, 4))
    local dir = f:read(le(tail, at + 12, 4)) or ""
    local zip, pos = setmetatable({ file = f, entries = {} }, Zip), 1
    while dir:sub(pos, pos + 3) == "PK\1\2" do
        local n, m, k = le(dir, pos + 28, 2), le(dir, pos + 30, 2), le(dir, pos + 32, 2)
        zip.entries[dir:sub(pos + 46, pos + 45 + n)] = {
            method = le(dir, pos + 10, 2), packed = le(dir, pos + 20, 4), size = le(dir, pos + 24, 4), offset = le(dir, pos + 42, 4),
        }
        pos = pos + 46 + n + m + k
    end
    return zip
end
function Zip:read(name)
    local e = self.entries[name]
    if not e then return nil end
    self.file:seek("set", e.offset)
    local head = self.file:read(30)
    if not head or #head < 30 then return nil end
    self.file:seek("cur", le(head, 27, 2) + le(head, 29, 2))
    local data = e.packed > 0 and self.file:read(e.packed) or ""
    if not data or #data < e.packed then return nil end
    if e.method == 0 then return data end
    if e.method == 8 then return kt.inflate(data, e.size) end
end
function Zip:close() self.file:close() end

-- XML and HTML ---------------------------------------------------------------------

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", ndash = "–", mdash = "—", hellip = "…",
    lsquo = "‘", rsquo = "’", ldquo = "“", rdquo = "”", bull = "•", middot = "·", copy = "©", times = "×", laquo = "«", raquo = "»" }
local function unescape(s)
    return (s:gsub("&(#?)([%w]+);", function(hash, name)
        if hash == "#" then
            local cp = name:match("^[xX]") and tonumber(name:sub(2), 16) or tonumber(name)
            return cp and cp > 0 and cp < 0x110000 and utf8(cp) or ""
        end
        return ENTITIES[name]
    end))
end
Epub.unescape = unescape

local function attr(tag, name)
    local v = tag:match("[%s:]" .. name .. '%s*=%s*"([^"]*)"') or tag:match("[%s:]" .. name .. "%s*=%s*'([^']*)'")
    return v and unescape(v)
end

local function join(base, path)
    path = path:gsub("#.*$", ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    local parts = {}
    for part in ((path:sub(1, 1) == "/" and "" or base) .. path):gmatch("[^/]+") do
        if part == ".." then table.remove(parts) elseif part ~= "." then parts[#parts + 1] = part end
    end
    return table.concat(parts, "/")
end

local BLOCK = { p = "p", div = "p", section = "p", article = "p", figure = "p", figcaption = "note", td = "p", tr = "p", table = "p",
    ul = "p", ol = "p", dl = "p", dt = "p", dd = "p", aside = "p", header = "p", footer = "p", body = "p", hr = "p", nav = "p",
    h1 = "title", h2 = "h", h3 = "h", h4 = "h", h5 = "h", h6 = "h", li = "li", blockquote = "quote", pre = "code" }
local INSIDE = { li = true, blockquote = true, figcaption = true }

function Epub.html_blocks(html, base)
    html = html:gsub("<!%-%-.-%-%->", ""):gsub("<[?!][^>]*>", "")
    for _, name in ipairs({ "head", "script", "style" }) do html = html:gsub("<" .. name .. "[%s>].-</" .. name .. "%s*>", "") end
    local out, text, kinds = {}, {}, {}
    local pre = false
    local function kind()
        return kinds[#kinds] and kinds[#kinds].kind or "p"
    end
    local function flush()
        local s = table.concat(text)
        text = {}
        if pre then s = s:gsub("^\n+", ""):gsub("%s+$", "")
        else
            s = s:gsub("[ \t\r\n]+", " "):gsub("^ ", ""):gsub(" $", ""):gsub(" ?\1 ?", "\n"):gsub("^\n+", ""):gsub("\n+$", "")
        end
        if s == "" then return end
        for part in (pre and s .. "\0" or s .. "\n"):gmatch(pre and "(.-)%z" or "(.-)\n") do
            if part ~= "" then out[#out + 1] = { kind = kind(), text = part } end
        end
    end
    local pos = 1
    while true do
        local a, b, slash, name, rest = html:find("<(/?)([%w:]+)(.-)>", pos)
        text[#text + 1] = unescape(html:sub(pos, (a or #html + 1) - 1))
        if not a then break end
        name = name:lower():gsub("^.*:", "")
        if name == "br" then
            text[#text + 1] = pre and "\n" or "\1"
        elseif name == "img" or name == "image" then
            flush()
            local src = attr(rest, "src") or attr(rest, "href")
            if src then out[#out + 1] = { kind = "image", src = join(base or "", src) } end
        elseif BLOCK[name] then
            flush()
            if slash == "/" then
                for i = #kinds, 1, -1 do
                    if kinds[i].name == name then
                        for _ = i, #kinds do table.remove(kinds) end
                        break
                    end
                end
                if name == "pre" then pre = false end
            elseif rest:sub(-1) ~= "/" and name ~= "hr" then
                local k = BLOCK[name]
                -- A paragraph inside a quote or a list item keeps the look of its parent.
                if k == "p" and kinds[#kinds] and (INSIDE[kinds[#kinds].name] or kinds[#kinds].inherit) then
                    kinds[#kinds + 1] = { name = name, kind = kinds[#kinds].kind, inherit = true }
                else
                    kinds[#kinds + 1] = { name = name, kind = k }
                end
                if name == "pre" then pre = true end
            end
        end
        pos = b + 1
    end
    flush()
    return out
end

-- Books ---------------------------------------------------------------------------------

local Book = {}
Book.__index = Book

local function toc_titles(zip, opf, base, manifest)
    local titles, entries = {}, {}
    local function add(src, title, from)
        title = unescape((title:gsub("<[^>]+>", ""))):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        local name = join(from, src)
        if title ~= "" and not titles[name] then titles[name] = title entries[#entries + 1] = name end
    end
    for _, item in pairs(manifest) do
        local data = (item.type == "application/x-dtbncx+xml" or (item.props or ""):find("nav", 1, true)) and zip:read(item.path)
        if data then
            local from = item.path:match("^(.*/)") or ""
            for label, src in data:gmatch("<navLabel>.-<text>(.-)</text>.-<content[^>]-src=\"([^\"]+)\"") do add(src, label, from) end
            for src, label in data:gmatch("<a[^>]-href=\"([^\"]+)\"[^>]*>(.-)</a>") do add(src, label, from) end
        end
    end
    return titles
end

function Epub.open(path)
    if path:lower():match("%.txt$") then return Epub.open_text(path) end
    local zip = Epub.open_zip(path)
    if not zip then return nil end
    local box = zip:read("META-INF/container.xml") or ""
    local opf_name = box:match('full%-path%s*=%s*"([^"]+)"') or box:match("full%-path%s*=%s*'([^']+)'")
    local opf = opf_name and zip:read(opf_name)
    if not opf then zip:close() return nil end
    local base = opf_name:match("^(.*/)") or ""
    local manifest, chapters, total = {}, {}, 0
    for tag in opf:gmatch("<[%w:]*item%s([^>]+)>") do
        tag = " " .. tag
        local id, href = attr(tag, "id"), attr(tag, "href")
        if id and href then manifest[id] = { path = join(base, href), type = attr(tag, "media%-type"), props = attr(tag, "properties") } end
    end
    local titles = toc_titles(zip, opf, base, manifest)
    for tag in opf:gmatch("<[%w:]*itemref%s([^>]+)>") do
        local item = manifest[attr(" " .. tag, "idref") or ""]
        local entry = item and zip.entries[item.path]
        if entry then
            chapters[#chapters + 1] = { path = item.path, size = entry.size, before = total, title = titles[item.path] }
            total = total + entry.size
        end
    end
    if #chapters == 0 then zip:close() return nil end
    local title = opf:match("<dc:title[^>]*>(.-)</dc:title>")
    return setmetatable({ zip = zip, chapters = chapters, total = math.max(1, total), title = title and unescape(title) }, Book)
end

-- A text file becomes chapters of about 40 KB, cut between paragraphs.
function Epub.open_text(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a"):gsub("^\239\187\191", ""):gsub("\r\n?", "\n")
    f:close()
    local chapters, pos = {}, 1
    while pos <= #data do
        local cut = #data
        if #data - pos > 40000 then
            local _, b = data:find("\n+", pos + 40000)
            cut = b or #data
        end
        chapters[#chapters + 1] = { text = data:sub(pos, cut), size = cut - pos + 1, before = pos - 1 }
        pos = cut + 1
    end
    if #chapters == 0 then chapters[1] = { text = "", size = 1, before = 0 } end
    return setmetatable({ chapters = chapters, total = math.max(1, #data) }, Book)
end

function Book:blocks(n)
    local chapter = self.chapters[n]
    if chapter.text then
        local out = {}
        for line in (chapter.text .. "\n"):gmatch("(.-)\n") do
            if line:find("%S") then out[#out + 1] = { kind = "p", text = line } end
        end
        return out
    end
    local html = self.zip:read(chapter.path)
    if not html then return { { kind = "note", text = "Không đọc được phần này." } } end
    return Epub.html_blocks(html, chapter.path:match("^(.*/)") or "")
end
function Book:data(name) return self.zip and self.zip:read(name) end
function Book:close() if self.zip then self.zip:close() self.zip = nil end end

return Epub
