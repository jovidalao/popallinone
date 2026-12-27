"""Build one Windows architecture, self-contained, without publishing it."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import struct
import subprocess
import tempfile
import urllib.request
import xml.etree.ElementTree as ET
import zipfile

root = Path(__file__).resolve().parents[1]
project = root / "src/PopAllInOne.App"
artifacts = root / "artifacts"
os.chdir(root)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("arch", choices=["x64", "arm64"])
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--preview-build", type=int, help="Override the local Git commit count when testing upgrades.")
mode.add_argument("--release", action="store_true", help="Use the stable changelog version and enable the installed app's update feed.")
args = parser.parse_args()
rid = "win-" + args.arch
version = re.search(r"^## (\d+\.\d+\.\d+)", (root.parent / "CHANGELOG.md").read_text(encoding="utf8"), re.M)[1]
if not args.release:
    build = args.preview_build if args.preview_build is not None else int(subprocess.check_output(["git", "rev-list", "--count", "HEAD"], text=True))
    if build < 1:
        parser.error("Preview build numbers start at 1")
    version += f"-preview.{build}"
paio = artifacts / ("paio-" + args.arch) / "paio.exe"
if not paio.is_file():
    paio = artifacts / "paio/paio.exe"


def verify_arch(file):
    with file.open("rb") as stream:
        stream.seek(60)
        stream.seek(struct.unpack("<I", stream.read(4))[0])
        signature, machine = struct.unpack("<4sH", stream.read(6))
        if signature != b"PE\0\0" or machine != {"x64": 0x8664, "arm64": 0xaa64}[args.arch]:
            raise SystemExit(f"Wrong architecture for {rid}: {file}")


# A new Windows lacks the Visual C++ runtime that paio.exe and onnxruntime.dll need, and GitHub's machines have it.
# Microsoft's own package for app-local use. Keep it at least as new as the Visual Studio that builds either of them.
CRT = "https://download.visualstudio.microsoft.com/download/pr/445e601d-e571-4267-8470-4d36c88c1105/{0}/Microsoft.VC.14.53.CRT.Redist.{1}.base.vsix"
CRT_HASH = {"x64": "c8e576595e76c04bbba7ebe3e37a8312ae16ec1280c368a8c0df650ed110366a",
            "arm64": "68ee0625526cc10fd84e6839a4cc321f703ced7a830d54083d4385a6ac6f7bd0"}[args.arch]


def add_runtime(folder):
    """Put every Visual C++ runtime file that a program in the folder names next to it, or stop."""
    vsix = artifacts / "vcruntime" / (CRT_HASH + ".vsix")
    if not vsix.is_file():
        vsix.parent.mkdir(parents=True, exist_ok=True)
        partial = vsix.with_suffix(".part")
        urllib.request.urlretrieve(CRT.format(CRT_HASH, {"x64": "X64", "arm64": "ARM64"}[args.arch]), partial)
        partial.replace(vsix)
    if hashlib.sha256(vsix.read_bytes()).hexdigest() != CRT_HASH:
        raise SystemExit(f"Wrong checksum, delete it and try again: {vsix}")
    with zipfile.ZipFile(vsix) as archive:
        files = {Path(name).name.lower(): name for name in archive.namelist() if f"/{args.arch}/Microsoft.VC145.CRT/" in name}
        while True:  # the runtime files need each other
            present = {file.name.lower() for file in folder.iterdir()}
            needed = {name.decode().lower() for file in folder.iterdir() if file.suffix.lower() in {".dll", ".exe"}
                      for name in re.findall(rb"(?i)\b(?:msvcp|vcruntime|concrt|vccorlib|vcomp)140\w*\.dll", file.read_bytes())} - present
            if not needed:
                return
            for name in sorted(needed):
                if name not in files:
                    raise SystemExit("A program needs a runtime file that is not in the package: " + name)
                (folder / name).write_bytes(archive.read(files[name]))
                verify_arch(folder / name)


def run(*cmd):
    subprocess.run(cmd, check=True)


if not paio.is_file():
    raise SystemExit("Build the matching Swift paio.exe first. See DEVELOPMENT.md, section 6.")
verify_arch(paio)
tool_version = ET.parse(project / "PopAllInOne.App.csproj").find(".//PackageReference[@Include='Velopack']").attrib["Version"]
tools = artifacts / "tools" / tool_version
vpk = tools / ("vpk.exe" if os.name == "nt" else "vpk")
if not vpk.exists():
    run("dotnet", "tool", "install", "vpk", "--version", tool_version, "--tool-path", tools)

folder = artifacts / "publish" / rid
destination = artifacts / "packages" / rid / version
if args.release and destination.exists():
    raise SystemExit("Refusing to overwrite a stable package: " + str(destination))
if folder.exists():
    shutil.rmtree(folder)
run("dotnet", "publish", project, "-m:1", "-c", "Release", "-r", rid, "--self-contained", "true", "-o", folder,
    "-p:NuGetLockFilePath=obj/pack.lock.json", "-p:DebugType=None", "-p:DebugSymbols=false", "-p:Version=" + version)
shutil.copy2(paio, folder / "paio.exe")
add_runtime(folder)
for file in ["PopAllInOne.exe", "popagent.exe", "paio.exe", "onnxruntime.dll", "WebView2Loader.dll", "coreclr.dll"]:
    verify_arch(folder / file)
for file in ["PopAllInOne.dll", "popagent.dll", "Plugin.ico", "models/det.onnx", "models/rec.onnx",
             "PopAllInOne.runtimeconfig.json", "popagent.runtimeconfig.json"]:
    if not (folder / file).is_file():
        raise SystemExit("Missing " + file)
for name in ["LICENSE", "THIRD_PARTY_NOTICES.md"]:
    shutil.copy2(root.parent / name, folder)
for path in ["macos/Vendor/kubai-icons-swift/LICENSE", "macos/Sources/PopAllInOneCore/Services/Defuddle/LICENSE",
             "macos/Sources/PopAllInOneCore/WordmarkFonts/Caveat-OFL.txt", "macos/Sources/PopAllInOneCore/WordmarkFonts/PlusJakartaSans-OFL.txt"]:
    origin = root.parent / path
    shutil.copy2(origin, folder / (origin.parent.name + "-" + origin.name))
# Preserve upstream terms and copyright notices in both the installed and portable copies.
licenses = folder / "licenses"
shutil.copytree(root / "licenses", licenses)
packages = json.loads((project / "obj/project.assets.json").read_text(encoding="utf-8-sig"))["packageFolders"]
libraries = json.loads((folder / "PopAllInOne.deps.json").read_text(encoding="utf-8-sig"))["libraries"]
for library in libraries:
    package = library.removeprefix("runtimepack.")
    for cache in packages:
        directory = Path(cache) / package.lower()
        if not directory.is_dir():
            continue
        for source in directory.iterdir():
            if source.name.lower() in {"license", "license.txt", "notice.txt", "third-party-notices.txt", "thirdpartynotices.txt"}:
                shutil.copy2(source, licenses / (package.split("/")[0] + "-" + source.name))
        break
for required in ["Microsoft.Web.WebView2-LICENSE.txt", "Microsoft.ML.OnnxRuntime-LICENSE", "Apache-2.0.txt"]:
    if not (licenses / required).is_file():
        raise SystemExit("Missing license: " + required)
# Build in an empty release directory. A failed repack leaves a previous preview intact.
destination.parent.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=destination.parent) as stage:
    out = Path(stage)
    run(vpk, *([] if platform.system() == "Windows" else ["[win]"]), "pack", "--packId", "PopAllInOne.Windows",
        "--packTitle", "PopAllInOne", "--packAuthors", "PopAllInOne", "--packVersion", version, "--packDir", folder,
        "--mainExe", "PopAllInOne.exe", "--runtime", rid, "--channel", rid, "--icon", project / "Assets/App.ico",
        "--outputDir", out, "--shortcuts", "StartMenuRoot", "--delta", "None")
    for glob in ("*Setup.exe", "*Portable.zip", "*-full.nupkg", "releases." + rid + ".json"):
        if not list(out.glob(glob)):
            raise SystemExit("Missing output: " + glob)
    with zipfile.ZipFile(next(out.glob("*Portable.zip"))) as portable:
        if portable.testzip() is not None:
            raise SystemExit("Damaged portable archive")
        for item in ["PopAllInOne.exe", "popagent.exe", "paio.exe", "msvcp140.dll", "vcruntime140.dll", "models/det.onnx", "models/rec.onnx"]:
            if not any(f.endswith("/" + item) or f == item for f in portable.namelist()):
                raise SystemExit("Portable archive lacks " + item)
    feed = json.loads((out / ("releases." + rid + ".json")).read_text(encoding="utf-8-sig"))
    full = next(item for item in feed["Assets"] if item["Version"] == version and item["Type"] == "Full")
    if full["PackageId"] != "PopAllInOne.Windows" or full["FileName"] != next(out.glob("*-full.nupkg")).name:
        raise SystemExit("Wrong release feed for " + rid)
    with (out / "SHA256SUMS").open("w", encoding="ascii", newline="\n") as sums:
        for file in sorted(out.iterdir()):
            if file.is_file() and file.name != "SHA256SUMS":
                with file.open("rb") as stream:
                    digest = hashlib.sha256()
                    for block in iter(lambda: stream.read(1024 * 1024), b""):
                        digest.update(block)
                    if file.name == full["FileName"] and digest.hexdigest() != full["SHA256"].lower():
                        raise SystemExit("Release feed checksum mismatch")
                    print(digest.hexdigest(), "  ", file.name, sep="", file=sums)
    destination.mkdir(exist_ok=True)
    for path in sorted(out.iterdir(), key=lambda f: f.name == "SHA256SUMS"):
        path.replace(destination / path.name)
print(destination)
