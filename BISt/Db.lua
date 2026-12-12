-- Saved-variables layer (replaces AceDB-3.0). Per-character settings in BIStDB.
BIStAddon = BIStAddon or {}

local defaults = {
    theme = "original",
    class_index = 1,
    spec_index = 1,
    phase_index = 1, -- previous versions saved the pre-raid/budget index
    setChoices = {},
    minimap = { hide = false },
    minimap_icon = true,
    filter_class_names = false,
    tooltip_with_ctrl = false,
    highlight_mode = "class", -- "none" | "class" | "spec"
    filter_mode = "none",     -- "none" | "class" | "spec" (hide non-matching specs)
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

function BIStAddon:initDb()
    BIStDB = BIStDB or {}
    local key = (UnitName("player") or "Unknown") .. "-" .. (GetRealmName() or "Unknown")
    BIStDB[key] = BIStDB[key] or {}
    local char = BIStDB[key]

    -- drop removed settings from older versions
    char.filter_specs = nil
    char.highlight_spec = nil

    applyDefaults(char, defaults)
    self.db = { char = char }
    self:setTheme(char.theme)
end
