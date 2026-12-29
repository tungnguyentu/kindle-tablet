-- Plain luajit tests for the redesigned screen helpers: luajit test_redesign.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
local Store = dofile(dir .. "/store.lua")
local Lunar = dofile(dir .. "/lunar.lua")

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1 else
        failed = failed + 1
        io.write("FAIL: ", name, "\n")
    end
end
local function eq(a, b, name)
    check(a == b, string.format("%s (got %s, want %s)", name, tostring(a), tostring(b)))
end

local function ts(y, m, d, h, mi)
    return os.time{ year = y, month = m, day = d, hour = h or 12, min = mi or 0, sec = 0 }
end

-- Date margin and home date labels ---------------------------------------------
local margin = Store.date_margin("2026-12-29", "2026-12-29")
eq(margin.day, "29", "date margin day")
eq(margin.label, "Hôm nay", "date margin today")
eq(Store.date_margin("2026-12-28", "2026-12-29").label, "Hôm qua", "date margin yesterday")
margin = Store.date_margin("2026-12-26", "2026-12-29")
eq(margin.day, "26", "date margin older day")
eq(margin.label, "Th 12", "date margin same year month")
eq(Store.date_margin("2025-12-26", "2026-12-29").label, "Th 12/25", "date margin other year")
eq(Store.date_margin("bad", "2026-12-29").day, "", "date margin bad")
eq(Store.day_number(ts(2026, 12, 2)), "2", "day number no leading zero")
eq(Store.weekday_name(ts(2026, 12, 29)), "Thứ Ba", "weekday name Tuesday")
eq(Store.month_year(ts(2026, 12, 29)), "Tháng 12, 2026", "month year")
eq(Store.lunar_text(ts(2026, 12, 29)), "21 tháng 11", "lunar text timestamp")
eq(Lunar.label({ day = 1, month = 6, leap = true }), "1 tháng 6 nhuận", "lunar leap label")

-- Notes rows repeat the date at the top of page 2 ------------------------------
local notes = {}
for i = 1, 5 do
    notes[i] = { id = "n" .. i, text = "T" .. i .. "\nBody", updated = ts(2026, 12, 29, 10 - i) }
end
local rows, page, pages = Store.note_page_rows(notes, 1, 4, ts(2026, 12, 29))
eq(pages, 2, "note pages count")
eq(#rows, 4, "note page rows")
check(rows[1].show_date, "first note of page shows date")
check(not rows[2].show_date, "same date second row hides date")
check(not rows[4].show_date, "same date last page row hides date")
rows = Store.note_page_rows(notes, 2, 4, ts(2026, 12, 29))
check(rows[1].show_date, "group continuing on page 2 shows date again")
rows, page, pages = Store.note_page_rows({
    { id = "a", text = "A", updated = ts(2026, 12, 29) },
    { id = "b", text = "B", updated = ts(2026, 12, 28) },
}, 1, 4, ts(2026, 12, 29))
check(rows[1].show_date and rows[2].show_date, "new date group shows date")
eq(rows[2].date.label, "Hôm qua", "note group yesterday label")

-- Book status and page layout ---------------------------------------------------
eq(Store.book_status(nil), "new", "book status nil new")
eq(Store.book_status(0), "new", "book status zero new")
eq(Store.book_status(42), "reading", "book status reading")
eq(Store.book_status(100), "done", "book status done")
local idx, pg, total = Store.book_page_layout(6, 1, true)
eq(#idx, 5, "feature page has five row slots")
eq(idx[1], 2, "feature page starts at book 2")
eq(pg, 1, "six books with feature one page")
eq(total, 1, "six books total pages")
idx, pg, total = Store.book_page_layout(7, 1, true)
eq(total, 2, "seven books with feature two pages")
idx, pg, total = Store.book_page_layout(7, 2, true)
eq(total, 2, "page 2 total")
eq(#idx, 1, "page 2 has last book")
eq(idx[1], 7, "page 2 index")
idx, pg, total = Store.book_page_layout(14, 1, false)
eq(total, 2, "no feature 14 books two pages")
eq(#idx, 7, "no feature seven rows")
idx = Store.book_page_layout(14, 2, false)
eq(#idx, 7, "no feature page 2 seven rows")

-- Task date groups -------------------------------------------------------------
local function task(id, title, due, time, done, done_on, created)
    return {
        id = id, title = title, due = due, time = time,
        done = done or false, done_on = done_on, created = created or 0,
    }
end
local today = "2026-12-29"
local tasks = {
    task("old", "Old", "2026-12-28", nil, false, nil, 1),
    task("today2", "Late", today, "18:30", false, nil, 3),
    task("today1", "Earlier", today, "09:00", false, nil, 2),
    task("done", "Done", today, nil, true, today, 4),
    task("tom", "Tomorrow", "2026-12-30", nil, false, nil, 5),
    task("later", "Later", "2027-01-02", nil, false, nil, 6),
    task("none", "No date", nil, nil, false, nil, 7),
}
local groups = Store.task_date_groups(tasks, today)
local keys = {}
for i, g in ipairs(groups) do keys[i] = g.key end
eq(table.concat(keys, ","), "2026-12-28,2026-12-29,2026-12-30,2027-01-02,none", "task date group order")
eq(groups[1].day, "28", "overdue group day")
eq(groups[1].label, "Quá hạn", "overdue group label")
check(groups[1].overdue, "overdue group flag")
eq(groups[2].day, "29", "today group day")
eq(groups[2].label, "Hôm nay", "today group label")
eq(groups[2].count, 2, "today group open count excludes done")
eq(groups[2].tasks[1].id, "today1", "today group time order")
eq(groups[3].label, "Ngày mai", "tomorrow group label")
eq(groups[4].label, "Th 1", "later group month label")
eq(groups[5].day, "", "none group has no day")
eq(groups[5].label, "Không có ngày", "none group label")

local one = Store.task_date_groups({ task("o", "O", "2026-12-27", nil, false, nil, 1) }, today)
eq(one[1].label, "Quá hạn", "overdue label for any earlier date")

-- Task date page splitting -----------------------------------------------------
local many = {}
for i = 1, 11 do
    many[#many + 1] = task("t" .. i, "Task " .. i, today, nil, false, nil, i)
end
local pages = Store.task_date_pages(many, today, 616)
eq(#pages, 2, "11 tasks split into two pages")
eq(#pages[1], 1, "page 1 one piece")
eq(#pages[1][1].tasks, 9, "page 1 fits nine tasks")
eq(pages[1][1].height, 612, "page 1 piece height 9*68")
eq(#pages[2][1].tasks, 2, "page 2 continues with two tasks")
eq(pages[2][1].group.key, today, "page 2 continuation keeps same group date")
eq(pages[2][1].height, 136, "page 2 piece height 2*68")

local separate = Store.task_date_pages({
    task("a", "A", "2026-12-27", nil, false, nil, 1),
    task("b", "B", "2026-12-28", nil, false, nil, 2),
}, today, 616)
eq(#separate, 1, "two small date groups fit one page")
eq(separate[1][1].height, 104, "single task group minimum height")

-- Home task rows ---------------------------------------------------------------
local home_rows, total_upcoming = Store.home_task_rows({
    task("old", "Old", "2026-12-28", nil, false, nil, 1),
    task("t1", "Morning", today, "09:00", false, nil, 2),
    task("t2", "Late", today, "18:30", false, nil, 3),
    task("t3", "Untimed", today, nil, false, nil, 4),
    task("done", "Done", today, "07:00", true, today, 5),
    task("tom", "Tomorrow", "2026-12-30", nil, false, nil, 6),
}, today, 2)
eq(total_upcoming, 4, "home task rows total due today or earlier")
eq(#home_rows, 2, "home task rows limited to two")
eq(home_rows[1].task.id, "old", "home row overdue first")
eq(home_rows[1].key, "28", "home row overdue day key")
eq(home_rows[1].label, "Quá hạn", "home row overdue label")
eq(home_rows[2].task.id, "t1", "home row timed today second")
eq(home_rows[2].key, "09:00", "home row time key")
local untimed = Store.home_task_rows({ task("u", "U", today, nil, false, nil, 1) }, today, 2)
eq(untimed[1].key, "29", "home row untimed today uses day key")

print(string.format("redesign helpers: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
