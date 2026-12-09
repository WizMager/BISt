BIStAddon = BIStAddon or {}

local sources = { wh = "wh", wowtbc = "wowtbc" }
BIStAddon.datasets = {}
for key in pairs(sources) do
    local dataset = { lists = {}, items = {} }
    for _, class in ipairs(BISt_classes) do
        local specs = {}
        for _, spec in ipairs(class.specs) do specs[spec] = {} end
        dataset.lists[class.name] = specs
    end
    BIStAddon.datasets[key] = dataset
end

BISt_source_to_url = {
    ["wh"] = "wowhead.com/forever",
    ["wowtbc"] = "wowtbc.gg/warcraftforever",
}
BISt_source_to_name = {
    ["wh"] = "Wowhead",
    ["wowtbc"] = "wowtbc.gg",
}

local icon_name = "BIStIcon"
local icon_registered = false

local function enableDataSource(data_source)
    local dataset = BIStAddon.datasets[data_source]
    BISt_bislists, BISt_items = dataset.lists, dataset.items
    BISt_phases_string = table.concat(BISt_phases, "/")
end

function BIStAddon:changeDataSource(data_source)
    BIStAddon.db.char.data_source = data_source
    enableDataSource(data_source)
    if BIStAddon.refreshPlayerSpecs then BIStAddon:refreshPlayerSpecs() end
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
                if button == "RightButton" then
                    if BIStAddon.openSettings then BIStAddon:openSettings() end
                else
                    BIStAddon:createMainFrame()
                end
            end,
            OnTooltipShow = function(tt)
                tt:AddLine(BIStAddon.AddonNameAndVersion)
                tt:AddLine("|cffffff00Left click|r to open the BiS lists window")
                tt:AddLine("|cffffff00Right click|r to open settings")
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
    local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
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
        print("|cffC79C6EBISt|r — /bist открывает списки. Источник можно выбрать вверху окна.")
    end
    enableDataSource(ds)
end
