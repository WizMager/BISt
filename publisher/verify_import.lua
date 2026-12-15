-- From the repository root after build.py: lua5.1 publisher/verify_import.lua
date, GetServerTime = os.date, os.time
BIStDB = {}
dofile("BISt/BISt_classes.lua")
dofile("BISt/Config.lua")
dofile("BISt/lib/BIStInflate.lua")
dofile("BISt/LiveLists.lua")
dofile("BISt/JsonImport.lua")
local addon = BIStAddon
addon.db = {char={data_source="wh", class_index=1, spec_index=1, setChoices={}}}
addon.reloadData = addon.selectDataset
function addon:refreshVisibleTooltip() end
addon:loadFreshLists()

local function read(path)
    local file = assert(io.open(path, "rb"))
    local contents = file:read("*a")
    file:close()
    return contents
end

local text = read("lists/bist-all.txt")
assert(text:sub(1,8) == "!BISt:3!")
assert(not addon:importJSON(text:sub(1,-10)))
assert(not addon.inflateImport(text:sub(9), 1024))
assert(not next(BIStDB.downloadedLists))

local job = coroutine.create(function() return addon:importJSON(text, coroutine.yield) end)
repeat
    assert(not next(BIStDB.downloadedLists), "A partial import became visible")
    local resumed, ok, message = coroutine.resume(job)
    assert(resumed, ok)
    if coroutine.status(job) == "dead" then assert(ok, message) end
until coroutine.status(job) == "dead"

dofile("lists/AutoData.lua")
dofile("BISt/GuildData.lua")
for _, cls in ipairs(BISt_classes) do
    for _, spec in ipairs(cls.specs) do
        for _, source in ipairs({"wh", "wowtbc"}) do
            local key = table.concat({source, cls.name, spec, "Sets"}, "|")
            local imported = assert(BIStDB.downloadedLists[key], key)
            assert(imported == BIStAuto[key] and imported == BIStGuildLists[key], key)
        end
    end
end
assert(addon:importJSON(read("lists/bist-all-v3.json")))
for key, payload in pairs(BIStDB.downloadedLists) do assert(payload == BIStAuto[key], key) end
print("Verified import string, JSON, AutoData.lua and GuildData.lua")
