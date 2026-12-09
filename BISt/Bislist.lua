BIStAddon = BIStAddon or {}
local W = BIStAddon.Widgets
local C

local main_frame
local classDD, specDD, phaseDD
local scroll, content
local statusText
local emptyText
local drawGeneration = 0

local class_index, spec_index, phase_index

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
    btn.rim = W.tile(btn)
    btn.tex = btn:CreateTexture(nil, "ARTWORK")
    btn.tex:SetPoint("TOPLEFT", 2, -2)
    btn.tex:SetPoint("BOTTOMRIGHT", -2, 2)
    btn.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    W.roundIcon(btn, btn.tex, true)
    btn.check = btn:CreateTexture(nil, "OVERLAY")
    btn.check:SetSize(18, 18)
    btn.check:SetPoint("BOTTOMRIGHT", 3, -3)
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

local function clearItem(btn)
    btn.tex:SetTexture(nil)
    btn.check:Hide()
    btn.boe:Hide()
    W.color(btn.rim, "SetVertexColor", C.border)
    btn:SetScript("OnEnter", nil)
    btn:SetScript("OnLeave", nil)
    btn:SetScript("OnClick", nil)
end

-- GetItemInfo was removed from the global namespace on the modern engine
-- (WoW Forever 5.5.4); it now lives under C_Item. Fall back to the old global
-- for older clients. Returns the full GetItemInfo tuple as a table.
local function itemInfo(item_id)
    if C_Item and C_Item.GetItemInfo then return { C_Item.GetItemInfo(item_id) } end
    if GetItemInfo then return { GetItemInfo(item_id) } end
    return {}
end

local function fillItemButton(btn, item_id, withCheck)
    clearItem(btn)
    btn.itemID = item_id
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
        if withCheck then btn.check:Show() end
        btn:SetScript("OnClick", function() if link then SetItemRef(link, link, "LeftButton") end end)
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
    local ph = BISt_phases and BISt_phases[phase_index]
    return cl.name, sp, ph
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
            fillItemButton(btn, id, BISt_char_equipment[id] ~= nil)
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

local function drawSpecData()
    if not content then return end
    drawGeneration = drawGeneration + 1
    resetPools()
    local class_name, spec_name, phase_name = currentNames()
    if not class_name or not spec_name or not phase_name then
        content:SetHeight(1); if scroll then scroll.updateThumb() end; return
    end
    local source = BIStAddon.db.char.data_source
    local key = table.concat({source, class_name, spec_name, phase_name}, "|")
    local stamp = BIStAddon.liveDates[key]
    local check = BIStChecks and BIStChecks[key]
    local header = BISt_source_to_name[source]
    if check == "network" then
        header = header .. " - сайт недоступен"
    elseif check == "format" then
        header = header .. " - ошибка списка"
    end
    local checked = stamp and ("Проверено " .. stamp:gsub("^(%d%d%d%d)%-(%d%d)%-(%d%d)", "%3.%2.%1")) or "Ещё нет данных"
    statusText:SetText(header .. "\n" .. checked)
    local slots = BISt_bislists[class_name]
        and BISt_bislists[class_name][spec_name]
        and BISt_bislists[class_name][spec_name][phase_name]
    if not slots then
        if phase_name == "Budget" and stamp then
            emptyText:SetText("У источника нет бюджетного комплекта для этого спека.")
        else
            emptyText:SetText("Нажми «Импорт JSON» или «Обновить».")
        end
        emptyText:Show()
        content:SetHeight(1)
        scroll.updateThumb()
        return
    end
    emptyText:Hide()

    local row, height = 0, 0
    for _, slot in ipairs(slots) do
        if slot[1] and slot[1] ~= -1 then
            local top = -height
            local rowHeight = ROW_H + (#slot > 6 and 17 or 0)
            if row % 2 == 1 then
                local z = getZebra()
                z:ClearAllPoints()
                z:SetPoint("TOPLEFT", content, "TOPLEFT", 0, top)
                z:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, top)
                z:SetHeight(rowHeight)
            end
            local lbl = getLabel()
            lbl:SetText(slot.slot_name or "")
            lbl:ClearAllPoints()
            lbl:SetPoint("LEFT", content, "TOPLEFT", PAD, top - ROW_H / 2)
            lbl:SetJustifyH("LEFT")

            local ex = ENH_X
            for _, enh in ipairs(slot.enhs or {}) do
                if (enh.type == "item" or enh.type == "spell") and enh.id and enh.id > 0 and ex < ITEMS_X - 14 then
                    local eb = getEnhIcon()
                    eb:ClearAllPoints()
                    eb:SetPoint("TOPLEFT", content, "TOPLEFT", ex, top - (ROW_H - 16) / 2)
                    if enh.type == "item" then fillEnhItem(eb, enh.id) else fillEnhSpell(eb, enh.id) end
                    ex = ex + 20
                end
            end

            drawItems(slot, top, row)
            height = height + rowHeight
            row = row + 1
        end
    end
    content:SetHeight(math.max(height, 1))
    if scroll then scroll.updateThumb() end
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
            text = cl.name, value = ci,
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
            text = sp, value = si,
            icon = BISt_spec_icons[cl.name] and BISt_spec_icons[cl.name][sp],
        }
    end
    return opts
end

local function phaseOptions()
    local opts = {}
    for pi, ph in ipairs(BISt_phases or {}) do
        opts[#opts + 1] = { text = BISt_phase_labels[ph], value = pi }
    end
    return opts
end

local function refreshHighlightBtn()
    -- Highlight mode is configured in the settings panel; nothing to update here.
end

local function saveSelection()
    BIStAddon.db.char.class_index = class_index
    BIStAddon.db.char.spec_index = spec_index
    BIStAddon.db.char.phase_index = phase_index
end

local function clampSelection()
    if not BISt_classes[class_index] then class_index = 1 end
    local cl = BISt_classes[class_index]
    if not cl.specs[spec_index] then spec_index = 1 end
    if not (BISt_phases and BISt_phases[phase_index]) then phase_index = 1 end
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

    phaseDD.label:ClearAllPoints()
    phaseDD.label:SetPoint("LEFT", 9, 0)
    phaseDD.label:SetPoint("RIGHT", phaseDD.chev, "LEFT", -5, 0)

    classDD:SetOnChange(function(ci)
        if ci == class_index then return end
        class_index = ci; spec_index = 1
        specDD:SetOptions(specOptions(ci)); specDD:SetValue(1); specDD:SetDisabled(false)
        saveSelection(); drawSpecData()
    end)
    specDD:SetOnChange(function(si) spec_index = si; saveSelection(); drawSpecData() end)
    phaseDD:SetOnChange(function(pi)
        phase_index = pi
        saveSelection()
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
        local fs = W.text(gh, 11, C.textMuted); fs:SetText(txt)
        fs:SetPoint("LEFT", gh, "LEFT", x, 0)
        if justify then fs:SetJustifyH(justify) end
        return fs
    end
    ghLabel("Slot", PAD)
    ghLabel("Enh", ENH_X)
    W.color(ghLabel("Предметы по приоритету", cellX(1)), "SetTextColor", C.accent)
    local ghbot = gh:CreateTexture(nil, "BORDER")
    W.color(ghbot, "SetColorTexture", C.border, 0.6)
    ghbot:SetPoint("BOTTOMLEFT"); ghbot:SetPoint("BOTTOMRIGHT"); ghbot:SetHeight(1)

    -- footer
    local footer = CreateFrame("Frame", nil, f)
    footer:SetPoint("BOTTOMLEFT", 2, 2); footer:SetPoint("BOTTOMRIGHT", -2, 2); footer:SetHeight(32)
    local ftop = footer:CreateTexture(nil, "BORDER")
    W.color(ftop, "SetColorTexture", C.border)
    ftop:SetPoint("TOPLEFT"); ftop:SetPoint("TOPRIGHT"); ftop:SetHeight(1)
    statusText = W.text(footer, 11, C.textMuted)
    statusText:SetPoint("LEFT", 12, 0)
    local updateButton = W.button(footer, "Обновить", 92, 22)
    updateButton:SetPoint("RIGHT", -28, 0)
    local importButton = W.button(footer, "Импорт JSON", 98, 22)
    importButton:SetPoint("RIGHT", updateButton, "LEFT", -5, 0)
    importButton:SetScript("OnClick", function()
        BIStAddon:openJSONImport(f)
    end)
    statusText:SetPoint("RIGHT", importButton, "LEFT", -5, 0)
    statusText:SetJustifyH("LEFT")
    if updateButton.SetMotionScriptsWhileDisabled then updateButton:SetMotionScriptsWhileDisabled(true) end
    f.refreshUpdateButton = function()
        local available = BIStAddon:hasWindowUpdate()
        updateButton:SetEnabled(available)
        updateButton.disabled = not available
        updateButton.label:SetText(available and "Обновить" or BIStAddon.windowCheckLabel or "Нет новых")
        updateButton:SetAlpha(available and 1 or 0.5)
    end
    updateButton:SetScript("OnClick", function()
        BIStAddon:forceUpdate()
    end)
    updateButton:HookScript("OnEnter", BIStAddon.showHelperTooltip)
    updateButton:HookScript("OnLeave", BIStAddon.hideHelperTooltip)
    -- Pin the frame to its current top-left corner so vertical sizing keeps the
    -- top edge fixed (a CENTER-anchored frame would resize from the middle).
    local function anchorTopLeft()
        local l, t = f:GetLeft(), f:GetTop()
        if not l or not t then return end
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
    end

    local grip = CreateFrame("Button", nil, footer)
    grip:SetSize(16, 16); grip:SetPoint("RIGHT", -6, 0)
    local gripTex = grip:CreateTexture(nil, "ARTWORK")
    gripTex:SetSize(12, 12); gripTex:SetPoint("CENTER")
    gripTex:SetTexture("Interface\\AddOns\\BISt\\icons\\grip.tga")
    W.color(gripTex, "SetVertexColor", C.textMuted)
    grip:SetScript("OnEnter", function() gripTex:SetVertexColor(0.70, 0.70, 0.74, 1) end)
    grip:SetScript("OnLeave", function() gripTex:SetVertexColor(C.textMuted[1], C.textMuted[2], C.textMuted[3], 1) end)
    grip:SetScript("OnMouseDown", function() anchorTopLeft(); f:StartSizing("BOTTOM") end)
    grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); saveWindow(); if scroll then scroll.updateThumb() end end)

    -- scroll
    scroll = W.scroll(f)
    scroll:SetPoint("TOPLEFT", gh, "BOTTOMLEFT", 0, -2)
    scroll:SetPoint("BOTTOMRIGHT", footer, "TOPRIGHT", -4, 2)
    content = scroll.content
    emptyText = W.text(scroll, 14, C.textSecond, "CENTER")
    emptyText:SetPoint("CENTER", scroll, "CENTER")
    emptyText:SetWidth(WIDTH - 48)
    emptyText:Hide()
    content:SetWidth(WIDTH - 6)

    f:HookScript("OnSizeChanged", function() if scroll then scroll.updateThumb() end end)
end

function BIStAddon:reloadData()
    if not BISt_classes then return end
    class_index = BIStAddon.db.char.class_index or 1
    spec_index = BIStAddon.db.char.spec_index or 1
    phase_index = BIStAddon.db.char.phase_index or 1
    clampSelection()
    self:selectDataset()
    if main_frame then
        classDD:SetOptions(classOptions()); classDD:SetValue(class_index)
        specDD:SetOptions(specOptions(class_index)); specDD:SetValue(spec_index); specDD:SetDisabled(false)
        phaseDD:SetOptions(phaseOptions()); phaseDD:SetValue(phase_index)
        refreshHighlightBtn()
        if main_frame.refreshSource then main_frame.refreshSource() end
        main_frame.refreshUpdateButton()
        drawSpecData()
    end
end

function BIStAddon:createMainFrame()
    if main_frame and main_frame:IsShown() then
        self:closeMainFrame()
        return
    end
    self:checkWindowLists()
    if not main_frame then buildWindow() end
    self:reloadData()
    main_frame:Show()
end

function BIStAddon:closeMainFrame()
    W.closeDropdown()
    if BIStAddon.closeSettings then BIStAddon:closeSettings() end
    if main_frame then
        main_frame:StopMovingOrSizing()
        BIStAddon.hideHelperTooltip()
        saveWindow()
        main_frame:Hide()
    end
end

function BIStAddon:getMainFrame() return main_frame end

function BIStAddon:setHighlightMode(mode)
    BIStAddon.db.char.highlight_mode = mode
    refreshHighlightBtn()
end

function BIStAddon:setFilterMode(mode)
    BIStAddon.db.char.filter_mode = mode
end

function BIStAddon:initBislists()
    C = BIStAddon.Colors
    class_index = BIStAddon.db.char.class_index or 1
    spec_index = BIStAddon.db.char.spec_index or 1
    phase_index = BIStAddon.db.char.phase_index or 1
    if not SlashCmdList["BIST"] then
        SLASH_BIST1 = "/bist"
        SlashCmdList["BIST"] = function() BIStAddon:createMainFrame() end
    end
end
