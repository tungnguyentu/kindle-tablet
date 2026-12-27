-- Shared helpers for the Kindle Tablet screens: a scaled 600x800 canvas,
-- text and paragraph drawing, icons, boxes, lines, tap zones, the app top
-- bar, the Vietnamese keyboard guard and small dialog shortcuts.
local Blitbuffer = require("ffi/blitbuffer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local Screen = Device.screen
local BLACK = Blitbuffer.COLOR_BLACK
local WHITE = Blitbuffer.COLOR_WHITE
local BASE_W, BASE_H = 600, 800

local Kit = {}

local function colour(name)
    if name == "white" then return WHITE end
    return BLACK
end

local function measure(text, size, bold, font)
    local widget = TextWidget:new{
        text = text,
        face = Font:getFace(font or "cfont", size),
        bold = bold,
        padding = 0,
    }
    local width = widget:getWidth()
    widget:free()
    return width
end
Kit.measure = measure

-- Invisible child that turns a tap or hold inside its rectangle into a call.
local TapZone = InputContainer:extend{}
function TapZone:init()
    self.dimen = Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h }
    self.ges_events = {}
    if self.tap_cb then
        self.ges_events.Tap = {
            GestureRange:new{ ges = "tap", range = function() return self.dimen end },
        }
    end
    if self.hold_cb then
        self.ges_events.Hold = {
            GestureRange:new{ ges = "hold", range = function() return self.dimen end },
        }
    end
end
function TapZone:onTap()
    if self.tap_cb then self.tap_cb() end
    return true
end
function TapZone:onHold()
    if self.hold_cb then self.hold_cb() end
    return true
end

local Page = InputContainer:extend{
    name = "kt_page",
    covers_fullscreen = true,
    closed = false,
}
Kit.Page = Page

function Page:init()
    self.sx = Screen:getWidth() / BASE_W
    self.sy = Screen:getHeight() / BASE_H
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.items = {}
    self.closed = false
    self.ges_events = {
        Swipe = {
            GestureRange:new{ ges = "swipe", range = function() return self.dimen end },
        },
    }
end

function Page:X(v) return math.floor(v * self.sx + 0.5) end
function Page:Y(v) return math.floor(v * self.sy + 0.5) end
function Page:SW(v) return math.max(1, math.floor(v * self.sx + 0.5)) end
function Page:SH(v) return math.max(1, math.floor(v * self.sy + 0.5)) end
function Page:S(v) return math.max(1, math.floor(v * (self.sx + self.sy) / 2 + 0.5)) end

function Page:region(x, y, w, h)
    return Geom:new{
        x = self:X(x),
        y = self:Y(y),
        w = self:X(x + w) - self:X(x),
        h = self:Y(y + h) - self:Y(y),
    }
end

function Kit.union(a, b)
    if not a then return b end
    if not b then return a end
    local x1 = math.min(a.x, b.x)
    local y1 = math.min(a.y, b.y)
    local x2 = math.max(a.x + a.w, b.x + b.w)
    local y2 = math.max(a.y + a.h, b.y + b.h)
    return Geom:new{ x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
end

function Page:layout_text(item)
    local widget = item.widget
    local width = widget:getWidth()
    if item.align == "center" then
        item.x = self:X(item.ax) - math.floor(width / 2)
    elseif item.align == "right" then
        item.x = self:X(item.ax) - width
    else
        item.x = self:X(item.ax)
    end
    item.y = self:Y(item.ay) - widget:getBaseline()
end

-- Text drawn with its baseline at y; align is left, center or right.
function Page:add_text(text, x, y, size, opts)
    opts = opts or {}
    local widget = TextWidget:new{
        text = text,
        face = Font:getFace(opts.font or "cfont", size),
        bold = opts.bold or false,
        padding = 0,
        fgcolor = colour(opts.color),
        max_width = opts.max_width and self:SW(opts.max_width) or nil,
    }
    local item = {
        kind = "text", widget = widget, ax = x, ay = y,
        align = opts.align or "left", x = 0, y = 0,
    }
    self.items[#self.items + 1] = item
    self:layout_text(item)
    return item
end

function Page:set_text(item, text)
    if not item or not item.widget then return end
    if item.widget.text == text then return end
    item.widget:setText(text)
    self:layout_text(item)
end

-- Word-wrapped paragraph, at most opts.limit lines; the cut text gets an ellipsis.
-- Returns the next baseline y.
function Page:add_para(text, x, y, size, width, step, opts)
    opts = opts or {}
    local bold = opts.bold or false
    local font = opts.font
    local limit = opts.limit or 99
    local max_w = self:SW(width)
    local words = {}
    for word in tostring(text):gmatch("%S+") do words[#words + 1] = word end
    local lines = {}
    local line = ""
    for _, word in ipairs(words) do
        local candidate = line == "" and word or (line .. " " .. word)
        if measure(candidate, size, bold, font) <= max_w then
            line = candidate
        else
            if line ~= "" then lines[#lines + 1] = line end
            line = word
        end
    end
    if line ~= "" then lines[#lines + 1] = line end

    local shown = {}
    for i = 1, math.min(#lines, limit) do shown[i] = lines[i] end
    if #lines > limit then
        local tail = {}
        for i = limit, #lines do
            for word in lines[i]:gmatch("%S+") do tail[#tail + 1] = word end
        end
        local out = ""
        for _, word in ipairs(tail) do
            local candidate = out == "" and word or (out .. " " .. word)
            if measure(candidate .. "…", size, bold, font) <= max_w then
                out = candidate
            else
                break
            end
        end
        if out == "" then
            shown[limit] = { text = tail[1] or "", cut = true }
        else
            shown[limit] = out .. "…"
        end
    end

    local baseline = y
    for i = 1, #shown do
        local entry = shown[i]
        local value = type(entry) == "table" and entry.text or entry
        self:add_text(value, x, baseline, size, {
            bold = bold, color = opts.color, max_width = width, font = font,
        })
        baseline = baseline + step
    end
    return baseline
end

function Page:add_icon(name, x, y, size)
    local widget = ImageWidget:new{
        file = self.plugin.path .. "/icons/" .. name .. ".svg",
        width = self:SW(size),
        height = self:SW(size),
        alpha = true,
    }
    local item = { kind = "icon", widget = widget, x = self:X(x), y = self:Y(y), hidden = false }
    self.items[#self.items + 1] = item
    return item
end

function Page:add_box(x, y, w, h, opts)
    opts = opts or {}
    local item = {
        kind = "box",
        x = self:X(x), y = self:Y(y),
        w = self:X(x + w) - self:X(x), h = self:Y(y + h) - self:Y(y),
        fill = opts.fill and colour(opts.fill) or nil,
        radius = self:S(opts.radius or 0),
        border = opts.border and self:S(opts.border) or 0,
        border_color = colour(opts.border_color),
    }
    self.items[#self.items + 1] = item
    return item
end

function Page:add_line(x1, y, x2, opts)
    opts = opts or {}
    local width = self:S(opts.width or 2)
    local item = {
        kind = "line",
        x = self:X(x1), y = self:Y(y) - math.floor(width / 2),
        w = self:X(x2) - self:X(x1), h = width,
        color = colour(opts.color),
    }
    self.items[#self.items + 1] = item
    return item
end

-- Tap or hold zone in logical coordinates; never smaller than 44x44 pixels.
function Page:tap(x, y, w, h, opts)
    opts = opts or {}
    local px, py = self:X(x), self:Y(y)
    local pw, ph = self:X(x + w) - px, self:Y(y + h) - py
    if pw < 44 then
        px = px - math.floor((44 - pw) / 2)
        pw = 44
    end
    if ph < 44 then
        py = py - math.floor((44 - ph) / 2)
        ph = 44
    end
    local zone = TapZone:new{
        x = px, y = py, w = pw, h = ph,
        tap_cb = opts.on_tap, hold_cb = opts.on_hold,
    }
    self[#self + 1] = zone
    return zone
end

-- The bar shared by the apps: back to home, title, one action, a line under it.
function Page:topbar(title, action)
    self:add_icon("home", 24, 20, 32)
    self:tap(12, 8, 56, 56, {
        on_tap = function() self.plugin:showHome() end,
    })
    self:add_text(title, 76, 46, 25, { bold = true, max_width = 420 })
    if action then
        self:add_icon(action.icon, 544, 20, 32)
        self:tap(528, 8, 64, 56, { on_tap = action.on_tap })
    end
    self:add_line(0, 72, 600, { width = 2 })
end

function Page:clear()
    for i = #self, 1, -1 do
        self[i] = nil
    end
    for _, item in ipairs(self.items) do
        if item.widget and item.widget.free then
            pcall(item.widget.free, item.widget)
        end
    end
    self.items = {}
end

function Page:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, WHITE)
    for _, item in ipairs(self.items) do
        if not item.hidden then
        local ix, iy = x + item.x, y + item.y
        if item.kind == "box" then
            if item.fill then
                if item.radius > 0 then
                    bb:paintRoundedRect(ix, iy, item.w, item.h, item.fill, item.radius)
                else
                    bb:paintRect(ix, iy, item.w, item.h, item.fill)
                end
            end
            if item.border > 0 then
                bb:paintBorder(ix, iy, item.w, item.h, item.border, item.border_color, item.radius, false)
            end
        elseif item.kind == "line" then
            bb:paintRect(ix, iy, item.w, item.h, item.color)
        elseif item.kind == "icon" or item.kind == "text" then
            item.widget:paintTo(bb, ix, iy)
        end
        end
    end
end

-- Repaint the dirty view and refresh only the given region (or the whole
-- screen, still with a non-flashing "ui" refresh, when region is nil).
function Page:refresh(region)
    if self.closed then return end
    UIManager:setDirty(self, "ui", region)
    UIManager:forceRePaint()
end

function Page:onSuspend()
    if self.handleSuspend then self:handleSuspend() end
end

function Page:onResume()
    if self.handleResume then self:handleResume() end
end

function Page:onCloseWidget()
    if self.closed then return end
    self.closed = true
    if self.on_closed then pcall(self.on_closed, self) end
    self:clear()
    if self.plugin then self.plugin:onViewClosed(self) end
end

function Kit.message(text)
    UIManager:show(InfoMessage:new{ text = text })
end

function Kit.notify(text)
    UIManager:show(Notification:new{ text = text })
end

function Kit.confirm(text, on_ok)
    UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = "Xóa",
        cancel_text = "Hủy",
        ok_callback = on_ok,
    })
end

local KEYBOARD_KEYS = {
    "keyboard_layout",
    "keyboard_layout_default",
    "keyboard_remember_layout",
    "virtual_keyboard_enabled",
}

-- Switch to the Vietnamese (Telex) layout and show the virtual keyboard.
-- Returns a function that puts the user's earlier keyboard settings back.
function Kit.vi_keyboard()
    local saved = {}
    for _, key in ipairs(KEYBOARD_KEYS) do
        local value = G_reader_settings:readSetting(key)
        saved[key] = { has = value ~= nil, value = value }
    end
    G_reader_settings:saveSetting("keyboard_layout", "vi")
    if G_reader_settings:isFalse("keyboard_remember_layout") then
        G_reader_settings:saveSetting("keyboard_layout_default", "vi")
    end
    G_reader_settings:saveSetting("virtual_keyboard_enabled", true)
    local restored = false
    return function()
        if restored then return end
        restored = true
        for _, key in ipairs(KEYBOARD_KEYS) do
            local old = saved[key]
            if old.has then
                G_reader_settings:saveSetting(key, old.value)
            else
                G_reader_settings:delSetting(key)
            end
        end
    end
end

-- Small one-line InputDialog (task title, rename). Keeps the dialog open
-- while on_ok returns false.
function Kit.input_dialog(o)
    local restore = Kit.vi_keyboard()
    local dlg
    dlg = InputDialog:new{
        title = o.title,
        input = o.input or "",
        input_hint = o.input_hint or "",
        input_face = Font:getFace("cfont", 22),
        buttons = { {
            {
                text = o.cancel_text or "Hủy",
                id = "close",
                callback = function() UIManager:close(dlg) end,
            },
            {
                text = o.ok_text or "Lưu",
                is_enter_default = true,
                callback = function()
                    local keep = o.on_ok and o.on_ok(dlg:getInputText())
                    if keep ~= false then UIManager:close(dlg) end
                end,
            },
        } },
    }
    local base_close = dlg.onCloseWidget
    dlg.onCloseWidget = function(d)
        restore()
        return base_close(d)
    end
    UIManager:show(dlg)
    dlg:onShowKeyboard()
    return dlg
end

return Kit
