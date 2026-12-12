"""Download all Forever gear lists once per manual launch."""
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import hashlib
from http.client import HTTPException
import logging
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from urllib.error import URLError

from sources import download, list_targets, pack_sets


ADDON = Path(__file__).resolve().parents[1]
GAME = ADDON.parents[2]
TABLES = ("BIStAuto", "BIStChecks", "BIStReceipts")
ENTRY = re.compile(r'^(BIStAuto|BIStChecks|BIStReceipts)\["([a-zA-Z0-9 |.-]+)"\] = "([a-zA-Z0-9 |:;,./=-]+)"$')
LOGGER = logging.getLogger("BISt")


def read_store(path):
    store = {name: {} for name in TABLES}
    if not path.exists():
        return store
    for line in path.read_text("ascii").splitlines():
        # Earlier helpers also stored transient replies and per-key Unix timestamps.
        if line.startswith(("BIStFresh", "BIStReplies", "BIStVerified")):
            continue
        if not line or line.removesuffix(" = {}") in store:
            continue
        match = ENTRY.fullmatch(line)
        if not match:
            raise ValueError("Unexpected BISt data file format: " + path.name)
        store[match[1]][match[2]] = match[3]
    return store


def replace_file(temp, path):
    # WoW can briefly hold the file open while loading the interface.
    for attempt in range(6):
        try:
            os.replace(temp, path)
            return
        except PermissionError:
            if attempt == 5:
                raise
            time.sleep(0.1)


def encode_store(store):
    lines = []
    for name in TABLES:
        lines.append(name + " = {}")
        for key, value in sorted(store[name].items()):
            line = f'{name}["{key}"] = "{value}"'
            if not ENTRY.fullmatch(line):
                raise ValueError("Invalid snapshot encoding")
            lines.append(line)
    return "\n".join(lines) + "\n"


def publish(path, text):
    temp = None
    try:
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False, encoding="ascii") as output:
            temp = Path(output.name)
            output.write(text)
        replace_file(temp, path)
    finally:
        if temp is not None:
            temp.unlink(missing_ok=True)


def fetch_result(source, cls, spec, fetch=download):
    try:
        rows = fetch(source, cls, spec)
        stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
        return "ok", stamp + "|" + pack_sets(rows)
    except (OSError, URLError, HTTPException) as exc:
        LOGGER.warning("%s %s %s: %s", source, cls, spec, exc)
        return "network", ""
    except (ValueError, KeyError, TypeError, IndexError) as exc:
        LOGGER.warning("%s %s %s: %s", source, cls, spec, exc)
        return "format", ""


def update_once(addon, fetch=fetch_result):
    early = addon / "AutoData.lua"
    late = addon.parent / "BISt_Data" / "FreshData.lua"
    store = read_store(early)
    targets = list_targets()
    token = f"manual|{time.time_ns()}"
    count = 0
    with ThreadPoolExecutor(max_workers=4) as pool:
        jobs = {pool.submit(fetch, *target): target for target in targets}
        for job in as_completed(jobs):
            status, snapshot = job.result()
            target = "|".join(jobs[job]) + "|"
            key = target + "Sets"
            store["BIStChecks"][key] = status
            if status == "ok":
                store["BIStAuto"][key] = snapshot
                for legacy in ("P1", "Budget"):
                    store["BIStAuto"].pop(target + legacy, None)
                    store["BIStChecks"].pop(target + legacy, None)
                count += 1
    store["BIStReceipts"] = {token: f"{count} of {len(targets)}"}
    snapshot = encode_store(store)
    publish(late, snapshot)
    publish(early, snapshot)
    # WoW executes each optional module only once between UI reloads.
    window_copy = ("local " + ", ".join(TABLES) + "\n" + snapshot
                   + "BIStWindowData = { lists=BIStAuto, checks=BIStChecks, receipts=BIStReceipts }\n")
    for module in ("BISt_HelperProbe", "BISt_HelperConfirm"):
        path = addon.parent / module / "Pulse.lua"
        if path.parent.is_dir():
            publish(path, window_copy)
    return count, len(targets)


def remove_legacy_autostart():
    import winreg
    run = r"Software\Microsoft\Windows\CurrentVersion\Run"
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, run, 0, winreg.KEY_QUERY_VALUE | winreg.KEY_SET_VALUE) as key:
            command, kind = winreg.QueryValueEx(key, "BISt Forever")
            # Leave entries belonging to another game installation alone.
            script = str(Path(__file__).resolve())
            suffix = " -B " + subprocess.list2cmdline([script])
            if kind == winreg.REG_SZ and command.casefold().endswith(suffix.casefold()):
                winreg.DeleteValue(key, "BISt Forever")
    except FileNotFoundError:
        pass


def main():
    import msvcrt
    remove_legacy_autostart()
    # The old Run entry launched the script without arguments. Never fetch on login.
    if sys.argv[1:] != ["--once"]:
        return
    if not (GAME / "Wow.exe").is_file() or not (ADDON.parent / "BISt_Data").is_dir():
        raise SystemExit("Распакуй BISt.zip целиком в _forever_/Interface/AddOns.")
    lock_id = hashlib.sha256(str(ADDON).lower().encode()).hexdigest()[:16]
    with (Path(tempfile.gettempdir()) / f"BISt-{lock_id}.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            raise SystemExit("BISt уже запущен. Если это старая версия, выйди из Windows и войди снова.")
        print("BISt скачивает списки с Wowhead и wowtbc.gg…", flush=True)
        count, total = update_once(ADDON)
        print(f"Получено списков: {count} из {total}. Открой окно BISt заново и нажми «Обновить», если кнопка активна.")
        if count != total:
            print("Для недоступных списков сохранены предыдущие данные.")


if __name__ == "__main__":
    main()
