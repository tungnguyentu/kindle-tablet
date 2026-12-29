-- Widgets and the event loop. The screens in kindletablet.koplugin load these under the module
-- names of KOReader (see main.lua), so the same screens run in both.
local kt = require("kt")

local Ui = {}
local BLACK, WHITE = 0, 255
local HOLD_SECONDS, SLOP = 0.5, 30

-- Base class ------------------------------------------------------------------

local Widget = {}
Ui.Widget = Widget
function Widget:extend(o)
    o = o or {}
    self.__index = self
    return setmetatable(o, self)
end
function Widget:new(o)
    o = self:extend(o)
    if o.init then o:init() end
    return o
end
function Widget:onCloseWidget() end
function Widget:free() end

local Geom = Widget:extend{ x = 0, y = 0, w = 0, h = 0 }
Ui.Geom = Geom
function Geom:contains(p)
    return p.x >= self.x and p.y >= self.y and p.x < self.x + self.w and p.y < self.y + self.h
end

Ui.GestureRange = Widget:extend{}

-- Canvas ----------------------------------------------------------------------

local Canvas = {}
Ui.canvas = Canvas
function Canvas:paintRect(x, y, w, h, c) kt.rect(x, y, w, h, c) end
function Canvas:paintRoundedRect(x, y, w, h, c, r) kt.round(x, y, w, h, r or 0, c) end
function Canvas:paintBorder(x, y, w, h, border, c, r)
    if (r or 0) > 0 then return kt.round(x, y, w, h, r, c, border) end
    kt.rect(x, y, w, border, c)
    kt.rect(x, y + h - border, w, border, c)
    kt.rect(x, y, border, h, c)
    kt.rect(x + w - border, y, border, h, c)
end

-- Fonts, text and pictures ----------------------------------------------------

local Font = { fontmap = {} }
Ui.Font = Font
local FONT_DIR = "./fonts"
local ALIAS = { cfont = "NotoSans-Regular.ttf", smallinfofont = "NotoSans-Regular.ttf", infofont = "NotoSans-Regular.ttf" }

function Font:getFace(name, size)
    name = ALIAS[name] or name or "NotoSans-Regular.ttf"
    local id = kt.font(FONT_DIR .. "/" .. name)
    if not id then return nil end
    local bold = name:find("-Regular", 1, true) and kt.font(FONT_DIR .. "/" .. name:gsub("%-Regular", "-Bold"))
    return { id = id, bold_id = bold or id, size = math.max(1, math.floor(size + 0.5)) }
end

local Text = Widget:extend{ text = "", padding = 0, fgcolor = BLACK }
Ui.TextWidget = Text
function Text:init() self:setText(self.text) end
function Text:font_id() return self.bold and self.face.bold_id or self.face.id end
function Text:setText(text)
    self.text = tostring(text or "")
    self.shown = self.text
    local id, size = self:font_id(), self.face.size
    self.width = kt.text_width(id, size, self.text)
    if self.max_width and self.width > self.max_width then
        local chars, low, high = {}, 0, 0
        for ch in self.text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
        high = #chars
        while low < high do
            local mid = math.ceil((low + high) / 2)
            if kt.text_width(id, size, table.concat(chars, "", 1, mid) .. "…") <= self.max_width then low = mid else high = mid - 1 end
        end
        self.shown = table.concat(chars, "", 1, low):gsub("%s+$", "") .. "…"
        self.width = kt.text_width(id, size, self.shown)
    end
end
function Text:getWidth() return self.width end
function Text:getBaseline() return (kt.ascent(self:font_id(), self.face.size)) end
function Text:getSize()
    local up, down = kt.ascent(self:font_id(), self.face.size)
    return Geom:new{ w = self.width, h = up + down }
end
function Text:paintTo(_, x, y)
    kt.text(self:font_id(), self.face.size, self.shown, x, y + self:getBaseline(), self.fgcolor)
end

local Image = Widget:extend{}
Ui.ImageWidget = Image
local function read_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end
Ui.read_file = read_file
-- Icons are drawn again on every screen, so they stay in memory.
local icons = {}
function Image:load()
    if self.pic ~= nil then return self.pic end
    if self.data or not self.file:match("%.svg$") then
        local data = self.data or read_file(self.file)
        self.pic = data and kt.image(data, self.width, self.height) or false
        self.photo = true
    else
        local key = self.file .. ":" .. self.width .. "x" .. self.height
        icons[key] = icons[key] or kt.svg(self.file, self.width, self.height)
        self.pic = icons[key] or false
    end
    return self.pic
end
function Image:getSize()
    assert(self:load(), "cannot read the picture")
    return Geom:new{ w = self.width, h = self.height }
end
function Image:paintTo(_, x, y)
    if self:load() then kt.draw(self.pic, x, y, self.photo) end
end
function Image:free()
    if self.pic and self.photo then self.pic:free() end
    self.pic = nil
end

-- Event loop --------------------------------------------------------------------

local UIManager = { stack = {}, tasks = {}, dirty = nil, flash = false }
Ui.UIManager = UIManager

local function screen_rect()
    local w, h = kt.size()
    return { x = 0, y = 0, w = w, h = h }
end

local function mark(region, flash)
    region = region or screen_rect()
    local d = UIManager.dirty
    if d then
        local x2, y2 = math.max(d.x + d.w, region.x + region.w), math.max(d.y + d.h, region.y + region.h)
        d = { x = math.min(d.x, region.x), y = math.min(d.y, region.y) }
        d.w, d.h = x2 - d.x, y2 - d.y
    else
        d = { x = region.x, y = region.y, w = region.w, h = region.h }
    end
    UIManager.dirty = d
    UIManager.flash = UIManager.flash or flash or false
end

function UIManager:show(widget, mode)
    self.stack[#self.stack + 1] = widget
    mark(widget.dimen, mode == "full")
    if widget.onShow then widget:onShow() end
end

function UIManager:close(widget, mode)
    for i = #self.stack, 1, -1 do
        if self.stack[i] == widget then
            table.remove(self.stack, i)
            mark(widget.dimen, mode == "full")
            widget:onCloseWidget()
            return
        end
    end
end

function UIManager:setDirty(_, mode, region)
    mark(region, mode == "full")
end

function UIManager:forceRePaint()
    if not self.dirty then return end
    local first = 1
    for i = #self.stack, 1, -1 do
        if self.stack[i].covers_fullscreen then first = i break end
    end
    if not self.stack[first] or not self.stack[first].covers_fullscreen then
        local s = screen_rect()
        kt.rect(0, 0, s.w, s.h, WHITE)
    end
    for i = first, #self.stack do
        local w = self.stack[i]
        w:paintTo(Canvas, w.dimen and w.dimen.x or 0, w.dimen and w.dimen.y or 0)
    end
    local d, flash = self.dirty, self.flash
    self.dirty, self.flash = nil, false
    kt.refresh(d.x, d.y, d.w, d.h, flash)
end

function UIManager:scheduleIn(seconds, task)
    self.tasks[#self.tasks + 1] = { at = kt.now() + seconds, task = task }
end
function UIManager:nextTick(task) self:scheduleIn(0, task) end
function UIManager:unschedule(task)
    for i = #self.tasks, 1, -1 do
        if self.tasks[i].task == task then table.remove(self.tasks, i) end
    end
end

function UIManager:suspend() if self.on_suspend then self.on_suspend() end end
function UIManager:quit() self.done = true end

local function guard(what, fn, ...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then io.stderr:write("ERROR ", what, ": ", tostring(err), "\n") end
    return ok, err
end
Ui.guard = guard

-- Children get a gesture first, then the widget itself. The first handler that returns true keeps it.
local function deliver(widget, ev)
    for _, child in ipairs(widget) do
        if type(child) == "table" and deliver(child, ev) then return true end
    end
    for name, ranges in pairs(widget.ges_events or {}) do
        for _, range in ipairs(ranges) do
            local area = range.range
            if type(area) == "function" then area = area() end
            if range.ges == ev.ges and (not area or Geom.contains(area, ev.pos)) and widget["on" .. name] then
                if widget["on" .. name](widget, range.args, ev) then return true end
            end
        end
    end
    return false
end

function UIManager:gesture(ges, pos, direction)
    self.last_input = kt.now()
    local top = self.stack[#self.stack]
    if not top or self.asleep then return end
    guard("input", deliver, top, { ges = ges, pos = pos, direction = direction })
end

local touch
local function on_touch(kind, x, y)
    if kind == "down" then
        touch = { x = x, y = y, lx = x, ly = y }
        local this = touch
        UIManager:scheduleIn(HOLD_SECONDS, function()
            if touch == this and not this.moved then
                this.held = true
                UIManager:gesture("hold", { x = this.x, y = this.y })
            end
        end)
    elseif touch and kind == "move" then
        touch.lx, touch.ly = x, y
        if math.abs(x - touch.x) > SLOP or math.abs(y - touch.y) > SLOP then touch.moved = true end
    elseif touch and kind == "up" then
        local t = touch
        touch = nil
        local dx, dy = t.lx - t.x, t.ly - t.y
        if t.held then return end
        if not t.moved then return UIManager:gesture("tap", { x = t.x, y = t.y }) end
        local direction
        if math.abs(dx) > math.abs(dy) then direction = dx < 0 and "west" or "east"
        else direction = dy < 0 and "north" or "south" end
        UIManager:gesture("swipe", { x = t.x, y = t.y }, direction)
    end
end
Ui.on_touch = on_touch

function UIManager:run()
    self.last_input = kt.now()
    while not self.done and not kt.quitting() do
        local now, due, wait = kt.now(), {}, 60
        for i = #self.tasks, 1, -1 do
            if self.tasks[i].at <= now then table.insert(due, 1, table.remove(self.tasks, i)) end
        end
        table.sort(due, function(a, b) return a.at < b.at end)
        for _, item in ipairs(due) do guard("task", item.task) end
        guard("paint", self.forceRePaint, self)
        now = kt.now()
        for _, item in ipairs(self.tasks) do wait = math.min(wait, math.max(0, item.at - now)) end
        for _, ev in ipairs(kt.poll(wait)) do
            if ev.x then on_touch(ev.kind, ev.x, ev.y)
            elseif ev.kind == "line" then if self.on_line then guard("line", self.on_line, ev.text) end
            elseif ev.kind == "eof" then if self.on_eof then self.on_eof() end end
        end
    end
end

-- Dialogs -------------------------------------------------------------------------

local function wrap(text, face, bold, width)
    local lines = {}
    for part in (tostring(text) .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for word in part:gmatch("%S+") do
            local longer = line == "" and word or line .. " " .. word
            if line ~= "" and kt.text_width(bold and face.bold_id or face.id, face.size, longer) > width then
                lines[#lines + 1] = line
                line = word
            else
                line = longer
            end
        end
        lines[#lines + 1] = line
    end
    return lines
end

local function draw_text(text, face, bold, x, y, height, align, width, colour)
    local id = bold and face.bold_id or face.id
    local up, down = kt.ascent(id, face.size)
    if align == "center" then x = x + math.floor((width - kt.text_width(id, face.size, text)) / 2) end
    kt.text(id, face.size, text, x, y + math.floor((height - up - down) / 2) + up, colour or BLACK)
end
Ui.draw_text = draw_text

-- A box in the middle of the screen with some text and rows of buttons.
local Dialog = Widget:extend{ line_h = 34, button_h = 66 }
Ui.Dialog = Dialog
function Dialog:init()
    local s = screen_rect()
    self.face = Font:getFace("NotoSans-Regular.ttf", 22)
    self.w = math.min(520, s.w - 40)
    self.lines = wrap(self.title or self.text or "", self.face, true, self.w - 56)
    self.buttons = self.buttons or {}
    self.text_h = #self.lines * self.line_h + 48
    local h = self.text_h + (self.extra_h or 0) + #self.buttons * self.button_h
    self.dimen = Geom:new{ x = math.floor((s.w - self.w) / 2), y = math.floor((s.h - h) / 2), w = self.w, h = h }
    self.ges_events = { Tap = { { ges = "tap" } } }
end
function Dialog:paintTo(_, x, y)
    kt.rect(x, y, self.dimen.w, self.dimen.h, WHITE)
    Canvas:paintBorder(x, y, self.dimen.w, self.dimen.h, 3, BLACK)
    for i, line in ipairs(self.lines) do
        draw_text(line, self.face, self.title ~= nil, x + 28, y + 24 + (i - 1) * self.line_h, self.line_h)
    end
    if self.paint_extra then self:paint_extra(x, y + self.text_h) end
    local top = y + self.dimen.h - #self.buttons * self.button_h
    for r, row in ipairs(self.buttons) do
        local by, bw = top + (r - 1) * self.button_h, self.dimen.w / #row
        kt.rect(x, by, self.dimen.w, 1, BLACK)
        for i, button in ipairs(row) do
            local bx = math.floor(x + (i - 1) * bw)
            if i > 1 then kt.rect(bx, by, 1, self.button_h, BLACK) end
            draw_text(button.text, self.face, true, bx, by, self.button_h, "center", math.floor(bw))
        end
    end
end
function Dialog:onTap(_, ev)
    local d = self.dimen
    if not d:contains(ev.pos) then
        if self.tap_close then UIManager:close(self) end
        return true
    end
    local top = d.y + d.h - #self.buttons * self.button_h
    local row = self.buttons[math.floor((ev.pos.y - top) / self.button_h) + 1]
    if ev.pos.y >= top and row then
        local button = row[math.floor((ev.pos.x - d.x) / (d.w / #row)) + 1]
        if button and button.callback then button.callback() end
    elseif self.tap_extra then
        self:tap_extra(ev.pos.x - d.x, ev.pos.y - d.y - self.text_h)
    elseif self.tap_close then
        UIManager:close(self)
    end
    return true
end

Ui.InfoMessage = Dialog:extend{ tap_close = true }
Ui.ButtonDialog = Dialog:extend{ tap_close = true }
Ui.Notification = Dialog:extend{ tap_close = true }
function Ui.Notification:onShow()
    UIManager:scheduleIn(2, function() UIManager:close(self) end)
end

Ui.ConfirmBox = Dialog:extend{}
function Ui.ConfirmBox:init()
    self.buttons = { {
        { text = self.cancel_text or "Hủy", callback = function() UIManager:close(self) end },
        { text = self.ok_text or "Đồng ý", callback = function()
            UIManager:close(self)
            if self.ok_callback then self.ok_callback() end
        end },
    } }
    Dialog.init(self)
end

-- Day and month and year, or hour and minute, each with a plus and a minus.
Ui.DateTimeWidget = Dialog:extend{ extra_h = 220 }
local function days_in(year, month) return os.date("*t", os.time{ year = year, month = month + 1, day = 0 }).day end
function Ui.DateTimeWidget:init()
    self.title = self.title_text
    self.fields = self.year and {
        { key = "day", low = 1, high = 31, form = "%02d" }, { key = "month", low = 1, high = 12, form = "%02d" },
        { key = "year", low = 2020, high = 2099, form = "%d" },
    } or { { key = "hour", low = 0, high = 23, form = "%02d" }, { key = "min", low = 0, high = 59, step = 5, form = "%02d" } }
    local function finish(callback)
        return function()
            UIManager:close(self)
            if callback then callback(self) end
        end
    end
    self.buttons = { {
        { text = self.cancel_text or "Hủy", callback = finish(nil) },
        { text = self.ok_text or "Chọn", callback = finish(self.callback) },
    } }
    if self.extra_text then table.insert(self.buttons, 1, { { text = self.extra_text, callback = function() self.extra_callback(self) end } }) end
    Dialog.init(self)
end
function Ui.DateTimeWidget:paint_extra(x, y)
    local big = Font:getFace("NotoSans-Regular.ttf", 38)
    local w = self.dimen.w / #self.fields
    for i, f in ipairs(self.fields) do
        local fx = math.floor(x + (i - 1) * w)
        for row, text in ipairs({ "+", string.format(f.form, self[f.key]), "−" }) do
            draw_text(text, big, true, fx, y + (row - 1) * 70, 70, "center", math.floor(w))
        end
    end
end
function Ui.DateTimeWidget:tap_extra(x, y)
    local f = self.fields[math.floor(x / (self.dimen.w / #self.fields)) + 1]
    local step = y >= 0 and y < 70 and 1 or y >= 140 and y < 210 and -1 or 0
    if not f or step == 0 then return end
    local high = f.key == "day" and days_in(self.year, self.month) or f.high
    local value = self[f.key] + step * (f.step or 1)
    if value > high then value = f.low elseif value < f.low then value = high - (high - f.low) % (f.step or 1) end
    self[f.key] = value
    if self.day then self.day = math.min(self.day, days_in(self.year, self.month)) end
    UIManager:setDirty(self, "ui", self.dimen)
end

return Ui
