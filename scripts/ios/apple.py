"""App Store Connect operations for the local release."""
import base64
import datetime
import hashlib
import plistlib
import re
import subprocess
import shutil
import tempfile
import sys
import time
from pathlib import Path

import jwt
import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry

CONFIG = Path.home() / "Library/Application Support/LatticeMobile"
BUNDLE = "com.iumrah.root"
TEAM = "HVT4U96286"
API = "https://api.appstoreconnect.apple.com/v1/"

SESSION = requests.Session()
SESSION.mount(API, HTTPAdapter(max_retries=Retry(
    total=3, backoff_factor=1, allowed_methods={"GET"}, status_forcelist=(429, 502, 503, 504))))


def api(path, payload=None):
    key, = (CONFIG / "private_keys").glob("AuthKey_*.p8")
    now = int(time.time())
    token = jwt.encode(dict(iss=(CONFIG / "issuer-id").read_text().strip(),
                            iat=now, exp=now + 300, aud="appstoreconnect-v1"),
                       key.read_bytes(), algorithm="ES256",
                       headers={"kid": key.stem.split("_")[1]})
    url = path if path.startswith(API) else API + path
    r = SESSION.request("GET" if payload is None else "POST", url,
                         headers={"Authorization": "Bearer " + token},
                         json=payload, timeout=60, allow_redirects=False)
    if not r.ok:
        raise SystemExit(f"Apple HTTP {r.status_code}: " + str([
            e.get("detail", e.get("code")) for e in r.json().get("errors", [])]))
    return r.json()


def rows(path):
    while path:
        page = api(path)
        yield from page["data"]
        path = page["links"].get("next")


def app_id():
    app, = rows("apps?filter[bundleId]=" + BUNDLE)
    return app["id"]


def profile():
    identities = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    local = re.findall(r'([A-F0-9]{40}) "Apple Distribution:', identities)
    certs = list(rows("certificates?filter[certificateType]=DISTRIBUTION"))
    matches = [(c, hashlib.sha1(base64.b64decode(c["attributes"]["certificateContent"])).hexdigest().upper()) for c in certs]
    cert, digest = next(pair for pair in matches if pair[1] in local)
    bundle, = rows("bundleIds?filter[identifier]=" + BUNDLE)
    name = "Lattice Local Root " + digest[:12]
    existing = list(rows("profiles?filter[name]=" + requests.utils.quote(name) + "&filter[profileState]=ACTIVE"))
    if existing:
        data = existing[0]
    else:
        data = api("profiles", {"data": {"type": "profiles", "attributes": {
            "name": name, "profileType": "IOS_APP_STORE"}, "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
    raw = base64.b64decode(data["attributes"]["profileContent"])
    doc = plistlib.loads(subprocess.check_output(["security", "cms", "-D"], input=raw))
    ent = doc["Entitlements"]
    if (data["attributes"]["profileType"] != "IOS_APP_STORE"
            or ent["application-identifier"] != TEAM + "." + BUNDLE
            or ent.get("aps-environment") != "production" or ent.get("get-task-allow")
            or doc["ExpirationDate"] <= datetime.datetime.utcnow()
            or digest not in [hashlib.sha1(c).hexdigest().upper() for c in doc["DeveloperCertificates"]]):
        raise SystemExit("Incompatible distribution profile")
    directory = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    directory.mkdir(parents=True, exist_ok=True)
    (directory / (doc["UUID"] + ".mobileprovision")).write_bytes(raw)
    with tempfile.TemporaryDirectory() as directory:
        probe = Path(directory) / "lattice-signing-probe"
        shutil.copy2("/usr/bin/true", probe)
        subprocess.run(["codesign", "--force", "--timestamp=none", "--sign", digest, str(probe)], check=True)
        subprocess.run(["codesign", "--verify", "--strict", str(probe)], check=True)
    print(doc["UUID"])


if __name__ == "__main__":
    if sys.argv[1] == "profile":
        profile()
    else:
        print(app_id())

def inventory(app):
    numbers = {}
    for upload in rows(f"apps/{app}/buildUploads?sort=-uploadedDate&limit=200"):
        a = upload["attributes"]
        if a["platform"] == "IOS":
            number = int(a["cfBundleVersion"])
            numbers.setdefault(number, a["state"]["state"])
    for build in rows(f"builds?filter[app]={app}&filter[preReleaseVersion.platform]=IOS&limit=200"):
        numbers[int(build["attributes"]["version"])] = build["attributes"]["processingState"]
    return numbers


def status(app, number, wait=False):
    until = time.monotonic() + (7200 if wait else 0)
    while True:
        builds = list(rows(f"builds?filter[app]={app}&filter[preReleaseVersion.platform]=IOS&filter[version]={number}"))
        if builds:
            b, = builds
            state = b["attributes"]["processingState"]
            if state in ("FAILED", "INVALID") or b["attributes"]["expired"]:
                raise SystemExit(f"Unusable build {number}: {state}")
            if state == "VALID":
                beta = api("builds/" + b["id"] + "/buildBetaDetail")["data"]["attributes"]["internalBuildState"]
                groups = [g for g in rows(f"apps/{app}/betaGroups")
                          if g["attributes"]["name"] == "Testnet" and g["attributes"]["isInternalGroup"]]
                for g in groups:
                    if any(item["id"] == b["id"] for item in rows("betaGroups/" + g["id"] + "/relationships/builds?limit=200")):
                        print(f"{number} {state} {beta} Testnet https://appstoreconnect.apple.com/apps/{app}/testflight/ios/{b['id']}", flush=True)
                        if beta == "IN_BETA_TESTING":
                            return
        elif inventory(app).get(number) == "FAILED":
            raise SystemExit(f"Apple rejected upload {number}")
        if time.monotonic() >= until:
            raise SystemExit(f"Internal testing availability not confirmed for {number}")
        time.sleep(45)
