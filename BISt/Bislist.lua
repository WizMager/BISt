BIStAddon = BIStAddon or {}
local W = BIStAddon.Widgets
local L = BIStAddon.L
local C

local main_frame
local classDD, specDD, phaseDD
local scroll, content
local statusText
local emptyText
local drawGeneration = 0
local displayedSet

local class_index, spec_index

local WIDTH = 450
local PAD = 12
local ENH_X = 102
local ITEMS_X = 148
local ITEM_CELL = 48
local ICON = 40
local ROW_H = 46
local isHorde = UnitFactionGroup("player") == "Horde"

-- pools (all children of `content`, positioned absolutely) ------------------
local itemPool, labelPool, zebraPool, enhPool = {}, {}, {}, {}
local sliders = {}
local itemN, labelN, zebraN, enhN

local function resetPools()
    itemN, labelN, zebraN, enhN = 0, 0, 0, 0
    for _, slider in pairs(sliders) do slider:Hide() end
    for _, w in ipairs(itemPool) do w:Hide() end
    for _, w in ipairs(labelPool) do w:Hide() end
    for _, w in ipairs(zebraPool) do w:Hide() end
    for _, w in ipairs(enhPool) do w:Hide() end
end

local function getLabel()
    labelN = labelN + 1
    local fs = labelPool[labelN]
    if not fs then
        fs = W.text(content, 13)
        labelPool[labelN] = fs
    end
    fs:Show()
    return fs
end

local function getZebra()
    zebraN = zebraN + 1
    local t = zebraPool[zebraN]
    if not t then
        t = content:CreateTexture(nil, "BACKGROUND")
        W.color(t, "SetColorTexture", C.rowAlt)
        zebraPool[zebraN] = t
    end
    t:Show()
    return t
end

local function cellX(i)
    return ITEMS_X + (i - 1) * ITEM_CELL + (ITEM_CELL - ICON) / 2
end

local function newItemButton()
    local btn = CreateFrame("Button", nil, content)
    btn:SetSize(ICON, ICON)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            GameTooltip:Hide()
            BIStAddon:openItemLink(main_frame, self.itemID)
        elseif button == "LeftButton" and self.itemLink then
            SetItemRef(self.itemLink, self.itemLink, "LeftButton")
        end
    end)
    btn.rim = W.tile(btn)
    btn.tex = btn:CreateTexture(nil, "ARTWORK")
    btn.tex:SetPoint("TOPLEFT", 2, -2)
    btn.tex:SetPoint("BOTTOMRIGHT", -2, 2)
    btn.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    W.roundIcon(btn, btn.tex, true)
    btn.check = btn:CreateTexture(nil, "OVERLAY")
    btn.check:SetAllPoints(btn)
    btn.check:SetTexCoord(0.06, 0.94, 0.10, 0.90)
    btn.check:SetTexture("Interface\\AddOns\\BISt\\checkmark-16.tga")
    btn.check:Hide()
    btn.boe = btn:CreateTexture(nil, "OVERLAY")
    btn.boe:SetSize(14, 14)
    btn.boe:SetPoint("TOPLEFT", -3, 3)
    btn.boe:SetTexture("Interface\\AddOns\\BISt\\icons\\coin.tga")
    btn.boe:Hide()
    return btn
end

local function getItemButton()
    itemN = itemN + 1
    local btn = itemPool[itemN]
    if not btn then btn = newItemButton(); itemPool[itemN] = btn end
    btn:Show()
    return btn
end

local function updateCheck(btn)
    if BISt_char_equipment[btn.itemID] then
        btn.check:Show()
    else
        btn.check:Hide()
    end
end

function BIStAddon:refreshItemChecks()
    if not main_frame or not main_frame:IsShown() then return end
    -- Keep row sliders and pending item loads intact.
    for i = 1, itemN do updateCheck(itemPool[i]) end
end

local function clearItem(btn)
    btn.tex:SetTexture(nil)
    btn.boe:Hide()
    W.color(btn.rim, "SetVertexColor", C.border)
    btn:SetScript("OnEnter", nil)
    btn:SetScript("OnLeave", nil)
    btn.itemLink = nil
end

-- GetItemInfo was removed from the global namespace on the modern engine
-- (WoW Forever 5.5.4); it now lives under C_Item. Fall back to the old global
-- for older clients. Returns the full GetItemInfo tuple as a table.
local function itemInfo(item_id)
    if C_Item and C_Item.GetItemInfo then return { C_Item.GetItemInfo(item_id) } end
    if GetItemInfo then return { GetItemInfo(item_id) } end
    return {}
end

local function fillItemButton(btn, item_id)
    clearItem(btn)
    btn.itemID = item_id
    updateCheck(btn)
    local generation = drawGeneration
    local it = Item:CreateFromItemID(item_id)
    if not it:GetItemID() then return end
    it:ContinueOnItemLoad(function()
        if generation ~= drawGeneration or btn.itemID ~= item_id or not btn:IsShown() then return end
        local link = it:GetItemLink()
        btn.tex:SetTexture(it:GetItemIcon())
        local info = itemInfo(item_id)
        local quality = info[3]
        local bindType = info[14]
        local qc = quality and ITEM_QUALITY_COLORS[quality]
        if qc then
            W.releaseColor(btn.rim)
            btn.rim:SetVertexColor(qc.r, qc.g, qc.b)
        end
        if bindType == 2 then btn.boe:Show() end
        btn.itemLink = link
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local ok = link and pcall(GameTooltip.SetHyperlink, GameTooltip, link)
            if not ok then pcall(GameTooltip.SetItemByID, GameTooltip, item_id) end
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end)
end

local function getEnhIcon()
    enhN = enhN + 1
    local b = enhPool[enhN]
    if not b then
        b = CreateFrame("Button", nil, content)
        b:SetSize(16, 16)
        W.tile(b)
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetPoint("TOPLEFT", 1, -1)
        b.tex:SetPoint("BOTTOMRIGHT", -1, 1)
        b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        W.roundIcon(b, b.tex, true)
        enhPool[enhN] = b
    end
    b.tex:SetTexture(nil)
    b:SetScript("OnEnter", nil); b:SetScript("OnLeave", nil); b:SetScript("OnClick", nil)
    b:Show()
    return b
end

local function fillEnhItem(b, item_id)
    local generation = drawGeneration
    local it = Item:CreateFromItemID(item_id)
    if not it:GetItemID() then return end
    it:ContinueOnItemLoad(function()
        if generation ~= drawGeneration or not b:IsShown() then return end
        local link = it:GetItemLink()
        b.tex:SetTexture(it:GetItemIcon())
        b:SetScript("OnEnter", function(s)
            GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
            local ok = link and pcall(GameTooltip.SetHyperlink, GameTooltip, link)
            if not ok then pcall(GameTooltip.SetItemByID, GameTooltip, item_id) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", function() if link then SetItemRef(link, link, "LeftButton") end end)
    end)
end

-- GetSpellInfo / GetSpellLink were removed from the global namespace on the
-- modern engine (WoW Forever 5.5.4); the data now lives under C_Spell. Fall
-- back to the old globals for older clients.
local function spellIcon(spell_id)
    if C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(spell_id) end
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spell_id)
        return info and (info.iconID or info.iconFileID)
    end
    if GetSpellInfo then return select(3, GetSpellInfo(spell_id)) end
    return nil
end

local function spellLink(spell_id)
    if C_Spell and C_Spell.GetSpellLink then return C_Spell.GetSpellLink(spell_id) end
    if GetSpellLink then return GetSpellLink(spell_id) end
    return nil
end

local function fillEnhSpell(b, spell_id)
    local generation = drawGeneration
    local sp = Spell:CreateFromSpellID(spell_id)
    if not sp:GetSpellID() then return end
    sp:ContinueOnSpellLoad(function()
        if generation ~= drawGeneration or not b:IsShown() then return end
        b.tex:SetTexture(spellIcon(spell_id))
        local link = spellLink(spell_id)
        b:SetScript("OnEnter", function(s)
            GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
            local ok = link and pcall(GameTooltip.SetHyperlink, GameTooltip, link)
            if not ok then pcall(GameTooltip.SetSpellByID, GameTooltip, spell_id) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", function() if link then SetItemRef(link, link, "LeftButton") end end)
    end)
end

-- drawing -------------------------------------------------------------------

local function currentNames()
    local cl = BISt_classes and BISt_classes[class_index]
    if not cl then return nil end
    local sp = cl.specs and cl.specs[spec_index]
    return cl.name, sp, BIStAddon.selectedSet
end

local reportedGeneration
local function reportDrawError(err)
    if reportedGeneration == drawGeneration then return end
    reportedGeneration = drawGeneration
    geterrorhandler()(err)
end

-- Some item and enchant IDs may not be available on this client build.
-- Let the other cells render even if the client's loader rejects one ID.
local function loadIcon(fill, button, id)
    local ok, err = pcall(fill, button, id)
    if not ok then
        button.tex:SetTexture(134400)
        reportDrawError(err)
    end
end

local function drawItems(slot, top, row)
    local buttons = {}
    local visible = math.min(6, #slot)
    for i = 1, visible do
        local btn = getItemButton()
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", content, "TOPLEFT", cellX(i), top - (ROW_H - ICON) / 2)
        buttons[i] = btn
    end
    local function render(offset)
        for i, btn in ipairs(buttons) do
            local id = slot[offset + i]
            if isHorde and BISt_horde_to_ali then id = BISt_horde_to_ali[id] or id end
            loadIcon(fillItemButton, btn, id)
        end
    end
    render(0)
    if #slot <= visible then return end

    local slider = sliders[row]
    if not slider then
        slider = CreateFrame("Slider", nil, content)
        sliders[row] = slider
        slider:SetOrientation("HORIZONTAL")
        slider:SetSize(201, 15)
        local track = slider:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT"); track:SetPoint("RIGHT"); track:SetHeight(3)
        W.color(track, "SetColorTexture", C.border)
        local thumb = slider:CreateTexture(nil, "ARTWORK")
        thumb:SetSize(24, 8)
        W.color(thumb, "SetColorTexture", C.accent)
        slider:SetThumbTexture(thumb)
        slider:SetValueStep(1)
        if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
        slider.range = W.text(slider, 10, C.textSecond)
        slider.range:SetPoint("LEFT", slider, "RIGHT", 7, 0)
    end
    slider:SetScript("OnValueChanged", nil)
    slider:ClearAllPoints()
    slider:SetPoint("TOPLEFT", content, "TOPLEFT", cellX(1), top - ROW_H)
    slider:SetMinMaxValues(0, #slot - visible)
    slider:SetValue(0)
    slider.range:SetText("1-" .. visible .. " / " .. #slot)
    slider:SetScript("OnValueChanged", function(self, value)
        local offset = math.floor(value + 0.5)
        render(offset)
        self.range:SetText((offset + 1) .. "-" .. (offset + visible) .. " / " .. #slot)
    end)
    slider:Show()
end

local function rowHeight(slot)
    if not slot[1] or slot[1] == -1 then return 0 end
    return ROW_H + (#slot > 6 and 17 or 0)
end

local normalStatus
function BIStAddon:updateGuildStatus(message)
    if statusText then statusText:SetText(message or normalStatus or "") end
end

local function renderSpecData()
    if not content then return end
    drawGeneration = drawGeneration + 1
    resetPools()
    local class_name, spec_name, phase_name = currentNames()
    if not class_name or not spec_name or not phase_name then
        scroll:SetListHeight(1, true)
        return
    end
    local source = BIStAddon.db.char.data_source
    local catalog = BIStAddon.datasets[source].catalogs[class_name .. "|" .. spec_name]
    local key = table.concat({source, class_name, spec_name, catalog and "Sets" or phase_name}, "|")
    local stamp = BIStAddon.liveDates[key]
    local header = BISt_source_to_name[source]
    local checked = stamp and L.Checked:format(stamp) or L.NoData
    normalStatus = header .. "   /   " .. checked
    BIStAddon:updateGuildStatus(BIStAddon:guildStatus())
    local classes = BIStAddon.datasets[source].lists
    local sets = classes[class_name] and classes[class_name][spec_name]
    local slots = sets and sets[phase_name]
    if not slots or #slots == 0 then
        if catalog then
            emptyText:SetText(L.Empty)
        elseif phase_name == "Budget" and stamp then
            emptyText:SetText(L.Missing)
        else
            emptyText:SetText(L.Load)
        end
        emptyText:Show()
        scroll:SetListHeight(1, true)
        return
    end
    emptyText:Hide()

    local total = 0
    for _, slot in ipairs(slots) do
        total = total + rowHeight(slot)
    end
    scroll:SetListHeight(total, displayedSet ~= slots)
    displayedSet = slots
    local row, height = 0, 0
    for _, slot in ipairs(slots) do
        local h = rowHeight(slot)
        if h > 0 then
            local top = -height
            if row % 2 == 1 then
                local z = getZebra()
                z:ClearAllPoints()
                z:SetPoint("TOPLEFT", content, "TOPLEFT", 0, top)
                z:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, top)
                z:SetHeight(h)
            end
            drawItems(slot, top, row)
            local lbl = getLabel()
            lbl:SetText(L[slot.slot_name] or slot.slot_name)
            lbl:ClearAllPoints()
            lbl:SetPoint("LEFT", content, "TOPLEFT", PAD, top - ROW_H / 2)
            lbl:SetJustifyH("LEFT")

            local ex = ENH_X
            for _, enh in ipairs(slot.enhs or {}) do
                if (enh.type == "item" or enh.type == "spell") and enh.id and enh.id > 0 and ex < ITEMS_X - 14 then
                    local eb = getEnhIcon()
                    eb:ClearAllPoints()
                    eb:SetPoint("TOPLEFT", content, "TOPLEFT", ex, top - (ROW_H - 16) / 2)
                    loadIcon(enh.type == "item" and fillEnhItem or fillEnhSpell, eb, enh.id)
                    ex = ex + 20
                end
            end

            height = height + h
            row = row + 1
        end
    end
end

local function drawSpecData()
    local ok, err = pcall(renderSpecData)
    if not ok then reportDrawError(err) end
end

-- options -------------------------------------------------------------------

local function classColorTbl(class_name)
    local file = ({ Druid = "DRUID", Hunter = "HUNTER", Mage = "MAGE", Paladin = "PALADIN",
        Priest = "PRIEST", Rogue = "ROGUE", Shaman = "SHAMAN", Warlock = "WARLOCK",
        Warrior = "WARRIOR" })[class_name]
    if file and GetClassColor then
        local r, g, b = GetClassColor(file)
        if r then return { r, g, b } end
    end
    return C.textPrimary
end

local function classOptions()
    local opts = {}
    for ci, cl in ipairs(BISt_classes) do
        opts[#opts + 1] = {
            text = L[cl.name], value = ci,
            icon = BISt_spec_icons[cl.name] and BISt_spec_icons[cl.name].classIcon,
            color = classColorTbl(cl.name),
        }
    end
    return opts
end

local function specOptions(ci)
    local opts = {}
    local cl = BISt_classes[ci]
    if not cl then return opts end
    for si, sp in ipairs(cl.specs) do
        opts[#opts + 1] = {
            text = L[sp], value = si,
            icon = BISt_spec_icons[cl.name] and BISt_spec_icons[cl.name][sp],
        }
    end
    return opts
end

local function saveSelection()
    BIStAddon.db.char.class_index = class_index
    BIStAddon.db.char.spec_index = spec_index
end

local function clampSelection()
    if not BISt_classes[class_index] then class_index = 1 end
    local cl = BISt_classes[class_index]
    if not cl.specs[spec_index] then spec_index = 1 end
end

-- window --------------------------------------------------------------------

local function saveWindow()
    if not main_frame then return end
    local point, _, rel, x, y = main_frame:GetPoint()
    BIStAddon.db.char.bis_list_window = {
        point = point, relativePoint = rel, x = x, y = y, height = main_frame:GetHeight(),
    }
end

local function buildWindow()
    local f = CreateFrame("Frame", "BIStMainFrame", UIParent, "BackdropTemplate")
    main_frame = f
    f:RegisterEvent("PLAYER_REGEN_DISABLED")
    f:SetScript("OnEvent", function(self, event)
        if event == "PLAYER_REGEN_DISABLED" and self:IsShown() then
            BIStAddon:closeMainFrame()
        end
    end)
    f:SetSize(WIDTH, (BIStAddon.db.char.bis_list_window and BIStAddon.db.char.bis_list_window.height) or 560)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(WIDTH, 320, WIDTH, 1400) end
    W.skin(f, "frame", 14)
    W.reveal(f)

    -- Escape hides this frame directly. The shared menu and click catcher live on UIParent.
    f:HookScript("OnHide", W.closeDropdown)
    tinsert(UISpecialFrames, "BIStMainFrame")

    local pos = BIStAddon.db.char.bis_list_window
    if pos and pos.point then
        f:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
    else
        f:SetPoint("CENTER")
    end

    -- header
    local header = CreateFrame("Frame", nil, f)
    local enamel = header:CreateTexture(nil, "BACKGROUND")
    enamel:SetAllPoints()
    W.header(enamel)
    header:SetPoint("TOPLEFT", 2, -2); header:SetPoint("TOPRIGHT", -2, -2); header:SetHeight(50)
    header:EnableMouse(true)
    header:SetScript("OnMouseDown", function() f:StartMoving() end)
    header:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); saveWindow() end)
    local hbot = header:CreateTexture(nil, "BORDER")
    W.color(hbot, "SetColorTexture", C.border)
    hbot:SetPoint("BOTTOMLEFT"); hbot:SetPoint("BOTTOMRIGHT"); hbot:SetHeight(1)

    local icon = header:CreateTexture(nil, "ARTWORK")
    icon:SetSize(38, 38); icon:SetPoint("LEFT", 10, 0)
    icon:SetTexture(W.addonIcon)
    W.roundIcon(header, icon)
    local title = W.text(header, 18, C.accent)
    title:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    title:SetText("BISt")
    local ver = W.text(header, 12, C.textSecond)
    ver:SetPoint("LEFT", title, "RIGHT", 6, 0)
    ver:SetText("Forever")

    local close = W.iconButton(header, 26)
    close:SetPoint("RIGHT", -8, 0)
    close.tex = close:CreateTexture(nil, "ARTWORK")
    close.tex:SetSize(13, 13); close.tex:SetPoint("CENTER")
    close.tex:SetTexture("Interface\\AddOns\\BISt\\icons\\close.tga")
    close.tex:SetVertexColor(0.62, 0.62, 0.67, 1)
    close:HookScript("OnEnter", function() close.tex:SetVertexColor(0.88, 0.34, 0.34, 1) end)
    close:HookScript("OnLeave", function() close.tex:SetVertexColor(0.62, 0.62, 0.67, 1) end)
    close:SetScript("OnClick", function() BIStAddon:closeMainFrame() end)

    local gear = W.iconButton(header, 26)
    gear:SetPoint("RIGHT", close, "LEFT", -2, 0)
    gear.tex = gear:CreateTexture(nil, "ARTWORK")
    gear.tex:SetSize(16, 16); gear.tex:SetPoint("CENTER")
    gear.tex:SetTexture("Interface\\AddOns\\BISt\\icons\\gear.tga")
    gear.tex:SetVertexColor(0.70, 0.70, 0.74, 1)
    gear:HookScript("OnEnter", function() gear.tex:SetVertexColor(0.92, 0.92, 0.95, 1) end)
    gear:HookScript("OnLeave", function() gear.tex:SetVertexColor(0.70, 0.70, 0.74, 1) end)
    gear:SetScript("OnClick", function() BIStAddon:openSettings() end)

    -- source toggle
    local srcWrap = CreateFrame("Frame", nil, header)
    srcWrap:SetSize(150, 24)
    srcWrap:SetPoint("RIGHT", gear, "LEFT", -8, 0)
    local function srcButton(key)
        local b = CreateFrame("Button", nil, srcWrap, "BackdropTemplate")
        b:SetSize(74, 24)
        W.skin(b, "control", 7)
        b.label = W.text(b, 12, C.textSecond); b.label:SetPoint("CENTER")
        b.label:SetText(BISt_source_to_name[key] or key)
        b.key = key
        b:SetScript("OnClick", function()
            if BIStAddon.db.char.data_source ~= key then
                BIStAddon:changeDataSource(key)
            end
        end)
        return b
    end
    local srcWh = srcButton("wh"); srcWh:SetPoint("LEFT")
    local srcTbc = srcButton("wowtbc"); srcTbc:SetPoint("LEFT", srcWh, "RIGHT", 2, 0)
    f.srcButtons = { srcWh, srcTbc }
    f.refreshSource = function()
        for _, b in ipairs(f.srcButtons) do
            local active = BIStAddon.db.char.data_source == b.key
            if active then
                W.skin(b, "active", 7)
                W.color(b.label, "SetTextColor", C.activeText)
            else
                W.skin(b, "control", 7)
                W.color(b.label, "SetTextColor", C.textSecond)
            end
        end
    end

    -- toolbar
    local toolbar = CreateFrame("Frame", nil, f)
    toolbar:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
    toolbar:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
    toolbar:SetHeight(46)

    classDD = W.dropdown(toolbar, 120); classDD:SetPoint("LEFT", 12, 0)
    specDD = W.dropdown(toolbar, 150); specDD:SetPoint("LEFT", classDD, "RIGHT", 8, 0)
    phaseDD = W.dropdown(toolbar, 130); phaseDD:SetPoint("LEFT", specDD, "RIGHT", 8, 0)

    classDD.menuWidth = 196
    specDD.menuWidth = 212
    phaseDD.menuWidth = 250
    phaseDD.label:ClearAllPoints()
    phaseDD.label:SetPoint("LEFT", 9, 0)
    phaseDD.label:SetPoint("RIGHT", phaseDD.chev, "LEFT", -5, 0)

    classDD:SetOnChange(function(ci)
        if ci == class_index then return end
        class_index = ci; spec_index = 1
        saveSelection(); BIStAddon:reloadData(); BIStAddon:refreshVisibleTooltip()
    end)
    specDD:SetOnChange(function(si) spec_index = si; saveSelection(); BIStAddon:reloadData(); BIStAddon:refreshVisibleTooltip() end)
    phaseDD:SetOnChange(function(value)
        local _, key = BIStAddon:phaseOptions()
        BIStAddon.db.char.setChoices[key] = value
        BIStAddon:selectDataset()
        drawSpecData()
        BIStAddon:refreshVisibleTooltip()
    end)

    -- grid header
    local gh = CreateFrame("Frame", nil, f)
    gh:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT", 0, 0)
    gh:SetPoint("TOPRIGHT", toolbar, "BOTTOMRIGHT", 0, 0)
    gh:SetHeight(24)
    local function ghLabel(txt, x, justify)
        local fs = W.text(gh, 11, C.textMuted); W.bind(fs, txt)
        fs:SetPoint("LEFT", gh, "LEFT", x, 0)
        if justify then fs:SetJustifyH(justify) end
        return fs
    end
    ghLabel("Slot", PAD)
    ghLabel("Enh", ENH_X)
    W.color(ghLabel("Priority", cellX(1)), "SetTextColor", C.accent)
    local ghbot = gh:CreateTexture(nil, "BORDER")
    W.color(ghbot, "SetColorTexture", C.border, 0.6)
    ghbot:SetPoint("BOTTOMLEFT"); ghbot:SetPoint("BOTTOMRIGHT"); ghbot:SetHeight(1)

    -- footer
    local footer = CreateFrame("Frame", nil, f)
    footer:SetPoint("BOTTOMLEFT", 2, 2); footer:SetPoint("BOTTOMRIGHT", -2, 2); footer:SetHeight(54)
    local ftop = footer:CreateTexture(nil, "BORDER")
    W.color(ftop, "SetColorTexture", C.border)
    ftop:SetPoint("TOPLEFT"); ftop:SetPoint("TOPRIGHT"); ftop:SetHeight(1)
    statusText = W.text(footer, 11, C.textMuted)
    statusText:SetPoint("TOPLEFT", 12, -6)
    statusText:SetPoint("TOPRIGHT", -12, -6)
    statusText:SetJustifyH("LEFT")
    local helpButton = W.button(footer, "Help", 160, 24)
    helpButton:SetPoint("BOTTOMLEFT", 10, 5)
    helpButton:SetScript("OnClick", function() BIStAddon:openUpdateHelp(f) end)
    local syncButton = W.button(footer, "SyncNow", 144, 24)
    syncButton:SetPoint("LEFT", helpButton, "RIGHT", 6, 0)
    syncButton:SetScript("OnClick", function() BIStAddon:requestGuildSync() end)
    local importButton = W.button(footer, "Import", 92, 24)
    importButton:SetPoint("BOTTOMRIGHT", -28, 5)
    importButton:SetScript("OnClick", function()
        BIStAddon:openJSONImport(f)
    end)
    -- Pin the frame to its current top-left corner so vertical sizing keeps the
    -- top edge fixed (a CENTER-anchored frame would resize from the middle).
    local function anchorTopLeft()
        local l, t = f:GetLeft(), f:GetTop()
        if not l or not t then return end
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
    end

    local grip = CreateFrame("Button", nil, footer)
    grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -6, 5)
    local gripTex = grip:CreateTexture(nil, "ARTWORK")
    gripTex:SetSize(12, 12); gripTex:SetPoint("CENTER")
    gripTex:SetTexture("Interface\\AddOns\\BISt\\icons\\grip.tga")
    W.color(gripTex, "SetVertexColor", C.textMuted)
    grip:SetScript("OnEnter", function() gripTex:SetVertexColor(0.70, 0.70, 0.74, 1) end)
    grip:SetScript("OnLeave", function() gripTex:SetVertexColor(C.textMuted[1], C.textMuted[2], C.textMuted[3], 1) end)
    grip:SetScript("OnMouseDown", function() anchorTopLeft(); f:StartSizing("BOTTOM") end)
    grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); saveWindow() end)

    -- scroll
    scroll = W.scroll(f)
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -124)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 58)
    content = scroll.content
    emptyText = W.text(scroll, 14, C.textSecond, "CENTER")
    emptyText:SetPoint("CENTER", scroll, "CENTER")
    emptyText:SetWidth(WIDTH - 48)
    emptyText:Hide()
end

function BIStAddon:reloadData()
    if not BISt_classes then return end
    class_index = BIStAddon.db.char.class_index or 1
    spec_index = BIStAddon.db.char.spec_index or 1
    clampSelection()
    self:selectDataset()
    if main_frame then
        classDD:SetOptions(classOptions()); classDD:SetValue(class_index)
        specDD:SetOptions(specOptions(class_index)); specDD:SetValue(spec_index); specDD:SetDisabled(false)
        phaseDD:SetOptions(self:phaseOptions()); phaseDD:SetValue(self.selectedSet)
        if main_frame.refreshSource then main_frame.refreshSource() end
        drawSpecData()
    end
end

function BIStAddon:createMainFrame()
    if main_frame and main_frame:IsShown() then
        self:closeMainFrame()
        return
    end
    if not main_frame then buildWindow() end
    main_frame:Show()
    self:reloadData()
end

function BIStAddon:closeMainFrame()
    if BIStAddon.closeSettings then BIStAddon:closeSettings() end
    if main_frame then
        main_frame:StopMovingOrSizing()
        saveWindow()
        main_frame:Hide()
    end
end

function BIStAddon:getMainFrame() return main_frame end

function BIStAddon:initBislists()
    C = BIStAddon.Colors
    class_index = BIStAddon.db.char.class_index or 1
    spec_index = BIStAddon.db.char.spec_index or 1
    if not SlashCmdList["BIST"] then
        SLASH_BIST1 = "/bist"
        SlashCmdList["BIST"] = function(msg)
            local cmd = (msg or ""):lower():match("^%s*(%S+)")
            if not BIStAddon:syncCommand(cmd) then BIStAddon:createMainFrame() end
        end
    end
end

-- The picker belongs to the main window. An invitation is independent so
-- the recipient can answer without opening BISt.
local picker, invitation
local function syncCard(parent, width, height)
    local card = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    card:SetFrameStrata("FULLSCREEN_DIALOG")
    card:SetSize(width, height)
    card:SetPoint("CENTER")
    card:EnableMouse(true)
    W.skin(card, "frame", 12)
    return card
end

local function buildPicker()
    local overlay = CreateFrame("Frame", nil, main_frame)
    overlay:SetAllPoints(main_frame)
    overlay:SetFrameStrata("DIALOG")
    overlay:EnableMouse(true)
    W.bg(overlay, {0,0,0,0.55})
    local card = syncCard(overlay, 424, 372)
    local title = W.text(card, 16, C.accent, "LEFT")
    title:SetPoint("TOPLEFT", 15, -13)
    W.bind(title, "SyncPlayers")
    local state = W.text(card, 12, C.textSecond, "LEFT")
    state:SetPoint("TOPLEFT", 15, -39)
    state:SetWidth(394)
    local channels = W.text(card, 11, C.textMuted, "LEFT")
    channels:SetPoint("TOPLEFT", 15, -60)
    channels:SetWidth(394)
    local rows = {}
    local page = W.text(card, 12, C.textPrimary)
    page:SetPoint("BOTTOMLEFT", 61, 20)
    local prev, nxt = W.button(card, nil, 36, 24), W.button(card, nil, 36, 24)
    prev.label:SetText("<")
    nxt.label:SetText(">")
    prev:SetPoint("BOTTOMLEFT", 15, 14)
    nxt:SetPoint("BOTTOMLEFT", 126, 14)
    local cancel = W.button(card, "SyncCancel", 122, 24)
    cancel:SetPoint("BOTTOMRIGHT", -15, 14)
    cancel:SetScript("OnClick", function() BIStAddon:cancelSync() end)
    for i=1,5 do
        local row = CreateFrame("Frame", nil, card)
        row:SetSize(394, 46)
        row:SetPoint("TOPLEFT", 15, -82-(i-1)*49)
        W.bg(row, C.rowAlt)
        row.name = W.text(row, 13, C.textPrimary, "LEFT")
        row.name:SetWidth(263)
        row.name:SetWordWrap(false)
        row.name:SetPoint("TOPLEFT", 7, -5)
        row.info = W.text(row, 11, C.textMuted, "LEFT")
        row.info:SetPoint("BOTTOMLEFT", 7, 6)
        row.request = W.button(row, "SyncRequest", 116, 26)
        row.request:SetPoint("RIGHT", -4, 0)
        row.request:SetScript("OnClick", function() BIStAddon:selectSyncPeer(row.peer) end)
        rows[i] = row
    end
    local active, offset = nil, 0
    local function fill()
        local pages = math.max(1, math.ceil(#active.list/5))
        offset = math.max(0, math.min(offset,pages-1))
        page:SetText((offset+1).." / "..pages)
        prev:SetEnabled(offset>0)
        nxt:SetEnabled(offset<pages-1)
        for i,row in ipairs(rows) do
            local peer = active.list[offset*5+i]
            row.peer = peer
            if peer then
                row.name:SetText(peer.name.."  /  "..peer.channel)
                local dates = peer.last
                if peer.first ~= peer.last then dates = peer.first:sub(1,10).." - "..peer.last:sub(1,10) end
                row.info:SetText("BISt "..peer.version.."   /   "..dates)
                row.request:SetEnabled(active.mode=="search")
                row:Show()
            else row:Hide() end
        end
    end
    prev:SetScript("OnClick", function() offset=offset-1 fill() end)
    nxt:SetScript("OnClick", function() offset=offset+1 fill() end)
    card:EnableMouseWheel(true)
    card:SetScript("OnMouseWheel",function(_, delta) offset=offset-delta fill() end)
    function overlay:render(s, message)
        if active~=s then offset=0 end
        active=s
        state:SetText(message or "")
        channels:SetText(s.channels)
        fill()
        self:Show()
    end
    function overlay:clear()
        active=nil
        for _, row in ipairs(rows) do row.peer=nil end
        self:Hide()
    end
    main_frame:HookScript("OnHide",function()
        if active and active.mode=="search" then BIStAddon:cancelSync() end
    end)
    return overlay
end

local function buildInvite()
    local card = syncCard(UIParent, 392, 156)
    local title = W.text(card, 16, C.accent)
    title:SetPoint("TOP", 0, -14)
    W.bind(title, "SyncInvite")
    card.sender = W.text(card, 14, C.textPrimary)
    card.sender:SetPoint("TOP", 0, -42)
    card.sender:SetWidth(364)
    local question = W.text(card, 12, C.textSecond)
    question:SetPoint("TOP", 0, -72)
    question:SetWidth(360)
    W.bind(question, "SyncQuestion")
    local yes, no = W.button(card,"SyncYes",160,26), W.button(card,"SyncNo",160,26)
    yes:SetPoint("BOTTOMLEFT", 24, 14)
    no:SetPoint("BOTTOMRIGHT", -24, 14)
    yes:SetScript("OnClick",function() BIStAddon:answerSync(true) end)
    no:SetScript("OnClick",function() BIStAddon:answerSync(false) end)
    return card
end

function BIStAddon:drawSync(s,message)
    if s and (s.mode=="search" or s.mode=="waiting") and main_frame then
        W.closeDropdown()
        picker = picker or buildPicker()
        picker:render(s,message)
    elseif picker and picker:IsShown() then picker:clear() end
    if s and s.mode=="invite" then
        W.closeDropdown()
        invitation = invitation or buildInvite()
        invitation.sender:SetText(s.peer.name.."  /  "..s.peer.channel)
        invitation:Show()
    elseif invitation then invitation:Hide() end
end
