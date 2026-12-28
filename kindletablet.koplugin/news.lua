local Cache = require("offline")
local Client = require("client")
local Feed = require("feed")
local Kit = require("kit")
local Store = require("store")

local Page = Kit.Page
local TABS = {
    { id = "saved", name = "Đã lưu" },
    { id = "home", name = "Bảng tin" },
}

local NewsView = Page:extend{ name = "kt_news" }

local function update_label(ts, now)
    ts = tonumber(ts)
    if not ts or ts <= 0 then return nil end
    if os.date("%Y-%m-%d", ts) == os.date("%Y-%m-%d", now) then
        return "Cập nhật " .. os.date("%H:%M", ts)
    end
    return "Cập nhật " .. os.date("%d/%m %H:%M", ts)
end

function NewsView:init()
    Page.init(self)
    local from_post = self.feed ~= nil -- back from a post: the list is fresh enough
    self.feed = self.feed == "home" and "home" or "saved"
    self.page = tonumber(self.page) or 1
    if self.page < 1 then self.page = 1 end
    self.pages = 1
    self.suspended = false
    self.busy = { saved = false, home = false }
    self.waits = {}
    self.feeds = {
        saved = Cache.read_feed(self.plugin.data_dir, "saved"),
        home = Cache.read_feed(self.plugin.data_dir, "home"),
    }
    self.synced = { [self.feed] = from_post }
    self:build()
    self:sync()
end

function NewsView:build()
    self:clear()
    self.page_item = nil
    self:topbar("Đọc báo", {
        icon = "refresh",
        on_tap = function() self:refresh_feed() end,
    })
    for i, tab in ipairs(TABS) do
        local x = 24 + (i - 1) * 188
        local active = self.feed == tab.id
        self:add_box(x, 90, 176, 48, {
            fill = active and "black" or nil,
            radius = 8,
            border = active and 0 or 2,
        })
        self:add_text(tab.name, x + 88, 122, 19, {
            bold = true, align = "center", color = active and "white" or nil,
        })
        local id = tab.id
        self:tap(x, 90, 176, 48, {
            on_tap = function() self:switch_feed(id) end,
        })
    end
    local data = self.feeds[self.feed] or { time = 0, posts = {} }
    local updated = update_label(data.time, os.time())
    if updated then
        self:add_text(updated, 576, 122, 15, { align = "right" })
    end

    local posts = data.posts or {}
    if #posts == 0 then
        self.page, self.pages = 1, 1
        self:add_text("Chưa có bài nào.", 300, 360, 22, { bold = true, align = "center" })
        self:add_text("Bấm nút tải lại ở góc trên.", 300, 400, 19, { align = "center" })
    else
        local list, page, pages = Store.paginate(posts, self.page, 4)
        self.page, self.pages = page, pages
        local now = os.time()
        for n, post in ipairs(list) do
            local y = 154 + (n - 1) * 138
            local title = Feed.row_title(post)
            if title == "" then title = "Bài không có nội dung" end
            self:add_para(title, 24, y + 36, 24, 552, 34, { bold = true, limit = 2 })
            self:add_text(Feed.meta_line(post, now), 24, y + 112, 17)
            self:add_line(24, y + 134, 576, { width = 1 })
            self:tap(24, y, 552, 134, {
                on_tap = function() self:open_post(post) end,
            })
        end
    end

    self:add_icon("previous", 24, 744, 32)
    self:add_icon("next", 544, 744, 32)
    local label = self.busy[self.feed] and "Đang tải…"
        or string.format("Trang %d / %d", self.page, self.pages)
    self.page_item = self:add_text(label, 300, 768, 19, { align = "center" })
    self:tap(12, 736, 56, 56, { on_tap = function() self:turn(-1) end })
    self:tap(532, 736, 56, 56, { on_tap = function() self:turn(1) end })
end

function NewsView:update_busy_label()
    if not self.page_item then return end
    local label = self.busy[self.feed] and "Đang tải…"
        or string.format("Trang %d / %d", self.page, self.pages)
    self:set_text(self.page_item, label)
    self:refresh(self:region(150, 744, 300, 44))
end

function NewsView:switch_feed(name)
    if name == self.feed then return end
    self.feed = name == "home" and "home" or "saved"
    self.page = 1
    self:build()
    self:refresh(nil)
    self:sync()
end

function NewsView:turn(delta)
    local target = self.page + delta
    if target < 1 or target > self.pages or target == self.page then return end
    self.page = target
    self:build()
    self:refresh(nil)
end

function NewsView:open_post(post)
    self.plugin:showPost(post, { feed = self.feed, page = self.page })
end

function NewsView:refresh_feed()
    local feed = self.feed
    local data, err, kind = Client.request(self.plugin, "POST", "/refresh?name=" .. feed)
    if err then
        Kit.message(err)
        return
    end
    if type(data) ~= "table" then
        Kit.message("Lỗi máy chủ")
        return
    end
    if type(data.error) == "string" and data.error ~= "" then
        Kit.message(data.error)
        return
    end
    if self.busy[feed] and self.waits[feed] then return end
    if self.waits[feed] then self.waits[feed].stop() end
    self:wait_feed(feed, false)
end

-- Get the posts that the PC already has. This does not open X. Without the PC
-- it stays silent, and the 5 second timeout keeps the list usable.
function NewsView:sync()
    local feed = self.feed
    if self.synced[feed] or self.waits[feed] then return end
    self.synced[feed] = true
    self:wait_feed(feed, true)
end

function NewsView:wait_feed(feed, quiet)
    self.busy[feed] = not quiet
    if self.feed == feed and not quiet then self:update_busy_label() end
    self.waits[feed] = Client.wait(self, function()
        return Client.request(self.plugin, "GET", "/feed?name=" .. feed, nil, quiet and 5 or nil)
    end, function(result)
        self.waits[feed] = nil
        self.busy[feed] = false
        local normalized = Feed.normalize_feed(result)
        if quiet and normalized.time <= (tonumber((self.feeds[feed] or {}).time) or 0) then return end
        Cache.write_feed(self.plugin.data_dir, feed, normalized)
        self.feeds[feed] = normalized
        if self.closed then return end
        if self.feed == feed then
            self:build()
            self:refresh(nil)
        end
    end, function(message)
        self.waits[feed] = nil
        self.busy[feed] = false
        if self.closed or quiet then return end
        if self.feed == feed then
            self:build()
            self:refresh(nil)
        end
        Kit.message(message)
    end)
end

function NewsView:onSwipe(arg, ges_ev)
    if ges_ev.direction == "west" then
        self:turn(1)
    elseif ges_ev.direction == "east" then
        self:turn(-1)
    end
    return true
end

function NewsView:handleSuspend()
    if self.suspended then return end
    self.suspended = true
    for feed, wait in pairs(self.waits) do
        wait.stop()
        self.waits[feed] = nil
        self.busy[feed] = false
    end
end

function NewsView:handleResume()
    if self.closed then return end
    self.suspended = false
    self:build()
    self:refresh(nil)
end

function NewsView:on_closed()
    for feed, wait in pairs(self.waits) do
        wait.stop()
        self.waits[feed] = nil
    end
end

function NewsView:onCloseWidget()
    Page.onCloseWidget(self)
end

return NewsView
