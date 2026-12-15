"""Run with python publisher/verify_guild.py (lupa.lua51, no WoW or network)."""
import base64
import collections
from pathlib import Path
import zlib

from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
clients = []
queue = collections.deque()
now = 100
counts = collections.Counter()
blocks = set()
traffic = []
drop = corrupt = False


def send(name, tag, msg, channel, target=None):
    global drop, corrupt
    assert channel in (b"GUILD", b"WHISPER") and tag == b"BIStGuild1"
    assert (channel == b"WHISPER") == bool(target)
    traffic.append((name,channel,target,msg[:1]))
    assert len(msg) <= 240
    counts[msg[:1]] += 1
    if msg.startswith(b"D "):
        blocks.add(msg.split()[2])
        if drop:
            drop = False
            return 0
        if corrupt:
            corrupt = False
            msg = msg[:-1] + (b"A" if msg[-1:] != b"A" else b"B")
    queue.append((name, msg, channel, target))
    return 0


def step(seconds):
    global now
    for _ in range(round(seconds * 10)):
        now += 0.1
        for client in clients:
            client.eval(b"tick")()
        while queue:
            who, msg, channel, target = queue.popleft()
            for client in clients:
                if target and target != client.globals().identity + b"-Server":
                    continue
                client.eval(b"receive")(who, msg, channel)


def client(name, fresh=False, raw=False):
    lua = LuaRuntime(encoding=None)
    g = lua.globals()
    g.identity = name.encode()
    g.clock = lambda: now
    g.outgoing = send
    g.zipBytes = lambda body, method: zlib.compress(body)
    g.encode64 = base64.b64encode
    g.decode64 = base64.b64decode
    lua.execute(b"""
        date, GetServerTime = os.date, function() return 1800000000 end
        GetTime = clock
        debugprofilestop = function() return os.clock()*1000 end
        Enum = {CompressionMethod={Zlib=1}}
        C_EncodingUtil = {CompressString=zipBytes, EncodeBase64=encode64, DecodeBase64=decode64}
        C_ChatInfo = {
            RegisterAddonMessagePrefix=function() return 0 end,
            SendAddonMessage=function(...) return outgoing(identity, ...) end,
        }
        guild="Test"
        IsInGuild=function() return guild~=nil end
        GetRealmName=function() return "Server" end
        GetGuildInfo=function() return guild end
        InCombatLockdown=function() return combat end
        UnitGUID=function() return identity end
        UnitName=function() return identity end
        friends = {}
        C_FriendList = {
            GetNumFriends=function() return #friends end,
            GetFriendInfoByIndex=function(i) return {name=friends[i], connected=true} end,
        }
        function CreateFrame()
            watcher={events={}}
            function watcher:SetScript(k,v) self[k]=v end
            function watcher:RegisterEvent(event) self.events[event]=true end
            function watcher:UnregisterEvent(event) self.events[event]=nil end
            return watcher
        end
        function tick() if watcher.OnUpdate then watcher:OnUpdate() end end
        function receive(name, data, channel)
            if watcher.events.CHAT_MSG_ADDON then
                watcher:OnEvent("CHAT_MSG_ADDON","BIStGuild1",data,channel,name)
            end
        end
        function fight(v)
            combat=v
            watcher:OnEvent(v and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
        end
        BIStDB={}
        math.randomseed(identity:byte(1))
    """)
    for module in ("BISt_classes", "Locales/enUS", "Localization", "Config", "lib/BIStInflate",
                   "LiveLists", "JsonImport", "GuildSync", "GuildData"):
        lua.execute((ROOT / "BISt" / (module + ".lua")).read_bytes())
    if raw:
        g.C_EncodingUtil = None
    g.fresh = fresh
    lua.execute(b"""
        a=BIStAddon
        a.db={char={class_index=3,spec_index=1,data_source="wowtbc",setChoices={}}}
        function a:reloadData() refreshed=(refreshed or 0)+1 end
        function a:refreshVisibleTooltip() end
        function a:selectDataset() end
        key="wh|Mage|Arcane|Sets"
        function makeNew(all, unchanged)
            local updates={}
            for k,v in pairs(BIStGuildLists) do
                local body=v:match("|(.+)$")
                if not unchanged and (all or k==key) then
                    body="54657374=unavailable/"..body
                end
                updates[k]="2026-12-17 00:00 UTC|"..body
            end
            BIStAuto=updates
            a:loadFreshLists()
            a:guildListsChanged()
        end
        a:loadFreshLists()
        if fresh then makeNew(false) end
        a:initGuildSync()
        assert(not a:guildSyncEnabled())
        function toggle(v) return a:setGuildSync(v) end
        function version() return BIStDB.downloadedLists[key] end
    """)
    clients.append(lua)
    return lua


def version(c):
    return c.eval(b"version()")


def enabled(c, value=True):
    assert c.eval(b"toggle")(value) == value


def reset():
    traffic.clear()
    clients.clear()
    counts.clear()
    blocks.clear()
    queue.clear()


def run():
    global drop, corrupt
    a, b, off = client("A", True), client("B"), client("C")
    old = version(b)
    enabled(a)
    enabled(b)
    step(50)
    assert version(b) == version(a) != old and version(off) == old, counts
    assert len(blocks) == 1 and b.eval(b"refreshed")==1, counts
    assert b.eval(b"a.db.char.class_index==3 and a.db.char.spec_index==1")
    clients.remove(a)
    enabled(off)
    step(55)
    assert version(off) == version(b), counts
    print("OK: opt-in, one changed block, offline origin, relay, selection", counts)
    reset()
    a, b = client("A"), client("B")
    enabled(a)
    enabled(b)
    step(12)
    assert not counts[b"D"]
    a.execute(b"makeNew(false,true)")
    step(18)
    assert version(b)==version(a) and not counts[b"D"], counts
    print("OK: manual update announcement and date-only refresh without data packets")
    reset()
    a, b = client("A", True, True), client("B", raw=True)
    enabled(a)
    enabled(b)
    drop = True
    step(85)
    assert version(a)==version(b), counts
    print("OK: missing packet repair and plain text fallback")
    reset()
    a, b = client("A", True), client("B")
    enabled(a)
    enabled(b)
    corrupt = True
    step(38)
    assert counts[b"D"] and version(b)==old and b.eval(b"refreshed") is None, counts
    print("OK: corruption discarded without committing partial data")
    reset()
    a, b = client("A"), client("B")
    a.execute(b"makeNew(true)")
    enabled(a)
    enabled(b)
    step(18)
    assert counts[b"D"] and version(b)==old
    b.execute(b"fight(true)")
    step(4)
    b.execute(b"fight(false)")
    step(15)
    enabled(b, False)
    step(5)
    assert version(b)==old
    enabled(b)
    step(510)
    assert version(a)==version(b) and len(blocks)==56, counts
    for key, value in a.eval(b"BIStDB.downloadedLists").items():
        assert b.eval(b"BIStDB.downloadedLists")[key]==value
    print("OK: combat, disable mid-transfer, recovery, 56/56 lists", counts)
    b.execute(b'guild="Other"; watcher:OnEvent("PLAYER_GUILD_UPDATE"); assert(not a:guildSyncEnabled())')
    reset()
    a, b = client("A", True), client("B")
    enabled(a)
    enabled(b)
    step(15)
    b.execute(b"BIStDB.downloadedLists[key]='2026-12-18 00:00 UTC|'..version():match('|(.+)$'); a:loadFreshLists(); a:guildListsChanged()")
    step(55)
    assert version(b).startswith(b"2026-12-18")
    print("OK: guild switch and newer local data preserved")
    reset()
    a = client("A", True)
    others = [client(chr(i)) for i in range(66, 78)]
    for c in [a] + others:
        enabled(c)
    step(60)
    assert all(version(c) == version(a) for c in others), counts
    assert counts[b"D"] < 15, counts
    print("OK: 12 concurrent recipients share a broadcast", counts)
    reset()
    a, b = client("A", True), client("B")
    enabled(a)
    enabled(b)
    b.execute(b"""
        receive("Other","H abcdef01 202612170000 202612170000 abcdef12","WHISPER")
        assert(not a:guildStatus())
        function a:isImportBusy() return true end
    """)
    step(28)
    assert counts[b"D"] and version(b) == old
    b.execute(b"function a:isImportBusy() return false end")
    step(5)
    assert version(b) == version(a)
    print("OK: private messages ignored, clipboard import has priority")
    reset()
    a, b, c, outsider = client("A",True), client("B"), client("C"), client("D")
    a.execute(b'guild=nil; friends={"B","C"}; a.db.char.friendSelection={["B-Server"]=true}; a:setFriendSync(true)')
    for who in [b,c,outsider]:
        who.execute(b'guild=nil; friends={"A-Server"}; a:setFriendSync(true)')
    step(40)
    assert version(b) == version(c) == version(a) and version(outsider) == old, counts
    assert all(channel==b"WHISPER" and target!=b"D-Server" for _,channel,target,_ in traffic)
    assert not a.eval(b"a:guildSyncEnabled()") and a.eval(b"a:syncEnabled()")
    print("OK: all friends, no guild, direct only, legacy filter ignored")
    reset()
    a, b = client("A",True), client("B")
    a.execute(b'friends={"B"}; a:setFriendSync(true)')
    b.execute(b'friends={"A"}; a:setFriendSync(true)')
    step(6)
    b.execute(b'friends={}; watcher:OnEvent("FRIENDLIST_UPDATE")')
    step(20)
    assert version(b) == old
    b.execute(b'receive("A-Other","H abcdef01 202612170000 202612170000 abcdef12","WHISPER"); assert(not a:guildStatus())')
    b.execute(b'friends={"A"}; watcher:OnEvent("FRIENDLIST_UPDATE")')
    step(50)
    assert version(b)==version(a),counts
    print("OK: removal cancels transfer, online event starts sync")
    reset()
    a, b, c = client("A", True), client("B"), client("C")
    a.execute(b'a.db.char.guildSelection={}; a.db.char.selectionGuild="Test-Server"; friends={"C"}; a:setFriendSync(true)')
    enabled(a)
    enabled(b)
    c.execute(b'friends={"A"}; a:setFriendSync(true)')
    step(60)
    assert version(a)==version(b)==version(c), counts
    assert {ch for name,ch,_,_ in traffic if name==b"A"} == {b"WHISPER",b"GUILD"}
    print("OK: whole guild and friends in parallel, legacy empty selection ignored")
    reset()
    a,b = client("A",True),client("B")
    a.execute(b"""
        WOW_PROJECT_ID=17
        BNGetNumFriends=function() return 1 end
        C_BattleNet={
            GetFriendNumGameAccounts=function() return 4 end,
            GetFriendGameAccountInfo=function(_,i)
                return {isOnline=i~=4, clientProgram="WoW", characterName=i==1 and "B" or "Hidden",
                    realmName=i==2 and "Other" or "Server", wowProjectID=i==3 and 1 or 17}
            end
        }
        a:setFriendSync(true)
    """)
    b.execute(b'friends={"A"};a:setFriendSync(true)')
    step(40)
    assert version(b)==version(a)
    assert all(t in (b"A-Server",b"B-Server") for _,_,t,_ in traffic)
    print("OK: Battle.net character filtered by client, realm and online status")
    b.execute(b"""
        for _,ch in ipairs({"GUILD","PARTY","RAID","INSTANCE_CHAT"}) do
            receive("A","H abcdef01 202612180000 202612180000 abcdef12",ch)
        end
        receive("A-Other","H abcdef01 202612180000 202612180000 abcdef12","WHISPER")
        assert(not a:guildStatus())
    """)
    print("OK: wrong realm, disabled guild, party and raid ignored")
    reset()
    a,b = client("A",True),client("B")
    enabled(a)
    step(10)
    b.execute(b'a:requestGuildSync(); assert(not a:guildSyncEnabled() and not a.db.char.syncFriends)')
    step(55)
    assert version(b) == version(a), counts
    b.execute(b'assert(not watcher.events.CHAT_MSG_ADDON and not a.db.char.syncGuild and not a.db.char.syncFriends)')
    print("OK: one-time guild update with both disabled, listener removed")
    reset()
    a,b = client("A",True),client("B")
    a.execute(b'guild=nil; friends={"B"}; a:setFriendSync(true)')
    step(10)
    b.execute(b'guild=nil; friends={"A"}; a:requestGuildSync()')
    step(55)
    assert version(b) == version(a), counts
    b.execute(b'assert(not watcher.events.CHAT_MSG_ADDON and not a.db.char.syncFriends)')
    print("OK: one-time update without guild, settings unchanged")
    reset()
    a = client("A")
    a.execute(b'friends={"B"}; a:requestGuildSync()')
    step(25)
    assert {ch for _,ch,_,_ in traffic} == {b"GUILD",b"WHISPER"}
    a.execute(b'assert(not watcher.events.CHAT_MSG_ADDON and not a:syncEnabled())')
    traffic.clear()
    a.execute(b'a:setFriendSync(true); a:requestGuildSync()')
    step(25)
    assert {ch for _,ch,_,_ in traffic} == {b"WHISPER"}
    print("OK: idle timeout, manual check respects friends-only mode")


if __name__ == "__main__":
    run()
