local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local ChatView = require("chat")
local Editor = require("editor")
local HomeView = require("home")
local Kit = require("kit")
local NewsView = require("news")
local NotesView = require("notes")
local PostView = require("post")
local Store = require("store")
local TasksView = require("tasks")

local KindleTablet = WidgetContainer:extend{
    name = "kindletablet",
    is_doc_only = false,
}

function KindleTablet:init()
    local ok, err = pcall(function()
        self.path = self.path or (debug.getinfo(1, "S").source:match("^@(.+/)") or "./"):gsub("/+$", "")
        self.data_path = DataStorage:getSettingsDir() .. "/kindle_tablet.lua"
        self.data_dir = DataStorage:getSettingsDir() .. "/kindle_tablet_data"
        self.data, self.bad_path, self.load_error, self.save_blocked = Store.load(self.data_path)
        if self.bad_path then
            logger.warn("KindleTablet: data file was broken, kept a copy at", self.bad_path)
        end
        if self.save_blocked then
            logger.warn("KindleTablet: broken data file could not be moved aside:", self.load_error)
        end
        if self.ui and self.ui.menu then
            self.ui.menu:registerToMainMenu(self)
        end
    end)
    if not ok then logger.err("KindleTablet init:", err) end

    local autostart = os.getenv("KINDLETABLET_AUTOSTART")
    if autostart and autostart ~= "" and not KindleTablet.autostarted
        and not (self.ui and self.ui.document) then
        KindleTablet.autostarted = true
        UIManager:nextTick(function()
            if not self.view then pcall(self.showHome, self) end
        end)
    end
end

function KindleTablet:addToMainMenu(menu_items)
    menu_items.kindletablet = {
        text = "Kindle Tablet",
        sorting_hint = "more_tools",
        callback = function()
            local ok, err = pcall(self.showHome, self)
            if not ok then logger.err("KindleTablet open:", err) end
        end,
    }
end

function KindleTablet:save()
    if self.save_blocked then
        logger.warn("KindleTablet: not saving over an unreadable data file")
        return false
    end
    local ok, err = Store.save(self.data_path, self.data)
    if not ok then
        logger.warn("KindleTablet save:", err)
        UIManager:show(require("ui/widget/infomessage"):new{ text = "Không lưu được dữ liệu." })
    end
    return ok
end

-- One screen is open at a time. Opening a screen uses one full refresh; the
-- old screen is closed without a refresh so only the new one is painted.
function KindleTablet:showView(view)
    local old = self.view
    self.view = nil
    if old and not old.closed then
        UIManager:close(old)
    end
    self.view = view
    UIManager:show(view, "full")
end

function KindleTablet:showHome()
    if self.view and self.view.name == "kt_home" and not self.view.closed then return end
    self:showView(HomeView:new{ plugin = self })
end

function KindleTablet:showNotes()
    self:showView(NotesView:new{ plugin = self })
end

function KindleTablet:showTasks()
    self:showView(TasksView:new{ plugin = self })
end

function KindleTablet:showNews(feed, page)
    self:showView(NewsView:new{ plugin = self, feed = feed, page = page })
end

function KindleTablet:showPost(post, source)
    self:showView(PostView:new{ plugin = self, post = post, source = source })
end

function KindleTablet:showChat(opts)
    self:showView(ChatView:new{ plugin = self, opts = opts })
end

function KindleTablet:onViewClosed(view)
    if self.view == view then self.view = nil end
end

function KindleTablet:toFileList()
    local ui = self.ui
    local view = self.view
    self.view = nil
    if ui and ui.document and ui.onHome then
        if view and not view.closed then UIManager:close(view) end
        ui:onHome()
    elseif view and not view.closed then
        UIManager:close(view, "full")
    end
end

function KindleTablet:lastHistoryFile()
    local ok, path = pcall(function()
        local ReadHistory = require("readhistory")
        ReadHistory:reload()
        for _, item in ipairs(ReadHistory.hist or {}) do
            if item.select_enabled and item.file then return item.file end
        end
        return nil
    end)
    if ok then return path end
    return nil
end

-- "Đọc sách": open the last book of the history, or return to the file list.
function KindleTablet:readOrExit()
    local path = self:lastHistoryFile()
    if not path then
        self:toFileList()
        return
    end
    local view = self.view
    self.view = nil
    if view and not view.closed then UIManager:close(view) end
    local ok, err = pcall(function()
        require("apps/filemanager/filemanagerutil").openFile(self.ui, path, nil, true)
    end)
    if not ok then
        logger.warn("KindleTablet open last book:", err)
        Kit.message("Không mở được sách.")
    end
end

function KindleTablet:openDeck()
    local deck = self.ui and self.ui.kindledeck
    if not (deck and type(deck.showDeck) == "function") then
        Kit.message("Chưa cài Kindle Deck.")
        return
    end
    local view = self.view
    self.view = nil
    if view and not view.closed then UIManager:close(view) end
    local ok, err = pcall(deck.showDeck, deck)
    if not ok then
        logger.warn("KindleTablet open deck:", err)
        Kit.message("Không mở được Kindle Deck.")
    end
end

function KindleTablet:onSuspend()
    local ok, err = pcall(Editor.save_open)
    if not ok then logger.err("KindleTablet onSuspend save:", err) end
    local ok2, err2 = pcall(function()
        if self.view and not self.view.closed and self.view.handleSuspend then
            self.view:handleSuspend()
        end
    end)
    if not ok2 then logger.err("KindleTablet onSuspend:", err2) end
end

function KindleTablet:onResume()
    local ok, err = pcall(function()
        if self.view and not self.view.closed and self.view.handleResume then
            self.view:handleResume()
        end
    end)
    if not ok then logger.err("KindleTablet onResume:", err) end
end

function KindleTablet:onCloseWidget()
    pcall(Editor.save_open)
    local view = self.view
    self.view = nil
    if view and not view.closed then
        pcall(UIManager.close, UIManager, view, "full")
    end
end

return KindleTablet
