"""Run from the repository root through testflight.sh."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import contextlib
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time
import tempfile

import apple

TOOLS = Path("scripts/ios")
CONFIG = apple.CONFIG
ROOT = Path.cwd()
CACHE = Path.home() / "Library/Caches/LatticeMobile"
ARCHIVES = Path.home() / "Library/Developer/Xcode/Archives"
PREFIX = "iumrah-ios-build-"
WORKFLOWS = ("testflight-intel-fixed.yml", "testflight-apple-silicon.yml")


def check(*args):
    return subprocess.check_output(args, text=True).strip()


@contextlib.contextmanager
def timing(label, directory):
    start = time.monotonic()
    print(label, flush=True)
    try:
        yield
    finally:
        with (directory / "timings.tsv").open("a") as stream:
            print(label, round(time.monotonic() - start, 2), sep="\t", file=stream)


def run_log(name, cmd, directory):
    path = directory / (name + ".log")
    with timing(name, directory), path.open("a") as stream:
        result = subprocess.run(cmd, stdout=stream, stderr=subprocess.STDOUT)
    if result.returncode:
        raise SystemExit(f"{name} failed ({result.returncode}). See {path}")


def doctor():
    for command in (["xcodebuild", "-version"], ["xcrun", "swift", "--version"],
                    ["xcrun", "--sdk", "iphoneos", "--show-sdk-version"],
                    ["xcrun", "--sdk", "iphoneos", "metal", "-v"],
                    ["xcodebuild", "-license", "check"], ["xcodebuild", "-checkFirstLaunchStatus"]):
        subprocess.run(command, check=True)
    subprocess.run([TOOLS / "bootstrap.sh"], check=True)
    build = check("xcodebuild", "-version").splitlines()[-1].split()[-1]
    generator = CACHE / "XcodeGen/2.49.1/xcodegen/bin/xcodegen"
    print(check(generator, "--version"), flush=True)
    return build, generator


def main_head():
    sha = check("git", "rev-parse", "HEAD")
    if (check("git", "branch", "--show-current") != "main"
            or check("git", "ls-remote", "origin", "refs/heads/main").split()[0] != sha
            or check("git", "status", "--porcelain") or list(ROOT.glob("iumrah-business-*.zip"))):
        raise SystemExit("Publish from a clean, current origin/main after ZIP updates.")
    return sha


def check_ci():
    states = ("in_progress", "queued", "waiting", "pending", "requested")

    def active(pair):
        workflow, state = pair
        route = f"repos/im-ceo-bitch/lattice-mobile/actions/workflows/{workflow}/runs?status={state}&per_page=1"
        if int(check("gh", "api", route, "--jq", ".total_count")):
            raise SystemExit(f"GitHub release active: {workflow} ({state}).")

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(active, ((workflow, state) for workflow in WORKFLOWS for state in states)))


@contextlib.contextmanager
def lease(enabled):
    owner = check(TOOLS / "lease.sh", "acquire") if enabled else None
    try:
        yield
    finally:
        if owner:
            subprocess.run([TOOLS / "lease.sh", "release", owner], check=True)


def tags():
    refs = check("git", "ls-remote", "--tags", "origin", "refs/tags/" + PREFIX + "*")
    all_numbers, commits = set(), {}
    for line in refs.splitlines():
        sha, ref = line.split()
        match = re.fullmatch(r"refs/tags/iumrah-ios-build-([1-9][0-9]*)(\^\{\})?", ref)
        if not match:
            raise ValueError("Unexpected build reservation tag: " + ref)
        number = int(match[1])
        all_numbers.add(number)
        if match[2]:
            commits[number] = sha
    return all_numbers, commits


def reserve(number, sha):
    tag = PREFIX + str(number)
    subprocess.run(["git", "tag", "-a", tag, sha, "-m", f"iOS 1.0.0 build {number}; local Xcode"], check=True)
    subprocess.run(["git", "push", "origin", f"refs/tags/{tag}:refs/tags/{tag}"], check=True)


def altool(action, ipa, run):
    key, = (CONFIG / "private_keys").glob("AuthKey_*.p8")
    os.environ["API_PRIVATE_KEYS_DIR"] = str(key.parent)
    response = run / f"{action}-response.json"
    log = run / f"{action}.log"
    cmd = ["xcrun", "altool", "--" + action + "-app", "-f", ipa, "--type", "ios",
           "--apiKey", key.stem.split("_")[1], "--apiIssuer", (CONFIG / "issuer-id").read_text().strip(),
           "--output-format", "json"]
    with timing(action, run), response.open("w") as out, log.open("a") as err:
        result = subprocess.run(cmd, stdout=out, stderr=err)
    try:
        reply = json.loads(response.read_text())
    except ValueError:
        raise SystemExit(f"Unrecognized Apple response. See {response} and {log}")
    if result.returncode or reply.get("product-errors") or not reply.get("success-message"):
        raise SystemExit(f"Apple did not confirm {action}. See {response} and {log}")


def inputs():
    spec = Path("project.yml").read_text()
    for required in ('PRODUCT_BUNDLE_IDENTIFIER: com.iumrah.root', 'TARGETED_DEVICE_FAMILY: "1,2"'):
        if required not in spec:
            raise ValueError("Missing CI setting " + required)
    if not Path("Sources").is_dir() or not Path("Resources/iumrahBusiness.entitlements").is_file():
        raise ValueError("Missing required CI inputs")


def organizer(generator, number, profile, app):
    spec = Path("project.yml").read_text().replace('CURRENT_PROJECT_VERSION: "1"',
                                                  f'CURRENT_PROJECT_VERSION: "{number}"', 1)
    marker = "        PRODUCT_BUNDLE_IDENTIFIER: com.iumrah.root\n"
    if spec.count(marker) != 1:
        raise ValueError("Cannot identify the release target in project.yml")
    for key, value in {"DEVELOPMENT_TEAM": apple.TEAM, "CODE_SIGN_STYLE": "Manual",
                       "CODE_SIGN_IDENTITY": "Apple Distribution", "PROVISIONING_PROFILE_SPECIFIER": profile}.items():
        spec = spec.replace(marker, marker + f'        "{key}[sdk=iphoneos*]": "{value}"\n')
    with tempfile.NamedTemporaryFile(mode="w", suffix=".yml", dir=ROOT) as overlay:
        overlay.write(spec)
        overlay.flush()
        subprocess.run([generator, "generate", "--spec", overlay.name], check=True)
    subprocess.run(["open", "-a", str(Path(os.environ["DEVELOPER_DIR"]).parents[1]),
                    "iumrahBusiness.xcodeproj"], check=True)
    print(f"Archive iumrahBusiness for Any iOS Device and upload build {number} in Organizer. "
          "Turn off automatic build numbering and keep this command running.", flush=True)
    apple.status(app, number, wait=True)


def pipeline(args):
    preflight = Path.home() / "Library/Logs/LatticeMobile" / str(time.time_ns())
    preflight.mkdir(parents=True)
    with timing("apple-auth", preflight):
        app = apple.app_id()
    if args.status:
        apple.status(app, args.status)
        return
    with timing("toolchain", preflight):
        build, generator = doctor()
    with timing("distribution-profile", preflight):
        profile = check("/usr/bin/python3", TOOLS / "signing.py", CONFIG / "venv/bin/python", TOOLS / "apple.py", "profile")
    if args.doctor:
        print(f"App {app}, distribution profile {profile}")
        return
    publish = args.validate is None
    sha = main_head() if publish else check("git", "rev-parse", "HEAD")
    if publish:
        check_ci()
    with lease(publish):
        with timing("release-inventory", preflight):
            allocated, commits = tags()
            known = apple.inventory(app)
        if publish:
            check_ci()
            for n in sorted(commits, reverse=True):
                if commits[n] == sha and known.get(n) in ("VALID", "COMPLETE", "PROCESSING", "AWAITING_UPLOAD", "UPLOADING"):
                    apple.status(app, n, wait=True)
                    return
            active = [n for n, state in known.items() if state in ("PROCESSING", "AWAITING_UPLOAD", "UPLOADING")]
            if active:
                raise SystemExit(f"Apple has unfinished uploads: {active}")
            for workflow in WORKFLOWS:
                completed = check("gh", "api", f"repos/im-ceo-bitch/lattice-mobile/actions/workflows/{workflow}/runs?head_sha={sha}&status=success&per_page=1", "--jq", ".total_count")
                if int(completed):
                    raise SystemExit("GitHub already uploaded this commit. Check Apple Build Uploads before retrying.")
        if publish and not args.resume and not args.organizer:
            for candidate in sorted(ARCHIVES.glob("*/Lattice-*/release.json"), reverse=True):
                meta = json.loads(candidate.read_text())
                if (meta["publish"] and meta["sha"] == sha and meta["number"] == max(allocated)
                        and (candidate.parent / "ipa.sha256").is_file()):
                    args.resume = candidate.parent
                    print(f"Resuming verified IPA in {args.resume}", flush=True)
                    break
        if args.resume:
            run = args.resume.resolve()
            meta = json.loads((run / "release.json").read_text())
            number = meta["number"]
            if not meta["publish"] or commits.get(number) != sha or meta["sha"] != sha:
                raise ValueError("IPA provenance does not match the reserved release")
        else:
            number = args.validate if not publish else max({1037, *allocated, *known}) + 1
            if publish:
                with timing("reserve", preflight):
                    reserve(number, sha)
            today = datetime.date.today().isoformat()
            run = ARCHIVES / today / f"Lattice-{number}-{time.time_ns()}"
            run.mkdir(parents=True)
            (run / "preflight.tsv").symlink_to(preflight / "timings.tsv")
            (run / "release.json").write_text(json.dumps(dict(number=number, sha=sha, publish=publish)))
            os.environ.update(BUILD_NUMBER=str(number), PROFILE_UUID=profile, RUN_DIR=str(run), CACHE_DIR=str(CACHE / build))
            print(run, flush=True)
            inputs()
            run_log("root-identity", [CONFIG / "venv/bin/python", "-B", "scripts/verify_root_identity.py"], run)
            run_log("architecture", [CONFIG / "venv/bin/python", "-B", "-m", "unittest", "discover",
                                     "-s", "Tests/Architecture"], run)
            if args.organizer:
                organizer(generator, number, profile, app)
                return
            run_log("generate", [generator, "generate", "--use-cache"], run)
            run_log("archive", [TOOLS / "archive.sh"], run)
            stages = (("verify-archive", number), ("export", profile), ("verify-ipa", number))
            for stage, argument in stages:
                run_log(stage, [CONFIG / "venv/bin/python", TOOLS / "artifact.py", stage, str(run), str(argument)], run)
        ipa, = (run / "export").glob("*.ipa")
        if hashlib.sha256(ipa.read_bytes()).hexdigest() != (run / "ipa.sha256").read_text().strip():
            raise ValueError("IPA checksum mismatch")
        altool("validate", ipa, run)
        if not publish:
            return
        main_head()
        check_ci()
        known = apple.inventory(app)
        if number in known:
            apple.status(app, number, wait=True)
            return
        if (max(known, default=0) >= number or max(tags()[0]) != number
                or any(s in ("PROCESSING", "AWAITING_UPLOAD", "UPLOADING") for s in known.values())):
            raise SystemExit("Newer reservation or unfinished upload. Inspect App Store Connect.")
        if (run / "accepted").exists():
            apple.status(app, number, wait=True)
            return
        altool("upload", ipa, run)
        (run / "accepted").touch()
        with timing("apple-processing-and-testnet", run):
            apple.status(app, number, wait=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--organizer", action="store_true")
    group.add_argument("--doctor", action="store_true")
    group.add_argument("--status", type=int)
    group.add_argument("--validate", type=int, metavar="BUILD")
    group.add_argument("--resume", type=Path, metavar="RELEASE_DIR")
    args = parser.parse_args()
    CONFIG.mkdir(mode=0o700, exist_ok=True)
    with (CONFIG / "release.lock").open("a") as lock:
        if not args.status:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise SystemExit("Another local release is running")
        pipeline(args)
