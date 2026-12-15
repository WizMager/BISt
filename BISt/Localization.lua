local addon = BIStAddon
local translations = addon.translations
local order = {"enUS", "deDE", "esES", "esMX", "frFR", "itIT", "ptBR", "ruRU", "koKR", "zhCN", "zhTW"}
local aliases = {enGB="enUS", ptPT="ptBR"}
local locale = "enUS"
-- Keep one reference for already-created frames and tooltip hooks.
local L = setmetatable({}, {__index = function(_, key)
    return translations[locale][key] or translations.enUS[key] or key
end})
addon.L = L

function addon:languageOptions()
    local options = {{value="auto", text=L.Auto}}
    for _, code in ipairs(order) do
        options[#options+1] = {value=code, text=translations[code].nativeName, language=code}
    end
    return options
end

function addon:setLanguage(choice)
    if not translations[choice] then choice = "auto" end
    local code = choice
    if choice == "auto" then code = GetLocale() end
    code = aliases[code] or code
    if not translations[code] then code = "enUS" end
    self.db.char.language = choice
    locale = code
    self.locale = code
    local W = self.Widgets
    W.refreshLanguage()
    local main = self:getMainFrame()
    if main then
        self:reloadData()
        if main.settingsPanel then main.settingsPanel.refresh() end
        self:refreshVisibleTooltip()
    end
end
