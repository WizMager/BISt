"""Download all Forever gear lists once per manual launch."""
from concurrent.futures import ThreadPoolExecutor, wait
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

from sources import SPECS, download


ADDON = Path(__file__).resolve().parents[1]
GAME = ADDON.parents[2]
SOURCES = ("wowtbc", "wh")
ENTRY = re.compile(r'^(BIStAuto|BIStChecks|BIStVerified|BIStReceipts)\["([a-zA-Z0-9 |.-]+)"\] = "([a-zA-Z0-9 |:;,.-]+)"$')
LOGGER = logging.getLogger("BISt")


def read_store(path):
    store = {name: {} for name in ("BIStAuto", "BIStChecks", "BIStVerified", "BIStReceipts")}
    if not path.exists():
        return store
    for line in path.read_text("ascii").splitlines():
        # Legacy on-demand replies were matched to an explicit request.
        # Only the main addon's already accepted lists migrate from that format.
        if line.startswith(("BIStFresh", "BIStReplies")):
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


def publish(path, store):
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False, encoding="ascii") as output:
        temp = Path(output.name)
    try:
        with temp.open("w", encoding="ascii") as output:
            for name, entries in store.items():
                print(name + " = {}", file=output)
                for key, value in sorted(entries.items()):
                    line = f'{name}["{key}"] = "{value}"'
                    if not ENTRY.fullmatch(line):
                        raise ValueError("Invalid snapshot encoding")
                    print(line, file=output)
        replace_file(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def fetch_result(source, cls, spec, fetch=download):
    try:
        rows = fetch(source, cls, spec)
        stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
        return "ok", stamp + "|" + rows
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
    targets = [(src, cls, spec) for cls, specs in SPECS.items() for spec in specs for src in SOURCES]
    token = f"manual|{time.time_ns()}"
    with HelperPresence(addon.parent, token) as presence, ThreadPoolExecutor(max_workers=4) as pool:
        jobs = {pool.submit(fetch, *target): target for target in targets}
        pending = set(jobs)
        count = 0
        while pending:
            done, pending = wait(pending, timeout=1)
            presence.write(int(time.time()))
            for job in done:
                key = "|".join((*jobs[job], "P1"))
                status, payload = job.result()
                store["BIStChecks"][key] = status
                if status == "ok":
                    count += 1
                    store["BIStAuto"][key] = payload
                    store["BIStVerified"][key] = str(int(time.time()))
        store["BIStReceipts"] = {token: f"{count} of {len(targets)}"}
        publish(late, store)
        publish(early, store)
    return count, len(targets)


class HelperPresence:
    """Expose the current batch only for the lifetime of this process."""
    def __init__(self, addons, token):
        self.paths = [addons / name / "Pulse.lua" for name in ("BISt_HelperProbe", "BISt_HelperConfirm")]
        self.token = token
        self.last = None

    def write(self, stamp):
        if self.last == stamp:
            return
        text = f'BIStHelperPulse={stamp}\nBIStHelperRun="{self.token if stamp else ""}"\n'
        for path in self.paths:
            with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False, encoding="ascii") as output:
                temp = Path(output.name)
                output.write(text)
            try:
                replace_file(temp, path)
            finally:
                temp.unlink(missing_ok=True)
        self.last = stamp

    def __enter__(self):
        self.write(int(time.time()))
        return self

    def __exit__(self, *exc):
        self.write(0)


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
        raise SystemExit("Install BISt.zip and BISt-Helper.zip under _forever_/Interface/AddOns.")
    lock_id = hashlib.sha256(str(ADDON).lower().encode()).hexdigest()[:16]
    with (Path(tempfile.gettempdir()) / f"BISt-{lock_id}.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            raise SystemExit("BISt уже запущен. Если это старая версия, выйди из Windows и войди снова.")
        print("BISt скачивает списки с Wowhead и wowtbc.gg…", flush=True)
        count, total = update_once(ADDON)
        print(f"Обновлено списков: {count} из {total}. Для загрузки в WoW введи /reload.")
        if count != total:
            print("Для недоступных списков сохранены предыдущие данные.")


if __name__ == "__main__":
    main()
