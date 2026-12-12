local addon = BIStAddon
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

local helpTooltip

function addon.showHelperTooltip(button)
    if not helpTooltip then
        helpTooltip = CreateFrame("GameTooltip", "BIStHelpTooltip", UIParent, "GameTooltipTemplate")
    end
    helpTooltip:SetOwner(button, "ANCHOR_TOP")
    helpTooltip:AddLine("Обновить списки")
    if addon:hasWindowUpdate() then
        helpTooltip:AddLine("Есть более свежие списки. Нажми, чтобы применить их.", 1, 0.83, 0.52, true)
    elseif not addon.windowCheckHint then
        helpTooltip:AddLine("В проверенных файлах новых списков нет.", 1, 1, 1, true)
    end
    if addon.windowCheckHint then helpTooltip:AddLine(addon.windowCheckHint, 1, 0.83, 0.52, true) end
    helpTooltip:AddLine("Для разового обновления запусти BISt Update.cmd из папки Interface/AddOns/BISt. Помощник скачает списки всех специализаций с обоих сайтов и закроется.", 1, 1, 1, true)
    if not addon.windowCheckHint then
        helpTooltip:AddLine("Когда помощник закроется, открой окно BISt заново. Кнопка станет активной, если найдутся списки с более новой датой.", 1, 1, 1, true)
    end
    helpTooltip:AddLine("Помощник входит в BISt.zip. Для запуска нужен Python 3.9 или новее. Без Python обнови списки через «Импорт JSON».", 1, 0.83, 0.52, true)
    for i = 1, helpTooltip:NumLines() do
        local line = _G["BIStHelpTooltipTextLeft" .. i]
        if line then line:SetFont(addon.Widgets.fontPath, i == 1 and 14 or 12, "") end
    end
    helpTooltip:Show()
end

function addon.hideHelperTooltip()
    if helpTooltip then helpTooltip:Hide() end
end

local dialog

function addon:openJSONImport(parent)
    local W, C = self.Widgets, self.Colors
    if not dialog then
        dialog = CreateFrame("Frame", nil, parent, "BackdropTemplate")
        dialog:SetSize(404,244)
        dialog:SetPoint("CENTER")
        dialog:SetFrameStrata("DIALOG")
        dialog:EnableMouse(true)
        W.skin(dialog, "frame", 12)
        local title = W.text(dialog, 16, C.accent)
        title:SetPoint("TOPLEFT", 16,-14)
        title:SetText("Импорт JSON")
        local hint = W.text(dialog, 12, C.textSecond)
        hint:SetPoint("TOPLEFT", 16,-41)
        hint:SetText("Ссылка на все списки Wowhead и wowtbc.gg (Ctrl+C)")
        local url = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
        url:SetPoint("TOPLEFT", 20,-60)
        url:SetSize(365,24)
        url:SetFont(W.fontPath, 13, "")
        url:SetAutoFocus(false)
        url:SetScript("OnMouseUp", function(box)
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
        W.color(bg, "SetColorTexture", C.input)
        local input = CreateFrame("EditBox", nil, area)
        input:SetMultiLine(true)
        input:SetAutoFocus(false)
        input:SetFont(W.fontPath, 12, "")
        input:SetSize(367,65)
        input:SetMaxLetters(maxBytes + 1)
        input:SetTextInsets(3,3,3,3)
        area:SetScrollChild(input)
        area:EnableMouse(true)
        area:SetScript("OnMouseDown", function() input:SetFocus() end)
        input:SetScript("OnCursorChanged", function(_,x,y,w,h)
            local scroll = area:GetVerticalScroll()
            local top = -y
            if top < scroll then area:SetVerticalScroll(math.max(0,top))
            elseif top+h > scroll+area:GetHeight() then area:SetVerticalScroll(top+h-area:GetHeight()) end
        end)
        dialog.input = input
        dialog.status = W.text(dialog, 12, C.textSecond, "LEFT")
        dialog.status:SetPoint("TOPLEFT", 16,-185)
        dialog.status:SetWidth(371)
        local apply = W.button(dialog,"Применить",98,24)
        apply:SetPoint("BOTTOMRIGHT",-108,10)
        apply:SetScript("OnClick", function()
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
        dialog:SetScript("OnHide", function() input:ClearFocus() url:ClearFocus() end)
        parent:HookScript("OnHide", escape)
    end
    dialog.url:SetText("https://raw.githubusercontent.com/WizMager/BISt/data/bist-all-v3.json")
    dialog.url:SetCursorPosition(0)
    dialog.status:SetText("")
    dialog.input:SetText("")
    dialog:Show()
    dialog.input:SetFocus()
end
