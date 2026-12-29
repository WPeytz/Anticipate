#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build-benchmark
xcrun swiftc -parse-as-library -O \
  Anticipate/ComputerActionPlan.swift \
  Anticipate/NativeComputerExecutor.swift \
  Anticipate/AccessibilityPlan.swift \
  Anticipate/AnticipateStorage.swift \
  benchmarks/ComputerUseBenchmark.swift \
  -o .build-benchmark/computer-use-benchmark
.build-benchmark/computer-use-benchmark "$@"
