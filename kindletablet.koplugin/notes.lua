local Editor = require("editor")
local Kit = require("kit")
local Store = require("store")

local Page = Kit.Page

local NotesView = Page:extend{ name = "kt_notes" }

function NotesView:init()
    Page.init(self)
    self.page = 1
    self.pages = 1
    self.editor_open = false
    self:build()
end

function NotesView:draw_empty(now)
    local today = Store.date_string(now)
    local margin = Store.date_margin(today, today)
    self:add_line(24, 88, 576, { width = 3 })
    self:add_text(margin.day, 24, 150, 48, { font = Kit.FONT_PHUDU })
    self:add_text(margin.label, 24, 180, 17)
    self:add_text("Chưa có ghi chú nào.", 120, 130, 25, { bold = true })
    self:add_para_top("Chạm dấu + ở góc trên để viết ghi chú đầu tiên.", 120, 148, 21, 440, 33)
end

function NotesView:build()
    self:clear()
    self:topbar("Ghi chú", {
        icon = "plus",
        on_tap = function() self:new_note() end,
    })
    local notes = Store.sort_notes(self.plugin.data.notes)
    if #notes == 0 then
        self.page, self.pages = 1, 1
        self:draw_empty(os.time())
        return
    end
    local now = os.time()
    local rows, page, pages = Store.note_page_rows(notes, self.page, 4, now)
    self.page, self.pages = page, pages
    local y = 88
    for _, row in ipairs(rows) do
        if row.show_date then
            self:add_line(24, y, 576, { width = 3 })
            self:add_text(row.date.day, 24, y + 62, 48, { font = Kit.FONT_PHUDU })
            self:add_text(row.date.label, 24, y + 92, 17)
        else
            self:add_line(120, y, 576, { width = 1 })
        end
        local note = row.note
        self:add_text(Store.note_title(note.text), 120, y + 42, 25, {
            bold = true, max_width = 456,
        })
        local preview = Store.note_preview(note.text)
        if preview ~= "" then
            self:add_para_top(preview, 120, y + 60, 20, 456, 31, { limit = 2 })
        end
        local id = note.id
        self:tap(24, y, 552, 156, {
            on_tap = function() self:open_note(id) end,
            on_hold = function() self:confirm_delete(id) end,
        })
        y = y + 156
    end

    self:add_icon("previous", 24, 744, 32)
    self:add_icon("next", 544, 744, 32)
    self:add_text(string.format("Trang %d / %d", self.page, self.pages), 300, 768, 20, { align = "center" })
    self:tap(12, 736, 56, 56, { on_tap = function() self:turn(-1) end })
    self:tap(532, 736, 56, 56, { on_tap = function() self:turn(1) end })
end

function NotesView:new_note()
    self:open_note(nil)
end

function NotesView:open_note(id)
    if self.editor_open then return end
    self.editor_open = true
    Editor.open(self.plugin, id, function()
        self.editor_open = false
        self.page = 1
        self:build()
    end)
end

function NotesView:confirm_delete(id)
    Kit.confirm("Xóa ghi chú này?", function()
        Store.delete_note(self.plugin.data, id)
        self.plugin:save()
        self:build()
        self:refresh(nil)
    end)
end

function NotesView:onSwipe(arg, ges_ev)
    if ges_ev.direction == "west" then
        self:turn(1)
    elseif ges_ev.direction == "east" then
        self:turn(-1)
    end
    return true
end

function NotesView:turn(delta)
    local page = self.page + delta
    if page < 1 or page > self.pages or page == self.page then return end
    self.page = page
    self:build()
    self:refresh(nil)
end

function NotesView:onCloseWidget()
    Page.onCloseWidget(self)
end

return NotesView
