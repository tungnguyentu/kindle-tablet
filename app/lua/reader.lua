-- The book screen: one chapter at a time is cut into pages. The position is kept as a chapter
-- and a fraction of it, so it stays right after a change of the letter size.
local kt = require("kt")
local Epub = require("epub")
local Feed = require("feed")
local Kit = require("kit")
local Shelf = require("shelf")
local Ui = require("ui")

local UIManager = Ui.UIManager
local Page = Kit.Page
local LEFT, WIDTH, TOP, HEIGHT = 34, 532, 64, 676
local SIZES = { 20, 22, 24, 26, 28, 31, 34, 38 }
local FLASH_EVERY = 8

local Reader = Page:extend{ name = "kt_reader" }

function Reader:init()
    Page.init(self)
    self.ges_events.Tap = { { ges = "tap" } }
    local saved = Shelf.get(self.path) or {}
    self.size = tonumber(Shelf.books.size) or 26
    self.turns = 0
    self.pictures = {}
    self.chapter = 1
    local fraction = 0
    if type(saved.chapter) == "number" and self.book.chapters[saved.chapter] then
        self.chapter, fraction = saved.chapter, tonumber(saved.fraction) or 0
    elseif saved.percent then
        local at = math.min(saved.percent, 0.9999) * self.book.total
        for i, c in ipairs(self.book.chapters) do
            if at >= c.before and at < c.before + c.size then self.chapter, fraction = i, (at - c.before) / c.size end
        end
    end
    self:open_chapter(self.chapter, fraction)
    self:remember()
end

function Reader:style(kind)
    local s = self.size
    if kind == "title" then return math.floor(s * 1.35), true, 1.3, LEFT, WIDTH end
    if kind == "h" then return math.floor(s * 1.12), true, 1.35, LEFT, WIDTH end
    if kind == "quote" then return s, false, 1.5, LEFT + 24, WIDTH - 24 end
    if kind == "note" then return math.max(16, math.floor(s * 0.75)), false, 1.4, LEFT, WIDTH end
    if kind == "code" then return math.max(15, math.floor(s * 0.68)), false, 1.45, LEFT + 8, WIDTH - 16 end
    return s, false, 1.5, LEFT, WIDTH
end

-- Lines of at most width pixels. Words have fixed widths, so each one is measured once.
local function wrap(text, face, width)
    local id, size = face.id, face.size
    local space = kt.text_width(id, size, " ")
    local lines, line, used = {}, {}, 0
    local function push()
        if #line > 0 then lines[#lines + 1] = table.concat(line, " ") end
        line, used = {}, 0
    end
    for word in text:gmatch("%S+") do
        local w = kt.text_width(id, size, word)
        if #line > 0 and used + space + w > width then push() end
        if w > width then
            for _, piece in ipairs(Feed.wrap_code_line(word, width, function(s) return kt.text_width(id, size, s) end)) do
                push()
                line, used = { piece }, kt.text_width(id, size, piece)
            end
        else
            used = used + (#line > 0 and space or 0) + w
            line[#line + 1] = word
        end
    end
    push()
    return lines
end

function Reader:layout(blocks)
    local out, previous = {}, nil
    for _, block in ipairs(blocks) do
        local size, bold, step, x, width = self:style(block.kind)
        local gap = previous and math.floor(self.size * ((previous == "li" and block.kind == "li") and 0.2 or 0.55)) or 0
        if block.kind == "h" and previous then gap = self.size end
        if block.kind == "image" then
            local data = self.book:data(block.src)
            local w, h
            if data then w, h = kt.image_size(data) end
            if w and w >= 24 and h >= 24 then
                -- Small pictures keep their size; large ones fill the column.
                local iw, ih = Feed.image_box(w, h, math.min(WIDTH, w * 1.5), HEIGHT)
                out[#out + 1] = { kind = "image", src = block.src, x = 300 - iw / 2, image_w = iw, image_h = ih, height = ih, gap_before = gap }
                previous = "image"
            end
        else
            local font = block.kind == "code" and "DroidSansMono.ttf" or Kit.FONT_SERIF
            local face = Kit.font_face(font, size, bold)
            if bold then face = { id = face.bold_id, size = face.size } end
            local indent = block.kind == "li" and self.size * 0.8 or 0
            local lines = {}
            if block.kind == "code" then
                for raw in (block.text .. "\n"):gmatch("(.-)\n") do
                    for _, piece in ipairs(Feed.wrap_code_line(raw:gsub("\t", "    "), self:SW(width), function(s) return kt.text_width(face.id, face.size, s) end)) do
                        lines[#lines + 1] = piece
                    end
                end
            else
                lines = wrap(block.text, face, self:SW(width - indent))
            end
            local keep = block.kind == "h" or block.kind == "title"
            for i, line in ipairs(lines) do
                out[#out + 1] = { text = line, x = x + indent, size = size, bold = bold, font = font, height = math.floor(size * step),
                    gap_before = i == 1 and gap or 0, bullet = block.kind == "li" and i == 1, quote = block.kind == "quote", keep = keep }
            end
            if #lines > 0 then previous = block.kind end
        end
    end
    local pages = Feed.paginate_lines(out, HEIGHT)
    if #pages == 0 then pages[1] = {} end
    return pages
end

function Reader:open_chapter(n, fraction)
    self.chapter = n
    self.pages = self:layout(self.book:blocks(n))
    self.page = math.max(1, math.min(#self.pages, math.floor(fraction * #self.pages + 0.001) + 1))
    self:build()
end

function Reader:fraction() return (self.page - 1) / #self.pages end

function Reader:percent()
    local c = self.book.chapters[self.chapter]
    if self.chapter == #self.book.chapters and self.page == #self.pages then return 1 end
    return (c.before + c.size * self:fraction()) / self.book.total
end

function Reader:remember()
    Shelf.set(self.path, { chapter = self.chapter, fraction = self:fraction(), percent = self:percent(), time = os.time(), title = self.book.title })
end

function Reader:build()
    self:clear()
    self:add_icon("home", 24, 16, 28)
    self:tap(8, 0, 64, 56, { on_tap = function() self.plugin:showHome() end })
    self:add_text(self.book.title or self.path:match("([^/]+)%.[^%.]*$"), 72, 37, 17, { max_width = 440 })
    self:add_text("Aa", 576, 38, 22, { align = "right", bold = true })
    self:tap(520, 0, 80, 56, { on_tap = function() self:menu() end })
    local y = TOP
    for i, line in ipairs(self.pages[self.page]) do
        if i > 1 then y = y + (line.gap_before or 0) end
        if line.kind == "image" then
            local item = { kind = "icon", x = self:X(line.x), y = self:Y(y), widget = Ui.ImageWidget:new{
                data = self.book:data(line.src), width = self:SW(line.image_w), height = self:SH(line.image_h) } }
            self.items[#self.items + 1] = item
        else
            local base = Kit.top_baseline(y, line.size, line.height, line.font)
            if line.bullet then self:add_text("•", LEFT + 4, base, line.size) end
            if line.quote then self:add_box(LEFT + 4, y, 3, line.height, { fill = "black" }) end
            self:add_text(line.text, line.x, base, line.size, { bold = line.bold, font = line.font })
        end
        y = y + line.height
    end
    local chapter = self.book.chapters[self.chapter]
    self:add_text(string.format("%d%%", math.floor(self:percent() * 100 + 0.5)), 576, 782, 17, { align = "right", bold = true })
    self:add_text(chapter.title or string.format("Phần %d / %d", self.chapter, #self.book.chapters), 24, 782, 17, { max_width = 400 })
    self:add_text(string.format("%d / %d", self.page, #self.pages), 500, 782, 17, { align = "right" })
end

function Reader:turn(delta)
    local next_page = self.page + delta
    if next_page < 1 then
        if self.chapter == 1 then return end
        self:open_chapter(self.chapter - 1, 0.99999)
    elseif next_page > #self.pages then
        if self.chapter == #self.book.chapters then return end
        self:open_chapter(self.chapter + 1, 0)
    else
        self.page = next_page
        self:build()
    end
    self:remember()
    self.turns = self.turns + 1
    UIManager:setDirty(self, self.turns % FLASH_EVERY == 0 and "full" or "ui")
end

function Reader:onTap(_, ev)
    self:turn(ev.pos.x < self.dimen.w * 0.33 and -1 or 1)
    return true
end
function Reader:onSwipe(_, ev)
    if ev.direction == "west" then self:turn(1) elseif ev.direction == "east" then self:turn(-1) end
    return true
end

function Reader:resize(step)
    local index = 1
    for i, size in ipairs(SIZES) do if size <= self.size then index = i end end
    local new = SIZES[index + step]
    if not new then return end
    local fraction = self:fraction()
    self.size = new
    Shelf.books.size = new
    self:open_chapter(self.chapter, fraction)
    self:remember()
    UIManager:setDirty(self, "ui")
end

function Reader:menu()
    local dialog
    dialog = Ui.ButtonDialog:new{ title = "Trang sách", buttons = {
        { { text = "Chữ nhỏ hơn", callback = function() self:resize(-1) end }, { text = "Chữ to hơn", callback = function() self:resize(1) end } },
        { { text = "Mục lục", callback = function() UIManager:close(dialog) self:contents() end }, { text = "Đóng", callback = function() UIManager:close(dialog) end } },
    } }
    UIManager:show(dialog)
end

-- Contents: nine chapters on a page, opened at the current one.
local Contents = Page:extend{ name = "kt_contents", per_page = 9 }
function Contents:init()
    Page.init(self)
    self.page = math.floor((self.reader.chapter - 1) / self.per_page) + 1
    self:build()
end
function Contents:build()
    self:clear()
    self:add_text("MỤC LỤC", 24, 53, 34, { font = Kit.FONT_PHUDU })
    self:add_icon("close", 544, 24, 32)
    self:tap(520, 8, 80, 56, { on_tap = function() UIManager:close(self) end })
    self:add_line(24, 80, 576, { width = 3 })
    local chapters = self.reader.book.chapters
    self.last = math.ceil(#chapters / self.per_page)
    for row = 1, self.per_page do
        local n = (self.page - 1) * self.per_page + row
        local c = chapters[n]
        if not c then break end
        local y = 84 + (row - 1) * 70
        self:add_text(c.title or ("Phần " .. n), 24, y + 44, 23, { bold = n == self.reader.chapter, max_width = 552 })
        self:add_line(24, y + 69, 576, { width = 1 })
        self:tap(0, y, 600, 70, { on_tap = function()
            UIManager:close(self)
            self.reader:open_chapter(n, 0)
            self.reader:remember()
            UIManager:setDirty(self.reader, "full")
        end })
    end
    self:add_icon("previous", 24, 744, 32)
    self:add_icon("next", 544, 744, 32)
    self:add_text(string.format("Trang %d / %d", self.page, self.last), 300, 768, 20, { align = "center" })
    self:tap(12, 736, 56, 56, { on_tap = function() self:turn(-1) end })
    self:tap(532, 736, 56, 56, { on_tap = function() self:turn(1) end })
end
function Contents:turn(delta)
    local page = self.page + delta
    if page < 1 or page > self.last then return end
    self.page = page
    self:build()
    self:refresh(nil)
end
function Contents:onSwipe(_, ev)
    if ev.direction == "west" then self:turn(1) elseif ev.direction == "east" then self:turn(-1) end
    return true
end

function Reader:contents() UIManager:show(Contents:new{ reader = self, plugin = self.plugin }, "full") end

function Reader:handleSuspend() Shelf.save() end
function Reader:on_closed()
    self:remember()
    Shelf.save()
    self.book:close()
end

return Reader
