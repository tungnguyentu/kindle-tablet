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
local IMAGE_STEP_DELAY = 0.05

local PostView = Page:extend{ name = "kt_post" }

local function url_quote(s)
    return (tostring(s):gsub("[^0-9A-Za-z_%-%.~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

local function file_has_jpeg(path)
    if type(path) ~= "string" then return false end
    local file = io.open(path, "rb")
    if not file then return false end
    local head = file:read(2)
    file:close()
    return head == "\255\216"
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
    self.background_fetch = false
    self.cached_interrupted = false
    self.image_loaded = {}
    self.image_failed = {}
    self.image_force = {}
    self.image_inflight = nil
    self.image_timer_scheduled = false
    self.image_timer = function() self:on_image_timer() end
    self.image_info = {}
    self.image_order = {}

    self.data_dir = self.plugin.data_dir
    local id = self.post.id
    if id then
        local cached = Cache.read_post(self.data_dir, id)
        if cached then
            Cache.touch_post(self.data_dir, id)
            local old_cache = cached.images == nil
            self:set_post(cached, false)
            self:build()
            if old_cache then
                -- Keep the saved text visible and get the newer post in the background.
                UIManager:nextTick(function()
                    if not self.closed then self:start_fetch(true) end
                end)
            else
                self:start_image_queue(IMAGE_STEP_DELAY)
            end
            return
        end
        self.loading = true
        self:build()
        UIManager:nextTick(function()
            if not self.closed then self:start_fetch(false) end
        end)
    else
        self.error = "Không có bài này"
        self:build()
    end
end

function PostView:set_post(full, keep_page)
    self:stop_image_queue()
    local wanted_page = keep_page and self.page or 1
    self.full = full
    self.blocks = full.blocks or {}
    self.pages = self:layout()
    self.image_info = {}
    self.image_order = {}
    for pindex, page in ipairs(self.pages) do
        for _, line in ipairs(page) do
            if line.kind == "image" and not self.image_info[line.n] then
                self.image_info[line.n] = { page = pindex, line = line }
                self.image_order[#self.image_order + 1] = line.n
            end
        end
    end
    self.image_loaded = {}
    self.image_failed = {}
    self.image_force = {}
    self.image_inflight = nil
    for _, n in ipairs(self.image_order) do
        local path = self:image_path(n)
        if path and file_has_jpeg(path) then self.image_loaded[n] = true end
    end
    if wanted_page < 1 then wanted_page = 1 end
    if wanted_page > #self.pages then wanted_page = #self.pages end
    if wanted_page < 1 then wanted_page = 1 end
    self.page = wanted_page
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
        if kind == "image" then
            local w, h = Feed.image_box(block.w, block.h, 552, CONTENT_HEIGHT)
            local x = (600 - w) / 2
            out[#out + 1] = {
                kind = "image", n = block.n, x = x,
                image_w = w, image_h = h, height = h, gap_before = gap,
            }
        elseif kind == "li" then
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

function PostView:image_path(n)
    local id = (self.full and self.full.id) or self.post.id
    return Cache.image_path(self.data_dir, id, n)
end

function PostView:draw_image_message(x, top, w, h, text)
    local size = 18
    local step = 26
    local max_w = math.max(1, w - 24)
    local measure = function(s) return Kit.measure(s, size, false, SERIF) end
    local lines = Feed.wrap_text(text, self:SW(max_w), measure)
    if #lines == 0 then lines = { "" } end
    local block_h = #lines * step
    local start_top = top + math.max(0, (h - block_h) / 2)
    for i, line in ipairs(lines) do
        local baseline = Kit.top_baseline(start_top + (i - 1) * step, size, step, SERIF)
        self:add_text(line, x + w / 2, baseline, size, { font = SERIF, align = "center" })
    end
end

function PostView:draw_image_line(line, top)
    local n, x, w, h = line.n, line.x, line.image_w, line.image_h
    local path = self:image_path(n)
    local failed = self.image_failed[n] == true
    if not failed and path and file_has_jpeg(path) then
        self.image_loaded[n] = true
        local item = self:add_image(path, x, top, w, h)
        if item.widget then return end
        -- Header looked like JPEG but the decoder could not draw it.
        self.image_failed[n] = true
        self.image_loaded[n] = nil
        failed = true
    elseif not failed and self.image_loaded[n] then
        -- The cached file vanished or stopped being a JPEG.
        self.image_loaded[n] = nil
    end
    self:add_box(x, top, w, h, { border = 1 })
    if failed then
        self:draw_image_message(x, top, w, h, "Không tải được ảnh. Chạm để thử lại.")
        self:tap(x, top, w, h, {
            on_tap = function() self:retry_image(n) end,
        })
    else
        self:draw_image_message(x, top, w, h, "Đang tải ảnh…")
    end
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
        if line.kind == "image" then
            draw_quote()
            self:draw_image_line(line, top)
        else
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
        end
        cursor = top + line.height
    end
    draw_quote()
end

-- Region of picture n on the current page, or of all its pictures.
function PostView:image_region(n)
    local region
    local page = self.pages[self.page] or {}
    local cursor = CONTENT_TOP
    for i, line in ipairs(page) do
        local gap = i == 1 and 0 or (line.gap_before or 0)
        local top = cursor + gap
        if line.kind == "image" and (n == nil or line.n == n) then
            region = Kit.union(region, self:region(line.x, top, line.image_w, line.image_h))
        end
        cursor = top + line.height
    end
    return region
end

function PostView:refresh_image_if_current(n)
    if self.closed or self.suspended then return end
    local region = self:image_region(n)
    if not region then return end
    self:build()
    self:refresh(region)
end

function PostView:refresh_page_images()
    self:refresh_image_if_current(nil)
end

function PostView:next_pending_image()
    local function find_on_page(pindex)
        local page = self.pages[pindex]
        if not page then return nil end
        for _, line in ipairs(page) do
            if line.kind == "image" then
                local n = line.n
                if self.image_inflight ~= n and not self.image_loaded[n]
                    and not self.image_failed[n] then
                    return n
                end
            end
        end
        return nil
    end
    local n = find_on_page(self.page)
    if n then return n end
    for pindex = 1, #self.pages do
        if pindex ~= self.page then
            n = find_on_page(pindex)
            if n then return n end
        end
    end
    return nil
end

function PostView:stop_image_queue()
    if self.image_timer_scheduled then
        UIManager:unschedule(self.image_timer)
        self.image_timer_scheduled = false
    end
end

function PostView:start_image_queue(delay)
    if self.closed or self.suspended then return end
    if not self.full or not self.post.id then return end
    self:stop_image_queue()
    if not self:next_pending_image() then return end
    self.image_timer_scheduled = true
    UIManager:scheduleIn(delay or IMAGE_STEP_DELAY, self.image_timer)
end

function PostView:on_image_timer()
    self.image_timer_scheduled = false
    if self.closed or self.suspended then return end
    local n = self:next_pending_image()
    if not n then return end
    self:load_image(n)
end

function PostView:load_image(n)
    if self.closed or self.suspended then return end
    local path = self:image_path(n)
    if not path then
        self.image_failed[n] = true
        self.image_loaded[n] = nil
        self:refresh_image_if_current(n)
        self:start_image_queue(IMAGE_STEP_DELAY)
        return
    end
    local force = self.image_force[n] == true
    if not force and file_has_jpeg(path) then
        self.image_loaded[n] = true
        self.image_failed[n] = nil
        self:refresh_image_if_current(n)
        self:start_image_queue(IMAGE_STEP_DELAY)
        return
    end
    local id = (self.full and self.full.id) or self.post.id
    local path_url = "/image?id=" .. url_quote(id) .. "&n=" .. tostring(n)
    self.image_inflight = n
    local bytes, _, err_kind = Client.image(self.plugin, path_url)
    self.image_inflight = nil
    self.image_force[n] = nil
    if self.closed then return end
    local ok = false
    if bytes then
        local saved = Cache.save_image(self.data_dir, id, n, bytes)
        ok = saved and true or false
    end
    if ok then
        self.image_loaded[n] = true
        self.image_failed[n] = nil
    else
        self.image_loaded[n] = nil
        self.image_failed[n] = true
        if err_kind == "net" then
            -- Each request can block for the full timeout, so one failure
            -- without the PC stops every other picture too.
            for _, other in ipairs(self.image_order) do
                if not self.image_loaded[other] then self.image_failed[other] = true end
            end
            if self.suspended then return end
            self:refresh_page_images()
            return
        end
    end
    if self.suspended then return end
    self:refresh_image_if_current(n)
    self:start_image_queue(IMAGE_STEP_DELAY)
end

function PostView:retry_image(n)
    if self.closed or self.suspended then return end
    if self.image_inflight == n then return end
    self.image_failed = {}
    self.image_loaded[n] = nil
    self.image_force[n] = true
    self:refresh_page_images()
    self:start_image_queue(0)
end

function PostView:start_fetch(background)
    if self.closed or self.suspended or self.wait or not self.post.id then return end
    local id = url_quote(self.post.id)
    self.background_fetch = background and true or false
    if not background then
        self.loading = true
        self.error = nil
    end
    self.wait = Client.wait(self, function()
        return Client.request(self.plugin, "GET", "/post?id=" .. id)
    end, function(data)
        self.wait = nil
        self.background_fetch = false
        if self.closed then return end
        if not background then self.loading = false end
        if type(data.post) ~= "table" then
            if background then return end
            self:fail("Không tải được bài.")
            return
        end
        local full = Feed.normalize_post(data.post)
        if not full then
            if background then return end
            self:fail("Không tải được bài.")
            return
        end
        full.id = full.id or self.post.id
        full.blocks = Feed.normalize_blocks(data.post.blocks, full)
        if full.id then Cache.write_post(self.data_dir, full.id, full) end
        self:set_post(full, background)
        self:build()
        self:refresh(nil)
        self:start_image_queue(0)
    end, function(message)
        self.wait = nil
        self.background_fetch = false
        if self.closed then return end
        if background then return end -- keep the saved text
        self:fail(message)
    end)
end

function PostView:fail(message)
    self.loading = false
    self.error = message or Client.NO_PC
    self:stop_image_queue()
    self:build()
    self:refresh(nil)
end

function PostView:turn(delta)
    local target = self.page + delta
    if target < 1 or target > #self.pages or target == self.page then return end
    self.page = target
    self:build()
    self:refresh(nil)
    self:start_image_queue(0)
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
    self:stop_image_queue()
    if self.wait then
        self.wait.stop()
        self.wait = nil
        if self.loading then
            self.loading = false
            self.interrupted = true
        elseif self.background_fetch then
            self.background_fetch = false
            self.cached_interrupted = true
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
        self:start_fetch(false)
    elseif self.cached_interrupted then
        self.cached_interrupted = false
        self:start_fetch(true)
    end
    if self.full then self:start_image_queue(0) end
end

function PostView:on_closed()
    self:stop_image_queue()
    if self.wait then
        self.wait.stop()
        self.wait = nil
    end
end

function PostView:onCloseWidget()
    Page.onCloseWidget(self)
end

return PostView
