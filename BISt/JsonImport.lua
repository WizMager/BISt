local addon = BIStAddon
local fields = {format=true, class=true, spec=true, phase=true, checked=true, wh=true, wowtbc=true}

-- BISt-1 is a flat JSON object. Its identifiers and compact equipment rows
-- use printable ASCII and never need a JSON escape.
local maxBytes = 2 * 1024 * 1024

local function readRecord(text, pos)
    local _, last = text:find("^%s*{%s*", pos)
    if not last then return nil end
    pos = last + 1
    local record = {}
    while true do
        local first, finish, key, value = text:find('^%s*"([a-z]+)"%s*:%s*"([%w :;,%-]*)"%s*', pos)
        if not first or not fields[key] or record[key] then return nil end
        record[key] = value
        pos = finish + 1
        local delimiter = text:sub(pos,pos)
        pos = pos + 1
        if delimiter == "}" then break end
        if delimiter ~= "," then return nil end
    end
    for key in pairs(fields) do if not record[key] then return nil end end
    if record.format ~= "BISt-1" then return nil end
    return record, pos
end

function addon:importJSON(text)
    if type(text) ~= "string" or #text > maxBytes then return false, "Файл слишком большой." end
    text = text:gsub("^\239\187\191", "")
    local _, start = text:find("^%s*")
    local pos = start + 1
    local full = text:sub(pos,pos) == "["
    if full then pos = pos + 1 end
    local records = {}
    while true do
        local record, nextPos = readRecord(text, pos)
        if not record then return false, "Вставь JSON-файл BISt целиком." end
        records[#records+1] = record
        local _, last = text:find("^%s*", nextPos)
        pos = last + 1
        if not full then break end
        local delimiter = text:sub(pos,pos)
        pos = pos + 1
        if delimiter == "]" then break end
        if delimiter ~= "," then return false, "Некорректный общий файл." end
    end
    if not text:find("^%s*$", pos) then return false, "Лишние данные после списка." end
    return self:applyJSONRecords(records, full)
end

function addon.showHelperTooltip(button)
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    GameTooltip:AddLine("Помощник BISt")
    GameTooltip:AddLine("Это фоновая программа для Windows. Когда ты нажимаешь «Обновить», она скачивает списки выбранного спека с Wowhead и wowtbc.gg. Игра при этом делает /reload.", 1, 1, 1, true)
    GameTooltip:AddLine("Как включить", 1, 0.83, 0.52)
    GameTooltip:AddLine("Нужен Python 3.9 или новее.", 1, 1, 1, true)
    GameTooltip:AddLine("1. Скачай BISt-Helper.zip в разделе Releases на GitHub (WizMager/BISt).", 1, 1, 1, true)
    GameTooltip:AddLine("2. Распакуй архив в _forever_/Interface/AddOns.", 1, 1, 1, true)
    GameTooltip:AddLine("3. Открой папку BISt и дважды нажми BISt Update.cmd. Дальше помощник запускается при входе в Windows.", 1, 1, 1, true)
    GameTooltip:AddLine("Если помощник выключен, откроется «Импорт JSON». Так можно обновить все спеки без Python.", 1, 0.83, 0.52, true)
    GameTooltip:Show()
end

local dialog
function addon:openJSONImport(parent, reason)
    local W, C = self.Widgets, self.Colors
    if not dialog then
        dialog = CreateFrame("Frame", nil, parent)
        dialog:SetSize(404,244)
        dialog:SetPoint("CENTER")
        dialog:SetFrameStrata("DIALOG")
        dialog:EnableMouse(true)
        W.skin(dialog, "frame", 12)
        local title = W.text(dialog, 16, C.accent)
        title:SetPoint("TOPLEFT", 16,-14)
        title:SetText("Импорт JSON")
        local help = W.button(dialog, "Что за помощник?", 140, 22)
        help:SetPoint("TOPRIGHT", -16, -9)
        help:HookScript("OnEnter", addon.showHelperTooltip)
        help:SetScript("OnClick", function(button)
            dialog.probeAttempt = nil
            dialog.status:SetText("Для импорта JSON достаточно самого аддона.")
            addon.showHelperTooltip(button)
        end)
        help:HookScript("OnLeave", function() GameTooltip:Hide() end)
        local hint = W.text(dialog, 12, C.textSecond)
        hint:SetPoint("TOPLEFT", 16,-41)
        hint:SetText("Ссылка на все списки Wowhead и wowtbc.gg (Ctrl+C)")
        local url = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
        url:SetPoint("TOPLEFT", 20,-60)
        url:SetSize(365,24)
        url:SetAutoFocus(false)
        url:SetScript("OnMouseUp", function(box)
            dialog.probeAttempt = nil
            box:HighlightText()
        end)
        dialog.url = url

        local label = W.text(dialog, 12, C.textPrimary)
        label:SetPoint("TOPLEFT", 16,-96)
        label:SetText("Скопируй JSON в браузере и вставь сюда (Ctrl+V)")
        local area = CreateFrame("ScrollFrame", nil, dialog)
        area:SetPoint("TOPLEFT", 16,-114)
        area:SetSize(371,65)
        local bg = area:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.03,0.07,0.12,1)
        local input = CreateFrame("EditBox", nil, area)
        input:SetMultiLine(true)
        input:SetAutoFocus(false)
        input:SetFontObject(GameFontHighlightSmall)
        input:SetSize(367,65)
        input:SetMaxLetters(maxBytes + 1)
        input:SetTextInsets(3,3,3,3)
        area:SetScrollChild(input)
        area:EnableMouse(true)
        area:SetScript("OnMouseDown", function() dialog.probeAttempt = nil input:SetFocus() end)
        input:HookScript("OnMouseDown", function() dialog.probeAttempt = nil end)
        input:SetScript("OnCursorChanged", function(_,x,y,w,h)
            local scroll = area:GetVerticalScroll()
            local top = -y
            if top < scroll then area:SetVerticalScroll(math.max(0,top))
            elseif top+h > scroll+area:GetHeight() then area:SetVerticalScroll(top+h-area:GetHeight()) end
        end)
        input:SetScript("OnTextChanged", function(_, userInput)
            if userInput then dialog.probeAttempt = nil end
        end)
        dialog.input = input
        dialog.status = W.text(dialog, 12, C.textSecond, "LEFT")
        dialog.status:SetPoint("TOPLEFT", 16,-185)
        local apply = W.button(dialog,"Применить",98,24)
        apply:SetPoint("BOTTOMRIGHT",-108,10)
        apply:SetScript("OnClick", function()
            dialog.probeAttempt = nil
            local ok, message = addon:importJSON(input:GetText())
            if ok then
                dialog:Hide()
                print("|cffc79c6eBISt|r — " .. message)
            else
                dialog.status:SetText(message)
            end
        end)
        local close = W.button(dialog,"Закрыть",85,24)
        close:SetPoint("BOTTOMRIGHT",-16,10)
        close:SetScript("OnClick", function() dialog:Hide() end)
        local function escape() dialog:Hide() end
        input:SetScript("OnEscapePressed", escape)
        url:SetScript("OnEscapePressed", escape)
        dialog:SetScript("OnHide", function() dialog.probeAttempt = nil input:ClearFocus() url:ClearFocus() end)
        parent:HookScript("OnHide", escape)
    end
    dialog.url:SetText("https://raw.githubusercontent.com/WizMager/BISt/data/bist-all.json")
    dialog.url:SetCursorPosition(0)
    dialog.status:SetText(reason or "")
    dialog.input:SetText("")
    dialog:Show()
    dialog.input:SetFocus()
    dialog.probeAttempt = {}
    return dialog, dialog.probeAttempt
end
