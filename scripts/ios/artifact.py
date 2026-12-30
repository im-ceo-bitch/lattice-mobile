import fnmatch
import hashlib
import plistlib
import subprocess
import tempfile
from pathlib import Path

from apple import BUNDLE, TEAM
from signing import release_keychain


def check_app(app, number):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    expected = {"CFBundleIdentifier": BUNDLE, "CFBundleVersion": str(number),
                "CFBundleShortVersionString": "1.0.0", "CFBundleDisplayName": "iumrah Business",
                "CFBundleName": "iumrahRootBiz", "UIDeviceFamily": [1, 2]}
    for key, value in expected.items():
        if info.get(key) != value:
            raise ValueError(f"{app.name}: unexpected {key}: {info.get(key)}")
    if not info.get("NSLocationWhenInUseUsageDescription", "").strip():
        raise ValueError("Missing purpose string for departure airport location lookup")
    for signed in [app, *app.rglob("*.appex"), *app.rglob("*.app")]:
        subprocess.run(["codesign", "--verify", "--strict", str(signed)], check=True)
        embedded = plistlib.loads(subprocess.check_output(
            ["security", "cms", "-D", "-i", str(signed / "embedded.mobileprovision")]))
        ent = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", ":-", str(signed)], stderr=subprocess.DEVNULL))
        ident = plistlib.loads((signed / "Info.plist").read_bytes())["CFBundleIdentifier"]
        if ent["application-identifier"] != TEAM + "." + ident or ent.get("get-task-allow"):
            raise ValueError("Invalid distribution entitlements")
        if signed == app and ent.get("aps-environment") != "production":
            raise ValueError("Production push entitlement missing")
        allowed = embedded["Entitlements"]
        for key, value in ent.items():
            permitted = allowed.get(key)
            if isinstance(value, list):
                if not all(any(fnmatch.fnmatchcase(v, p) for p in permitted or []) for v in value):
                    raise ValueError(f"Profile does not grant {key}")
            elif value != permitted and not (isinstance(value, str) and isinstance(permitted, str)
                                              and fnmatch.fnmatchcase(value, permitted)):
                raise ValueError(f"Profile does not grant {key}")
        with tempfile.TemporaryDirectory() as tmp:
            prefix = str(Path(tmp) / "cert")
            subprocess.run(["codesign", "-d", "--extract-certificates=" + prefix, str(signed)], check=True)
            if Path(prefix + "0").read_bytes() not in embedded["DeveloperCertificates"]:
                raise ValueError("Signer missing from embedded profile")


def check_archive(run, number):
    archive = run / "iumrahBusiness.xcarchive"
    app, = (archive / "Products/Applications").glob("*.app")
    check_app(app, number)
    if not list((archive / "dSYMs").glob("*.dSYM")):
        raise ValueError("Missing archive symbols")


def export(run, profile):
    archive = run / "iumrahBusiness.xcarchive"
    options = dict(method="app-store-connect", destination="export", teamID=TEAM,
                   signingStyle="manual", signingCertificate="Apple Distribution",
                   provisioningProfiles={BUNDLE: profile}, stripSwiftSymbols=True,
                   manageAppVersionAndBuildNumber=False)
    plist = run / "ExportOptions.plist"
    plist.write_bytes(plistlib.dumps(options))
    with release_keychain():
        subprocess.run(["xcodebuild", "-exportArchive", "-archivePath", str(archive),
                        "-exportOptionsPlist", str(plist), "-exportPath", str(run / "export")], check=True)


def check_ipa(run, number):
    ipa, = (run / "export").glob("*.ipa")
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["ditto", "-x", "-k", str(ipa), tmp], check=True)
        exported, = (Path(tmp) / "Payload").glob("*.app")
        check_app(exported, number)
    checksum = hashlib.sha256(ipa.read_bytes()).hexdigest()
    (run / "ipa.sha256").write_text(checksum + "\n")
    return ipa


if __name__ == "__main__":
    import sys
    operation, directory, value = sys.argv[1:]
    functions = {"export": export, "verify-archive": check_archive, "verify-ipa": check_ipa}
    functions[operation](Path(directory), value)
