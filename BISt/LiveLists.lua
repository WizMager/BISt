local addon = BIStAddon
addon.liveDates = {}

local function mergePairedSlots(slots, family)
    local firstName, secondName = family .. " 1", family .. " 2"
    local byName = {}
    local first
    for i, slot in ipairs(slots) do
        local name = slot.slot_name
        if name == family or name == firstName or name == secondName then
            byName[name] = slot
            first = first or i
        end
    end
    if not byName[firstName] and not byName[secondName] then return end

    -- Read across the two equipped slots at each rank so both recommended
    -- items precede alternatives, even when the lists have different lengths.
    local left, right = byName[firstName] or {}, byName[secondName] or {}
    local merged = { slot_name = family, enhs = slots[first].enhs }
    local seen = {}
    local function append(id)
        if id and not seen[id] then
            merged[#merged + 1] = id
            seen[id] = true
        end
    end
    for rank = 1, math.max(#left, #right) do
        append(left[rank])
        append(right[rank])
    end
    for _, id in ipairs(byName[family] or {}) do append(id) end
    for i = #slots, first + 1, -1 do
        if byName[slots[i].slot_name] then table.remove(slots, i) end
    end
    slots[first] = merged
end

local validSlots = {}
for _, name in ipairs({"Head","Neck","Shoulder","Back","Chest","Wrist","Hands","Waist","Legs","Feet",
    "Finger","Finger 1","Finger 2","Trinket","Trinket 1","Trinket 2","Weapon","Weapon 1H","Weapon 2H",
    "Dagger","Off hand","Ranged","Relic"}) do validSlots[name] = true end

local function decode(payload)
    if #payload > 32000 then return end
    local stamp, data = payload:match("^([^|]+)|(.+)$")
    if not stamp or not stamp:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d UTC$") then return end
    if data:sub(1,1) == ";" or data:sub(-1) == ";" or data:find(";;", 1, true) then return end
    local slots, names = {}, {}
    for line in data:gmatch("[^;]+") do
        local name, ids, enchants = line:match("^([%a%d ]+):([%d,]+):([is%d,]*)$")
        if not validSlots[name] or names[name] then return end
        names[name] = true
        local slot = { slot_name = name, enhs = {} }
        for value in (ids .. ","):gmatch("(.-),") do
            local id = tonumber(value)
            if not id or id < 1 or id >= 10000000 then return end
            slot[#slot + 1] = id
        end
        if enchants ~= "" then
            for value in (enchants .. ","):gmatch("(.-),") do
                local kind, number = value:match("^([is])(%d+)$")
                local id = tonumber(number)
                if not id or id < 1 or id >= 10000000 then return end
                slot.enhs[#slot.enhs + 1] = { type = kind == "i" and "item" or "spell", id = id }
            end
        end
        slots[#slots + 1] = slot
    end
    for _, required in ipairs({"Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet"}) do
        if not names[required] then return end
    end
    if (names.Finger or names["Finger 1"] or names["Finger 2"])
        and (names.Trinket or names["Trinket 1"] or names["Trinket 2"])
        and (names.Weapon or names["Weapon 1H"] or names["Weapon 2H"]) then
        mergePairedSlots(slots, "Finger")
        mergePairedSlots(slots, "Trinket")
        return stamp, slots
    end
end

local function replaceRanks(items, cls, spec, slots)
    for id, entries in pairs(items) do
        for i = #entries, 1, -1 do
            if entries[i].class_name == cls and entries[i].spec_name == spec then
                table.remove(entries, i)
            end
        end
        if #entries == 0 then items[id] = nil end
    end
    local added = {}
    for _, slot in ipairs(slots) do
        for rank, id in ipairs(slot) do
            if not added[id] then
                local record = { class_name = cls, spec_name = spec, slots = {} }
                local entries = items[id] or {}
                local pos = #entries + 1
                for i, other in ipairs(entries) do
                    if other.class_name > cls or (other.class_name == cls and other.spec_name > spec) then
                        pos = i
                        break
                    end
                end
                table.insert(entries, pos, record)
                items[id], added[id] = entries, record.slots
            end
            table.insert(added[id], { name = slot.slot_name, suffix = "", ranks = tostring(rank) })
        end
    end
end

local function applySnapshot(key, payload)
    if type(key) ~= "string" or type(payload) ~= "string" then return false end
    local src, cls, spec, phase = key:match("^(%a+)|([%a ]+)|([%a ]+)|(P1)$")
    local dataset = addon.datasets[src]
    local phases = dataset and dataset.lists[cls] and dataset.lists[cls][spec]
    if not phases then return false end
    local stamp, slots = decode(payload)
    if not slots then return false end
    phases[phase] = slots
    replaceRanks(dataset.items, cls, spec, slots)
    addon.liveDates[key] = stamp
    return true
end

local function importPublished(records, acceptEqual)
    local saved = BIStDB.downloadedLists
    for key, payload in pairs(records or {}) do
        if type(payload) == "string" and saved[key] ~= payload then
            local stamp = payload:match("^([^|]+)|")
            if stamp and (not addon.liveDates[key] or stamp > addon.liveDates[key] or (acceptEqual and stamp == addon.liveDates[key]))
                and applySnapshot(key, payload) then
                saved[key] = payload
            end
        end
    end
end

local function prepareJSON(record, incoming)
    local clsIndex, specIndex
    for i, cls in ipairs(BISt_classes) do
        if cls.name == record.class then
            clsIndex = i
            for j, spec in ipairs(cls.specs) do
                if spec == record.spec then specIndex = j break end
            end
        end
    end
    if not specIndex or record.phase ~= "P1" then return false, "Неизвестная специализация или фаза." end
    local stamp = record.checked
    local y,m,d,h,mi = stamp:match("^(%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d) UTC$")
    if not y then return false, "Некорректная дата списка." end
    y,m,d,h,mi = tonumber(y),tonumber(m),tonumber(d),tonumber(h),tonumber(mi)
    local leap = y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)
    local days = ({31,leap and 29 or 28,31,30,31,30,31,31,30,31,30,31})[m]
    if not days or d < 1 or d > days or h > 23 or mi > 59
        or stamp > date("!%Y-%m-%d %H:%M UTC", GetServerTime()+300) then
        return false, "Некорректная дата списка."
    end
    for _, src in ipairs({"wh","wowtbc"}) do
        local key = table.concat({src,record.class,record.spec,record.phase},"|")
        local payload = stamp .. "|" .. record[src]
        if not decode(payload) then return false, "Некорректный список предметов: " .. src end
        if not addon.liveDates[key] or stamp >= addon.liveDates[key] then
            incoming[key] = payload
        end
    end
    return true, clsIndex, specIndex
end

function addon:applyJSONRecords(records, full)
    if full then
        local expected = 0
        for _, cls in ipairs(BISt_classes) do expected = expected + #cls.specs end
        if #records ~= expected then return false, "В общем файле должны быть все специализации." end
    end
    local incoming, seen = {}, {}
    local clsIndex, specIndex
    for _, record in ipairs(records) do
        local key = record.class .. "|" .. record.spec
        if seen[key] then return false, "Специализация повторяется: " .. record.spec end
        seen[key] = true
        local ok, cls, spec = prepareJSON(record, incoming)
        if not ok then return false, cls end
        clsIndex, specIndex = cls, spec
    end
    local changed = 0
    for key, payload in pairs(incoming) do
        if BIStDB.downloadedLists[key] ~= payload then changed = changed + 1 end
    end
    -- All records must pass validation before any saved lists or ranks change.
    importPublished(incoming, true)
    for key in pairs(incoming) do if BIStChecks then BIStChecks[key] = nil end end
    if not full then
        self.db.char.class_index, self.db.char.spec_index, self.db.char.phase_index = clsIndex, specIndex, 1
    end
    self:reloadData()
    self:refreshVisibleTooltip()
    if changed == 0 then return true, "Уже установлены эти или более свежие списки." end
    if full then return true, "Специализаций проверено: " .. #records .. ". Списков обновлено: " .. changed .. "." end
    return true, "Импортировано: " .. records[1].class .. " / " .. records[1].spec
end

local function acceptReceipt()
    local result = BIStManual and BIStReceipts and BIStReceipts[BIStManual]
    if not result then return end
    BIStManual, BIStConfirmedRequest = nil, nil
    local text = result == "ok" and "Обновление завершено."
        or result == "partial" and "Обновлён один источник. Второй пока недоступен."
        or result == "network" and "Сайт недоступен. Сохранённый список остался в окне."
        or "Не удалось прочитать список с сайта."
    local count, total = result:match("^(%d+) of (%d+)$")
    if count then
        text = "Обновлено списков: " .. count .. " из " .. total .. "."
        if count ~= total then text = text .. " Для остальных сохранены прежние данные." end
    end
    print("|cffc79c6eBISt|r — " .. text)
end

-- WoW can load each optional status module once per UI session. Never reuse
-- a previous read as evidence that the worker is still running.
local function readPulse(module)
    BIStHelperPulse, BIStHelperBulkPulse = nil, nil
    if C_AddOns.DoesAddOnExist and not C_AddOns.DoesAddOnExist(module) then return end
    if C_AddOns.IsAddOnLoaded(module) then return end
    local ok = C_AddOns.LoadAddOn(module)
    local pulse, bulkPulse = BIStHelperPulse, BIStHelperBulkPulse
    BIStHelperPulse, BIStHelperBulkPulse = nil, nil
    if ok and type(pulse) == "number" then return pulse, pulse == bulkPulse end
end

local function clearRequest()
    BIStManual, BIStConfirmedRequest = nil, nil
    addon.awaitingLoginUpdate = false
end

-- Reload requires a hardware event. The timer only opens the confirmation;
-- the actual reload runs synchronously inside Blizzard's button click.
local reloadDialog = {
    text = "%s",
    button1 = "Перезагрузить",
    button2 = "Позже",
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, token)
        if not token or token ~= BIStManual or token ~= BIStConfirmedRequest then return end
        if InCombatLockdown() then
            print("|cffc79c6eBISt|r — Запрос сохранён. После боя введи /reload.")
            return
        end
        if C_UI and C_UI.Reload then C_UI.Reload() else ReloadUI() end
    end,
}

local function offerUpdateReload(token, alreadySent)
    StaticPopupDialogs["BIST_CONFIRM_UPDATE_RELOAD"] = reloadDialog
    local message = alreadySent and "Запрос уже отправлен. Перезагрузить интерфейс, чтобы проверить готовность списков?"
        or "Обновить все специализации с Wowhead и wowtbc.gg? Нажми «Перезагрузить», чтобы начать. Если выбрать «Позже», запрос отправится при следующем /reload или выходе из игры."
    if not StaticPopup_Show("BIST_CONFIRM_UPDATE_RELOAD", message, nil, token) then
        print("|cffc79c6eBISt|r — Запрос готов. Для обновления введи /reload.")
    end
end

function addon:forceUpdate()
    if self.helperProbe or self.awaitingLoginUpdate then return end
    if self.reloadOffered and self.reloadOffered == BIStManual then
        offerUpdateReload(BIStManual)
        return
    end
    if BIStManual and BIStManual == BIStConfirmedRequest and BIStManual:match("^all|") then
        offerUpdateReload(BIStManual, true)
        return
    end
    clearRequest()
    self:reloadData()
    local frame = self:getMainFrame()
    local clicked = time()
    local first, supportsBulk
    if not InCombatLockdown() then first, supportsBulk = readPulse("BISt_HelperProbe") end
    if not first or first > clicked or clicked - first > 3 then
        self:showUpdateHelp(frame, InCombatLockdown() and "Проверка помощника доступна после боя." or nil)
        return
    end
    if not supportsBulk then
        self:showUpdateHelp(frame, "Для всех спеков нужен новый помощник. Распакуй свежий BISt-Helper.zip и перезапусти помощник.")
        return
    end

    -- Only a later pulse from the worker may initiate the helper reload.
    local attempt = {}
    self.helperProbe = attempt
    self:reloadData()
    C_Timer.After(2.2, function()
        if self.helperProbe ~= attempt then return end
        self.helperProbe = nil
        if not frame:IsVisible() then return end
        local second, bulk
        if not InCombatLockdown() then second, bulk = readPulse("BISt_HelperConfirm") end
        if not bulk or second <= first or second <= clicked or math.abs(time() - second) > 3 then
            self:reloadData()
            self:showUpdateHelp(frame, InCombatLockdown() and "Проверка помощника доступна после боя." or nil)
            return
        end
        local token = "all|" .. GetServerTime() .. "-" .. math.random(100000, 999999)
        BIStManual, BIStConfirmedRequest = token, token
        self.reloadOffered = token
        self:reloadData()
        offerUpdateReload(token)
    end)
end

function addon:loadFreshLists()
    if type(BIStDB.downloadedLists) ~= "table" then BIStDB.downloadedLists = {} end
    for key, payload in pairs(BIStDB.downloadedLists) do applySnapshot(key, payload) end
    importPublished(BIStGuildLists)
    importPublished(BIStAuto, BIStManual and BIStReceipts and BIStReceipts[BIStManual])
    local manual = BIStManual
    acceptReceipt()
    if not manual then BIStConfirmedRequest = nil return end
    if BIStManual and BIStConfirmedRequest ~= BIStManual then
        clearRequest()
        return
    end
    if not self:getMainFrame() then self:createMainFrame() end
    if not BIStManual then return end
    local events = CreateFrame("Frame")
    events:SetScript("OnEvent", function(_, event)
        events:UnregisterEvent(event)
        self:importLoginUpdate()
    end)
    self.loginEvents = events
    self.awaitingLoginUpdate = true
    C_Timer.After(30, function() self:importLoginUpdate() end)
end

function addon:importLoginUpdate()
    if InCombatLockdown() then
        self.loginEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    self.awaitingLoginUpdate = false
    local ok = C_AddOns.LoadAddOn("BISt_Data")
    if ok then
        importPublished(BIStAuto, BIStManual and BIStReceipts and BIStReceipts[BIStManual])
        acceptReceipt()
    end
    if BIStManual then
        local started = tonumber(BIStManual:match("^all|(%d+)%-"))
        if started and GetServerTime() - started < 600 then
            print("|cffc79c6eBISt|r — Полный список пока не готов. Результат появится при следующем /reload или входе в игру.")
        else
            clearRequest()
            local frame = self:getMainFrame()
            if frame and frame:IsShown() then
                self:showUpdateHelp(frame, "Помощник не ответил на запрос.")
            end
        end
    end
    self:reloadData()
    self:refreshVisibleTooltip()
end
