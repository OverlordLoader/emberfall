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
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / ".ai/tmp/retention-verification"

# Every named capture the acceptance suite must produce. Portrait frames
# do not count as visual proof for this landscape-first game.
CAPTURE_NAMES = ["city-side-panel", "queues", "troops-counter-from-queues",
                 "research-from-queues", "commander-detail",
                 "commander-detail-after-actions", "march-composer",
                 "wilds-after-march", "troops-train"]


def png_size(path):
    with open(path, "rb") as f:
        header = f.read(33)
    if len(header) < 33 or header[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError(f"{path} is not a PNG")
    width, height = struct.unpack(">II", header[16:24])
    return width, height


def check_landscape(evidence):
    manifest = evidence / "retention-screenshots" / "manifest.json"
    data = json.loads(manifest.read_text())
    found = {}
    for group in data:
        for att in group.get("attachments", []):
            # xcresulttool names captures "<name>_0_<UUID>.png".
            human = att.get("suggestedHumanReadableName", "")
            for name in CAPTURE_NAMES:
                if human.startswith(f"{name}_0_") and human.endswith(".png"):
                    found[name] = evidence / "retention-screenshots" / att["exportedFileName"]
    missing = [n for n in CAPTURE_NAMES if n not in found]
    if missing:
        raise RuntimeError(f"landscape check: missing captures: {missing}")
    for name, path in found.items():
        width, height = png_size(path)
        if height > width:
            raise RuntimeError(
                f"landscape check: {name} is portrait ({width}x{height}); "
                "portrait screenshots do not count as visual proof")
        print(f"landscape check: {name} {width}x{height} OK")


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
        with (evidence / "retention-test.log").open("w", encoding="utf-8") as log:
            result = subprocess.run([
                "xcodebuild", "test", "-project", str(project), "-scheme", "Review",
                "-destination", f"platform=iOS Simulator,id={device_id}",
                "-derivedDataPath", str(OUTPUT / "build"), "-jobs", "2",
                "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO",
                "-resultBundlePath", str(evidence / "RetentionAcceptance.xcresult"),
            ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=700)
            subprocess.run([
                "xcrun", "xcresulttool", "export", "attachments",
                "--path", str(evidence / "RetentionAcceptance.xcresult"),
                "--output-path", str(evidence / "retention-screenshots"),
            ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=60)
            if result.returncode == 0:
                check_landscape(evidence)
            result.check_returncode()
    finally:
        if booted_here:
            subprocess.run(["xcrun", "simctl", "shutdown", device_id], check=False, capture_output=True)


if __name__ == "__main__":
    main()
