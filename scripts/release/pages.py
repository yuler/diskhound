"""Build Pages metadata from published releases without modifying Sparkle signatures."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from xml.etree import ElementTree as ET


def render(out, releases, download):
    stable = [r for r in releases if re.fullmatch(r"v\d+\.\d+\.\d+", r["tag_name"])
              and not r["draft"] and not r["prerelease"]]
    stable.sort(key=lambda r: tuple(map(int, r["tag_name"][1:].split("."))), reverse=True)
    history = []
    for r in stable:
        version = r["tag_name"][1:]
        assets = {a["name"]: a for a in r["assets"]}
        dmg = assets[f"Diskhound-{version}.dmg"]
        if not re.fullmatch(r"sha256:[a-f0-9]{64}", dmg.get("digest") or ""):
            raise ValueError("Missing DMG checksum")
        if not history:
            feed = assets["appcast.xml"]
            data = download(feed["url"])
            if "sha256:" + hashlib.sha256(data).hexdigest() != feed["digest"]:
                raise ValueError("Feed checksum mismatch")
            item = ET.fromstring(data).find("channel/item")
            if item.find("enclosure").attrib["url"] != assets[f"Diskhound-{version}.zip"]["browser_download_url"]:
                raise ValueError("Wrong update archive")
            for enclosure in item.iter("enclosure"):
                if not any(a.get("browser_download_url") == enclosure.attrib["url"] for a in r["assets"]):
                    raise ValueError("Missing enclosure")
            (out / "appcast.xml").write_bytes(data)
        history.append(dict(version=version, date=r["published_at"][:10], notes=r["html_url"],
                            url=dmg["browser_download_url"], sha256=dmg["digest"][7:]))
    (out / "releases.json").write_text(json.dumps(history))


if __name__ == "__main__":
    repo = os.environ["GITHUB_REPOSITORY"]
    items = json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/releases?per_page=100"]))
    render(Path(sys.argv[1]), items, lambda url: subprocess.check_output(
        ["gh", "api", url, "-H", "Accept: application/octet-stream"]))
