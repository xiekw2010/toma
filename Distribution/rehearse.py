"""Exercise a real automatic Sparkle upgrade with isolated identities over loopback."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from time import monotonic, sleep
import subprocess
import xml.etree.ElementTree as ET

from build import ACCOUNT, prepare, require, run
from package_update import NS, app_info, package


def sign_fixture(app):
    # A build (unlike a Developer ID export) can leave the nested Installer
    # service ad hoc signed. Exercise the same team boundary as the export.
    identifier = app_info(app)["CFBundleIdentifier"]
    require(identifier.startswith("com.xiekw2010.toma.rehearsal"), "Not an isolated copy")
    details = subprocess.run(["codesign", "-dv", "--verbose=3", app], stderr=subprocess.PIPE,
                             text=True, check=True).stderr.splitlines()
    identity = next((line.partition("=")[2] for line in details if line.startswith("Authority=Apple Development:")), None)
    require(identity, "Rehearsal requires an Apple Development signature")
    framework = app / "Contents/Frameworks/Sparkle.framework"
    current = framework / "Versions/Current"
    for part in [current / "XPCServices/Installer.xpc", current / "XPCServices/Downloader.xpc",
                 current / "Autoupdate", current / "Updater.app", framework, app]:
        run("codesign", "--force", "--sign", identity, "--timestamp=none",
            "--preserve-metadata=identifier,entitlements,flags,runtime", part)
    run("codesign", "--verify", "--strict", "--deep", app)


def exercise(root, kit, version, build):
    routes = {}
    served = set()

    class LocalHandler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path not in routes:
                return self.send_error(404)
            data = routes[path].read_bytes()
            served.add(path)
            self.send_response(200)
            self.send_header("Content-Type", "application/xml" if path.endswith(".xml") else "application/octet-stream")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    with ThreadingHTTPServer(("127.0.0.1", 0), LocalHandler) as server:
        port = server.server_port
        src = root / "src"
        prepare(src, kit, version, build, test_port=port)
        app = root / "installed/Toma.app"
        new_build = str(int(build) + 1)
        for number in [build, new_build]:
            cmd = ["xcodebuild", "-quiet", "-project", src / "TomaWeb.xcodeproj",
                   "-scheme", "Toma", "-destination", "platform=macOS",
                   "-derivedDataPath", root / "dd", "CODE_SIGN_IDENTITY=Apple Development", "CODE_SIGN_STYLE=Manual",
                   "CURRENT_PROJECT_VERSION=" + number, "-configuration", "Release",
                   "build"]
            run(*cmd)
            product = root / "dd/Build/Products/Release/Toma.app"
            require(app_info(product)["CFBundleVersion"] == number, "Build number mismatch")
            fixture = app if number == build else root / "next/Toma.app"
            fixture.parent.mkdir()
            run("ditto", product, fixture)
            sign_fixture(fixture)
        feed, dmg = package(kit, fixture, root / "candidate", "Local upgrade test", rehearsal_port=port)
        # The signature must cover the actual bytes, not just version/size.
        bad_feed = root / "changed.xml"
        bad_feed.write_bytes(feed.read_bytes().replace(b"Local upgrade test", b"Local upgrade TEST"))
        require(bad_feed.read_bytes() != feed.read_bytes(), "Negative fixture is unchanged")
        check = [kit / "bin/sign_update", "--account", ACCOUNT, "--verify"]
        require(subprocess.run([*check, bad_feed], stdout=subprocess.PIPE).returncode != 0,
                "Accepted modified feed")
        modified = bytearray(dmg.read_bytes())
        modified[len(modified) // 2] ^= 1
        bad_dmg = root / "changed.dmg"
        bad_dmg.write_bytes(modified)
        signature = ET.parse(feed).find("channel/item/enclosure").attrib[f"{{{NS}}}edSignature"]
        require(subprocess.run([*check, bad_dmg, signature], stdout=subprocess.PIPE).returncode != 0,
                "Accepted modified disk image")
        routes["/appcast.xml"] = feed
        routes["/downloads/" + dmg.name] = dmg
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            binary = app / "Contents/MacOS/Toma"
            subprocess.run([binary], check=True, timeout=120)
            require(served == set(routes), "Sparkle did not fetch both resources")
            deadline = monotonic() + 40
            while monotonic() < deadline:
                try:
                    if app_info(app)["CFBundleVersion"] == new_build:
                        break
                except FileNotFoundError:
                    pass
                sleep(0.25)
            else:
                raise RuntimeError("Installed application was not updated on quit")
            run("codesign", "--verify", "--strict", "--deep", app)
            subprocess.run([binary, "-VerifyAfterUpgrade"], check=True, timeout=30)
        finally:
            server.shutdown()
    print(f"PASS real update {build} -> {new_build}, signed DMG and feed; data preserved")
