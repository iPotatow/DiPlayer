import base64
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

UPDATE_SERVER = "https://diplayer.ipohk.dpdns.org"
AUDIENCE = "diplayer-update-publisher"
MAX_APK_BYTES = 64 * 1024 * 1024


def android_version(apk, aapt):
    badging = subprocess.check_output([aapt, "dump", "badging", apk], text=True)
    package = re.search(
        r"^package: name='com\.diplayer\.music' versionCode='([1-9][0-9]*)' "
        r"versionName='([0-9]+\.[0-9]+\.[0-9]+)'",
        badging,
        re.MULTILINE,
    )
    if not package or "native-code: 'arm64-v8a'" not in badging.splitlines():
        raise SystemExit("Expected a DiPlayer ARM64 release APK")
    return package.groups()


def publish(artifact, version_code, version_name, platform):
    android = platform == "android"
    prefix = "apk" if android else "macos/pkg"
    extension = "apk" if android else "pkg"
    mime = "application/vnd.android.package-archive" if android else "application/vnd.apple.installer+xml"
    size = artifact.stat().st_size
    max_size = MAX_APK_BYTES if android else 96 * 1024 * 1024
    if not 0 < size <= max_size:
        raise SystemExit("Installer is empty or exceeds the update size limit")

    notes = os.environ["RELEASE_NOTES"].strip().encode()
    if not notes or len(notes) > 1024:
        raise SystemExit("Release notes must contain between 1 and 1024 UTF-8 bytes")
    with artifact.open("rb") as body:
        digest = hashlib.file_digest(body, "sha256").hexdigest()

    oidc_url = os.environ["ACTIONS_ID_TOKEN_REQUEST_URL"]
    oidc_token = os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"]
    query = urlencode({"audience": AUDIENCE})
    oidc_request = Request(
        f"{oidc_url}{'&' if '?' in oidc_url else '?'}{query}",
        headers={"Authorization": f"Bearer {oidc_token}"},
    )
    with urlopen(oidc_request, timeout=30) as response:
        token = json.load(response)["value"]

    with artifact.open("rb") as body:
        request = Request(
            f"{UPDATE_SERVER}/{prefix}/{version_code}-{digest}.{extension}",
            data=body,
            method="PUT",
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": mime,
                "Content-Length": str(size),
                "User-Agent": "DiPlayer-Release/1.0 (+https://github.com/iPotatow/DiPlayer)",
                "X-DiPlayer-Version": version_name,
                "X-DiPlayer-Notes": base64.b64encode(notes).decode("ascii"),
            },
        )
        try:
            with urlopen(request, timeout=180) as response:
                if response.status not in (201, 204):
                    raise SystemExit(f"Unexpected publication status {response.status}")
        except HTTPError as error:
            raise SystemExit(f"Publication refused ({error.code}): {error.read(512).decode(errors='replace')}")
    print(f"Published DiPlayer {version_name} ({version_code}), SHA-256 {digest}")


if __name__ == "__main__":
    if sys.argv[1] == "--macos":
        package, version_name, version_code = sys.argv[2:]
        publish(Path(package), version_code, version_name, "macos")
    else:
        apk = Path(sys.argv[1])
        code, name = android_version(apk, sys.argv[2])
        publish(apk, code, name, "android")
