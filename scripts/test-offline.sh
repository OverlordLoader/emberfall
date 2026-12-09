#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=".ai/tmp/offline-tests"
mkdir -p "$out"
cp Emberfall/Config/offline_config.json "$out/offline_config.json"
cp Emberfall/Theme/Themes/emberfall.json "$out/emberfall.json"
xcrun swiftc -parse-as-library -framework SwiftUI \
  Emberfall/Net/Models.swift Emberfall/Theme/ThemePack.swift \
  Emberfall/Game/RetentionSystems.swift \
  Emberfall/Net/LocalSim.swift Tests/OfflineSimulationTests.swift \
  -o "$out/OfflineSimulationTests"
"$out/OfflineSimulationTests" | tee "$out/results.txt"
