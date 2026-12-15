-- Lightweight custom UI widgets (replaces AceGUI). Pure WoW API, no libraries.
BIStAddon = BIStAddon or {}
local W = BIStAddon.Widgets

W.fontPath = "Interface\\AddOns\\BISt\\fonts\\PT_Serif-Web-Regular.ttf"

W.art = "Interface\\AddOns\\BISt\\icons\\"
W.addonIcon = W.art .. "gnome.tga"
local C = BIStAddon.Colors

local sizes, labels = {}, {}
local function fontFor(code)
    if code == "koKR" or code == "zhCN" or code == "zhTW" then
        return "Interface\\AddOns\\BISt\\fonts\\cjk\\" .. code .. ".ttf"
    end
    return W.fontPath
end

function W.bind(fs, key)
    labels[fs] = key
    fs:SetText(BIStAddon.L[key])
end

function W.refreshLanguage()
    W.activeFont = fontFor(BIStAddon.locale)
    for fs, size in pairs(sizes) do fs:SetFont(W.activeFont, size, "") end
    for fs, key in pairs(labels) do fs:SetText(BIStAddon.L[key]) end
end

local function optionLabel(label, opt, width)
    -- Native language names must be readable even on a different client.
    local path = fontFor(opt.language or BIStAddon.locale)
    local size = sizes[label]
    label:SetFont(path, size, "")
    label:SetText(opt.text or "")
    if width and label.GetUnboundedStringWidth then
        local needed = label:GetUnboundedStringWidth()
        if needed > width then
            label:SetFont(path, math.max(10, math.floor(size * width / needed)), "")
        end
    end
end

local function text(parent, size, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    sizes[fs] = size or 13
    fs:SetFont(W.activeFont or W.fontPath, sizes[fs], "")
    color = color or C.textPrimary
    W.color(fs, "SetTextColor", color)
    if justify then fs:SetJustifyH(justify) end
    return fs
end
W.text = text

-- Only the middle stretches. The painted bevels keep their radius as the
-- player resizes the window, or opens a dropdown with fewer choices.
local uv = { 0, 0.25, 0.75, 1 }
local horizontal = { "LEFT", "LEFT", "RIGHT", "RIGHT" }
local vertical = { "TOP", "TOP", "BOTTOM", "BOTTOM" }
local offsets = { 0, 1, -1, 0 }
local skins, headers, tiles, itemMasks = {}, {}, {}, {}
local white = "Interface\\Buttons\\WHITE8X8"
local tooltipBorder = "Interface\\Tooltips\\UI-Tooltip-Border"
local dialogBorder = "Interface\\DialogFrame\\UI-DialogBox-Border"
local backdrops = {
    flat = {bgFile=white, edgeFile=white, edgeSize=1},
    rounded = {bgFile=white, edgeFile=tooltipBorder, edgeSize=9, insets={left=2,right=2,top=2,bottom=2}},
    bronze = {bgFile=white, edgeFile=dialogBorder, edgeSize=18, insets={left=4,right=4,top=4,bottom=4}},
}

local function makeOriginalSkin(frame, radius)
    frame.skinParts = {}
    for row = 1, 3 do
        for col = 1, 3 do
            local piece = frame:CreateTexture(nil, "BACKGROUND")
            piece:SetTexCoord(uv[col], uv[col+1], uv[row], uv[row+1])
            piece:SetPoint("TOPLEFT", frame, vertical[row] .. horizontal[col],
                offsets[col] * radius, -offsets[row] * radius)
            piece:SetPoint("BOTTOMRIGHT", frame, vertical[row+1] .. horizontal[col+1],
                offsets[col+1] * radius, -offsets[row+1] * radius)
            frame.skinParts[#frame.skinParts + 1] = piece
        end
    end
end

local function paintSkin(frame)
    local style = skins[frame]
    local brightness = frame.bistBrightness or 1
    if W.theme == "original" then
        frame:SetBackdrop(nil)
        local file = W.art .. style .. ".tga"
        for _, piece in ipairs(frame.skinParts) do
            piece:SetTexture(file)
            piece:SetVertexColor(brightness, brightness, brightness)
            piece:Show()
        end
        return
    end
    for _, piece in ipairs(frame.skinParts) do piece:Hide() end
    local backdrop = backdrops.rounded
    if W.theme == "elvui" then backdrop = backdrops.flat
    elseif W.theme == "forever" and style == "frame" then backdrop = backdrops.bronze end
    frame:SetBackdrop(backdrop)
    local color = C.control
    if style == "frame" then color = C.window elseif style == "active" then color = C.accent end
    frame:SetBackdropColor(color[1]*brightness, color[2]*brightness, color[3]*brightness, 1)
    frame:SetBackdropBorderColor(C.border[1], C.border[2], C.border[3], 1)
end

function W.skin(frame, style, radius)
    if not frame.skinParts then makeOriginalSkin(frame, radius) end
    skins[frame] = style
    paintSkin(frame)
end

function W.header(texture)
    headers[texture] = true
    if W.theme == "original" then texture:SetTexture(W.art .. "enamel.tga")
    else texture:SetColorTexture(unpack(C.header)) end
end

local function paintTile(texture)
    texture:SetTexture(W.theme == "elvui" and white or W.art .. "round.tga")
end

local function applyItemMask(texture, info)
    local rounded = W.theme ~= "elvui"
    if info.attached == rounded then return end
    if rounded then texture:AddMaskTexture(info.mask) else texture:RemoveMaskTexture(info.mask) end
    info.attached = rounded
end

function W.refreshSurfaces()
    for frame in pairs(skins) do paintSkin(frame) end
    for texture in pairs(headers) do W.header(texture) end
    for texture in pairs(tiles) do paintTile(texture) end
    for texture, info in pairs(itemMasks) do applyItemMask(texture, info) end
end

local function controlHover(frame)
    local function tint(self, value)
        self.bistBrightness = value
        paintSkin(self)
    end
    tint(frame, 0.86)
    frame:HookScript("OnEnter", function(self) if not self.disabled then tint(self, 1) end end)
    frame:HookScript("OnLeave", function(self) tint(self, 0.86) end)
end

function W.reveal(frame)
    local group = frame:CreateAnimationGroup()
    local fade = group:CreateAnimation("Alpha")
    fade:SetFromAlpha(0)
    fade:SetToAlpha(1)
    fade:SetDuration(0.13)
    fade:SetSmoothing("OUT")
    frame:HookScript("OnShow", function() group:Play() end)
    frame:HookScript("OnHide", function() group:Stop() end)
    if frame:IsShown() then group:Play() end
end

function W.roundIcon(frame, texture, isItem)
    local mask = frame:CreateMaskTexture()
    mask:SetTexture(W.art .. "round.tga", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(texture)
    if isItem then
        local info = {mask=mask, attached=false}
        itemMasks[texture] = info
        applyItemMask(texture, info)
    else
        texture:AddMaskTexture(mask)
    end
end

-- Solid background on a frame.
function W.bg(frame, color)
    local t = frame:CreateTexture(nil, "BACKGROUND")
    t:SetAllPoints(frame)
    W.color(t, "SetColorTexture", color)
    frame.bgTex = t
    return t
end

-- A single rounded rim behind the masked item art carries its rarity color.
function W.tile(frame)
    local rim = frame:CreateTexture(nil, "BACKGROUND")
    rim:SetAllPoints(frame)
    tiles[rim] = true
    paintTile(rim)
    W.color(rim, "SetVertexColor", C.border)
    local well = frame:CreateTexture(nil, "BORDER")
    well:SetPoint("TOPLEFT", 1, -1)
    well:SetPoint("BOTTOMRIGHT", -1, 1)
    tiles[well] = true
    paintTile(well)
    W.color(well, "SetVertexColor", C.window)
    return rim
end

-- A text/icon button with hover.
function W.button(parent, label, width, height)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(width or 90, height or 28)
    W.skin(b, "control", 7)
    controlHover(b)
    b.label = text(b, 13, C.textPrimary)
    b.label:SetPoint("CENTER")
    if label then W.bind(b.label, label) end
    return b
end

-- A borderless, transparent icon button with a subtle hover fill (header controls).
function W.iconButton(parent, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size or 24, size or 24)
    local hover = b:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints(b)
    hover:SetTexture(W.art .. "round.tga")
    W.color(hover, "SetVertexColor", C.panelHover)
    hover:Hide()
    b.hover = hover
    b:SetScript("OnEnter", function(self) self.hover:Show() end)
    b:SetScript("OnLeave", function(self) self.hover:Hide() end)
    return b
end

-- ----------------------------------------------------------------------- --
-- Dropdown
-- ----------------------------------------------------------------------- --

local openList = nil

local function ensureList()
    if W._list then return W._list end
    local closer = CreateFrame("Button", nil, UIParent)
    closer:SetAllPoints(UIParent)
    closer:SetFrameStrata("FULLSCREEN_DIALOG")
    closer:Hide()
    closer:SetScript("OnClick", function() W.closeDropdown() end)
    W._closer = closer

    local list = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    list:SetFrameStrata("FULLSCREEN_DIALOG")
    list:SetFrameLevel(closer:GetFrameLevel() + 10)
    list:SetClampedToScreen(true)
    W.skin(list, "frame", 9)
    list:Hide()
    W.reveal(list)
    list.buttons = {}
    W._list = list
    return list
end

function W.closeDropdown()
    if W._list then W._list:Hide() end
    if W._closer then W._closer:Hide() end
    openList = nil
end

local function listButton(list, i)
    local b = list.buttons[i]
    if b then return b end
    b = CreateFrame("Button", nil, list)
    b:SetHeight(26)
    -- Highlight sits in BACKGROUND (below the OVERLAY label) so text stays readable.
    b.hl = b:CreateTexture(nil, "BACKGROUND")
    b.hl:SetPoint("TOPLEFT", 1, 0)
    b.hl:SetPoint("BOTTOMRIGHT", -1, 0)
    W.color(b.hl, "SetColorTexture", C.panelHover)
    b.hl:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16)
    b.icon:SetPoint("LEFT", 8, 0)
    b.label = text(b, 13, C.textPrimary)
    b.label:SetPoint("LEFT", b.icon, "RIGHT", 7, 0)
    b.label:SetPoint("RIGHT", -8, 0)
    b.label:SetJustifyH("LEFT")
    b:SetScript("OnEnter", function(self) self.hl:Show() end)
    b:SetScript("OnLeave", function(self) if not self.selected then self.hl:Hide() end end)
    list.buttons[i] = b
    return b
end

local function openDropdownList(dd)
    local list = ensureList()
    local opts = dd.options or {}
    local width = math.max(dd:GetWidth(), dd.menuWidth or 120)
    for _, b in ipairs(list.buttons) do b:Hide() end
    local y = -4
    for i, opt in ipairs(opts) do
        local b = listButton(list, i)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, y)
        b:SetWidth(width)
        if opt.icon then b.icon:SetTexture(opt.icon); b.icon:Show() else b.icon:Hide() end
        optionLabel(b.label, opt)
        local col = opt.color or C.textPrimary
        W.color(b.label, "SetTextColor", col)
        b.selected = (opt.value == dd.value)
        if b.selected then b.hl:Show() else b.hl:Hide() end
        b:SetScript("OnClick", function()
            dd:SetValue(opt.value)
            W.closeDropdown()
            if dd.onChange then dd.onChange(opt.value) end
        end)
        b:Show()
        y = y - 26
    end
    list:SetWidth(width)
    list:SetHeight(math.max((-y) + 4, 30))
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -3)
    W._closer:Show()
    list:Show()
    openList = dd
end

function W.dropdown(parent, width, height)
    local dd = CreateFrame("Button", nil, parent, "BackdropTemplate")
    dd:SetSize(width or 150, height or 30)
    W.skin(dd, "control", 8)
    controlHover(dd)
    dd.icon = dd:CreateTexture(nil, "ARTWORK")
    dd.icon:SetSize(16, 16)
    dd.icon:SetPoint("LEFT", 9, 0)
    dd.label = text(dd, 13, C.textPrimary)
    dd.label:SetPoint("LEFT", dd.icon, "RIGHT", 7, 0)
    dd.label:SetJustifyH("LEFT")
    dd.chev = dd:CreateTexture(nil, "ARTWORK")
    dd.chev:SetSize(11, 11)
    dd.chev:SetTexture("Interface\\AddOns\\BISt\\icons\\chevron.tga")
    W.color(dd.chev, "SetVertexColor", C.accent)
    dd.chev:SetPoint("RIGHT", -8, 0)
    dd.label:SetPoint("RIGHT", dd.chev, "LEFT", -6, 0)
    dd.options = {}

    function dd:SetOptions(opts) self.options = opts or {} end

    function dd:SetValue(value)
        self.value = value
        for _, opt in ipairs(self.options) do
            if opt.value == value then
                if opt.icon then self.icon:SetTexture(opt.icon); self.icon:Show() else self.icon:Hide() end
                local width = self:GetWidth() - (opt.icon and 57 or 34)
                optionLabel(self.label, opt, width)
                if opt.icon then
                    local long = self.label.GetUnboundedStringWidth and self.label:GetUnboundedStringWidth() > width
                    self.label:ClearAllPoints()
                    self.label:SetPoint("LEFT", self, "LEFT", long and 9 or 32, 0)
                    self.label:SetPoint("RIGHT", self.chev, "LEFT", -6, 0)
                    if long then
                        self.icon:Hide()
                        optionLabel(self.label, opt, width + 23)
                    end
                end
                local col = opt.color or C.textPrimary
                W.color(self.label, "SetTextColor", col)
                return
            end
        end
    end

    function dd:SetOnChange(fn) self.onChange = fn end
    function dd:SetDisabled(flag)
        self.disabled = flag
        self:SetAlpha(flag and 0.5 or 1)
        if flag then self:Disable() else self:Enable() end
    end

    dd:SetScript("OnClick", function(self)
        if self.disabled then return end
        if openList == self then W.closeDropdown() else openDropdownList(self) end
    end)
    return dd
end

-- ----------------------------------------------------------------------- --
-- Checkbox + radio (for settings)
-- ----------------------------------------------------------------------- --

function W.checkbox(parent, label)
    local cb = CreateFrame("Button", nil, parent)
    cb:SetHeight(20)
    local box = CreateFrame("Frame", nil, cb, "BackdropTemplate")
    box:SetSize(16, 16)
    box:SetPoint("LEFT")
    W.skin(box, "control", 4)
    cb.check = box:CreateTexture(nil, "OVERLAY")
    cb.check:SetSize(9, 9)
    cb.check:SetPoint("CENTER")
    cb.check:SetTexture(W.art .. "round.tga")
    W.color(cb.check, "SetVertexColor", C.accent)
    cb.check:Hide()
    cb.box = box
    cb.label = text(cb, 13, C.textPrimary)
    cb.label:SetPoint("LEFT", box, "RIGHT", 9, 0)
    cb.label:SetJustifyH("LEFT")
    if label then W.bind(cb.label, label) end
    cb:SetWidth(292)
    function cb:SetChecked(v) self.checked = v; if v then self.check:Show() else self.check:Hide() end end
    function cb:SetOnClick(fn) self.onClick = fn end
    cb:SetScript("OnClick", function(self)
        self:SetChecked(not self.checked)
        if self.onClick then self.onClick(self.checked) end
    end)
    return cb
end

function W.radio(parent, label)
    local rb = CreateFrame("Button", nil, parent)
    rb:SetHeight(22)
    local dot = CreateFrame("Frame", nil, rb, "BackdropTemplate")
    dot:SetSize(15, 15)
    dot:SetPoint("LEFT")
    W.skin(dot, "control", 7)
    rb.fill = dot:CreateTexture(nil, "OVERLAY")
    rb.fill:SetPoint("CENTER")
    rb.fill:SetSize(7, 7)
    rb.fill:SetTexture(W.art .. "round.tga")
    W.color(rb.fill, "SetVertexColor", C.accent)
    rb.fill:Hide()
    rb.label = text(rb, 13, C.textPrimary)
    rb.label:SetPoint("LEFT", dot, "RIGHT", 9, 0)
    if label then W.bind(rb.label, label) end
    rb:SetWidth(240)
    function rb:SetSelected(v) self.selected = v; if v then self.fill:Show() else self.fill:Hide() end end
    function rb:SetOnClick(fn) self.onClick = fn end
    rb:SetScript("OnClick", function(self) if self.onClick then self.onClick() end end)
    return rb
end

-- ----------------------------------------------------------------------- --
-- Scroll area: returns scrollframe with .content child; auto mouse wheel.
-- ----------------------------------------------------------------------- --

function W.scroll(parent)
    local sf = CreateFrame("ScrollFrame", nil, parent)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(1, 1)
    sf:SetScrollChild(content)
    sf.content = content

    local thumb = CreateFrame("Frame", nil, sf)
    thumb:SetWidth(4)
    W.bg(thumb, C.border)
    thumb:Hide()
    sf.thumb = thumb

    local function update()
        local h = sf:GetHeight()
        local ch = content:GetHeight()
        -- Clamp any leftover scroll offset (e.g. after the window is enlarged).
        local maxScrollNow = math.max(ch - h, 0)
        if sf:GetVerticalScroll() > maxScrollNow then sf:SetVerticalScroll(maxScrollNow) end
        if ch <= h or h <= 0 then thumb:Hide(); return end
        local cur = sf:GetVerticalScroll()
        local ratio = h / ch
        thumb:SetHeight(math.max(h * ratio, 20))
        thumb:ClearAllPoints()
        local track = h - thumb:GetHeight()
        local maxScroll = ch - h
        local y = (maxScroll > 0) and (cur / maxScroll) * track or 0
        thumb:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, -y)
        thumb:Show()
    end
    sf.updateThumb = update

    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(self, delta)
        local h = self:GetHeight()
        local ch = content:GetHeight()
        local maxScroll = math.max(ch - h, 0)
        local new = self:GetVerticalScroll() - delta * 40
        if new < 0 then new = 0 elseif new > maxScroll then new = maxScroll end
        self:SetVerticalScroll(new)
        update()
    end)
    content:SetScript("OnSizeChanged", update)
    sf:SetScript("OnSizeChanged", function(self)
        content:SetWidth(self:GetWidth())
        update()
    end)
    return sf
end
