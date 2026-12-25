"""Build and verify versioned DMGs and signed Sparkle feeds from the actual app."""
from datetime import datetime, timezone
from email.utils import format_datetime
from filecmp import cmp
import plistlib
import subprocess
import xml.etree.ElementTree as ET

from build import ACCOUNT, HOST, public_key, require, run

NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)


def app_info(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())


def assess(app):
    run("codesign", "--verify", "--all-architectures", "--deep", "--strict", app)
    # Nested services need their own distribution signatures even when the
    # top-level bundle passes structural verification.
    framework = app / "Contents/Frameworks/Sparkle.framework"
    current = framework / "Versions/Current"
    team = None
    for part in [app, framework, current / "XPCServices/Installer.xpc",
                 current / "XPCServices/Downloader.xpc", current / "Autoupdate", current / "Updater.app"]:
        details = subprocess.run(["codesign", "-dv", "--verbose=3", part],
                                 stderr=subprocess.PIPE, text=True, check=True).stderr.splitlines()
        if team is None:
            team = next((s for s in details if s.startswith("TeamIdentifier=")), None)
        require(team and team != "TeamIdentifier=not set" and team in details and
                any(s.startswith("Authority=Developer ID Application:") for s in details),
                f"Wrong signing identity on {part.name}")
    run("xcrun", "stapler", "validate", app)
    run("spctl", "--assess", "--type", "execute", "-vvv", app)
    run("syspolicy_check", "distribution", app)


def verify_signatures(kit, feed, dmg):
    sign = [kit / "bin/sign_update", "--account", ACCOUNT]
    run(*sign, "--verify", feed)
    item = ET.parse(feed).find("channel/item/enclosure")
    run(*sign, "--verify", dmg, item.attrib[f"{{{NS}}}edSignature"])


def package(kit, app, destination, notes, *, rehearsal_port=None):
    info = app_info(app)
    build = info["CFBundleVersion"]
    version = info["CFBundleShortVersionString"]
    bundle = info["CFBundleIdentifier"]
    origin = HOST if rehearsal_port is None else f"http://127.0.0.1:{rehearsal_port}"
    expected = "com.xiekw2010.toma" + ("" if rehearsal_port is None else f".rehearsal{rehearsal_port}")
    require(bundle == expected and info["SUFeedURL"] == origin + "/appcast.xml", "Wrong distribution channel")
    require(cmp(kit / "LICENSE", app / "Contents/Resources/Sparkle-LICENSE.txt", shallow=False),
            "Missing Sparkle notices")
    require(info["SUPublicEDKey"] == public_key(kit), "Signing identity mismatch")
    require(all(info.get(name) is True for name in ("SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed",
                 "SURequireFeedBundleIdentifier", "SUEnableInstallerLauncherService"))
            and info.get("SUSignedFeedFailureExpirationInterval") == 0, "Missing update validation")
    require(notes.strip(), "Release notes are required")
    if rehearsal_port is None:
        assess(app)
        archs = run("lipo", "-archs", app / "Contents/MacOS/Toma", capture=True).split()
        require(set(archs) == {"x86_64", "arm64"}, "Expected a universal Mac app")
    payload = destination / "payload"
    payload.mkdir(parents=True)
    run("ditto", app, payload / "Toma.app")
    (payload / "Applications").symlink_to("/Applications")
    dmg = destination / f"Toma-{version}-{build}.dmg"
    run("hdiutil", "create", "-quiet", "-volname", "Toma", "-fs", "HFS+", "-format", "UDZO",
        "-srcfolder", payload, dmg)
    run("hdiutil", "verify", "-quiet", dmg)
    mount = destination / "mounted"
    mount.mkdir()
    run("hdiutil", "attach", "-quiet", "-readonly", "-noautoopen", "-nobrowse", "-mountpoint", mount, dmg)
    try:
        require(app_info(mount / "Toma.app") == info, "Wrong application on image")
        if rehearsal_port is None:
            assess(mount / "Toma.app")
    finally:
        run("hdiutil", "detach", mount)

    sign = [kit / "bin/sign_update", "--account", ACCOUNT]
    signature = run(*sign, "-p", dmg, capture=True).strip()
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Toma"
    ET.SubElement(channel, f"{{{NS}}}bundleIdentifier").text = bundle
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "Toma " + version
    ET.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc), usegmt=True)
    for name, value in (("version", build), ("shortVersionString", version),
                        ("minimumSystemVersion", info["LSMinimumSystemVersion"])):
        ET.SubElement(item, f"{{{NS}}}{name}").text = value
    ET.SubElement(item, "description", {f"{{{NS}}}format": "plain-text"}).text = notes.strip()
    ET.SubElement(item, "enclosure", {
        "url": f"{origin}/downloads/{dmg.name}", "length": str(dmg.stat().st_size),
        "type": "application/octet-stream", f"{{{NS}}}edSignature": signature})
    feed = destination / "appcast.xml"
    ET.indent(rss)
    ET.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
    run(*sign, feed)
    verify_signatures(kit, feed, dmg)
    return feed, dmg
