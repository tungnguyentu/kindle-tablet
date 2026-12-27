-- Note editor: KOReader's full-screen InputDialog with the Vietnamese (Telex)
-- keyboard active. Closing always saves the text; an empty note is removed.
-- Suspend and closing KOReader save the open note without closing the editor.
local Font = require("ui/font")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Kit = require("kit")
local Store = require("store")

local Editor = {}
local active = nil

-- Called on suspend and when KOReader closes; keeps the editor open.
function Editor.save_open()
    if not active then return end
    local ok, err = pcall(active.save)
    if not ok then logger.err("KindleTablet editor save:", err) end
end

-- note_id nil makes a new note. on_close runs once, after the data is saved
-- and the user's keyboard settings are restored, before the dialog closes.
function Editor.open(plugin, note_id, on_close)
    local data = plugin.data
    local existing = note_id and Store.find_note(data, note_id) or nil
    local before = existing and existing.text or ""
    local restore = Kit.vi_keyboard()
    local finished = false
    local dialog
    local function save_only()
        if finished then return end
        local ok, err = pcall(function()
            local text = dialog:getInputText()
            local clean = Store.clean_text(text)
            if clean ~= before then
                local saved = Store.save_note(data, note_id, text, os.time())
                if saved then note_id = saved.id end
                before = clean
                plugin:save()
            end
        end)
        if not ok then logger.err("KindleTablet editor save:", err) end
    end
    local function finish()
        if finished then return end
        save_only()
        finished = true
        if active and active.dialog == dialog then active = nil end
        local ok, err = pcall(function()
            if on_close then on_close() end
        end)
        if not ok then logger.err("KindleTablet editor:", err) end
        restore()
    end

    dialog = InputDialog:new{
        title = "Ghi chú",
        input = before,
        fullscreen = true,
        condensed = true,
        allow_newline = true,
        cursor_at_end = existing == nil,
        input_face = Font:getFace("cfont", 24),
        title_bar_left_icon = "home",
        title_bar_left_icon_tap_callback = function()
            UIManager:close(dialog)
        end,
        buttons = {},
    }
    local base_close = dialog.onCloseWidget
    dialog.onCloseWidget = function(d)
        finish()
        return base_close(d)
    end
    local base_flush = dialog.onFlushSettings
    dialog.onFlushSettings = function(d)
        save_only()
        if base_flush then return base_flush(d) end
    end
    dialog.onSuspend = function()
        save_only()
    end
    active = { dialog = dialog, save = save_only }
    UIManager:show(dialog, "full")
    dialog:onShowKeyboard()
end

return Editor
