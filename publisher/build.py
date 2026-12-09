"""Build the player ZIP from the two Forever sources on the publisher's machine."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import tempfile
import time
from urllib.error import URLError
from http.client import HTTPException
from zipfile import ZIP_DEFLATED, ZipFile

from sources import download, list_targets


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
    if any(not re.fullmatch(r"[a-zA-Z0-9 :;,]+", value) or len(value) + 35 > 32000
           for value in rows.values()):
        raise ValueError(f"Invalid equipment list for {key}")
    return key, rows


def build():
    with ThreadPoolExecutor(max_workers=4) as pool:
        records = list(pool.map(fetch, list_targets()))
    checked = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    data = ["BIStGuildLists = {}"]
    files = {}
    for (source, cls, spec), rows in records:
        name = f"{cls}-{spec}".lower().replace(" ", "-") + ".json"
        record = files.setdefault(name, {"format": "BISt-1", "class": cls, "spec": spec,
                                         "phase": "P1", "checked": checked})
        record[source] = rows["P1"]
        record[source + "budget"] = rows["Budget"]
        for phase, value in rows.items():
            data.append(f'BIStGuildLists["{source}|{cls}|{spec}|{phase}"] = "{checked}|{value}"')
    snapshot = ("\n".join(data) + "\n").encode("ascii")
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        archive = Path(temp, "BISt.zip")
        with ZipFile(archive, "w", ZIP_DEFLATED) as out:
            for path in sorted(ADDON.rglob("*")):
                if path.name == "GuildData.lua" or not path.is_file():
                    continue
                if path.name in {"LICENSE", "OFL.txt"} or path.suffix in {".lua", ".toc", ".xml", ".tga", ".ttf"}:
                    out.write(path, path.relative_to(ROOT).as_posix())
            out.writestr("BISt/GuildData.lua", snapshot)
            for name in ("BISt_Data.toc", "FreshData.lua"):
                out.write(ROOT / "BISt_Data" / name, "BISt_Data/" + name)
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
            (lists / name).write_text(json.dumps(basic, indent=2) + "\n", encoding="ascii")
        for name, records_to_write in (("bist-all.json", legacy), ("bist-all-v2.json", current)):
            combined = json.dumps(records_to_write, indent=2) + "\n"
            if len(combined) > 2 * 1024 * 1024:
                raise ValueError("Combined document exceeds the in-game import limit")
            (lists / name).write_text(combined, encoding="ascii")
        (ADDON / "GuildData.lua").write_bytes(snapshot)
        archive.replace(ROOT / "BISt.zip")
    with ZipFile(ROOT / "BISt-Helper.zip", "w", ZIP_DEFLATED) as out:
        for path in (ROOT / "helper").rglob("*"):
            if path.is_file() and path.suffix in {".cmd", ".py", ".toc", ".lua"}:
                out.write(path, path.relative_to(ROOT / "helper").as_posix())
        out.write(ROOT / "publisher/sources.py", "BISt/Companion/sources.py")
    print(f"Built BISt.zip with {len(records)} verified lists.")


if __name__ == "__main__":
    build()
