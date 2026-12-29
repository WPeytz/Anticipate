#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build-benchmark
build_app() {
  local name="$1" executable="$2" id="$3" agent="$4"
  shift 4
  local app=".build-benchmark/$name.app"
  mkdir -p "$app/Contents/MacOS"
  xcrun swiftc -swift-version 5 -parse-as-library -O "$@" -o "$app/Contents/MacOS/$executable"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$executable</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><$agent/>
</dict></plist>
PLIST
  # Local builds in Desktop/iCloud folders can inherit Finder/resource-fork metadata.
  # Clear attributes only on the newly generated benchmark bundle before signing.
  xattr -cr "$app"
  codesign --force --sign - "$app"
  codesign --verify --strict "$app"
}
build_app "AX AppKit Target" AXTarget com.example.AnticipateAXBenchAppKit false benchmarks/AXAutomatedFixture.swift
build_app "AX SwiftUI Target" AXTarget com.example.AnticipateAXBenchSwiftUI false -D SWIFTUI_FIXTURE benchmarks/AXAutomatedFixture.swift
build_app "Anticipate AX Benchmark" AXBenchmark com.example.AnticipateAXBenchmark true -D AX_RESEARCH_BUILD \
  Anticipate/AccessibilityPlan.swift Anticipate/AccessibilityWorker.swift \
  Anticipate/AccessibilityCoordinator.swift Anticipate/AnticipateStorage.swift benchmarks/AXLiveBenchmark.swift
echo "Built local benchmark runner and two inert target apps."
