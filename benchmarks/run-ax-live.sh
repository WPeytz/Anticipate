#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
runner="$PWD/.build-benchmark/Anticipate AX Benchmark.app"
if [[ ! -d "$runner" ]]; then
  echo "Build first: bash benchmarks/build-ax-live.sh" >&2
  exit 1
fi
if [[ "${1:-}" == "--request-permission" ]]; then
  open -n -W "$runner" --args --request-permission
  echo "Grant only this benchmark app Accessibility access in System Settings, then run again."
  exit 0
fi
repetitions="${1:-1}"
scope="${2:-all}"
if ! [[ "$repetitions" =~ ^[1-9][0-9]?$ ]] || (( repetitions > 50 )); then
  echo "Repetitions must be 1–50." >&2; exit 1
fi
case "$scope" in all|AppKit|SwiftUI) ;; *) echo "Use all, AppKit, or SwiftUI." >&2; exit 1;; esac
if [[ ! -t 0 ]]; then echo "Interactive batch approval is required." >&2; exit 1; fi
echo "This will launch fresh disposable $scope fixture apps and automatically approve ONLY predefined synthetic actions."
echo "It will change foreground windows. It will not inspect or mutate your other apps."
read -r -p "Type RUN to approve this batch: " answer
[[ "$answer" == RUN ]] || { echo "Cancelled."; exit 1; }
umask 077
lock="$PWD/.build-benchmark/live-run.lock"
mkdir "$lock" || { echo "Another benchmark is running (or left a stale lock). Check that the runner is closed first." >&2; exit 1; }
trap 'rmdir "$lock"' EXIT
mkdir -p ci-results
output="$(mktemp -d "$PWD/ci-results/ax-run-XXXXXXXX")"
revision="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]]; then revision="$revision-dirty"; fi
{ sw_vers; xcodebuild -version; uname -m; } > "$output/environment.txt"
echo "Report: $output/report.json"
open -n -W "$runner" --args --approve-fixtures "$output" "$repetitions" "$scope" "$revision"
python3 benchmarks/summarize-ax-live.py "$output/report.json" | tee "$output/summary.md"
