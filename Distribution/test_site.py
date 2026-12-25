import importlib.util
from pathlib import Path
import unittest

# The standard library has already imported its own module named "site".
spec = importlib.util.spec_from_file_location("toma_site", Path(__file__).with_name("site.py"))
site = importlib.util.module_from_spec(spec)
spec.loader.exec_module(site)

NAME = "Toma-1.0.1-10.dmg"
INDEX = """<a class="download" href="/downloads/Toma-1.0-9.dmg" download="Toma-1.0-9.dmg">Mac</a>
<p id="release-info">Toma 1.0（9） · DMG · 7.8 MB</p>
<summary>如何在 Mac 上安装？</summary><p>安装方式</p>
<summary>Help in English</summary><p>Instructions</p>"""
FEED = f"""<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><sparkle:bundleIdentifier>com.xiekw2010.toma</sparkle:bundleIdentifier>
<item><sparkle:version>10</sparkle:version>
<sparkle:shortVersionString>1.0.1</sparkle:shortVersionString>
<enclosure url="https://toma.veilbrowsers.com/downloads/{NAME}"
  length="123" sparkle:edSignature="example"/>
</item></channel></rss>"""


class ReleaseTests(unittest.TestCase):
    def test_upgrade_tips_are_only_inserted_once(self):
        html = site.homepage(INDEX, NAME, 9_510_000)
        self.assertEqual(site.LINK.findall(html), [NAME])
        self.assertEqual(site.LABEL.findall(html), ["Toma 1.0.1（10） · DMG · 9.5 MB"])
        updated = site.homepage(html, "Toma-1.0.2-11.dmg", 10_000_000)
        self.assertEqual(updated.count(site.ZH), 1)
        self.assertEqual(updated.count(site.EN), 1)
        self.assertNotIn(NAME, updated)

    def test_mismatched_download_name_is_rejected(self):
        with self.assertRaises(ValueError):
            site.homepage(INDEX.replace("/downloads/Toma-", "/downloads/Other-"), NAME, 100)

    def test_build_increases_and_version_cannot_decrease(self):
        site.check_advance("Toma-1.9-9.dmg", "Toma-1.10-10.dmg")
        site.check_advance("Toma-1.0-9.dmg", "Toma-1.0-10.dmg")
        for invalid in ("Toma-1.0-11.dmg", "Toma-1.1-10.dmg", "Toma-1.1-9.dmg", "../" + NAME):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                site.check_advance(NAME, invalid)

    def test_feed_must_match_single_release(self):
        site.check_feed(FEED, NAME, 123)
        for old, new in [("https:", "http:"), ("toma.veilbrowsers.com", "localhost"),
                         ("123", "124"), ("example", ""), (">1.0.1<", ">1.0.2<"),
                         (">10<", ">9<"), ("</item>", "</item><item/>")]:
            with self.subTest(old=old), self.assertRaises(ValueError):
                site.check_feed(FEED.replace(old, new), NAME, 123)

    def test_rehearsal_identifiers_are_not_publishable(self):
        for bad_identifier in ["", "com.xiekw2010.toma.rehearsal12345"]:
            with self.assertRaises(ValueError):
                site.check_feed(FEED.replace("com.xiekw2010.toma", bad_identifier), NAME, 123)


if __name__ == "__main__":
    unittest.main()
