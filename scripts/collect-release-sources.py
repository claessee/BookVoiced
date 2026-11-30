"""Download complete upstream source releases without installing or running them.

Archives remain local/ignored. SHA-256 records identify the collected bytes, not
an assertion that an upstream wheel was reproduced from those sources.
"""
import hashlib
import json
from pathlib import Path
import tarfile
import urllib.request

project = Path(__file__).resolve().parents[1]
output = project / "Distribution/Notices/Sources"
output.mkdir(parents=True, exist_ok=True)
records = []
unresolved = []
previous = output / 'UPSTREAM-SOURCES.json'
cached = {r['file']: r for r in json.loads(previous.read_text())['sources']} if previous.exists() else {}
# Published in lxml 6.1.3's buildlibxml.py ARCHIVE_HASHES.
native_hashes = {
    "libxml2-2.14.6.tar.xz": "7ce458a0affeb83f0b55f1f4f9e0e55735dbfc1a9de124ee86fb4a66b597203a",
    "libxslt-1.1.43.tar.xz": "5a3d6b383ca5afc235b171118e90f5ff6aa27e9fea3303065231a6d403f0183a",
    "libiconv-1.18.tar.gz": "3b08f5f4f9b4eb82f151a7040bfd6fe6c6fb922efe4b1659c66ea933276965e8",
    "zlib-1.3.2.tar.gz": "bb329a0a2cd0274d05519d61c667c062e06990d72e125ee2dfa8de64f0119d16",
}


def checkpoint():
    (output / "UPSTREAM-SOURCES.json").write_text(json.dumps({
        "sources": records, "unresolved": unresolved,
        "scope": "Collected upstream sources; not a certificate of complete corresponding source."
    }, indent=2) + "\n")


def fetch(url, filename, expected=None):
    expected = expected or native_hashes.get(filename) or cached.get(filename, {}).get('sha256')
    destination = output / filename
    if not destination.exists():
        request = urllib.request.Request(url, headers={"User-Agent": "BookVoiced-source-collection"})
        with urllib.request.urlopen(request, timeout=90) as response:
            data = response.read()
        digest = hashlib.sha256(data).hexdigest()
        if expected and digest != expected:
            raise RuntimeError(f"Source hash mismatch: {filename}")
        temporary = destination.with_suffix(destination.suffix + ".partial")
        temporary.write_bytes(data)
        temporary.replace(destination)
    digest = hashlib.sha256(destination.read_bytes()).hexdigest()
    if expected and digest != expected:
        raise RuntimeError(f"Cached source hash mismatch: {filename}")
    records.append({"file": filename, "url": url, "sha256": digest})
    checkpoint()
    print(filename, flush=True)


for package in json.loads((output.parent / "DEPENDENCIES.json").read_text()):
    name, version = package["name"], package["version"]
    prefix = 'pypi-' + name.lower().replace('-', '_') + '-'
    matches = [r for r in cached.values()
               if r['file'].lower().replace('-', '_').startswith(prefix.replace('-', '_') + version.replace('-', '_'))]
    if not matches:
        source_name = 'mlx' if name.lower() == 'mlx-metal' else name.lower()
        matches = [r for r in cached.values()
                   if r['file'] == f'{source_name}-{version}.tar.gz']
    if len(matches) == 1 and (output / matches[0]['file']).exists():
        r = matches[0]
        if not any(existing['file'] == r['file'] for existing in records):
            fetch(r['url'], r['file'], r['sha256'])
        continue
    with urllib.request.urlopen(f"https://pypi.org/pypi/{name}/{version}/json", timeout=90) as response:
        info = json.load(response)
    candidates = [item for item in info["urls"] if item["packagetype"] == "sdist"]
    if len(candidates) != 1:
        if name.lower() in {"mlx", "mlx-metal"}:
            # Both wheels are built from the one MLX source release.
            fetch(f"https://codeload.github.com/ml-explore/mlx/tar.gz/refs/tags/v{version}",
                  f"mlx-{version}.tar.gz")
            continue
        if name.lower() == "espeakng-loader":
            fetch("https://codeload.github.com/thewh1teagle/espeakng-loader/tar.gz/0ddc87adf77e5850d7eeb542ac8a87d421b64daa",
                  "espeakng-loader-0.2.4.tar.gz")
            continue
        raise RuntimeError(f"Expected one source distribution for {name} {version}")
    item = candidates[0]
    fetch(item["url"], "pypi-" + item["filename"], item["digests"]["sha256"])

# Versions measured from the prepared lxml wheel's headers/exported symbols.
# Retaining these sources does not replace documenting the wheel build recipe.
for url, filename in (
    ("https://ftp.gnu.org/pub/gnu/libiconv/libiconv-1.18.tar.gz", "libiconv-1.18.tar.gz"),
    ("https://download.gnome.org/sources/libxml2/2.14/libxml2-2.14.6.tar.xz", "libxml2-2.14.6.tar.xz"),
    ("https://download.gnome.org/sources/libxslt/1.1/libxslt-1.1.43.tar.xz", "libxslt-1.1.43.tar.xz"),
    ("https://zlib.net/fossils/zlib-1.3.2.tar.gz", "zlib-1.3.2.tar.gz"),
    ("https://www.python.org/ftp/python/3.12.14/Python-3.12.14.tar.xz", "Python-3.12.14.tar.xz"),
    ("https://codeload.github.com/astral-sh/python-build-standalone/tar.gz/refs/tags/20260929",
     "python-build-standalone-20260929.tar.gz"),
):
    fetch(url, filename)

# Explicit native licence texts, in addition to licences inside source archives.
for filename, member, notice in (
    ("libiconv-1.18.tar.gz", "libiconv-1.18/COPYING.LIB", "libiconv-LGPL-2.1.txt"),
    ("libsndfile-1.2.2.tar.xz", "libsndfile-1.2.2/COPYING", "libsndfile-LGPL-2.1.txt"),
):
    with tarfile.open(output / filename) as archive:
        source = archive.extractfile(member)
        if source is None:
            raise RuntimeError(f"Missing licence: {member}")
        (output.parent / notice).write_bytes(source.read())

for url, filename in (
    ("https://huggingface.co/hexgrad/Kokoro-82M/raw/main/README.md", "Kokoro-model-card.md"),
    ("https://huggingface.co/hexgrad/Kokoro-82M/raw/main/VOICES.md", "Kokoro-voices.md"),
):
    fetch(url, filename)

checkpoint()
