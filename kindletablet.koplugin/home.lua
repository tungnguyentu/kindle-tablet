local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Client = require("client")
local Kit = require("kit")
local Library = require("library")
local Store = require("store")

local Page = Kit.Page

local APPS = {
    { icon = "book", name = "Sách", id = "book" },
    { icon = "news", name = "Báo", id = "news" },
    { icon = "notes", name = "Ghi chú", id = "notes" },
    { icon = "checklist", name = "Việc", id = "tasks" },
    { icon = "sparkles", name = "Hỏi AI", id = "chat" },
    { icon = "dashboard", name = "Deck", id = "deck" },
}

local HomeView = Page:extend{ name = "kt_home" }

local function battery_text()
    local ok, pct = pcall(function()
        return Device:getPowerDevice():getCapacity()
    end)
    if ok and type(pct) == "number" then
        if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
        return string.format("%d%%", math.floor(pct + 0.5))
    end
    return nil
end

local function wifi_connected()
    local ok, connected = pcall(Client.has_network)
    if ok then return connected == true end
    local ok2, value = pcall(function() return NetworkMgr:isConnected() end)
    return ok2 and value == true
end

local function draw_book_status(view, percent, x, y, size)
    local status = Store.book_status(percent)
    if status == "done" then
        view:add_text("XONG", x, y, size, { font = Kit.FONT_PHUDU })
    elseif status == "new" then
        view:add_text("MỚI", x, y, size, { font = Kit.FONT_PHUDU })
    else
        view:add_percent(percent, x, y, size)
    end
end

function HomeView:init()
    Page.init(self)
    self.clock_item = nil
    self.clock_text = nil
    self.status_key = nil
    self.wifi_item = nil
    self.battery_item = nil
    self.suspended = false
    self.day_key = nil
    self.today = nil
    self.clock_task = function() self:on_clock_tick() end
    self.clock_region = self:region(18, 16, 150, 46)
    self.status_region = self:region(438, 16, 144, 46)
    self.task_region = self:region(0, 470, 600, 182)
    self:build()
end

function HomeView:draw_status_row(now, connected, battery)
    self.clock_text = Store.clock_text(now)
    self.clock_item = self:add_text(self.clock_text, 24, 48, 30, { font = Kit.FONT_PHUDU })

    self:add_text("Ngủ", 356, 46, 19, { align = "right" })
    self:tap(312, 8, 56, 48, {
        on_tap = function() UIManager:suspend() end,
    })
    self:add_text("Thoát", 426, 46, 19, { align = "right" })
    self:tap(368, 8, 64, 48, {
        on_tap = function() self.plugin:toFileList() end,
    })

    self.wifi_item = self:add_icon("wifi", 446, 25, 24)
    self.wifi_item.hidden = not connected
    self.battery_item = self:add_text(battery or "", 576, 46, 19, { align = "right" })
    self.battery_item.hidden = battery == nil
    self.status_key = tostring(connected) .. "|" .. tostring(battery)
end

function HomeView:draw_calendar(now)
    local lunar_text = Store.lunar_text(now)
    local baseline = Kit.top_baseline(62, 372, 300, Kit.FONT_PHUDU)
    local day = Store.day_number(now)
    if #day > 1 then
        self:add_spaced_text(day, 14, baseline, 372, -12, { font = Kit.FONT_PHUDU })
    else
        self:add_text(day, 14, baseline, 372, { font = Kit.FONT_PHUDU })
    end
    self:add_text(Store.weekday_name(now), 576, 132, 40, { font = Kit.FONT_PHUDU, align = "right" })
    self:add_text(Store.month_year(now), 576, 170, 21, { align = "right" })
    self:add_text("Âm lịch", 576, 302, 19, { align = "right" })
    self:add_text(lunar_text, 576, 334, 24, { bold = true, align = "right" })
end

function HomeView:draw_book(book, info)
    local y = 378
    if not book then
        self:add_text("Chưa đọc sách nào.", 120, y + 48, 25, { bold = true, max_width = 430 })
        self:add_text("Chạm để mở Sách.", 120, y + 76, 19)
        self:tap(24, y, 552, 92, {
            on_tap = function() self.plugin:showBooks() end,
        })
    else
        local percent = Store.book_percent(info and info.percent or nil)
        draw_book_status(self, percent, 24, y + 58, 32)
        local title = Store.book_title(book.path, info and info.props or nil)
        self:add_text(title, 120, y + 48, 25, { bold = true, max_width = 430 })
        self:add_box(120, y + 66, 456, 6, { border = 1 })
        if percent and percent > 0 then
            local fill_w = math.floor(456 * math.min(100, percent) / 100 + 0.5)
            self:add_box(120, y + 66, fill_w, 6, { fill = "black" })
        end
        local path = book.path
        self:tap(24, y, 552, 92, {
            on_tap = function() self:openBook(path) end,
        })
    end
    self:add_line(24, y + 92, 576, { width = 1 })
end

function HomeView:draw_task_row(y, row)
    local task = row.task
    local key_size = row.key_kind == "time" and 28 or 32
    self:add_text(row.key, 24, y + 47, key_size, { font = Kit.FONT_PHUDU })
    self:add_text(task.title, 120, y + 45, 23, { max_width = 300 })
    if row.label and row.label ~= "" then
        self:add_text(row.label, 520, y + 45, 18, { align = "right" })
    end
    self:add_box(544, y + 20, 32, 32, { border = 2, radius = 4 })
    local id = task.id
    self:tap(536, y + 12, 48, 48, {
        on_tap = function() self:completeTask(id) end,
    })
    self:tap(112, y, 420, 72, {
        on_tap = function() self.plugin:showTasks() end,
    })
    self:add_line(24, y + 72, 576, { width = 1 })
end

function HomeView:draw_tasks()
    local rows = Store.home_task_rows(self.plugin.data.tasks, self.today, 2)
    local y = 470
    if #rows == 0 then
        self:add_text("Không có việc nào hôm nay.", 120, y + 45, 23, { max_width = 420 })
        self:tap(112, y, 452, 72, {
            on_tap = function() self.plugin:showTasks() end,
        })
        self:add_line(24, y + 72, 576, { width = 1 })
        return
    end
    for _, row in ipairs(rows) do
        self:draw_task_row(y, row)
        y = y + 72
    end
end

function HomeView:draw_dock()
    self:add_box(0, 652, 600, 148, { fill = "black" })
    for n, app in ipairs(APPS) do
        local x = (n - 1) * 100
        self:add_icon(app.icon, x + 30, 680, 40, { white = true })
        self:add_text(app.name, x + 50, 756, 18, {
            bold = true, color = "white", align = "center",
        })
        local id = app.id
        self:tap(x, 652, 100, 148, {
            on_tap = function() self:openApp(id) end,
        })
    end
end

function HomeView:build()
    self:clear()
    local now = os.time()
    self.day_key = Store.date_string(now)
    self.today = self.day_key
    local connected = wifi_connected()
    local battery = battery_text()

    self:draw_status_row(now, connected, battery)
    self:draw_calendar(now)
    self:add_line(24, 378, 576, { width = 3 })

    local book, info = Library.last_book()
    self:draw_book(book, info)
    self:draw_tasks()
    self:draw_dock()
end

function HomeView:completeTask(id)
    local task = Store.find_task(self.plugin.data, id)
    if not task then return end
    Store.set_task_done(self.plugin.data, id, true, self.today)
    self.plugin:save()
    self:build()
    self:refresh(self.task_region)
end

function HomeView:openBook(path)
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

function HomeView:openApp(id)
    if id == "book" then
        self.plugin:showBooks()
    elseif id == "news" then
        self.plugin:showNews()
    elseif id == "notes" then
        self.plugin:showNotes()
    elseif id == "tasks" then
        self.plugin:showTasks()
    elseif id == "chat" then
        self.plugin:showChat()
    elseif id == "deck" then
        self.plugin:openDeck()
    else
        Kit.message("Phần này chưa có.")
    end
end

function HomeView:onShow()
    self:start_clock()
end

function HomeView:start_clock()
    UIManager:unschedule(self.clock_task)
    if self.closed or self.suspended then return end
    UIManager:scheduleIn(Store.seconds_to_next_minute(os.time()), self.clock_task)
end

function HomeView:update_clock_status(now, include_clock)
    local region = nil
    local text = Store.clock_text(now)
    if text ~= self.clock_text then
        self.clock_text = text
        self:set_text(self.clock_item, text)
        region = Kit.union(region, self.clock_region)
    elseif include_clock then
        region = Kit.union(region, self.clock_region)
    end
    local connected = wifi_connected()
    local battery = battery_text()
    local key = tostring(connected) .. "|" .. tostring(battery)
    if key ~= self.status_key then
        self.status_key = key
        if self.wifi_item then self.wifi_item.hidden = not connected end
        if self.battery_item then
            if battery then self:set_text(self.battery_item, battery) end
            self.battery_item.hidden = battery == nil
        end
        region = Kit.union(region, self.status_region)
    end
    if region then self:refresh(region) end
end

function HomeView:on_clock_tick()
    if self.closed or self.suspended then return end
    local now = os.time()
    if Store.date_string(now) ~= self.day_key then
        self:build()
        self:refresh(nil)
    else
        local text = Store.clock_text(now)
        if text ~= self.clock_text then
            self.clock_text = text
            self:set_text(self.clock_item, text)
            self:refresh(self.clock_region)
        end
    end
    self:start_clock()
end

function HomeView:handleSuspend()
    if self.suspended then return end
    self.suspended = true
    UIManager:unschedule(self.clock_task)
end

function HomeView:handleResume()
    if self.closed then return end
    self.suspended = false
    local now = os.time()
    if Store.date_string(now) ~= self.day_key then
        self:build()
        self:refresh(nil)
    else
        self:update_clock_status(now, true)
    end
    self:start_clock()
end

function HomeView:on_closed()
    UIManager:unschedule(self.clock_task)
end

function HomeView:onSwipe(arg, ges_ev)
    -- Swipe down from the top edge leaves to the file list.
    if ges_ev.direction == "south" and ges_ev.pos.y <= self:Y(72) then
        self.plugin:toFileList()
    end
    return true
end

function HomeView:onCloseWidget()
    Page.onCloseWidget(self)
end

return HomeView
