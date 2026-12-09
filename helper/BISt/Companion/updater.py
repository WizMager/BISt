"""Fetch equipment lists only for explicit BISt update requests."""
from concurrent.futures import ThreadPoolExecutor, wait
from datetime import datetime, timezone
import hashlib
from http.client import HTTPException
import logging
from logging.handlers import RotatingFileHandler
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
MANUAL = re.compile(r'^BIStManual\s*=\s*"((?:all|(both|wh|wowtbc)\|([A-Za-z]+)\|([A-Za-z ]+)\|P1)\|\d+-\d+)"\s*$', re.M)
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
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def saved_files(accounts):
    files = {}
    for path in accounts.glob("*/*/*/SavedVariables/BISt.lua"):
        try:
            files[path] = path.stat().st_mtime_ns
        except FileNotFoundError:
            pass
    return files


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


def process_request(path, store, pool, fetch=fetch_result, presence=None):
    match = MANUAL.search(path.read_text("utf-8-sig"))
    if not match:
        return False
    token, selection, cls, spec = match.groups()
    receipts = store["BIStReceipts"]
    if token in receipts:
        return False
    if selection is None:
        targets = [(src, cls, spec) for cls, specs in SPECS.items() for spec in specs for src in SOURCES]
    elif spec in SPECS.get(cls, ()):
        targets = [(src, cls, spec) for src in (SOURCES if selection == "both" else (selection,))]
    else:
        return False
    jobs = {target: pool.submit(fetch, *target) for target in targets}
    if presence:
        pending = set(jobs.values())
        while pending:
            _, pending = wait(pending, timeout=1)
            presence.write(int(time.time()))
    results = []
    for (src, cls, spec), job in jobs.items():
        status, payload = job.result()
        key = "|".join((src, cls, spec, "P1"))
        store["BIStChecks"][key] = status
        if status == "ok":
            store["BIStAuto"][key] = payload
            store["BIStVerified"][key] = str(int(time.time()))
        results.append(status)
    if selection is None:
        receipts[token] = f'{results.count("ok")} of {len(results)}'
    else:
        receipts[token] = results[0] if len(set(results)) == 1 else ("partial" if "ok" in results else "failed")
    while len(receipts) > 128:
        oldest = min(receipts, key=lambda value: int(value.rsplit("|", 1)[1].split("-")[0]))
        del receipts[oldest]
    return True


class HelperPresence:
    """Two on-demand reads distinguish a live worker from files left by a crash."""
    def __init__(self, addons):
        self.paths = [addons / name / "Pulse.lua" for name in ("BISt_HelperProbe", "BISt_HelperConfirm")]
        self.last = None

    def write(self, stamp):
        if self.last == stamp:
            return
        digits = f"{stamp:010d}".encode("ascii")
        # Update the fixed-width digits only; even an interrupted write is valid Lua.
        # Write the probe first so a stopped process cannot leave a later confirmation.
        for path in self.paths:
            with path.open("r+b", buffering=0) as stream:
                stream.seek(len(b"BIStHelperPulse="))
                stream.write(digits + b"\nBIStHelperBulkPulse=" + digits + b"\n")
        self.last = stamp

    def __enter__(self):
        self.write(int(time.time()))
        return self

    def __exit__(self, *exc):
        self.write(0)


def watch():
    import msvcrt
    if not (GAME / "Wow.exe").is_file():
        raise SystemExit("Install BISt under _forever_/Interface/AddOns first.")
    lock_id = hashlib.sha256(str(ADDON).lower().encode()).hexdigest()[:16]
    with (Path(tempfile.gettempdir()) / f"BISt-{lock_id}.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            return
        logdir = Path(os.environ["LOCALAPPDATA"]) / "BISt"
        logdir.mkdir(exist_ok=True)
        handler = RotatingFileHandler(logdir / "updater.log", maxBytes=150000, backupCount=1, encoding="utf-8")
        logging.basicConfig(level=logging.INFO, handlers=[handler], format="%(asctime)s %(message)s")
        accounts = GAME / "WTF" / "Account"
        early = ADDON / "AutoData.lua"
        late = ADDON.parent / "BISt_Data" / "FreshData.lua"
        store = read_store(early)
        seen = {}
        dirty = False
        LOGGER.info("Ready for manual update requests")
        with HelperPresence(ADDON.parent) as presence, ThreadPoolExecutor(max_workers=4) as pool:
            while True:
                try:
                    presence.write(int(time.time()))
                    current = saved_files(accounts)
                    for path, stamp in current.items():
                        if seen.get(path) != stamp and process_request(path, store, pool, presence=presence):
                            dirty = True
                    seen = current
                    if dirty:
                        publish(early, store)
                        publish(late, store)
                        dirty = False
                except (OSError, UnicodeError) as exc:
                    LOGGER.warning("Will retry: %s", exc)
                time.sleep(1)


def enable():
    import winreg
    if not (GAME / "Wow.exe").is_file():
        raise SystemExit("Install BISt under _forever_/Interface/AddOns first.")
    pythonw = Path(sys.executable).with_name("pythonw.exe")
    if not pythonw.is_file():
        raise SystemExit("Install Python 3 for Windows with pythonw.exe.")
    args = [str(pythonw), "-B", str(Path(__file__).resolve())]
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Run") as key:
        winreg.SetValueEx(key, "BISt Forever", 0, winreg.REG_SZ, subprocess.list2cmdline(args))
    subprocess.Popen(args, close_fds=True)
    print("BISt manual update helper enabled for this Windows user.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--enable"]:
        enable()
    else:
        watch()
