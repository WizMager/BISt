-- Lightweight custom UI widgets (replaces AceGUI). Pure WoW API, no libraries.
BIStAddon = BIStAddon or {}
local W = {}
BIStAddon.Widgets = W

local FONT = STANDARD_TEXT_FONT

W.art = "Interface\\AddOns\\BISt\\icons\\"
W.addonIcon = W.art .. "gnome.tga"
local C = {
    window      = { 0.046, 0.095, 0.157, 1 },
    header      = { 0.075, 0.157, 0.235, 1 },
    panel       = { 0.090, 0.185, 0.272, 1 },
    panelHover  = { 0.165, 0.325, 0.448, 1 },
    border      = { 0.49, 0.405, 0.277, 1 },
    rowAlt      = { 0.13, 0.24, 0.32, 0.47 },
    textPrimary = { 0.96, 0.93, 0.86 },
    textSecond  = { 0.76, 0.84, 0.90 },
    textMuted   = { 0.61, 0.73, 0.81 },
    accent      = { 1.00, 0.83, 0.52 },
    green       = { 0.180, 0.800, 0.439 },
    boe         = { 0.878, 0.627, 0.188 },
}
W.Colors = C
BIStAddon.Colors = C

function W.font(fs, size, flags)
    fs:SetFont(FONT, size or 13, flags)
    return fs
end

local function text(parent, size, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FONT, size or 13)
    color = color or C.textPrimary
    fs:SetTextColor(color[1], color[2], color[3], color[4] or 1)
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
function W.skin(frame, style, radius)
    local file = W.art .. style .. ".tga"
    if frame.skinParts then
        for _, piece in ipairs(frame.skinParts) do piece:SetTexture(file) end
        return
    end
    frame.skinParts = {}
    for row = 1, 3 do
        for col = 1, 3 do
            local piece = frame:CreateTexture(nil, "BACKGROUND")
            piece:SetTexture(file)
            piece:SetTexCoord(uv[col], uv[col+1], uv[row], uv[row+1])
            piece:SetPoint("TOPLEFT", frame, vertical[row] .. horizontal[col],
                offsets[col] * radius, -offsets[row] * radius)
            piece:SetPoint("BOTTOMRIGHT", frame, vertical[row+1] .. horizontal[col+1],
                offsets[col+1] * radius, -offsets[row+1] * radius)
            frame.skinParts[#frame.skinParts + 1] = piece
        end
    end
end

local function controlHover(frame)
    local function tint(self, value)
        for _, piece in ipairs(self.skinParts) do piece:SetVertexColor(value, value, value) end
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

function W.roundIcon(frame, texture)
    local mask = frame:CreateMaskTexture()
    mask:SetTexture(W.art .. "round.tga", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(texture)
    texture:AddMaskTexture(mask)
end

-- Solid background on a frame.
function W.bg(frame, color)
    local t = frame:CreateTexture(nil, "BACKGROUND")
    t:SetAllPoints(frame)
    t:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
    frame.bgTex = t
    return t
end

-- A single rounded rim behind the masked item art carries its rarity color.
function W.tile(frame)
    local rim = frame:CreateTexture(nil, "BACKGROUND")
    rim:SetAllPoints(frame)
    rim:SetTexture(W.art .. "round.tga")
    rim:SetVertexColor(unpack(C.border))
    local well = frame:CreateTexture(nil, "BORDER")
    well:SetPoint("TOPLEFT", 1, -1)
    well:SetPoint("BOTTOMRIGHT", -1, 1)
    well:SetTexture(W.art .. "round.tga")
    well:SetVertexColor(unpack(C.window))
    return rim
end

-- A text/icon button with hover.
function W.button(parent, label, width, height)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 90, height or 28)
    W.skin(b, "control", 7)
    controlHover(b)
    b.label = text(b, 13, C.textPrimary)
    b.label:SetPoint("CENTER")
    if label then b.label:SetText(label) end
    return b
end

-- A borderless, transparent icon button with a subtle hover fill (header controls).
function W.iconButton(parent, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size or 24, size or 24)
    local hover = b:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints(b)
    hover:SetTexture(W.art .. "round.tga")
    hover:SetVertexColor(unpack(C.panelHover))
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

    local list = CreateFrame("Frame", nil, UIParent)
    list:SetFrameStrata("FULLSCREEN_DIALOG")
    list:SetFrameLevel(closer:GetFrameLevel() + 10)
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
    b.hl:SetColorTexture(C.panelHover[1], C.panelHover[2], C.panelHover[3], 1)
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
    local width = math.max(dd:GetWidth(), 120)
    for _, b in ipairs(list.buttons) do b:Hide() end
    local y = -4
    for i, opt in ipairs(opts) do
        local b = listButton(list, i)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, y)
        b:SetWidth(width)
        if opt.icon then b.icon:SetTexture(opt.icon); b.icon:Show() else b.icon:Hide() end
        b.label:SetText(opt.text or "")
        local col = opt.color or C.textPrimary
        b.label:SetTextColor(col[1], col[2], col[3], 1)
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
    local dd = CreateFrame("Button", nil, parent)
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
    dd.chev:SetVertexColor(unpack(C.accent))
    dd.chev:SetPoint("RIGHT", -8, 0)
    dd.label:SetPoint("RIGHT", dd.chev, "LEFT", -6, 0)
    dd.options = {}

    function dd:SetOptions(opts) self.options = opts or {} end

    function dd:SetValue(value)
        self.value = value
        for _, opt in ipairs(self.options) do
            if opt.value == value then
                if opt.icon then self.icon:SetTexture(opt.icon); self.icon:Show() else self.icon:Hide() end
                self.label:SetText(opt.text or "")
                local col = opt.color or C.textPrimary
                self.label:SetTextColor(col[1], col[2], col[3], 1)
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
    local box = CreateFrame("Frame", nil, cb)
    box:SetSize(16, 16)
    box:SetPoint("LEFT")
    W.skin(box, "control", 4)
    cb.check = box:CreateTexture(nil, "OVERLAY")
    cb.check:SetSize(9, 9)
    cb.check:SetPoint("CENTER")
    cb.check:SetTexture(W.art .. "round.tga")
    cb.check:SetVertexColor(unpack(C.accent))
    cb.check:Hide()
    cb.box = box
    cb.label = text(cb, 13, C.textPrimary)
    cb.label:SetPoint("LEFT", box, "RIGHT", 9, 0)
    cb.label:SetJustifyH("LEFT")
    if label then cb.label:SetText(label) end
    cb:SetWidth(240)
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
    local dot = CreateFrame("Frame", nil, rb)
    dot:SetSize(15, 15)
    dot:SetPoint("LEFT")
    W.skin(dot, "control", 7)
    rb.fill = dot:CreateTexture(nil, "OVERLAY")
    rb.fill:SetPoint("CENTER")
    rb.fill:SetSize(7, 7)
    rb.fill:SetTexture(W.art .. "round.tga")
    rb.fill:SetVertexColor(unpack(C.accent))
    rb.fill:Hide()
    rb.label = text(rb, 13, C.textPrimary)
    rb.label:SetPoint("LEFT", dot, "RIGHT", 9, 0)
    if label then rb.label:SetText(label) end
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
