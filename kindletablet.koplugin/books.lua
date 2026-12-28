-- Book list: the books under the documents folder, history first, then by title.
-- Sidecars are read only for the rows of the shown page.
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Kit = require("kit")
local Store = require("store")

local Page = Kit.Page
local PER_PAGE = 7
local ROW_H = 88
local SCAN_DEPTH = 4

local BooksView = Page:extend{ name = "kt_books" }

local function is_dir(path)
    local ok, mode = pcall(lfs.attributes, path, "mode")
    return ok and mode == "directory"
end

local function real_dir(path)
    if type(path) ~= "string" or path == "" then return nil end
    local ok, ffiUtil = pcall(require, "ffi/util")
    if ok and ffiUtil and ffiUtil.realpath then
        local real = ffiUtil.realpath(path)
        if real then return real end
    end
    return path
end

local function documents_dir()
    local home
    if G_reader_settings then
        local ok, value = pcall(G_reader_settings.readSetting, G_reader_settings, "home_dir")
        if ok and type(value) == "string" and value ~= "" then home = value end
    end
    if home and is_dir(home) then return real_dir(home) end
    if is_dir("/mnt/us/documents") then return real_dir("/mnt/us/documents") end
    local ok, filemanagerutil = pcall(require, "apps/filemanager/filemanagerutil")
    local dir = ok and filemanagerutil.getDefaultDir and filemanagerutil.getDefaultDir() or nil
    if type(dir) ~= "string" or dir == "" then dir = Device.home_dir or "." end
    return real_dir(dir) or dir
end

local function scan_dir(dir, depth, out)
    if depth > SCAN_DEPTH then return end
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok or not iter then return end
    for name in iter, state do
        if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." then
            local path = dir .. "/" .. name
            local aok, mode = pcall(lfs.attributes, path, "mode")
            if aok and mode == "directory" then
                if depth < SCAN_DEPTH and name:sub(-4):lower() ~= ".sdr" then
                    scan_dir(path, depth + 1, out)
                end
            elseif aok and mode == "file" then
                local pok, has = pcall(DocumentRegistry.hasProvider, DocumentRegistry, path)
                if Store.book_file_ok(name, pok and has and true or false) then
                    out[#out + 1] = path
                end
            end
        end
    end
end

local function history_paths()
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok or type(ReadHistory) ~= "table" then return {} end
    pcall(function() ReadHistory:reload() end)
    local paths = {}
    for _, item in ipairs(ReadHistory.hist or {}) do
        if type(item) == "table" and type(item.file) == "string" then
            paths[#paths + 1] = item.file
        end
    end
    return paths
end

local function list_books()
    local paths = {}
    local root = documents_dir()
    if root then scan_dir(root, 0, paths) end
    local entries = {}
    for _, path in ipairs(paths) do
        entries[#entries + 1] = {
            path = path,
            title = Store.book_title(path),
            type = Store.book_type(path),
        }
    end
    return Store.book_order(entries, history_paths())
end

local function doc_info(path)
    local ok, info = pcall(function()
        if not DocSettings:hasSidecarFile(path) then return nil end
        local settings = DocSettings:open(path)
        return {
            props = settings:readSetting("doc_props"),
            percent = settings:readSetting("percent_finished"),
        }
    end)
    if ok and type(info) == "table" then return info end
    return nil
end

function BooksView:init()
    Page.init(self)
    self.page = tonumber(self.page) or 1
    if self.page < 1 then self.page = 1 end
    self.pages = 1
    self.books = list_books()
    self:build()
end

function BooksView:build()
    self:clear()
    self:topbar("Đọc sách")
    local list, page, pages = Store.paginate(self.books, self.page, PER_PAGE)
    self.page, self.pages = page, pages
    if #self.books == 0 then
        self:add_para("Chưa có sách. Chép sách vào thư mục documents trên Kindle.",
            48, 360, 20, 504, 30)
    else
        for n, book in ipairs(list) do
            local y = 82 + (n - 1) * ROW_H
            local info = doc_info(book.path)
            local title = Store.book_title(book.path, info and info.props or nil)
            local percent = Store.book_percent(info and info.percent or nil)
            self:add_text(title, 24, y + 34, 23, { bold = true, max_width = 528 })
            self:add_text(Store.book_meta(book.type, percent), 24, y + 62, 16)
            self:add_line(24, y + ROW_H - 1, 576, { width = 1 })
            local path = book.path
            self:tap(24, y, 552, ROW_H, {
                on_tap = function() self:open(path) end,
            })
        end
    end
    self:add_icon("previous", 24, 744, 32)
    self:add_icon("next", 544, 744, 32)
    self:add_text(string.format("Trang %d / %d", self.page, self.pages), 300, 768, 19, { align = "center" })
    self:tap(12, 736, 56, 56, { on_tap = function() self:turn(-1) end })
    self:tap(532, 736, 56, 56, { on_tap = function() self:turn(1) end })
end

function BooksView:open(path)
    local exists = false
    local mok, mode = pcall(lfs.attributes, path, "mode")
    if mok and mode == "file" then exists = true end
    local pok, has = pcall(DocumentRegistry.hasProvider, DocumentRegistry, path)
    if not exists or not (pok and has) then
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
