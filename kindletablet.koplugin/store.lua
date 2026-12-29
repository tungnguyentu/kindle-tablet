-- Data of the Kindle Tablet plugin: notes, tasks, grouping, sorting, paging,
-- the next task, date text, and an atomic Lua file in the settings directory.
-- No KOReader modules here, so test_store.lua runs with plain luajit.
local Store = {}

local Lunar
do
    local src = debug.getinfo(1, "S").source
    local dir = src and src:match("^@(.*/)") or "./"
    local chunk = loadfile(dir .. "lunar.lua")
    if chunk then Lunar = chunk() end
end

Store.GROUP_DEFS = {
    { key = "overdue", name = "Quá hạn" },
    { key = "today", name = "Hôm nay" },
    { key = "tomorrow", name = "Ngày mai" },
    { key = "later", name = "Sau đó" },
    { key = "none", name = "Không có ngày" },
}

-- Text helpers ---------------------------------------------------------------

function Store.trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Text as stored: LF line breaks, no outer whitespace.
function Store.clean_text(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("\r\n", "\n"):gsub("\r", "\n")
    return Store.trim(s)
end

-- The first line is the note title.
function Store.note_title(text)
    local clean = Store.clean_text(text)
    local first = clean:match("^([^\n]*)") or ""
    return Store.trim(first)
end

-- The rest of the note, whitespace collapsed for the list preview.
function Store.note_preview(text)
    local clean = Store.clean_text(text)
    local rest = clean:match("^[^\n]*\n(.*)$") or ""
    rest = rest:gsub("%s+", " ")
    return Store.trim(rest)
end

-- Dates and clock ------------------------------------------------------------

local function pad2(n) return string.format("%02d", n) end

function Store.date_string(ts)
    local t = os.date("*t", ts)
    return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

function Store.is_leap(year)
    return (year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0
end

function Store.days_in_month(year, month)
    local days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
    if month == 2 and Store.is_leap(year) then return 29 end
    return days[month]
end

-- True only for a real calendar date written YYYY-MM-DD.
function Store.valid_date(s)
    if type(s) ~= "string" then return false end
    local y, m, d = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then return false end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 then return false end
    if d < 1 or d > Store.days_in_month(y, m) then return false end
    return true
end

-- Add days to a YYYY-MM-DD date; handles month, year and leap borders.
function Store.add_days(date, n)
    local y, m, d = date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then return date end
    -- Noon avoids any daylight-saving jump around midnight.
    local ts = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d) + n, hour = 12 }
    return Store.date_string(ts)
end

-- Date label of a note: "Hôm nay", "Hôm qua", "DD/MM" this year, else "DD/MM/YYYY".
function Store.date_label(ts, now)
    local today = Store.date_string(now)
    local day = Store.date_string(ts)
    if day == today then return "Hôm nay" end
    if day == Store.add_days(today, -1) then return "Hôm qua" end
    local y, m, d = day:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if tonumber(y) == tonumber(today:sub(1, 4)) then
        return d .. "/" .. m
    end
    return d .. "/" .. m .. "/" .. y
end

-- "Thứ Hai, 28/12"
function Store.date_heading(now)
    local t = os.date("*t", now)
    local names = { "Chủ Nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy" }
    return string.format("%s, %s/%s", names[t.wday], pad2(t.day), pad2(t.month))
end

function Store.clock_text(now)
    return os.date("%H:%M", now)
end

function Store.day_number(now)
    local t = os.date("*t", now)
    return tostring(t.day)
end

function Store.weekday_name(now)
    local t = os.date("*t", now)
    local names = { "Chủ Nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy" }
    return names[t.wday] or ""
end

function Store.month_year(now)
    local t = os.date("*t", now)
    return string.format("Tháng %d, %d", t.month, t.year)
end

-- A date shown in the tear-off calendar margin: day number and a short label.
function Store.date_margin(date_str, today)
    local y, m, d = tostring(date_str or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    local ty = tostring(today or ""):match("^(%d%d%d%d)%-")
    if not y then return { day = "", label = "" } end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    local label
    if date_str == today then
        label = "Hôm nay"
    elseif date_str == Store.add_days(today, -1) then
        label = "Hôm qua"
    elseif tostring(y) == tostring(ty) then
        label = "Th " .. tostring(m)
    else
        label = string.format("Th %d/%02d", m, y % 100)
    end
    return { day = tostring(d), label = label }
end

-- Lunar date of a unix timestamp in Vietnam time (UTC+7).
function Store.lunar_parts(ts)
    if not Lunar or type(ts) ~= "number" then return nil end
    local t = os.date("!*t", ts + 7 * 3600)
    return Lunar.from_date(t.day, t.month, t.year)
end

function Store.lunar_text(ts)
    local parts = Store.lunar_parts(ts)
    return parts and Lunar.label(parts) or ""
end

-- Seconds until the minute shown by the clock changes.
function Store.seconds_to_next_minute(now)
    local sec = tonumber(os.date("%S", now)) or 0
    return 60 - sec
end

-- Notes ----------------------------------------------------------------------

function Store.find_note(data, id)
    for _, note in ipairs(data.notes or {}) do
        if note.id == id then return note end
    end
    return nil
end

-- Newest edit first; the id breaks ties so the order is stable.
function Store.sort_notes(notes)
    local out = {}
    for i, note in ipairs(notes or {}) do out[i] = note end
    table.sort(out, function(a, b)
        if a.updated ~= b.updated then return (a.updated or 0) > (b.updated or 0) end
        return tostring(a.id) > tostring(b.id)
    end)
    return out
end

-- One page of items (notes: 4 per page). Returns items, clamped page, page count.
function Store.paginate(items, page, per_page)
    local total = #(items or {})
    local pages = math.max(1, math.ceil(total / per_page))
    page = math.floor(tonumber(page) or 1)
    if page < 1 then page = 1 end
    if page > pages then page = pages end
    local out = {}
    local first = (page - 1) * per_page
    for i = first + 1, math.min(first + per_page, total) do
        out[#out + 1] = items[i]
    end
    return out, page, pages
end

-- Rows for the notes screen: each row knows whether it starts a date group on
-- this page, so a group continuing from the previous page shows its date again.
function Store.note_page_rows(notes, page, per_page, now)
    local list, page, pages = Store.paginate(notes, page, per_page or 4)
    local today = Store.date_string(now or os.time())
    local rows = {}
    local prev_date = nil
    for i, note in ipairs(list) do
        local date_key = Store.date_string(note.updated or 0)
        local show_date = i == 1 or date_key ~= prev_date
        rows[#rows + 1] = {
            note = note,
            date_key = date_key,
            date = Store.date_margin(date_key, today),
            show_date = show_date,
        }
        prev_date = date_key
    end
    return rows, page, pages
end

-- Book list --------------------------------------------------------------------

local BOOK_EXCLUDED = {}
for _, ext in ipairs({
    -- images
    "gif", "jpeg", "jpg", "png", "svg", "tif", "tiff", "webp", "bmp",
    -- archives and comic archives
    "zip", "htmlz", "cbz", "cbr", "cbt", "tar", "rar", "gz", "tgz", "bz2", "xz", "7z",
    -- pages/scripts that KOReader can open but are not books
    "html", "htm", "xhtml", "log", "lua", "sh", "py",
    -- Kindle container that KOReader cannot open
    "kfx", "sdr",
}) do BOOK_EXCLUDED[ext] = true end

function Store.book_basename(path)
    if type(path) ~= "string" then return "" end
    return path:match("([^/]+)$") or path
end

function Store.book_ext(path)
    local name = Store.book_basename(path)
    local ext = name:match("%.([^%.]+)$")
    if not ext then return "" end
    return ext:lower()
end

function Store.book_type(path)
    return string.upper(Store.book_ext(path))
end

function Store.book_name_ok(name)
    if type(name) ~= "string" or name == "" then return false end
    if name:sub(1, 1) == "." then return false end
    local ext = Store.book_ext(name)
    if ext == "" or BOOK_EXCLUDED[ext] then return false end
    return true
end

-- provider is DocumentRegistry:hasProvider(file); false rejects the file.
function Store.book_file_ok(name, provider)
    if not Store.book_name_ok(name) then return false end
    if provider == false then return false end
    return true
end

function Store.book_title(path, doc_props)
    if type(doc_props) == "table" then
        for _, key in ipairs({ "title", "display_title" }) do
            local value = doc_props[key]
            if type(value) == "string" then
                local clean = Store.trim(value)
                if clean ~= "" then return clean end
            end
        end
    end
    local name = Store.book_basename(path)
    name = name:gsub("%.[^%.]*$", "")
    return Store.trim(name:gsub("_", " "))
end

-- percent_finished is 0..1; nil when the sidecar has no value.
function Store.book_percent(value)
    if type(value) ~= "number" or value ~= value then return nil end
    if value == math.huge or value == -math.huge or value < 0 then return nil end
    if value > 1 then value = 1 end
    local pct = math.floor(value * 100 + 0.5)
    if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
    return pct
end

-- "new" for no percent or 0%, "done" at 100%, otherwise "reading".
function Store.book_status(percent)
    if type(percent) ~= "number" or percent ~= percent or percent <= 0 then return "new" end
    if percent >= 100 then return "done" end
    return "reading"
end

function Store.book_meta(book_type, percent)
    local kind = string.upper(tostring(book_type or ""))
    if percent == nil then return kind end
    local progress = string.format("Đã đọc %d%%", percent)
    if kind == "" then return progress end
    return kind .. " · " .. progress
end

-- Indices of the book rows shown on a page. When the first book of page 1 is
-- started it takes a 176 px feature block, leaving five row slots on page 1;
-- every other page has seven rows.
function Store.book_page_layout(total, page, first_started)
    total = math.max(0, math.floor(tonumber(total) or 0))
    local pages
    if total == 0 then
        pages = 1
    elseif first_started then
        pages = 1 + math.ceil(math.max(0, total - 6) / 7)
    else
        pages = math.max(1, math.ceil(total / 7))
    end
    page = math.floor(tonumber(page) or 1)
    if page < 1 then page = 1 end
    if page > pages then page = pages end
    local indices = {}
    if total > 0 then
        if first_started and page == 1 then
            for i = 2, math.min(total, 6) do indices[#indices + 1] = i end
        elseif first_started then
            local start = 7 + (page - 2) * 7
            for i = start, math.min(total, start + 6) do indices[#indices + 1] = i end
        else
            local start = (page - 1) * 7 + 1
            for i = start, math.min(total, start + 6) do indices[#indices + 1] = i end
        end
    end
    return indices, page, pages
end

-- History books keep the history order (newest first); the rest go by title.
function Store.book_order(books, history)
    local rank = {}
    for i, item in ipairs(history or {}) do
        local path = type(item) == "table" and item.file or item
        if type(path) == "string" and rank[path] == nil then rank[path] = i end
    end
    local out = {}
    for i, book in ipairs(books or {}) do out[i] = book end
    table.sort(out, function(a, b)
        local ra, rb = rank[a.path], rank[b.path]
        if ra and rb then return ra < rb end
        if ra then return true end
        if rb then return false end
        local ta = tostring(a.title or Store.book_title(a.path))
        local tb = tostring(b.title or Store.book_title(b.path))
        local la, lb = ta:lower(), tb:lower()
        if la ~= lb then return la < lb end
        return tostring(a.path or "") < tostring(b.path or "")
    end)
    return out
end

function Store.make_id(prefix, items, now)
    local base = string.format("%s%010d", prefix, now or os.time())
    local used = {}
    for _, item in ipairs(items or {}) do used[item.id] = true end
    local n = 0
    local id
    repeat
        id = base .. string.format("-%02d", n)
        n = n + 1
    until not used[id]
    return id
end

-- Store a note text. An empty text is not stored (an old note is removed).
function Store.save_note(data, id, text, now)
    local clean = Store.clean_text(text)
    local existing = id and Store.find_note(data, id) or nil
    if clean == "" then
        if existing then Store.delete_note(data, id) end
        return nil
    end
    if existing then
        if existing.text ~= clean then
            existing.text = clean
            existing.updated = now
        end
        return existing
    end
    local note = { id = Store.make_id("n", data.notes, now), text = clean, updated = now }
    data.notes[#data.notes + 1] = note
    return note
end

function Store.delete_note(data, id)
    for i, note in ipairs(data.notes or {}) do
        if note.id == id then
            table.remove(data.notes, i)
            return true
        end
    end
    return false
end

-- Tasks ----------------------------------------------------------------------

function Store.normalize_time(s)
    if type(s) ~= "string" or s == "" then return nil end
    local h, m = s:match("^(%d%d?):(%d%d)$")
    h, m = tonumber(h), tonumber(m)
    if not h or h < 0 or h > 23 or m < 0 or m > 59 then return nil end
    return string.format("%02d:%02d", h, m)
end

function Store.find_task(data, id)
    for _, task in ipairs(data.tasks or {}) do
        if task.id == id then return task end
    end
    return nil
end

function Store.add_task(data, title, due, time, now)
    title = Store.trim(title)
    if title == "" then return nil end
    local task = {
        id = Store.make_id("t", data.tasks, now),
        title = title,
        due = Store.valid_date(due) and due or nil,
        time = nil,
        done = false,
        done_on = nil,
        created = now or 0,
    }
    if task.due then task.time = Store.normalize_time(time) end
    data.tasks[#data.tasks + 1] = task
    return task
end

function Store.rename_task(data, id, title)
    local task = Store.find_task(data, id)
    title = Store.trim(title)
    if not task or title == "" then return nil end
    task.title = title
    return task
end

function Store.set_task_done(data, id, done, today)
    local task = Store.find_task(data, id)
    if not task then return nil end
    task.done = done == true
    task.done_on = task.done and today or nil
    return task
end

function Store.delete_task(data, id)
    for i, task in ipairs(data.tasks or {}) do
        if task.id == id then
            table.remove(data.tasks, i)
            return true
        end
    end
    return false
end

-- A task done before today is hidden from every list but stays in the data.
function Store.is_hidden(task, today)
    if task.done ~= true then return false end
    if not task.done_on then return true end
    return task.done_on < today
end

function Store.due_group(task, today)
    local due = task.due
    if not due or due == "" then return "none" end
    if due < today then return "overdue" end
    if due == today then return "today" end
    if due == Store.add_days(today, 1) then return "tomorrow" end
    return "later"
end

-- Order inside a group: earlier date, then timed before untimed (by time),
-- then creation order. The done flag is not part of the order so a toggle
-- never moves a row; only its checkbox, strike and the count change.
local function task_less(a, b)
    local ad, bd = a.due or "", b.due or ""
    if ad ~= bd then
        if ad == "" then return false end
        if bd == "" then return true end
        return ad < bd
    end
    local at, bt = a.time or "", b.time or ""
    if at ~= bt then
        if at == "" then return false end
        if bt == "" then return true end
        return at < bt
    end
    local ac, bc = a.created or 0, b.created or 0
    if ac ~= bc then return ac < bc end
    return tostring(a.id) < tostring(b.id)
end

-- Non-empty groups in screen order. count is the number of open tasks.
function Store.group_tasks(tasks, today)
    local buckets = {}
    for _, def in ipairs(Store.GROUP_DEFS) do buckets[def.key] = {} end
    for _, task in ipairs(tasks or {}) do
        if not Store.is_hidden(task, today) then
            local key = Store.due_group(task, today)
            local bucket = buckets[key]
            bucket[#bucket + 1] = task
        end
    end
    local out = {}
    for _, def in ipairs(Store.GROUP_DEFS) do
        local list = buckets[def.key]
        if #list > 0 then
            table.sort(list, task_less)
            local open = 0
            for _, task in ipairs(list) do
                if not task.done then open = open + 1 end
            end
            out[#out + 1] = { key = def.key, name = def.name, count = open, tasks = list }
        end
    end
    return out
end

-- Rows of the task screen: a black group header row (44 px) and task rows
-- (74 px). At most per_page rows per page; a header is repeated when a group
-- continues on the next page, and a header is never the last row of a page.
function Store.task_pages(tasks, today, per_page)
    per_page = per_page or 8
    local groups = Store.group_tasks(tasks, today)
    local pages = {}
    local rows = nil
    local function new_page()
        rows = {}
        pages[#pages + 1] = rows
    end
    for _, group in ipairs(groups) do
        local header = { kind = "header", key = group.key, name = group.name, count = group.count }
        if rows == nil or #rows + 2 > per_page then new_page() end
        rows[#rows + 1] = header
        for _, task in ipairs(group.tasks) do
            if #rows >= per_page then
                new_page()
                rows[#rows + 1] = { kind = "header", key = group.key, name = group.name, count = group.count }
            end
            rows[#rows + 1] = { kind = "task", task = task, group = group.key }
        end
    end
    return pages
end

-- Groups for the redesigned tasks screen: one group per due date (or none).
-- Overdue dates sort first in date order, then today, future dates, then the
-- undated group. Each group carries its margin day and label.
function Store.task_date_groups(tasks, today)
    local buckets, order = {}, {}
    for _, task in ipairs(tasks or {}) do
        if not Store.is_hidden(task, today) then
            local key = (task.due and task.due ~= "") and task.due or "none"
            if not buckets[key] then
                buckets[key] = { key = key, tasks = {}, count = 0 }
                order[#order + 1] = key
            end
            buckets[key].tasks[#buckets[key].tasks + 1] = task
        end
    end
    table.sort(order, function(a, b)
        if a == "none" then return false end
        if b == "none" then return true end
        return a < b
    end)
    local out = {}
    for _, key in ipairs(order) do
        local group = buckets[key]
        table.sort(group.tasks, task_less)
        local open = 0
        for _, task in ipairs(group.tasks) do
            if not task.done then open = open + 1 end
        end
        group.count = open
        if key == "none" then
            group.day = ""
            group.label = "Không có ngày"
            group.overdue = false
        else
            local margin = Store.date_margin(key, today)
            group.day = margin.day
            group.date = key
            if key < today then
                group.overdue = true
                group.label = "Quá hạn"
            elseif key == today then
                group.overdue = false
                group.label = "Hôm nay"
            elseif key == Store.add_days(today, 1) then
                group.overdue = false
                group.label = "Ngày mai"
            else
                group.overdue = false
                -- Later dates show their month in the margin, like "Th 1".
                group.label = "Th " .. tostring(tonumber(key:sub(6, 7)))
            end
        end
        out[#out + 1] = group
    end
    return out
end

-- Split date groups into screen pages of at most max_height canvas pixels.
-- A piece is { group, tasks, height }; a group that continues on the next
-- page appears as a new piece with the same group (so its date is drawn again).
function Store.task_date_pages(tasks, today, max_height)
    max_height = max_height or 616
    local groups = Store.task_date_groups(tasks, today)
    local pages, used = {}, {}
    local function new_page()
        pages[#pages + 1] = {}
        used[#pages] = 0
        return #pages
    end
    for _, group in ipairs(groups) do
        local index = 1
        while index <= #group.tasks do
            local p
            if #pages == 0 then p = new_page() else p = #pages end
            local avail = max_height - used[p]
            if avail < 104 then
                p = new_page()
                avail = max_height
            end
            local fit = math.floor(avail / 68)
            if fit < 1 then fit = 1 end
            local remaining = #group.tasks - index + 1
            local take = math.min(remaining, fit)
            local piece = {
                group = group,
                tasks = {},
                height = math.max(take * 68, 104),
            }
            for i = index, index + take - 1 do
                piece.tasks[#piece.tasks + 1] = group.tasks[i]
            end
            pages[p][#pages[p] + 1] = piece
            used[p] = used[p] + piece.height
            index = index + take
        end
    end
    return pages
end

-- Up to limit open tasks due today or earlier for the home screen. The row
-- key is the time for a timed task today, otherwise the due day number;
-- an overdue row gets the "Quá hạn" label.
function Store.home_task_rows(tasks, today, limit)
    limit = limit or 2
    local list = {}
    for _, task in ipairs(tasks or {}) do
        if not task.done and task.due and task.due ~= "" and task.due <= today then
            list[#list + 1] = task
        end
    end
    table.sort(list, task_less)
    local rows = {}
    for i = 1, math.min(#list, limit) do
        local task = list[i]
        local row = { task = task, label = "" }
        if task.due < today then
            row.key = tostring(tonumber(task.due:sub(9, 10)))
            row.label = "Quá hạn"
            row.key_kind = "day"
        elseif task.time then
            row.key = task.time
            row.key_kind = "time"
        else
            row.key = tostring(tonumber(task.due:sub(9, 10)))
            row.key_kind = "day"
        end
        rows[#rows + 1] = row
    end
    return rows, #list
end

-- First open task due today or earlier (overdue first, then by time) and the
-- count of the other open tasks due today or earlier.
function Store.next_task(tasks, today)
    local list = {}
    for _, task in ipairs(tasks or {}) do
        if not task.done and task.due and task.due ~= "" and task.due <= today then
            list[#list + 1] = task
        end
    end
    table.sort(list, task_less)
    return list[1], math.max(0, #list - 1)
end

-- Data file ------------------------------------------------------------------

function Store.empty()
    return { version = 1, notes = {}, tasks = {} }
end

-- Keep only well-formed notes and tasks; invalid rows are dropped.
function Store.normalize(raw)
    local data = Store.empty()
    if type(raw) ~= "table" then return data end
    local seen_notes = {}
    if type(raw.notes) == "table" then
        for _, note in ipairs(raw.notes) do
            if type(note) == "table" and type(note.text) == "string" then
                local text = Store.clean_text(note.text)
                local id = type(note.id) == "string" and note.id ~= "" and note.id or nil
                if text ~= "" and id and not seen_notes[id] then
                    seen_notes[id] = true
                    data.notes[#data.notes + 1] = {
                        id = id,
                        text = text,
                        updated = tonumber(note.updated) or 0,
                    }
                end
            end
        end
    end
    local seen_tasks = {}
    if type(raw.tasks) == "table" then
        for _, task in ipairs(raw.tasks) do
            if type(task) == "table" and type(task.title) == "string" then
                local title = Store.trim(task.title)
                local id = type(task.id) == "string" and task.id ~= "" and task.id or nil
                if title ~= "" and id and not seen_tasks[id] then
                    seen_tasks[id] = true
                    local due = Store.valid_date(task.due) and task.due or nil
                    local done = task.done == true
                    data.tasks[#data.tasks + 1] = {
                        id = id,
                        title = title,
                        due = due,
                        time = due and Store.normalize_time(task.time) or nil,
                        done = done,
                        done_on = done and Store.valid_date(task.done_on) and task.done_on or nil,
                        created = tonumber(task.created) or 0,
                    }
                end
            end
        end
    end
    return data
end

function Store.serialize(data)
    local lines = { "return {", "  version = 1,", "  notes = {" }
    for _, note in ipairs(data.notes or {}) do
        lines[#lines + 1] = string.format(
            "    { id = %q, text = %q, updated = %d },",
            note.id, note.text, math.floor(note.updated or 0))
    end
    lines[#lines + 1] = "  },"
    lines[#lines + 1] = "  tasks = {"
    for _, task in ipairs(data.tasks or {}) do
        lines[#lines + 1] = string.format(
            "    { id = %q, title = %q, due = %s, time = %s, done = %s, done_on = %s, created = %d },",
            task.id, task.title,
            task.due and string.format("%q", task.due) or "nil",
            task.time and string.format("%q", task.time) or "nil",
            task.done and "true" or "false",
            task.done_on and string.format("%q", task.done_on) or "nil",
            math.floor(task.created or 0))
    end
    lines[#lines + 1] = "  },"
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

local function bad_path(path)
    local bad = path .. ".bad"
    if not file_exists(bad) then return bad end
    local n = 1
    while file_exists(bad .. "." .. n) do n = n + 1 end
    return bad .. "." .. n
end

local function parse(content, path)
    local loader = loadstring or load
    local fn, err = loader(content, "@" .. path)
    if not fn then return nil, err end
    if setfenv then setfenv(fn, {}) end
    local ok, raw = pcall(fn)
    if not ok then return nil, raw end
    if type(raw) ~= "table" or raw.version ~= 1
        or type(raw.notes) ~= "table" or type(raw.tasks) ~= "table" then
        return nil, "dữ liệu không đúng dạng"
    end
    return Store.normalize(raw)
end

-- Load the data file. A missing file gives empty data. A broken file is kept
-- as path.bad (never overwritten silently) and the result is empty data.
-- Returns data, bad_path_or_nil, error_message_or_nil, keep_blocked.
function Store.load(path)
    local f = io.open(path, "rb")
    if not f then return Store.empty(), nil, nil, false end
    local content = f:read("*a")
    f:close()
    if type(content) ~= "string" then
        content = ""
    end
    local data, err = parse(content, path)
    if data then return data, nil, nil, false end
    local bad = bad_path(path)
    if os.rename(path, bad) then
        return Store.empty(), bad, err, false
    end
    -- Could not move the broken file aside: keep its bytes safe and block saving.
    return Store.empty(), nil, err, true
end

local function fsync_util()
    local ok, util = pcall(require, "ffi/util")
    if ok and type(util) == "table" and type(util.fsyncOpenedFile) == "function" then
        return util
    end
    return nil
end

-- Write to a temporary file, fsync it, rename it over the data file, then
-- fsync the directory. The fsync steps exist only in KOReader; plain luajit
-- simply skips them.
function Store.save(path, data)
    local content = Store.serialize(data)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return false, err end
    local ok, werr = f:write(content)
    if not ok then
        f:close()
        os.remove(tmp)
        return false, werr
    end
    f:flush()
    local util = fsync_util()
    if util then
        pcall(util.fsyncOpenedFile, f, true)
    end
    f:close()
    local rok, rerr = os.rename(tmp, path)
    if not rok then
        os.remove(tmp)
        return false, rerr
    end
    if util then
        if type(util.fsyncDirectory) == "function" then
            pcall(util.fsyncDirectory, path)
        else
            local dir = path:match("^(.*)/[^/]*$")
            if dir then
                local df = io.open(dir, "rb")
                if df then
                    pcall(util.fsyncOpenedFile, df, true)
                    df:close()
                end
            end
        end
    end
    return true
end

return Store
