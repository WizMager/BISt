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

from sources import SPECS, download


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
    if not re.fullmatch(r"[a-zA-Z0-9 :;,]+", rows) or len(rows) + 35 > 32000:
        raise ValueError(f"Invalid equipment list for {key}")
    return key, rows


def build():
    keys = [(source, cls, spec) for cls, specs in SPECS.items()
            for spec in specs for source in ("wh", "wowtbc")]
    with ThreadPoolExecutor(max_workers=4) as pool:
        records = list(pool.map(fetch, keys))
    checked = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    data = ["BIStGuildLists = {}"]
    files = {}
    for (source, cls, spec), rows in records:
        name = f"{cls}-{spec}".lower().replace(" ", "-") + ".json"
        record = files.setdefault(name, {"format": "BISt-1", "class": cls, "spec": spec,
                                         "phase": "P1", "checked": checked})
        record[source] = rows
        data.append(f'BIStGuildLists["{source}|{cls}|{spec}|P1"] = "{checked}|{rows}"')
    snapshot = ("\n".join(data) + "\n").encode("ascii")
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        archive = Path(temp, "BISt.zip")
        with ZipFile(archive, "w", ZIP_DEFLATED) as out:
            for path in sorted(ADDON.rglob("*")):
                if path.name == "GuildData.lua" or not path.is_file():
                    continue
                if path.name == "LICENSE" or path.suffix in {".lua", ".toc", ".xml", ".tga"}:
                    out.write(path, path.relative_to(ROOT).as_posix())
            out.writestr("BISt/GuildData.lua", snapshot)
            for name in ("BISt_Data.toc", "FreshData.lua"):
                out.write(ROOT / "BISt_Data" / name, "BISt_Data/" + name)
        with ZipFile(archive) as check:
            if check.testzip():
                raise ValueError("Unreadable ZIP")
        lists = ROOT / "lists"
        lists.mkdir(exist_ok=True)
        for name, record in files.items():
            (lists / name).write_text(json.dumps(record, indent=2) + "\n", encoding="ascii")
        combined = json.dumps(list(files.values()), indent=2) + "\n"
        if len(combined) > 2 * 1024 * 1024:
            raise ValueError("Combined document exceeds the in-game import limit")
        (lists / "bist-all.json").write_text(combined, encoding="ascii")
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
