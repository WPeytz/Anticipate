#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=".build-benchmark/Anticipate Real App Benchmark.app"
mkdir -p "$app/Contents/MacOS"
xcrun swiftc -swift-version 5 -parse-as-library -O -D AX_RESEARCH_BUILD \
  Anticipate/AccessibilityPlan.swift Anticipate/AccessibilityWorker.swift \
  Anticipate/AccessibilityCoordinator.swift Anticipate/AnticipateStorage.swift \
  benchmarks/AXRealAppsBenchmark.swift -o "$app/Contents/MacOS/AXRealBenchmark"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AXRealBenchmark</string>
<key>CFBundleIdentifier</key><string>com.example.AnticipateRealAppBenchmark</string>
<key>CFBundleName</key><string>Anticipate Real App Benchmark</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSAppleEventsUsageDescription</key><string>Verify only the generated TextEdit document and generated local Safari page; discard the TextEdit document after the task.</string>
</dict></plist>
PLIST
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built separately permissioned real-app benchmark runner."
