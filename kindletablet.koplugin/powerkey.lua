-- Ignores the power button while KOReader is open, for a Kindle with a worn button.
-- powerd drops button presses while preventScreenSaver is 1. It then drops the sleep
-- request of KOReader too, so the guard goes off just before KOReader asks to sleep.
-- The power chip still restarts the Kindle on a long press. Software cannot stop that.
local PowerKey = {}

local RETRY_SECONDS = 5

function PowerKey.install(Device, UIManager, PluginShare, logger)
    if PowerKey.enable or not Device:isKindle() then return end
    local powerd = Device:getPowerDevice()
    local lipc = powerd.lipc_handle
    if not lipc then return end

    local function set(on)
        local ok, err = pcall(lipc.set_int_property, lipc, "com.lab126.powerd", "preventScreenSaver", on and 1 or 0)
        if not ok then
            logger.warn("KindleTablet power button:", err)
            return
        end
        -- KOReader must not reset the sleep timer of powerd while the guard is on.
        PluginShare.keepalive = on
    end

    PowerKey.enable = function() set(true) end

    local toggle_suspend = powerd.toggleSuspend
    powerd.toggleSuspend = function(this, ...)
        set(false)
        -- If powerd dropped the request, the guard must come back.
        UIManager:scheduleIn(RETRY_SECONDS, function()
            if not Device.screen_saver_mode then set(true) end
        end)
        return toggle_suspend(this, ...)
    end

    local exit = Device.exit
    Device.exit = function(this, ...)
        set(false)
        return exit(this, ...)
    end

    set(true)
end

return PowerKey
