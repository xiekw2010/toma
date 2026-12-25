"""Stage only public files. Signature verification belongs to the release signer."""

import argparse
from pathlib import Path
import re
from shutil import copyfile
import xml.etree.ElementTree as ET


HOST = "https://toma.veilbrowsers.com"
STATIC = {"privacy.html", "style.css", "tomato.svg"}
VERSION = r"[0-9]+(?:\.[0-9]+){1,2}"
DMG = re.compile(rf"Toma-({VERSION})-([1-9][0-9]*)\.dmg")
LINK = re.compile(r'<a class="download" href="/downloads/([^"]+)" download="\1"')
LABEL = re.compile(r'(?<=id="release-info">)[^<]+')
ZH = ('<p id="mac-updates">已安装官网版 1.0（9）？请先退出 Toma，手动下载安装一次新版。'
      '之后可在「设置」→「软件更新」管理自动更新。App Store 版仍通过商店更新。</p>')
EN = ('<p id="mac-updates-en">Using version 1.0 (9) from this site? Quit Toma and install '
      'the new version manually once. Manage automatic updates in Settings → Software Update. '
      'Mac App Store users continue to update through the store.</p>')


def require(ok, message):
    if not ok:
        raise ValueError(message)


def file(path):
    require(not path.is_symlink() and path.is_file() and path.stat().st_size > 0,
            f"Expected a nonempty regular file: {path}")
    return path


def release(name):
    match = DMG.fullmatch(name)
    require(match, f"Invalid Toma download name: {name}")
    return match.groups()


def check_advance(previous, new):
    def parts(v):
        return tuple(map(int, v.split("."))) + (0,) * (2 - v.count("."))
    v, b = release(previous)
    version, build = release(new)
    require(int(build) > int(b) and parts(version) >= parts(v),
            f"Refusing to replace {previous} with {new}")


def label(name, size):
    version, build = release(name)
    return f"Toma {version}（{build}） · DMG · {size / 1_000_000:.1f} MB"


def homepage(html, name, size):
    links = LINK.findall(html)
    require(len(links) == 1 and len(LABEL.findall(html)) == 1, "Check homepage template")
    check_advance(links[0], name)
    html = html.replace(links[0], name)
    html = LABEL.sub(label(name, size), html)
    for anchor, note in [("<summary>如何在 Mac 上安装？</summary>", ZH),
                         ("<summary>Help in English</summary>", EN)]:
        if note not in html:
            require(html.count(anchor) == 1, f"Missing FAQ anchor: {anchor}")
            pos = html.index("</p>", html.index(anchor)) + 4
            html = html[:pos] + "\n        " + note + html[pos:]
    return html


def check_feed(xml, name, size):
    version, build = release(name)
    root = ET.fromstring(xml)
    items = root.findall("channel/item")
    require(root.tag == "rss" and len(root.findall("channel")) == 1 and len(items) == 1,
            "Expected one appcast item")
    item = items[0]
    ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
    require([e.text for e in root.findall("channel/" + ns + "bundleIdentifier")] == ["com.xiekw2010.toma"],
            "Expected the production Toma bundle identifier")
    for field, value in (("version", build), ("shortVersionString", version)):
        require([e.text for e in item.findall(ns + field)] == [value], f"Wrong feed {field}")
    enclosures = item.findall("enclosure")
    require(len(enclosures) == 1, "Expected one full DMG")
    enclosure = enclosures[0]
    require(enclosure.get("url") == f"{HOST}/downloads/{name}", "Wrong DMG URL")
    require(enclosure.get("length") == str(size), "Wrong DMG length")
    require(enclosure.get(ns + "edSignature", "").strip(), "Missing update signature")


def downloads(source):
    folder = source / "downloads"
    require(not folder.is_symlink() and folder.is_dir(), "Expected a downloads directory")
    return [file(p) for p in folder.iterdir() if DMG.fullmatch(p.name)]


def verify(source, name):
    release(name)
    require({p.name for p in source.iterdir()} == STATIC | {"downloads", "appcast.xml", "index.html"},
            "Unexpected or missing website files")
    for asset in STATIC:
        file(source / asset)
    files = downloads(source)
    require(set(files) == set((source / "downloads").iterdir()), "Unexpected downloads")
    for previous in files:
        if previous.name != name:
            check_advance(previous.name, name)
    size = file(source / "downloads" / name).stat().st_size
    html = file(source / "index.html").read_text(encoding="utf-8")
    require(LINK.findall(html) == [name] and LABEL.findall(html) == [label(name, size)],
            "Homepage download or release label mismatch")
    check_feed(file(source / "appcast.xml").read_bytes(), name, size)


def stage(source, output, feed, dmg, name):
    require(not output.is_symlink() and (not output.exists() or not any(output.iterdir())),
            "Use a new or empty staging directory")
    require(dmg.name == name, "Wrong DMG filename")
    size = file(dmg).stat().st_size
    check_feed(file(feed).read_bytes(), name, size)
    current = file(source / "index.html").read_text(encoding="utf-8")
    html = homepage(current, name, size)
    prior = downloads(source)
    previous_name = LINK.search(current).group(1)
    previous_size = file(source / "downloads" / previous_name).stat().st_size
    if (source / "appcast.xml").exists():
        check_feed(file(source / "appcast.xml").read_bytes(), previous_name, previous_size)
    for previous in prior:
        check_advance(previous.name, name)
    (output / "downloads").mkdir(parents=True)
    for asset in STATIC:
        copyfile(file(source / asset), output / asset)
    for image in prior + [dmg]:
        copyfile(image, output / "downloads" / image.name)
    copyfile(feed, output / "appcast.xml")  # Keep the signed bytes intact.
    (output / "index.html").write_text(html, encoding="utf-8")
    verify(output, name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for action in ("stage", "verify"):
        command = commands.add_parser(action)
        command.add_argument("--source", type=Path, required=True)
        command.add_argument("--version", required=True)
        command.add_argument("--build", required=True)
        if action == "stage":
            for flag in ("--output", "--feed", "--dmg"):
                command.add_argument(flag, type=Path, required=True)
    args = parser.parse_args()
    filename = f"Toma-{args.version}-{args.build}.dmg"
    try:
        release(filename)
        if args.command == "stage":
            stage(args.source, args.output, args.feed, args.dmg, filename)
        else:
            verify(args.source, filename)
    except (OSError, ValueError, ET.ParseError) as error:
        parser.error(str(error))
    print(f"{args.command}: {filename} matches homepage and appcast metadata")
