local ButtonDialog = require("ui/widget/buttondialog")
local DateTimeWidget = require("ui/widget/datetimewidget")
local UIManager = require("ui/uimanager")

local Kit = require("kit")
local Store = require("store")

local Page = Kit.Page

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

function TasksView:build()
    self:clear()
    self.row_geo = {}
    self:topbar("Việc cần làm", {
        icon = "plus",
        on_tap = function() self:add_task() end,
    })
    local today = self:today()
    local pages = Store.task_pages(self.plugin.data.tasks, today, 8)
    if #pages == 0 then
        self.page, self.pages = 1, 1
        self:add_text("Chưa có việc nào", 300, 400, 22, { align = "center" })
        return
    end
    self.pages = #pages
    if self.page > self.pages then self.page = self.pages end
    if self.page < 1 then self.page = 1 end

    local y = 92
    local header_y = {}
    for _, row in ipairs(pages[self.page]) do
        if row.kind == "header" then
            if y > 92 then y = y + 22 end
            header_y[row.key] = y
            self:add_box(24, y, 552, 44, { fill = "black" })
            self:add_text(row.name, 40, y + 30, 21, { bold = true, color = "white" })
            self:add_text(tostring(row.count), 560, y + 30, 21, { bold = true, color = "white", align = "right" })
            y = y + 44
        else
            local task = row.task
            local y0 = y
            local done = task.done == true
            self:add_box(28, y0 + 20, 34, 34, {
                fill = done and "black" or nil,
                radius = 6,
                border = 2,
            })
            if done then
                self:add_icon("check-white", 32, y0 + 24, 26)
            end
            local name_item = self:add_text(task.title, 84, y0 + 45, 23, {
                bold = not done,
                max_width = 390,
            })
            if done then
                local name_width = name_item.widget:getWidth() / self.sx
                self:add_line(84, y0 + 38, 84 + name_width, { width = 2 })
            end
            if task.time then
                self:add_text(task.time, 572, y0 + 45, 20, { align = "right" })
            end
            local id = task.id
            local group_key = row.group
            self:tap(22, y0 + 14, 48, 48, {
                on_tap = function() self:toggle(id) end,
            })
            self:tap(76, y0, 436, 74, {
                on_tap = function() self:edit_task(id) end,
            })
            self:tap(24, y0, 552, 74, {
                on_hold = function() self:confirm_delete(id) end,
            })
            self:add_line(24, y0 + 74, 576, { width = 1 })
            self.row_geo[id] = { y = y0, header_y = header_y[group_key] }
            y = y0 + 74
        end
    end
    if self.pages > 1 then
        self:add_text(string.format("Trang %d / %d", self.page, self.pages), 300, 770, 17, { align = "center" })
    end
end

function TasksView:toggle(id)
    local task = Store.find_task(self.plugin.data, id)
    local geo = self.row_geo[id]
    if not task or not geo then return end
    Store.set_task_done(self.plugin.data, id, not task.done, self:today())
    self.plugin:save()
    -- Order does not depend on done, so only this row and its group count change.
    self:build()
    local region = Kit.union(
        self:region(24, geo.y, 552, 76),
        self:region(24, geo.header_y, 552, 44))
    self:refresh(region)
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
    local pages = Store.task_pages(self.plugin.data.tasks, self:today(), 8)
    for index, rows in ipairs(pages) do
        for _, row in ipairs(rows) do
            if row.task == task then self.page = index end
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
