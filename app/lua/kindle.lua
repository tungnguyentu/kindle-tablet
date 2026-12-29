-- The Kindle itself: battery, light, Wi-Fi, sleep, Tailscale and SSH. On the PC every value is invented.
local kt = require("kt")
local Ui = require("ui")

local Kindle = { asleep = false }

local function sh(command)
    if kt.sim then print("sh " .. command) io.stdout:flush() return true end
    return os.execute(command) == 0
end
local function first_line(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local line = f:read("*l")
    f:close()
    return line
end
local function output(command)
    if kt.sim then return nil end
    local p = io.popen(command .. " 2>/dev/null", "r")
    local line = p and p:read("*l")
    if p then p:close() end
    return line
end

function Kindle.battery() return kt.sim and 80 or tonumber(first_line("/sys/class/power_supply/bd71827_bat/capacity")) end
function Kindle.wifi() return kt.sim or first_line("/sys/class/net/wlan0/carrier") == "1" end

function Kindle.set_int(service, key, value)
    return sh(string.format("lipc-set-prop -i %s %s %d", service, key, value))
end

function Kindle.light() return kt.sim and (Kindle.sim_light or 10) or tonumber(output("lipc-get-prop com.lab126.powerd flIntensity")) or 0 end
function Kindle.set_light(value)
    value = math.max(0, math.min(24, value))
    Kindle.sim_light = value
    Kindle.set_int("com.lab126.powerd", "flIntensity", value)
end

-- tailscale.sh and ssh.sh are next to start.sh. They answer "status" with exit code 0 when running.
function Kindle.running(name) return not kt.sim and os.execute("sh ./" .. name .. ".sh status") == 0 end
function Kindle.service(name, on) return sh(string.format("sh ./%s.sh %s >>app.log 2>&1", name, on and "start" or "stop")) end

function Kindle.menu(on_change)
    local dialog
    local function again() on_change() Kindle.menu(on_change) end
    local function row(label, name)
        local on = Kindle.running(name)
        return { { text = label .. (on and ": đang bật" or ": đang tắt"), callback = function()
            Ui.UIManager:close(dialog)
            Kindle.service(name, not on)
            again()
        end } }
    end
    local light = Kindle.light()
    local function dim(step)
        return function() Ui.UIManager:close(dialog) Kindle.set_light(light + step) again() end
    end
    local wifi = Kindle.wifi()
    dialog = Ui.ButtonDialog:new{ title = "Đèn màn hình: " .. light, buttons = {
        { { text = "Tối hơn", callback = dim(-3) }, { text = "Sáng hơn", callback = dim(3) } },
        { { text = wifi and "Tắt Wi-Fi" or "Bật Wi-Fi", callback = function()
            Ui.UIManager:close(dialog)
            Kindle.set_int("com.lab126.cmd", "wirelessEnable", wifi and 0 or 1)
            on_change()
        end } },
        row("Tailscale", "tailscale"),
        row("SSH để cài bản mới", "ssh"),
        { { text = "Đóng", callback = function() Ui.UIManager:close(dialog) end } },
    } }
    Ui.UIManager:show(dialog)
end

return Kindle
