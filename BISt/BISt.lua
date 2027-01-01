local L = BIStAddon.L
-- Item tooltip enrichment. BiS data is shown in a separate box attached to the
-- bottom of the item tooltip (like the old LibExtraTip "extra tip"), driven by
-- the client's native tooltip system (TooltipDataProcessor on the 11.x-era
-- engine, e.g. WoW Forever 5.5.4) with a legacy OnTooltipSetItem fallback.
-- No external tooltip library.

local extraTip                      -- our attached tooltip frame (created lazily)
local anchorHost                    -- the tooltip we're currently attached to
local shownItemId                   -- item id currently displayed in the box

local CLASS_FILE = {
    ["Druid"] = "DRUID", ["Hunter"] = "HUNTER", ["Mage"] = "MAGE",
    ["Paladin"] = "PALADIN", ["Priest"] = "PRIEST", ["Rogue"] = "ROGUE",
    ["Shaman"] = "SHAMAN", ["Warlock"] = "WARLOCK", ["Warrior"] = "WARRIOR",
    ["Death knight"] = "DEATHKNIGHT", ["Monk"] = "MONK",
}

local function classColor(class_name)
    local file = CLASS_FILE[class_name]
    if file and GetClassColor then
        local r, g, b = GetClassColor(file)
        if r then return r, g, b end
    end
    return 1, 0.8, 0
end

local function passesFilter(class_name)
    return BIStAddon.db.char.filter_mode ~= "class" or class_name == BIStAddon.playerClassName
end

-- Match the selected tier across sites without changing either dropdown.
-- Keep unrecognized tabs distinct: e.g. level gear has no raid counterpart.
local function family(option)
    local group = option.group or option.value
    if group == "Raid" then return "T1" end
    if group == "Budget" or group == "P1" then return group end
    local name = group:lower():gsub("%-", " ")
    if name:find("realistic") or name:find("low effort") or name=="more approachable" then return "Budget" end
    if name:find("pre raid") or name:find("pre bis") then return "P1" end
    local tier = name:match("^tier (%d+)") or name:match("^phase (%d+)") or name:match("^t(%d+)$")
    if tier then return "T"..tier end
    if name:find("raid bis") or name:find("best in slot") or name:find("bis")
        or name=="balanced" or name=="offensive" or name=="defensive"
        or name=="defensive/balanced" or name:find(" offensive$")
        or name=="full melee" or name=="melee weaving" or name=="demonheart set" then
        return "T1"
    end
    return group
end

-- Keep each site's tab order. Index references are shared across hovers,
-- while item-specific ranks only live as long as the visible tooltip.
local sources = {"wh", "wowtbc"}
local function comparisonIndexes(addon)
    local selected, char = addon.selectedOption, addon.db.char
    local phase = family(selected)
    local result, specs = {}, {}
    for _, source in ipairs(sources) do
        local data = addon.datasets[source]
        local groups = {}
        for _, cls in ipairs(BISt_classes) do
            for _, spec in ipairs(cls.specs) do
                local key = cls.name.."|"..spec
                local options = data.catalogs[key]
                if not options and (phase=="Budget" or phase=="P1") then
                    options={{value=phase}}
                end
                for _, opt in ipairs(options or {}) do
                    local index = data.items[opt.group or opt.value]
                    if index and family(opt)==phase then
                        if not groups[index] then
                            groups[index]={source=source, items=index, specs={}}
                            result[#result+1]=groups[index]
                        end
                        local variants = specs[key] or {wh={}, wowtbc={}}
                        specs[key]=variants
                        local list=variants[source]
                        list[#list+1]=opt
                        if opt==selected and source==char.data_source and char.setChoices[source.."|"..key]==opt.value then
                            list.selected=opt
                        end
                        groups[index].specs[key]={variants=variants, option=opt}
                    end
                end
            end
        end
    end
    return result
end

local function collectRows(itemId)
    local addon=BIStAddon
    if not addon.selectedOption then return end
    addon.rankSources=addon.rankSources or comparisonIndexes(addon)
    local char=addon.db.char
    local only=char.compare_sources==false and char.data_source or nil
    local rows, byKey = {only=only}, {}
    for _, group in ipairs(addon.rankSources) do
        local entries=(not only or group.source==only) and group.items[itemId]
        if entries then
            for _, spec in ipairs(entries) do
                local key=spec.class_name.."|"..spec.spec_name
                local entry=group.specs[key]
                if entry and passesFilter(spec.class_name) then
                    for _, slot in ipairs(spec.slots) do
                        local name=slot.name
                        -- A generic weapon entry may be listed as 1H or 2H on the other site.
                        local weapon=name:match("^Weapon") or name=="Dagger"
                        local rowKey=key.."|"..(weapon and "Weapon" or name)
                        local row=byKey[rowKey]
                        if not row then
                            row={class=spec.class_name,spec=spec.spec_name,slot=name,
                                variants=entry.variants,ranks={},best={}}
                            byKey[rowKey]=row
                            rows[#rows+1]=row
                        elseif row.slot=="Weapon" then row.slot=name end
                        local rank=tonumber(slot.ranks)
                        local opt=entry.option
                        if rank and (not row.ranks[opt] or rank<row.ranks[opt]) then
                            row.ranks[opt]=rank
                        end
                    end
                end
            end
        end
    end
    if #rows==0 then return end
    for _, row in ipairs(rows) do
        for _, source in ipairs(sources) do
            local list=row.variants[source]
            local best
            for _, opt in ipairs(list) do
                local rank=row.ranks[opt]
                if rank and (not best or rank<best) then best=rank end
            end
            row.best[source]=best
            row[source]=row.ranks[list.selected] or best
            if best and #list>1 then rows.expandable=true end
        end
    end
    table.sort(rows,function(a,b)
        if a.class~=b.class then return a.class<b.class end
        if a.spec~=b.spec then return a.spec<b.spec end
        return a.slot<b.slot
    end)
    return rows
end

local function specLabel(row)
    local icon = BISt_spec_icons[row.class] and BISt_spec_icons[row.class][row.spec]
    local text = (icon and "|T"..icon..":14|t " or "")..L[row.spec]
    if row.slot=="Off hand" or row.slot:match("^Weapon") or row.slot=="Dagger" then
        text=text.." ("..L[row.slot]..")"
    end
    return text
end

-- A native GameTooltip has only two text regions per line. Use a pooled
-- three-column frame so proportional fonts and double-digit ranks align.
local W = BIStAddon.Widgets
local function summary(row,source,expanded)
    local rank=row[source]
    if rank and not expanded and #row.variants[source]>1 then
        return rank.."|cffffcc55*|r"
    end
    return rank
end

local function populate(tip, rows, itemId, expanded)
    local pad, height, count, labelWidth=10,9,0,0
    local fullWidth=0
    local singleColumn=rows.only and (rows.only=="wh" and 2 or 3)
    local function line(label, r,g,b, wh,tbc,indent,detail)
        count=count+1
        local cells=tip.lines[count]
        if not cells then
            cells={W.text(tip,12,nil,"LEFT"),W.text(tip,12,nil,"CENTER"),W.text(tip,12,nil,"CENTER")}
            tip.lines[count]=cells
            for _, cell in ipairs(cells) do cell:SetWordWrap(false) end
        end
        local size=detail and 11 or 12
        if cells.size~=size or cells.font~=W.activeFont then
            for _, cell in ipairs(cells) do cell:SetFont(W.activeFont,size,"") end
            cells.size,cells.font=size,W.activeFont
        end
        local left=cells[1]
        left:SetText(label)
        left:SetTextColor(r,g,b)
        left:ClearAllPoints()
        left:SetPoint("TOPLEFT",tip,"TOPLEFT",pad+(indent or 0),-height)
        left:Show()
        local width=(indent or 0)+left:GetUnboundedStringWidth()
        if wh or tbc then labelWidth=math.max(labelWidth,width)
        else fullWidth=math.max(fullWidth,width) end
        if detail then
            if not cells.branch then
                cells.branch=tip:CreateTexture(nil,"ARTWORK")
                cells.branch:SetColorTexture(0.65,0.75,0.85,0.55)
                cells.branch:SetSize(7,1)
                cells.branch:SetPoint("RIGHT",left,"LEFT",-4,0)
            end
            cells.branch:Show()
        elseif cells.branch then cells.branch:Hide() end
        for col=2,3 do
            local cell=cells[col]
            local value=wh
            if col==3 then value=tbc end
            -- false leaves the other site's detail column empty, nil means unranked.
            if (not singleColumn or col==singleColumn) and value~=false and (wh or tbc or detail) then
                cell:SetText(value and tostring(value) or "-")
                if value then cell:SetTextColor(r,g,b) else cell:SetTextColor(0.55,0.6,0.65) end
                cell:ClearAllPoints()
                local offset=singleColumn and 0.5 or (3.5-col)
                cell:SetPoint("TOP",tip,"TOPRIGHT",-pad-offset*tip.columnWidth,-height)
                cell:Show()
            else
                cell:Hide()
            end
        end
        height=height+(detail and 14 or 16)
    end
    tip.columnWidth=68
    line(L.Spec.." / "..BISt_phases_string,1,0.83,0.52,"Wowhead","wowtbc.gg")
    local previous
    for _, row in ipairs(rows) do
        if previous~=row.class then
            height=height+2
            line(L[row.class],1,0.8,0)
            previous=row.class
        end
        local r,g,b=classColor(row.class)
        if BIStAddon.db.char.highlight_mode=="class" and row.class==BIStAddon.playerClassName then
            r,g,b=0.074,0.964,0.129
        end
        line(specLabel(row),r,g,b,summary(row,"wh",expanded),summary(row,"wowtbc",expanded),9)
        if expanded then
            for _, source in ipairs(sources) do
                local list=row.variants[source]
                if row.best[source] and #list>1 then
                    for _, opt in ipairs(list) do
                        local rank=row.ranks[opt]
                        local text=rank and tostring(rank) or "-"
                        if rank==row.best[source] then text="|cff55f580"..text.."|r" end
                        line(opt.value,0.66,0.75,0.83,source=="wh" and text,
                            source=="wowtbc" and text,28,true)
                    end
                end
            end
        end
    end
    local owned=BISt_char_equipment and BISt_char_equipment[itemId]
    if owned then
        height=height+4
        line(owned==2 and L.Equipped or L.InBag,0.074,0.964,0.129)
    end
    if rows.expandable and not expanded then
        height=height+5
        line("|cffffcc55Shift|r  "..L.ShiftSets,0.69,0.8,0.9)
    end
    for i=count+1,#tip.lines do
        for _, cell in ipairs(tip.lines[i]) do cell:Hide() end
        if tip.lines[i].branch then tip.lines[i].branch:Hide() end
    end
    local ranksWidth=(singleColumn and 1 or 2)*tip.columnWidth
    tip.minWidth=math.ceil(math.max(fullWidth,labelWidth+ranksWidth+8))+2*pad
    tip:SetHeight(height+7)
end

local function hideExtra()
    if extraTip then
        extraTip:Hide()
        extraTip.rows=nil
    end
    anchorHost = nil
    shownItemId = nil
end

-- Prefer the original position, moving beside the host if unfolding would
-- make the clamped panel cover the item text.
local function position(tip,host)
    local width=math.max(tip.minWidth,host:GetWidth() or 0)
    tip:SetWidth(width)
    tip:ClearAllPoints()
    local bottom=host:GetBottom()
    if bottom and bottom<tip:GetHeight()+3 then
        local left,right=host:GetLeft(),host:GetRight()
        local screen=UIParent:GetWidth()*UIParent:GetEffectiveScale()/tip:GetEffectiveScale()
        if right and screen-right>=width+3 then
            tip:SetPoint("TOPLEFT",host,"TOPRIGHT",3,0)
            return
        elseif left and left>=width+3 then
            tip:SetPoint("TOPRIGHT",host,"TOPLEFT",-3,0)
            return
        end
    end
    tip:SetPoint("TOPLEFT",host,"BOTTOMLEFT",0,-3)
end

local function renderRanks()
    local tip,host=extraTip,anchorHost
    if not host or not tip.rows or host:IsForbidden() then return end
    tip.expanded=tip.rows.expandable and IsShiftKeyDown() or false
    populate(tip,tip.rows,shownItemId,tip.expanded)
    position(tip,host)
end

function BIStAddon:refreshOwnedTooltip(previous)
    if shownItemId and previous[shownItemId] ~= BISt_char_equipment[shownItemId] then
        renderRanks()
    end
end

local function modifierChanged(tip, _, key)
    if key~="LSHIFT" and key~="RSHIFT" then return end
    if not tip.rows or not tip.rows.expandable or not tip:IsShown() then return end
    if tip.expanded~=(IsShiftKeyDown() or false) then renderRanks() end
end

local function ensureExtraTip()
    if extraTip then return extraTip end
    extraTip = CreateFrame("Frame", "BIStExtraTip", UIParent, "BackdropTemplate")
    extraTip:SetClampedToScreen(true)
    extraTip:EnableMouse(false)
    W.skin(extraTip, "frame", 9)
    extraTip.lines={}
    extraTip:RegisterEvent("MODIFIER_STATE_CHANGED")
    extraTip:SetScript("OnEvent",modifierChanged)
    return extraTip
end

-- Show the attached BiS box under `host` (the item tooltip that fired).
local function showExtra(host, itemId)
    -- Some tooltips (e.g. merchant items) re-fire this callback several times a
    -- second while hovered. If we're already showing this item under the same
    -- host, leave the box untouched -- rebuilding it every frame makes it flicker.
    if extraTip and extraTip:IsShown() and anchorHost == host and shownItemId == itemId then
        return
    end

    hideExtra()

    local rows=itemId and collectRows(itemId)
    if not rows then return end

    local et = ensureExtraTip()
    et:SetParent(UIParent)
    et:SetScale(host:GetScale() or 1)
    et:SetFrameStrata(host:GetFrameStrata())
    et:SetFrameLevel(host:GetFrameLevel() + 1)
    anchorHost = host
    shownItemId = itemId

    et.rows=rows
    renderRanks()
    et:Show()
    local function layout()
        if anchorHost ~= host or shownItemId ~= itemId or not host:IsShown() then return end
        if not host:IsForbidden() then position(et,host) end
    end
    -- Re-run on later frames in case the host tooltip changes size after our
    -- post-call (other addons appending lines, async item info loading).
    if C_Timer and C_Timer.After then
        C_Timer.After(0, layout)
        C_Timer.After(0.1, layout)
    end
end

-- Resolve the item id a tooltip is currently displaying, across API variants.
local function tooltipItemId(tooltip, data)
    if tooltip:IsForbidden() or (data and issecretvalue and issecretvalue(data.id)) then return nil end
    if data and data.id then return data.id end
    if TooltipUtil and TooltipUtil.GetDisplayedItem then
        local _, link = TooltipUtil.GetDisplayedItem(tooltip)
        if issecretvalue and issecretvalue(link) then return nil end
        if link then return tonumber(link:match("item:(%d+)")) end
    end
    if tooltip.GetItem then
        local _, link = tooltip:GetItem()
        if issecretvalue and issecretvalue(link) then return nil end
        if link then return tonumber(link:match("item:(%d+)")) end
    end
    return nil
end

local function onItemTooltip(tooltip, data)
    if not BIStAddon.db.char.show_tooltips then return end
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    showExtra(tooltip, tooltipItemId(tooltip, data))
end

function BIStAddon:refreshVisibleTooltip()
    local host = anchorHost
    hideExtra()
    if not self.db.char.show_tooltips then return end
    -- An item tooltip may still be open when the setting is re-enabled.
    if host and not host:IsForbidden() and host:IsShown() then
        onItemTooltip(host)
        return
    end
    for _, tip in ipairs({GameTooltip, ItemRefTooltip}) do
        if not tip:IsForbidden() and tip:IsShown() then
            local itemId = tooltipItemId(tip)
            if itemId then
                showExtra(tip, itemId)
                return
            end
        end
    end
end

local function hookHost(host)
    if not host or host.bistHooked then return end
    host.bistHooked = true
    -- Some hosts (notably the auction house) hide and immediately re-show the
    -- tooltip on every refresh tick. Hiding our box straight away makes it
    -- flicker, so defer a frame and only hide if the host is still gone.
    host:HookScript("OnHide", function(self)
        if anchorHost ~= self then return end
        if C_Timer and C_Timer.After then
            C_Timer.After(0, function()
                if anchorHost == self and not self:IsShown() then hideExtra() end
            end)
        else
            hideExtra()
        end
    end)
end

function BIStAddon:initBISt()
    hookHost(GameTooltip)
    hookHost(ItemRefTooltip)

    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        -- Modern engine: one post-call fires for every item tooltip.
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
    else
        -- Legacy fallback: hook the item tooltip script directly.
        GameTooltip:HookScript("OnTooltipSetItem", onItemTooltip)
        if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", onItemTooltip) end
    end
end
