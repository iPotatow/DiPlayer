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


def publish(apk, aapt):
    badging = subprocess.check_output([aapt, "dump", "badging", apk], text=True)
    package = re.search(
        r"^package: name='com\.diplayer\.music' versionCode='([1-9][0-9]*)' "
        r"versionName='([0-9]+\.[0-9]+\.[0-9]+)'",
        badging,
        re.MULTILINE,
    )
    if not package or "native-code: 'arm64-v8a'" not in badging.splitlines():
        raise SystemExit("Expected a DiPlayer ARM64 release APK")
    version_code, version_name = package.groups()
    size = apk.stat().st_size
    if not 0 < size <= MAX_APK_BYTES:
        raise SystemExit("APK is empty or exceeds the update size limit")

    notes = os.environ["RELEASE_NOTES"].strip().encode()
    if not notes or len(notes) > 1024:
        raise SystemExit("Release notes must contain between 1 and 1024 UTF-8 bytes")
    with apk.open("rb") as body:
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

    with apk.open("rb") as body:
        request = Request(
            f"{UPDATE_SERVER}/apk/{version_code}-{digest}.apk",
            data=body,
            method="PUT",
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/vnd.android.package-archive",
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
            if error.code == 401:
                encoded = token.split(".")[1]
                claims = json.loads(base64.urlsafe_b64decode(encoded + "=" * (-len(encoded) % 4)))
                claim_names = ("iss", "aud", "repository_id", "repository", "ref", "workflow_ref", "event_name", "nbf", "exp")
                print("Publisher identity claims:", json.dumps({name: claims.get(name) for name in claim_names}))
            raise SystemExit(f"Publication refused ({error.code}): {error.read(512).decode(errors='replace')}")
    print(f"Published DiPlayer {version_name} ({version_code}), SHA-256 {digest}")


if __name__ == "__main__":
    publish(Path(sys.argv[1]), sys.argv[2])
