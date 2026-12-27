local Cache = require("offline")
local Client = require("client")
local Feed = require("feed")
local Kit = require("kit")
local Store = require("store")
local UIManager = require("ui/uimanager")

local Page = Kit.Page
local SERIF = "NotoSerif-Regular.ttf"

local ChatView = Page:extend{ name = "kt_chat" }

function ChatView:init()
    Page.init(self)
    self.data_dir = self.plugin.data_dir
    self.suspended = false
    self.waiting = false
    self.wait = nil
    self.page = 1
    self.pages = {}
    self.answer_key = nil
    self.messages = Cache.read_chat(self.data_dir)

    local pending = nil
    local opts = self.opts or {}
    local preset = opts.preset
    if type(preset) == "table" and type(preset.question) == "string" then
        local question = Feed.clean_text(Feed.sanitize_text(preset.question))
        if question ~= "" then
            self.messages = {}
            local msg = self:new_user_message(question, preset.display)
            msg.id = Feed.make_chat_id()
            self.messages[1] = msg
            Cache.write_chat(self.data_dir, self.messages)
            self.waiting = true
            pending = msg
        end
    end
    self:build()
    if pending then
        UIManager:nextTick(function()
            if self.closed then return end
            self.waiting = false
            self:start_send(pending)
        end)
    end
end

function ChatView:new_user_message(text, display)
    local msg = { role = "user", text = text }
    if type(display) == "string" then
        local clean = Feed.clean_text(Feed.sanitize_text(display))
        if clean ~= "" then msg.display = clean end
    end
    return msg
end

local function build_answer_lines(view, text)
    local out = {}
    local max_w = view:SW(552)
    local measure = function(s) return Kit.measure(s, 22, false, SERIF) end
    local first_para = true
    for _, para in ipairs(Feed.split_lines(text)) do
        local clean = Feed.trim(para)
        if clean ~= "" then
            local wrapped = Feed.wrap_text(clean, max_w, measure)
            for i, line in ipairs(wrapped) do
                out[#out + 1] = {
                    text = line, height = 35,
                    gap_before = (first_para and i == 1) and 0 or (i == 1 and 12 or 0),
                }
            end
            first_para = false
        end
    end
    return out
end

function ChatView:draw_question(display)
    local max_text_w = self:SW(400)
    local measure = function(s) return Kit.measure(s, 20, false, nil) end
    local wrapped = Feed.wrap_text(display, max_text_w, measure)
    if #wrapped == 0 then wrapped = { "" } end
    if #wrapped > 2 then
        wrapped = {
            wrapped[1],
            Feed.truncate_to_width(wrapped[2] .. "…", max_text_w, measure),
        }
    end
    local widest = 0
    for _, line in ipairs(wrapped) do
        local w = Kit.measure(line, 20, false, nil) / self.sx
        if w > widest then widest = w end
    end
    local box_w = math.min(440, math.max(80, math.ceil(widest) + 40))
    local box_h = 20 + #wrapped * 32
    local box_x = 576 - box_w
    local box_y = 92
    self:add_box(box_x, box_y, box_w, box_h, { fill = "black", radius = 14 })
    for i, line in ipairs(wrapped) do
        self:add_text(line, box_x + 20, box_y + 34 + (i - 1) * 32, 20, { color = "white" })
    end
    return box_y + box_h
end

function ChatView:draw_retry()
    local x, y, w, h = 212, 640, 176, 50
    self:add_box(x, y, w, h, { radius = 25, border = 2 })
    self:add_text("Thử lại", x + w / 2, y + 33, 18, { bold = true, align = "center" })
    self:tap(x, y, w, h, { on_tap = function() self:retry() end })
end

function ChatView:draw_answer_buttons()
    local defs = {
        { name = "Ngắn hơn", cb = function() self:send_question("Trả lời ngắn hơn") end },
        { name = "Giải thích", cb = function() self:send_question("Giải thích kỹ hơn") end },
        { name = "Lưu ghi chú", cb = function() self:save_note() end },
    }
    for i, def in ipairs(defs) do
        local x = 24 + (i - 1) * 188
        self:add_box(x, 640, 176, 50, { radius = 25, border = 2 })
        self:add_text(def.name, x + 88, 673, 18, { bold = true, align = "center" })
        self:tap(x, 640, 176, 50, { on_tap = def.cb })
    end
end

function ChatView:build()
    self:clear()
    self:topbar("Chat AI", {
        icon = "plus",
        on_tap = function() self:new_conversation() end,
    })
    local messages = self.messages
    local last = messages[#messages]
    if not last then
        self:add_text("Hỏi bất cứ điều gì.", 300, 330, 20, { align = "center" })
    else
        local user_index = nil
        for i = #messages, 1, -1 do
            if messages[i].role == "user" then user_index = i; break end
        end
        if user_index then
            local user = messages[user_index]
            local display = user.display and user.display ~= "" and user.display or user.text
            local box_bottom = self:draw_question(display)
            local answer_top = box_bottom + 22
            local answer = last.role == "assistant" and last or nil
            if self.waiting then
                self:add_text("Đang trả lời…", 24, answer_top + 22, 22, { font = SERIF })
            elseif answer then
                if self.answer_key ~= answer then
                    self.answer_key = answer
                    self.page = 1
                end
                local lines = build_answer_lines(self, answer.text)
                self.pages = Feed.paginate_lines(lines, 630 - answer_top)
                if self.page < 1 then self.page = 1 end
                if self.page > #self.pages then self.page = #self.pages end
                if self.page < 1 then self.page = 1 end
                local page_lines = self.pages[self.page] or {}
                local cursor = answer_top
                for i, line in ipairs(page_lines) do
                    local gap = i == 1 and 0 or (line.gap_before or 0)
                    local top = cursor + gap
                    self:add_text(line.text, 24, top + 22, 22, { font = SERIF })
                    cursor = top + 35
                end
                self:tap(24, answer_top, 184, 630 - answer_top, {
                    on_tap = function() self:turn(-1) end,
                })
                self:tap(392, answer_top, 184, 630 - answer_top, {
                    on_tap = function() self:turn(1) end,
                })
                self:draw_answer_buttons()
            else
                if user.error and user.error ~= "" then
                    self:add_para(user.error, 24, answer_top + 22, 20, 552, 30, { limit = 5 })
                end
                self:draw_retry()
            end
        end
    end

    self:add_box(24, 714, 480, 62, { radius = 10, border = 2 })
    self:add_text("Hỏi tiếp…", 44, 753, 21)
    self:add_box(514, 714, 62, 62, { fill = "black", radius = 10 })
    self:add_icon("send-white", 530, 730, 30)
    self:tap(24, 714, 480, 62, { on_tap = function() self:ask_input() end })
    self:tap(514, 714, 62, 62, { on_tap = function() self:ask_input() end })
end

function ChatView:ask_input()
    if self.waiting then return end
    local last = self.messages[#self.messages]
    if last and last.role == "user" then
        Kit.notify("Bấm Thử lại hoặc nút + để hỏi câu mới.")
        return
    end
    Kit.input_dialog{
        title = "Hỏi Chat AI",
        input_hint = "Hỏi tiếp…",
        ok_text = "Gửi",
        on_ok = function(text)
            local clean = Feed.clean_text(Feed.sanitize_text(text))
            if clean == "" then
                Kit.notify("Chưa nhập câu hỏi.")
                return false
            end
            self:send_question(clean)
            return true
        end,
    }
end

function ChatView:send_question(text)
    if self.waiting then return end
    local clean = Feed.clean_text(Feed.sanitize_text(text))
    if clean == "" then return end
    local msg = self:new_user_message(clean)
    msg.id = Feed.make_chat_id()
    self.messages[#self.messages + 1] = msg
    Cache.write_chat(self.data_dir, self.messages)
    self:start_send(msg)
end

function ChatView:start_send(msg)
    if self.closed then return end
    if self.wait then self.wait.stop(); self.wait = nil end
    self.waiting = true
    self:build()
    self:refresh(nil)
    local payload = Feed.chat_payload(self.messages)
    if not payload then
        self.waiting = false
        msg.error = "Tin nhắn không hợp lệ"
        msg.error_kind = "host"
        Cache.write_chat(self.data_dir, self.messages)
        self:build()
        self:refresh(nil)
        return
    end
    local id = msg.id
    local posted = false
    local function request_fn()
        if not posted then
            posted = true
            return Client.request(self.plugin, "POST", "/chat?id=" .. id, payload)
        end
        return Client.request(self.plugin, "GET", "/chat?id=" .. id)
    end
    self.wait = Client.wait(self, request_fn, function(data)
        self.wait = nil
        if self.closed then return end
        self.waiting = false
        local answer = type(data.text) == "string"
            and Feed.clean_text(Feed.sanitize_text(data.text)) or ""
        if answer == "" then
            msg.error = "Không có câu trả lời."
            msg.error_kind = "host"
        else
            msg.error = nil
            msg.error_kind = nil
            self.messages[#self.messages + 1] = { role = "assistant", text = answer }
            self.page = 1
        end
        Cache.write_chat(self.data_dir, self.messages)
        self:build()
        self:refresh(nil)
    end, function(message, kind)
        self.wait = nil
        if self.closed then return end
        self.waiting = false
        msg.error = message
        msg.error_kind = kind or "host"
        Cache.write_chat(self.data_dir, self.messages)
        self:build()
        self:refresh(nil)
    end)
end

function ChatView:retry()
    if self.waiting then return end
    local last = self.messages[#self.messages]
    if not last or last.role ~= "user" then return end
    if last.error_kind == "host" or not Feed.valid_chat_id(last.id) then
        last.id = Feed.make_chat_id()
    end
    last.error = nil
    last.error_kind = nil
    Cache.write_chat(self.data_dir, self.messages)
    self:start_send(last)
end

function ChatView:new_conversation()
    if #self.messages == 0 then return end
    if self.wait then
        self.wait.stop()
        self.wait = nil
    end
    self.waiting = false
    self.messages = {}
    self.answer_key = nil
    self.page = 1
    Cache.write_chat(self.data_dir, self.messages)
    self:build()
    self:refresh(nil)
end

function ChatView:save_note()
    local count = #self.messages
    if count < 2 then return end
    local answer = self.messages[count]
    local user = self.messages[count - 1]
    if answer.role ~= "assistant" or user.role ~= "user" then return end
    local question = user.display and user.display ~= "" and user.display or user.text
    local note = question .. "\n" .. answer.text
    Store.save_note(self.plugin.data, nil, note, os.time())
    self.plugin:save()
    Kit.notify("Đã lưu ghi chú.")
end

function ChatView:turn(delta)
    local target = self.page + delta
    if target < 1 or target > #self.pages or target == self.page then return end
    self.page = target
    self:build()
    self:refresh(nil)
end

function ChatView:onSwipe(arg, ges_ev)
    if ges_ev.direction == "west" then
        self:turn(1)
    elseif ges_ev.direction == "east" then
        self:turn(-1)
    end
    return true
end

function ChatView:handleSuspend()
    if self.suspended then return end
    self.suspended = true
    if self.wait then
        self.wait.stop()
        self.wait = nil
    end
    self.waiting = false
end

function ChatView:handleResume()
    if self.closed then return end
    self.suspended = false
    self:build()
    self:refresh(nil)
end

function ChatView:on_closed()
    if self.wait then
        self.wait.stop()
        self.wait = nil
    end
end

function ChatView:onCloseWidget()
    Page.onCloseWidget(self)
end

return ChatView
