local Cache = require("offline")
local Client = require("client")
local Feed = require("feed")
local Kit = require("kit")
local Store = require("store")
local UIManager = require("ui/uimanager")

local Page = Kit.Page
local SERIF = Kit.FONT_SERIF
local ANSWER_BOTTOM = 624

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
    local measure = function(s) return Kit.measure(s, 24, false, SERIF) end
    local blocks = Feed.answer_blocks(text)
    local prev_kind = nil
    for _, block in ipairs(blocks) do
        local kind = block.kind
        local x = kind == "li" and 64 or 24
        local width = kind == "li" and 512 or 552
        local first_gap
        if #out == 0 then
            first_gap = 0
        elseif kind == "li" and prev_kind == "li" then
            first_gap = 5
        elseif kind == "li" then
            first_gap = 10
        elseif prev_kind == "li" then
            first_gap = 8
        else
            first_gap = 14
        end
        local wrapped = Feed.wrap_text(block.text, view:SW(width), measure)
        for i, line in ipairs(wrapped) do
            out[#out + 1] = {
                text = line,
                x = x,
                size = 24,
                height = 37,
                gap_before = (i == 1) and first_gap or 0,
                number = (kind == "li" and i == 1) and block.number or nil,
            }
        end
        prev_kind = kind
    end
    return out
end

function ChatView:draw_question(display)
    local max_w = self:SW(552)
    local measure = function(s) return Kit.measure(s, 28, true, SERIF) end
    local wrapped = Feed.wrap_text(display, max_w, measure)
    if #wrapped == 0 then wrapped = { "" } end
    if #wrapped > 3 then
        wrapped = {
            wrapped[1],
            wrapped[2],
            Feed.truncate_to_width(wrapped[3] .. "…", max_w, measure),
        }
    end
    local top = 100
    local step = 40
    for i, line in ipairs(wrapped) do
        local baseline = Kit.top_baseline(top + (i - 1) * step, 28, step, SERIF)
        self:add_text(line, 24, baseline, 28, { bold = true, font = SERIF })
    end
    return top + #wrapped * step + 16
end

function ChatView:draw_empty(now)
    local y0 = 88
    self:add_text("0", 24, y0 + 62, 48, { font = Kit.FONT_PHUDU })
    self:add_text("câu", 24, y0 + 92, 17)
    self:add_text("Hỏi bất cứ điều gì.", 120, y0 + 42, 25, { bold = true })
    self:add_para_top("Chạm thanh bên dưới để hỏi câu đầu tiên.", 120, y0 + 60, 21, 456, 33)
end

function ChatView:draw_retry()
    local x, y, w, h = 212, 632, 176, 52
    self:add_box(x, y, w, h, { border = 2 })
    self:add_text("Thử lại", x + w / 2, 665, 20, { bold = true, align = "center" })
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
        self:add_box(x, 632, 176, 52, { border = 2 })
        self:add_text(def.name, x + 88, 665, 20, { bold = true, align = "center" })
        self:tap(x, 632, 176, 52, { on_tap = def.cb })
    end
end

function ChatView:build()
    self:clear()
    self:topbar("Hỏi AI", {
        icon = "plus",
        on_tap = function() self:new_conversation() end,
    })
    self:add_line(24, 88, 576, { width = 3 })
    local messages = self.messages
    local last = messages[#messages]
    if not last then
        self:draw_empty(os.time())
    else
        local user_index = nil
        for i = #messages, 1, -1 do
            if messages[i].role == "user" then user_index = i; break end
        end
        if user_index then
            local user = messages[user_index]
            local display = user.display and user.display ~= "" and user.display or user.text
            local answer_top = self:draw_question(display)
            local answer = last.role == "assistant" and last or nil
            if self.waiting then
                self:add_text("Đang trả lời…", 24, answer_top + 28, 24, { font = SERIF })
            elseif answer then
                if self.answer_key ~= answer then
                    self.answer_key = answer
                    self.page = 1
                end
                local lines = build_answer_lines(self, answer.text)
                self.pages = Feed.paginate_lines(lines, math.max(1, ANSWER_BOTTOM - answer_top))
                if self.page < 1 then self.page = 1 end
                if self.page > #self.pages then self.page = #self.pages end
                if self.page < 1 then self.page = 1 end
                local page_lines = self.pages[self.page] or {}
                local cursor = answer_top
                for i, line in ipairs(page_lines) do
                    local gap = i == 1 and 0 or (line.gap_before or 0)
                    local top = cursor + gap
                    local baseline = Kit.top_baseline(top, 24, 37, SERIF)
                    if line.number then
                        self:add_text(line.number, 24, top + 27, 28, {
                            font = Kit.FONT_PHUDU,
                        })
                    end
                    self:add_text(line.text, line.x, baseline, 24, { font = SERIF })
                    cursor = top + 37
                end
                self:tap(24, answer_top, 184, math.max(48, ANSWER_BOTTOM - answer_top), {
                    on_tap = function() self:turn(-1) end,
                })
                self:tap(392, answer_top, 184, math.max(48, ANSWER_BOTTOM - answer_top), {
                    on_tap = function() self:turn(1) end,
                })
                self:draw_answer_buttons()
            else
                if user.error and user.error ~= "" then
                    self:add_para_top(user.error, 24, answer_top, 22, 552, 34, {
                        font = SERIF, limit = 5,
                    })
                end
                self:draw_retry()
            end
        end
    end

    self:add_box(0, 704, 600, 96, { fill = "black" })
    self:add_text("Hỏi tiếp…", 24, 760, 24, { font = SERIF, color = "white" })
    self:add_icon("send-white", 536, 732, 40)
    self:tap(0, 704, 600, 96, { on_tap = function() self:ask_input() end })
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
