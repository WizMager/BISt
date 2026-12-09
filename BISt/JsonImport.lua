local addon = BIStAddon
local fields = {format=true, class=true, spec=true, phase=true, checked=true, wh=true, wowtbc=true}

-- BISt-1 is a flat JSON object. Its identifiers and compact equipment rows
-- use printable ASCII and never need a JSON escape.
function addon:importJSON(text)
    if type(text) ~= "string" or #text > 65536 then return false, "Файл слишком большой." end
    text = text:gsub("^\239\187\191", ""):match("^%s*(.-)%s*$")
    if text:sub(1,1) ~= "{" or text:sub(-1) ~= "}" then
        return false, "Вставь содержимое JSON-файла целиком."
    end
    local record, pos = {}, 2
    while true do
        local first, last, key, value = text:find('%s*"([a-z]+)"%s*:%s*"([%w :;,%-]*)"%s*', pos)
        if first ~= pos or not fields[key] or record[key] then return false, "Неверные поля JSON." end
        record[key] = value
        pos = last + 1
        if pos == #text and text:sub(pos) == "}" then break end
        if text:sub(pos,pos) ~= "," then return false, "Неверный формат JSON." end
        pos = pos + 1
    end
    for key in pairs(fields) do
        if not record[key] then return false, "Отсутствует поле " .. key end
    end
    if record.format ~= "BISt-1" then return false, "Эта версия файла не поддерживается." end
    return self:applyJSON(record)
end

local dialog
function addon:openJSONImport(parent, cls, spec)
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
        local hint = W.text(dialog, 12, C.textSecond)
        hint:SetPoint("TOPLEFT", 16,-41)
        hint:SetText("Файл для выбранного спека · Ctrl+C копирует ссылку")
        local url = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
        url:SetPoint("TOPLEFT", 20,-60)
        url:SetSize(365,24)
        url:SetAutoFocus(false)
        url:SetScript("OnMouseUp", function(box) box:HighlightText() end)
        dialog.url = url

        local label = W.text(dialog, 12, C.textPrimary)
        label:SetPoint("TOPLEFT", 16,-96)
        label:SetText("Вставь содержимое файла (Ctrl+V)")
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
        input:SetMaxLetters(65537)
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
    local slug = (cls .. "-" .. spec):lower():gsub(" ","-")
    dialog.url:SetText("https://github.com/WizMager/BISt/releases/latest/download/" .. slug .. ".json")
    dialog.url:SetCursorPosition(0)
    dialog.status:SetText("")
    dialog.input:SetText("")
    dialog:Show()
    dialog.input:SetFocus()
end
