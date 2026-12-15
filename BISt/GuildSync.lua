-- One guild broadcast can serve many clients. H advertises a catalog, Q asks
-- for its manifest, M lists dates/checksums, R requests a bitmap, D carries data.
-- Use GUILD for all guild members and WHISPER only for online friends.
-- Checksums verify integrity only.
local addon, L = BIStAddon, BIStAddon.L
local prefix, chunk, maxBody = "BIStGuild1", 200, 65536
local keys = {}
for _, class in ipairs(BISt_classes) do
    for _, spec in ipairs(class.specs) do
        for _, source in ipairs({"wh","wowtbc"}) do
            keys[#keys+1] = table.concat({source,class.name,spec,"Sets"}, "|")
        end
    end
end

local function guildID()
    if not IsInGuild or not IsInGuild() then return end
    local name, _, _, realm = GetGuildInfo("player")
    if name and name ~= "" then
        return name .. "-" .. (realm and realm ~= "" and realm or GetRealmName())
    end
end

local frame, active, registered, current, rx
local wake, interrupted, guild, oneShot
local nextHello, nextSend, manualAt, status, statusUntil
local seen, retries, peers, routes = {}, 0, {}, {}
local GUILD = "*"

local function readable(v)
    return not issecretvalue or not issecretvalue(v)
end

-- Keep the realm in the identity even when WoW omits it for a local whisper.
local function fullName(name, realm)
    if not readable(name) or not readable(realm) or type(name) ~= "string" or name == "" then return end
    local character, suffix = name:match("^([^-]+)%-(.+)$")
    realm = suffix or realm or (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName()
    if not readable(realm) or not realm or realm == "" then return end
    return (character or name).."-"..realm:gsub("%s+", "")
end

local function onlineFriends()
    local result = {}
    local me = UnitName and fullName(UnitName("player"))
    local function add(name, online, realm)
        local id = fullName(name, realm)
        if id and id ~= me and readable(online) and online then
            result[id] = true
        end
    end
    if C_FriendList and C_FriendList.GetNumFriends and C_FriendList.GetFriendInfoByIndex then
        for i=1,C_FriendList.GetNumFriends() do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info then add(info.name, info.connected) end
        end
    end
    -- Only use the character currently playing this client on our realm.
    -- No BattleTags, account names or account IDs are stored or transmitted.
    local bn = C_BattleNet
    if BNGetNumFriends and WOW_PROJECT_ID and bn and bn.GetFriendNumGameAccounts and bn.GetFriendGameAccountInfo then
        local here = GetRealmName():gsub("%s+", "")
        for i=1,(BNGetNumFriends() or 0) do
            for j=1,(bn.GetFriendNumGameAccounts(i) or 0) do
                local game = bn.GetFriendGameAccountInfo(i,j)
                if game and readable(game.isOnline) and game.isOnline and readable(game.clientProgram)
                    and game.clientProgram == "WoW" and readable(game.wowProjectID)
                    and game.wowProjectID == WOW_PROJECT_ID and readable(game.realmName)
                    and game.realmName and game.realmName:gsub("%s+", "") == here then
                    add(game.characterName,true,game.realmName)
                end
            end
        end
    end
    return result
end

local function routeFor(key)
    local route = routes[key]
    if not route then
        route = {key=key, wanted={}, sent={}, lastQuery=-1000, failures=0}
        routes[key] = route
    end
    return route
end

local function permitted(key)
    if key == GUILD then return guild and guild == guildID() end
    return peers[key]
end

local function show(key, seconds, ...)
    status = key and L[key]:format(...) or nil
    statusUntil = seconds and (GetTime() + seconds) or nil
    if addon.updateGuildStatus then addon:updateGuildStatus(status) end
end

function addon:guildStatus()
    return status
end

function addon:guildSyncEnabled()
    return not oneShot and guild ~= nil and guild == guildID()
end

function addon:syncEnabled()
    return active and (self:guildSyncEnabled() or self.db.char.syncFriends) or false
end

local function compact(stamp)
    return (stamp:gsub("%D",""))
end

local function expand(s)
    if #s ~= 12 or not s:match("^%d+$") then return end
    local stamp = s:sub(1,4).."-"..s:sub(5,6).."-"..s:sub(7,8).." "..s:sub(9,10)..":"..s:sub(11).." UTC"
    if addon.validListDate(stamp) then return stamp end
end

local function buildCatalog()
    local manifest, bodies = {}, {}
    local first, last = "999999999999", "000000000000"
    for i, key in ipairs(keys) do
        local stamp, body = (BIStDB.downloadedLists[key] or ""):match("^([^|]+)|(.+)$")
        if not body or #body > maxBody or not addon.validListDate(stamp) then return end
        local when = compact(stamp)
        if when < first then first = when end
        if when > last then last = when end
        bodies[i], manifest[i] = body, when .. addon.dataChecksum(body)
    end
    local digest = addon.dataChecksum(table.concat(manifest))
    local id = addon.dataChecksum((UnitGUID("player") or UnitName("player")) .. digest)
    return {id=id, digest=digest, first=first, last=last, manifest=manifest, bodies=bodies}
end

-- Compress each source/spec independently. Native decoding is only used for
-- the base64 envelope; the zlib decoder enforces the output bound while inflating.
local function encode(body)
    local api = C_EncodingUtil
    if api and api.CompressString and api.EncodeBase64 and Enum.CompressionMethod then
        local bytes = api.CompressString(body, Enum.CompressionMethod.Zlib)
        local text = bytes and api.EncodeBase64(bytes)
        if text and #text < #body then return "Z" .. text end
    end
    return "P" .. body
end

local function decode(text)
    if text:sub(1,1) == "P" then return text:sub(2) end
    if text:sub(1,1) == "Z" and C_EncodingUtil and C_EncodingUtil.DecodeBase64 then
        local bytes = C_EncodingUtil.DecodeBase64(text:sub(2))
        return addon.inflateBytes(bytes, maxBody, coroutine.yield)
    end
end

local function resetTransfers()
    rx, routes = nil, {}
end

local function stopExchange()
    frame:UnregisterEvent("CHAT_MSG_ADDON")
    frame:SetScript("OnUpdate", nil)
    resetTransfers()
    active, current, nextHello, seen, peers = nil, nil, nil, {}, {}
    guild, oneShot, interrupted = nil, nil, nil
end

local function restart(delay)
    resetTransfers()
    current, nextHello, seen, retries = nil, GetTime() + delay, {}, 0
end

function addon:guildListsChanged()
    if not active then return end
    if oneShot then
        stopExchange()
        show(nil)
        return
    end
    restart(1)
    show(nil)
    wake()
end

local function fail(now)
    if rx then seen[rx.sender] = now + 40 end
    rx = nil
    show("SyncInterrupted", 8)
    if not oneShot and retries < 2 then
        retries = retries + 1
        nextHello = now + 45 + math.random()*5
    end
end

local function send(route, message)
    if not permitted(route.key) then return false end
    local result
    if route.key == GUILD then
        result = C_ChatInfo.SendAddonMessage(prefix, message, "GUILD")
    else
        result = C_ChatInfo.SendAddonMessage(prefix, message, "WHISPER", route.key)
    end
    if result == true or result == 0 or (Enum.SendAddonMessageResult and
        result == Enum.SendAddonMessageResult.Success) then
        route.failures = 0
        if oneShot and message:sub(1,1) == "H" then oneShot.untilTime = GetTime()+15 end
        return true
    end
    route.failures = route.failures+1
    route.retry = GetTime() + route.failures*2
    if route.failures >= 4 then
        routes[route.key] = nil
        if rx and rx.route == route then fail(GetTime()) end
    end
    return false
end

local function requestMissing()
    local bits = {}
    for i = 1, #keys do
        bits[i] = rx.needed[i] and not rx.data[i] and "1" or "0"
    end
    rx.request = "R "..rx.id.." "..table.concat(bits)
    rx.requestAt = GetTime() + math.random()*1.5
end

local function readManifest(now)
    if addon.dataChecksum(table.concat(rx.manifest)) ~= rx.digest then return fail(now) end
    rx.needed, rx.data, rx.parts, rx.dates = {}, {}, {}, {}
    rx.total, rx.done, rx.size, rx.repairs = 0, 0, 0, 0
    local changed = false
    for i, entry in ipairs(rx.manifest) do
        local stamp = expand(entry:sub(1,12))
        if not stamp then return fail(now) end
        if stamp > (addon.liveDates[keys[i]] or "") then
            changed, rx.dates[i] = true, stamp
            if entry:sub(13) ~= current.manifest[i]:sub(13) then
                rx.needed[i], rx.total = true, rx.total + 1
            end
        end
    end
    if not changed then
        seen[rx.sender], rx = now + 120, nil
        show(nil)
        return
    end
    if rx.total > 0 then requestMissing() end
    rx.deadline = now + 24
end

local function finishTransfer()
    local incoming, size = {}, 0
    for i, key in ipairs(keys) do
        if rx.dates[i] then
            local body = current.bodies[i]
            if rx.needed[i] then body = decode(rx.data[i]) end
            if not body or #body > maxBody or body:find("[^%w :;,=/%-]")
                or addon.dataChecksum(body) ~= rx.manifest[i]:sub(13) then return false end
            size = size + #body
            if size > 1024*1024 then return false end
            incoming[key] = rx.dates[i] .. "|" .. body
            coroutine.yield()
        end
    end
    return addon:applyGuildSnapshots(keys, incoming, coroutine.yield)
end

local function receivePart(args, now)
    local index, n, total, data = args:match("^(%d+) (%d+) (%d+) (.+)$")
    index, n, total = tonumber(index), tonumber(n), tonumber(total)
    if not index or not rx.needed[index] or rx.data[index] or #data > chunk or
        n < 1 or n > total or total > math.ceil((maxBody+1)/chunk) then return end
    local part = rx.parts[index] or {count=0, total=total}
    if part.total ~= total or part[n] then return end
    rx.size = rx.size + #data
    if rx.size > 1024*1024 then return fail(now) end
    part[n], part.count, rx.parts[index] = data, part.count+1, part
    rx.deadline = now + 24
    if part.count == total then
        rx.data[index], rx.parts[index] = table.concat(part), nil
        rx.done = rx.done+1
        show("SyncProgress", nil, rx.sender, rx.done, rx.total)
    end
end

local function offer(tx, id, args, sender, now, probe)
    local first, last, digest = args:match("^(%d+) (%d+) (%x+)$")
    if not digest or #digest ~= 8 or digest == current.digest or not expand(first)
        or not expand(last) or first > last then return end
    -- A new member's hello is also a probe. Delay and suppress equivalent replies.
    if probe and current.last > first and not tx.replyAt then
        tx.replyAt = now + 1 + math.random()*3
        tx.replyAt = math.max(tx.replyAt, (tx.replied or -10) + 10)
    end
    for key, untilTime in pairs(seen) do if untilTime <= now then seen[key] = nil end end
    if last <= current.first or (seen[sender] or 0) > now then return end
    if rx and (rx.needed or last <= rx.last) then return end
    rx = {route=tx, id=id, sender=sender, last=last, digest=digest, manifest={},
        query=now + 0.6 + math.random(), deadline=now+16}
    show("SyncChecking", nil)
end

local function receive(message, sender, key)
    if #message > 250 or not current then return end
    local op, id, args = message:match("^(%u) (%x+) ?(.*)$")
    if not id or #id ~= 8 then return end
    local now = GetTime()
    local tx = routeFor(key)
    if op == "H" or op == "A" then
        if args == current.first.." "..current.last.." "..current.digest then tx.replyAt = nil end
        if id ~= current.id then offer(tx, id, args, sender, now, op == "H") end
    elseif op == "Q" then
        if id == current.id and now - tx.lastQuery >= 4 then
            tx.page, tx.lastQuery = 1, now
        elseif rx and rx.route == tx and rx.id == id then rx.query = nil end
    elseif op == "R" and #args == #keys and not args:find("[^01]") then
        if id == current.id and now - tx.lastQuery < 600 then
            for i = 1, #keys do
                if args:sub(i,i) == "1" and (tx.sent[i] or -10) < now-5 then tx.wanted[i] = true end
            end
        elseif rx and rx.route == tx and rx.id == id and rx.request == message then rx.request = nil end
    elseif rx and rx.route == tx and rx.id == id and rx.sender == sender and not rx.job then
        if op == "M" and not rx.needed then
            local start, data = args:match("^(%d+) (%x+)$")
            start = tonumber(start)
            if not start or start < 1 or start > #keys or #data % 20 ~= 0 or start+#data/20-1 > #keys then return end
            for pos=1,#data,20 do
                rx.manifest[start] = data:sub(pos,pos+19)
                start = start+1
            end
            for i = 1,#keys do if not rx.manifest[i] then return end end
            readManifest(now)
        elseif op == "D" and rx.needed then receivePart(args, now) end
    end
end

-- One packet per tick, never catch up in bursts. Repeated guild requests are
-- merged into a bounded set. A client only assembles its chosen sender's data.
local function pending(tx)
    return tx.page or tx.hello or tx.replyAt or tx.index or next(tx.wanted)
end

local function transmit(now)
    if nextHello and now >= nextHello then
        nextHello = nil
        if guild then routeFor(GUILD).hello = true end
        for key in pairs(peers) do routeFor(key).hello = true end
    end
    if rx and (not rx.route.retry or rx.route.retry <= now) then
        if rx.query and now >= rx.query then
            if send(rx.route, "Q "..rx.id) then rx.query = nil end
            return
        elseif rx.request and now >= rx.requestAt then
            if send(rx.route, rx.request) then rx.request = nil end
            return
        end
    end
    -- Share a single send budget between all peers. A slow friend never
    -- stalls guild traffic, and a response never goes to a different peer.
    local tx, best
    for _, route in pairs(routes) do
        if pending(route) and (route.retry or 0) <= now and permitted(route.key) then
            local ready = route.hello or route.page or (route.replyAt and route.replyAt <= now)
            if ready or route.index or next(route.wanted) then
                local score = (ready and 0 or 1)
                if not tx or score < best or (score == best and (route.last or 0) < (tx.last or 0)) then
                    tx, best = route, score
                end
            end
        end
    end
    if not tx then return end
    tx.last = now
    if tx.page then
        local first = tx.page
        local last = math.min(#keys, first+9)
        if send(tx, "M "..current.id.." "..first.." "..table.concat(current.manifest,"",first,last)) then
            tx.page = last < #keys and last+1 or nil
        end
    elseif tx.hello or (tx.replyAt and now >= tx.replyAt) then
        local op = tx.hello and "H" or "A"
        if send(tx, table.concat({op,current.id,current.first,current.last,current.digest}," ")) then
            if tx.replyAt then tx.replied = now end
            tx.hello, tx.replyAt = nil, nil
        end
    elseif tx.index or next(tx.wanted) then
        if not tx.index then
            tx.index = next(tx.wanted)
            tx.text, tx.part = encode(current.bodies[tx.index]), 1
        end
        local n, index = tx.part, tx.index
        local total = math.ceil(#tx.text/chunk)
        local data = tx.text:sub((n-1)*chunk+1,n*chunk)
        if send(tx, ("D %s %d %d %d %s"):format(current.id,index,n,total,data)) then
            tx.part = n+1
            if n == total then
                tx.sent[index], tx.wanted[index], tx.index, tx.text = now, nil, nil, nil
            end
        end
    end
end

local function verify(now)
    if not rx.job then
        rx.job = coroutine.create(finishTransfer)
        show("SyncChecking", nil)
    end
    local start = debugprofilestop()
    repeat
        local ok, result = coroutine.resume(rx.job)
        if not ok or coroutine.status(rx.job) == "dead" then
            if not ok or not result then return fail(now) end
            local sender, changed = rx.sender, rx.total
            if oneShot then
                stopExchange()
                frame:SetScript("OnUpdate", function(self)
                    if not statusUntil or GetTime() >= statusUntil then
                        show(nil)
                        self:SetScript("OnUpdate", nil)
                    end
                end)
            else
                restart(2 + math.random()*3)
            end
            show("SyncDone", 15, sender)
            if changed > 0 then print("|cffc79c6eBISt|r — " .. status) end
            return
        end
    until debugprofilestop() - start >= 3
end

local function tick()
    local now = GetTime()
    if not active or InCombatLockdown() then return end
    if statusUntil and now >= statusUntil then show(nil) end
    if not current then
        if now < nextHello then return end
        current = buildCatalog()
        if not current then
            show("SyncInterrupted", 10)
            if oneShot then nextHello = nil else nextHello = now + 90 end
            return
        end
    end
    if rx and rx.needed and rx.total == rx.done then
        if not addon:isImportBusy() then verify(now) end
        return
    end
    if rx and now >= rx.deadline then
        if rx.needed and rx.repairs < 2 then
            rx.repairs, rx.deadline = rx.repairs+1, now+24
            requestMissing()
        else fail(now) end
    end
    if now >= nextSend then
        nextSend = now + 0.30
        transmit(now)
    end
end

local function busy()
    if rx or nextHello or statusUntil then return true end
    for _, route in pairs(routes) do if pending(route) then return true end end
end

local function update()
    if oneShot and (GetTime() >= oneShot.limit or (GetTime() >= oneShot.untilTime and not busy())) then
        stopExchange()
        show(nil)
        return
    end
    if not oneShot and not busy() then
        frame:SetScript("OnUpdate", nil)
        return
    end
    tick()
end

wake = function()
    if active and not InCombatLockdown() then frame:SetScript("OnUpdate", update) end
end

local function refresh(force)
    local db = addon.db.char
    if force then oneShot = nil end
    local oldGuild = guild
    local allowedGuild = oneShot and oneShot.guild or db.syncGuild
    guild = allowedGuild and allowedGuild == guildID() and allowedGuild or nil
    local friends = db.syncFriends or oneShot
    if not registered or not (guild or friends) then
        if active then
            stopExchange()
            show(nil)
        end
        return
    end

    local previous = peers
    peers = friends and onlineFriends() or {}
    if force or not active or guild ~= oldGuild then
        active, nextSend, manualAt = true, 0, 0
        restart(2+math.random()*3)
        frame:RegisterEvent("CHAT_MSG_ADDON")
        show(nil)
    else
        for key in pairs(routes) do
            if not permitted(key) then
                if rx and rx.route == routes[key] then
                    rx = nil
                    show(nil)
                end
                routes[key] = nil
            end
        end
        for key in pairs(peers) do
            if not previous[key] then routeFor(key).hello = true end
        end
    end
    wake()
end

-- A button press may temporarily opt into both channels. Never change the
-- saved checkboxes or start automatic retries after the one-time exchange.
function addon:requestGuildSync()
    local now = GetTime()
    if not registered then print("|cffc79c6eBISt|r — " .. L.SyncOff) return end
    if InCombatLockdown() or rx or now < (manualAt or 0) then return end
    if not self:syncEnabled() then
        oneShot = {guild=guildID(), untilTime=now+15, limit=now+900}
    end
    refresh()
    manualAt = now+10
    seen, retries, nextHello = {}, 0, now
    show("SyncChecking", 15)
    wake()
end

function addon:setGuildSync(enabled)
    local id = guildID()
    self.db.char.syncGuild = enabled and id or nil
    refresh(true)
    if enabled and not self:guildSyncEnabled() then print("|cffc79c6eBISt|r — " .. L.SyncOff) end
    return self:guildSyncEnabled()
end

function addon:setFriendSync(enabled)
    self.db.char.syncFriends = enabled and true or nil
    refresh(true)
    return self.db.char.syncFriends == true
end

function addon:initGuildSync()
    if frame then return end
    frame = CreateFrame("Frame")
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix and C_ChatInfo.SendAddonMessage then
        local result = C_ChatInfo.RegisterAddonMessagePrefix(prefix)
        registered = result == true or result == 0 or
            (C_ChatInfo.IsAddonMessagePrefixRegistered and C_ChatInfo.IsAddonMessagePrefixRegistered(prefix))
    end
    frame:SetScript("OnEvent", function(_, event, tag, message, channel, sender)
        if event == "CHAT_MSG_ADDON" then
            if not active or (issecretvalue and
                (issecretvalue(tag) or issecretvalue(message) or issecretvalue(channel) or issecretvalue(sender))) then return end
            if tag ~= prefix or type(message) ~= "string" or type(sender) ~= "string" then return end
            if channel ~= "GUILD" and channel ~= "WHISPER" then return end
            local name = fullName(sender)
            if not name then return end
            local key
            if channel == "GUILD" and permitted(GUILD) then
                key = GUILD
            elseif channel == "WHISPER" and permitted(name) then
                key = name
            end
            if not key then return end
            if InCombatLockdown() then interrupted = true return end
            receive(message, name, key)
            wake()
        elseif event == "PLAYER_REGEN_DISABLED" then
            frame:SetScript("OnUpdate", nil)
            if active then
                interrupted = busy()
                resetTransfers()
            end
            show(nil)
        elseif event == "PLAYER_REGEN_ENABLED" then
            if active and interrupted then nextHello = GetTime()+3+math.random()*4 end
            interrupted = false
            wake()
        elseif (event == "FRIENDLIST_UPDATE" or event:sub(1,3) == "BN_") and not (oneShot or addon.db.char.syncFriends) then
            return
        else
            refresh()
        end
    end)
    for _, event in ipairs({"PLAYER_GUILD_UPDATE","PLAYER_ENTERING_WORLD",
                             "PLAYER_REGEN_DISABLED","PLAYER_REGEN_ENABLED"}) do frame:RegisterEvent(event) end
    for _, event in ipairs({"FRIENDLIST_UPDATE", "BN_DISCONNECTED", "BN_FRIEND_INFO_CHANGED", "BN_FRIEND_LIST_SIZE_CHANGED",
                             "BN_FRIEND_ACCOUNT_ONLINE", "BN_FRIEND_ACCOUNT_OFFLINE"}) do
        frame:RegisterEvent(event)
    end
    refresh()
end
