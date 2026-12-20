-- F/P find players. I/Y/N invite, accept or decline. After acceptance
-- only the chosen sender and channel can exchange M manifests, R requests
-- and data. K acknowledges verified data. X cancels the session.
-- In 2.7+ I/Y negotiate streams: W probes whispers, J requests a batch,
-- T carries a numbered packet, U requests missing packets. Older clients
-- use R/D for per-list transfers.
local addon, L = BIStAddon, BIStAddon.L
local prefix, chunk, maxBody = "BIStSync2", 200, 65536
local forever = WOW_PROJECT_ID == (WOW_PROJECT_FOREVER or 18)
local streamChunk, maxStream = 216, 1024*1024
local keys = {}
for _, class in ipairs(BISt_classes) do
    for _, spec in ipairs(class.specs) do
        for _, source in ipairs({"wh","wowtbc"}) do
            keys[#keys+1] = table.concat({source,class.name,spec,"Sets"}, "|")
        end
    end
end

-- Unlike the current catalog, this dictionary is fixed across daily builds.
-- An absent or different dictionary still permits the original stream format.
local dictionary = addon.syncRows
local function dictionaryChecksum()
    if not dictionary then return end
    local hashes = {}
    for i,key in ipairs(keys) do
        if type(dictionary[key])~="string" then return end
        hashes[i]=addon.dataChecksum(key.."|"..dictionary[key])
    end
    return addon.dataChecksum(table.concat(hashes))
end
local dictionaryID = dictionaryChecksum()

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
    return public[key] and key or "WHISPER"
end

local function label(key)
    return ({GUILD=L.SyncGuild, PARTY=L.SyncParty, RAID=L.SyncRaid,
        INSTANCE_CHAT=L.SyncInstance, WHISPER="WoW"})[channel(key)]
end

-- Only online WoW friends can initiate discovery by whisper.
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
    local function add(name, online)
        local id = fullName(name)
        if id and id ~= me and readable(online) and online then
            result[id] = id
        end
    end
    if C_FriendList and C_FriendList.GetNumFriends and C_FriendList.GetFriendInfoByIndex then
        for i=1,C_FriendList.GetNumFriends() do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info then add(info.name, info.connected) end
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
    local manifest, bodies, base, hashes = {}, {}, {}, {}
    local first, last = "999999999999", "000000000000"
    for i, key in ipairs(keys) do
        local stamp, body = (BIStDB.downloadedLists[key] or ""):match("^([^|]+)|(.+)$")
        if not body or #body > maxBody or not addon.validListDate(stamp) then return end
        local when = compact(stamp)
        if when < first then first = when end
        if when > last then last = when end
        bodies[i], manifest[i] = body, when .. addon.dataChecksum(body)
        -- The immutable catalog from the ZIP can also serve as a shared
        -- dictionary after either player has imported newer data.
        base[i] = ((BIStGuildLists or {})[key] or ""):match("^[^|]+|(.+)$") or ""
        hashes[i] = base[i]==body and manifest[i]:sub(13) or addon.dataChecksum(base[i])
    end
    local digest = addon.dataChecksum(table.concat(manifest))
    return {digest=digest, first=first, last=last, manifest=manifest, bodies=bodies,
        base=base, hashes=hashes, baseID=addon.dataChecksum(table.concat(hashes))}
end

-- Compress each source/spec independently. Native decoding is only used for
-- the base64 envelope; the zlib decoder enforces the output bound while inflating.
local function encode(body)
    local api = C_EncodingUtil
    if api and api.CompressString and api.EncodeBase64 and Enum.CompressionMethod then
        local bytes
        if Enum.CompressionLevel and Enum.CompressionLevel.OptimizeForSize then
            bytes = api.CompressString(body, Enum.CompressionMethod.Zlib, Enum.CompressionLevel.OptimizeForSize)
        else bytes = api.CompressString(body, Enum.CompressionMethod.Zlib) end
        local text = bytes and api.EncodeBase64(bytes)
        if text and #text < #body then return "Z" .. text end
    end
    return "P" .. body
end

local function decode(text, limit)
    if text:sub(1,1) == "P" then return text:sub(2) end
    if text:sub(1,1) == "Z" and C_EncodingUtil and C_EncodingUtil.DecodeBase64 then
        local bytes = C_EncodingUtil.DecodeBase64(text:sub(2))
        return addon.inflateBytes(bytes, limit or maxBody, coroutine.yield)
    end
end

local function progress(job, direction, who, done)
    local total = job.packets or job.total
    local percent = math.floor(100 * done / total)
    if percent == job.percent then return end
    job.percent = percent
    local step = math.floor(percent/25)
    local text = ("%s %s  %d%%  (%d/%d)"):format(direction, who, percent, math.floor(done), total)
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
local function send(key, message, passive, direct)
    local now, op = GetTime(), message:sub(1,1)
    credits = math.min(burst, credits + math.max(0,now-sampled)/refill)
    sampled = now
    local reserve = op=="F" and 2 or (op=="P" and 1 or 0)
    local ready = math.max(blockedUntil, now + (1+reserve-credits)*refill)
    if not direct and ready > now then return false, nil, ready end

    local ok, result, wrapped
    local ch = channel(key)
    if ch == "WHISPER" then
        ok, result, wrapped = pcall(C_ChatInfo.SendAddonMessage, prefix, message, ch, key)
    else
        ok, result, wrapped = pcall(C_ChatInfo.SendAddonMessage, prefix, message, ch)
    end
    if ok and type(wrapped)=="number" then result=wrapped end
    if ok and (result == true or result == 0 or (Enum.SendAddonMessageResult and
        result ~= nil and result == Enum.SendAddonMessageResult.Success)) then
        if not direct then credits, delay = credits-1, 0 end
        if session then session.sent = session.sent+1 end
        if op ~= "D" and op ~= "M" and op ~= "T" then trace("TX "..op.." / "..ch.." / "..#message.." B") end
        return true
    end
    if direct then return false end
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

-- Only the accepted peer can use the direct path. Confirm delivery with
-- a probe and fall back to the original route on failure or inside instances.
local function canWhisper()
    return session.peer and IsInInstance and not IsInInstance()
end

local function directPacket(op,args)
    local peer=session.peer
    return send(peer.name, op.." "..session.token..(args and " "..args or ""), false, true)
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
    local version = (addon.AddonNameAndVersion or ""):match("%d+%.%d+%.%d+") or "2.8.0"
    if send(key, table.concat({"P",token,playerID,first,last,version}," "), true) then
        offered[id] = {token=token, at=now, untilTime=now+130, guild=guildID()}
    end
end

local function priority(key)
    return ({WHISPER=1, PARTY=2, RAID=3, INSTANCE_CHAT=4, GUILD=5})[channel(key)]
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
    local id,requested = target:match("^(%x+) S (%x+)$")
    local stream = target==playerID.." S" or (id==playerID and #requested==8)
    if not stream and target ~= playerID then return end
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
    session.stream=stream
    session.dict=requested==dictionaryID and dictionaryID or nil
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
    local major,minor=peer.version:match("^(%d+)%.(%d+)")
    session.stream=tonumber(major)>2 or (major=="2" and tonumber(minor)>=7)
    if tonumber(major)>2 or (major=="2" and tonumber(minor)>=8) then session.dict=dictionaryID end
    local suffix=session.dict and " S "..session.dict or (session.stream and " S" or "")
    control("I", peer.id..suffix, function() session.deadline=GetTime()+40 end)
end

local function transfer()
    local now = GetTime()
    trace(session.dict and "dictionary "..session.dict or "legacy")
    session.mode, session.deadline, session.nextSend = "transfer", now+3600, now
    session.tx = {page=1, wanted={}, total=0, done=0, deadline=now+120}
    rx = {sender=session.peer.name, deadline=now+30, manifest={}, tries=0}
    if session.stream and canWhisper() then session.probe=true end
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
    control("Y", session.dict and "S "..session.dict or (session.stream and "S" or nil), transfer)
end

-- Stream format for 2.7+. The request bit mask defines the record order.
-- L is literal, B uses rows from the shared ZIP, C uses the receiver's
-- current list if it exactly matches the sender's bundled reference.
local function references(body)
    local byRow, rows = {}, {}
    for row in body:gmatch("[^=;/]+") do
        rows[#rows+1]=row
        byRow[row]=#rows
    end
    return byRow, rows
end

-- Group item IDs for the same slot so zlib can reuse patterns across
-- specs within its window. Preserve the original ordering in the layout.
local function groupRows(records)
    local columns, indices = {}, {}
    for i, record in ipairs(records) do
        records[i]=record:gsub("[^=;/]+",function(row)
            local slot,values=row:match("^([%a%d ]+):(.+)$")
            if not slot then return end
            if not indices[slot] then
                indices[slot]=#columns+1
                columns[#columns+1]={}
            end
            local column=columns[indices[slot]]
            column[#column+1]=values
            return slot.."*"
        end)
        coroutine.yield()
    end
    for i,column in ipairs(columns) do columns[i]=table.concat(column,"!") end
    return table.concat(records,"~").."#"..table.concat(columns,"#")
end

-- E records keep all separators. _ repeats the row in place, @n copies
-- row n. After +, A..Z select items in that row and digits followed by
-- a dot insert an ID. A colon replaces the enchant, including clearing it.
local function slotPatch(body,base)
    local refs,rows=references(base)
    local bySlot={}
    for i,r in ipairs(rows) do
        local slot,values,enchant=r:match("^([^:]+):([^:]+):(.*)$")
        if slot then
            local map={}
            local k=0
            for v in values:gmatch("[^,]+") do
                k=k+1
                if k<=26 then map[v]=string.char(64+k) end
            end
            local choices=bySlot[slot] or {}
            choices[#choices+1]={index=i, items=map, enchant=enchant}
            bySlot[slot]=choices
        end
    end
    local i=0
    return (body:gsub("[^=;/]+",function(r)
        i=i+1
        if rows[i]==r then return "_" end
        if refs[r] then return "@"..refs[r] end
        local slot,values,enchant=r:match("^([^:]+):([^:]+):(.*)$")
        if not bySlot[slot] then return r end
        if #values>2048 then return r end
        local best=r
        for _,ref in ipairs(bySlot[slot]) do
            local items={}
            for v in values:gmatch("[^,]+") do
                if #v>7 or #items>=256 then return r end
                items[#items+1]=ref.items[v] or (v..".")
            end
            local prefixRow=ref.index==i and "" or "@"..ref.index
            local suffix=enchant==ref.enchant and "" or ":"..enchant
            local choice=prefixRow.."+"..table.concat(items)..suffix
            if #choice<#best then best=choice end
        end
        return best
    end))
end

local function restoreSlotPatch(body,base)
    local _,rows=references(base)
    local i=0
    local size=0
    local function restore(r)
        if r=="_" then return assert(rows[i]) end
        local idx=r:match("^@(%d+)$")
        if idx then return assert(rows[tonumber(idx)]) end
        local which,patch=r:match("^(@?%d*)%+(.+)$")
        if not patch then return r end
        if which~="" and not which:match("^@%d+$") then error("Invalid slot reference") end
        local original=assert(rows[tonumber(which:sub(2)) or i])
        local slot,values,enchant=original:match("^([^:]+):([^:]+):(.*)$")
        if not slot then error("Invalid reference row") end
        local items={}
        for v in values:gmatch("[^,]+") do items[#items+1]=v end
        local ids,extra=patch:match("^([^:]+):(.*)$")
        local encoded=ids or patch
        local out={}
        local pos=1
        while pos<=#encoded do
            if #out>=256 then error("Too many items") end
            local c=encoded:byte(pos)
            if c>=65 and c<=90 then
                out[#out+1]=assert(items[c-64])
                pos=pos+1
            else
                local finish=assert(encoded:find(".",pos,true))
                local item=encoded:sub(pos,finish-1)
                if #item>7 or not item:match("^%d+$") then error("Invalid item ID") end
                out[#out+1]=item
                pos=finish+1
            end
        end
        return slot..":"..table.concat(out,",")..":"..(extra or enchant)
    end
    return (body:gsub("[^=;/]+",function(r)
        i=i+1
        local expanded=restore(r)
        size=size+#expanded+1
        if size>maxBody+1 then error("Too large") end
        return expanded
    end))
end

local function packStream(bits, baseID)
    local records = {}
    for i=1,#keys do
        if bits:sub(i,i)=="1" then
            local body, base = current.bodies[i], current.base[i]
            local mode
            if baseID==current.baseID then mode="B"
            elseif rx.manifest[i] and rx.manifest[i]:sub(13)==current.hashes[i] then mode="C" end
            local record="L"..body
            if session.dict then
                local patch=slotPatch(body,dictionary[keys[i]])
                if #patch<#body then record="E"..patch end
            end
            if mode and base~="" then
                local byRow=references(base)
                local patch=body:gsub("[^=;/]+",function(row)
                    if #row>5 and byRow[row] then return "@"..byRow[row] end
                end)
                if #patch+1<#record then record=mode..patch end
            end
            records[#records+1]=record
            coroutine.yield()
        end
    end
    return encode(groupRows(records))
end

local function unpackStream()
    local raw=decode(table.concat(rx.stream),maxStream)
    if not raw or #raw>maxStream then return end
    local header=raw:find("#",1,true)
    if not header then return end
    local offset, total, nextColumn=1,0,header+1
    local columns={}
    local function fill(row)
        if row:sub(-1)~="*" then return end
        local slot=row:sub(1,-2)
        local column=columns[slot]
        if not column then
            local last=raw:find("#",nextColumn,true) or (#raw+1)
            if last<=nextColumn then error("Missing column") end
            column={data=raw:sub(nextColumn,last-1),pos=1}
            columns[slot],nextColumn=column,last+1
        end
        local pos=column.pos
        local last=column.data:find("!",pos,true) or (#column.data+1)
        if last<=pos then error("Incomplete column") end
        column.pos=last+1
        return slot..":"..column.data:sub(pos,last-1)
    end
    local layout=raw:sub(1,header-1)
    for i=1,#keys do
        if rx.needed[i] then
            local last=layout:find("~",offset,true) or header
            local mode=raw:sub(offset,offset)
            local body=layout:sub(offset+1,last-1):gsub("[^=;/]+",fill)
            offset=last+1
            if #body>maxBody then return end
            if mode=="E" and session.dict then
                body=restoreSlotPatch(body,dictionary[keys[i]])
            elseif mode=="B" or mode=="C" then
                local _, rows=references(mode=="B" and current.base[i] or current.bodies[i])
                local size=#body
                body=body:gsub("@(%d+)",function(id)
                    local row=rows[tonumber(id)]
                    if not row then error("Invalid row index") end
                    size=size+#row-1-#id
                    if size>maxBody then error("List too large") end
                    return row
                end)
            elseif mode~="L" then return end
            total=total+#body
            if total>maxStream then return end
            rx.data[i]="P"..body
            coroutine.yield()
        end
    end
    return offset==header+1
end

local function requestStream()
    if not rx.stream then
        rx.direct=session.directSeen and canWhisper() or false
        rx.request=rx.bits.." "..current.baseID.." "..(rx.direct and "1" or "0")
        return
    end
    -- Limit each repair request to one packet, even with extensive loss.
    local missing={}
    for i=1,rx.packets do
        if not rx.stream[i] then missing[#missing+1]=i end
        if #missing>=32 then break end
    end
    rx.repair=table.concat(missing,",")
end

local function receiveStream(args,now)
    local n,total,data=args:match("^(%d+) (%d+) (.+)$")
    n,total=tonumber(n),tonumber(total)
    if not n or n<1 or n>total or total>math.ceil(maxStream/streamChunk)
        or #data>streamChunk or (n~=total and #data~=streamChunk) then return end
    if not rx.stream then
        rx.stream,rx.packets,rx.count={},total,0
        trace("RX / "..total.." packets")
    end
    if rx.packets~=total or rx.stream[n] then return end
    rx.size=rx.size+#data
    if rx.size>maxStream then return stop(L.SyncInvalid,true) end
    rx.stream[n],rx.count=data,rx.count+1
    rx.tries, rx.deadline=0,now+15
    if n==total and rx.count<total then rx.deadline=now+2 end
    progress(rx,L.SyncReceive,rx.sender,rx.count)
    if rx.count==total then
        rx.done,rx.request,rx.repair=rx.total,nil,nil
    end
end

local function requestMissing()
    local bits = {}
    for i = 1, #keys do
        bits[i] = rx.needed[i] and not rx.data[i] and "1" or "0"
    end
    if session.stream then
        rx.bits=table.concat(bits)
        requestStream()
    else rx.request = table.concat(bits) end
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
    if rx.stream and not unpackStream() then return false end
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
    elseif op=="J" and session.stream and not tx.confirmed then
        local bits,baseID,direct=args:match("^([01]+) (%x+) ([01])$")
        if not bits or #bits~=#keys or #baseID~=8 or not bits:find("1") then return end
        if not tx.bits then
            tx.bits,tx.repair,tx.part=bits,{},1
            tx.total=select(2,bits:gsub("1",""))
            tx.direct=direct=="1" and canWhisper()
            tx.job=coroutine.create(function() return packStream(bits,baseID) end)
            log(L.SyncSend.." "..rx.sender.." / "..tx.total)
        elseif bits==tx.bits and tx.stream then
            tx.direct,tx.part=false,1
        end
        tx.deadline=now+120
    elseif op=="U" and tx.stream and not tx.confirmed and not args:find("[^0-9,]") then
        for id in args:gmatch("%d+") do
            local index=tonumber(id)
            if index>=1 and index<=tx.packets then tx.repair[index]=true end
        end
        tx.deadline=now+120
    elseif op=="T" and session.stream and rx.bits and not rx.job and not rx.complete then
        receiveStream(args,now)
    elseif op=="R" and not session.stream and #args == #keys and not args:find("[^01]") then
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
    elseif op=="D" and not session.stream and rx.needed and not rx.job and not rx.complete then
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
    if session.probe then
        session.probe=nil
        directPacket("W")
    elseif rx.ack then
        if emit("K") then rx.ack=nil end
    elseif rx.query then
        if emit("Q") then rx.query=nil end
    elseif rx.repair then
        if emit("U",rx.repair) then rx.repair=nil end
    elseif rx.request then
        if emit(session.stream and "J" or "R",rx.request) then rx.request=nil end
    elseif tx.page then
        local first = tx.page
        local last = math.min(#keys, first+9)
        if emit("M",current.digest.." "..first.." "..table.concat(current.manifest,"",first,last)) then
            tx.page = last<#keys and last+1 or nil
        end
    elseif not tx.confirmed and tx.stream then
        local repair=next(tx.repair)
        local n=repair or tx.part
        if n>tx.packets then return end
        local data=tx.stream:sub((n-1)*streamChunk+1,n*streamChunk)
        local args=n.." "..tx.packets.." "..data
        local ok
        if tx.direct and not repair then
            ok=canWhisper() and directPacket("T",args)
            if not ok then
                tx.direct=false
                trace("TX / fallback / "..session.peer.channel)
            end
        end
        if ok or emit("T",args) then
            tx.deadline=now+120
            if repair then tx.repair[n]=nil
            else
                tx.part=n+1
                progress(tx,L.SyncSend,rx.sender,n)
            end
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
    if tx.job then
        local start=debugprofilestop()
        repeat
            local ok,value=coroutine.resume(tx.job)
            if not ok then return stop(L.SyncInvalid,true) end
            if coroutine.status(tx.job)=="dead" then
                if not value or #value>maxStream then return stop(L.SyncInvalid,true) end
                tx.job,tx.stream,tx.packets=nil,value,math.ceil(#value/streamChunk)
                trace("TX / "..tx.packets.." packets / "..(tx.direct and "WHISPER" or session.peer.channel))
                break
            end
        until debugprofilestop()-start>=3
    end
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
        session.nextSend=now+((tx.direct and tx.stream) and 0.35 or 0.30)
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
    names[#names+1] = ("WoW %d"):format(counts.WHISPER or 0)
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
    if event~="CHAT_MSG_ADDON" then return end
    local name=fullName(sender)
    local key
    if ch=="WHISPER" then key=name elseif public[ch] then key=ch end
    if not name then return trace("RX "..op.." / "..event.." / missing sender / "..tostring(ch)) end
    if not key then return trace("RX "..op.." / "..event.." / unknown channel / "..tostring(ch)) end
    if name==me then
        if op=="F" then trace("ECHO F / "..channel(key)) end
        return
    end
    if session then session.received = session.received+1 end
    if op~="M" and op~="D" and op~="T" then trace("RX "..op.." / "..channel(key).." / "..name) end
    local now = GetTime()
    if op=="F" then return probe(key,name,token,now) end
    if op=="I" then return invite(key,name,token,args,now) end
    if session.mode=="search" then
        if op=="P" and not session.finished then found(key,name,args) end
        return
    end
    if session.stream and ch=="WHISPER" and name==session.peer.name then
        if op=="W" then session.directSeen=true return end
        if op=="T" and session.mode=="transfer" and rx.direct then return receive(op,args,now) end
    end
    if key~=session.peer.key or name~=session.peer.name then return end
    if op=="X" then return stop(name.." / "..L.SyncStop) end
    if session.mode=="waiting" then
        if op=="Y" then
            session.dict=session.dict and args=="S "..session.dict and session.dict or nil
            session.stream=session.stream and (args=="S" or session.dict~=nil)
            transfer()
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
    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
end
