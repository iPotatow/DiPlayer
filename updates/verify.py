"""Verify the public update exactly as an installed client consumes it."""
import argparse
import hashlib
import json
from pathlib import Path
from urllib.request import Request, urlopen

from publish import UPDATE_SERVER


def verify(artifact, code, name, macos=False):
    with artifact.open("rb") as body:
        digest = hashlib.file_digest(body, "sha256").hexdigest()
    size = artifact.stat().st_size
    manifest = "/macos/latest.json" if macos else "/latest.json"
    prefix = "/macos/pkg" if macos else "/apk"
    extension = "pkg" if macos else "apk"
    headers = {"Cache-Control": "no-cache", "User-Agent": "DiPlayer-Release-Verify"}
    with urlopen(Request(UPDATE_SERVER + manifest, headers=headers), timeout=30) as response:
        release = json.load(response)
    expected = dict(versionCode=code, versionName=name, sha256=digest, size=size)
    for key, value in expected.items():
        if release.get(key) != value:
            raise SystemExit(f"Public manifest mismatch: {key}")
    remote_hash = hashlib.sha256()
    received = 0
    url = f"{UPDATE_SERVER}{prefix}/{code}-{digest}.{extension}"
    with urlopen(Request(url, headers=headers), timeout=180) as response:
        while chunk := response.read(1024 * 1024):
            received += len(chunk)
            if received > size:
                raise SystemExit("Remote installer exceeds expected size")
            remote_hash.update(chunk)
    if received != size or remote_hash.hexdigest() != digest:
        raise SystemExit("Public installer integrity verification failed")
    print(f"Verified public update {name} ({code}), {size} bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("artifact", type=Path)
    parser.add_argument("code", type=int)
    parser.add_argument("name")
    parser.add_argument("--macos", action="store_true")
    args = parser.parse_args()
    verify(args.artifact, args.code, args.name, args.macos)
