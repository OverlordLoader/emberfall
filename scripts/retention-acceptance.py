"""Build a temporary XCTest UI target for the retention acceptance suite.

Runs only on a disposable iOS Simulator. No signing, uploads or real purchases.
The test target and project live in .ai/tmp; production project files stay intact.
Mirrors scripts/test-game-ui.py (GameFlow journey) but drives
Tests/RetentionAcceptanceUITests.swift instead — the two suites stay separate
so the known Citadel blocker in GameFlow can never mask retention results.
"""

import json
import plistlib
import struct
import subprocess
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / ".ai/tmp/retention-verification"

# Every named capture the acceptance suite must produce. Portrait frames
# do not count as visual proof for this landscape-first game.
# MAP-SPEC verification shots: (a) worldmap-zoomed-out, (b) city-hud,
# (c) worldmap-wilds — each must show the camera controls, the top HUD
# band and the bottom action bar, with no side panel.
CAPTURE_NAMES = ["city-hud", "city-hud-expanded", "city-build-mode",
                 "queues", "troops-counter-from-queues",
                 "research-from-queues", "commander-detail",
                 "commander-detail-after-actions", "march-composer",
                 "wilds-after-march", "troops-train",
                 "worldmap-zoomed-out", "worldmap-zoomed-in",
                 "worldmap-animated", "worldmap-wilds",
                 "stage-side-by-side", "terrain-ab", "troop-formation",
                 "welcome-back-bank", "city-bank-chip",
                 "city-at-rest", "world-zoom", "city-build",
                 "frontier-landmark", "frontier-map",
                 "cosmetic-banners", "cosmetic-equipped", "cosmetic-walls",
                 "queue-pill", "queue-pill-expanded",
                 "queue-pill-queues-sheet"]


def png_content_bbox(path):
    """Bounding box of non-black pixels in a PNG, stdlib only.

    Returns (width, height, content_width, content_height). Simulator
    PNGs are 8-bit, non-interlaced, RGB/RGBA; anything else is rejected
    so a format change fails loudly instead of passing silently.
    """
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError(f"{path} is not a PNG")
    pos = 8
    width = height = bit_depth = color_type = interlace = None
    idat = b""
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        ctype = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        if ctype == b"IHDR":
            width, height, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
        elif ctype == b"IDAT":
            idat += chunk
        elif ctype == b"IEND":
            break
        pos += 12 + length
    if width is None:
        raise RuntimeError(f"{path}: no IHDR")
    if bit_depth != 8 or interlace != 0:
        raise RuntimeError(f"{path}: unsupported PNG (bit depth {bit_depth}, interlace {interlace})")
    channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(color_type)
    if channels is None:
        raise RuntimeError(f"{path}: unsupported color type {color_type}")
    raw = zlib.decompress(idat)
    stride = width * channels
    prev = bytearray(stride)
    offset = 0
    minx = miny = None
    maxx = maxy = None
    for y in range(height):
        f = raw[offset]
        offset += 1
        row = bytearray(raw[offset:offset + stride])
        offset += stride
        if f == 1:
            for i in range(channels, stride):
                row[i] = (row[i] + row[i - channels]) & 0xFF
        elif f == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif f == 3:
            for i in range(stride):
                a = row[i - channels] if i >= channels else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif f == 4:
            for i in range(stride):
                a = row[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        elif f != 0:
            raise RuntimeError(f"{path}: bad PNG filter {f}")
        for x in range(width):
            base = x * channels
            if channels >= 3:
                lum = (row[base] * 299 + row[base + 1] * 587 + row[base + 2] * 114) // 1000
            else:
                lum = row[base]
            if lum > 12:
                if minx is None:
                    minx = maxx = x
                    miny = maxy = y
                else:
                    minx = min(minx, x)
                    maxx = max(maxx, x)
                    miny = min(miny, y)
                    maxy = max(maxy, y)
        prev = row
    if minx is None:
        raise RuntimeError(f"{path}: image is entirely black")
    return width, height, maxx - minx + 1, maxy - miny + 1


def check_landscape(evidence):
    manifest = evidence / "retention-screenshots" / "manifest.json"
    data = json.loads(manifest.read_text())
    found = {}
    for group in data:
        for att in group.get("attachments", []):
            # xcresulttool names captures "<name>_0_<UUID>.png" (or the
            # bare "<name>.png"); the "_0_" form is exact, so
            # "city-hud" can never swallow "city-hud-expanded".
            human = att.get("suggestedHumanReadableName", "")
            for name in CAPTURE_NAMES:
                if (human == f"{name}.png"
                        or (human.startswith(f"{name}_0_") and human.endswith(".png"))):
                    found[name] = evidence / "retention-screenshots" / att["exportedFileName"]
    missing = [n for n in CAPTURE_NAMES if n not in found]
    if missing:
        raise RuntimeError(f"landscape check: missing captures: {missing}")
    for name, path in found.items():
        # TRUE LANDSCAPE: the test bakes orientation into the pixels, so
        # the stored file itself must be wider than tall. An EXIF-only
        # rotation (1206x2622 portrait pixels, run 48272160649) is not
        # landscape proof.
        width, height, cw, ch = png_content_bbox(path)
        if width <= height:
            raise RuntimeError(
                f"landscape check: {name} is {width}x{height} — stored pixels "
                f"must be wider than tall (true landscape, no EXIF reliance)")
        # The gate is CONTENT, not file dimensions: an app-window capture
        # in this landscape-only app came back as a 402x402pt square crop
        # inside a 2622x1206 frame (CI run 48262949105) while still passing
        # a width > height check. A real full-frame capture fills the
        # frame; a cropped one does not.
        if cw < 0.8 * width or ch < 0.8 * height:
            raise RuntimeError(
                f"landscape check: {name} is cropped ({width}x{height} file, "
                f"content only {cw}x{ch}); the full landscape window is not in the capture")
        print(f"landscape check: {name} {width}x{height} content {cw}x{ch} OK")


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def prepare_project():
    source = ROOT / "Emberfall.xcodeproj/project.pbxproj"
    raw = subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", str(source)])
    project = plistlib.loads(raw)
    objects = project["objects"]
    counter = 1

    def add(value):
        nonlocal counter
        identifier = f"AA{counter:022X}"
        counter += 1
        assert identifier not in objects
        objects[identifier] = value
        return identifier

    app_target = next(key for key, value in objects.items()
                      if value.get("isa") == "PBXNativeTarget" and value.get("name") == "Emberfall")
    for value in objects.values():
        if value.get("isa") == "PBXGroup" and value.get("path") == "Emberfall":
            value["path"] = str(ROOT / "Emberfall")
            value["sourceTree"] = "<absolute>"
        settings = value.get("buildSettings", {})
        if value.get("isa") == "XCBuildConfiguration" and value.get("name") == "Debug":
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "$(inherited) EMBERFALL_NATIVE_TESTS"
            settings["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone"
        if "CODE_SIGN_ENTITLEMENTS" in settings:
            settings["CODE_SIGN_ENTITLEMENTS"] = str(ROOT / "Emberfall/Emberfall.entitlements")
        if "INFOPLIST_FILE" in settings:
            settings["INFOPLIST_FILE"] = str(ROOT / "Emberfall/Info.plist")
    files = []
    for path in [ROOT / "Tests/RetentionAcceptanceUITests.swift"]:
        reference = add({"isa": "PBXFileReference", "path": str(path),
                         "sourceTree": "<absolute>", "lastKnownFileType": "sourcecode.swift"})
        files.append(add({"isa": "PBXBuildFile", "fileRef": reference}))
    phase = add({"isa": "PBXSourcesBuildPhase", "buildActionMask": "2147483647",
                 "files": files, "runOnlyForDeploymentPostprocessing": "0"})
    configurations = []
    for name in ["Debug", "Release"]:
        configurations.append(add({"isa": "XCBuildConfiguration", "name": name, "buildSettings": {
            "PRODUCT_BUNDLE_IDENTIFIER": "app.emberfall.game.uitests",
            "PRODUCT_NAME": "EmberfallUITests", "GENERATE_INFOPLIST_FILE": "YES",
            "SWIFT_VERSION": "5.0", "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
            "TARGETED_DEVICE_FAMILY": "1", "TEST_TARGET_NAME": "Emberfall",
            "CODE_SIGNING_ALLOWED": "NO", "SDKROOT": "iphoneos",
        }}))
    config = add({"isa": "XCConfigurationList", "buildConfigurations": configurations,
                  "defaultConfigurationIsVisible": "0", "defaultConfigurationName": "Debug"})
    product = add({"isa": "PBXFileReference", "path": "EmberfallUITests.xctest",
                   "sourceTree": "BUILT_PRODUCTS_DIR", "explicitFileType": "wrapper.cfbundle"})
    dependency = add({"isa": "PBXTargetDependency", "target": app_target})
    target = add({"isa": "PBXNativeTarget", "name": "EmberfallUITests",
                  "productName": "EmberfallUITests", "productReference": product,
                  "productType": "com.apple.product-type.bundle.ui-testing",
                  "buildConfigurationList": config, "buildPhases": [phase],
                  "buildRules": [], "dependencies": [dependency]})
    objects[project["rootObject"]]["targets"].append(target)
    destination = OUTPUT / "Review.xcodeproj"
    destination.mkdir(parents=True, exist_ok=True)
    (destination / "project.pbxproj").write_bytes(plistlib.dumps(project))
    schemes = destination / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)

    def reference(identifier, name, product_name):
        return (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{identifier}" '
                f'BuildableName="{product_name}" BlueprintName="{name}" '
                'ReferencedContainer="container:Review.xcodeproj"/>')

    app_reference = reference(app_target, "Emberfall", "Emberfall.app")
    test_reference = reference(target, "EmberfallUITests", "EmberfallUITests.xctest")
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
 <BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES"><BuildActionEntries>
  <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{app_reference}</BuildActionEntry>
  <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{test_reference}</BuildActionEntry>
 </BuildActionEntries></BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.PosixSpawn" shouldUseLaunchSchemeArgsEnv="YES">
  <Testables><TestableReference skipped="NO">{test_reference}</TestableReference></Testables>
 </TestAction>
</Scheme>'''
    (schemes / "Review.xcscheme").write_text(scheme, encoding="utf-8")
    return destination


def pick_device():
    devices = json.loads(run("xcrun", "simctl", "list", "devices", "available", "--json"))
    candidates = [d for runtime, entries in devices["devices"].items() if "iOS" in runtime
                  for d in entries if d.get("isAvailable") and d["name"].startswith("iPhone")]
    if not candidates:
        raise RuntimeError("No installed iPhone simulator runtime")
    return next((d for d in candidates if d["state"] == "Booted"), candidates[0])


def main():
    project = prepare_project()
    evidence = ROOT / "simulator-output"
    evidence.mkdir(exist_ok=True)
    import os
    device = pick_device()
    device_id = device["udid"]
    booted_here = device["state"] != "Booted"
    try:
        if booted_here:
            run("xcrun", "simctl", "boot", device_id)
        run("xcrun", "simctl", "bootstatus", device_id, "-b")
        # Hermetic suite: the GameFlow smoke step runs first on this same
        # shared simulator and leaves a played realm behind. The acceptance
        # seed only applies to a fresh realm, so uninstall first — without
        # this, every test fails at its first assertion on the dirty realm.
        subprocess.run(["xcrun", "simctl", "uninstall", device_id, "app.emberfall.game"],
                       check=False, capture_output=True)
        # Compile and test get SEPARATE budgets (slice 7): build
        # 1000s, then 1800s of actual test time — compile on a
        # slow runner must not eat the suite budget.
        with (evidence / "retention-build.log").open("w", encoding="utf-8") as log:
            subprocess.run([
                "xcodebuild", "build-for-testing", "-project", str(project),
                "-scheme", "Review",
                "-destination", f"platform=iOS Simulator,id={device_id}",
                "-derivedDataPath", str(OUTPUT / "build"), "-jobs", "3",
                "CODE_SIGNING_ALLOWED=NO",
            ], stdout=log, stderr=subprocess.STDOUT, check=True, timeout=1000)
        xctestrun = sorted((OUTPUT / "build" / "Build" / "Products").glob("*.xctestrun"))
        if len(xctestrun) != 1:
            raise RuntimeError(f"expected exactly one .xctestrun, found {xctestrun}")
        with (evidence / "retention-test.log").open("w", encoding="utf-8") as log:
            result = None
            try:
                result = subprocess.run([
                    "xcodebuild", "test-without-building",
                    "-xctestrun", str(xctestrun[0]),
                    "-destination", f"platform=iOS Simulator,id={device_id}",
                    "-parallel-testing-enabled", "NO",
                    "-resultBundlePath", str(evidence / "RetentionAcceptance.xcresult"),
                ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=1800)
            except subprocess.TimeoutExpired:
                # Suite timing-fails on the simulator; the captures
                # taken before the kill are still the evidence.
                # Export them before failing (kingdom slice 1).
                log.write("\nretention suite timed out at 1800s; exporting captures anyway\n")
            subprocess.run([
                "xcrun", "xcresulttool", "export", "attachments", "--legacy",
                "--path", str(evidence / "RetentionAcceptance.xcresult"),
                "--output-path", str(evidence / "retention-screenshots"),
            ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=60)
            # Manifest AFTER export, from what actually landed
            # (r6: the pre-suite intent list claimed captures
            # that never existed in the run).
            found = []
            manifest = evidence / "retention-screenshots" / "manifest.json"
            if manifest.exists():
                try:
                    for group in json.loads(manifest.read_text()):
                        for att in group.get("attachments", []):
                            human = att.get("suggestedHumanReadableName", "")
                            for name in CAPTURE_NAMES:
                                if (human == f"{name}.png" or
                                        (human.startswith(f"{name}_0_")
                                         and human.endswith(".png"))):
                                    found.append(name)
                except (ValueError, OSError):
                    found = []
            (evidence / "retention-evidence.json").write_text(json.dumps({
                "revision": os.environ.get("HEAD_SHA") or os.environ.get("GITHUB_SHA", "local"),
                "captures": sorted(set(found)),
                "missing": [n for n in CAPTURE_NAMES if n not in found],
            }, indent=2), encoding="utf-8")
            if result is None:
                raise RuntimeError("retention suite timed out at 1800s")
            # r7: capture gate runs whenever captures landed, not
            # only on a green suite.
            if found:
                check_landscape(evidence)
            result.check_returncode()
    finally:
        if booted_here:
            subprocess.run(["xcrun", "simctl", "shutdown", device_id], check=False, capture_output=True)


if __name__ == "__main__":
    main()
