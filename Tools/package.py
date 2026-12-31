#!/usr/bin/env python3
"""Verify the Mac build and archive public source files only. Never sign or upload."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import os
import plistlib
import re
import subprocess
import tempfile

base = Path(__file__).resolve().parents[1]
dist = base / "dist"
dest = dist / "须臾-完整工程.zip"
mac_zip = dist / "须臾-Mac.zip"
guide = dist / "须臾使用指南.html"
app = dist / "须臾.app"
assets = app / "Contents/Resources"


def public_sources():
    # Keep personal profiles, local overrides, signed shortcuts and QA data out.
    names = {
        ".gitignore", "Package.swift", "README.md", "README.en.md", "LICENSE",
        "安装到iPhone.command", "Xuyu.xcodeproj/project.pbxproj",
        "Xuyu.xcodeproj/xcshareddata/xcschemes/Xuyu.xcscheme",
        "Docs/Guide.html", "Docs/Development.md", "Docs/icon.png",
        "Config/Mac-Info.plist", "Config/Phone-Info.plist", "Config/Widget-Info.plist",
        "Config/PrivacyInfo.xcprivacy", "Config/Signing.xcconfig",
        "Config/Signing.local.xcconfig.example",
        "Assets/Assets.xcassets/Contents.json",
        "Assets/Assets.xcassets/AppIcon.appiconset/Contents.json",
        "Assets/Assets.xcassets/AppIcon.appiconset/Xuyu.png",
    }
    for pattern in ("Sources/**/*.swift", "Tests/**/*.swift", "Tools/*.swift", "Tools/*.py", "Tools/*.sh"):
        names.update(p.relative_to(base).as_posix() for p in base.glob(pattern))
    html = (base / "Docs/Guide.html").read_text()
    names.update("Docs/" + image for image in re.findall(r'src="(Images/[\w-]+\.png)"', html))
    return sorted(names)


def check_project(names):
    config = (base / "Config/Signing.xcconfig").read_text()
    assert not re.search(r"(?m)^\s*DEVELOPMENT_TEAM\s*=", config)
    assert re.search(r"(?m)^XUYU_BUNDLE = org\.example\.Xuyu$", config)
    project = plistlib.loads((base / "Xuyu.xcodeproj/project.pbxproj").read_bytes())
    objects = project["objects"].values()
    for obj in objects:
        settings = obj.get("buildSettings", {})
        assert not settings.get("DEVELOPMENT_TEAM") and not settings.get("PROVISIONING_PROFILE_SPECIFIER")
    references = {e.get("path") for e in objects if e["isa"] == "PBXFileReference"}
    for name in names:
        path = base / name
        assert path.is_file() and path.resolve() == path, name
        if name.startswith("Sources/") and not name.startswith("Sources/Mac/"):
            assert name in references, name
        if path.suffix != ".png":
            assert "/" + "Users/" not in path.read_text(), name
        if path.suffix == ".md":
            links = re.findall(r'(?:\]\(|(?:href|src)=")([^")]+)', path.read_text())
            for link in links:
                if link.startswith(("https://", "#")):
                    continue
                local = (path.parent / link.split("#")[0]).resolve()
                relative = local.relative_to(base).as_posix()
                assert relative in names or any(n.startswith(relative + "/") for n in names), link


def verify_mac():
    assert (assets / "Guide.html").read_bytes() == guide.read_bytes()
    assert (assets / "LICENSE").read_bytes() == (base / "LICENSE").read_bytes()
    with tempfile.TemporaryDirectory(prefix="Xuyu-package-") as folder:
        subprocess.run(["ditto", "-x", "-k", mac_zip, folder], check=True)
        extracted = Path(folder) / app.name
        subprocess.run(["codesign", "--verify", "--strict", "--deep", extracted], check=True)
        for item in app.rglob("*"):
            if item.is_file():
                assert not item.is_symlink()
                assert item.read_bytes() == (extracted / item.relative_to(app)).read_bytes()


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run checks without Python optimization.")
    files = public_sources()
    check_project(files)
    verify_mac()
    with ZipFile(dest, "w", ZIP_DEFLATED, compresslevel=8) as archive:
        for name in files:
            archive.write(base / name, "Xuyu/" + name)
    with ZipFile(dest) as archive:
        assert archive.testzip() is None
        for name in files:
            entry = "Xuyu/" + name
            assert archive.read(entry) == (base / name).read_bytes()
            if name.endswith((".command", ".sh")):
                assert os.access(base / name, os.X_OK) and (archive.getinfo(entry).external_attr >> 16) & 0o111
    checks = [mac_zip, dest, guide]
    (dist / "SHA256SUMS.txt").write_text("".join(
        sha256(item.read_bytes()).hexdigest() + "  " + item.name + "\n" for item in checks
    ))
    print(f"Verified {len(files)} public source files, Mac app and offline guide.")
