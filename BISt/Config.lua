BIStAddon = BIStAddon or {}

local sources = { wh = "wh", wowtbc = "wowtbc" }
function BIStAddon.newDatasets()
    local datasets = {}
    for key in pairs(sources) do
        local dataset = { lists = {}, items = { P1 = {}, Budget = {} }, catalogs = {} }
        for _, class in ipairs(BISt_classes) do
            local specs = {}
            for _, spec in ipairs(class.specs) do specs[spec] = {} end
            dataset.lists[class.name] = specs
        end
        datasets[key] = dataset
    end
    return datasets
end
BIStAddon.datasets = BIStAddon.newDatasets()

BISt_source_to_name = {
    ["wh"] = "Wowhead",
    ["wowtbc"] = "wowtbc.gg",
}

local icon_name = "BIStIcon"
local icon_registered = false

local legacyOptions = {
    {value="P1", text="Pre Raid"}, {value="Budget", text="Pre Raid Budget"},
}

function BIStAddon:phaseOptions()
    local char = self.db.char
    local cls = BISt_classes[char.class_index] or BISt_classes[1]
    local spec = cls.specs[char.spec_index] or cls.specs[1]
    local key = cls.name .. "|" .. spec
    return self.datasets[char.data_source].catalogs[key] or legacyOptions, char.data_source .. "|" .. key
end

function BIStAddon:selectDataset()
    local char = self.db.char
    local dataset = self.datasets[char.data_source]
    local options, key = self:phaseOptions()
    local saved = char.setChoices[key]
    local selected = options[1]
    for _, opt in ipairs(options) do
        if opt.value == saved then selected = opt break end
        if not saved and char.phase_index == 2 and (opt.group or opt.value) == "Budget" then selected = opt end
    end
    self.selectedSet = selected.value
    self.selectedOption, self.rankSources = selected, nil
    BISt_bislists, BISt_items = dataset.lists, dataset.items[selected.group or selected.value]
    BISt_phases_string = selected.text
end

function BIStAddon:changeDataSource(data_source)
    BIStAddon.db.char.data_source = data_source
    BIStAddon:initBislists()
    BIStAddon:reloadData()
    BIStAddon:refreshVisibleTooltip()
end

function BIStAddon:addMapIcon()
    local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
    local LDBIcon = LDB and LibStub("LibDBIcon-1.0", true)
    if not LDB then return end
    if not icon_registered then
        local obj = LDB:NewDataObject(icon_name, {
            type = "launcher",
            text = icon_name,
            icon = BIStAddon.Widgets.addonIcon,
            iconCoords = { 0, 1, 0, 1 },
            OnClick = function(_, button)
                if button ~= "RightButton" then
                    BIStAddon:createMainFrame()
                end
            end,
            OnTooltipShow = function(tt)
                tt:AddLine(BIStAddon.AddonNameAndVersion)
                tt:AddLine(BIStAddon.L.MinimapHint)
                local name = tt.GetName and tt:GetName()
                local line = name and _G[name .. "TextLeft" .. tt:NumLines()]
                if line then line:SetFont(BIStAddon.Widgets.activeFont, 12, "") end
            end,
        })
        if LDBIcon then
            LDBIcon:Register(icon_name, obj, BIStAddon.db.char.minimap)
            icon_registered = true
        end
    end
    if LDBIcon then
        if BIStAddon.db.char.minimap_icon then LDBIcon:Show(icon_name) else LDBIcon:Hide(icon_name) end
    end
end

function BIStAddon:setMinimapIcon(show)
    BIStAddon.db.char.minimap_icon = show
    BIStAddon.db.char.minimap.hide = not show
    local LDBIcon = LDB and LibStub("LibDBIcon-1.0", true)
    if LDBIcon then
        if show then LDBIcon:Show(icon_name) else LDBIcon:Hide(icon_name) end
    end
end

function BIStAddon:initConfig()
    local ds = BIStAddon.db.char.data_source
    if not sources[ds] then
        ds = sources.wowtbc
        BIStAddon.db.char.data_source = ds
        print("|cffC79C6EBISt|r — " .. self.L.Welcome)
    end
    self:selectDataset()
end
