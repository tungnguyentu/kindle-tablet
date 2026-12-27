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

function NotesView:build()
    self:clear()
    self:topbar("Ghi chú", {
        icon = "plus",
        on_tap = function() self:new_note() end,
    })
    local notes = Store.sort_notes(self.plugin.data.notes)
    local list, page, pages = Store.paginate(notes, self.page, 4)
    self.page, self.pages = page, pages
    if #notes == 0 then
        self:add_text("Chưa có ghi chú nào", 300, 400, 22, { align = "center" })
        return
    end
    local now = os.time()
    for n, note in ipairs(list) do
        local y = 92 + (n - 1) * 166
        self:add_box(24, y, 552, 152, { radius = 12, border = 2 })
        local id = note.id
        self:tap(24, y, 552, 152, {
            on_tap = function() self:open_note(id) end,
            on_hold = function() self:confirm_delete(id) end,
        })
        self:add_text(Store.note_title(note.text), 44, y + 40, 24, { bold = true, max_width = 400 })
        self:add_text(Store.date_label(note.updated, now), 556, y + 38, 16, { align = "right" })
        local preview = Store.note_preview(note.text)
        if preview ~= "" then
            self:add_para(preview, 44, y + 78, 19, 512, 30, { limit = 2 })
        end
    end
    if pages > 1 then
        self:add_text(string.format("Trang %d / %d", page, pages), 300, 782, 17, { align = "center" })
    end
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
