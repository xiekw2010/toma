"""Explicit direct Mac release. Nothing runs from a git hook or a scheduled job."""
import argparse
from pathlib import Path
import plistlib
import subprocess
import time

from build import HERE, REPO, prepare, require, run, spec, unpack
from package_update import app_info, package
from publish import preview, publish, verify_live
from rehearse import exercise


def archive(root, kit, version, build):
    src = root / "production"
    prepare(src, kit, version, build)
    project = src / "TomaWeb.xcodeproj"
    base = ["xcodebuild", "-quiet", "-project", project, "-scheme", "Toma",
            "-derivedDataPath", root / "dd"]
    run(*base, "-destination", "platform=macOS", "-configuration", "Debug", "CODE_SIGN_IDENTITY=-",
        "DEVELOPMENT_TEAM=", "CODE_SIGN_STYLE=Manual", "CODE_SIGN_ENTITLEMENTS=",
        "-only-testing:TomaTests", "test")
    run(*base, "-destination", "generic/platform=macOS", "-configuration", "Release",
        "-archivePath", root / "Toma.xcarchive", "-allowProvisioningUpdates", "archive")


def notarize(root):
    team = spec(REPO / "project.yml")["settings"]["base"]["DEVELOPMENT_TEAM"]
    options = dict(method="developer-id", teamID=team, signingStyle="automatic", destination="upload",
                   iCloudContainerEnvironment="Production", manageAppVersionAndBuildNumber=False)
    plist = root / "DeveloperID.plist"
    plist.write_bytes(plistlib.dumps(options))
    run("xcodebuild", "-exportArchive", "-archivePath", root / "Toma.xcarchive",
        "-exportOptionsPlist", plist, "-exportPath", root / "upload", "-allowProvisioningUpdates")


def export(root):
    for attempt in range(30):
        dest = root / f"export-{attempt}"
        result = subprocess.run(["xcodebuild", "-exportNotarizedApp", "-archivePath",
                                 root / "Toma.xcarchive", "-exportPath", dest], text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if not result.returncode:
            return dest / "Toma.app"
        if not any(s in result.stdout.lower() for s in ["processing", "in progress", "not yet"]):
            raise RuntimeError(result.stdout[-1200:])
        time.sleep(20)
    raise TimeoutError("Notarization still processing. Resume export without resubmitting.")


def stage(root, kit, app, notes, site):
    info = app_info(app)
    feed, dmg = package(kit, app, root / "package", notes)
    run("python3", "-B", HERE / "site.py", "stage", "--source", site,
        "--output", root / "public", "--version", info["CFBundleShortVersionString"],
        "--build", info["CFBundleVersion"], "--feed", feed, "--dmg", dmg)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="A fresh workspace for this signed build")
    parser.add_argument("--sparkle", type=Path, required=True, help="Pinned SPM zip")
    parser.add_argument("--notes", type=Path, required=True)
    parser.add_argument("--site", type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--cf-project", type=Path, help="Existing Toma cf prebuilt project for dry-run")
    parser.add_argument("--publish", action="store_true", help="Deploy to the live website after all checks")
    args = parser.parse_args()
    if args.publish and not args.cf_project:
        parser.error("--publish needs --cf-project")
    root = args.output.resolve()
    root.mkdir(parents=True)
    kit = root / "kit"
    unpack(args.sparkle, kit)
    notes = args.notes.read_text(encoding="utf-8")
    require(notes.strip(), "Missing release notes")
    run("python3", "-B", HERE / "test_site.py")
    exercise(root / "lab", kit, args.version, args.build)
    archive(root, kit, args.version, args.build)
    notarize(root)
    stage(root, kit, export(root), notes, args.site)
    print("Verified website ready for cf deploy:", root / "public")
    if args.cf_project:
        preview(root, kit, args.version, args.build, args.cf_project)
    if args.publish:
        publish(root, kit, args.version, args.build, args.site)
        verify_live(root, kit, args.version, args.build)


if __name__ == "__main__":
    main()
