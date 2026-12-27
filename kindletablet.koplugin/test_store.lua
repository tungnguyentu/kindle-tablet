-- Plain luajit tests for store.lua: luajit test_store.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
local Store = dofile(dir .. "/store.lua")

local passed, failed = 0, 0
local function check(cond, name)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.write("FAIL: ", name, "\n")
    end
end
local function eq(a, b, name)
    check(a == b, string.format("%s (got %s, want %s)", name, tostring(a), tostring(b)))
end

local function ts(y, m, d, h, mi, s)
    return os.time{ year = y, month = m, day = d, hour = h or 12, min = mi or 0, sec = s or 0 }
end

-- Dates -----------------------------------------------------------------------
check(Store.valid_date("2026-12-28"), "valid_date normal")
check(Store.valid_date("2024-02-29"), "valid_date leap day")
check(not Store.valid_date("2026-02-29"), "valid_date non-leap 29 Feb")
check(not Store.valid_date("2026-04-31"), "valid_date April 31")
check(not Store.valid_date("2026-13-01"), "valid_date month 13")
check(not Store.valid_date("2026-00-10"), "valid_date month 0")
check(not Store.valid_date("2026-1-1"), "valid_date wrong shape")
check(not Store.valid_date(nil), "valid_date nil")
check(Store.is_leap(2000) and not Store.is_leap(1900) and Store.is_leap(2024), "leap years")

eq(Store.add_days("2026-12-31", 1), "2027-01-01", "add_days year border forward")
eq(Store.add_days("2027-01-01", -1), "2026-12-31", "add_days year border back")
eq(Store.add_days("2026-12-31", 0), "2026-12-31", "add_days zero")
eq(Store.add_days("2026-01-31", 1), "2026-02-01", "add_days month border")
eq(Store.add_days("2026-03-01", -1), "2026-02-28", "add_days month border back")
eq(Store.add_days("2024-02-28", 1), "2024-02-29", "add_days into leap day")
eq(Store.add_days("2024-02-29", 1), "2024-03-01", "add_days out of leap day")
eq(Store.add_days("2026-02-28", 1), "2026-03-01", "add_days non-leap March")
eq(Store.add_days("2026-12-28", 1), "2026-12-29", "add_days same month")

-- Date labels with month and year borders -------------------------------------
local now = ts(2026, 12, 28, 10, 41)
eq(Store.date_label(now, now), "Hôm nay", "label today")
eq(Store.date_label(ts(2026, 12, 27, 23, 59), now), "Hôm qua", "label yesterday")
eq(Store.date_label(ts(2026, 12, 24), now), "24/12", "label this year DD/MM")
eq(Store.date_label(ts(2026, 1, 5), now), "05/01", "label month border DD/MM")
eq(Store.date_label(ts(2025, 12, 31), now), "31/12/2025", "label last year DD/MM/YYYY")

local newyear = ts(2027, 1, 1, 0, 5)
eq(Store.date_label(ts(2026, 12, 31, 23, 50), newyear), "Hôm qua", "label yesterday across year")
eq(Store.date_label(ts(2026, 12, 30), newyear), "30/12/2026", "label older across year")
eq(Store.date_label(newyear, newyear), "Hôm nay", "label today new year")

local dec31 = ts(2026, 12, 31, 12)
eq(Store.date_label(ts(2026, 12, 30), dec31), "Hôm qua", "label yesterday at year end")
eq(Store.date_label(ts(2025, 12, 31), dec31), "31/12/2025", "label same day last year has year")

eq(Store.date_heading(now), "Thứ Hai, 28/12", "heading Monday")
eq(Store.date_heading(newyear), "Thứ Sáu, 01/01", "heading Friday new year")
eq(Store.date_heading(ts(2026, 3, 8)), "Chủ Nhật, 08/03", "heading Sunday")
eq(Store.date_heading(ts(2026, 12, 29)), "Thứ Ba, 29/12", "heading Tuesday")
eq(Store.date_heading(ts(2026, 12, 30)), "Thứ Tư, 30/12", "heading Wednesday")
eq(Store.date_heading(ts(2026, 12, 31)), "Thứ Năm, 31/12", "heading Thursday")
eq(Store.date_heading(ts(2026, 12, 26)), "Thứ Bảy, 26/12", "heading Saturday")

-- Clock -----------------------------------------------------------------------
eq(Store.clock_text(ts(2026, 12, 28, 9, 5)), "09:05", "clock zero padded")
eq(Store.clock_text(ts(2026, 12, 28, 23, 59)), "23:59", "clock evening")
eq(Store.seconds_to_next_minute(ts(2026, 12, 28, 9, 41, 0)), 60, "next minute at :00")
eq(Store.seconds_to_next_minute(ts(2026, 12, 28, 9, 41, 25)), 35, "next minute at :25")
eq(Store.seconds_to_next_minute(ts(2026, 12, 28, 9, 41, 59)), 1, "next minute at :59")
eq(Store.seconds_to_next_minute(ts(2026, 12, 31, 23, 59, 50)), 10, "next minute year end")

-- Note text -------------------------------------------------------------------
eq(Store.note_title("Tiêu đề\nDòng hai\nDòng ba"), "Tiêu đề", "note title first line")
eq(Store.note_preview("Tiêu đề\nDòng hai\nDòng ba"), "Dòng hai Dòng ba", "note preview rest")
eq(Store.note_preview("Chỉ có tiêu đề"), "", "note preview empty")
eq(Store.note_title("  Tiêu đề  \r\nThân  "), "Tiêu đề", "note title trims and CRLF")
eq(Store.note_preview("  Tiêu đề  \r\n  Thân   bài  "), "Thân bài", "note preview collapses spaces")
eq(Store.clean_text("\n\n  A\nB  \n\n"), "A\nB", "clean_text outer whitespace")
eq(Store.clean_text(nil), "", "clean_text nil")

-- Notes sorting and paging ----------------------------------------------------
local notes = {
    { id = "a", text = "A", updated = 100 },
    { id = "b", text = "B", updated = 300 },
    { id = "c", text = "C", updated = 200 },
    { id = "d", text = "D", updated = 300 },
}
local sorted = Store.sort_notes(notes)
eq(sorted[1].id, "d", "sort_notes newest first tie id desc")
eq(sorted[2].id, "b", "sort_notes second")
eq(sorted[3].id, "c", "sort_notes third")
eq(sorted[4].id, "a", "sort_notes oldest")
eq(notes[1].id, "a", "sort_notes does not reorder input")

local items = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }
local page_items, page, pages = Store.paginate(items, 1, 4)
eq(#page_items, 4, "paginate first page count")
eq(page_items[1], 1, "paginate first page first")
eq(page_items[4], 4, "paginate first page last")
eq(page, 1, "paginate page clamped low")
eq(pages, 3, "paginate pages count")
page_items, page, pages = Store.paginate(items, 3, 4)
eq(#page_items, 2, "paginate last page count")
eq(page_items[1], 9, "paginate last page first")
eq(page, 3, "paginate page kept")
page_items, page, pages = Store.paginate(items, 99, 4)
eq(page, 3, "paginate clamps high")
page_items, page, pages = Store.paginate(items, 0, 4)
eq(page, 1, "paginate clamps zero")
page_items, page, pages = Store.paginate({ 1, 2, 3, 4 }, 1, 4)
eq(pages, 1, "paginate exact one page")
eq(#page_items, 4, "paginate exact one page count")
page_items, page, pages = Store.paginate({ 1, 2, 3, 4, 5 }, 1, 4)
eq(pages, 2, "paginate one over")
eq(#page_items, 4, "paginate one over first page")
page_items, page, pages = Store.paginate({}, 1, 4)
eq(#page_items, 0, "paginate empty items")
eq(page, 1, "paginate empty page")
eq(pages, 1, "paginate empty pages")

-- Notes data changes ----------------------------------------------------------
local data = Store.empty()
local n1 = Store.save_note(data, nil, "  Tiêu đề\nThân  ", 1000)
check(n1 ~= nil, "save_note new stored")
eq(n1.text, "Tiêu đề\nThân", "save_note trimmed text")
eq(n1.updated, 1000, "save_note updated")
check(Store.save_note(data, nil, "   \n ", 1001) == nil, "save_note empty not stored")
eq(#data.notes, 1, "save_note empty keeps count")
local n1b = Store.save_note(data, n1.id, "Tiêu đề\nThân", 1002)
eq(#data.notes, 1, "save_note unchanged no duplicate")
eq(n1b.updated, 1000, "save_note unchanged keeps updated")
local n1c = Store.save_note(data, n1.id, "Tiêu đề\nThân mới", 1003)
eq(n1c.text, "Tiêu đề\nThân mới", "save_note edits text")
eq(n1c.updated, 1003, "save_note edit bumps updated")
local n2 = Store.save_note(data, nil, "Ghi chú hai", 1003)
check(n2 and n2.id ~= n1.id, "save_note new id unique")
eq(Store.note_title(n2.text), "Ghi chú hai", "save_note title")
eq(Store.save_note(data, n2.id, "  ", 1004), nil, "save_note clear returns nil")
eq(#data.notes, 1, "save_note clearing removes old note")
check(Store.delete_note(data, n1.id), "delete_note returns true")
check(not Store.delete_note(data, n1.id), "delete_note missing false")
eq(#data.notes, 0, "delete_note removes")

-- Tasks -----------------------------------------------------------------------
eq(Store.normalize_time("09:05"), "09:05", "time normal")
eq(Store.normalize_time("9:05"), "09:05", "time one digit hour")
eq(Store.normalize_time("23:59"), "23:59", "time last minute")
eq(Store.normalize_time("24:00"), nil, "time hour 24 invalid")
eq(Store.normalize_time("12:60"), nil, "time minute 60 invalid")
eq(Store.normalize_time(""), nil, "time empty invalid")
eq(Store.normalize_time("9h05"), nil, "time wrong shape")

local d = Store.empty()
check(Store.add_task(d, "  ", "2026-12-28", "10:00", 10) == nil, "add_task empty title rejected")
eq(#d.tasks, 0, "add_task empty not stored")
local t1 = Store.add_task(d, "  Gọi điện  ", "2026-12-28", "9:05", 10)
eq(t1.title, "Gọi điện", "add_task trimmed")
eq(t1.due, "2026-12-28", "add_task due")
eq(t1.time, "09:05", "add_task time normalized")
eq(t1.done, false, "add_task open")
eq(t1.done_on, nil, "add_task no done_on")
eq(t1.created, 10, "add_task created")
local t2 = Store.add_task(d, "Không giờ", "2026-12-28", "99:99", 11)
eq(t2.time, nil, "add_task invalid time dropped")
eq(t2.id ~= t1.id, true, "add_task unique id")
local t3 = Store.add_task(d, "Không ngày", nil, "10:00", 12)
eq(t3.due, nil, "add_task no due")
eq(t3.time, nil, "add_task time dropped without due")
local t4 = Store.add_task(d, "Ngày sai", "2026-02-30", "10:00", 13)
eq(t4.due, nil, "add_task invalid due dropped")
local t5 = Store.add_task(d, "Vẫn ghi", nil, nil, 14)
eq(#d.tasks, 5, "add_task all stored (kept in data)")

check(Store.set_task_done(d, t1.id, true, "2026-12-28") ~= nil, "set_task_done returns task")
eq(t1.done, true, "set_task_done true")
eq(t1.done_on, "2026-12-28", "set_task_done records day")
Store.set_task_done(d, t1.id, false, "2026-12-28")
eq(t1.done, false, "set_task_done false")
eq(t1.done_on, nil, "set_task_done clears day")
local renamed = Store.rename_task(d, t2.id, "  Đổi tên  ")
eq(renamed.title, "Đổi tên", "rename_task trims")
eq(Store.rename_task(d, t2.id, "  "), nil, "rename_task empty rejected")
eq(t2.title, "Đổi tên", "rename_task empty keeps title")
check(Store.delete_task(d, t5.id), "delete_task true")
check(not Store.delete_task(d, t5.id), "delete_task missing false")
eq(#d.tasks, 4, "delete_task removes")

-- Hidden done tasks -----------------------------------------------------------
local today = "2026-12-28"
check(Store.is_hidden({ done = true, done_on = "2026-12-27" }, today), "hidden done yesterday")
check(not Store.is_hidden({ done = true, done_on = today }, today), "visible done today")
check(not Store.is_hidden({ done = false, done_on = nil }, today), "visible open")
check(Store.is_hidden({ done = true, done_on = nil }, today), "hidden done without day")

-- Grouping and ordering -------------------------------------------------------
local function task(id, title, due, time, done, done_on, created)
    return {
        id = id, title = title, due = due, time = time,
        done = done or false, done_on = done_on, created = created or 0,
    }
end
local tasks = {
    task("ov2", "Quá hạn hôm qua", "2026-12-27", nil, false, nil, 1),
    task("ov1", "Quá hạn sớm hơn", "2026-12-20", "09:00", false, nil, 1),
    task("tod4", "Hôm nay 15h", today, "15:00", false, nil, 1),
    task("tod3", "Hôm nay 10h", today, "10:00", false, nil, 1),
    task("tod_untimed2", "Hôm nay không giờ sau", today, nil, false, nil, 20),
    task("tod_untimed1", "Hôm nay không giờ trước", today, nil, false, nil, 10),
    task("tod_done", "Hôm nay đã xong", today, "08:00", true, today, 30),
    task("tom", "Ngày mai", "2026-12-29", nil, false, nil, 1),
    task("later2", "Sau đó xa", "2027-01-05", nil, false, nil, 1),
    task("later1", "Sau đó gần", "2026-12-31", nil, false, nil, 1),
    task("none2", "Không ngày sau", nil, nil, false, nil, 2),
    task("none1", "Không ngày trước", nil, nil, false, nil, 1),
    task("hidden", "Đã xong hôm qua", today, nil, true, "2026-12-27", 1),
}
local groups = Store.group_tasks(tasks, today)
local names = {}
for i, g in ipairs(groups) do names[i] = g.key end
eq(table.concat(names, ","), "overdue,today,tomorrow,later,none", "group order and empty omission")
eq(groups[1].name, "Quá hạn", "overdue group name")
eq(groups[2].name, "Hôm nay", "today group name")
eq(groups[3].name, "Ngày mai", "tomorrow group name")
eq(groups[4].name, "Sau đó", "later group name")
eq(groups[5].name, "Không có ngày", "none group name")
eq(groups[1].count, 2, "overdue open count")
eq(groups[2].count, 4, "today open count excludes done")
eq(groups[3].count, 1, "tomorrow open count")
eq(groups[4].count, 2, "later open count")
eq(groups[5].count, 2, "none open count")

local function titles(list)
    local out = {}
    for i, t in ipairs(list) do out[i] = t.title end
    return table.concat(out, "|")
end
eq(titles(groups[1].tasks), "Quá hạn sớm hơn|Quá hạn hôm qua", "overdue order date then time then untimed")
eq(titles(groups[2].tasks), "Hôm nay đã xong|Hôm nay 10h|Hôm nay 15h|Hôm nay không giờ trước|Hôm nay không giờ sau", "today order timed then untimed; done keeps its time slot")
eq(titles(groups[4].tasks), "Sau đó gần|Sau đó xa", "later order by date")
eq(titles(groups[5].tasks), "Không ngày trước|Không ngày sau", "none order by creation")
local hidden_found = false
for _, g in ipairs(groups) do
    for _, t in ipairs(g.tasks) do
        if t.id == "hidden" then hidden_found = true end
    end
end
check(not hidden_found, "done before today hidden from groups")
eq(#tasks, 13, "hidden task still in the data list")

-- Toggling done does not reorder rows -----------------------------------------
local toggle_data = {
    task("a", "A", today, nil, false, nil, 1),
    task("b", "B", today, nil, false, nil, 2),
}
local before_titles = titles(Store.group_tasks(toggle_data, today)[1].tasks)
toggle_data[1].done = true
toggle_data[1].done_on = today
local after_group = Store.group_tasks(toggle_data, today)[1]
eq(titles(after_group.tasks), before_titles, "toggle keeps row order")
eq(after_group.count, 1, "toggle updates open count")
toggle_data[1].done = false
toggle_data[1].done_on = nil
eq(Store.group_tasks(toggle_data, today)[1].count, 2, "toggle back updates count")

-- Only non-empty groups -------------------------------------------------------
local only_today = Store.group_tasks({ task("x", "X", today, nil, false, nil, 1) }, today)
eq(#only_today, 1, "only non-empty group shown")
eq(only_today[1].key, "today", "only today group")
eq(#Store.group_tasks({}, today), 0, "no tasks no groups")

-- Month and year borders for grouping ----------------------------------------
local y_old = "2026-12-31"
local g_year = Store.group_tasks({
    task("a", "Hôm nay", "2026-12-31", nil, false, nil, 1),
    task("b", "Mai", "2027-01-01", nil, false, nil, 2),
    task("c", "Sau", "2027-01-02", nil, false, nil, 3),
    task("d", "Trễ", "2026-12-30", nil, false, nil, 4),
}, y_old)
eq(g_year[1].key, "overdue", "year end overdue")
eq(g_year[2].key, "today", "year end today")
eq(g_year[3].key, "tomorrow", "year end tomorrow across year")
eq(g_year[4].key, "later", "year end later")
local y_new = "2027-01-01"
local g_new = Store.group_tasks({
    task("a", "Hôm qua", "2026-12-31", nil, false, nil, 1),
    task("b", "Hôm nay", "2027-01-01", nil, false, nil, 2),
    task("c", "Mai", "2027-01-02", nil, false, nil, 3),
}, y_new)
eq(g_new[1].key, "overdue", "new year yesterday overdue")
eq(g_new[2].key, "today", "new year today")
eq(g_new[3].key, "tomorrow", "new year tomorrow")
local g_hidden_old = Store.group_tasks({
    task("a", "Xong hôm qua", "2027-01-01", nil, true, "2026-12-31", 1),
}, y_new)
eq(#g_hidden_old, 0, "done last year hidden on new year")
local g_leap = Store.group_tasks({
    task("a", "Leap", "2024-02-29", nil, false, nil, 1),
}, "2024-02-28")
eq(g_leap[1].key, "tomorrow", "leap day is tomorrow")
local g_mar = Store.group_tasks({
    task("a", "Mar", "2024-03-01", nil, false, nil, 1),
}, "2024-02-29")
eq(g_mar[1].key, "tomorrow", "1 March tomorrow from leap day")

-- Task pages ------------------------------------------------------------------
local page_tasks = {
    task("h1", "A", today, "10:00", false, nil, 1),
    task("h2", "B", today, "11:00", false, nil, 2),
    task("h3", "C", today, "12:00", false, nil, 3),
    task("h4", "D", today, "13:00", false, nil, 4),
    task("m1", "E", "2026-12-29", "08:30", false, nil, 5),
    task("m2", "F", "2026-12-29", nil, false, nil, 6),
}
local pg = Store.task_pages(page_tasks, today, 8)
eq(#pg, 1, "mock-like tasks fit one page")
eq(#pg[1], 8, "mock-like page has 8 rows")
eq(pg[1][1].kind, "header", "page starts with header")
eq(pg[1][1].name, "Hôm nay", "first header name")
eq(pg[1][1].count, 4, "first header count")
eq(pg[1][6].kind, "header", "second header position")
eq(pg[1][6].name, "Ngày mai", "second header name")
eq(pg[1][6].count, 2, "second header count")
eq(pg[1][8].task.id, "m2", "last row of page")

local many = {}
for i = 1, 8 do many[i] = task("t" .. i, "Task " .. i, today, nil, false, nil, i) end
local pg2 = Store.task_pages(many, today, 8)
eq(#pg2, 2, "8 tasks take two pages with header row")
eq(#pg2[1], 8, "first page 8 rows")
eq(pg2[1][1].kind, "header", "page1 header")
eq(#pg2[2], 2, "second page header plus one task")
eq(pg2[2][1].kind, "header", "page2 repeated header")
eq(pg2[2][1].count, 8, "repeated header keeps group count")
eq(pg2[2][2].task.id, "t8", "last task on page2")

local mixed = {}
for i = 1, 6 do mixed[#mixed + 1] = task("a" .. i, "A " .. i, today, nil, false, nil, i) end
for i = 1, 3 do mixed[#mixed + 1] = task("b" .. i, "B " .. i, "2026-12-29", nil, false, nil, 100 + i) end
local pg3 = Store.task_pages(mixed, today, 8)
eq(#pg3, 2, "6 today + 3 tomorrow pages")
eq(#pg3[1], 7, "header not left at bottom of page")
eq(pg3[1][7].kind, "task", "page1 ends with a task row")
eq(pg3[2][1].kind, "header", "page2 starts with tomorrow header")
eq(pg3[2][1].name, "Ngày mai", "page2 header name")
eq(#pg3[2], 4, "page2 rows")

local pg4 = Store.task_pages({ task("h", "Hidden", today, nil, true, "2026-12-27", 1) }, today, 8)
eq(#pg4, 0, "hidden-only tasks no pages")
eq(#Store.task_pages({}, today, 8), 0, "empty tasks no pages")

-- Every page of a long mixed list obeys the rules ------------------------------
local long = {}
for i = 1, 7 do long[#long + 1] = task("x" .. i, "X " .. i, today, nil, false, nil, i) end
for i = 1, 9 do long[#long + 1] = task("y" .. i, "Y " .. i, "2026-12-29", nil, false, nil, 100 + i) end
for i = 1, 3 do long[#long + 1] = task("z" .. i, "Z " .. i, nil, nil, false, nil, 200 + i) end
long[#long + 1] = task("done", "Done old", "2026-12-29", nil, true, "2026-12-20", 1)
local long_pages = Store.task_pages(long, today, 8)
local ok_rules = #long_pages >= 3
local total_task_rows = 0
for _, rows in ipairs(long_pages) do
    if #rows > 8 then ok_rules = false end
    if rows[1].kind ~= "header" then ok_rules = false end
    if rows[#rows].kind ~= "task" then ok_rules = false end
    for _, r in ipairs(rows) do
        if r.kind == "task" and r.task.id ~= "done" then total_task_rows = total_task_rows + 1 end
    end
end
check(ok_rules, "every task page has <=8 rows, starts with header, ends with task")
eq(total_task_rows, 19, "all visible tasks appear once across pages")

-- Next task -------------------------------------------------------------------
local next_task, others = Store.next_task({}, today)
eq(next_task, nil, "next_task none")
eq(others, 0, "next_task none others")

next_task, others = Store.next_task({
    task("n", "Không ngày", nil, nil, false, nil, 1),
    task("m", "Ngày mai", "2026-12-29", nil, false, nil, 2),
    task("d", "Đã xong", today, "08:00", true, today, 3),
}, today)
eq(next_task, nil, "next_task ignores no-date, tomorrow and done")
eq(others, 0, "next_task ignores others")

local nt_tasks = {
    task("ov1", "Quá hạn sớm", "2026-12-25", "08:00", false, nil, 1),
    task("ov2", "Quá hạn hôm qua", "2026-12-27", "23:00", false, nil, 2),
    task("t1", "Hôm nay 09:00", today, "09:00", false, nil, 3),
    task("t2", "Hôm nay 10:00", today, "10:00", false, nil, 4),
    task("t3", "Hôm nay không giờ", today, nil, false, nil, 5),
    task("done", "Xong", today, "07:00", true, today, 6),
    task("none", "Không ngày", nil, nil, false, nil, 7),
    task("tom", "Mai", "2026-12-29", "07:00", false, nil, 8),
}
next_task, others = Store.next_task(nt_tasks, today)
eq(next_task.id, "ov1", "next_task earliest overdue first")
eq(others, 4, "next_task other count includes overdue and today")

next_task, others = Store.next_task({
    task("b", "10h", today, "10:00", false, nil, 1),
    task("a", "9h", today, "09:00", false, nil, 2),
    task("c", "Không giờ", today, nil, false, nil, 3),
}, today)
eq(next_task.id, "a", "next_task timed earliest today")
eq(others, 2, "next_task today others")

next_task, others = Store.next_task({ task("c", "Không giờ", today, nil, false, nil, 3) }, today)
eq(next_task.id, "c", "next_task untimed today")
eq(others, 0, "next_task single others zero")

-- Month border for next task --------------------------------------------------
next_task = Store.next_task({ task("d", "Quá hạn", "2026-12-31", nil, false, nil, 1) }, "2027-01-01")
eq(next_task.id, "d", "next_task previous year due is overdue")

-- File format and atomic save -------------------------------------------------
local path = os.tmpname()
os.remove(path)

local file_data = Store.empty()
Store.save_note(file_data, nil, "Dòng một\nDòng hai có \"ngoặc\" và tiếng Việt: ộ ệ ữ 😀", 1700000000)
local ft = Store.add_task(file_data, "Việc có \"ngoặc\"", "2026-12-28", "09:05", 1700000001)
Store.set_task_done(file_data, ft.id, true, "2026-12-28")
Store.add_task(file_data, "Việc hai", nil, nil, 1700000002)
local ok, err = Store.save(path, file_data)
check(ok, "save returns true: " .. tostring(err))
local f = io.open(path .. ".tmp", "rb")
check(f == nil, "tmp file gone after save")
if f then f:close() end

local loaded, bad, load_err, blocked = Store.load(path)
eq(bad, nil, "load valid no bad copy")
eq(load_err, nil, "load valid no error")
eq(blocked, false, "load valid not blocked")
eq(#loaded.notes, 1, "roundtrip notes count")
eq(loaded.notes[1].text, file_data.notes[1].text, "roundtrip note text with quotes unicode newline")
eq(loaded.notes[1].updated, 1700000000, "roundtrip note updated")
eq(#loaded.tasks, 2, "roundtrip tasks count")
eq(loaded.tasks[1].title, 'Việc có "ngoặc"', "roundtrip task title")
eq(loaded.tasks[1].due, "2026-12-28", "roundtrip task due")
eq(loaded.tasks[1].time, "09:05", "roundtrip task time")
eq(loaded.tasks[1].done, true, "roundtrip task done")
eq(loaded.tasks[1].done_on, "2026-12-28", "roundtrip task done_on")
eq(loaded.tasks[2].due, nil, "roundtrip task nil due")
eq(loaded.tasks[2].done, false, "roundtrip task open")

-- A leftover temp file does not touch the saved data.
local tf = io.open(path .. ".tmp", "wb")
tf:write("return { broken")
tf:close()
local loaded2 = Store.load(path)
eq(#loaded2.tasks, 2, "old data intact with stray tmp file")
os.remove(path .. ".tmp")

-- Saving replaces the old data.
file_data.notes[1].text = "Mới"
check(Store.save(path, file_data), "save replace")
loaded = Store.load(path)
eq(loaded.notes[1].text, "Mới", "save replaces old data")

-- Broken file: kept as .bad with the exact bytes, data starts empty.
local broken_bytes = "return { this is not lua"
f = io.open(path, "wb")
f:write(broken_bytes)
f:close()
loaded, bad, load_err, blocked = Store.load(path)
eq(#loaded.notes + #loaded.tasks, 0, "broken file gives empty data")
eq(bad, path .. ".bad", "broken file bad path")
eq(blocked, false, "broken file moved aside")
local exists = io.open(path, "rb")
check(exists == nil, "broken file moved away from data path")
if exists then exists:close() end
f = io.open(path .. ".bad", "rb")
eq(f and f:read("*a"), broken_bytes, "bad copy keeps exact broken bytes")
if f then f:close() end

-- A second broken file does not overwrite the first .bad copy.
local broken2 = "return { version = 1, notes = 'x', tasks = {} }"
f = io.open(path, "wb")
f:write(broken2)
f:close()
loaded, bad, load_err, blocked = Store.load(path)
eq(#loaded.notes + #loaded.tasks, 0, "wrong shape gives empty data")
eq(bad, path .. ".bad.1", "second bad copy gets new name")
f = io.open(path .. ".bad", "rb")
eq(f and f:read("*a"), broken_bytes, "first bad copy untouched")
if f then f:close() end
f = io.open(path .. ".bad.1", "rb")
eq(f and f:read("*a"), broken2, "second bad copy content")
if f then f:close() end

-- Saving after a broken load writes a fresh data file, bad copies stay.
check(Store.save(path, Store.empty()), "save fresh after broken load")
loaded, bad = Store.load(path)
eq(bad, nil, "fresh data loads clean")
f = io.open(path .. ".bad", "rb")
check(f ~= nil, "first bad copy still there after new save")
if f then f:close() end

-- Broken file kinds: syntax, runtime error, wrong version, empty.
for _, content in ipairs({
    "return {", "error('boom')", "return { version = 2, notes = {}, tasks = {} }",
    "", "return 5",
}) do
    os.remove(path)
    f = io.open(path, "wb")
    f:write(content)
    f:close()
    local d2, b2 = Store.load(path)
    check(b2 ~= nil and #d2.notes == 0 and #d2.tasks == 0, "broken content detected: " .. content)
    os.remove(b2)
end

-- Normalize drops malformed rows and fixes shapes of valid rows.
local norm = Store.normalize({
    notes = {
        { id = "n1", text = "  A\nB ", updated = 5 },
        { id = "n1", text = "Duplicate", updated = 6 },
        { id = "n2", text = "   ", updated = 7 },
        { id = "n3", text = "No time", updated = "8" },
        "junk",
    },
    tasks = {
        { id = "t1", title = " One ", due = "2026-12-28", time = "9:05", done = true, done_on = "2026-12-28", created = 1 },
        { id = "t1", title = "Dup", due = "2026-12-28" },
        { id = "t2", title = "Bad due", due = "2026-02-30", time = "10:00" },
        { id = "t3", title = "   " },
        { title = "No id" },
    },
})
eq(#norm.notes, 2, "normalize note count")
eq(norm.notes[1].text, "A\nB", "normalize note text")
eq(norm.notes[2].updated, 8, "normalize note updated number")
eq(#norm.tasks, 2, "normalize task count")
eq(norm.tasks[1].title, "One", "normalize task title")
eq(norm.tasks[1].time, "09:05", "normalize task time")
eq(norm.tasks[1].done_on, "2026-12-28", "normalize task done_on")
eq(norm.tasks[2].due, nil, "normalize invalid due cleared")
eq(norm.tasks[2].time, nil, "normalize time without due cleared")

os.remove(path)
os.remove(path .. ".bad")
os.remove(path .. ".bad.1")

io.write(string.format("%d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
