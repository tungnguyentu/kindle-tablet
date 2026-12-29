-- A full-screen text editor with a Vietnamese (Telex) keyboard, with the interface of KOReader's InputDialog.
local kt = require("kt")
local Telex = require("telex")
local Ui = require("ui")

local UIManager = Ui.UIManager
local Input = Ui.Widget:extend{ covers_fullscreen = true, input = "", line_h = 36 }

local KEYS = {
    letters = { "qwertyuiop", "asdfghjkl", "^zxcvbnm<", "1E,_.\n" },
    symbols = { "1234567890", "@#$%&-+()", "*\"':;!?/<", "1E,_.\n" },
}
local LABEL = { ["^"] = "HOA", ["<"] = "xóa", ["1"] = "123", ["\n"] = "xuống dòng", ["_"] = "" }
local WIDE = { ["_"] = 3.4, ["1"] = 1.5, ["\n"] = 2.4, ["^"] = 1.5, ["<"] = 1.5, E = 1.5 }
local KEY_H = 66

function Input:init()
    local w, h = kt.size()
    self.dimen = Ui.Geom:new{ x = 0, y = 0, w = w, h = h }
    self.face = self.input_face or Ui.Font:getFace("cfont", 24)
    self.small = Ui.Font:getFace("cfont", 20)
    self.chars = Telex.chars(self.input)
    self.cursor = self.cursor_at_end == false and 0 or #self.chars
    self.telex, self.shift, self.page, self.top_line = true, false, "letters", 1
    -- The first row of buttons is the bar at the top; the note editor has none and closes with its icon.
    self.actions = self.buttons and self.buttons[1] or {}
    self.kb_top = h - 4 * KEY_H - 8
    self.ges_events = { Tap = { { ges = "tap" } }, Hold = { { ges = "hold" } }, Swipe = { { ges = "swipe" } } }
    self:make_keys()
    self:wrap()
end

function Input:onShowKeyboard() end
function Input:getInputText() return table.concat(self.chars) end

function Input:make_keys()
    self.keys = {}
    for r, row in ipairs(KEYS[self.page]) do
        local total, list = 0, {}
        for ch in row:gmatch(".") do
            list[#list + 1] = ch
            total = total + (WIDE[ch] or 1)
        end
        local unit = self.dimen.w / math.max(10, total)
        local x = (self.dimen.w - unit * total) / 2
        for _, ch in ipairs(list) do
            local w = unit * (WIDE[ch] or 1)
            -- On the symbol page the first row has a real digit 1.
            local special = r >= 3 and (ch == "^" or ch == "<") or r == 4 and (ch == "1" or ch == "E" or ch == "_" or ch == "\n")
            self.keys[#self.keys + 1] = { ch = ch, special = special, x = math.floor(x), y = self.kb_top + (r - 1) * KEY_H,
                w = math.floor(x + w) - math.floor(x), h = KEY_H }
            x = x + w
        end
    end
end

-- Lines as pairs of positions: a line holds the characters from+1 .. to.
function Input:wrap()
    local width, lines, from, space = self.dimen.w - 48, {}, 0, nil
    local id, size = self.face.id, self.face.size
    local x, i = 0, 1
    while i <= #self.chars do
        local ch = self.chars[i]
        if ch == "\n" then
            lines[#lines + 1] = { from = from, to = i - 1 }
            from, space, x = i, nil, 0
        else
            local w = kt.text_width(id, size, ch)
            if x + w > width and i - 1 > from and ch ~= " " then
                local cut = space or i - 1
                lines[#lines + 1] = { from = from, to = cut }
                from, space, x, i = cut, nil, 0, cut
            else
                x = x + w
                if ch == " " then space = i end
            end
        end
        i = i + 1
    end
    lines[#lines + 1] = { from = from, to = #self.chars }
    self.lines = lines
    self.cursor_line = #lines
    for n, line in ipairs(lines) do
        if self.cursor >= line.from and self.cursor <= line.to and (self.cursor < line.to or not lines[n + 1] or lines[n + 1].from > self.cursor) then
            self.cursor_line = n
            break
        end
    end
    local rows = self:rows()
    if self.cursor_line < self.top_line then self.top_line = self.cursor_line end
    if self.cursor_line >= self.top_line + rows then self.top_line = self.cursor_line - rows + 1 end
end

local TEXT_TOP = 88
function Input:rows() return math.floor((self.kb_top - 12 - TEXT_TOP) / self.line_h) end

function Input:paintTo()
    local w = self.dimen.w
    kt.rect(0, 0, w, self.dimen.h, 255)
    if self.title_bar_left_icon then
        self.icon = self.icon or Ui.ImageWidget:new{ file = Ui.icon_dir .. "/" .. self.title_bar_left_icon .. ".svg", width = 32, height = 32 }
        self.icon:paintTo(nil, 24, 24)
        Ui.draw_text(self.title or "", self.small, true, 96, 12, 56)
    else
        Ui.draw_text(self.title or "", self.small, true, 24, 12, 56)
        for i, button in ipairs(self.actions) do
            Ui.draw_text(button.text, self.small, true, w - (#self.actions - i + 1) * 110, 12, 56, "center", 110)
        end
    end
    kt.rect(24, 74, w - 48, 3, 0)
    self:paint_text()
    kt.rect(0, self.kb_top - 6, w, 2, 0)
    for _, key in ipairs(self.keys) do self:paint_key(key) end
end

function Input:paint_text()
    local w = self.dimen.w
    kt.rect(0, TEXT_TOP - 4, w, self.kb_top - 12 - TEXT_TOP, 255)
    if #self.chars == 0 and self.input_hint and self.input_hint ~= "" then
        Ui.draw_text(self.input_hint, self.small, false, 30, TEXT_TOP, self.line_h, nil, nil, 110)
    end
    for row = 0, self:rows() - 1 do
        local n = self.top_line + row
        local line = self.lines[n]
        if not line then break end
        local y = TEXT_TOP + row * self.line_h
        Ui.draw_text(table.concat(self.chars, "", line.from + 1, line.to), self.face, false, 24, y, self.line_h)
        if n == self.cursor_line then
            local x = 24 + kt.text_width(self.face.id, self.face.size, table.concat(self.chars, "", line.from + 1, self.cursor))
            kt.rect(x, y + 3, 2, self.line_h - 6, 0)
        end
    end
end

function Input:paint_key(key)
    kt.rect(key.x, key.y, key.w, key.h, 255)
    kt.round(key.x + 2, key.y + 3, key.w - 4, key.h - 6, 8, 0, 1)
    local label = key.ch
    if key.special then
        if key.ch == "E" then label = self.telex and "VI" or "EN"
        elseif key.ch == "1" and self.page == "symbols" then label = "abc"
        else label = LABEL[key.ch] end
    elseif self.shift and self.page == "letters" then label = label:upper() end
    Ui.draw_text(label, #label > 3 and key.special and Ui.Font:getFace("cfont", 17) or self.small, false, key.x, key.y, key.h, "center", key.w)
    if key.special and key.ch == "^" and self.shift then kt.invert(key.x + 4, key.y + 5, key.w - 8, key.h - 10) end
end

function Input:insert(ch)
    if self.telex and ch:match("^%a$") then
        local from = self.cursor
        while from > 0 and #self.chars[from] > 1 or from > 0 and self.chars[from]:match("^%a$") do from = from - 1 end
        local word = Telex.chars(Telex.type(table.concat(self.chars, "", from + 1, self.cursor), ch))
        for _ = from + 1, self.cursor do table.remove(self.chars, from + 1) end
        for i, c in ipairs(word) do table.insert(self.chars, from + i, c) end
        self.cursor = from + #word
    else
        table.insert(self.chars, self.cursor + 1, ch)
        self.cursor = self.cursor + 1
    end
end

function Input:press(key)
    local all = false
    if not key.special then
        self:insert(self.shift and self.page == "letters" and key.ch:upper() or key.ch)
        if self.shift then self.shift, all = false, true end
    elseif key.ch == "^" then self.shift, all = not self.shift, true
    elseif key.ch == "E" then self.telex, all = not self.telex, true
    elseif key.ch == "_" then self:insert(" ")
    elseif key.ch == "1" then
        self.page, all = self.page == "letters" and "symbols" or "letters", true
        self:make_keys()
    elseif key.ch == "<" then
        if self.cursor > 0 then
            table.remove(self.chars, self.cursor)
            self.cursor = self.cursor - 1
        end
    elseif key.ch == "\n" then
        if self.allow_newline then self:insert("\n") else
            for _, button in ipairs(self.actions) do
                if button.is_enter_default then return button.callback() end
            end
        end
    end
    self:wrap()
    UIManager:setDirty(self, "ui", { x = 0, y = TEXT_TOP - 4, w = self.dimen.w, h = (all and self.dimen.h or self.kb_top - 8) - TEXT_TOP + 4 })
end

function Input:onTap(_, ev)
    local x, y = ev.pos.x, ev.pos.y
    if y >= self.kb_top then
        for _, key in ipairs(self.keys) do
            if x >= key.x and x < key.x + key.w and y >= key.y and y < key.y + key.h then self:press(key) break end
        end
    elseif y < 76 then
        if self.title_bar_left_icon then
            if x < 90 and self.title_bar_left_icon_tap_callback then self.title_bar_left_icon_tap_callback() end
        else
            local i = #self.actions - math.floor((self.dimen.w - 1 - x) / 110)
            if self.actions[i] then self.actions[i].callback() end
        end
    else
        local line = self.lines[math.min(#self.lines, self.top_line + math.max(0, math.floor((y - TEXT_TOP) / self.line_h)))]
        local at, pos = 24, line.from
        while pos < line.to do
            local w = kt.text_width(self.face.id, self.face.size, self.chars[pos + 1])
            if at + w / 2 > x then break end
            at, pos = at + w, pos + 1
        end
        self.cursor = pos
        self:wrap()
        UIManager:setDirty(self, "ui", { x = 0, y = TEXT_TOP - 4, w = self.dimen.w, h = self.kb_top - 8 - TEXT_TOP })
    end
    return true
end

-- Holding the delete key removes a word.
function Input:onHold(_, ev)
    for _, key in ipairs(self.keys) do
        if key.special and key.ch == "<" and ev.pos.x >= key.x and ev.pos.x < key.x + key.w and ev.pos.y >= key.y and ev.pos.y < key.y + key.h then
            while self.cursor > 0 and self.chars[self.cursor]:match("%s") do table.remove(self.chars, self.cursor) self.cursor = self.cursor - 1 end
            while self.cursor > 0 and not self.chars[self.cursor]:match("%s") do table.remove(self.chars, self.cursor) self.cursor = self.cursor - 1 end
            self:wrap()
            UIManager:setDirty(self, "ui", { x = 0, y = TEXT_TOP - 4, w = self.dimen.w, h = self.kb_top - 8 - TEXT_TOP })
            return true
        end
    end
    return self:onTap(nil, ev)
end

function Input:onSwipe(_, ev)
    local step = ev.direction == "north" and self:rows() - 1 or ev.direction == "south" and 1 - self:rows() or 0
    if step == 0 or ev.pos.y >= self.kb_top then return true end
    self.top_line = math.max(1, math.min(#self.lines, self.top_line + step))
    UIManager:setDirty(self, "ui", { x = 0, y = TEXT_TOP - 4, w = self.dimen.w, h = self.kb_top - 8 - TEXT_TOP })
    return true
end

return Input
