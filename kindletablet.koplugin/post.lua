local Cache = require("offline")
local Client = require("client")
local Feed = require("feed")
local Kit = require("kit")
local UIManager = require("ui/uimanager")

local Page = Kit.Page
local SERIF = Kit.FONT_SERIF
local MONO = "DroidSansMono.ttf"
local CONTENT_TOP = 84
local CONTENT_HEIGHT = 624

local PostView = Page:extend{ name = "kt_post" }

local function url_quote(s)
    return (tostring(s):gsub("[^0-9A-Za-z_%-%.~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

function PostView:init()
    Page.init(self)
    self.source = self.source or {}
    self.feed = self.source.feed or "saved"
    self.list_page = self.source.page or 1
    self.post = Feed.normalize_post(self.post) or { id = nil, handle = "", author = "", time = "",
        text = "", quote = "", article = "", media = false, more = false }
    self.full = nil
    self.blocks = {}
    self.pages = {}
    self.page = 1
    self.loading = false
    self.error = nil
    self.wait = nil
    self.suspended = false
    self.interrupted = false

    self.data_dir = self.plugin.data_dir
    local id = self.post.id
    if id then
        local cached = Cache.read_post(self.data_dir, id)
        if cached then
            Cache.touch_post(self.data_dir, id)
            self:set_post(cached)
            self:build()
            return
        end
        self.loading = true
        self:build()
        UIManager:nextTick(function()
            if not self.closed then self:start_fetch() end
        end)
    else
        self.error = "Không có bài này"
        self:build()
    end
end

function PostView:set_post(full)
    self.full = full
    self.blocks = full.blocks or {}
    self.pages = self:layout()
    self.page = 1
    self.error = nil
    self.loading = false
end

local function add_wrapped(out, text, opts)
    if type(text) ~= "string" or text == "" then return end
    local wrapped = Feed.wrap_text(text, opts.max_w, function(s)
        return Kit.measure(s, opts.size, opts.bold, opts.font)
    end)
    for i, line in ipairs(wrapped) do
        out[#out + 1] = {
            text = line, x = opts.x, size = opts.size, bold = opts.bold, font = opts.font,
            height = opts.step, gap_before = i == 1 and opts.gap_before or 0,
            quote = opts.quote,
        }
    end
end

function PostView:layout()
    local out = {}
    local sx = self.sx
    local styles = {
        title = { size = 36, bold = true, font = SERIF, step = 48, x = 24, width = 552 },
        h = { size = 27, bold = true, font = SERIF, step = 38, x = 24, width = 552 },
        p = { size = 25, bold = false, font = SERIF, step = 40, x = 24, width = 552 },
        li = { size = 25, bold = false, font = SERIF, step = 40, x = 24, width = 552 },
        quote = { size = 25, bold = false, font = SERIF, step = 40, x = 48, width = 528 },
        code = { size = 17, bold = false, font = MONO, step = 25, x = 32, width = 536 },
        note = { size = 17, bold = false, font = SERIF, step = 26, x = 24, width = 552 },
    }
    local prev_kind = nil
    local function gap_before(kind)
        if not prev_kind then return 0 end
        if prev_kind == "title" then return 24 end
        if prev_kind == "h" then return 8 end
        if kind == "h" then return prev_kind == "p" and 6 or 10 end
        if kind == "li" then return prev_kind == "li" and 2 or 6 end
        if prev_kind == "li" then return 10 end
        return 10
    end
    for _, block in ipairs(self.blocks) do
        local kind = block.kind
        local style = styles[kind] or styles.p
        local gap = gap_before(kind)
        if kind == "li" then
            local bullet = "• "
            local bullet_w = Kit.measure(bullet, style.size, style.bold, style.font)
            local indent = bullet_w / sx
            local text_w = math.max(1, self:SW(style.width) - bullet_w)
            local wrapped = Feed.wrap_text(block.text, text_w, function(s)
                return Kit.measure(s, style.size, style.bold, style.font)
            end)
            for i, line in ipairs(wrapped) do
                out[#out + 1] = {
                    text = i == 1 and (bullet .. line) or line,
                    x = i == 1 and style.x or (style.x + indent),
                    size = style.size, bold = style.bold, font = style.font,
                    height = style.step, gap_before = i == 1 and gap or 0,
                }
            end
        elseif kind == "code" then
            local max_w = self:SW(style.width)
            local first = true
            for _, raw_line in ipairs(Feed.split_lines(block.text)) do
                local chunks = Feed.wrap_code_line(raw_line, max_w, function(s)
                    return Kit.measure(s, style.size, style.bold, style.font)
                end)
                for _, line in ipairs(chunks) do
                    out[#out + 1] = {
                        text = line, x = style.x, size = style.size, bold = style.bold, font = style.font,
                        height = style.step, gap_before = first and gap or 0,
                    }
                    first = false
                end
            end
        else
            local first = #out + 1
            add_wrapped(out, block.text, {
                x = style.x, max_w = self:SW(style.width), size = style.size,
                bold = style.bold, font = style.font, step = style.step,
                gap_before = gap, quote = kind == "quote",
            })
            for i = first, #out do out[i].keep = kind == "h" or kind == "title" end
        end
        prev_kind = kind
    end
    return Feed.paginate_lines(out, CONTENT_HEIGHT)
end

function PostView:build()
    self:clear()
    local author = Feed.author_of(self.full or self.post)
    if author == "" then author = "Bài viết" end
    self:add_icon("home", 24, 24, 32)
    self:tap(12, 8, 56, 56, {
        on_tap = function() self.plugin:showHome() end,
    })
    self:add_text(author, 120, 48, 22, { bold = true, max_width = 400 })
    self:add_icon("back", 544, 24, 32)
    self:tap(528, 8, 64, 56, {
        on_tap = function() self:back() end,
    })
    if self.loading then
        self:add_text("Đang tải…", 300, 400, 22, { align = "center" })
    elseif self.error then
        self:add_para_top(self.error, 24, 140, 21, 552, 32)
    elseif #self.pages > 0 then
        self:render_page()
    else
        self:add_text("Bài không có nội dung.", 300, 400, 22, { align = "center" })
    end

    self:add_box(0, 728, 600, 72, { fill = "black" })
    self:add_icon("sparkles", 24, 748, 32, { white = true })
    self:add_text("Tóm tắt", 68, 772, 22, { bold = true, color = "white" })
    self:tap(0, 728, 300, 72, { on_tap = function() self:summarize() end })
    if #self.pages > 0 then
        self:add_text(string.format("%d / %d", self.page, #self.pages), 576, 772, 22,
            { bold = true, color = "white", align = "right" })
        self:tap(24, 84, 184, 640, { on_tap = function() self:turn(-1) end })
        self:tap(392, 84, 184, 640, { on_tap = function() self:turn(1) end })
    end
end

function PostView:render_page()
    local lines = self.pages[self.page] or {}
    local cursor = CONTENT_TOP
    local quote_start, quote_end
    local function draw_quote()
        if quote_start and quote_end and quote_end > quote_start then
            self:add_box(30, quote_start, 2, quote_end - quote_start, { fill = "black" })
        end
        quote_start, quote_end = nil, nil
    end
    for i, line in ipairs(lines) do
        local gap = i == 1 and 0 or (line.gap_before or 0)
        local top = cursor + gap
        local baseline = Kit.top_baseline(top, line.size, line.height, line.font)
        self:add_text(line.text, line.x, baseline, line.size, {
            bold = line.bold, font = line.font,
        })
        if line.quote then
            quote_start = quote_start or (top + 4)
            quote_end = top + line.height - 4
        else
            draw_quote()
        end
        cursor = top + line.height
    end
    draw_quote()
end

function PostView:start_fetch()
    if self.closed or self.suspended or self.wait or not self.post.id then return end
    local id = url_quote(self.post.id)
    self.loading = true
    self.error = nil
    self.wait = Client.wait(self, function()
        return Client.request(self.plugin, "GET", "/post?id=" .. id)
    end, function(data)
        self.wait = nil
        if self.closed then return end
        self.loading = false
        if type(data.post) ~= "table" then
            self:fail("Không tải được bài.")
            return
        end
        local full = Feed.normalize_post(data.post)
        if not full then
            self:fail("Không tải được bài.")
            return
        end
        full.id = full.id or self.post.id
        full.blocks = Feed.normalize_blocks(data.post.blocks, full)
        if full.id then Cache.write_post(self.data_dir, full.id, full) end
        self:set_post(full)
        self:build()
        self:refresh(nil)
    end, function(message)
        self.wait = nil
        if self.closed then return end
        self:fail(message)
    end)
end

function PostView:fail(message)
    self.loading = false
    self.error = message or Client.NO_PC
    self:build()
    self:refresh(nil)
end

function PostView:turn(delta)
    local target = self.page + delta
    if target < 1 or target > #self.pages or target == self.page then return end
    self.page = target
    self:build()
    self:refresh(nil)
end

function PostView:back()
    self.plugin:showNews(self.feed, self.list_page)
end

function PostView:summarize()
    if not self.full or #self.blocks == 0 then return end
    local plain = Feed.post_plain_text(self.blocks, self.full)
    local question = Feed.summary_question(plain)
    local title = Feed.row_title(self.full):gsub("%s+", " ")
    if title == "" then title = "Bài viết" end
    self.plugin:showChat({ preset = { question = question, display = "Tóm tắt: " .. title } })
end

function PostView:onSwipe(arg, ges_ev)
    if ges_ev.direction == "west" then
        self:turn(1)
    elseif ges_ev.direction == "east" then
        if self.page <= 1 then self:back() else self:turn(-1) end
    end
    return true
end

function PostView:handleSuspend()
    if self.suspended then return end
    self.suspended = true
    if self.wait then
        self.wait.stop()
        self.wait = nil
        if self.loading then
            self.loading = false
            self.interrupted = true
        end
    end
end

function PostView:handleResume()
    if self.closed then return end
    self.suspended = false
    if self.interrupted then
        self.interrupted = false
        self.loading = true
        self:build()
        self:refresh(nil)
        self:start_fetch()
    end
end

function PostView:on_closed()
    if self.wait then
        self.wait.stop()
        self.wait = nil
    end
end

function PostView:onCloseWidget()
    Page.onCloseWidget(self)
end

return PostView
