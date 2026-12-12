"""Read Forever gear recommendations. Only numeric IDs and known slot names leave this module."""
import html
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


def tbc_rows(preset, cls):
    gear, enhancements = {}, {}
    slots = dict(preset["gear"])
    if preset.get("offHandOptions"):
        slots.setdefault("off hand", preset["offHandOptions"])
    for label, rows in slots.items():
        slot = SLOTS[label.lower()]
        if slot == "Ranged" and cls in ("Druid", "Paladin", "Shaman"):
            slot = "Relic"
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


def wowhead_rows(body, include_overview=True):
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
        elif header[:2] == ["slot", "name"] and include_overview and not overview:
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
        raise ValueError("Expected a level-60 Forever set")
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


def guide_tabs(body):
    """Keep each author's tab and its owning group, including nested Gear/Enchants."""
    token = r'\[(tabs?|/tabs?)\b([^\]]*)\]'
    groups, stack, tabs = [[]], [], []
    for m in re.finditer(token, body, re.I):
        tag = m[1].lower()
        if tag == "tabs":
            groups.append([])
            stack.append(groups[-1])
        elif tag == "/tabs":
            if stack:
                group = stack.pop()
                if group and group[-1]["end"] is None:
                    group[-1]["end"] = m.start()
        else:
            group = stack[-1] if stack else groups[0]
            if group and group[-1]["end"] is None:
                group[-1]["end"] = m.start()
            if tag == "tab":
                name = re.search(r"""\bname\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s\]]+))""", m[2], re.I)
                if name:
                    tab = dict(name=html.unescape(next(s for s in name.groups() if s)), start=m.end(), end=None)
                    group.append(tab)
                    tabs.append(tab)
    return groups, tabs


def wowhead_sets(body, cls):
    groups, tabs = guide_tabs(body)
    planner = re.compile(r"\[gear-planner=[^/\]]+/[^/\]]+/([A-Za-z0-9_-]+)", re.I)
    sets = {}
    gear_groups = []
    for group in groups:
        found = False
        for tab in group:
            name = tab["name"]
            if name.lower() in ("gear", "enchants", "equipment", "talents"):
                continue
            section = body[tab["start"]:tab["end"]]
            # Nested tabs with their own named sets are handled individually.
            builds = [m[1] for m in planner.finditer(section)
                      if not any(t["start"] > tab["start"] and t["start"] <= tab["start"] + m.start()
                                 < (t["end"] or len(body)) and t["name"].lower() not in ("gear", "equipment")
                                 for t in tabs)]
            if not builds and planner.search(section):
                continue
            gear, ench = wowhead_rows(section)
            for build in builds:
                outfit, effects = planner_rows(build, cls)
                for slot, items in outfit.items():
                    gear[slot] = list(dict.fromkeys(items + gear.get(slot, [])))
                for slot, values in effects.items():
                    if not ench.get(slot):
                        ench[slot] = values
            # A table of ranked options for a single slot is not an outfit tab.
            if not builds and not set(ORDER[:10]).issubset(gear):
                continue
            sets[name] = (gear, ench)
            found = True
        if found:
            gear_groups.append(group)
    if not sets:
        gear, ench = wowhead_rows(body)
        featured = planner.search(body)
        if featured:
            outfit, effects = planner_rows(featured[1], cls)
            for slot, items in outfit.items():
                gear[slot] = items + gear.get(slot, [])
            for slot, values in effects.items():
                ench.setdefault(slot, values)
        return {"BiS": payload(gear, ench)}
    # Detailed, guide-wide rankings belong to the closest featured outfit.
    # Only append a slot's alternatives when its first recommendation agrees.
    outside = []
    pos = 0
    for tab in sorted((tab for group in gear_groups for tab in group), key=lambda t: t["start"]):
        if tab["start"] >= pos:
            outside.append(body[pos:tab["start"]])
        pos = max(pos, tab["end"] or len(body))
    outside.append(body[pos:])
    ranked, _ = wowhead_rows("\n".join(outside), include_overview=False)

    def matches(gear, slot):
        family = re.sub(r" [12]$", "", slot)
        options = ranked.get(family, [])
        return options if options and options[0] in gear[slot] else []
    best = max(sets, key=lambda n: sum(bool(matches(sets[n][0], s)) for s in sets[n][0]))
    gear = sets[best][0]
    for slot in gear:
        gear[slot].extend(matches(gear, slot))
    result = {}
    for group in gear_groups:
        for tab in group:
            name = tab["name"]
            if name in sets:
                result[name] = payload(*sets[name])
            elif name.lower() not in ("gear", "enchants", "talents", "equipment"):
                result[name] = "unavailable"
    return result


def payload(gear, enh, partial=False):
    required = set(ORDER[:10])
    if not gear or (not partial and (not required.issubset(gear) or not any(k.startswith("Weapon") for k in gear))):
        raise ValueError("Incomplete equipment table")
    if not partial and (not any(k.startswith("Finger") for k in gear) or not any(k.startswith("Trinket") for k in gear)):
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
    if source == "wh":
        return wowhead_sets(wowhead_body(raw, cls, spec), cls)
    context = json.loads(raw)["result"]["pageContext"]
    if context["spec"] != f"{spec_slug(spec)}-{cls.lower()}":
        raise ValueError("Wrong specialization")
    data = context["bisList"]
    result = {}
    presets = [(k, v) for k, v in data.items() if isinstance(v, dict) and "gear" in v]
    # The website places raid tiers before the pre-raid preset and its filter.
    for key, preset in sorted(presets, key=lambda kv: kv[0].startswith("pre-raid")):
        name = preset.get("label") or preset.get("name") or preset.get("title")
        if not name:
            name = "Pre Raid (Realistic)" if key == "pre-raid-realistic" else key.replace("-", " ").title()
        result[name] = payload(*tbc_rows(preset, cls))
    for level, slots in sorted(data.get("caps", {}).items(), key=lambda kv: int(kv[0]), reverse=True):
        if int(level) >= 60:  # level cap is represented by the endgame presets
            continue
        gear = {}
        for label, items in slots.items():
            label = {"two-hand":"2h weapons", "main-hand":"main hand", "off-hand":"off hand"}.get(label, label)
            slot = SLOTS[label.lower()]
            if slot == "Ranged" and cls in ("Druid", "Paladin", "Shaman"):
                slot = "Relic"
            if items:
                gear[slot] = items
        result[f"Level {level}"] = payload(gear, {}, partial=True)
    return result


def pack_sets(sets):
    if not sets or len(sets) > 100:
        raise ValueError("Invalid equipment set count")
    entries = []
    for name, rows in sets.items():
        encoded = name.encode("utf-8")
        if not 0 < len(encoded) <= 160 or re.search(r"[|\x00-\x1f\x7f]", name):
            raise ValueError("Invalid equipment set name")
        if not re.fullmatch(r"[a-zA-Z0-9 :;,]+", rows) or len(rows) + 35 > 32000:
            raise ValueError("Invalid equipment set rows")
        entries.append(encoded.hex() + "=" + rows)
    packed = "/".join(entries)
    if len(packed) + 35 > 512 * 1024:
        raise ValueError("Equipment catalog exceeds the in-game limit")
    return packed


def download(source, cls, spec):
    request = urllib.request.Request(source_url(source, cls, spec), headers={"User-Agent": "BISt/1.0 (WoW Forever gear lists)"})
    with urllib.request.urlopen(request, timeout=20) as response:
        raw = response.read(4000001)
    if len(raw) > 4000000:
        raise ValueError("Oversized response")
    return list_variants(raw, source, cls, spec)
