BIStAddon = BIStAddon or {}
BIStAddon.AddonNameAndVersion = "BISt 2.7.0"

BISt_char_equipment = {}

local function createEquipmentWatcher()
    local frame = CreateFrame("Frame")
    frame:Hide()
    frame:SetScript("OnEvent", frame.Show)
    frame:RegisterEvent("BAG_UPDATE")

    frame:SetScript("OnUpdate", function(self)
        self:Hide()
        local collection = {}
        for bag = 0, NUM_BAG_SLOTS do
            for slot = 1, C_Container.GetContainerNumSlots(bag) do
                local itemID = C_Container.GetContainerItemID(bag, slot)
                if itemID ~= nil then
                    collection[itemID] = 1
                end
            end
        end
        for i = 0, 18 do
            local itemID = GetInventoryItemID("player", i)
            if itemID ~= nil then
                collection[itemID] = 2
            end
        end
        BISt_char_equipment = collection
    end)
end

local initialized = false
local function init()
    if initialized then return end
    initialized = true
    BIStAddon:initSpec()
    BIStAddon:initDb()
    createEquipmentWatcher()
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
