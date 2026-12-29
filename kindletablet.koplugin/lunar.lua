-- Vietnamese lunar calendar (UTC+7), after the astronomical algorithm of
-- Ho Ngoc Duc. Pure Lua: no KOReader modules, so test_lunar.lua runs with luajit.
local Lunar = {}

local TZ = 7

local function int(v)
    return math.floor(v)
end

local function sin_deg(deg)
    return math.sin(deg * math.pi / 180)
end

-- Days since a fixed epoch for a Gregorian date (Julian day number).
function Lunar.jd_from_date(d, m, y)
    local a = int((14 - m) / 12)
    local yy = y + 4800 - a
    local mm = m + 12 * a - 3
    local jd = d + int((153 * mm + 2) / 5) + 365 * yy
        + int(yy / 4) - int(yy / 100) + int(yy / 400) - 32045
    if jd < 2299161 then
        jd = d + int((153 * mm + 2) / 5) + 365 * yy + int(yy / 4) - 32083
    end
    return jd
end

-- Julian day of the k-th new moon (k = 0 is near 1900).
local function new_moon(k)
    local T = k / 1236.85
    local jd1 = 2415020.75933 + 29.53058868 * k
        + 0.0001178 * T * T - 0.000000155 * T * T * T
    jd1 = jd1 + 0.00033 * sin_deg(166.56 + 132.87 * T - 0.009173 * T * T)
    local M = 359.2242 + 29.10535608 * k - 0.0000333 * T * T - 0.00000347 * T * T * T
    local Mpr = 306.0253 + 385.81691806 * k + 0.0107306 * T * T + 0.00001236 * T * T * T
    local F = 21.2964 + 390.67050646 * k - 0.0016528 * T * T - 0.00000239 * T * T * T
    local c1 = (0.1734 - 0.000393 * T) * sin_deg(M) + 0.0021 * sin_deg(2 * M)
    c1 = c1 - 0.4068 * sin_deg(Mpr) + 0.0161 * sin_deg(2 * Mpr)
    c1 = c1 - 0.0004 * sin_deg(3 * Mpr) + 0.0104 * sin_deg(2 * F)
    c1 = c1 - 0.0051 * sin_deg(M + Mpr) - 0.0074 * sin_deg(M - Mpr)
    c1 = c1 + 0.0004 * sin_deg(2 * F + M) - 0.0004 * sin_deg(2 * F - M)
    c1 = c1 - 0.0006 * sin_deg(2 * F + Mpr) + 0.0010 * sin_deg(2 * F - Mpr)
    c1 = c1 + 0.0005 * sin_deg(2 * Mpr + M)
    local dt
    if T < -11 then
        dt = 0.001 + 0.000839 * T + 0.0002261 * T * T
            - 0.00000845 * T * T * T - 0.000000081 * T * T * T * T
    else
        dt = -0.000278 + 0.000265 * T + 0.000262 * T * T
    end
    return jd1 + c1 - dt
end

-- Sun longitude in degrees [0, 360) at a Julian day.
local function sun_longitude(jd)
    local T = (jd - 2451545.0) / 36525
    local M = 357.52910 + 35999.05030 * T - 0.0001559 * T * T - 0.00000048 * T * T * T
    local L0 = 280.46645 + 36000.76983 * T + 0.0003032 * T * T
    local DL = (1.914600 - 0.004817 * T - 0.000014 * T * T) * sin_deg(M)
    DL = DL + (0.019993 - 0.000101 * T) * sin_deg(2 * M) + 0.000290 * sin_deg(3 * M)
    local L = L0 + DL
    return L - 360 * int(L / 360)
end

local function new_moon_day(k, tz)
    return int(new_moon(k) + 0.5 + tz / 24)
end

local function sun_longitude_at(day, tz)
    return sun_longitude(day - 0.5 - tz / 24)
end

-- Start day of lunar month 11 in the solar year yy.
local function lunar_month_11(yy, tz)
    local off = Lunar.jd_from_date(31, 12, yy) - 2415021
    local k = int(off / 29.530588853)
    local nm = new_moon_day(k, tz)
    if sun_longitude_at(nm, tz) >= 270 then
        nm = new_moon_day(k - 1, tz)
    end
    return nm
end

-- Position of the leap month after month 11, counted from 1.
local function leap_month_offset(a11, tz)
    local k = int(0.5 + (a11 - 2415021.076998695) / 29.530588853)
    local last = 0
    local i = 1
    local arc = sun_longitude_at(new_moon_day(k + i, tz), tz)
    while true do
        last = arc
        i = i + 1
        arc = sun_longitude_at(new_moon_day(k + i, tz), tz)
        if arc == last or int(arc / 30) == int(last / 30) or i >= 14 then
            break
        end
    end
    return i - 1
end

local function days_in_month(year, month)
    local days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
    if month == 2 and ((year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0) then
        return 29
    end
    return days[month]
end

-- Convert a Gregorian date to lunar day/month/year and a leap flag.
-- Returns nil for an invalid solar date.
function Lunar.from_date(day, month, year)
    day, month, year = tonumber(day), tonumber(month), tonumber(year)
    if not day or not month or not year then return nil end
    day, month, year = math.floor(day), math.floor(month), math.floor(year)
    if month < 1 or month > 12 or day < 1 or day > days_in_month(year, month) then
        return nil
    end
    local day_number = Lunar.jd_from_date(day, month, year)
    local k = int((day_number - 2415021.076998695) / 29.530588853)
    local month_start = new_moon_day(k + 1, TZ)
    if month_start > day_number then
        month_start = new_moon_day(k, TZ)
    end
    local a11 = lunar_month_11(year, TZ)
    local b11 = a11
    local lunar_year
    if a11 >= month_start then
        lunar_year = year
        a11 = lunar_month_11(year - 1, TZ)
    else
        lunar_year = year + 1
        b11 = lunar_month_11(year + 1, TZ)
    end
    local lunar_day = day_number - month_start + 1
    local diff = int((month_start - a11) / 29)
    local leap = false
    local lunar_month = diff + 11
    if b11 - a11 > 365 then
        local offset = leap_month_offset(a11, TZ)
        if diff >= offset then
            lunar_month = diff + 10
            if diff == offset then leap = true end
        end
    end
    if lunar_month > 12 then lunar_month = lunar_month - 12 end
    if lunar_month >= 11 and diff < 4 then lunar_year = lunar_year - 1 end
    return {
        day = lunar_day,
        month = lunar_month,
        year = lunar_year,
        leap = leap,
    }
end

-- "21 tháng 11" or "1 tháng 6 nhuận".
function Lunar.label(lunar)
    if type(lunar) ~= "table" then return "" end
    local out = string.format("%d tháng %d", lunar.day, lunar.month)
    if lunar.leap then out = out .. " nhuận" end
    return out
end

return Lunar
