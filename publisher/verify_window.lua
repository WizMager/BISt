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
function Frame:RegisterEvent(event)
    self.events = self.events or {}
    self.events[event] = true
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
local function findButton(label,first)
    for i=first or index,#frames do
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

-- Exercise the real hover hooks, using deliberately different source ranks.
local shift=false
function IsShiftKeyDown() return shift end
function Frame:IsForbidden() return false end
function Frame:GetScale() return 1 end
function Frame:GetEffectiveScale() return 1 end
function Frame:GetBottom() return self.bottom or 800 end
function Frame:GetLeft() return 500 end
function Frame:GetRight() return 830 end
function Frame:GetFrameStrata() return "TOOLTIP" end
function Frame:GetUnboundedStringWidth() return #self.text*6 end
function Frame:GetItem() return "Item", self.link end
function Frame:SetTextColor(r,g,b) self.r,self.g,self.b=r,g,b end
GameTooltip,ItemRefTooltip=CreateFrame("GameTooltip"),CreateFrame("GameTooltip")
dofile("BISt/BISt.lua")
addon:initBISt()

-- Exercise the inventory watcher without waiting for a bag change at login.
dofile("BISt/Core.lua")
local bags, equipped = {[0]={101},[4]={102},[5]={103}}, {[1]=101}
NUM_BAG_SLOTS=4
C_Container={
    GetContainerNumSlots=function(bag) return #(bags[bag] or {}) end,
    GetContainerItemID=function(bag,slot) return bags[bag][slot] end,
}
function GetInventoryItemID(unit,slot)
    assert(unit=="player")
    return equipped[slot]
end
addon:initEquipmentWatcher()
local watcher=frames[#frames]
local function scan(event)
    if event then
        assert(watcher.events[event])
        watcher:fire("OnEvent",event)
    end
    assert(watcher:IsShown())
    watcher:fire("OnUpdate")
    assert(not watcher:IsShown())
end
scan()
assert(BISt_char_equipment[101]==2 and BISt_char_equipment[102]==1 and not BISt_char_equipment[103])
addon:createMainFrame()
checkGrid()
assert(firstItem.itemID==101 and firstItem.check:IsShown())
for _,f in ipairs(frames) do
    if f.itemID and f:IsShown() then
        assert(f.check:IsShown()==(f.itemID==101 or f.itemID==102))
    end
end
GameTooltip.link="item:101"
GameTooltip:fire("OnTooltipSetItem")
local function hasLine(text)
    for _,f in ipairs(frames) do
        if f.lines and f:IsShown() then
            for _,cells in ipairs(f.lines) do
                if cells[1]:IsShown() and cells[1].text==text then return true end
            end
        end
    end
end
assert(hasLine(addon.L.Equipped))
equipped[1]=nil
scan("PLAYER_EQUIPMENT_CHANGED")
assert(firstItem.check:IsShown() and hasLine(addon.L.InBag))
bags[0]={}
scan("BAG_UPDATE")
assert(not firstItem.check:IsShown() and not hasLine(addon.L.InBag))
GameTooltip:fire("OnHide")
bags[0]={105}
scan("BAG_UPDATE")
firstSlider:fire("OnValueChanged",4)
assert(firstItem.itemID==105 and firstItem.check:IsShown())
bags[0]={}
scan("BAG_UPDATE")
checkGrid()
assert(firstItem.itemID==105 and not firstItem.check:IsShown())
equipped[18]=105
scan("PLAYER_EQUIPMENT_CHANGED")
assert(firstItem.itemID==105 and firstItem.check:IsShown() and #pending==0)
main:Hide()
equipped[18],bags[4]=nil,{}
scan("PLAYER_ENTERING_WORLD")
addon:createMainFrame()
checkGrid()
assert(firstItem.itemID==101 and not firstItem.check:IsShown())
main:Hide()
print("Verified login, equipped and bag checks, tooltip changes, delayed loads and slider position")

local function sets(names)
    local result={}
    for i,entry in ipairs(names) do
        local hex=entry[1]:gsub(".",function(c) return string.format("%02x",c:byte()) end)
        local data=table.concat(rows,";"):gsub("^Head:[^:]+:", "Head:"..entry[2]..":")
        if entry[3] then data=data:gsub("Weapon:[^:]+:",entry[3]) end
        result[i]=hex.."="..data
    end
    return "2026-12-16 07:54 UTC|"..table.concat(result,"/")
end
BIStGuildLists={
    ["wh|Mage|Arcane|Sets"]=sets({{"Raid BiS","31,32,33","Weapon:40:"},
        {"Pre-Raid BiS","34,35"},{"Budget Pre-Raid","36"}}),
    ["wowtbc|Mage|Arcane|Sets"]=sets({{"T1","32,30,31","Weapon 2H:41,40:"},
        {"Pre Raid","35,34"},{"Pre Raid (Realistic)","35,36"},{"Level 50","31"}}),
    ["wh|Priest|Holy|Sets"]=sets({{"Raid Best in Slot","32,31"}}),
    ["wh|Warrior|Protection|Sets"]=sets({{"Balanced","31,39"},{"Offensive","39,38,31"},{"Defensive","39,31"}}),
}
addon:loadFreshLists()
local char=addon.db.char
char.setChoices["wh|Warrior|Protection"]="Defensive"
char.filter_mode="none"
char.highlight_mode="class"
char.show_tooltips=true
local function phase(src,choice)
    char.data_source=src
    char.setChoices[src.."|Mage|Arcane"]=choice
    addon:selectDataset()
    addon:refreshVisibleTooltip()
end
local function hover(tip,id)
    tip.link="item:"..id
    tip:fire("OnTooltipSetItem")
    for _,f in ipairs(frames) do if f.lines then return f end end
end
local function ranks(tip,n,wh,tbc)
    local cells=tip.lines[n]
    assert(tip:IsShown() and cells[1]:IsShown() and cells[2]:IsShown() and cells[3]:IsShown())
    assert(cells[2].text==wh and cells[3].text==tbc,cells[2].text.."/"..cells[3].text)
    assert(cells[2].points.TOP.x<cells[3].points.TOP.x)
end
phase("wowtbc","T1")
local tip=hover(GameTooltip,31)
ranks(tip,1,"Wowhead","wowtbc.gg")
ranks(tip,3,"1","3")
ranks(tip,5,"2","-")
local function setShift(pressed,key)
    shift=pressed
    tip:fire("OnEvent","MODIFIER_STATE_CHANGED",key or "LSHIFT",pressed and 1 or 0)
end
local function green(rank) return "|cff55f580"..rank.."|r" end
local function star(rank) return rank.."|cffffcc55*|r" end
ranks(tip,7,star(1),"-")
assert(tip.lines[8][1].text:find(addon.L.ShiftSets,1,true))
local closedHeight=tip:GetHeight()
UIParent:SetWidth(1920)
GameTooltip.bottom=closedHeight+4
setShift(true)
assert(tip.points.TOPLEFT.x==3)
assert(tip:GetHeight()>closedHeight)
ranks(tip,7,"1","-")
for i,name in ipairs({"Balanced","Offensive","Defensive"}) do
    local cells=tip.lines[7+i]
    assert(cells[1].text==name and cells[1]:IsShown() and not cells[3]:IsShown())
end
assert(tip.lines[8][2].text==green(1) and tip.lines[9][2].text=="3" and tip.lines[10][2].text=="2")
setShift(false)
assert(tip:GetHeight()==closedHeight and not tip.lines[9][1]:IsShown())
assert(tip.points.TOPLEFT.x==0 and not tip.lines[9].branch:IsShown())
GameTooltip.bottom=nil
ranks(tip,7,star(1),"-")
char.class_index,char.spec_index=9,3
char.data_source="wh"
addon:selectDataset()
addon:refreshVisibleTooltip()
ranks(tip,7,star(2),"-")
setShift(true,"RSHIFT")
ranks(tip,7,"2","-")
assert(tip.lines[8][2].text==green(1))
hover(ItemRefTooltip,38)
ranks(tip,3,"2","-")
assert(tip.lines[4][2].text=="-" and tip.lines[5][2].text==green(2) and tip.lines[6][2].text=="-")
setShift(false,"RSHIFT")
ranks(tip,3,star(2),"-")
ItemRefTooltip:Hide()
setShift(true)
assert(not tip:IsShown())
char.class_index,char.spec_index=3,1
phase("wowtbc","T1")
hover(GameTooltip,31)
assert(tip.lines[8][1].text=="Balanced" and tip.lines[8][1]:IsShown())
setShift(false)
print("Verified Shift hover, collapsed best rank, selected set, missing ranks and right Shift")
local compare=findButton(addon.L.CompareSources,firstSetting)
assert(compare.checked and char.compare_sources)
local right=tip.lines[1][3].points.TOP.x
local function single(n,col,text)
    local cells=tip.lines[n]
    assert(tip:IsShown() and cells[1]:IsShown() and cells[col]:IsShown())
    assert(cells[col].text==text and cells[col].points.TOP.x==right)
    assert(not cells[5-col]:IsShown())
end
setShift(true)
compare:fire("OnClick")
assert(not char.compare_sources and not compare.checked)
single(1,3,"wowtbc.gg")
single(3,3,"3")
assert(not tip.lines[4][1]:IsShown() and not tip.lines[8].branch:IsShown())
hover(GameTooltip,33)
assert(not tip:IsShown())
phase("wh","Raid BiS")
single(1,2,"Wowhead")
single(3,2,"3")
hover(GameTooltip,31)
single(3,2,"1")
single(8,2,green(1))
setShift(false)
single(7,2,star(1))
hover(GameTooltip,30)
assert(not tip:IsShown())
compare:fire("OnClick")
ranks(tip,3,"-","2")
phase("wowtbc","T1")
hover(GameTooltip,31)
ranks(tip,3,"1","3")
print("Verified live comparison checkbox, single-source headers, ranks, hidden items and Shift")
assert(tip.lines[3][1].g==0.964)
char.filter_mode="class"
addon:refreshVisibleTooltip()
assert(not tip.lines[4][1]:IsShown())
phase("wh","Raid BiS")
ranks(tip,3,"1","3")
ranks(hover(GameTooltip,30),3,"-","2")
ranks(hover(GameTooltip,33),3,"3","-")
ranks(hover(GameTooltip,40),3,"1","2")
assert(not tip.lines[4][1]:IsShown())
phase("wh","Pre-Raid BiS")
assert(not tip:IsShown())
ranks(hover(ItemRefTooltip,34),3,"1","2")
phase("wowtbc","Pre Raid (Realistic)")
ranks(hover(ItemRefTooltip,36),3,"1","2")
phase("wowtbc","Level 50")
ranks(hover(GameTooltip,31),3,"-","1")
char.show_tooltips=false
addon:refreshVisibleTooltip()
assert(not tip:IsShown())
print("Verified two-column raid, pre-raid and budget ranks, slot merging, filters and missing items")

compare:fire("OnClick")
addon:initDb()
assert(addon.db.char==char and char.compare_sources==false)
BIStCharDB={class_index=3,spec_index=1,data_source="wh",setChoices={}}
addon:initDb()
assert(addon.db.char.compare_sources==true and char.compare_sources==false)
print("Verified per-character comparison preference and default")
