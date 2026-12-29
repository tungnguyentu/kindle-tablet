-- Book list: the first book of page 1 is featured when it was started;
-- other books are rows. Sidecars are read only for visible rows.
local logger = require("logger")

local Kit = require("kit")
local Library = require("library")
local Store = require("store")

local Page = Kit.Page
local ROW_H = 88
local FEATURE_H = 176

local BooksView = Page:extend{ name = "kt_books" }

local function status_text(view, status, percent, x, y, size, opts)
    opts = opts or {}
    if status == "done" then
        view:add_text("XONG", x, y, size, {
            font = Kit.FONT_PHUDU, color = opts.color,
        })
    elseif status == "new" then
        view:add_text("MỚI", x, y, size, {
            font = Kit.FONT_PHUDU, color = opts.color,
        })
    else
        view:add_percent(percent, x, y, size, { color = opts.color })
    end
end

function BooksView:init()
    Page.init(self)
    self.page = tonumber(self.page) or 1
    if self.page < 1 then self.page = 1 end
    self.pages = 1
    self.books = Library.list()
    self.first_info = nil
    self.first_percent = nil
    self.first_status = "new"
    if self.books[1] then
        self.first_info = Library.info(self.books[1].path)
        self.first_percent = Store.book_percent(self.first_info and self.first_info.percent or nil)
        self.first_status = Store.book_status(self.first_percent)
    end
    self.first_started = self.first_status ~= "new"
    self:build()
end

function BooksView:draw_empty()
    self:add_line(24, 88, 576, { width = 3 })
    self:add_text("0", 24, 150, 48, { font = Kit.FONT_PHUDU })
    self:add_text("sách", 24, 180, 17)
    self:add_text("Chưa có sách nào.", 120, 130, 25, { bold = true })
    self:add_para_top("Chép sách vào thư mục documents trên Kindle để bắt đầu đọc.",
        120, 148, 21, 456, 33)
end

function BooksView:draw_feature(book, info, percent, status)
    self:add_box(0, 88, 600, FEATURE_H, { fill = "black" })
    status_text(self, status, percent, 24, 176, 60, { color = "white" })
    local title = Store.book_title(book.path, info and info.props or nil)
    self:add_text(title, 196, 146, 30, {
        bold = true, color = "white", max_width = 380,
    })
    self:add_text("Đọc tiếp", 196, 182, 20, { color = "white" })
    local fill_w = 0
    if percent and percent > 0 then
        fill_w = math.floor(552 * math.min(100, percent) / 100 + 0.5)
    end
    if fill_w > 0 then
        self:add_box(24, 220, fill_w, 10, { fill = "white" })
    end
    self:add_box(24, 220, 552, 10, { border = 1, border_color = "white" })
    local path = book.path
    self:tap(24, 88, 552, FEATURE_H, {
        on_tap = function() self:open(path) end,
    })
end

function BooksView:draw_row(y, book, title, percent)
    local status = Store.book_status(percent)
    status_text(self, status, percent, 24, y + 55, 28)
    self:add_text(title, 120, y + 54, 25, { bold = true, max_width = 450 })
    self:add_line(24, y + ROW_H, 576, { width = 1 })
    local path = book.path
    self:tap(24, y, 552, ROW_H, {
        on_tap = function() self:open(path) end,
    })
end

function BooksView:build()
    self:clear()
    self:topbar("Sách")
    if #self.books == 0 then
        self:draw_empty()
        return
    end
    local indices, page, pages = Store.book_page_layout(#self.books, self.page, self.first_started)
    self.page, self.pages = page, pages
    local y = 88
    if self.first_started and self.page == 1 then
        self:draw_feature(self.books[1], self.first_info, self.first_percent, self.first_status)
        y = 88 + FEATURE_H
    end
    for _, index in ipairs(indices) do
        local book = self.books[index]
        local info = (index == 1 and self.first_info) or Library.info(book.path)
        local title = Store.book_title(book.path, info and info.props or nil)
        local percent = Store.book_percent(info and info.percent or nil)
        self:draw_row(y, book, title, percent)
        y = y + ROW_H
    end

    self:add_icon("previous", 24, 744, 32)
    self:add_icon("next", 544, 744, 32)
    self:add_text(string.format("Trang %d / %d", self.page, self.pages), 300, 768, 20, { align = "center" })
    self:tap(12, 736, 56, 56, { on_tap = function() self:turn(-1) end })
    self:tap(532, 736, 56, 56, { on_tap = function() self:turn(1) end })
end

function BooksView:open(path)
    if not Library.can_open(path) then
        Kit.message("Không mở được sách.")
        return
    end
    local ok, err = pcall(self.plugin.openBook, self.plugin, self, path)
    if not ok then
        logger.warn("KindleTablet open book:", err)
        Kit.message("Không mở được sách.")
    end
end

function BooksView:onSwipe(arg, ges_ev)
    if ges_ev.direction == "west" then
        self:turn(1)
    elseif ges_ev.direction == "east" then
        self:turn(-1)
    end
    return true
end

function BooksView:turn(delta)
    local target = self.page + delta
    if target < 1 or target > self.pages or target == self.page then return end
    self.page = target
    self:build()
    self:refresh(nil)
end

function BooksView:onCloseWidget()
    Page.onCloseWidget(self)
end

return BooksView
