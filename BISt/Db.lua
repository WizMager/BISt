-- WoW loads BIStCharDB for this character. Downloaded gear stays in the account-wide BIStDB.
BIStAddon = BIStAddon or {}

local defaults = {
    theme = "original",
    language = "auto",
    phase_index = 1, -- previous versions saved the pre-raid/budget index
    setChoices = {},
    minimap = { hide = false },
    minimap_icon = true,
    show_tooltips = true,
    compare_sources = true,
    highlight_mode = "class",
    filter_mode = "none",
}

local function applyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            applyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

local function migrateProfile(playerClass)
    local name = UnitName("player")
    if not name or name == "" then return {} end

    local realm = GetRealmName()
    local profile = realm and realm ~= "" and BIStDB[name .. "-" .. realm]
    local exact = type(profile) == "table"
    if not exact then profile = BIStDB[name .. "-"] end
    if type(profile) ~= "table" then return {} end

    local char = {}
    applyDefaults(char, profile)
    -- Realm-less profiles could be shared. Also, older versions initialized
    -- every character to Balance Druid before the player made any selection.
    local class = BISt_classes[char.class_index]
    local oldDefault = char.class_index == 1 and char.spec_index == 1
    if class and class.name ~= playerClass and (not exact or oldDefault) then
        char.class_index, char.spec_index = nil, nil
    end
    return char
end

local function initialSelection(char, playerClass, playerSpecs)
    local class = BISt_classes[char.class_index]
    if class and class.specs[char.spec_index] then return end
    for i, candidate in ipairs(BISt_classes) do
        if candidate.name == playerClass then
            char.class_index = i
            break
        end
    end
    if not BISt_classes[char.class_index] then char.class_index = 1 end
    char.spec_index = 1
    for i, spec in ipairs(BISt_classes[char.class_index].specs) do
        if playerSpecs[spec] then
            char.spec_index = i
            break
        end
    end
end

function BIStAddon:initDb()
    BIStDB = BIStDB or {}
    if type(BIStCharDB) ~= "table" then
        BIStCharDB = migrateProfile(self.playerClassName)
    end
    local char = BIStCharDB
    initialSelection(char, self.playerClassName, self.playerSpecs)

    -- drop removed settings from older versions
    char.syncGuild, char.syncFriends = nil, nil
    char.friendSelection, char.guildSelection, char.selectionGuild = nil, nil, nil
    char.filter_specs = nil
    char.highlight_spec = nil
    char.filter_class_names = nil
    char.tooltip_with_ctrl = nil
    if char.highlight_mode == "spec" then char.highlight_mode = "class" end
    if char.filter_mode == "spec" then char.filter_mode = "class" end

    applyDefaults(char, defaults)
    self.db = { char = char }
    self:setTheme(char.theme)
    self:setLanguage(char.language)
end
