-- Vietnamese Telex typing as plain logic: telex.type(word, key) returns the new word.
-- A repeated mark key takes the mark away and leaves the letter, as in "aa" + "a" = "aa".
local Telex = {}

local TONE_KEYS = { z = 0, s = 1, f = 2, r = 3, x = 4, j = 5 }
local ROWS = {
    a = "aáàảãạ", ["ă"] = "ăắằẳẵặ", ["â"] = "âấầẩẫậ", e = "eéèẻẽẹ", ["ê"] = "êếềểễệ",
    i = "iíìỉĩị", o = "oóòỏõọ", ["ô"] = "ôốồổỗộ", ["ơ"] = "ơớờởỡợ", u = "uúùủũụ",
    ["ư"] = "ưứừửữự", y = "yýỳỷỹỵ",
}
local UPPER = {
    a = "AÁÀẢÃẠ", ["ă"] = "ĂẮẰẲẴẶ", ["â"] = "ÂẤẦẨẪẬ", e = "EÉÈẺẼẸ", ["ê"] = "ÊẾỀỂỄỆ",
    i = "IÍÌỈĨỊ", o = "OÓÒỎÕỌ", ["ô"] = "ÔỐỒỔỖỘ", ["ơ"] = "ƠỚỜỞỠỢ", u = "UÚÙỦŨỤ",
    ["ư"] = "ƯỨỪỬỮỰ", y = "YÝỲỶỸỴ",
}
local MARKED = { ["ă"] = true, ["â"] = true, ["ê"] = true, ["ô"] = true, ["ơ"] = true, ["ư"] = true }

function Telex.chars(s)
    local out = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = ch end
    return out
end

local FORMS, READ = {}, {}
for upper, rows in pairs({ [false] = ROWS, [true] = UPPER }) do
    for base, row in pairs(rows) do
        for i, ch in ipairs(Telex.chars(row)) do
            FORMS[base .. (upper and "U" or "L") .. (i - 1)] = ch
            READ[ch] = { base = base, upper = upper, tone = i - 1 }
        end
    end
end
READ["đ"] = { base = "đ", upper = false, tone = 0 }
READ["Đ"] = { base = "đ", upper = true, tone = 0 }

local function parse(word)
    local letters, tone = {}, 0
    for _, ch in ipairs(Telex.chars(word)) do
        local r = READ[ch]
        if r then
            letters[#letters + 1] = { base = r.base, upper = r.upper, vowel = ROWS[r.base] ~= nil }
            if r.tone > 0 then tone = r.tone end
        else
            local low = ch:lower()
            letters[#letters + 1] = { base = low, upper = low ~= ch }
        end
    end
    return letters, tone
end

-- First and last index of the vowels that carry the tone, without the u of "qu" and the i of "gi".
local function vowels(letters)
    local last
    for i = #letters, 1, -1 do
        if letters[i].vowel then last = i break end
    end
    if not last then return nil end
    local first = last
    while first > 1 and letters[first - 1].vowel do first = first - 1 end
    local before = first > 1 and letters[first - 1].base or ""
    local v = letters[first].base
    if first < last and ((before == "q" and v == "u") or (before == "g" and v == "i")) then first = first + 1 end
    return first, last
end

local function tone_index(letters)
    local first, last = vowels(letters)
    if not first then return nil end
    for i = last, first, -1 do
        if MARKED[letters[i].base] then return i end
    end
    local count = last - first + 1
    if count == 1 then return first end
    if count >= 3 then return first + 1 end
    return last < #letters and last or first
end

local function render(letters, tone)
    local at = tone > 0 and tone_index(letters) or nil
    local out = {}
    for i, l in ipairs(letters) do
        if l.vowel then
            out[i] = FORMS[l.base .. (l.upper and "U" or "L") .. (i == at and tone or 0)]
        elseif l.base == "đ" then
            out[i] = l.upper and "Đ" or "đ"
        else
            out[i] = l.upper and l.base:upper() or l.base
        end
    end
    return table.concat(out)
end

local function replace(letters, from, to)
    local first, last = vowels(letters)
    if not first then return false end
    for i = last, first, -1 do
        if letters[i].base == from then letters[i].base = to return true end
    end
    return false
end

function Telex.type(word, key)
    local low = key:lower()
    local letters, tone = parse(word)
    local first = vowels(letters)
    if not key:match("^%a$") or #letters == 0 then return word .. key end

    if TONE_KEYS[low] and first then
        local new = TONE_KEYS[low]
        if low == "z" then
            if tone == 0 then return word .. key end
            return render(letters, 0)
        end
        if new == tone then return render(letters, 0) .. key end
        return render(letters, new)
    end

    if low == "d" and letters[1].base == "d" then
        letters[1].base = "đ"
        return render(letters, tone)
    elseif low == "d" and letters[1].base == "đ" then
        letters[1].base = "d"
        return render(letters, tone) .. key
    end

    local hat = ({ a = "â", e = "ê", o = "ô" })[low]
    if hat and first then
        if replace(letters, hat, low) then return render(letters, tone) .. key end
        if replace(letters, low, hat) or (low == "a" and replace(letters, "ă", hat))
            or (low == "o" and replace(letters, "ơ", hat)) then
            return render(letters, tone)
        end
    end

    if low == "w" and first then
        local f, last = vowels(letters)
        for i = f, last do
            local a, b = letters[i], letters[i + 1]
            if a.base == "u" and b and (b.base == "o" or b.base == "ơ" or b.base == "ô") then
                a.base, b.base = "ư", "ơ"
                return render(letters, tone)
            end
        end
        if replace(letters, "o", "ơ") or replace(letters, "a", "ă") or replace(letters, "u", "ư")
            or replace(letters, "ô", "ơ") or replace(letters, "â", "ă") then
            return render(letters, tone)
        end
        local undone = replace(letters, "ơ", "o")
        undone = replace(letters, "ư", "u") or undone or replace(letters, "ă", "a")
        if undone then return render(letters, tone) .. key end
    end

    letters[#letters + 1] = { base = low, upper = low ~= key, vowel = ROWS[low] ~= nil }
    return render(letters, tone)
end

return Telex
