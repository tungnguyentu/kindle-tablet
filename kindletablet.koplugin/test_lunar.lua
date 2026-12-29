-- Plain luajit tests for lunar.lua: luajit test_lunar.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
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

local function lunar(y, m, d)
    local out = Lunar.from_date(d, m, y)
    check(out ~= nil, string.format("%04d-%02d-%02d converts", y, m, d))
    return out or {}
end

-- Required dates -----------------------------------------------------------------
local l = lunar(2026, 12, 29)
eq(l.day, 21, "2026-12-29 day")
eq(l.month, 11, "2026-12-29 month")
eq(l.year, 2026, "2026-12-29 year")
eq(l.leap, false, "2026-12-29 not leap")

l = lunar(2026, 2, 17)
eq(l.day, 1, "2026-02-17 day")
eq(l.month, 1, "2026-02-17 month")
eq(l.year, 2026, "2026-02-17 year")
eq(l.leap, false, "2026-02-17 not leap")

l = lunar(2027, 2, 6)
eq(l.day, 1, "2027-02-06 day")
eq(l.month, 1, "2027-02-06 month")
eq(l.year, 2027, "2027-02-06 year")
eq(l.leap, false, "2027-02-06 not leap")

l = lunar(2025, 1, 29)
eq(l.day, 1, "2025-01-29 day")
eq(l.month, 1, "2025-01-29 month")
eq(l.year, 2025, "2025-01-29 year")
eq(l.leap, false, "2025-01-29 not leap")

l = lunar(2025, 7, 25)
eq(l.day, 1, "2025-07-25 day")
eq(l.month, 6, "2025-07-25 month")
eq(l.year, 2025, "2025-07-25 year")
eq(l.leap, true, "2025-07-25 leap month")

-- Neighbour days around the leap month ------------------------------------------
l = lunar(2025, 7, 24)
eq(l.day, 30, "day before leap month")
eq(l.month, 6, "day before leap month is month 6")
eq(l.leap, false, "day before leap month not leap")
l = lunar(2025, 8, 23)
eq(l.day, 1, "first day of month 7 after leap month")
eq(l.month, 7, "month 7 after leap month")
eq(l.leap, false, "month 7 not leap")

-- Labels and invalid dates --------------------------------------------------------
eq(Lunar.label({ day = 21, month = 11, leap = false, year = 2026 }), "21 tháng 11", "label normal")
eq(Lunar.label({ day = 1, month = 6, leap = true, year = 2025 }), "1 tháng 6 nhuận", "label leap")
eq(Lunar.label(nil), "", "label nil")
check(Lunar.from_date(29, 2, 2026) == nil, "invalid non-leap February")
check(Lunar.from_date(1, 13, 2026) == nil, "invalid month")
check(Lunar.from_date(nil, 1, 2026) == nil, "invalid nil day")

print(string.format("lunar: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
