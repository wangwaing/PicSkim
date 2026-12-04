#!/usr/bin/env python3
"""Create a signed Sparkle appcast for a verified Mac release archive."""
import argparse
import base64
from email.utils import formatdate
from html import escape
from pathlib import Path
import plistlib
import subprocess
import tempfile
from xml.etree import ElementTree as ET
import zipfile

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
REPO = "https://github.com/wangwaing/PicSkim"
ET.register_namespace("sparkle", SPARKLE)

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=Path, help="Verified app whose version matches the archive")
parser.add_argument("archive", type=Path, help="Release DMG or ZIP")
parser.add_argument("notes", type=Path, help="Plain text release notes")
parser.add_argument("output", type=Path, help="New appcast.xml")
parser.add_argument("--archive-url", help="Override the GitHub asset URL for a test feed")
parser.add_argument("--sign-update", required=True, type=Path, help="Sparkle signing tool")
parser.add_argument("--account", default="PicSkim", help="Signing key account in the login Keychain")
args = parser.parse_args()


def app_info(bundle):
    with (bundle / "Contents/Info.plist").open("rb") as plist:
        return plistlib.load(plist)


def archive_info(archive):
    if archive.suffix.lower() == ".zip":
        with zipfile.ZipFile(archive) as package:
            plists = [
                name for name in package.namelist()
                if Path(name).parts[-3:] == ("PicSkim.app", "Contents", "Info.plist")
                and not name.startswith("__MACOSX/")
            ]
            if len(plists) != 1:
                raise ValueError("Expected exactly one PicSkim.app in the ZIP")
            return plistlib.loads(package.read(plists[0]))
    if archive.suffix.lower() == ".dmg":
        with tempfile.TemporaryDirectory(prefix="picskim-appcast-") as mountpoint:
            subprocess.run(
                ["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint",
                 mountpoint, str(archive.resolve())],
                check=True, stdout=subprocess.DEVNULL,
            )
            try:
                return app_info(Path(mountpoint) / "PicSkim.app")
            finally:
                subprocess.run(
                    ["/usr/bin/hdiutil", "detach", mountpoint], check=True, stdout=subprocess.DEVNULL,
                )
    raise ValueError("Expected a DMG or ZIP release archive")


keys = ("CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion", "CFBundleIdentifier")
try:
    info = app_info(args.app)
    packaged = archive_info(args.archive)
    for key in keys:
        if not isinstance(info.get(key), str) or not info[key]:
            raise ValueError(f"Verified app is missing {key}")
        if packaged.get(key) != info[key]:
            raise ValueError(f"Archive {key} is {packaged.get(key)!r}; expected {info[key]!r}")
except (OSError, ValueError, subprocess.CalledProcessError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
    parser.error(str(error))
version, build, minimum, _ = (info[key] for key in keys)
if args.output.suffix != ".xml":
    parser.error("The appcast filename must end in .xml")

sign = [str(args.sign_update.resolve()), "--account", args.account]
signature = subprocess.check_output([*sign, "-p", str(args.archive)], text=True).strip()
if len(base64.b64decode(signature, validate=True)) != 64:
    raise RuntimeError("Expected an Ed25519 update signature")

release = f"{REPO}/releases/tag/v{version}"
archive_url = args.archive_url or f"{REPO}/releases/download/v{version}/{args.archive.name}"
rss = ET.Element("rss", version="2.0")
channel = ET.SubElement(rss, "channel")
ET.SubElement(channel, "title").text = "影见 PicSkim Mac 更新"
ET.SubElement(channel, "link").text = REPO
ET.SubElement(channel, "description").text = "影见 PicSkim 的 GitHub Mac 预览版本"
item = ET.SubElement(channel, "item")
ET.SubElement(item, "title").text = f"影见 PicSkim {version}"
ET.SubElement(item, "link").text = release
ET.SubElement(item, f"{{{SPARKLE}}}version").text = build
ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = minimum
ET.SubElement(item, "pubDate").text = formatdate(usegmt=True)
lines = (line.strip().removeprefix("- ") for line in args.notes.read_text().splitlines() if line.strip())
ET.SubElement(item, "description").text = "".join(f"<p>{escape(line)}</p>" for line in lines)
ET.SubElement(item, "enclosure", {
    "url": archive_url,
    "type": "application/octet-stream",
    "length": str(args.archive.stat().st_size),
    f"{{{SPARKLE}}}edSignature": signature,
})
ET.indent(rss)
ET.ElementTree(rss).write(args.output, encoding="utf-8", xml_declaration=True)
subprocess.run([*sign, str(args.output)], check=True)
subprocess.run([*sign, "--verify", str(args.output)], check=True)
subprocess.run([*sign, "--verify", str(args.archive), signature], check=True)
