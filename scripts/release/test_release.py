import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from pages import render
from version import bump


class ReleaseTests(unittest.TestCase):
    def test_semver(self):
        self.assertEqual(bump(None, []), "0.1.0")
        self.assertEqual(bump("v1.9.9", [("🐛", [])]), "1.9.10")
        self.assertEqual(bump("v1.9.9", [("✨", []), ("fix", [])]), "1.10.0")
        self.assertEqual(bump("v1.9.9", [("✨", ["release:patch"])]), "1.9.10")
        self.assertEqual(bump("v1.9.9", [("fix", ["breaking change"])]), "2.0.0")
        with self.assertRaises(ValueError):
            bump("v1.0.0", [("", ["release:patch", "release:major"])])

    def test_pages(self):
        xml = b'<!-- signature -->\n<rss><channel><item><enclosure url="zip"/></item></channel></rss>'
        digest = "sha256:" + hashlib.sha256(xml).hexdigest()
        release = dict(tag_name="v0.1.0", draft=False, prerelease=False,
                       published_at="2026-01-01", html_url="notes", assets=[
                           dict(name="appcast.xml", url="api", digest=digest),
                           dict(name="Diskhound-0.1.0.zip", browser_download_url="zip"),
                           dict(name="Diskhound-0.1.0.dmg", browser_download_url="dmg", digest=digest)])
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp)
            render(out, [dict(release, draft=True)], None)
            self.assertEqual(json.loads((out / "releases.json").read_text()), [])
            self.assertFalse((out / "appcast.xml").exists())
            render(out, [release], lambda _: xml)
            self.assertEqual((out / "appcast.xml").read_bytes(), xml)
            with self.assertRaises(ValueError):
                render(out, [release], lambda _: xml + b" ")
