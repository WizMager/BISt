-- Run from the repository root with Lua 5.1. Simulate the WoW frame API
-- to check row creation, delayed item loads, resizing and wheel movement.
local frames, pending, view = {}, {}, nil
local Frame = {}
local function noop() end
for method in ([[
    SetAllPoints SetFrameStrata EnableMouse SetAlpha SetClampedToScreen
    SetParent SetScale ClearAllPoints SetTexCoord SetVertexColor SetTextColor
    SetColorTexture SetJustifyH SetBackdrop SetBackdropColor SetBackdropBorderColor
    SetFromAlpha SetToAlpha SetDuration SetSmoothing Stop Play Enable Disable
    RegisterEvent SetToplevel SetMovable SetResizable SetResizeBounds
    AddMaskTexture RemoveMaskTexture EnableMouseWheel SetOrientation
    SetThumbTexture SetValueStep SetMinMaxValues SetValue SetObeyStepOnDrag
    StopMovingOrSizing SetAutoFocus SetMaxBytes SetCursorPosition SetWordWrap
]]):gmatch("%S+") do Frame[method] = noop end
function CreateFrame(kind, name, parent)
    local f = setmetatable({kind=kind, parent=parent, scripts={}, shown=true, points={}}, {__index=Frame})
    frames[#frames+1] = f
    return f
end
function Frame:RegisterForClicks(...) self.clicks=table.concat({...}, ",") end
function Frame:SetFocus() self.focused=true end
function Frame:ClearFocus() self.focused=false self:fire("OnEditFocusLost") end
function Frame:HighlightText(first,last) self.selected=first==nil and last==nil end
function Frame:SetScript(key, fn) self.scripts[key] = fn end
function Frame:HookScript(key, fn)
    local prev = self.scripts[key]
    self.scripts[key] = function(...)
        if prev then prev(...) end
        fn(...)
    end
end
function Frame:fire(key, ...) if self.scripts[key] then self.scripts[key](self, ...) end end
function Frame:SetClipsChildren(clip) if clip then view = self end end
function Frame:SetPoint(key, parent, edge, x, y) self.points[key] = {x=x, y=y} end
function Frame:SetFont(path, size, flags) assert(path and size and flags == "") end
function Frame:SetText(text) self.text = assert(text) end
function Frame:SetTexture(value) self.texture = value end
function Frame:IsShown() return self.shown end
function Frame:SetEnabled(value) self.enabled = value end
function Frame:Hide() self.shown = false self:fire("OnHide") end
function Frame:Show() self.shown = true self:fire("OnShow") end
function Frame:GetFrameLevel() return 1 end
function Frame:SetFrameLevel() end
function Frame:SetWidth(w) self.w = w end
function Frame:SetHeight(h) self.h = h end
function Frame:SetSize(w, h) self.w, self.h = w, h end
function Frame:GetWidth() return self.w or 440 end
function Frame:GetHeight() return self.h or 400 end
function Frame:CreateFontString() return CreateFrame("text") end
function Frame:CreateTexture() return CreateFrame("texture") end
function Frame:CreateMaskTexture() return CreateFrame("mask") end
function Frame:CreateAnimationGroup() return CreateFrame("group") end
Frame.CreateAnimation = Frame.CreateAnimationGroup

UIParent, SlashCmdList, UISpecialFrames = CreateFrame("Frame"), {}, {}
tinsert = table.insert
function GetLocale() return "ruRU" end
function UnitFactionGroup() return "Alliance" end
function geterrorhandler() return error end
Item, Spell = {}, {}
function Item:CreateFromItemID(id)
    return {
        GetItemID = function() return id end,
        ContinueOnItemLoad = function(_, cb) pending[#pending+1] = cb end,
        GetItemLink = function() return "item:" .. id end,
        GetItemIcon = function() return id end,
    }
end
function Spell:CreateFromSpellID(id)
    return {GetSpellID=function() return id end, ContinueOnSpellLoad=function(_, cb) cb() end}
end

dofile("BISt/BISt_classes.lua")
for line in io.lines("BISt/BISt.toc") do
    local code = line:match("^Locales\\(%a+)%.lua")
    if code then dofile("BISt/Locales/" .. code .. ".lua") end
end
for _,file in ipairs({"Localization","Themes","Widgets","Db","Config","LiveLists","JsonImport","GuildSync","Bislist","Settings"}) do
    dofile("BISt/" .. file .. ".lua")
end
local addon = BIStAddon
addon.playerClassName, addon.playerSpecs = "Mage", {Arcane=true}
function addon:refreshVisibleTooltip() end
BISt_char_equipment, BIStDB = {}, {}
BIStCharDB = {class_index=3, spec_index=1, data_source="wowtbc", setChoices={["wowtbc|Mage|Arcane"]="T1"}}
local rows = {}
for i,slot in ipairs({"Head","Neck","Shoulder","Back","Chest","Wrist","Hands","Waist",
    "Legs","Feet","Finger","Trinket","Weapon","Off hand","Ranged"}) do
    local ids = {}
    for j=1,10 do ids[j] = i * 100 + j end
    rows[i] = slot .. ":" .. table.concat(ids, ",") .. ":"
end
BIStGuildLists = {["wowtbc|Mage|Arcane|Sets"]="2026-12-15 07:54 UTC|5431=" .. table.concat(rows,";")}
BIStGuildLists["wh|Mage|Arcane|Sets"]=BIStGuildLists["wowtbc|Mage|Arcane|Sets"]:gsub("Head:101,", "Head:278457,")
addon:initDb()
addon:initConfig()
addon:initBislists()
addon:loadFreshLists()
addon:createMainFrame()
local function checkGrid()
    for i=#pending,1,-1 do pending[i]() end
    pending = {}
    local n = 0
    for _,button in ipairs(frames) do
        if button.shown and button.itemID then
            assert(button.tex.texture == button.itemID)
            n = n + 1
        end
    end
    assert(n == 90 and view.content:GetHeight() == 945)
end
checkGrid()
for _,option in ipairs(addon:languageOptions()) do addon:setLanguage(option.value) end
checkGrid()
local function offset() return view.content.points.TOPLEFT.y end
assert(offset() == 0)
view:fire("OnMouseWheel", -1)
assert(offset() == 40)
view:fire("OnMouseWheel", -100)
assert(offset() == 545)
view:SetHeight(700)
view:fire("OnSizeChanged")
assert(offset() == 245)
addon:changeDataSource("wh")
addon:changeDataSource("wowtbc")
assert(offset() == 0)
checkGrid()
print("Verified T1 grid, locale switching, scroll bounds and delayed icons")

-- Escape hides a UISpecialFrames entry directly, bypassing closeMainFrame.
local main, W = addon:getMainFrame(), addon.Widgets
assert(UISpecialFrames[1] == "BIStMainFrame")

-- One reusable copy field for both sources. A recycled button must never
-- use the previous item while the new icon is loading.
local firstItem, firstSlider, ref, box
GameTooltip={Hide=noop}
function SetItemRef(link, _, button)
    assert(button=="LeftButton")
    ref=link
end
for _,widget in ipairs(frames) do
    if widget.itemID==101 and widget.shown then firstItem=widget end
    if widget.kind=="Slider" and widget.shown and not firstSlider then firstSlider=widget end
end
assert(firstItem.clicks=="LeftButtonUp,RightButtonUp")
firstItem:fire("OnClick","LeftButton")
assert(ref=="item:101")
local function checkLink(path)
    local count=#frames
    firstItem:fire("OnClick","RightButton")
    if not box then
        for i=count+1,#frames do
            if frames[i].kind=="EditBox" then box=frames[i] end
        end
    else assert(#frames==count) end
    assert(box and box.focused and box.selected and box.parent.parent:IsShown())
    assert(box.text=="https://www.wowhead.com/forever/"..path,box.text)
    assert(ref=="item:101")
end
addon:setLanguage("ruRU")
checkGrid()
checkLink("ru/item=101")
box:fire("OnEscapePressed")
assert(main:IsShown() and not box.parent.parent:IsShown() and not box.focused)
firstSlider:fire("OnValueChanged",4)
checkLink("ru/item=105")
box:fire("OnEnterPressed")
addon:changeDataSource("wh")
checkGrid()
checkLink("ru/item=278457")
box:SetText("changed")
box:fire("OnMouseUp")
assert(box.selected and box.text=="https://www.wowhead.com/forever/ru/item=278457")
main:Hide()
assert(not box.parent.parent:IsShown() and not box.focused)
addon:createMainFrame()
addon:setLanguage("enUS")
checkGrid()
checkLink("item=278457")
box.parent.parent:fire("OnMouseDown")
assert(not box.parent.parent:IsShown() and not box.focused)
firstItem:fire("OnClick","LeftButton")
assert(ref=="item:278457")
addon:changeDataSource("wowtbc")
addon:setLanguage("auto")
checkGrid()
print("Verified WoW and Wowhead clicks, sources, slider reuse, language, selection and dismissal")

local function checkEscape(first, expected)
    local count = 0
    for i = first, #frames do
        local dd = frames[i]
        if dd.SetOptions then
            count = count + 1
            dd:fire("OnClick")
            assert(W._list:IsShown() and W._closer:IsShown())
            main:Hide()
            assert(not W._list:IsShown(), "dropdown survived Escape")
            assert(not W._closer:IsShown(), "click catcher survived Escape")
            addon:createMainFrame()
            dd:fire("OnClick")
            assert(W._list:IsShown(), "dropdown did not reopen on first click")
            W._closer:fire("OnClick")
            assert(not W._list:IsShown() and not W._closer:IsShown())
        end
    end
    assert(count == expected)
end
checkEscape(1, 3)
local firstSetting = #frames + 1
addon:openSettings()
checkEscape(firstSetting, 2)
addon:closeSettings()
checkGrid()
print("Verified Escape and reopening for all five dropdowns")
local syncButton
for _, widget in ipairs(frames) do
    if widget.label and widget.label.text == addon.L.SyncNow then syncButton = widget end
end
assert(syncButton and syncButton.enabled ~= false and not addon:syncRunning())
local requested = false
function addon:requestGuildSync() requested = true end
syncButton:fire("OnClick")
assert(requested)
local firstHelp = #frames+1
addon:openUpdateHelp(main)
for i=firstHelp,#frames do
    assert(frames[i].kind ~= "Button" or not frames[i].label)
end
main:Hide()
addon:createMainFrame()
print("Verified update help and manual guild sync button")
addon:openSettings()
addon:closeSettings()
local chosen, accepted
function addon:selectSyncPeer(p) chosen=p end
function addon:answerSync(ok) accepted=ok end
local players={mode="search", list={},channels="Guild + WoW"}
for i=1,7 do
    players.list[i]={name="Player"..i, channel="Guild", version="2.6.0", first="2026-12-17",last="2026-12-17"}
end
local index=#frames+1
addon:drawSync(players,"Searching")
local function findButton(label)
    for i=index,#frames do
        local f=frames[i]
        if f.kind=="Button" and f.label and f.label.text==label then return f end
    end
    error(label)
end
local request=findButton(addon.L.SyncRequest)
request:fire("OnClick")
assert(chosen==players.list[1])
findButton(">"):fire("OnClick")
request:fire("OnClick")
assert(chosen==players.list[6])
players.mode="waiting"
addon:drawSync(players,"Waiting")
assert(request.enabled==false)
addon:drawSync(nil,"")
assert(not frames[index]:IsShown())
main:Hide()
addon:drawSync({mode="invite",peer=players.list[2]},"")
findButton(addon.L.SyncYes):fire("OnClick")
assert(accepted)
findButton(addon.L.SyncNo):fire("OnClick")
assert(accepted==false)
addon:drawSync(nil,"")
print("Verified player selection, pagination, pending state and confirmation with closed main window")
