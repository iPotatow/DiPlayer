"""Verify the public update exactly as an installed client consumes it."""
import argparse
import hashlib
import json
from pathlib import Path
from urllib.request import HTTPRedirectHandler, Request, build_opener

from publish import UPDATE_SERVER


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def verify(artifact, code, name, macos=False):
    with artifact.open("rb") as body:
        digest = hashlib.file_digest(body, "sha256").hexdigest()
    size = artifact.stat().st_size
    manifest = "/macos/latest.json" if macos else "/latest.json"
    prefix = "/macos/pkg" if macos else "/apk"
    extension = "pkg" if macos else "apk"
    headers = {"Cache-Control": "no-cache", "User-Agent": "DiPlayer-Release-Verify"}
    opener = build_opener(NoRedirects())
    with opener.open(Request(UPDATE_SERVER + manifest, headers=headers), timeout=30) as response:
        body = response.read(32 * 1024 + 1)
        if response.status != 200 or len(body) > 32 * 1024:
            raise SystemExit("Invalid public update manifest response")
        release = json.loads(body)
    expected = dict(versionCode=code, versionName=name, sha256=digest, size=size)
    for key, value in expected.items():
        if release.get(key) != value:
            raise SystemExit(f"Public manifest mismatch: {key}")
    if not isinstance(release.get("notes"), str):
        raise SystemExit("Public manifest is missing release notes")
    remote_hash = hashlib.sha256()
    received = 0
    url = f"{UPDATE_SERVER}{prefix}/{code}-{digest}.{extension}"
    with opener.open(Request(url, headers=headers), timeout=180) as response:
        content_length = response.headers.get("Content-Length")
        if response.status != 200 or (content_length is not None and int(content_length) != size):
            raise SystemExit("Invalid public installer response")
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
