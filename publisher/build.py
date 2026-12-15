"""Build BISt from the two Forever sources or a published v3 catalog."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
import zlib
from pathlib import Path
import re
import tempfile
import time
from urllib.error import URLError
from http.client import HTTPException
from zipfile import ZIP_DEFLATED, ZipFile

from sources import download, list_targets, pack_sets


ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / "BISt"


def fetch(key):
    source, cls, spec = key
    for attempt in range(3):
        try:
            rows = download(source, cls, spec)
            break
        except (OSError, URLError, HTTPException):
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)
    return key, rows


def legacy_rows(sets):
    budget = next((name for name in sets if re.search(r"budget|low effort|realistic|more approachable", name, re.I)), None)
    regular = next((name for name in sets if name != budget and re.search(r"pre[ -](raid|bis)", name, re.I)), None)
    if not regular:
        regular = next((name for name in sets if "technical bis" in name.lower()), None)
    if not regular:
        regular = next((name for name, rows in sets.items() if name != budget and rows != "unavailable"),
                       next(iter(sets)))
    return sets[regular], sets.get(budget, "unavailable")


def import_string(catalogs):
    # zlib with Adler-32, then the little-endian 6-bit alphabet of LibDeflate.
    raw = json.dumps(catalogs, separators=(",", ":")).encode("ascii")
    alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789()"
    result = ["!BISt:3!"]
    value = bits = 0
    for byte in zlib.compress(raw, 9):
        value |= byte << bits
        bits += 8
        while bits >= 6:
            result.append(alphabet[value & 63])
            value >>= 6
            bits -= 6
    if bits:
        result.append(alphabet[value])
    return "".join(result)


def lua_lists(table, records):
    lines = [table + " = {}"]
    for key, value in records.items():
        if not re.fullmatch(r"[a-zA-Z0-9 |.-]+", key) or not re.fullmatch(r"[a-zA-Z0-9 |:;,./=-]+", value):
            raise ValueError("Invalid snapshot encoding")
        lines.append(f'{table}["{key}"] = "{value}"')
    return ("\n".join(lines) + "\n").encode("ascii")


def read_catalog(path):
    rows = json.loads(path.read_bytes())
    targets = list_targets()
    by_spec = {(row["class"], row["spec"]): row for row in rows}
    if len(by_spec) != len(rows) or set(by_spec) != {(c, s) for _, c, s in targets}:
        raise ValueError("Incomplete or duplicate specialization")
    checked = rows[0]["checked"]
    datetime.strptime(checked, "%Y-%m-%d %H:%M UTC")
    records = []
    for key in targets:
        source, cls, spec = key
        row = by_spec[cls, spec]
        if row["format"] != "BISt-3" or row["phase"] != "Sets" or row["checked"] != checked:
            raise ValueError("Inconsistent catalog")
        sets = {}
        for entry in row[source].split("/"):
            label, items = entry.split("=", 1)
            sets[bytes.fromhex(label).decode("utf-8")] = items
        if pack_sets(sets) != row[source]:
            raise ValueError("Invalid catalog encoding")
        records.append((key, sets))
    return records, checked


def build(catalog_path=None):
    if catalog_path is not None:
        records, checked = read_catalog(catalog_path)
    else:
        with ThreadPoolExecutor(max_workers=4) as pool:
            records = list(pool.map(fetch, list_targets()))
        checked = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    data, files, catalogs = {}, {}, {}
    for (source, cls, spec), sets in records:
        name = f"{cls}-{spec}".lower().replace(" ", "-") + ".json"
        record = files.setdefault(name, {"format": "BISt-1", "class": cls, "spec": spec,
                                         "phase": "P1", "checked": checked})
        record[source], record[source + "budget"] = legacy_rows(sets)
        catalog = catalogs.setdefault(name, {"format": "BISt-3", "class": cls, "spec": spec,
                                             "phase": "Sets", "checked": checked})
        catalog[source] = pack_sets(sets)
        data[f"{source}|{cls}|{spec}|Sets"] = checked + "|" + catalog[source]
    snapshot = lua_lists("BIStGuildLists", data)
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        archive = Path(temp, "BISt.zip")
        with ZipFile(archive, "w", ZIP_DEFLATED) as out:
            for path in sorted(ADDON.rglob("*")):
                if path.name == "GuildData.lua" or not path.is_file():
                    continue
                if path.name in {"LICENSE", "OFL.txt"} or path.suffix in {".lua", ".toc", ".xml", ".tga", ".ttf"}:
                    out.write(path, path.relative_to(ROOT).as_posix())
            out.writestr("BISt/GuildData.lua", snapshot)
        with ZipFile(archive) as check:
            if check.testzip():
                raise ValueError("Unreadable ZIP")
        lists = ROOT / "lists"
        lists.mkdir(exist_ok=True)
        legacy = []
        current = []
        for name, record in files.items():
            basic = {key: value for key, value in record.items() if not key.endswith("budget")}
            legacy.append(basic)
            current.append(dict(record, format="BISt-2"))
            spec_v3 = name.removesuffix(".json") + "-v3.json"
            (lists / spec_v3).write_text(json.dumps(catalogs[name], indent=2) + "\n", encoding="ascii")
            (lists / name).write_text(json.dumps(basic, indent=2) + "\n", encoding="ascii")
        for name, records_to_write in (("bist-all.json", legacy), ("bist-all-v2.json", current),
                                       ("bist-all-v3.json", list(catalogs.values()))):
            combined = json.dumps(records_to_write, indent=2) + "\n"
            if len(combined) > 2 * 1024 * 1024:
                raise ValueError("Combined document exceeds the in-game import limit")
            (lists / name).write_text(combined, encoding="ascii")
        encoded = import_string(list(catalogs.values()))
        if len(encoded) > 2 * 1024 * 1024:
            raise ValueError("Compressed import exceeds the in-game import limit")
        (lists / "bist-all.txt").write_bytes(encoded.encode("ascii"))
        (lists / "AutoData.lua").write_bytes(lua_lists("BIStAuto", data))
        (ADDON / "GuildData.lua").write_bytes(snapshot)
        archive.replace(ROOT / "BISt.zip")
    print(f"Built BISt.zip with {len(records)} verified lists.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, help="Reuse a published bist-all-v3.json without refreshing its date")
    build(parser.parse_args().catalog)
