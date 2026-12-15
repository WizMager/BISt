"""The AutoData.lua format is shared by the Windows helper and GitHub Actions."""
import re
import time

from sources import pack_sets


TABLES = ("BIStAuto", "BIStChecks", "BIStReceipts")
ENTRY = re.compile(r'^(BIStAuto|BIStChecks|BIStReceipts)\["([a-zA-Z0-9 |.-]+)"\] = "([a-zA-Z0-9 |:;,./=-]+)"$')


def store_result(store, target, status, snapshot):
    prefix = "|".join(target) + "|"
    key = prefix + "Sets"
    store["BIStChecks"][key] = status
    if status == "ok":
        store["BIStAuto"][key] = snapshot
        for legacy in ("P1", "Budget"):
            store["BIStAuto"].pop(prefix + legacy, None)
            store["BIStChecks"].pop(prefix + legacy, None)


def pack_snapshot(checked, sets):
    return checked + "|" + pack_sets(sets)


def encode_store(store, count, total):
    # Every completed run has a distinct receipt, even within the same minute.
    store["BIStReceipts"] = {f"manual|{time.time_ns()}": f"{count} of {total}"}
    lines = []
    for name in TABLES:
        lines.append(name + " = {}")
        for key, value in sorted(store[name].items()):
            line = f'{name}["{key}"] = "{value}"'
            if not ENTRY.fullmatch(line):
                raise ValueError("Invalid snapshot encoding")
            lines.append(line)
    return "\n".join(lines) + "\n"
