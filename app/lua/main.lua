-- Entry point of the standalone Kindle Tablet. It gives the screens of kindletablet.koplugin the
-- small set of modules that they expect, then runs the event loop. The working folder is the app folder.
local kt = require("kt")
local SCREENS = os.getenv("KT_SCREENS") or "screens"
local DATA = os.getenv("KT_DATA") or "data"
local BOOKS = os.getenv("KT_BOOKS") or "/mnt/us/documents"
local SLEEP_AFTER = 4 * 3600
package.path = "lua/?.lua;" .. SCREENS .. "/?.lua"

local Ui = require("ui")
local Json = require("json")
local Http = require("http")
local Shelf = require("shelf")
local Kindle = require("kindle")
local UIManager = Ui.UIManager
Ui.icon_dir = SCREENS .. "/icons"
kt.mkdir(DATA)
-- Letters that the other fonts do not have, such as Chinese and Japanese ones, come from the last file.
for _, name in ipairs({ "NotoSerif-Regular.ttf", "NotoSerif-Bold.ttf", "NotoSans-Regular.ttf", "NotoSans-Bold.ttf" }) do kt.font("./fonts/" .. name) end
kt.font("cjk.otf")
Shelf.load(DATA .. "/shelf.json")

local function log(level)
    return function(...)
        local out = { os.date("%m-%d %H:%M:%S"), level }
        for i = 1, select("#", ...) do out[#out + 1] = tostring((select(i, ...))) end
        io.stderr:write(table.concat(out, " "), "\n")
    end
end
local logger = { dbg = function() end, info = log("INFO"), warn = log("WARN"), err = log("ERROR") }

local settings = { home_dir = BOOKS }
_G.G_reader_settings = {
    readSetting = function(_, key) return settings[key] end,
    saveSetting = function(_, key, value) settings[key] = value end,
    delSetting = function(_, key) settings[key] = nil end,
    isFalse = function(_, key) return settings[key] == false end,
    nilOrTrue = function(_, key) return settings[key] ~= false end,
}

-- The module names of KOReader that the screens load ------------------------------------------

local powerd = { lipc_handle = not kt.sim and { set_int_property = function(_, ...) return Kindle.set_int(...) end } or nil }
function powerd:getCapacity() return Kindle.battery() end
function powerd:toggleSuspend() Kindle.set_int("com.lab126.powerd", "powerButton", 1) end
local Device = { home_dir = BOOKS, screen_saver_mode = false }
Device.screen = {
    getWidth = function() return (kt.size()) end,
    getHeight = function() return (select(2, kt.size())) end,
    scaleBySize = function(_, n) return n end,
}
function Device:getPowerDevice() return powerd end
function Device:isKindle() return not kt.sim end
function Device:isDesktop() return false end
function Device:isEmulator() return false end
function Device:exit() end

local modules = {
    ["datastorage"] = { getSettingsDir = function() return DATA end },
    ["device"] = Device,
    ["logger"] = logger,
    ["pluginshare"] = {},
    ["fontlist"] = { fontdir = "./fonts" },
    ["ffi/blitbuffer"] = { COLOR_BLACK = 0, COLOR_WHITE = 255 },
    ["ffi/util"] = { realpath = kt.realpath },
    ["ui/font"] = Ui.Font,
    ["ui/geometry"] = Ui.Geom,
    ["ui/gesturerange"] = Ui.GestureRange,
    ["ui/uimanager"] = UIManager,
    ["ui/network/manager"] = { isConnected = function() return Kindle.wifi() end },
    ["ui/widget/textwidget"] = Ui.TextWidget,
    ["ui/widget/imagewidget"] = Ui.ImageWidget,
    ["ui/widget/infomessage"] = Ui.InfoMessage,
    ["ui/widget/notification"] = Ui.Notification,
    ["ui/widget/confirmbox"] = Ui.ConfirmBox,
    ["ui/widget/buttondialog"] = Ui.ButtonDialog,
    ["ui/widget/datetimewidget"] = Ui.DateTimeWidget,
    ["ui/widget/container/inputcontainer"] = Ui.Widget,
    ["ui/widget/container/widgetcontainer"] = Ui.Widget,
    ["socket"] = { skip = function(n, ...) return select(n + 1, ...) end },
    ["socket.http"] = Http,
    ["ltn12"] = { source = { string = function(s)
        local sent = false
        return function() if not sent then sent = true return s end end
    end } },
    ["rapidjson"] = Json,
    ["readhistory"] = { reload = function(self) self.hist = Shelf.history() end },
    ["document/documentregistry"] = { hasProvider = function(_, path) return path:lower():match("%.epub$") ~= nil or path:lower():match("%.txt$") ~= nil end },
    ["docsettings"] = {
        hasSidecarFile = function(_, path) return Shelf.get(path) ~= nil end,
        open = function(_, path)
            local book = Shelf.get(path) or {}
            return { readSetting = function(_, key)
                if key == "percent_finished" then return book.percent end
                if key == "doc_props" then return { title = book.title } end
            end }
        end,
    },
    ["libs/libkoreader-lfs"] = {
        currentdir = function() return kt.realpath(".") end,
        attributes = function(path, what)
            local mode, size, time = kt.stat(path)
            if not mode then return nil end
            local all = { mode = mode, size = size, modification = time }
            return what and all[what] or all
        end,
        dir = function(path)
            local names, i = assert(kt.dir(path), "cannot open " .. path), 0
            return function() i = i + 1 return names[i] end
        end,
        mkdir = kt.mkdir,
    },
    ["socketutil"] = {
        block_timeout = 10, total_timeout = 10,
        set_timeout = function(self, block, total) self.block_timeout, self.total_timeout, Http.timeout = block, total, total or 10 end,
        table_sink = function(list) return function(chunk) if chunk then list[#list + 1] = chunk end return 1 end end,
    },
}
for name, value in pairs(modules) do package.loaded[name] = value end
package.preload["ui/widget/inputdialog"] = function() return require("input") end

-- The screens -------------------------------------------------------------------------------------

local Tablet = dofile(SCREENS .. "/main.lua")
local Kit = require("kit")
local Home = require("home")
local Editor = require("editor")
local Epub = require("epub")
local Reader = require("reader")

function Tablet:openBook(_, path)
    local ok, book = pcall(Epub.open, path)
    if not ok or not book then
        logger.warn("open book:", path, book)
        return Kit.message("Không mở được sách này.")
    end
    self:showView(Reader:new{ plugin = self, path = path, book = book })
end
function Tablet:toFileList() UIManager:quit() end
function Tablet:openDeck() Kit.message("Kindle Deck chưa có trong bản riêng này.") end

local home_build = Home.build
function Home:build(...)
    home_build(self, ...)
    -- The battery and the Wi-Fi sign open the panel of the device.
    self:tap(436, 4, 160, 56, { on_tap = function()
        Kindle.menu(function() if not self.closed then self:update_clock_status(os.time(), true) end end)
    end })
end

local app = Tablet:new{ path = SCREENS }

-- Sleep and wake ------------------------------------------------------------------------------------

local SleepScreen = Kit.Page:extend{ name = "kt_sleep" }
function SleepScreen:init()
    Kit.Page.init(self)
    self:add_text("ĐANG NGỦ", 300, 400, 56, { font = Kit.FONT_PHUDU, align = "center" })
    self:add_text("Bấm nút nguồn để mở.", 300, 446, 22, { align = "center" })
end

local sleep_screen
local function fall_asleep()
    if sleep_screen then return end
    Device.screen_saver_mode = true
    app:onSuspend()
    Shelf.save()
    sleep_screen = SleepScreen:new{}
    UIManager.asleep = true
    UIManager:show(sleep_screen, "full")
    UIManager:forceRePaint()
end
local function wake_up()
    if not sleep_screen then return end
    Device.screen_saver_mode = false
    UIManager.asleep = false
    local screen = sleep_screen
    sleep_screen = nil
    UIManager:close(screen, "full")
    UIManager:forceRePaint()
    app:onResume()
    UIManager.last_input = kt.now()
    -- The Amazon screens can still draw something just after the wake.
    UIManager:scheduleIn(1.5, function() UIManager:setDirty(nil, "ui") end)
end

function UIManager.on_suspend() powerd:toggleSuspend() end

local function touch_line(text)
    local words = {}
    for w in text:gmatch("%S+") do words[#words + 1] = w end
    local x, y = tonumber(words[2]), tonumber(words[3])
    if words[1] == "tap" then Ui.on_touch("down", x, y) Ui.on_touch("up", x, y)
    elseif words[1] == "hold" then UIManager:gesture("hold", { x = x, y = y })
    elseif words[1] == "swipe" then
        Ui.on_touch("down", x, y)
        Ui.on_touch("move", tonumber(words[4]), tonumber(words[5]))
        Ui.on_touch("up", tonumber(words[4]), tonumber(words[5]))
    elseif words[1] == "shot" then
        UIManager:forceRePaint()
        kt.shot(words[2])
        print("shot " .. words[2])
        io.stdout:flush()
    elseif words[1] == "quit" then UIManager:quit() end
end

local EVENTS = "goingToScreenSaver,outOfScreenSaver,exitingScreenSaver"
local function listen()
    if not kt.sim and not kt.listen("lipc-wait-event", "-m", "-s", "0", "com.lab126.powerd", EVENTS) then
        logger.err("cannot listen to the sleep events")
    end
end
function UIManager.on_line(text)
    if text:find("^goingToScreenSaver") then fall_asleep()
    elseif text:find("^outOfScreenSaver") or text:find("^exitingScreenSaver") then wake_up()
    elseif kt.sim then touch_line(text) end
end
function UIManager.on_eof()
    if kt.sim then UIManager:quit() else UIManager:scheduleIn(5, listen) end
end

-- powerd does not count the time while the power button guard is on, so the app counts it.
local function check_idle()
    if not UIManager.asleep and kt.now() - UIManager.last_input > SLEEP_AFTER then
        UIManager.last_input = kt.now()
        UIManager:suspend()
    end
    UIManager:scheduleIn(300, check_idle)
end

listen()
app:showHome()
UIManager:scheduleIn(300, check_idle)
UIManager:run()

Ui.guard("save", Editor.save_open)
Ui.guard("close", function() if app.view then UIManager:close(app.view) end end)
Shelf.save()
Device:exit()
