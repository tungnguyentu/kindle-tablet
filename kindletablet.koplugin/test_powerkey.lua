-- Plain luajit tests for the power button guard: luajit test_powerkey.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
local passed = 0
local function eq(a, b, name)
    if a ~= b then error(string.format("FAIL: %s (got %s, want %s)", name, tostring(a), tostring(b))) end
    passed = passed + 1
end

local function setup(kindle)
    local log, tasks = {}, {}
    local powerd = {
        lipc_handle = { set_int_property = function(_, _, key, value) log[#log + 1] = key .. "=" .. value end },
        toggleSuspend = function() log[#log + 1] = "sleep" end,
    }
    local device = {
        isKindle = function() return kindle end,
        getPowerDevice = function() return powerd end,
        exit = function() log[#log + 1] = "exit" end,
    }
    local ui = { scheduleIn = function(_, _, task) tasks[#tasks + 1] = task end }
    local share = {}
    local guard = dofile(dir .. "/powerkey.lua")
    guard.install(device, ui, share, { warn = error })
    return { log = log, tasks = tasks, powerd = powerd, device = device, ui = ui, share = share, guard = guard }
end
local function text(t) return table.concat(t.log, " ") end

local t = setup(true)
eq(text(t), "preventScreenSaver=1", "guard is on after install")
eq(t.share.keepalive, true, "KOReader leaves the powerd timer alone")
t.guard.install(t.device, t.ui, t.share, {})
eq(text(t), "preventScreenSaver=1", "a second install changes nothing")

t.powerd:toggleSuspend()
eq(text(t), "preventScreenSaver=1 preventScreenSaver=0 sleep", "guard goes off before sleep")
t.device.screen_saver_mode = true
t.tasks[1]()
eq(t.share.keepalive, false, "guard stays off during sleep")
t.guard.enable()
eq(t.share.keepalive, true, "guard is on after wake up")

t.device.screen_saver_mode = false
t.powerd:toggleSuspend()
t.tasks[2]()
eq(t.share.keepalive, true, "guard comes back if the Kindle did not sleep")

t.device:exit()
eq(t.log[#t.log - 1] .. " " .. t.log[#t.log], "preventScreenSaver=0 exit", "guard goes off before exit")
eq(text(setup(false)), "", "other devices are left alone")
print(passed .. " passed, 0 failed")
