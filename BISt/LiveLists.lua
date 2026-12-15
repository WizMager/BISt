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

local function decode(payload, phase, partial)
    if #payload > 32000 then return end
    local stamp, data = payload:match("^([^|]+)|(.+)$")
    if not stamp or not stamp:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d UTC$") then return end
    if (phase == "Sets" or phase == "Budget") and data == "unavailable" then return stamp, {} end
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
    if not partial then
        for _, required in ipairs({"Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet"}) do
            if not names[required] then return end
        end
        if not ((names.Finger or names["Finger 1"] or names["Finger 2"])
            and (names.Trinket or names["Trinket 1"] or names["Trinket 2"])
            and (names.Weapon or names["Weapon 1H"] or names["Weapon 2H"])) then return end
    end
    if #slots == 0 then return end
    mergePairedSlots(slots, "Finger")
    mergePairedSlots(slots, "Trinket")
    return stamp, slots
end

local function clearRanks(items, cls, spec)
    for id, entries in pairs(items) do
        for i = #entries, 1, -1 do
            if entries[i].class_name == cls and entries[i].spec_name == spec then
                table.remove(entries, i)
            end
        end
        if #entries == 0 then items[id] = nil end
    end
end

local function addRanks(items, cls, spec, slots)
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

local function rankGroup(name)
    local n = name:lower():gsub("%-", " ")
    if n == "raid bis" or n == "raid best in slot" then return "Raid" end
    if n == "pre raid" or n == "pre raid bis" or n == "pre raid best in slot" then return "P1" end
    if n:find("budget", 1, true) or n == "pre raid (realistic)" then return "Budget" end
    return name
end

-- A complete catalog is one dated snapshot: labels, order, and rows change together.
local function decodeSnapshot(payload, phase)
    if phase ~= "Sets" then return decode(payload, phase) end
    if #payload > 512 * 1024 then return end
    local stamp, data = payload:match("^([^|]+)|(.+)$")
    if not stamp or data:sub(-1) == "/" or data:sub(1,1) == "/" or data:find("//",1,true) then return end
    local options, lists, groups = {}, {}, {}
    for entry in data:gmatch("[^/]+") do
        local hex, rows = entry:match("^([0-9a-f]+)=(.+)$")
        if not hex or #hex > 320 or #hex % 2 ~= 0 or #options >= 100 then return end
        local name = hex:gsub("..", function(digits) return string.char(tonumber(digits,16)) end)
        if name:find("[%c|]") or lists[name] then return end
        local _, slots = decode(stamp .. "|" .. rows, "Sets", name:match("^Level %d+$"))
        if not slots then return end
        lists[name] = slots
        local group = rankGroup(name)
        groups[group] = (groups[group] or 0) + 1
        options[#options+1] = {value=name, text=name == "Raid BiS" and "Raid" or name, group=group}
    end
    for _, opt in ipairs(options) do
        if groups[opt.group] > 1 then opt.group = opt.value end
    end
    if #options > 0 then return stamp, lists, options end
end

local function snapshotTarget(key, datasets)
    if type(key) ~= "string" then return end
    local src, cls, spec, phase = key:match("^(%a+)|([%a ]+)|([%a ]+)|([%w]+)$")
    if phase ~= "Sets" and not BISt_phase_labels[phase] then return end
    local dataset = (datasets or addon.datasets)[src]
    local phases = dataset and dataset.lists[cls] and dataset.lists[cls][spec]
    return phases, dataset, cls, spec, phase
end

local function applySnapshot(key, payload, batch)
    local phases, dataset, cls, spec, phase = snapshotTarget(key, batch and batch.datasets)
    if not phases or type(payload) ~= "string" then return false end
    local stamp, slots, options = decodeSnapshot(payload, phase)
    if not slots then return false end
    local target = cls .. "|" .. spec
    if options then
        local previous = dataset.catalogs[target] or (batch and {}) or {{value="P1"}, {value="Budget"}}
        for _, opt in ipairs(previous) do
            phases[opt.value] = nil
            clearRanks(dataset.items[opt.group or opt.value], cls, spec)
        end
        dataset.catalogs[target] = options
        for _, opt in ipairs(options) do
            local outfit = slots[opt.value]
            phases[opt.value] = #outfit > 0 and outfit or nil
            dataset.items[opt.group] = dataset.items[opt.group] or {}
            addRanks(dataset.items[opt.group], cls, spec, outfit)
        end
    else
        if dataset.catalogs[target] then return false end
        phases[phase] = #slots > 0 and slots or nil
        clearRanks(dataset.items[phase], cls, spec)
        addRanks(dataset.items[phase], cls, spec, slots)
    end
    local dates = batch and batch.dates or addon.liveDates
    dates[key] = stamp
    return true
end

local function importPublished(records, acceptEqual)
    local saved = BIStDB.downloadedLists
    local changed = 0
    for key, payload in pairs(records or {}) do
        if type(payload) == "string" and saved[key] ~= payload then
            local stamp = payload:match("^([^|]+)|")
            if stamp and (not addon.liveDates[key] or stamp > addon.liveDates[key] or (acceptEqual and stamp == addon.liveDates[key]))
                and applySnapshot(key, payload) then
                saved[key] = payload
                changed = changed + 1
            end
        end
    end
    return changed
end

local function prepareJSON(record, incoming, batch, checkpoint)
    local clsIndex, specIndex
    for i, cls in ipairs(BISt_classes) do
        if cls.name == record.class then
            clsIndex = i
            for j, spec in ipairs(cls.specs) do
                if spec == record.spec then specIndex = j break end
            end
        end
    end
    local catalog = record.format == "BISt-3"
    if not specIndex or record.phase ~= (catalog and "Sets" or "P1") then return false, "Неизвестная специализация или фаза." end
    if not catalog then
        local target = record.class .. "|" .. record.spec
        if addon.datasets.wh.catalogs[target] or addon.datasets.wowtbc.catalogs[target] then
            return false, "В этом файле нет вкладок. Скопируй свежую строку по ссылке выше."
        end
    end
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
        if checkpoint then checkpoint() end
        for _, phase in ipairs(catalog and {"Sets"} or BISt_phases) do
            local value = record[phase == "Budget" and src .. "budget" or src]
            if value then
                local key = table.concat({src, record.class, record.spec, phase}, "|")
                local payload = stamp .. "|" .. value
                local newer = addon.liveDates[key] and addon.liveDates[key] > stamp
                if not batch or newer then
                    if not decodeSnapshot(payload, phase) then return false, "Некорректный список предметов: " .. src end
                end
                if not newer then incoming[key] = payload end
                if batch then
                    local chosen = newer and BIStDB.downloadedLists[key] or payload
                    if not applySnapshot(key, chosen, batch) then return false, "Некорректный список предметов: " .. src end
                end
            end
        end
    end
    return true, clsIndex, specIndex
end

function addon:applyJSONRecords(records, full, checkpoint)
    if full then
        local expected = 0
        for _, cls in ipairs(BISt_classes) do expected = expected + #cls.specs end
        if #records ~= expected then return false, "В общем файле должны быть все специализации." end
    end
    -- Build all v3 indexes off-screen. Cancelling between frames discards the
    -- batch without touching live tooltips, the window or SavedVariables.
    local batch
    if full and records[1].format == "BISt-3" then
        batch = {datasets=self.newDatasets(), dates={}}
    end
    local incoming, seen = {}, {}
    local clsIndex, specIndex
    for index, record in ipairs(records) do
        if record.format ~= records[1].format then return false, "Разные версии формата в одном файле." end
        if checkpoint then checkpoint("Проверка списков  " .. index .. " / " .. #records) end
        local key = record.class .. "|" .. record.spec
        if seen[key] then return false, "Специализация повторяется: " .. record.spec end
        seen[key] = true
        local ok, cls, spec = prepareJSON(record, incoming, batch, checkpoint)
        if not ok then return false, cls end
        clsIndex, specIndex = cls, spec
    end
    -- All records must pass validation before any saved lists or ranks change.
    local changed = 0
    if batch then
        local saved = BIStDB.downloadedLists
        for key, payload in pairs(incoming) do
            if saved[key] ~= payload then changed = changed + 1 end
            saved[key] = payload
        end
        self.datasets, self.liveDates = batch.datasets, batch.dates
    else
        changed = importPublished(incoming, true)
    end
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

-- Each run publishes both sources together and has a unique receipt, even
-- when two updates finish in the same minute.
local function importHelperData(requested)
    local token, count, total
    for key, result in pairs(BIStReceipts or {}) do
        if key:match("^manual|%d+$") then
            count, total = result:match("^(%d+) of (%d+)$")
            if count then token = key break end
        end
    end
    local changed = importPublished(BIStAuto)
    if requested or (token and token ~= BIStDB.lastHelperRun) then
        local text
        if changed > 0 then
            text = "Обновлено списков: " .. changed .. "."
        elseif not next(BIStAuto or {}) and not token then
            text = "Скачанных списков пока нет. Запусти BISt Update.cmd или нажми «Импорт»."
        else
            text = "Более свежих списков в файле нет."
        end
        if count and count ~= total then
            text = text .. " Помощник получил " .. count .. " из " .. total .. " списков."
        end
        print("|cffc79c6eBISt|r — " .. text)
    end
    if token then BIStDB.lastHelperRun = token end
end

function addon:loadFreshLists()
    if type(BIStDB.downloadedLists) ~= "table" then BIStDB.downloadedLists = {} end
    for key, payload in pairs(BIStDB.downloadedLists) do applySnapshot(key, payload) end
    importPublished(BIStGuildLists)
    importHelperData(BIStDB.checkListsOnReload)
    BIStDB.checkListsOnReload = nil
    self:selectDataset()
end

-- Only opening the window reads disk. The first file works with older helpers
-- too. The other two modules allow fresh reads on subsequent openings.
local readers = {"BISt_Data", "BISt_HelperProbe", "BISt_HelperConfirm"}
local pendingDates = {}

function addon:checkWindowLists()
    self.windowCheckHint = nil
    self.windowCheckLabel = nil
    if InCombatLockdown() then
        self.windowCheckLabel = "После боя"
        self.windowCheckHint = "Чтобы проверить файлы, открой окно BISt после боя."
        return
    end
    local checked
    for _, name in ipairs(readers) do
        if not C_AddOns.IsAddOnLoaded(name) and (not C_AddOns.DoesAddOnExist or C_AddOns.DoesAddOnExist(name)) then
            BIStWindowData = nil
            if C_AddOns.LoadAddOn(name) then
                if BIStWindowData then
                    BIStAuto, BIStChecks, BIStReceipts = BIStWindowData.lists, BIStWindowData.checks, BIStWindowData.receipts
                end
                checked = name == "BISt_Data" or BIStWindowData ~= nil
                BIStWindowData = nil
                break
            end
        end
    end
    if not checked then
        -- Without a fresh read the button still reflects the last known lists.
        self.windowCheckHint = "Если помощник скачал списки после последней проверки, введи /reload, чтобы применить их."
    end
    pendingDates = {}
    for key, payload in pairs(BIStAuto or {}) do
        local stamp = type(payload) == "string" and payload:match("^([^|]+)|")
        local phases, dataset, cls, spec, phase = snapshotTarget(key)
        if phases and stamp and (not self.liveDates[key] or stamp > self.liveDates[key])
            and (phase == "Sets" or not dataset.catalogs[cls .. "|" .. spec])
            and decodeSnapshot(payload, phase) then
            pendingDates[key] = stamp
        end
    end
end

function addon:hasWindowUpdate()
    for key, stamp in pairs(pendingDates) do
        if not self.liveDates[key] or stamp > self.liveDates[key] then return true end
    end
    return false
end

function addon:forceUpdate()
    if not self:hasWindowUpdate() then return end
    importHelperData(true)
    self:reloadData()
    self:refreshVisibleTooltip()
end
