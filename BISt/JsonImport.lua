local addon = BIStAddon
local L = addon.L
local fields = {format=true, class=true, spec=true, phase=true, checked=true, wh=true, wowtbc=true, whbudget=true, wowtbcbudget=true}

-- Each specialization is a flat JSON object. Its identifiers and encoded sets
-- use printable ASCII and never need a JSON escape.
local maxBytes = 2 * 1024 * 1024

local function readRecord(text, pos)
    local _, last = text:find("^%s*{%s*", pos)
    if not last then return nil end
    pos = last + 1
    local record = {}
    while true do
        local first, finish, key, value = text:find('^%s*"([a-z]+)"%s*:%s*"([%w :;,=/%-]*)"%s*', pos)
        if not first or not fields[key] or record[key] then return nil end
        record[key] = value
        pos = finish + 1
        local delimiter = text:sub(pos,pos)
        pos = pos + 1
        if delimiter == "}" then break end
        if delimiter ~= "," then return nil end
    end
    if record.format ~= "BISt-1" and record.format ~= "BISt-2" and record.format ~= "BISt-3" then return nil end
    for key in pairs(fields) do
        local required = not key:match("budget$") or record.format == "BISt-2"
        if required ~= (record[key] ~= nil) then return nil end
    end
    return record, pos
end

function addon:importJSON(text, checkpoint)
    if type(text) ~= "string" or #text > maxBytes then return false, L.TooBig end
    text = text:gsub("^\239\187\191", "")
    local start = text:find("%S")
    if start and text:sub(start, start + 7) == "!BISt:3!" then
        text = self.inflateImport(text:sub(start + 8), maxBytes, checkpoint)
        if not text then return false, L.Damaged end
    elseif not start or not text:find("^[%[{]", start) then
        return false, L.Expected
    end
    if checkpoint then checkpoint(L.Reading) end
    local pos = text:find("%S") or 1
    local full = text:sub(pos,pos) == "["
    if full then pos = pos + 1 end
    local records = {}
    while true do
        if #records >= 100 then return false, L.TooMany end
        if checkpoint then checkpoint() end
        local record, nextPos = readRecord(text, pos)
        if not record then return false, L.Incomplete end
        records[#records+1] = record
        local _, last = text:find("^%s*", nextPos)
        pos = last + 1
        if not full then break end
        local delimiter = text:sub(pos,pos)
        pos = pos + 1
        if delimiter == "]" then break end
        if delimiter ~= "," then return false, L.Invalid end
    end
    if not text:find("^%s*$", pos) then return false, L.Extra end
    return self:applyJSONRecords(records, full, checkpoint)
end

local importURL = "https://raw.githubusercontent.com/WizMager/BISt/data/bist-all.txt"
local fileURL = "https://github.com/WizMager/BISt/releases/latest/download/AutoData.lua"
local help, dialog, itemPopup

local function modal(parent, title, height)
    local W, C = addon.Widgets, addon.Colors
    local overlay = CreateFrame("Frame", nil, parent)
    overlay:SetAllPoints(parent)
    overlay:SetFrameStrata("DIALOG")
    overlay:EnableMouse(true)
    W.bg(overlay, {0, 0, 0, 0.55})
    local card = CreateFrame("Frame", nil, overlay, "BackdropTemplate")
    card:SetSize(428, height)
    card:SetPoint("CENTER")
    card:EnableMouse(true)
    W.skin(card, "frame", 12)
    overlay.card = card
    local heading = W.text(card, 16, C.accent)
    heading:SetPoint("TOPLEFT", 16, -14)
    W.bind(heading, title)
    local function close() overlay:Hide() end
    local button
    if title == "Help" or title == "Wowhead Forever" then
        button = W.iconButton(card, 26)
        button:SetPoint("TOPRIGHT", -8, -8)
        local icon = button:CreateTexture(nil, "ARTWORK")
        icon:SetSize(13, 13)
        icon:SetPoint("CENTER")
        icon:SetTexture(W.art .. "close.tga")
        W.color(icon, "SetVertexColor", C.textMuted)
    else
        button = W.button(card, "Close", 90, 24)
        button:SetPoint("BOTTOMRIGHT", -16, 12)
    end
    button:SetScript("OnClick", close)
    parent:HookScript("OnHide", close)
    return overlay
end

local function line(card, y, value, accent)
    local C = addon.Colors
    local text = addon.Widgets.text(card, accent and 13 or 12, accent and C.accent or C.textSecond, "LEFT")
    text:SetWidth(396)
    text:SetPoint("TOPLEFT", 16, -y)
    addon.Widgets.bind(text, value)
    return text
end

local function setLink(box, value)
    box.linkValue = value
    box:SetMaxBytes(#value + 1) -- Leave room for the string terminator.
    box:SetText(value)
    box:SetCursorPosition(0)
end

local function link(overlay, y, value)
    local url = CreateFrame("EditBox", nil, overlay.card, "InputBoxTemplate")
    url:SetPoint("TOPLEFT", 20, -y)
    url:SetSize(390, 24)
    url:SetFont(addon.Widgets.fontPath, 12, "")
    url:SetAutoFocus(false)
    if value then setLink(url, value) end
    url:SetScript("OnMouseUp", function(box)
        box:SetText(box.linkValue)
        box:HighlightText()
    end)
    url:SetScript("OnEscapePressed", function() overlay:Hide() end)
    url:SetScript("OnEditFocusLost", function(box)
        box:SetText(box.linkValue)
        box:SetCursorPosition(0)
        box:HighlightText(0, 0)
    end)
    overlay:HookScript("OnHide", function() url:ClearFocus() end)
    return url
end

local wowheadPath = {
    deDE="de/", esES="es/", esMX="es/", frFR="fr/", itIT="it/",
    ptBR="pt/", ruRU="ru/", koKR="ko/", zhCN="cn/", zhTW="tw/",
}

function addon:openItemLink(parent, itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return end
    self.Widgets.closeDropdown()
    if not itemPopup then
        itemPopup = modal(parent, "Wowhead Forever", 112)
        line(itemPopup.card, 43, "CopyLink")
        itemPopup.url = link(itemPopup, 68)
        itemPopup:SetScript("OnMouseDown", function(frame) frame:Hide() end)
        itemPopup.url:SetScript("OnEnterPressed", function() itemPopup:Hide() end)
    end
    local url = itemPopup.url
    setLink(url, "https://www.wowhead.com/forever/" .. (wowheadPath[self.locale] or "") .. "item=" .. itemID)
    itemPopup:Show()
    url:SetFocus()
    url:HighlightText()
end

function addon:openUpdateHelp(parent)
    self.Widgets.closeDropdown()
    if not help then
        help = modal(parent, "Help", 354)
        local card = help.card
        line(card, 44, "MethodOne", true)
        line(card, 64, "HowPaste")
        line(card, 120, "MethodTwo", true)
        line(card, 140, "CopyLink")
        link(help, 160, fileURL)
        line(card, 191, "HowFile")
        line(card, 240, "MethodGuild", true)
        line(card, 261, "HowGuild")
    end
    help:Show()
end

function addon:isImportBusy()
    return dialog and dialog.job ~= nil
end

-- Resume only while the modal is visible. The decoder and index builder
-- yield at safe boundaries. Never render the clipboard as a scrolling document.
local function startImport()
    if not dialog.payload or dialog.job then return end
    dialog.input:ClearFocus()
    dialog.prompt:SetText(L.Importing)
    dialog.apply:Disable()
    dialog.status:SetText(L.Unpack)
    dialog.job = coroutine.create(function()
        return addon:importJSON(dialog.payload, coroutine.yield)
    end)
    dialog:SetScript("OnUpdate", function(self)
        local start = debugprofilestop()
        repeat
            local resumed, result, message = coroutine.resume(self.job)
            if not resumed or coroutine.status(self.job) == "dead" then
                self:SetScript("OnUpdate", nil)
                self.job = nil
                if resumed and result then
                    self:Hide()
                    print("|cffc79c6eBISt|r — " .. message)
                else
                    self.status:SetText(resumed and message or L.Failed)
                    self.payload = nil
                    self.input:SetFocus()
                    if not resumed then geterrorhandler()(result) end
                end
                return
            end
            if result then self.status:SetText(result) end
        until debugprofilestop() - start >= 4
    end)
end

function addon:openJSONImport(parent)
    local W, C = self.Widgets, self.Colors
    W.closeDropdown()
    if not dialog then
        dialog = modal(parent, "Title", 270)
        local card = dialog.card
        line(card, 42, "CopyLink")
        link(dialog, 63, importURL)
        line(card, 97, "CopyData")
        local area = CreateFrame("Frame", nil, card)
        area:SetPoint("TOPLEFT", 16, -150)
        area:SetSize(396, 32)
        W.bg(area, C.input)
        local prompt = W.text(area, 13, C.textPrimary)
        prompt:SetPoint("CENTER")
        local input = CreateFrame("EditBox", nil, area)
        input:SetAllPoints(area)
        input:SetAutoFocus(false)
        -- Collect a paste from OnChar in one frame. A one-byte native
        -- field never has to measure or wrap the entire clipboard.
        input:SetMultiLine(true)
        input:SetMaxBytes(1)
        input:EnableMouse(false)
        area:EnableMouse(true)
        area:SetScript("OnMouseDown", function()
            if not dialog.job then input:SetFocus() end
        end)
        input:SetFont(W.fontPath, 12, "")
        input:SetAlpha(0)
        input:SetScript("OnEscapePressed", function() dialog:Hide() end)
        input:SetScript("OnEditFocusGained", function() prompt:SetText(L.Paste) end)
        input:SetScript("OnEditFocusLost", function() prompt:SetText(L.ClickPaste) end)
        dialog.input, dialog.prompt = input, prompt
        dialog.status = line(card, 190, "")
        local apply = W.button(card, "Apply", 108, 24)
        apply:SetPoint("BOTTOMRIGHT", -114, 12)
        apply:SetScript("OnClick", startImport)
        dialog.apply = apply
        local chars, size
        local function finishPaste(box)
            box:SetScript("OnUpdate", nil)
            box:SetText("")
            dialog.payload = nil
            if size > maxBytes then
                dialog.status:SetText(L.TooBig)
            else
                dialog.payload = table.concat(chars)
                dialog.status:SetText(L.Received:format(size))
            end
            prompt:SetText(dialog.payload and L.Replace or L.Paste)
            apply:SetEnabled(dialog.payload ~= nil)
            chars = nil
        end
        input:SetScript("OnChar", function(box, char)
            if dialog.job then return end
            if not chars then
                chars, size = {}, 0
                apply:Disable()
                box:SetScript("OnUpdate", finishPaste)
            end
            size = size + #char
            if size <= maxBytes then chars[#chars + 1] = char end
        end)
        dialog:HookScript("OnHide", function(frame)
            frame:SetScript("OnUpdate", nil)
            frame.payload, frame.job, chars = nil, nil, nil
            input:SetScript("OnUpdate", nil)
            input:ClearFocus()
            input:SetText("")
        end)
    end
    dialog.status:SetText("")
    dialog.apply:Disable()
    dialog:Show()
    dialog.input:SetFocus()
end
