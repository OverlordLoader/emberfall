"""Build a temporary XCTest UI target around the unchanged app project.

Runs only on a disposable iOS Simulator. No signing, uploads or real purchases.
The test target and project live in .ai/tmp; production project files stay intact.
"""

import argparse
import json
import os
import plistlib
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / ".ai/tmp/ui-verification"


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
    for path in [ROOT / "Tests/GameFlowUITests.swift"]:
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
    devices = json.loads(subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "available", "--json"], text=True))
    candidates = [d for runtime, entries in devices["devices"].items() if "iOS" in runtime
                  for d in entries if d.get("isAvailable") and d["name"].startswith("iPhone")]
    if not candidates:
        raise RuntimeError("No installed iPhone simulator runtime")
    return next((d for d in candidates if d["state"] == "Booted"), candidates[0])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", required=False, default=None,
                        help="simulator UDID; omitted = pick/boot our own (own CI job)")
    args = parser.parse_args()
    project = prepare_project()
    evidence = ROOT / "simulator-output"
    evidence.mkdir(exist_ok=True)
    device_id = args.device
    booted_here = False
    if device_id is None:
        device = pick_device()
        device_id = device["udid"]
        booted_here = device["state"] != "Booted"
        if booted_here:
            subprocess.check_call(["xcrun", "simctl", "boot", device_id])
        subprocess.check_call(["xcrun", "simctl", "bootstatus", device_id, "-b"])
        # Fresh realm: GameFlow asserts first-run state.
        subprocess.run(["xcrun", "simctl", "uninstall", device_id, "app.emberfall.game"],
                       check=False, capture_output=True)
    try:
        # Compile and test get SEPARATE budgets (slice 7): the old
        # single 700s xcodebuild test timeout was eaten by compile
        # on slow runners, so the journey never ran. Build first
        # (1000s), then test-without-building (700s of test time).
        with (evidence / "ui-build.log").open("w", encoding="utf-8") as log:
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
        with (evidence / "ui-test.log").open("w", encoding="utf-8") as log:
            result = None
            try:
                result = subprocess.run([
                    "xcodebuild", "test-without-building",
                    "-xctestrun", str(xctestrun[0]),
                    "-destination", f"platform=iOS Simulator,id={device_id}",
                    "-parallel-testing-enabled", "NO",
                    "-resultBundlePath", str(evidence / "GameFlow.xcresult"),
                ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=700)
            except subprocess.TimeoutExpired:
                log.write("\nGameFlow timed out at 700s; exporting captures anyway\n")
            subprocess.run([
                "xcrun", "xcresulttool", "export", "attachments", "--legacy",
                "--path", str(evidence / "GameFlow.xcresult"),
                "--output-path", str(evidence / "ui-screenshots"),
            ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=60)
            (evidence / "gameflow-evidence.json").write_text(json.dumps({
                "revision": os.environ.get("HEAD_SHA") or os.environ.get("GITHUB_SHA", "local"),
                "timed_out": result is None,
                "returncode": None if result is None else result.returncode,
            }, indent=2), encoding="utf-8")
            if result is None:
                raise RuntimeError("GameFlow suite timed out at 700s")
            result.check_returncode()
    finally:
        if booted_here:
            subprocess.run(["xcrun", "simctl", "shutdown", device_id],
                           check=False, capture_output=True)


if __name__ == "__main__":
    main()
