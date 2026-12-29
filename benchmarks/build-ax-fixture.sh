#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=".build-benchmark/AX Benchmark Fixture.app"
mkdir -p "$app/Contents/MacOS"
xcrun swiftc -parse-as-library -O benchmarks/AXFixture.swift -o "$app/Contents/MacOS/AXFixture"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>AXFixture</string>
  <key>CFBundleIdentifier</key><string>com.example.AnticipateBenchmarkFixture</string>
  <key>CFBundleName</key><string>AX Benchmark Fixture</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
echo "Open it with: open '$app'"
