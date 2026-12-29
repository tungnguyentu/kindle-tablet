-- Runs without a Kindle: the native module is replaced where the logic needs it.
package.path = "./?.lua;" .. package.path
local answer
package.loaded.kt = { tcp = function(host, port, request)
    answer.host, answer.port, answer.request = host, port, request
    return answer.raw, answer.err
end }
local Epub, Http, Json = require("epub"), require("http"), require("json")
local passed, failed = 0, 0
local function eq(got, want, what)
    if got == want then passed = passed + 1 else failed = failed + 1 print("FAIL", what, "got", got, "want", want) end
end

eq(Json.decode('{"b":"\\u1ec7\\ud83d\\ude00\\n"}').b, "ệ😀\n", "json text")
eq(Json.decode('{"a":[1,-2.5e1,true,null]}').a[2], -25, "json number")
eq(#Json.decode(" [ ] "), 0, "json empty list")
for _, bad in ipairs({ "", "{", '{"a"}', "[1,]x", '"abc', "[1] 2", ("["):rep(100) }) do
    eq((pcall(Json.decode, bad)), false, "bad json " .. bad:sub(1, 9))
end
eq(Json.decode(Json.encode({ text = 'dòng "một"\n\\', n = 3, on = false })).text, 'dòng "một"\n\\', "json round trip")

local function get(raw, proxy)
    answer = { raw = raw }
    Http.PROXY = proxy
    local body = {}
    local ok, code, headers = Http.request{ url = "http://100.64.0.10:8772/feed?name=a", method = "GET",
        headers = { Accept = "x" }, sink = function(c) if c then body[#body + 1] = c end return 1 end }
    return ok, code, table.concat(body), headers
end
local _, code, body, headers = get("HTTP/1.0 200 OK\r\nContent-Type: image/jpeg\r\nContent-Length: 5\r\n\r\nhello", "http://127.0.0.1:1056")
eq(code, 200, "http code")
eq(body, "hello", "http body")
eq(headers["content-type"], "image/jpeg", "http header")
eq(answer.port, "1056", "proxy port")
eq(answer.request:match("^[^\r]+"), "GET http://100.64.0.10:8772/feed?name=a HTTP/1.1", "proxy request line")
get("HTTP/1.1 200 OK\r\n\r\n")
eq(answer.request:match("^[^\r]+"), "GET /feed?name=a HTTP/1.1", "direct request line")
_, _, body = get("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2;x\r\nde\r\n0\r\n\r\n")
eq(body, "abcde", "chunked body")
eq((get("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nhello")), nil, "a cut body is an error")
eq((get("nonsense")), nil, "nonsense is an error")

local blocks = Epub.html_blocks([[<?xml version="1.0"?><!DOCTYPE html><html><head><title>no</title></head><body>
<h1>M&#7897;t</h1><p>Hai <b>ba</b>&nbsp;b&#x1ed1;n<br/>năm</p><ul><li><p>sáu</p></li></ul><blockquote><p>bảy</p></blockquote>
<pre>a
  b</pre><img src="../images/x%20y.jpg"/><script>no()</script><p>tám</p></body></html>]], "OPS/text/")
local flat = {}
for _, b in ipairs(blocks) do flat[#flat + 1] = b.kind .. "=" .. (b.text or b.src) end
eq(table.concat(flat, "|"), "title=Một|p=Hai ba bốn|p=năm|li=sáu|quote=bảy|code=a\n  b|image=OPS/images/x y.jpg|p=tám", "html blocks")

print(string.format("modules: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
