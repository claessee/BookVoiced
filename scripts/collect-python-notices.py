"""Recover notices from the pinned full runtime without installing that runtime."""
import hashlib
import json
from pathlib import Path
import subprocess
import urllib.request

project = Path(__file__).resolve().parents[1]
cache = project / "build/portable/python-full.tar.zst"
url = ("https://github.com/astral-sh/python-build-standalone/releases/download/20260929/"
       "cpython-3.12.14%2B20260929-aarch64-apple-darwin-pgo%2Blto-full.tar.zst")
expected = "332588681afefc98045995122657a64f8e708d0fb56e683733b1f7cc42157f97"
if not cache.exists():
    with urllib.request.urlopen(url, timeout=90) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != expected:
        raise RuntimeError("Full Python archive hash mismatch")
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_bytes(data)
if hashlib.sha256(cache.read_bytes()).hexdigest() != expected:
    raise RuntimeError("Cached full Python archive hash mismatch")


def read(member):
    return subprocess.check_output(["/usr/bin/tar", "-xOf", str(cache), member])


# Establish that this metadata describes the installed runtime, not just its version.
actual = project / "build/portable/python/lib/libpython3.12.dylib"
if hashlib.sha256(read("python/install/lib/libpython3.12.dylib")).digest() != hashlib.sha256(actual.read_bytes()).digest():
    raise RuntimeError("Full Python metadata does not match the prepared runtime")
output = project / "Distribution/Notices/Python"
output.mkdir(parents=True, exist_ok=True)
members = subprocess.check_output(["/usr/bin/tar", "-tf", str(cache)], text=True).splitlines()
for member in members:
    if member.startswith("python/licenses/") and not member.endswith("/"):
        (output / Path(member).name).write_bytes(read(member))
(output / "PYTHON.json").write_bytes(read("python/PYTHON.json"))
(output / "PROVENANCE.json").write_text(json.dumps({
    "url": url, "sha256": expected,
    "verification": "Full archive libpython matches prepared install-only runtime byte-for-byte."
}, indent=2) + "\n")
print("Recovered full runtime licence texts and build metadata; libpython match verified.")
