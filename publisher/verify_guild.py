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
    assert channel in (b"GUILD", b"WHISPER", b"PARTY", b"RAID", b"INSTANCE_CHAT") and tag == b"BIStSync2"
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
                if target and target != client.globals().whisperName:
                    continue
                client.eval(b"receive")(who, msg, channel)


def client(name, fresh=False, raw=False, forever=False, split=False, modern=False, newest=False, mismatch=False):
    lua = LuaRuntime(encoding=None)
    g = lua.globals()
    g.identity = name.encode()
    g.whisperName = g.identity if forever else g.identity+b"-Server"
    g.forever, g.split = forever, split
    g.clock = lambda: now
    g.outgoing = send
    g.zipBytes = lambda body, method, level=6: zlib.compress(body, level)
    g.encode64 = base64.b64encode
    g.decode64 = base64.b64decode
    lua.execute(b"""
        date, GetServerTime = os.date, function() return 1800000000 end
        GetTime = clock
        debugprofilestop = function() return os.clock()*1000 end
        Enum = {CompressionMethod={Zlib=1},SendAddonMessageResult={Success=0,AddonMessageThrottle=3}}
        C_EncodingUtil = {CompressString=zipBytes, EncodeBase64=encode64, DecodeBase64=decode64}
        C_ChatInfo = {
            RegisterAddonMessagePrefix=function() return 0 end,
            SendAddonMessage=function(...) return outgoing(identity, ...) end,
        }
        messages={}
        function print(s) messages[#messages+1]=s end
        guild="Test"
        LE_PARTY_CATEGORY_INSTANCE, LE_PARTY_CATEGORY_HOME=2,1
        function IsInGroup(k) return k==group end
        function IsInRaid(k) return raid end
        WOW_PROJECT_ID=forever and 18 or 12
        BNGetNumFriends=function() error("Unexpected Battle.net lookup") end
        C_BattleNet={SendGameData=function() error("Unexpected Battle.net send") end}
        IsInGuild=function() return guild~=nil end
        GetRealmName=function() return forever and "" or "Server" end
        GetNormalizedRealmName=GetRealmName
        GetGuildInfo=function() return guild end
        InCombatLockdown=function() return combat end
        IsInInstance=function() return false end
        UnitGUID=function() return identity end
        UnitName=function()
            if forever then return identity:match("^(%S+) (.+)$") end
            return identity
        end
        UnitFullName=UnitName
        if not split then GetUnitName=function() return identity end end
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
                watcher:OnEvent("CHAT_MSG_ADDON","BIStSync2",data,channel,name)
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
        if module=="GuildSync" and newest:
            lua.execute((ROOT / "BISt/SyncDictionary.lua").read_bytes())
            if mismatch:
                lua.execute(b'BIStAddon.syncRows["wh|Mage|Arcane|Sets"]="unavailable"')
        lua.execute((ROOT / "BISt" / (module + ".lua")).read_bytes())
    if raw:
        g.C_EncodingUtil = None
    g.fresh = fresh
    g.buildVersion=b"BISt 2.9.0" if newest else b"BISt 2.7.0" if modern else b"BISt 2.6.3"
    lua.execute(b"""
        a=BIStAddon
        a.AddonNameAndVersion=buildVersion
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
                updates[k]="2027-01-08 00:00 UTC|"..body
            end
            BIStAuto=updates
            a:loadFreshLists()
            a:guildListsChanged()
        end
        a:loadFreshLists()
        if fresh then makeNew(false) end
        function a:drawSync(s,status) active=s end
        a:initGuildSync()
        messages={} -- Ignore the initial list import when testing sync chat.
        assert(not a:syncRunning())
        function start() a:requestGuildSync() end
        function version() return BIStDB.downloadedLists[key] end
    """)
    if newest:
        assert not lua.eval(b"watcher.events.BN_CHAT_MSG_ADDON")
    clients.append(lua)
    return lua


def version(c):
    return c.eval(b"version()")



def start(*players):
    for player in players:
        player.eval(b"start")()


def log(c):
    return c.eval(b'table.concat(messages, " / ")').decode()


def reset():
    traffic.clear()
    clients.clear()
    counts.clear()
    blocks.clear()
    queue.clear()


def select(a,b):
    assert a.eval(b"active.mode")==b"search",log(a)
    a.execute(b"a:selectSyncPeer(active.list[1])")
    step(1)
    assert b.eval(b"active and active.mode")==b"invite", (log(a),log(b))
    assert not counts[b"M"] and not counts[b"D"]


def pair(a,b):
    start(a)
    step(2)
    select(a,b)
    b.execute(b"a:answerSync(true)")


def test_forever_names():
    for ch, init in [(b"GUILD", b""), (b"PARTY", b"guild=nil group=1"),
                     (b"RAID", b"guild=nil group=1 raid=true"),
                     (b"WHISPER", b"guild=nil friends={other}")]:
        reset()
        a=client("Mage North", True, forever=True)
        b=client("Mage South",forever=True,split=True)
        for c,other in ((a,b),(b,a)):
            c.globals().other=other.globals().identity
            c.execute(init)
        start(a)
        step(2)
        assert a.eval(b"active and #active.list")==1, (ch,log(a),log(b))
        assert a.eval(b"active.list[1].name")==b.globals().identity
        assert counts[b"P"]==1, (ch,counts)
        select(a,b)
        b.execute(b"a:answerSync(true)")
        step(45)
        assert version(a)==version(b) and counts[b"K"]==2, (ch,log(a),log(b))
        assert {t[1] for t in traffic}=={ch}
    reset()
    a=client("Иван Первый",True,forever=True)
    b=client("Иван Второй",forever=True)
    for c in (a,b):
        c.execute(b"group=1")
    start(a,b)
    step(2)
    for c in (a,b):
        assert c.eval(b"#active.list")==1
        assert c.eval(b"active.list[1].channels.GUILD==active.list[1].channels.PARTY")
        assert c.eval(b"#messages")==1,log(c)
    select(a,b)
    b.execute(b"a:answerSync(true)")
    step(45)
    assert version(a)==version(b) and counts[b"K"]==2
    print("Forever project 18, no realm, surnames, four routes, simultaneous guild and party")


def test_throttle():
    # A returning throttle code must not advance the manifest, data or ack.
    reset()
    sender, receiver = client("Sender One", True, forever=True), client("Reader Two",forever=True)
    for c in (sender, receiver):
        c.execute(b"""
            local original=C_ChatInfo.SendAddonMessage
            local refusals={F=1,I=1,Y=1,M=1,R=1,D=5,K=1}
            local blocked={}
            C_ChatInfo.SendAddonMessage=function(tag,body,...)
                local op=body:sub(1,1)
                if (refusals[op] or 0)>0 then
                    refusals[op]=refusals[op]-1
                    if blocked[op] and blocked[op]~=body then advanced=true end
                    blocked[op]=body
                    if op=="D" then return false,3 end
                    return 3
                end
                if blocked[op] and blocked[op]~=body then advanced=true end
                blocked[op]=nil
                return original(tag,body,...)
            end
        """)
    start(receiver)
    step(6)
    receiver.execute(b"a:selectSyncPeer(active.list[1])")
    step(4)
    sender.execute(b"a:answerSync(true)")
    step(140)
    for c in (sender,receiver):
        assert not c.eval(b"advanced or a:syncRunning()"),log(c)
        assert log(c).count("rate limit")==1 and "Send failed" not in log(c),log(c)
    assert version(receiver)==version(sender) and counts[b"K"]==2, (log(sender),log(receiver))

    # Simulate several independent network stalls in the same list. Each
    # successful repair delivers one more new chunk before traffic stops.
    reset()
    sender,receiver=client("A",True),client("B")
    def partial(name,tag,body,ch,target=None):
        if body.startswith(b"D ") and counts[b"R"]<4 and int(body.split()[3])>counts[b"R"]:
            return 0
        return send(name,tag,body,ch,target)
    sender.globals().outgoing=partial
    pair(sender,receiver)
    step(230)
    assert counts[b"R"]==4 and counts[b"K"]==2, (counts,log(sender),log(receiver))
    assert version(sender)==version(receiver)
    assert log(receiver).count("Retry 1/2")==3,log(receiver)

    reset()
    sender,receiver=client("A",True),client("B")
    old=version(receiver)
    def lose_tail(name,tag,body,ch,target=None):
        if body.startswith(b"D ") and body.split()[3]==body.split()[4]:
            return 0
        return send(name,tag,body,ch,target)
    sender.globals().outgoing=lose_tail
    pair(sender,receiver)
    step(180)
    assert version(receiver)==old and not receiver.eval(b"a:syncRunning()")
    assert "Timed out" in log(receiver) and counts[b"R"]==3, log(receiver)
    print("Rate limits during search, invitation, acceptance, manifest, data, ACK and repeated stalls")


def test_stream():
    for scenario in ("shared","different","instance","no_probe","blocked","silent","missing",
                     "damaged","raw","dual","dates","declined","throttle"):
        reset()
        a=client("Mage North",forever=True,modern=True, raw=scenario=="raw")
        b=client("Mage South",forever=True,modern=True)
        a.execute(b"makeNew(true)")
        before=version(b)
        if scenario=="different":
            a.execute(b"BIStGuildLists=BIStAuto")
        if scenario=="dates":
            a.execute(b"BIStDB.downloadedLists={} a.liveDates={} makeNew(false,true)")
        if scenario=="dual":
            b.execute(b'local k="wowtbc|Mage|Arcane|Sets" BIStAuto={[k]="2027-01-08 00:00 UTC|54657374=unavailable/"..BIStGuildLists[k]:match("|(.+)$")} a:loadFreshLists()')
            a.execute(b'local k="wowtbc|Mage|Arcane|Sets" BIStDB.downloadedLists[k]=BIStGuildLists[k] a.liveDates[k]=BIStGuildLists[k]:match("^([^|]+)")')
        if scenario=="instance":
            for c in (a,b): c.execute(b"function IsInInstance() return true end")
        dropped=[]
        def intercept(name,tag,body,ch,target=None):
            if body.startswith(b"W ") and scenario=="no_probe": return 0
            if body.startswith(b"T "):
                n=int(body.split()[2])
                if scenario=="blocked" and ch==b"WHISPER" and n>=2:return 3
                if scenario=="silent" and ch==b"WHISPER":return 0
                if scenario=="missing" and n in (1,3) and n not in dropped:
                    dropped.append(n)
                    return 0
                if scenario=="damaged" and n==1:body=body[:-1]+b"!"
                if scenario=="throttle" and n==2 and len(dropped)<2:
                    dropped.append(n)
                    return 3
            return send(name,tag,body,ch,target)
        a.globals().outgoing=b.globals().outgoing=intercept
        start(b)
        step(2)
        select(b,a)
        assert not counts[b"T"] and not counts[b"W"]
        a.execute(b"a:answerSync(false)" if scenario=="declined" else b"a:answerSync(true)")
        step(650)
        paths={entry[1] for entry in traffic if entry[3]==b"T"}
        if scenario in ("damaged","declined"):
            assert version(b)==before and counts[b"K"]<2,(scenario, log(b))
            if scenario=="declined":assert not counts[b"W"] and not paths
            continue
        assert counts[b"K"]==2 and not counts[b"D"], (scenario,counts,log(a),log(b))
        assert dict(a.globals().BIStDB.downloadedLists.items())==dict(b.globals().BIStDB.downloadedLists.items()),scenario
        if scenario=="dates":
            assert not paths and log(b).count("Only dates changed")==1,log(b)
        elif scenario in ("instance","no_probe","silent"):assert paths=={b"GUILD"},scenario
        elif scenario in ("blocked","missing","throttle"):assert paths=={b"GUILD",b"WHISPER"},scenario
        else:assert paths=={b"WHISPER"},scenario
        if scenario=="missing":assert counts[b"U"]==1 and len(dropped)==2
        if scenario=="shared":assert counts[b"T"]<100
    print("2.7 stream, shared rows, different ZIPs, channel fallback, repair, validation, consent")


def test_combat():
    # The other player must not press Stop, even when the combat notice is lost.
    for scenario in ("sender", "receiver", "waiting", "lost", "lost_receiver", "throttled", "repair", "poll"):
        reset()
        sender=client("Mage North", forever=True, newest=True)
        receiver=client("Mage South", forever=True, newest=True)
        sender.execute(b"makeNew(true)")
        before=version(receiver)
        skipped=[]
        def intercept(name,tag,body,ch,target=None):
            if body.startswith(b"X ") and scenario.startswith("lost"): return 0
            if body.startswith(b"X ") and scenario=="throttled" and ch==b"GUILD": return 3
            if scenario=="repair" and body.startswith(b"T ") and not skipped:
                skipped.append(True)
                return 0
            return send(name,tag,body,ch,target)
        sender.globals().outgoing=receiver.globals().outgoing=intercept
        if scenario=="waiting":
            start(receiver)
            step(2)
            select(receiver,sender)
        else:
            pair(receiver,sender)
            for _ in range(300):
                if counts[b"T"]>=2: break
                step(.1)
            assert counts[b"T"]>=2 and receiver.eval(b"a:syncRunning()"),(scenario,counts)
        if scenario=="repair":
            step(350)
            assert counts[b"H"] and counts[b"A"] and counts[b"U"]==1 and counts[b"K"]==2
            assert version(sender)==version(receiver)
            continue
        actor,peer=(receiver,sender) if scenario in ("receiver","lost_receiver") else (sender,receiver)
        actor.execute(b"combat=true tick()" if scenario=="poll" else b"fight(true)")
        step(.3)
        if not scenario.startswith("lost"):
            assert not peer.eval(b"a:syncRunning()"),(scenario,log(peer))
            assert "entered combat" in log(peer),log(peer)
            assert counts[b"X"]==1
        actor.execute(b"fight(false)")
        step(160)
        assert not any(c.eval(b"a:syncRunning()") for c in (actor,peer))
        assert not counts[b"U"] and not counts[b"Q"] and counts[b"J"]<=1,counts
        assert "Retry" not in log(peer) and "Timed out" not in log(peer),log(peer)
        assert version(receiver)==before
    print("Combat on either side, invitation, lost cancellation, throttling and active repair")


def test_dictionary():
    for scenario in ("different", "mismatch", "legacy", "reverse", "damage"):
        reset()
        a=client("Mage North", forever=True, modern=True, newest=scenario!="legacy")
        b=client("Mage South", forever=True, modern=True, newest=scenario!="reverse",
                 mismatch=scenario=="mismatch")
        a.execute(b"""
            makeNew(true)
            BIStAuto[key]=BIStAuto[key]:gsub("Head:(%d+),(%d+)([^:]*):[is%d,]*",
                "Head:%2,1234567,%1%3:s12345",1)
            BIStGuildLists=BIStAuto
            BIStDB.downloadedLists={} a.liveDates={} a:loadFreshLists()
        """)
        before=dict(b.globals().BIStDB.downloadedLists.items())
        streams=[]
        def compress(body, method, level=6):
            streams.append(body)
            if scenario=="damage":
                body=body.replace(b"@", b"@999999", 1)
            return zlib.compress(body,level)
        a.globals().C_EncodingUtil.CompressString=compress
        pair(b,a)
        step(650)
        assert len(streams)==1, (scenario,log(a),log(b))
        for c in (a,b):
            assert all(item not in log(c) for item in
                       ("dictionary ", "legacy", "TX ", "RX ", "ECHO ", "packets", "throttle ", "+0.0s")),log(c)
        if scenario=="different":
            assert log(b).count("Lists updated")==1 and log(a).count("Peer confirmed")==1
            assert "100%" in log(b) and "100%" in log(a)
        records=streams[0].split(b"#")[0].split(b"~")
        assert any(r.startswith(b"E") for r in records)==(scenario in ("different","damage"))
        result=dict(b.globals().BIStDB.downloadedLists.items())
        if scenario=="damage":
            assert before==result and counts[b"K"]<2
        else:
            assert counts[b"K"]==2 and result==dict(a.globals().BIStDB.downloadedLists.items()),scenario
    print("2.8 dictionary, changed rows, mismatched dictionary, 2.7 peers and damaged references")


def run():
    global drop, corrupt
    test_combat()
    test_dictionary()
    test_stream()
    test_throttle()
    test_forever_names()
    reset()
    a,b=client("A", True), client("B")
    start(a,b)
    step(3)
    for c in (a,b):
        assert c.eval(b'#active.list')==1 and c.eval(b"#messages")==1,log(c)
    assert counts[b"F"]==2 and counts[b"P"]==2
    select(a,b)
    b.execute(b"a:answerSync(true)")
    step(40)
    assert version(a)==version(b) and counts[b"K"]==2
    reset()
    a=client("A")
    start(a)
    step(1)
    a.execute(b'''
        receive("B","P "..active.token.." invalid","GUILD")
        receive("B","F 1234","GUILD")
        assert(not a:syncCommand("log") and not a:syncCommand("debug"))
    ''')
    assert a.eval(b"#active.list")==0 and a.eval(b"#messages")==1,log(a)
    print("Simultaneous guild searches and invalid messages")
    for gap in (1, 9, 30, 59, 70):
        for first in (0,1):
            reset()
            a,b,off=client("A",True),client("B"),client("C")
            old=version(b)
            step(2)
            assert not traffic
            x,y=(a,b) if first==0 else (b,a)
            start(x)
            step(gap)
            assert x.eval(b"#active.list")==2
            assert not y.eval(b"a:syncRunning()") and not counts[b"M"]
            select(x,y)
            step(5)
            assert not counts[b"D"] and not counts[b"M"]
            y.execute(b"a:answerSync(true)")
            step(40)
            assert version(a)==version(b)!=old,(gap,first,log(a),log(b))
            assert version(off)==old and not log(off)
            assert "100%" in log(b) and "100%" in log(a)
            assert not a.eval(b"a:syncRunning()") and not b.eval(b"a:syncRunning()")
    print("Both directions, delays 1/9/30/59/70s, no lists until consent, third client excluded")
    for ch, init in [(b"PARTY", b"group=1"), (b"RAID", b"group=1 raid=true"),
                     (b"INSTANCE_CHAT", b"group=2"), (b"WHISPER", b'friends={"A","B"}')]:
        reset()
        a,b=client("A",True),client("B")
        for c in (a,b):
            c.execute(b"guild=nil "+init)
        pair(a,b)
        step(35)
        assert version(a)==version(b), (ch,log(a),log(b))
        assert {t[1] for t in traffic}=={ch}
    print("Party, raid, instance and WoW whispers")
    reset()
    a,b=client("A",True),client("B")
    for c in (a,b):
        c.execute(b'group=1 friends={"A","B"}')
    start(a)
    step(3)
    assert a.eval(b"#active.list")==1
    select(a,b)
    b.execute(b"a:answerSync(false)")
    step(3)
    assert not counts[b"M"] and not a.eval(b"a:syncRunning()")
    reset()
    a,b=client("A"),client("B")
    pair(a,b)
    step(30)
    assert counts[b"K"]==2 and counts[b"R"]==0 and not a.eval(b"a:syncRunning()"),log(b)
    reset()
    a=client("A")
    start(a)
    a.execute(b'receive("X","F 12344321","WHISPER")')
    a.execute(b'assert(not watcher.events.BN_CHAT_MSG_ADDON)')
    step(61)
    assert not counts[b"P"] and counts[b"F"]==2 and not a.eval(b"a:syncRunning()"),log(a)
    assert "TX F" not in log(a) and a.eval(b"#messages")==2,log(a)
    a.execute(b'guild=nil')
    start(a)
    assert "No channels" in log(a),log(a)
    a.execute(b'guild="G" C_ChatInfo.SendAddonMessage=function() return 7 end')
    start(a)
    step(18)
    assert log(a).count("Send failed")==1 and "GUILD / 7" not in log(a) and not a.eval(b"a:syncRunning()")
    reset()
    a,b=client("A",True),client("B")
    start(a)
    step(1)
    select(a,b)
    step(36)
    assert not counts[b"M"] and not b.eval(b"a:syncRunning()") and not a.eval(b"a:syncRunning()")
    print("Deduplication, decline, identical lists, quiet chat, unknown senders, errors, timeout")
    reset()
    a,b=client("A",True),client("B")
    drop=True
    pair(a,b)
    step(90)
    assert version(a)==version(b) and counts[b"R"]==2, (counts,log(a),log(b))
    reset()
    a,b=client("A",True,True),client("B")
    old=version(b)
    corrupt=True
    pair(a,b)
    step(80)
    assert version(b)==old and "Invalid" in log(b),log(b)
    reset()
    a,b=client("A",True),client("B")
    pair(a,b)
    step(4)
    a.execute(b"fight(true)")
    step(.3)
    assert not b.eval(b"a:syncRunning()")
    packets=len(traffic)
    step(70)
    assert packets==len(traffic) and not b.eval(b"a:syncRunning()")
    reset()
    a,b=client("A"),client("B")
    a.execute(b"makeNew(false,true)")
    pair(a,b)
    step(20)
    assert version(a)==version(b) and not counts[b"D"]
    reset()
    a,b,c=client("A"),client("B"),client("C")
    old=version(c)
    a.execute(b"makeNew(true)")
    # Model the shared ten-message allowance and one token per second.
    budgets, refused = {}, []
    def limited(name,tag,msg,ch,target=None):
        last,balance=budgets.get(name,(now,10))
        balance=min(10,balance+now-last)
        if balance<1:
            refused.append(now)
            return 3
        budgets[name]=(now,balance-1)
        return send(name,tag,msg,ch,target)
    a.globals().outgoing=b.globals().outgoing=limited
    pair(a,b)
    step(70)
    assert b.eval(b"a:syncRunning()")
    step(920)
    assert not refused and counts[b"K"]==2, (counts, len(refused))
    assert len(blocks)==56 and version(a)==version(b)!=version(c)==old, (counts, log(b))
    reset()
    a,b=client("A"),client("B")
    for c,key in [(a,"wh|Mage|Arcane|Sets"),(b,"wowtbc|Mage|Arcane|Sets")]:
        c.execute(('key="'+key+'" BIStAuto={[key]="2027-01-08 00:00 UTC|54657374=unavailable/"..BIStGuildLists[key]:match("|(.+)$")} a:loadFreshLists()').encode())
    pair(a,b)
    step(50)
    for k in (b"wh|Mage|Arcane|Sets",b"wowtbc|Mage|Arcane|Sets"):
        assert a.globals().BIStDB.downloadedLists[k]==b.globals().BIStDB.downloadedLists[k]
    assert counts[b"K"]==2
    print("Bidirectional exchange of different newer lists")
    print("Loss recovery, corrupt payload, cancellation, combat, dates-only, 56-list transfer")


if __name__ == "__main__":
    run()
