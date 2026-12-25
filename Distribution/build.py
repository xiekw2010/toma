"""Generate an isolated Xcode project for direct Mac distribution. Never edit the store project."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
HOST = "https://toma.veilbrowsers.com"
# Sparkle's own Package.swift at the pinned tag specifies the SPM artifact digest.
VERSION = "2.11.1"
URL = f"https://github.com/sparkle-project/Sparkle/releases/download/{VERSION}/Sparkle-for-Swift-Package-Manager.zip"
SHA256 = "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
ACCOUNT = "com.xiekw2010.toma.direct.ed25519"
# Embedded in every public copy. A missing signer must never cause a silent key change.
PUBLIC_KEY = "j8pgC5lKuhfQiguAgZclXq6nvpYczn1XCAzw+E0UmHg="


def run(*args, cwd=None, capture=False):
    return subprocess.run([str(a) for a in args], check=True, cwd=cwd,
                          stdout=subprocess.PIPE if capture else None, text=True).stdout


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unpack(archive, destination):
    require(hashlib.sha256(archive.read_bytes()).hexdigest() == SHA256, "Wrong Sparkle archive checksum")
    destination.mkdir()
    run("ditto", "-x", "-k", archive, destination)
    require((destination / "Sparkle.xcframework").is_dir(), "Missing Sparkle.xcframework")


def public_key(kit):
    key = run(kit / "bin/generate_keys", "--account", ACCOUNT, "-p", capture=True).strip()
    require(key == PUBLIC_KEY, "The signer does not match the pinned Toma public key")
    return key


def spec(path):
    return json.loads(run("xcodegen", "dump", "--type", "json", "--no-env", "--spec", path, capture=True))


def prepare(folder, kit, version, build, test_port=None):
    require(re.fullmatch(r"\d+\.\d+(\.\d+)?", version) and re.fullmatch("[1-9][0-9]*", build),
            "Expected a marketing version and positive build number")
    base = spec(REPO / "project.yml")
    target = base["targets"]["Toma"]["settings"]["base"]
    bundle = target["PRODUCT_BUNDLE_IDENTIFIER"]
    settings = spec(HERE / "mac.yml")
    settings["settings"]["base"].update(
        MARKETING_VERSION=version, CURRENT_PROJECT_VERSION=build,
        DEVELOPMENT_TEAM=base["settings"]["base"]["DEVELOPMENT_TEAM"])
    entitlements = plistlib.loads((REPO / "Toma/TomaMac.entitlements").read_bytes())
    app = settings["targets"]["Toma"]["settings"]["base"]
    info = dict(SUFeedURL=HOST + "/appcast.xml", SUPublicEDKey=PUBLIC_KEY,
                SUEnableInstallerLauncherService=True, SUEnableAutomaticChecks=True,
                SUAutomaticallyUpdate=True, SUScheduledCheckInterval=86400,
                SUEnableSystemProfiling=False, SUVerifyUpdateBeforeExtraction=True,
                SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True,
                SUSignedFeedFailureExpirationInterval=0, SUAllowsKeyRotationBeforeExtraction=False)
    if test_port is not None:
        require(1024 <= test_port <= 65535, "Invalid rehearsal port")
        # A disposable app with a non-production identity, no iCloud,
        # and a loopback-only feed. No feed URL override in shipping builds.
        bundle += f".rehearsal{test_port}"
        entitlements = {k: v for k, v in entitlements.items() if not k.startswith("com.apple.developer.")}
        info.update(SUFeedURL=f"http://127.0.0.1:{test_port}/appcast.xml",
                    NSAppTransportSecurity={"NSAllowsLocalNetworking": True})
        app["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "$(inherited) TOMA_REHEARSAL"
    app["PRODUCT_BUNDLE_IDENTIFIER"] = bundle
    entitlements["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
        bundle + "-spks", bundle + "-spki"]
    folder.mkdir(parents=True)
    for src, dest in [(REPO / "Toma", "Toma"), (HERE / "Mac", "Mac"),
                      (REPO / "Tests", "Tests"), (HERE / "Tests", "Tests")]:
        shutil.copytree(src, folder / dest, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".DS_Store"))
    shutil.copyfile(kit / "LICENSE", folder / "Mac/Sparkle-LICENSE.txt")
    if test_port is not None:
        shutil.copyfile(HERE / "Rehearsal.swift", folder / "Mac/Rehearsal.swift")
    run("ditto", kit / "Sparkle.xcframework", folder / "Sparkle.xcframework")
    (folder / "Updates.plist").write_bytes(plistlib.dumps(info))
    (folder / "Direct.entitlements").write_bytes(plistlib.dumps(entitlements))
    (folder / "project.json").write_text(json.dumps(settings, indent=2))
    run("xcodegen", "generate", "--spec", "project.json", cwd=folder)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sparkle", type=Path, required=True, help="Pinned SPM zip")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=True)
    unpack(args.sparkle, root / "kit")
    prepare(root / "src", root / "kit", args.version, args.build)
