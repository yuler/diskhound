"""Fail closed if Sparkle generated an incomplete feed or inconsistent assets."""
from pathlib import Path
from xml.etree import ElementTree as ET
import os
import subprocess
import sys
from urllib.parse import unquote

directory, version, build = sys.argv[1:]
root = Path(directory)
feed = root / "appcast.xml"
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
items = ET.parse(feed).findall("channel/item")
if len(items) != 1 or items[0].findtext(ns + "version") != build:
    raise ValueError("Expected exactly the requested build")
item = items[0]
prefix = f"https://github.com/yuler/diskhound/releases/download/v{version}/"
if item.find("enclosure").get("url") != prefix + f"Diskhound-{version}.zip":
    raise ValueError("Invalid full archive URL")


def verify(path, *args):
    subprocess.run([os.environ["SPARKLE_BIN"] + "/sign_update", "--verify", "--ed-key-file", "-", str(path), *args],
                   input=os.environ["SPARKLE_PRIVATE_KEY"].encode(), check=True)


verify(feed)
for entry in item.iter("enclosure"):
    url = entry.attrib["url"]
    name = unquote(url[len(prefix):])
    if not url.startswith(prefix) or "/" in name or not name.endswith((".delta", ".zip")):
        raise ValueError("Unexpected enclosure URL")
    path = root / name
    if path.stat().st_size != int(entry.attrib["length"]):
        raise ValueError("Asset length mismatch")
    verify(path, entry.attrib[ns + "edSignature"])
    print("Verified", name)
