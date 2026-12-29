-- Books on the Kindle: scan the documents folder, read sidecars for visible
-- rows, and find the last book that was read. Shared by Home and Books.
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local lfs = require("libs/libkoreader-lfs")

local Store = require("store")

local Library = {}
local SCAN_DEPTH = 4

local function is_dir(path)
    local ok, mode = pcall(lfs.attributes, path, "mode")
    return ok and mode == "directory"
end

local function real_dir(path)
    if type(path) ~= "string" or path == "" then return nil end
    local ok, ffiUtil = pcall(require, "ffi/util")
    if ok and ffiUtil and ffiUtil.realpath then
        local real = ffiUtil.realpath(path)
        if real then return real end
    end
    return path
end

local function documents_dir()
    local home
    if G_reader_settings then
        local ok, value = pcall(G_reader_settings.readSetting, G_reader_settings, "home_dir")
        if ok and type(value) == "string" and value ~= "" then home = value end
    end
    if home and is_dir(home) then return real_dir(home) end
    if is_dir("/mnt/us/documents") then return real_dir("/mnt/us/documents") end
    local ok, filemanagerutil = pcall(require, "apps/filemanager/filemanagerutil")
    local dir = ok and filemanagerutil.getDefaultDir and filemanagerutil.getDefaultDir() or nil
    if type(dir) ~= "string" or dir == "" then dir = Device.home_dir or "." end
    return real_dir(dir) or dir
end

local function scan_dir(dir, depth, out)
    if depth > SCAN_DEPTH then return end
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok or not iter then return end
    for name in iter, state do
        if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." then
            local path = dir .. "/" .. name
            local aok, mode = pcall(lfs.attributes, path, "mode")
            if aok and mode == "directory" then
                if depth < SCAN_DEPTH and name:sub(-4):lower() ~= ".sdr" then
                    scan_dir(path, depth + 1, out)
                end
            elseif aok and mode == "file" then
                local pok, has = pcall(DocumentRegistry.hasProvider, DocumentRegistry, path)
                if Store.book_file_ok(name, pok and has and true or false) then
                    out[#out + 1] = path
                end
            end
        end
    end
end

local function history_paths()
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok or type(ReadHistory) ~= "table" then return {} end
    pcall(function() ReadHistory:reload() end)
    local paths = {}
    for _, item in ipairs(ReadHistory.hist or {}) do
        if type(item) == "table" and type(item.file) == "string" then
            paths[#paths + 1] = item.file
        end
    end
    return paths
end

-- All books in history order, then by title.
function Library.list()
    local paths = {}
    local root = documents_dir()
    if root then scan_dir(root, 0, paths) end
    local entries = {}
    for _, path in ipairs(paths) do
        entries[#entries + 1] = {
            path = path,
            title = Store.book_title(path),
            type = Store.book_type(path),
        }
    end
    return Store.book_order(entries, history_paths())
end

local function doc_info(path)
    local ok, info = pcall(function()
        if not DocSettings:hasSidecarFile(path) then return nil end
        local settings = DocSettings:open(path)
        return {
            props = settings:readSetting("doc_props"),
            percent = settings:readSetting("percent_finished"),
        }
    end)
    if ok and type(info) == "table" then return info end
    return nil
end
Library.info = doc_info

function Library.can_open(path)
    local ok, mode = pcall(lfs.attributes, path, "mode")
    if not ok or mode ~= "file" then return false end
    local pok, has = pcall(DocumentRegistry.hasProvider, DocumentRegistry, path)
    return pok and has and true or false
end

-- The most recent history entry that still exists, and its sidecar info.
-- Home calls this on every build, so it must not scan the documents folder.
function Library.last_book()
    for _, path in ipairs(history_paths()) do
        if Store.book_name_ok(Store.book_basename(path)) and Library.can_open(path) then
            return { path = path }, doc_info(path)
        end
    end
    return nil
end

return Library
