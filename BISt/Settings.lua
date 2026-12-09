BIStAddon = BIStAddon or {}

local function build(mf)
    local W = BIStAddon.Widgets
    local C = BIStAddon.Colors
    local db = BIStAddon.db.char

    local overlay = CreateFrame("Frame", nil, mf)
    overlay:SetAllPoints(mf)
    overlay:EnableMouse(true)
    overlay:SetFrameStrata("DIALOG")
    W.bg(overlay, { 0, 0, 0, 0.55 })

    local card = CreateFrame("Frame", nil, overlay, "BackdropTemplate")
    W.skin(card, "frame", 13)
    W.reveal(overlay)
    card:SetSize(320, 320)
    card:SetPoint("CENTER")

    local titleBar = CreateFrame("Frame", nil, card)
    local enamel = titleBar:CreateTexture(nil, "BACKGROUND")
    enamel:SetAllPoints()
    W.header(enamel)
    titleBar:SetPoint("TOPLEFT", 2, -2); titleBar:SetPoint("TOPRIGHT", -2, -2); titleBar:SetHeight(34)
    local tbot = titleBar:CreateTexture(nil, "BORDER")
    W.color(tbot, "SetColorTexture", C.border)
    tbot:SetPoint("BOTTOMLEFT"); tbot:SetPoint("BOTTOMRIGHT"); tbot:SetHeight(1)
    local title = W.text(titleBar, 15, C.accent); title:SetPoint("LEFT", 12, 0); title:SetText("Настройки")
    local close = W.button(titleBar, "x", 24, 24); close:SetPoint("RIGHT", -6, 0)
    close:SetScript("OnClick", function() BIStAddon:closeSettings() end)

    local y = -46
    local function sectionLabel(txt)
        local fs = W.text(card, 12, C.accent); fs:SetText(txt)
        fs:SetPoint("TOPLEFT", 14, y); y = y - 20
    end

    local function makeRadioGroup(radios, onSelect)
        return function(mode, label)
            local rb = W.radio(card, label)
            rb:SetPoint("TOPLEFT", 16, y); y = y - 24
            rb:SetOnClick(function()
                onSelect(mode)
                for m, r in pairs(radios) do r:SetSelected(m == mode) end
            end)
            radios[mode] = rb
        end
    end

    local themeLabel = W.text(card, 13, C.textPrimary)
    themeLabel:SetPoint("TOPLEFT", 14, y - 6)
    themeLabel:SetText("Тема окна")
    local theme = W.dropdown(card, 192, 28)
    theme:SetPoint("TOPRIGHT", -14, y)
    theme.label:ClearAllPoints()
    theme.label:SetPoint("LEFT", 9, 0)
    theme.label:SetPoint("RIGHT", theme.chev, "LEFT", -5, 0)
    theme:SetOptions(W.themeOptions)
    theme:SetOnChange(function(id) BIStAddon:setTheme(id) end)
    y = y - 40

    sectionLabel("Highlight in tooltips")
    local hlRadios = {}
    local hlRadio = makeRadioGroup(hlRadios, function(m) BIStAddon:setHighlightMode(m) end)
    hlRadio("none", "None")
    hlRadio("class", "Your class")
    hlRadio("spec", "Current spec(s) (experimental)")

    y = y - 8

    sectionLabel("Filter in tooltips")
    local flRadios = {}
    local flRadio = makeRadioGroup(flRadios, function(m) BIStAddon:setFilterMode(m) end)
    flRadio("none", "None")
    flRadio("class", "Your class")
    flRadio("spec", "Current spec(s) (experimental)")

    y = y - 6
    local div = card:CreateTexture(nil, "ARTWORK")
    W.color(div, "SetColorTexture", C.border)
    div:SetPoint("TOPLEFT", 14, y); div:SetPoint("TOPRIGHT", -14, y); div:SetHeight(1)
    y = y - 12

    local function makeCheck(label, getFn, setFn)
        local cb = W.checkbox(card, label)
        cb:SetPoint("TOPLEFT", 16, y); y = y - 26
        cb:SetChecked(getFn())
        cb:SetOnClick(setFn)
        return cb
    end

    local cbMinimap = makeCheck("Show minimap icon",
        function() return db.minimap_icon end,
        function(v) BIStAddon:setMinimapIcon(v) end)
    local cbClassNames = makeCheck("Hide class names",
        function() return db.filter_class_names end,
        function(v) db.filter_class_names = v end)
    local cbCtrl = makeCheck("Show item tooltips with Ctrl",
        function() return db.tooltip_with_ctrl end,
        function(v) db.tooltip_with_ctrl = v end)

    card:SetHeight(-y + 16)

    overlay.refresh = function()
        theme:SetValue(db.theme)
        for m, r in pairs(hlRadios) do r:SetSelected(m == db.highlight_mode) end
        for m, r in pairs(flRadios) do r:SetSelected(m == db.filter_mode) end
        cbMinimap:SetChecked(db.minimap_icon)
        cbClassNames:SetChecked(db.filter_class_names)
        cbCtrl:SetChecked(db.tooltip_with_ctrl)
    end

    mf.settingsPanel = overlay
    return overlay
end

function BIStAddon:openSettings()
    local mf = BIStAddon:getMainFrame()
    if not mf or not mf:IsShown() then
        BIStAddon:createMainFrame()
        mf = BIStAddon:getMainFrame()
    end
    if not mf then return end
    local panel = mf.settingsPanel
    if not panel then panel = build(mf) end
    panel.refresh()
    panel:Show()
end

function BIStAddon:closeSettings()
    local mf = BIStAddon:getMainFrame()
    if mf and mf.settingsPanel then
        BIStAddon.Widgets.closeDropdown()
        mf.settingsPanel:Hide()
    end
end
