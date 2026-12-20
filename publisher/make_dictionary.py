"""Build a fixed sync dictionary offline. Never run as part of the daily build.

Usage: python publisher/make_dictionary.py lists/17.snapshot
The original 2.8 dictionary uses the bist-43-1 snapshot.
"""
import json
import re
import sys
from pathlib import Path

from build import read_catalog
from sources import pack_sets


def render(snapshot):
    records, _ = read_catalog(snapshot)
    lines = ["-- Static wire references only. Generated with publisher/make_dictionary.py.",
             "BIStAddon.syncRows = {"]
    for key, sets in sorted(records):
        name = "|".join((*key, "Sets"))
        rows = re.sub(r"[=/]", ";", pack_sets(sets))
        lines.append(f"    [{json.dumps(name)}] = {json.dumps(rows)},")
    return "\n".join([*lines, "}", ""])


if __name__ == "__main__":
    target = Path(__file__).resolve().parents[1] / "BISt" / "SyncDictionary.lua"
    target.write_text(render(Path(sys.argv[1])), encoding="utf-8", newline="\n")
