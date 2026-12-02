#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check packaged Mach-O dependencies without launching the application."""
import argparse
import json
import plistlib
from pathlib import Path
import subprocess
import sys


def output(*args):
    return subprocess.check_output(args, text=True)


def rpaths(binary):
    lines = output("otool", "-l", str(binary)).splitlines()
    result = []
    for index, line in enumerate(lines):
        if line.strip() == "cmd LC_RPATH":
            result.append(lines[index + 2].strip().removeprefix("path ").split(" (offset ")[0])
    return result


def audit(app):
    executable_dir = app / "Contents/MacOS"
    with (app / "Contents/Info.plist").open("rb") as stream:
        executable_name = plistlib.load(stream)["CFBundleExecutable"]
    executable = executable_dir / executable_name
    main_rpaths = rpaths(executable)
    failures = []
    count = 0
    for binary in sorted(app.rglob("*")):
        if not binary.is_file() or binary.is_symlink():
            continue
        if "Mach-O" not in output("file", "-b", str(binary)):
            continue
        count += 1
        # sdl2-compat uses dlopen: this dependency is absent from otool -L.
        if "SDL2" in binary.name and b"SDL2COMPAT_" in binary.read_bytes():
            if not (binary.parent / "libSDL3.dylib").is_file():
                failures.append({"binary": str(binary.relative_to(app)),
                                 "dependency": "dlopen: @loader_path/libSDL3.dylib"})
        identities = output("otool", "-D", str(binary)).splitlines()[1:]
        dependencies = output("otool", "-L", str(binary)).splitlines()[1:]

        def expand(path, loader=binary.parent):
            return path.replace("@loader_path", str(loader)).replace(
                "@executable_path", str(executable_dir))

        search_paths = [expand(p) for p in rpaths(binary)]
        search_paths += [expand(p, executable_dir) for p in main_rpaths]
        for line in dependencies:
            dependency = line.strip().split(" (compatibility version ")[0]
            if dependency in identities:
                continue  # LC_ID_DYLIB is an identity, not a dependency.
            if dependency.startswith(("/System/Library/", "/usr/lib/")):
                continue  # May reside in the macOS shared cache.
            if dependency.startswith("@rpath/"):
                candidates = [Path(p) / dependency.removeprefix("@rpath/") for p in search_paths]
            else:
                candidates = [Path(expand(dependency))]
            bundled = [p for p in candidates if p.is_file() and p.resolve().is_relative_to(app)]
            if not bundled:
                failures.append({"binary": str(binary.relative_to(app)), "dependency": dependency})
    unexpected = [str(p.relative_to(app)) for p in executable_dir.iterdir() if p.name != executable_name]
    return {"mach_o_files": count, "unresolved_or_external_dependencies": failures,
            "unexpected_executable_directory_entries": unexpected}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    report = audit(args.app.resolve())
    print(json.dumps(report, indent=2))
    return bool(report["unresolved_or_external_dependencies"]
                or report["unexpected_executable_directory_entries"])


if __name__ == "__main__":
    sys.exit(main())
