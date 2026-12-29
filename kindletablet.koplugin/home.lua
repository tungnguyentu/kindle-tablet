local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")

local Client = require("client")
local Kit = require("kit")
local Store = require("store")

local Page = Kit.Page

local APPS = {
    { icon = "book", name = "Đọc sách", id = "book" },
    { icon = "news", name = "Đọc báo", id = "news" },
    { icon = "notes", name = "Ghi chú", id = "notes" },
    { icon = "checklist", name = "Việc cần làm", id = "tasks" },
    { icon = "sparkles", name = "Chat AI", id = "chat" },
    { icon = "dashboard", name = "Kindle Deck", id = "deck" },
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

function HomeView:init()
    Page.init(self)
    self.clock_item = nil
    self.clock_text = nil
    self.status_key = nil
    self.wifi_item = nil
    self.battery_item = nil
    self.suspended = false
    self.clock_task = function() self:on_clock_tick() end
    self.clock_region = self:region(60, 48, 480, 160)
    self.status_region = self:region(472, 8, 108, 52)
    self:build()
end

function HomeView:build()
    self:clear()
    local now = os.time()

    -- Status row: date, Ngủ, Thoát, wifi only when connected, battery percent.
    self:add_text(Store.date_heading(now), 24, 38, 19, { bold = true })
    self:add_text("Thoát", 476, 38, 17, { bold = true, align = "right" })
    self:tap(420, 8, 60, 56, {
        on_tap = function() self.plugin:toFileList() end,
    })
    self:add_text("Ngủ", 392, 38, 17, { bold = true, align = "right" })
    self:tap(336, 8, 80, 56, {
        on_tap = function() UIManager:suspend() end,
    })
    local connected = wifi_connected()
    self.wifi_item = self:add_icon("wifi", 484, 18, 24)
    self.wifi_item.hidden = not connected
    local battery = battery_text()
    self.battery_item = self:add_text(battery or "", 576, 38, 19, { bold = true, align = "right" })
    self.battery_item.hidden = battery == nil
    self.status_key = tostring(connected) .. "|" .. tostring(battery)

    -- The weather line is left empty on purpose: there is no weather source yet.
    self.clock_text = Store.clock_text(now)
    self.clock_item = self:add_text(self.clock_text, 300, 172, 112, { bold = true, align = "center" })

    for n, app in ipairs(APPS) do
        local x = 24 + (n - 1) % 3 * 188
        local y = 250 + math.floor((n - 1) / 3) * 184
        self:add_box(x, y, 176, 172, { radius = 16, border = 2 })
        self:add_icon(app.icon, x + 56, y + 30, 64)
        self:add_text(app.name, x + 88, y + 142, 20, { bold = true, align = "center" })
        local id = app.id
        self:tap(x, y, 176, 172, {
            on_tap = function() self:openApp(id) end,
        })
    end

    -- Black card with the next open task of today or earlier.
    self:add_box(24, 632, 552, 144, { fill = "black", radius = 16 })
    self:add_text("Việc tiếp theo", 48, 668, 18, { color = "white" })
    local next_task, others = Store.next_task(self.plugin.data.tasks, Store.date_string(now))
    if next_task then
        self:add_text(next_task.title, 48, 706, 24, { bold = true, color = "white", max_width = 500 })
        if others > 0 then
            self:add_text(string.format("và %d việc khác hôm nay", others), 48, 746, 18, { color = "white" })
        end
    else
        self:add_text("Không còn việc nào hôm nay", 48, 706, 24, { bold = true, color = "white", max_width = 500 })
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

function HomeView:on_clock_tick()
    if self.closed or self.suspended then return end
    local region = nil
    local text = Store.clock_text(os.time())
    if text ~= self.clock_text then
        self.clock_text = text
        self:set_text(self.clock_item, text)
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
    self:on_clock_tick()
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
