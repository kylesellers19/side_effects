#!/usr/bin/env python3
"""Keeps Side Effects installed on an iPhone signed with a free Apple account.

A free account's apps stop opening after 7 days. This rebuilds and reinstalls the app from the Mac before
that happens. The music on the iPhone is kept, because installing over an app doesn't remove its data.

  renew_app.py setup --team TEAMID   install now, then renew automatically
  renew_app.py run [--force]         renew now if it is due
  renew_app.py status                show when the app expires
  renew_app.py stop                  turn automatic renewal off
"""

import argparse
import json
import os
import plistlib
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

LABEL = "com.kylesellers.sideeffects.renew"
PROJECT = Path(__file__).resolve().parent.parent / "SideEffects.xcodeproj"
FOLDER = Path.home() / "Library/Application Support/Side Effects iPhone"
AGENT = Path.home() / f"Library/LaunchAgents/{LABEL}.plist"
PROFILES = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
# Renewing with days to spare leaves time for the iPhone to come back within reach.
RENEW_WHEN_LEFT = timedelta(days=4)
WARN_WHEN_LEFT = timedelta(days=2)
CHECK_EVERY_SECONDS = 2 * 60 * 60


class Problem(Exception):
    pass


def run(command, timeout=1800):
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError:
        raise Problem(f"{command[0]} isn't installed. Install Xcode first.") from None
    except subprocess.TimeoutExpired:
        raise Problem(f"{command[0]} took too long.") from None
    if result.returncode:
        lines = (result.stdout + result.stderr).strip().splitlines()
        errors = [line for line in lines if "error:" in line.lower()] or lines[-5:]
        raise Problem("\n".join(errors[:5]))
    return result.stdout


def load_state():
    try:
        return json.loads((FOLDER / "renew.json").read_text())
    except FileNotFoundError:
        return {}


def save_state(state):
    FOLDER.mkdir(parents=True, exist_ok=True)
    partial = FOLDER / "renew.json.partial"
    partial.write_text(json.dumps(state, indent=2))
    partial.replace(FOLDER / "renew.json")


def read_profile(path):
    """Reads the property list inside a signed provisioning profile."""
    data = Path(path).read_bytes()
    start, end = data.find(b"<?xml"), data.find(b"</plist>")
    if start < 0 or end < 0:
        raise Problem(f"{path} isn't a provisioning profile.")
    return plistlib.loads(data[start : end + len(b"</plist>")])


def expiry(profile):
    # Property lists hold UTC times without saying so.
    return profile["ExpirationDate"].replace(tzinfo=timezone.utc)


def find_iphone(wanted=None):
    with tempfile.TemporaryDirectory() as folder:
        output = Path(folder) / "devices.json"
        run(["xcrun", "devicectl", "list", "devices", "--json-output", str(output)], timeout=120)
        devices = json.loads(output.read_text())["result"]["devices"]
    phones = [d["hardwareProperties"]["udid"] for d in devices if d.get("hardwareProperties", {}).get("deviceType") == "iPhone"]
    if wanted:
        if wanted not in phones:
            raise Problem("Your iPhone isn't paired with this Mac any more. Connect it with a cable.")
        return wanted
    if not phones:
        raise Problem("No iPhone found. Connect it with a cable, unlock it and tap Trust.")
    if len(phones) > 1:
        raise Problem("More than one iPhone found. Choose one with --device: " + ", ".join(phones))
    return phones[0]


def remove_old_profiles(bundle_id):
    """Xcode reuses a profile until it expires, so an ageing one has to go before a new one is issued."""
    for path in PROFILES.glob("*.mobileprovision"):
        try:
            name = read_profile(path)["Entitlements"]["application-identifier"].split(".", 1)[1]
        except (Problem, KeyError, IndexError, plistlib.InvalidFileException):
            continue
        if name == bundle_id:
            path.unlink()


def build(state):
    derived = FOLDER / "Build"
    run([
        "xcodebuild", "build", "-project", str(PROJECT), "-scheme", "SideEffects", "-configuration", "Release",
        "-destination", f"id={state['device']}", "-derivedDataPath", str(derived), "-quiet",
        "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration", f"DEVELOPMENT_TEAM={state['team']}",
    ])
    app = derived / "Build/Products/Release-iphoneos/SideEffects.app"
    return app, expiry(read_profile(app / "embedded.mobileprovision"))


def renew(state, now):
    find_iphone(state["device"])
    app, expires = build(state)
    if expires - now <= RENEW_WHEN_LEFT:
        remove_old_profiles(plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"])
        app, expires = build(state)
    run(["xcrun", "devicectl", "device", "install", "app", "--device", state["device"], str(app)], timeout=600)
    state["expires"] = expires.isoformat()
    state["installed"] = now.isoformat()
    save_state(state)
    print(f"Installed. The app works until {expires.astimezone():%A %d %B, %H:%M}.")


def time_left(state, now):
    return datetime.fromisoformat(state["expires"]) - now if "expires" in state else timedelta(0)


def notify(text):
    script = 'on run argv\ndisplay notification (item 1 of argv) with title "Side Effects for iPhone"\nend run'
    subprocess.run(["osascript", "-e", script, text], capture_output=True)


def run_if_due(force=False):
    state, now = load_state(), datetime.now(timezone.utc)
    if "team" not in state:
        raise Problem("Automatic renewal isn't set up yet.")
    if not force and time_left(state, now) > RENEW_WHEN_LEFT:
        return
    try:
        renew(state, now)
    except Problem:
        # An iPhone out of reach is normal, so stay quiet until it starts to matter. Remind once a day.
        last = state.get("warned")
        if time_left(state, now) <= WARN_WHEN_LEFT and (not last or now - datetime.fromisoformat(last) > timedelta(days=1)):
            notify("The app needs renewing soon. Unlock your iPhone near this Mac, on the same Wi-Fi.")
            state["warned"] = now.isoformat()
            save_state(state)
        raise


def setup(team, device):
    state = {**load_state(), "team": team, "device": find_iphone(device)}
    renew(state, datetime.now(timezone.utc))
    AGENT.parent.mkdir(parents=True, exist_ok=True)
    log = str(FOLDER / "renew.log")
    AGENT.write_bytes(plistlib.dumps({
        "Label": LABEL,
        "ProgramArguments": [sys.executable, str(Path(__file__).resolve()), "run"],
        "StartInterval": CHECK_EVERY_SECONDS,
        "RunAtLoad": True,
        "ProcessType": "Background",
        "StandardOutPath": log,
        "StandardErrorPath": log,
    }))
    stop(quiet=True, keep_file=True)
    run(["launchctl", "bootstrap", f"gui/{os.getuid()}", str(AGENT)])
    print("Automatic renewal is on.")


def stop(quiet=False, keep_file=False):
    subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}"], capture_output=True)
    if not keep_file:
        AGENT.unlink(missing_ok=True)
    if not quiet:
        print("Automatic renewal is off. The app stops opening when its current 7 days end.")


def status():
    state = load_state()
    if "expires" not in state:
        print("The app hasn't been installed from this Mac.")
        return
    print(f"The app works until {datetime.fromisoformat(state['expires']).astimezone():%A %d %B, %H:%M}.")
    print(f"Automatic renewal is {'on' if AGENT.exists() else 'off'}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    first = commands.add_parser("setup")
    first.add_argument("--team", required=True, help="the Team ID of your Apple account in Xcode")
    first.add_argument("--device", help="which iPhone, when more than one is paired")
    commands.add_parser("run").add_argument("--force", action="store_true", help="renew even if it isn't due")
    commands.add_parser("status")
    commands.add_parser("stop")
    options = parser.parse_args()
    try:
        if options.command == "setup":
            setup(options.team, options.device)
        elif options.command == "run":
            run_if_due(options.force)
        elif options.command == "status":
            status()
        else:
            stop()
    except Problem as problem:
        sys.exit(f"{datetime.now():%Y-%m-%d %H:%M} {problem}")


if __name__ == "__main__":
    main()
