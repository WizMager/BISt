"""Read Forever gear recommendations. Only numeric IDs and known slot names leave this module."""
import json
import re
import urllib.request


SPECS = {
    "Druid": ("Balance", "Feral DPS", "Feral Tank", "Restoration"),
    "Hunter": ("Beast mastery", "Marksmanship", "Survival"),
    "Mage": ("Arcane", "Fire", "Frost"),
    "Paladin": ("Holy", "Protection", "Retribution"),
    "Priest": ("Discipline", "Holy", "Shadow"),
    "Rogue": ("Assassination", "Combat", "Subtlety"),
    "Shaman": ("Elemental", "Enhancement", "Restoration"),
    "Warlock": ("Affliction", "Demonology", "Destruction"),
    "Warrior": ("Arms", "Fury", "Protection"),
}
ORDER = ("Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist",
         "Legs", "Feet", "Finger", "Finger 1", "Finger 2", "Trinket", "Trinket 1",
         "Trinket 2", "Weapon", "Weapon 1H", "Weapon 2H", "Dagger", "Off hand", "Ranged", "Relic")
SLOTS = {slot.lower(): slot for slot in ORDER}
SLOTS.update({"shoulders": "Shoulder", "wrists": "Wrist", "rings": "Finger",
              "ring 1": "Finger 1", "ring 2": "Finger 2", "trinkets": "Trinket",
              "main hand": "Weapon", "weapons": "Weapon", "1h weapons": "Weapon 1H",
              "1h slow weapons": "Weapon 1H", "1h dagger weapons": "Dagger",
              "2h weapons": "Weapon 2H", "offhands": "Off hand", "off hands": "Off hand",
              "shield": "Off hand", "wands": "Ranged", "ranged weapon": "Ranged",
              "libram": "Relic", "librams": "Relic", "idols": "Relic", "relics": "Relic"})


def list_targets():
    return [(source, cls, spec) for cls, specs in SPECS.items()
            for spec in specs for source in ("wh", "wowtbc")]


def spec_slug(spec):
    return spec.lower().replace(" ", "-")


def source_url(source, cls, spec):
    if spec not in SPECS.get(cls, ()):
        raise ValueError("Unknown specialization")
    slug = spec_slug(spec)
    if source == "wowtbc":
        return f"https://wowtbc.gg/page-data/warcraftforever/bis-list/{slug}-{cls.lower()}/page-data.json"
    if source != "wh":
        raise ValueError("Unknown source")
    guide = "bis-gear"
    if slug.startswith("feral-"):
        guide += "-" + slug.split("-")[1]
        slug = "feral"
    return f"https://www.wowhead.com/forever/guide/classes/{cls.lower()}/{slug}/{guide}"


def tbc_rows(raw, cls, spec, phase):
    context = json.loads(raw)["result"]["pageContext"]
    if context["spec"] != f"{spec_slug(spec)}-{cls.lower()}":
        raise ValueError("Wrong specialization")
    lists = context["bisList"]
    preset = lists[phase]
    gear, enhancements = {}, {}
    for label, rows in preset["gear"].items():
        slot = SLOTS[label.lower()]
        gear[slot] = [row["id"] for row in rows]
        enchant = preset.get("enchants", {}).get(label)
        if enchant and enchant.get("id"):
            enhancements[slot] = [("spell", enchant["id"])]
    return gear, enhancements


def tags(body, tag):
    return re.findall(rf"\[{tag}\b[^\]]*\](.*?)\[/{tag}\]", body, re.I | re.S)


def ids(cell, kind="item"):
    return [int(value) for value in re.findall(rf"\[{kind}=(\d+)\b", cell, re.I)]


def guide_markup(page):
    decoder = json.JSONDecoder()
    for call in re.finditer(r'WH\.markup\.printHtml\(\s*(?=")', page):
        body, end = decoder.raw_decode(page, call.end())
        if re.match(r'\s*,\s*"guide-body"', page[end:]):
            return body
    raise ValueError("Wowhead guide body missing")


def wowhead_body(raw, cls, spec):
    page = raw.decode("utf-8")
    title = re.search(r"<title>(.*?)</title>", page, re.I | re.S)
    required = [cls, "Forever", *spec.split()]
    if not title or any(word.lower() not in title[1].lower() for word in required):
        raise ValueError("Wrong Wowhead guide")
    return guide_markup(page)


def wowhead_rows(body):
    ranks, overview, enhancements = {}, {}, {}
    section = None
    # Keep headings and tables in document order. The first complete outfit is
    # the guide's featured set. Budget outfits are separate variants.
    tokens = r'\[h([23])\b([^\]]*)\].*?\[/h\1\]|\[table\b[^\]]*\](.*?)(?:\[/table\]|(?=\[h[23]\b|\[table\b|\Z))'
    for token in re.finditer(tokens, body, re.S | re.I):
        if token[1]:
            toc = re.search(r'\btoc="([^"]+)"', token[2], re.I)
            section = SLOTS.get(toc[1].lower()) if token[1] == "3" and toc else None
            if section:
                heading = token[0].lower().split("]", 1)[1]
                if "wands for" in heading or "ranged weapon" in heading:
                    section = "Ranged"
                elif "shields for" in heading:
                    section = "Off hand"
            continue
        rows = [tags(row, "td") for row in tags(token[3], "tr")]
        if not rows:
            continue
        header = [re.sub(r"\[[^\]]+\]", "", cell).strip().lower() for cell in rows[0]]
        if header[:2] == ["rank", "item"] and section:
            target = ranks.setdefault(section, [])
            for row in rows[1:]:
                if len(row) >= 2:
                    target.extend(ids(row[1]))
        elif header[:2] == ["slot", "name"] and not overview:
            for row in rows[1:]:
                if len(row) >= 2 and row[0].lower() in SLOTS and ids(row[1]):
                    overview[SLOTS[row[0].lower()]] = ids(row[1])
        elif header[:2] == ["slot", "enchant"] and not enhancements:
            for row in rows[1:]:
                if len(row) < 2:
                    continue
                effects = [(kind, int(value)) for kind, value in re.findall(r"\[(item|spell)=(\d+)\b", row[1])]
                for label in re.split(r"\s*(?:,|&)\s*", row[0].lower()):
                    slot = {"helm": "Head", "2 hander": "Weapon 2H", "one-hand weapon": "Weapon 1H"}.get(label, SLOTS.get(label))
                    if slot and effects:
                        enhancements[slot] = effects
    # A ring/trinket ranking is shared. Each physical slot starts with its
    # equipped item when the author supplied a set.
    for slot, primary in overview.items():
        family = re.sub(r" [12]$", "", slot)
        alternatives = ranks.get(family, [])
        if slot == "Weapon" and not alternatives:
            alternatives = ranks.get("Weapon 1H", [])
        ranks[slot] = primary + alternatives
    for family in ("Finger", "Trinket"):
        if family + " 1" in overview and family + " 2" in overview:
            ranks.pop(family, None)
    return ranks, enhancements


def planner_rows(build, cls):
    """Read the level-60 Forever v5 gear-planner share format (prefix-coded integers)."""
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    values = [alphabet.index(char) for char in build]
    pos = 0

    def number():
        nonlocal pos
        first = values[pos]
        pos += 1
        length = 0
        while length < 6 and first & (32 >> length):
            length += 1
        value = first & (63 >> (length + 1))
        for _ in range(length):
            value = (value << 6) | values[pos]
            pos += 1
        return value + sum(32 ** i for i in range(1, length + 1))

    if [number() for _ in range(2)] != [5, 16]:
        raise ValueError("Unknown Forever gear planner version")
    number()  # body type
    if number() != 60:
        raise ValueError("Expected a level-60 pre-raid set")
    for _ in range(3):
        ranks = number()
        for _ in range((ranks + 6) // 7):
            number()
    for _ in range(2):  # glyph and legacy talent strings use raw alphabet characters
        size = number()
        pos += size
    names = {1:"Head", 2:"Neck", 3:"Shoulder", 5:"Chest", 6:"Waist", 7:"Legs",
             8:"Feet", 9:"Wrist", 10:"Hands", 11:"Finger 1", 12:"Finger 2",
             13:"Trinket 1", 14:"Trinket 2", 15:"Back", 16:"Weapon", 17:"Off hand",
             18:"Relic" if cls in ("Druid", "Paladin", "Shaman") else "Ranged"}
    gear, enhancements = {}, {}
    for _ in range(number()):
        flags, slot, item = number(), number(), number()
        for mask in (128, 64, 32):
            if flags & mask:
                number()
        for _ in range((flags >> 2) & 7):
            number()
        enchants = [("spell", number()) for _ in range(flags & 3)]
        if slot in names:
            gear[names[slot]] = [item]
            if enchants:
                enhancements[names[slot]] = enchants
    return gear, enhancements


def named_planners(body, name_pattern):
    # Authors may nest Gear/Enchants tabs inside the named set tab.
    stack = []
    matches = []
    tokens = r'\[tab\s+name=(?:"([^"]+)"|([^\s\]]+))[^\]]*\]|\[/tab\]|\[gear-planner=[^/\]]+/[^/\]]+/([A-Za-z0-9_-]+)[^\]]*\]'
    for token in re.finditer(tokens, body, re.I):
        if token[1] or token[2]:
            stack.append(token[1] or token[2])
        elif token[3]:
            if any(re.search(name_pattern, name, re.I) for name in stack):
                matches.append(token[3])
        elif stack:
            stack.pop()
    return matches


def payload(gear, enh):
    required = set(ORDER[:10])
    if not required.issubset(gear) or not any(k.startswith("Weapon") for k in gear):
        raise ValueError("Incomplete equipment table")
    if not any(k.startswith("Finger") for k in gear) or not any(k.startswith("Trinket") for k in gear):
        raise ValueError("Missing jewelry")
    rows = []
    for slot in ORDER:
        if slot not in gear:
            continue
        items = list(dict.fromkeys(gear[slot]))
        effects = enh.get(slot, [])
        identifiers = items + [value for _, value in effects]
        if not items or any(type(n) is not int or not 0 < n < 10000000 for n in identifiers):
            raise ValueError("Invalid item ID")
        charms = ",".join(kind[0] + str(value) for kind, value in effects)
        rows.append(f"{slot}:{','.join(map(str, items))}:{charms}")
    return ";".join(rows)


def list_variants(raw, source, cls, spec):
    if source == "wowtbc":
        return {key: payload(*tbc_rows(raw, cls, spec, phase)) for key, phase in
                (("P1", "pre-raid"), ("Budget", "pre-raid-realistic"))}
    body = wowhead_body(raw, cls, spec)
    gear, enchants = wowhead_rows(body)
    # Feral's guide explicitly contrasts Recommended (no Tier 0.5 or long rep grinds)
    # with True BiS. Warlock guides put Realistic before Technical in their overview.
    feral = (cls, spec) == ("Druid", "Feral DPS")
    main_name = r"^true bis$" if feral else r"technical bis"
    preferred = {}
    for build in named_planners(body, main_name):
        outfit, _ = planner_rows(build, cls)
        for slot, items in outfit.items():
            preferred.setdefault(slot, []).extend(items)
    for slot, items in preferred.items():
        gear[slot] = items + gear.get(slot, [])
    regular = payload(gear, enchants)
    budget, budget_enchants = {}, {}
    budget_names = r"budget|low effort|more approachable|realistic"
    if feral:
        budget_names += r"|^recommended bis$"
    for build in named_planners(body, budget_names):
        outfit, effects = planner_rows(build, cls)
        for slot, items in outfit.items():
            budget.setdefault(slot, []).extend(items)
        for slot, entries in effects.items():
            budget_enchants.setdefault(slot, []).extend(e for e in entries if e not in budget_enchants.get(slot, []))
    return {"P1": regular, "Budget": payload(budget, budget_enchants) if budget else "unavailable"}


def download(source, cls, spec):
    request = urllib.request.Request(source_url(source, cls, spec), headers={"User-Agent": "BISt/1.0 (WoW Forever gear lists)"})
    with urllib.request.urlopen(request, timeout=20) as response:
        raw = response.read(4000001)
    if len(raw) > 4000000:
        raise ValueError("Oversized response")
    return list_variants(raw, source, cls, spec)
