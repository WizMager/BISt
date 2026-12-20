-- F/P find players. I/Y/N invite, accept or decline. After acceptance
-- only the chosen sender and channel can exchange M manifests, R requests
-- and D chunks. K acknowledges verified data. X cancels the session.
local addon, L = BIStAddon, BIStAddon.L
local prefix, chunk, maxBody = "BIStSync2", 200, 65536
local forever = WOW_PROJECT_ID == (WOW_PROJECT_FOREVER or 18)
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
        if forever then return name end
        return name .. "-" .. (realm and realm ~= "" and realm or GetRealmName() or "")
    end
end

local frame, registered, session, current, rx, status
local verbose, history = false, {}
local public = {GUILD=true, PARTY=true, RAID=true, INSTANCE_CHAT=true}
local me, playerID, stop, update
local offered, cooldown = {}, {}
local function redraw()
    if addon.drawSync then addon:drawSync(session, status) end
end

local function chat(text)
    print("|cffc79c6eBISt|r — " .. text)
end

local function log(text, debugOnly)
    local elapsed = session and GetTime()-session.start or 0
    history[#history+1] = ("+%.1fs  %s"):format(elapsed, text)
    if #history > 70 then table.remove(history, 1) end
    if verbose or not debugOnly then chat(text) end
end

-- Count only messages for our prefix. Do not retain wire data or account IDs.
local function trace(text)
    if session or verbose then log(text,true) end
end

local function show(text, announce)
    if announce then log(text) end
    if text == status then return end
    status = text
    redraw()
    if addon.updateGuildStatus then addon:updateGuildStatus(text) end
end

function addon:guildStatus() return status end
function addon:syncRunning() return session ~= nil end

function addon:guildListsChanged()
    if session then stop(L.SyncStop.." / "..L.SyncImport, true) end
end

function addon:syncCommand(cmd)
    if cmd == "debug" then
        verbose = not verbose
        chat(L.SyncDebug.." "..(verbose and "ON" or "OFF").."   /bist log")
    elseif cmd == "log" then
        if #history == 0 then chat(L.SyncDebug.." / 0") end
        for _, line in ipairs(history) do chat(line) end
    elseif cmd == "stop" then
        if session then stop(L.SyncStop, true) else chat(L.SyncStop) end
    else return false end
    return true
end

local function readable(v)
    return not issecretvalue or not issecretvalue(v)
end

-- Forever has no realm suffix. Chat and friend lists use "First Last".
-- Keep both names for identity checks and for WHISPER targets.
local function fullName(name, realm)
    if not readable(name) or not readable(realm) or type(name) ~= "string" or name == "" then return end
    if forever then
        name = name:gsub("%-$", ""):gsub("^([^%s%-]+)%-([^%s%-]+)$", "%1 %2")
        if name ~= "" then return name end
        return
    end
    local character, suffix = name:match("^([^-]+)%-(.+)$")
    realm = suffix or (realm ~= "" and realm) or (GetNormalizedRealmName and GetNormalizedRealmName())
    if not readable(realm) then return end
    if not realm or realm == "" then realm = GetRealmName() end
    if not readable(realm) then return end
    if not realm or realm == "" then return name end
    return (character or name).."-"..realm:gsub("%s+", "")
end

local function playerName()
    if not forever then return fullName(UnitName("player")) end
    local name = GetUnitName and fullName(GetUnitName("player"))
    if name and name:find(" ", 1, true) then return name end
    local first, last = (UnitFullName or UnitName)("player")
    if readable(first) and readable(last) and first and last and last ~= "" and not first:find(" ", 1, true) then
        return first.." "..last
    end
    return name or fullName(first)
end

local function channel(key)
    if type(key) == "number" then return "Battle.net" end
    return public[key] and key or "WHISPER"
end

local function label(key)
    return ({GUILD=L.SyncGuild, PARTY=L.SyncParty, RAID=L.SyncRaid,
        INSTANCE_CHAT=L.SyncInstance, WHISPER="WoW"})[channel(key)] or "Battle.net"
end

-- Map each transport to its allowed destination. Never accept a whisper
-- from an arbitrary character or a Battle.net game ID outside this set.
local function destinations(friends)
    local result = {}
    if guildID() then result.GUILD = true end
    if IsInGroup then
        local home = LE_PARTY_CATEGORY_HOME
        if IsInGroup(home) then
            result[IsInRaid(home) and "RAID" or "PARTY"] = true
        end
        if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
            result.INSTANCE_CHAT = true
        end
    end
    if friends == false then return result end
    local function add(name, online, realm, key)
        local id = fullName(name, realm)
        if id and id ~= me and readable(online) and online then
            result[key or id] = id
        end
    end
    if C_FriendList and C_FriendList.GetNumFriends and C_FriendList.GetFriendInfoByIndex then
        for i=1,C_FriendList.GetNumFriends() do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info then add(info.name, info.connected) end
        end
    end
    local bn = C_BattleNet
    if BNGetNumFriends and bn then
        local function addGame(game)
            if not game or not readable(game.clientProgram) or game.clientProgram ~= (BNET_CLIENT_WOW or "WoW")
                or not readable(game.isOnline) or not game.isOnline
                or not readable(game.isAppearOffline) or game.isAppearOffline
                or not readable(game.wowProjectID) or (game.wowProjectID and game.wowProjectID ~= WOW_PROJECT_ID)
                or not readable(game.gameAccountID) or not readable(game.realmName) then return end
            local account = game.gameAccountID
            if bn.SendGameData and type(account) == "number" and account ~= 0 then
                add(game.characterName, true, game.realmName, account)
            elseif game.realmName and game.realmName == GetRealmName() then
                add(game.characterName, true, game.realmName)
            end
        end
        for i=1,(BNGetNumFriends() or 0) do
            -- The main presence can be populated even when the per-game list is empty.
            local friend = bn.GetFriendAccountInfo and bn.GetFriendAccountInfo(i)
            if friend then addGame(friend.gameAccountInfo) end
            if bn.GetFriendNumGameAccounts and bn.GetFriendGameAccountInfo then
                for j=1,(bn.GetFriendNumGameAccounts(i) or 0) do
                    addGame(bn.GetFriendGameAccountInfo(i,j))
                end
            end
        end
    end
    return result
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
    return {digest=digest, first=first, last=last, manifest=manifest, bodies=bodies}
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

local function progress(job, direction, who, done)
    local percent = math.floor(100 * done / job.total)
    if percent == job.percent then return end
    job.percent = percent
    local step = math.floor(percent/25)
    local text = ("%s %s  %d%%  (%d/%d)"):format(direction, who, percent, math.floor(done), job.total)
    if step ~= job.step then
        job.step = step
        log(text)
    end
    if rx.complete or job == rx then show(text) end
end

-- Discovery and transfers share one prefix, including across sessions.
-- Leave headroom for invitations, acknowledgements and cancellation.
local burst, refill = 7, 1.05
local credits, sampled, blockedUntil, delay = burst, 0, 0, 0
local function send(key, message, passive)
    local now, op = GetTime(), message:sub(1,1)
    credits = math.min(burst, credits + math.max(0,now-sampled)/refill)
    sampled = now
    local reserve = op=="F" and 2 or (op=="P" and 1 or 0)
    local ready = math.max(blockedUntil, now + (1+reserve-credits)*refill)
    if ready > now then return false, nil, ready end

    local ok, result, wrapped
    local ch = channel(key)
    if ch == "Battle.net" then
        ok, result, wrapped = pcall(C_BattleNet.SendGameData, key, prefix, message)
    elseif ch == "WHISPER" then
        ok, result, wrapped = pcall(C_ChatInfo.SendAddonMessage, prefix, message, ch, key)
    else
        ok, result, wrapped = pcall(C_ChatInfo.SendAddonMessage, prefix, message, ch)
    end
    if ok and type(wrapped)=="number" then result=wrapped end
    if ok and (result == true or result == 0 or (Enum.SendAddonMessageResult and
        result ~= nil and result == Enum.SendAddonMessageResult.Success)) then
        credits, delay = credits-1, 0
        if session then session.sent = session.sent+1 end
        if op ~= "D" and op ~= "M" then trace("TX "..op.." / "..ch.." / "..#message.." B") end
        return true
    end
    local throttle = Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.AddonMessageThrottle
    if ok and result == (throttle or 3) then
        delay = math.min(6, math.max(2, delay*2))
        credits, blockedUntil = 0, now+delay
        if session then
            session.throttles = (session.throttles or 0)+1
            if session.throttles==1 then log(L.SyncThrottle.." / "..ch) end
        end
        return false, nil, blockedUntil
    end
    local code = tostring(result)
    for name,value in pairs(Enum.SendAddonMessageResult or {}) do
        if value == result then code = name.." ("..code..")" break end
    end
    local reason = L.SyncError.." / "..ch.." / "..code
    if not passive or verbose or session then log(reason) end
    return false, reason
end

local function packet(op, args)
    return send(session.peer.key, op.." "..session.token..(args and " "..args or ""))
end

-- A temporary rate limit must not consume an invitation or an acceptance.
local function control(op, args, success)
    local ok, reason, retryAt = packet(op, args)
    if retryAt then
        session.control = {op=op, args=args, success=success, at=retryAt}
        return
    end
    session.control = nil
    if not ok then return stop(reason) end
    success()
end

stop = function(text, cancel)
    if session then
        if cancel and session.peer and not InCombatLockdown() then packet("X") end
        log(("%s  TX %d / RX %d / throttle %d"):format(addon.AddonNameAndVersion or "BISt",
            session.sent, session.received, session.throttles or 0), true)
    end
    log(text)
    session, current, rx = nil, nil, nil
    show(text)
    redraw()
    local untilTime = GetTime()+12
    frame:SetScript("OnUpdate", function(self)
        if GetTime() >= untilTime then
            self:SetScript("OnUpdate", nil)
            show(nil)
        end
    end)
end

function addon:cancelSync()
    if session then stop(L.SyncStop, true) end
end

local function begin(mode, token)
    history = {}
    local now = GetTime()
    session = {mode=mode, start=now, token=token, guild=guildID(), sent=0, received=0,
        players={}, list={}, nextSend=now, nextStatus=now, deadline=now+60}
    frame:SetScript("OnUpdate", update)
end

local function available(key, name)
    local allowed = destinations(not public[key])[key]
    if key == "GUILD" and session and session.guild ~= guildID() then return false end
    return allowed == true or (allowed and allowed == name)
end

-- Respond only to a probe on an allowed channel. A reply contains a
-- character identifier, version and date range, never a gear list.
local function probe(key, name, token, now)
    if session and session.mode ~= "search" or addon:isImportBusy() then return trace("F / "..L.SyncBusy) end
    if not available(key, name) then return trace("F / "..channel(key).." / "..L.SyncOff) end
    for id, item in pairs(offered) do if item.untilTime < now then offered[id] = nil end end
    local id = name.."|"..tostring(key)
    if offered[id] and now < offered[id].at+4 then return end
    local first, last = "999999999999", "000000000000"
    for _, k in ipairs(keys) do
        local stamp = addon.liveDates[k]
        if not stamp then return trace("F / "..L.SyncCatalog.." / "..k) end
        local when = compact(stamp)
        if when < first then first = when end
        if when > last then last = when end
    end
    local version = (addon.AddonNameAndVersion or ""):match("%d+%.%d+%.%d+") or "2.6.3"
    if send(key, table.concat({"P",token,playerID,first,last,version}," "), true) then
        offered[id] = {token=token, at=now, untilTime=now+130, guild=guildID()}
    end
end

local function priority(key)
    return ({WHISPER=1, ["Battle.net"]=2, PARTY=3, RAID=4, INSTANCE_CHAT=5, GUILD=6})[channel(key)]
end

local function found(key, name, args)
    if not session.probed[key] then return trace("P / unexpected channel") end
    local id, first, last, version = args:match("^(%x+) (%d+) (%d+) (%d+%.%d+%.%d+)$")
    if not id or #id ~= 8 or #version>16 then return trace("P / format / "..#args.." B") end
    if id == playerID then return trace("P / duplicate ID") end
    if not expand(first) or not expand(last) or first>last then return trace("P / "..L.BadDate) end
    if not available(key,name) then return trace("P / "..L.SyncOff) end
    local peer = session.players[id]
    if not peer then
        if #session.list >= 500 then return end
        peer = {id=id, first=expand(first), last=expand(last), version=version, channels={}}
        session.players[id] = peer
        session.list[#session.list+1] = peer
        local info = L.SyncFound.." "..#session.list.." / "..name.." / "..label(key).." / "..peer.last
        if last > current.last then info = info.." / "..L.SyncNew end
        log(info, #session.list>10)
    end
    peer.channels[key] = name
    if not peer.key or priority(key)<priority(peer.key) then
        peer.name, peer.key, peer.channel = name, key, label(key)
    end
    redraw()
end

local function invite(key, name, token, target, now)
    if target ~= playerID then return end
    local item = offered[name.."|"..tostring(key)]
    if not item or item.token ~= token or item.untilTime < now or not available(key,name)
        or key=="GUILD" and guildID()~=item.guild then return end
    for sender,untilTime in pairs(cooldown) do if untilTime<now then cooldown[sender]=nil end end
    if cooldown[name] then
        if not session or session.token~=token then send(key,"B "..token,true) end
        return
    end
    cooldown[name] = now+30
    if session and session.mode~="search" or addon:isImportBusy() then
        send(key, "B "..token, true)
        return
    end
    begin("invite", token)
    session.peer = {key=key, name=name, channel=label(key)}
    session.deadline = now+30
    show(L.SyncInvite.." "..name.." / "..label(key), true)
    redraw()
end

function addon:selectSyncPeer(peer)
    if not session or session.mode~="search" or session.players[peer.id] ~= peer then return end
    if InCombatLockdown() then return stop(L.SyncCombat) end
    if self:isImportBusy() then return stop(L.SyncImport) end
    local selected
    for key, name in pairs(peer.channels) do
        if available(key,name) and (not selected or priority(key)<priority(selected)) then selected=key end
    end
    if not selected then return stop(L.SyncLost) end
    peer.key, peer.name, peer.channel = selected, peer.channels[selected], label(selected)
    session.peer, session.mode, session.deadline = peer, "waiting", GetTime()+35
    show(L.SyncWaiting.." "..peer.name.." / "..peer.channel, true)
    redraw()
    control("I", peer.id, function() session.deadline=GetTime()+40 end)
end

local function transfer()
    local now = GetTime()
    session.mode, session.deadline, session.nextSend = "transfer", now+3600, now
    session.tx = {page=1, wanted={}, total=0, done=0, deadline=now+120}
    rx = {sender=session.peer.name, deadline=now+30, manifest={}, tries=0}
    show(L.SyncChecking.." "..rx.sender.." / "..session.peer.channel, true)
    redraw()
end

function addon:answerSync(accept)
    if not session or session.mode ~= "invite" or session.control then return end
    if InCombatLockdown() then return stop(L.SyncCombat) end
    if not available(session.peer.key,session.peer.name) then return stop(L.SyncLost) end
    if not accept then
        packet("N")
        return stop(L.SyncDeclined)
    end
    if self:isImportBusy() then return stop(L.SyncImport,true) end
    current = buildCatalog()
    if not current then return stop(L.SyncCatalog,true) end
    session.deadline=GetTime()+9
    control("Y", nil, transfer)
end

local function requestMissing()
    local bits = {}
    for i = 1, #keys do
        bits[i] = rx.needed[i] and not rx.data[i] and "1" or "0"
    end
    rx.request = table.concat(bits)
end

local function readManifest(now)
    if addon.dataChecksum(table.concat(rx.manifest)) ~= rx.digest then return stop(L.SyncInvalid,true) end
    rx.needed, rx.data, rx.parts, rx.dates = {}, {}, {}, {}
    rx.total, rx.done, rx.size, rx.tries = 0, 0, 0, 0
    local changed, newest = 0, ""
    for i, entry in ipairs(rx.manifest) do
        local stamp = expand(entry:sub(1,12))
        if not stamp then return stop(L.SyncInvalid,true) end
        if stamp > (addon.liveDates[keys[i]] or "") then
            changed, rx.dates[i] = changed+1, stamp
            newest = (stamp > newest and stamp or newest)
            if entry:sub(13) ~= current.manifest[i]:sub(13) then
                rx.needed[i], rx.total = true, rx.total + 1
            end
        end
    end
    if changed == 0 then
        log(rx.sender.." / "..(current.digest==rx.digest and L.SyncSame or L.SyncCurrent))
        rx.complete, rx.ack, rx.changed = true, true, 0
        return
    end
    rx.changed = changed
    log(("%s / %s / %s / %d"):format(rx.sender, L.SyncNew, newest, changed))
    if rx.total > 0 then
        progress(rx, L.SyncReceive, rx.sender, 0)
        requestMissing()
    else
        log(L.SyncDates)
    end
    rx.deadline = now + 35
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
    if rx.size > 1024*1024 then return stop(L.SyncInvalid,true) end
    part[n], part.count, rx.parts[index] = data, part.count+1, part
    -- Only a new part counts as progress. Independent stalls each get a
    -- full retry budget and duplicates cannot keep a dead session alive.
    rx.deadline, rx.tries = now+35, 0
    if part.count == total then
        rx.data[index], rx.parts[index] = table.concat(part), nil
        rx.done = rx.done+1
    end
    progress(rx, L.SyncReceive, rx.sender, rx.done + (part.count < total and part.count/total or 0))
end


local function verify()
    if not rx.job then
        rx.job = coroutine.create(finishTransfer)
        show(L.SyncVerify.." "..rx.sender, true)
    end
    local start = debugprofilestop()
    repeat
        local ok, result = coroutine.resume(rx.job)
        if not ok or coroutine.status(rx.job) == "dead" then
            if not ok or not result then
                if not ok then log(tostring(result), true) end
                return stop(L.SyncInvalid,true)
            end
            rx.complete, rx.ack = true, true
            show(("%s / %s / %d"):format(L.SyncDone, rx.sender, rx.changed), true)
            return
        end
    until debugprofilestop()-start >= 3
end

local function receive(op, args, now)
    local tx = session.tx
    if op=="K" then
        tx.confirmed = true
        log(L.SyncAck.." / "..rx.sender)
    elseif op=="Q" then
        tx.page = 1
    elseif op=="R" and #args == #keys and not args:find("[^01]") then
        tx.deadline = now+120
        for i = 1, #keys do
            if args:sub(i,i)=="1" and not tx.wanted[i] then
                tx.wanted[i], tx.total = true, tx.total+1
            end
        end
        if tx.total>0 then log(L.SyncSend.." "..rx.sender.." / "..(tx.total-tx.done)) end
    elseif op=="M" and not rx.needed then
        local digest, start, data = args:match("^(%x+) (%d+) (%x+)$")
        start = tonumber(start)
        if not start or #digest~=8 or start<1 or start>#keys or #data%20~=0 or start+#data/20-1>#keys then return end
        rx.digest = digest
        for pos=1,#data,20 do
            if not rx.manifest[start] then rx.deadline, rx.tries = now+30, 0 end
            rx.manifest[start] = data:sub(pos,pos+19)
            start = start+1
        end
        for i=1,#keys do if not rx.manifest[i] then return end end
        readManifest(now)
    elseif op=="D" and rx.needed and not rx.job and not rx.complete then
        receivePart(args, now)
    end
end

-- Limit the shared send rate and give confirmations and repair requests priority.
local function transmit(now)
    local tx = session.tx
    local function emit(op,args)
        local ok, reason, retryAt = packet(op,args)
        if retryAt then
            session.nextSend = retryAt
            return false
        end
        if ok then
            session.failures = 0
            return true
        end
        session.failures = (session.failures or 0)+1
        session.nextSend = now+session.failures*2
        if session.failures>=4 then stop(reason) end
    end
    if rx.ack then
        if emit("K") then rx.ack=nil end
    elseif rx.query then
        if emit("Q") then rx.query=nil end
    elseif rx.request then
        if emit("R",rx.request) then rx.request=nil end
    elseif tx.page then
        local first = tx.page
        local last = math.min(#keys, first+9)
        if emit("M",current.digest.." "..first.." "..table.concat(current.manifest,"",first,last)) then
            tx.page = last<#keys and last+1 or nil
        end
    elseif not tx.confirmed and next(tx.wanted) then
        if not tx.index then
            tx.index = next(tx.wanted)
            tx.text, tx.part = encode(current.bodies[tx.index]), 1
        end
        local n, index = tx.part, tx.index
        local total = math.ceil(#tx.text/chunk)
        local data = tx.text:sub((n-1)*chunk+1,n*chunk)
        if emit("D",("%d %d %d %s"):format(index,n,total,data)) then
            tx.deadline, tx.part = now+120, n+1
            progress(tx, L.SyncSend, rx.sender, tx.done+n/total)
            if n==total then
                tx.done = tx.done+1
                tx.wanted[index], tx.index, tx.text = nil,nil,nil
            end
        end
    end
end

local function search(now)
    if now>=session.deadline then
        if #session.list==0 then return stop(session.error or L.SyncNone) end
        if not session.finished then
            session.finished = true
            session.deadline = now+55
            show(L.SyncFound.." "..#session.list.." / "..L.SyncPick, true)
        else stop(L.SyncTimeout) end
        return
    end
    if session.finished then return end
    if #session.queue==0 and #session.list==0 and not session.retried and now-session.start>=25 then
        session.retried = true
        log(L.SyncRetry.." / "..L.SyncSearch,true)
        for key in pairs(session.probed) do session.queue[#session.queue+1]=key end
    end
    if now>=session.nextSend and #session.queue>0 then
        session.nextSend = now+0.20
        local key = table.remove(session.queue,1)
        if available(key,session.allowed[key]) then
            local ok, reason, retryAt = send(key,"F "..session.token)
            if retryAt then
                session.nextSend = retryAt
                table.insert(session.queue,1,key)
                return
            end
            if ok then session.probed[key]=true else session.error=reason end
        end
    end
    if #session.queue==0 and not next(session.probed) then return stop(session.error or L.SyncOff) end
    if now>=session.nextStatus then
        session.nextStatus = now+0.5
        show(("%s %d:%02d / %s %d"):format(L.SyncSearch, math.floor(math.ceil(session.deadline-now)/60), math.ceil(session.deadline-now)%60, L.SyncFound, #session.list))
    end
end

update = function()
    local now = GetTime()
    if InCombatLockdown() then return stop(L.SyncCombat) end
    if session.mode=="search" then return search(now) end
    if now>=session.deadline then return stop(L.SyncTimeout.." / "..session.peer.name,true) end
    if now>=(session.recheck or 0) then
        session.recheck = now+2
        if not available(session.peer.key,session.peer.name) then return stop(L.SyncLost) end
    end
    if session.control then
        local item = session.control
        if now>=item.at then control(item.op,item.args,item.success) end
        return
    end
    if session.mode~="transfer" then return end
    local tx = session.tx
    if not rx.complete then
        if rx.needed and rx.total==rx.done then
            if not addon:isImportBusy() then verify() end
            if not session then return end
        elseif now>=rx.deadline then
            if rx.tries>=2 then return stop(L.SyncTimeout.." / "..(rx.needed and L.SyncReceive or L.SyncChecking).." / "..rx.sender,true) end
            rx.tries, rx.deadline = rx.tries+1, now+35
            log(L.SyncRetry.." "..rx.tries.."/2 / "..rx.sender)
            if rx.needed then requestMissing() else rx.query=true end
        end
    end
    if rx.complete and not rx.ack and tx.confirmed then
        local result = rx.changed>0 and (L.SyncDone.." "..rx.changed) or L.SyncCurrent
        return stop(rx.sender.." / "..result.." / "..L.SyncAck)
    end
    if not tx.confirmed and now>tx.deadline then return stop(L.SyncTimeout.." / "..L.SyncSend.." "..rx.sender,true) end
    if now>=session.nextSend then
        session.nextSend=now+0.30
        transmit(now)
    end
end

function addon:requestGuildSync()
    if not registered then return chat(L.SyncError.." / RegisterAddonMessagePrefix") end
    if session then redraw() return chat((status or L.SyncChecking).." / /bist stop") end
    if InCombatLockdown() then return chat(L.SyncCombat) end
    if self:isImportBusy() then return chat(L.SyncImport) end
    current = buildCatalog()
    if not current then return stop(L.SyncCatalog) end
    begin("search",addon.dataChecksum(playerID..tostring(GetTime())..tostring(math.random())))
    session.allowed, session.queue, session.probed = destinations(), {}, {}
    local counts, names = {}, {}
    for key in pairs(session.allowed) do
        counts[channel(key)] = (counts[channel(key)] or 0)+1
        session.queue[#session.queue+1] = key
    end
    if #session.queue==0 then return stop(L.SyncOff) end
    table.sort(session.queue,function(a,b) return priority(a)>priority(b) end)
    for _, key in ipairs({"GUILD","PARTY","RAID","INSTANCE_CHAT"}) do
        if counts[key] then names[#names+1] = label(key) end
    end
    names[#names+1] = ("WoW %d / Battle.net %d"):format(counts.WHISPER or 0, counts["Battle.net"] or 0)
    session.channels = table.concat(names, " + ")
    show(L.SyncStart,true)
    log(session.channels)
    log((addon.AddonNameAndVersion or "BISt").." / "..expand(current.first).." - "..expand(current.last),true)
    redraw()
end

local function onEvent(_,event,tag,message,ch,sender)
    if event=="PLAYER_REGEN_DISABLED" then
        if session then stop(L.SyncCombat) end
        return
    end
    if not readable(tag) or tag~=prefix then return end
    if not readable(message) or not readable(ch) or not readable(sender) then return trace("RX / restricted") end
    if type(message)~="string" or #message>250 then return trace("RX / invalid length") end
    if InCombatLockdown() then return trace("RX / "..L.SyncCombat) end
    local op, token, args = message:match("^(%u) (%x+) ?(.*)$")
    if not token or #token~=8 then return trace("RX / format / "..#message.." B") end
    if op~="F" and op~="I" and (not session or token~=session.token) then return end
    local key, name
    if event=="BN_CHAT_MSG_ADDON" then
        if type(sender)~="number" then return end
        key = sender
        if session and session.peer and session.peer.key==key then name=session.peer.name
        else name=destinations()[key] end
    else
        name=fullName(sender)
        if ch=="WHISPER" then key=name elseif public[ch] then key=ch end
    end
    if not name then return trace("RX "..op.." / "..event.." / missing sender / "..tostring(ch)) end
    if not key then return trace("RX "..op.." / "..event.." / unknown channel / "..tostring(ch)) end
    if name==me then
        if op=="F" then trace("ECHO F / "..channel(key)) end
        return
    end
    if session then session.received = session.received+1 end
    if op~="M" and op~="D" then trace("RX "..op.." / "..channel(key).." / "..name) end
    local now = GetTime()
    if op=="F" then return probe(key,name,token,now) end
    if op=="I" then return invite(key,name,token,args,now) end
    if session.mode=="search" then
        if op=="P" and not session.finished then found(key,name,args) end
        return
    end
    if key~=session.peer.key or name~=session.peer.name then return end
    if op=="X" then return stop(name.." / "..L.SyncStop) end
    if session.mode=="waiting" then
        if op=="Y" then transfer()
        elseif op=="N" then stop(name.." / "..L.SyncDeclined)
        elseif op=="B" then stop(name.." / "..L.SyncBusy) end
    elseif session.mode=="transfer" then receive(op,args,now) end
end

function addon:initGuildSync()
    if frame then return end
    frame = CreateFrame("Frame")
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix and C_ChatInfo.SendAddonMessage then
        local result = C_ChatInfo.RegisterAddonMessagePrefix(prefix)
        registered = result == true or result == 0 or
            (C_ChatInfo.IsAddonMessagePrefixRegistered and C_ChatInfo.IsAddonMessagePrefixRegistered(prefix))
    end
    me = playerName()
    playerID = addon.dataChecksum(UnitGUID("player") or me)
    frame:SetScript("OnEvent",onEvent)
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:RegisterEvent("BN_CHAT_MSG_ADDON")
    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
end
