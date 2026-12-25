"""Publish a staged, signed Toma website using the existing cf prebuilt target."""
from filecmp import cmp
import json
from pathlib import Path
from shutil import copyfile, copytree
from urllib.parse import urlparse

from build import HERE, HOST, public_key, require, run
from package_update import verify_signatures


def fetch(path, dest):
    run("curl", "--proto", "=https", "--fail", "--silent", "--show-error", "--retry", "3",
        "--connect-timeout", "15", "--max-time", "200", "--output", dest, HOST + path)


def verify_site(public, kit, version, build):
    run("python3", "-B", HERE / "site.py", "verify", "--source", public,
        "--version", version, "--build", build)
    public_key(kit)
    verify_signatures(kit, public / "appcast.xml", public / f"downloads/Toma-{version}-{build}.dmg")


def preview(root, kit, version, build, project):
    source = project / ".cloudflare/output/v1"
    target = Path("workers/default/worker.config.json")
    meta = json.loads((source / "config.json").read_text())
    config = json.loads((source / target).read_text())
    require(meta["buildContext"]["isPreview"] is False and meta["producer"]["name"] == "cf",
            "Expected production cf prebuilt config")
    require(config.get("name") == "toma-support" and config.get("domains") == [urlparse(HOST).hostname]
            and set(config) == {"name", "domains", "compatibilityDate", "workersDev"},
            "Check worker name, domain and configuration before deploying")
    verify_site(root / "public", kit, version, build)
    deployment = root / "deployment"
    deployment.mkdir()
    out = deployment / ".cloudflare/output/v1"
    (out / target.parent).mkdir(parents=True)
    copyfile(source / "config.json", out / "config.json")
    copyfile(source / target, out / target)
    copytree(root / "public", out / target.parent / "assets")
    run("cf", "deploy", "--prebuilt", "--dry-run", cwd=deployment)


def publish(root, kit, version, build, previous):
    deployment = root / "deployment"
    public = deployment / ".cloudflare/output/v1/workers/default/assets"
    verify_site(public, kit, version, build)
    # The baseline came from the last deployment. Do not publish over a newer version.
    current = root / "prior-index.html"
    fetch("/", current)
    require(cmp(current, previous / "index.html", shallow=False), "Live website changed since staging")
    if (previous / "appcast.xml").exists():
        fetch("/appcast.xml", root / "prior-feed.xml")
        require(cmp(root / "prior-feed.xml", previous / "appcast.xml", shallow=False),
                "Live appcast changed since staging")
    run("cf", "deploy", "--prebuilt", "--message", f"Toma Mac {version} ({build})", cwd=deployment)


def verify_live(root, kit, version, build):
    public = root / "public"
    live = root / "live"
    (live / "downloads").mkdir(parents=True, exist_ok=True)
    name = f"downloads/Toma-{version}-{build}.dmg"
    for asset, path in [("index.html", "/"), ("appcast.xml", "/appcast.xml"), ("privacy.html", "/privacy"),
                        ("style.css", "/style.css"), ("tomato.svg", "/tomato.svg"), (name, "/" + name)]:
        fetch(path, live / asset)
        require(cmp(live / asset, public / asset, shallow=False), "Live content mismatch: " + asset)
        print("Verified", HOST + path, flush=True)
    verify_site(live, kit, version, build)
    run("hdiutil", "verify", "-quiet", live / name)
