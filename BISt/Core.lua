BIStAddon = BIStAddon or {}
BIStAddon.AddonNameAndVersion = "BISt 2.9.3"

BISt_char_equipment = {}

function BIStAddon:initEquipmentWatcher()
    -- Start visible for the first scan after login. Coalesce inventory events
    -- into one scan on the next frame, then sleep until something changes.
    local frame = CreateFrame("Frame")
    frame:SetScript("OnEvent", frame.Show)
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    frame:RegisterEvent("BAG_UPDATE")

    frame:SetScript("OnUpdate", function(self)
        self:Hide()
        local collection = {}
        for bag = 0, (NUM_BAG_SLOTS or 4) do
            for slot = 1, C_Container.GetContainerNumSlots(bag) do
                local itemID = C_Container.GetContainerItemID(bag, slot)
                if itemID ~= nil then
                    collection[itemID] = 1
                end
            end
        end
        for i = 1, 19 do
            local itemID = GetInventoryItemID("player", i)
            if itemID ~= nil then
                collection[itemID] = 2
            end
        end
        local previous = BISt_char_equipment
        BISt_char_equipment = collection
        BIStAddon:refreshItemChecks()
        BIStAddon:refreshOwnedTooltip(previous)
    end)
end

local initialized = false
local function init()
    if initialized then return end
    initialized = true
    BIStAddon:initSpec()
    BIStAddon:initDb()
    BIStAddon:initEquipmentWatcher()
    BIStAddon:initConfig()
    BIStAddon:addMapIcon()
    BIStAddon:initBislists()
    BIStAddon:initBISt()
    BIStAddon:loadFreshLists()
    BIStAddon:initGuildSync()
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", init)
