local DataStorage = require("datastorage")
local Device = require("device")
local ImageWidget = require("ui/widget/imagewidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local BooksView = require("books")
local ChatView = require("chat")
local Editor = require("editor")
local HomeView = require("home")
local Kit = require("kit")
local NewsView = require("news")
local NotesView = require("notes")
local PostView = require("post")
local PowerKey = require("powerkey")
local Store = require("store")
local TasksView = require("tasks")

local Screen = Device.screen

local KindleTablet = WidgetContainer:extend{
    name = "kindletablet",
    is_doc_only = false,
}

local READER_HOME_SIZE = 72
-- Small enough for the top margin of a book, and without a white ground, so it never hides text.
local READER_ICON_SIZE = 18
local READER_ICON_X = 4
local READER_ICON_Y = -1

local READER_HOME_OVERRIDES = {
    "readermenu_tap",
    "readermenu_ext_tap",
    "readerconfigmenu_tap",
    "readerconfigmenu_ext_tap",
    "readerfooter_tap",
    "readerhighlight_tap_select_mode",
    "readerhighlight_tap",
    "tap_link",
    "tap_forward",
    "tap_backward",
    "inertial_scrolling_tap",
    "tap_top_left_corner",
    "tap_top_right_corner",
    "tap_left_bottom_corner",
    "tap_right_bottom_corner",
}

local ReaderHomeWidget = {}
ReaderHomeWidget.__index = ReaderHomeWidget

local function newReaderHomeWidget(plugin)
    local icon = ImageWidget:new{
        file = plugin.path .. "/icons/home.svg",
        width = READER_ICON_SIZE,
        height = READER_ICON_SIZE,
        alpha = true,
    }
    return setmetatable({ icon = icon }, ReaderHomeWidget)
end

function ReaderHomeWidget:resetLayout() end

function ReaderHomeWidget:paintTo(bb, x, y)
    self.icon:paintTo(bb, x + READER_ICON_X, y + READER_ICON_Y)
end

function KindleTablet:init()
    self.view = nil -- ReaderUI passes its ReaderView as attr.view; this is our own screen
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

    local ok_key, err_key = pcall(PowerKey.install, Device, UIManager, require("pluginshare"), logger)
    if not ok_key then logger.warn("KindleTablet power button:", err_key) end

    local returning = KindleTablet.return_home
    if returning and not (self.ui and self.ui.document) then
        KindleTablet.return_home = nil
        -- The FileManager was just created under the home; reuse it when
        -- "Thoát" is tapped, and show the home before the file list paints.
        UIManager:nextTick(function()
            if not self.view then pcall(self.showHome, self) end
        end)
    end

    local autostart = os.getenv("KINDLETABLET_AUTOSTART")
    if autostart and autostart ~= "" and not KindleTablet.autostarted
        and not returning and not (self.ui and self.ui.document) then
        KindleTablet.autostarted = true
        UIManager:nextTick(function()
            if not self.view then pcall(self.showHome, self) end
        end)
    end

    pcall(self.installReaderHome, self)
end

function KindleTablet:installReaderHome()
    local ui = self.ui
    if not (ui and ui.document and ui.view and type(ui.view.registerViewModule) == "function") then
        return
    end
    if self.reader_home_installed then return end
    local widget = newReaderHomeWidget(self)
    local ok, err = pcall(ui.view.registerViewModule, ui.view, "kindletablet_home", widget)
    if not ok then
        logger.warn("KindleTablet reader home:", err)
        return
    end
    self.reader_home_installed = true
    self.reader_home_widget = widget
    self:registerReaderHomeZone()
end

function KindleTablet:registerReaderHomeZone(dimen)
    local ui = self.ui
    if not (ui and ui.document and type(ui.registerTouchZones) == "function") then return end
    local width = dimen and dimen.w or Screen:getWidth()
    local height = dimen and dimen.h or Screen:getHeight()
    if not width or width <= 0 then width = 600 end
    if not height or height <= 0 then height = 800 end
    local ok, err = pcall(function()
        ui:registerTouchZones({
            {
                id = "kindletablet_home_tap",
                ges = "tap",
                screen_zone = {
                    ratio_x = 0,
                    ratio_y = 0,
                    ratio_w = math.min(1, READER_HOME_SIZE / width),
                    ratio_h = math.min(1, READER_HOME_SIZE / height),
                },
                overrides = READER_HOME_OVERRIDES,
                handler = function()
                    return self:onReaderHomeTap()
                end,
            },
        })
    end)
    if not ok then logger.warn("KindleTablet reader home zone:", err) end
end

function KindleTablet:onSetDimensions(dimen)
    if self.reader_home_installed then
        self:registerReaderHomeZone(dimen)
    end
end

function KindleTablet:onReaderHomeTap()
    local ui = self.ui
    if not (ui and ui.document and type(ui.onHome) == "function") then return true end
    KindleTablet.return_home = true
    local ok, err = pcall(ui.onHome, ui)
    if not ok then
        KindleTablet.return_home = nil
        logger.warn("KindleTablet reader home:", err)
    end
    return true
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

function KindleTablet:showBooks()
    self:showView(BooksView:new{ plugin = self })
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

function KindleTablet:openBook(view, path)
    local ui = self.ui
    if ui and ui.document and ui.document.file == path then
        self.view = nil
        if view and not view.closed then UIManager:close(view) end
        return
    end
    self.view = nil
    if view and not view.closed then UIManager:close(view) end
    local ok, err = pcall(function()
        require("apps/filemanager/filemanagerutil").openFile(ui, path, nil, true)
    end)
    if not ok then
        logger.warn("KindleTablet open book:", err)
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
    local ok, err = pcall(deck.showDeck, deck, {
        on_home = function()
            pcall(self.showHome, self)
        end,
    })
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
    if PowerKey.enable then PowerKey.enable() end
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
