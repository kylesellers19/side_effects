#!/usr/bin/env python3
"""Ad-hoc sign a development bundle from its leaves outwards, then verify it.

Sign each real Mach-O once. The explicit order keeps aliased libraries from being signed twice and seals
enclosing frameworks only after their contents are final.
This does not notarize a bundle or create a distribution identity.
"""
import pathlib
import plistlib
import subprocess
import sys

bundle = pathlib.Path(sys.argv[1]).resolve()
if bundle.suffix != ".app" or not (bundle / "Contents/Info.plist").is_file():
    raise SystemExit("Expected an existing .app bundle")
magic = {b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf",
         b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"}

def sign(path):
    result = subprocess.run(["codesign", "--force", "--sign", "-", str(path)],
                            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    if result.returncode:
        raise SystemExit(result.stderr)

info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
main_executable = bundle / "Contents/MacOS" / info["CFBundleExecutable"]
count = 1
for path in sorted(bundle.rglob("*")):
    if path == main_executable or path.is_symlink() or not path.is_file():
        continue
    with path.open("rb") as handle:
        is_macho = handle.read(4) in magic
    if is_macho:
        sign(path)
        count += 1
containers = [path for path in bundle.rglob("*") if path.is_dir() and not path.is_symlink()
              and path.suffix in {".framework", ".bundle", ".plugin", ".app"}]
for path in sorted(containers, key=lambda item: len(item.parts), reverse=True):
    sign(path)
sign(bundle)
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(bundle)], check=True)
print(f"Signed {count} Mach-O files; deep/strict verification passed: {bundle.name}")
