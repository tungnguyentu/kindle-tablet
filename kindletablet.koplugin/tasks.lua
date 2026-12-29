local ButtonDialog = require("ui/widget/buttondialog")
local DateTimeWidget = require("ui/widget/datetimewidget")
local UIManager = require("ui/uimanager")

local Kit = require("kit")
local Store = require("store")

local Page = Kit.Page
local CONTENT_HEIGHT = 616

local TasksView = Page:extend{ name = "kt_tasks" }

function TasksView:init()
    Page.init(self)
    self.page = 1
    self.pages = 1
    self.row_geo = {}
    self:build()
end

function TasksView:today()
    return Store.date_string(os.time())
end

function TasksView:draw_empty(now)
    local today = Store.date_string(now)
    local margin = Store.date_margin(today, today)
    self:add_line(24, 88, 576, { width = 3 })
    self:add_text(margin.day, 24, 150, 48, { font = Kit.FONT_PHUDU })
    self:add_text(margin.label, 24, 180, 17)
    self:add_text("Chưa có việc nào.", 120, 130, 25, { bold = true })
    self:add_para_top("Chạm dấu + ở góc trên để thêm việc đầu tiên.", 120, 148, 21, 440, 33)
end

function TasksView:build()
    self:clear()
    self.row_geo = {}
    self:topbar("Việc", {
        icon = "plus",
        on_tap = function() self:add_task() end,
    })
    local now = os.time()
    local today = self:today()
    local pages = Store.task_date_pages(self.plugin.data.tasks, today, CONTENT_HEIGHT)
    if #pages == 0 then
        self.page, self.pages = 1, 1
        self:draw_empty(now)
        return
    end
    self.pages = #pages
    if self.page > self.pages then self.page = self.pages end
    if self.page < 1 then self.page = 1 end

    local y = 88
    for _, piece in ipairs(pages[self.page]) do
        local group = piece.group
        local y0 = y
        local height = piece.height
        if group.overdue then
            self:add_box(0, y0, 104, height, { fill = "black" })
        end
        self:add_line(24, y0, 576, { width = 3 })
        local color = group.overdue and "white" or nil
        if group.day and group.day ~= "" then
            self:add_text(group.day, 24, y0 + 62, 48, {
                font = Kit.FONT_PHUDU, color = color,
            })
            self:add_text(group.label, 24, y0 + 92, 17, { color = color })
        else
            self:add_text("Không có", 24, y0 + 56, 17)
            self:add_text("ngày", 24, y0 + 78, 17)
        end
        for k, task in ipairs(piece.tasks) do
            local row_y = y0 + (k - 1) * 68
            if k > 1 then
                self:add_line(120, row_y, 576, { width = 1 })
            end
            local done = task.done == true
            self:add_box(544, row_y + 18, 32, 32, {
                fill = done and "black" or nil,
                radius = 4,
                border = 2,
            })
            if done then
                self:add_icon("check-white", 546, row_y + 20, 28)
            end
            local name_item = self:add_text(task.title, 120, row_y + 43, 24, {
                bold = not done,
                max_width = 330,
            })
            if done then
                local name_width = name_item.widget:getWidth() / self.sx
                self:add_line(120, row_y + 36, 120 + name_width, { width = 2 })
            end
            if task.time then
                self:add_text(task.time, 526, row_y + 43, 20, { align = "right" })
            end
            local id = task.id
            self:tap(536, row_y + 10, 48, 48, {
                on_tap = function() self:toggle(id) end,
            })
            self:tap(112, row_y, 420, 68, {
                on_tap = function() self:edit_task(id) end,
            })
            self:tap(24, row_y, 552, 68, {
                on_hold = function() self:confirm_delete(id) end,
            })
            self.row_geo[id] = { y = row_y, group_y = y0 }
        end
        y = y0 + height
    end
    self:add_line(24, y, 576, { width = 1 })

    self:add_icon("previous", 24, 744, 32)
    self:add_icon("next", 544, 744, 32)
    self:add_text(string.format("Trang %d / %d", self.page, self.pages), 300, 768, 20, { align = "center" })
    self:tap(12, 736, 56, 56, { on_tap = function() self:turn(-1) end })
    self:tap(532, 736, 56, 56, { on_tap = function() self:turn(1) end })
end

function TasksView:toggle(id)
    local task = Store.find_task(self.plugin.data, id)
    local geo = self.row_geo[id]
    if not task or not geo then return end
    Store.set_task_done(self.plugin.data, id, not task.done, self:today())
    self.plugin:save()
    -- Order does not change when done flips, so only this row changes.
    self:build()
    self:refresh(self:region(112, geo.y, 464, 68))
end

function TasksView:edit_task(id)
    local task = Store.find_task(self.plugin.data, id)
    if not task then return end
    Kit.input_dialog{
        title = "Sửa việc",
        input = task.title,
        input_hint = "Tên việc",
        ok_text = "Lưu",
        on_ok = function(text)
            local title = Store.trim(text)
            if title == "" then
                Kit.notify("Tên việc không được để trống.")
                return false
            end
            Store.rename_task(self.plugin.data, id, title)
            self.plugin:save()
            self:build()
            self:refresh(nil)
            return true
        end,
    }
end

function TasksView:confirm_delete(id)
    local task = Store.find_task(self.plugin.data, id)
    if not task then return end
    Kit.confirm("Xóa việc này?\n\n" .. task.title, function()
        Store.delete_task(self.plugin.data, id)
        self.plugin:save()
        self:build()
        self:refresh(nil)
    end)
end

function TasksView:add_task()
    Kit.input_dialog{
        title = "Việc mới",
        input_hint = "Tên việc",
        ok_text = "Tiếp",
        on_ok = function(text)
            local title = Store.trim(text)
            if title == "" then
                Kit.notify("Tên việc không được để trống.")
                return false
            end
            UIManager:nextTick(function()
                if not self.closed then self:choose_day(title) end
            end)
            return true
        end,
    }
end

function TasksView:choose_day(title)
    local dlg
    local function pick(due)
        UIManager:close(dlg)
        if due == "pick" then
            self:pick_date(title)
        elseif due == nil then
            self:finish_add(title, nil, nil)
        else
            self:ask_time(title, due)
        end
    end
    local today = self:today()
    dlg = ButtonDialog:new{
        title = "Khi nào?",
        buttons = {
            {
                { text = "Hôm nay", callback = function() pick(today) end },
                { text = "Ngày mai", callback = function() pick(Store.add_days(today, 1)) end },
            },
            {
                { text = "Chọn ngày", callback = function() pick("pick") end },
                { text = "Không có ngày", callback = function() pick(nil) end },
            },
            {
                { text = "Hủy", callback = function() UIManager:close(dlg) end },
            },
        },
    }
    UIManager:show(dlg)
end

function TasksView:pick_date(title)
    local now = os.date("*t")
    local widget
    widget = DateTimeWidget:new{
        year = now.year,
        month = now.month,
        day = now.day,
        title_text = "Chọn ngày",
        ok_text = "Chọn",
        cancel_text = "Hủy",
        callback = function(w)
            local due = string.format("%04d-%02d-%02d", w.year, w.month, w.day)
            UIManager:nextTick(function()
                if not self.closed then self:ask_time(title, due) end
            end)
        end,
    }
    UIManager:show(widget)
end

function TasksView:ask_time(title, due)
    local now = os.date("*t")
    local widget
    widget = DateTimeWidget:new{
        hour = now.hour,
        min = 0,
        title_text = "Giờ (không bắt buộc)",
        ok_text = "Chọn",
        cancel_text = "Hủy",
        extra_text = "Không có giờ",
        callback = function(w)
            self:finish_add(title, due, string.format("%02d:%02d", w.hour, w.min))
        end,
        extra_callback = function(w)
            UIManager:close(w)
            self:finish_add(title, due, nil)
        end,
    }
    UIManager:show(widget)
end

function TasksView:finish_add(title, due, time)
    local task = Store.add_task(self.plugin.data, title, due, time, os.time())
    if not task then return end
    self.plugin:save()
    -- Show the page that holds the new task.
    local pages = Store.task_date_pages(self.plugin.data.tasks, self:today(), CONTENT_HEIGHT)
    for index, pieces in ipairs(pages) do
        for _, piece in ipairs(pieces) do
            for _, item in ipairs(piece.tasks) do
                if item == task then self.page = index end
            end
        end
    end
    self:build()
    self:refresh(nil)
end

function TasksView:onSwipe(arg, ges_ev)
    if ges_ev.direction == "west" then
        self:turn(1)
    elseif ges_ev.direction == "east" then
        self:turn(-1)
    end
    return true
end

function TasksView:turn(delta)
    local page = self.page + delta
    if page < 1 or page > self.pages or page == self.page then return end
    self.page = page
    self:build()
    self:refresh(nil)
end

function TasksView:onCloseWidget()
    Page.onCloseWidget(self)
end

return TasksView
