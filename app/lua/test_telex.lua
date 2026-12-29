package.path = "./?.lua;" .. package.path
local Telex = require("telex")
local failed, passed = 0, 0
local function eq(keys, want)
    local word = ""
    for i = 1, #keys do word = Telex.type(word, keys:sub(i, i)) end
    if word == want then passed = passed + 1 else failed = failed + 1 print("FAIL", keys, "got", word, "want", want) end
end
for keys, want in pairs({
    tieengs = "tiếng", vieetj = "việt", vietej = "việt", ddoocj = "độc", dduwowngf = "đường", nguwowif = "người",
    nguowif = "người", hoaf = "hòa", toans = "toán", toasn = "toán", quys = "quý", quaan = "quân", gias = "giá",
    giuwx = "giữ", gif = "gì", giawcj = "giặc", khoer = "khỏe", thuyr = "thủy", nguyeenx = "nguyễn", muaf = "mùa",
    muoons = "muốn", ruwowuj = "rượu", hoaij = "hoại", xoaif = "xoài", DDaay = "Đây", HAF = "HÀ", trangfz = "trang",
    aaa = "aa", ass = "as", ddd = "dd", oww = "ow", uww = "uw", book = "bôk", chaan = "chân", chana = "chân",
    khuya = "khuya", tuaanf = "tuần", yeeu = "yêu", huyeenf = "huyền", bcd = "bcd", s = "s", w = "w",
    vieecj = "việc", ghi = "ghi", chus = "chú", hoocj = "hộc", hocj = "học",
}) do
    eq(keys, want)
end
print(string.format("telex: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
