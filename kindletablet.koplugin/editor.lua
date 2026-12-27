-- Note editor: KOReader's full-screen InputDialog with the Vietnamese (Telex)
-- keyboard active. Closing always saves the text; an empty note is removed.
local Font = require("ui/font")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Kit = require("kit")
local Store = require("store")

local Editor = {}

-- note_id nil makes a new note. on_close runs once, after the data is saved
-- and the user's keyboard settings are restored, before the dialog closes.
function Editor.open(plugin, note_id, on_close)
    local data = plugin.data
    local existing = note_id and Store.find_note(data, note_id) or nil
    local before = existing and existing.text or ""
    local restore = Kit.vi_keyboard()
    local finished = false
    local dialog
    local function finish()
        if finished then return end
        finished = true
        local ok, err = pcall(function()
            local text = dialog:getInputText()
            if Store.clean_text(text) ~= before then
                Store.save_note(data, note_id, text, os.time())
                plugin:save()
            end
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
    UIManager:show(dialog, "full")
    dialog:onShowKeyboard()
end

return Editor
