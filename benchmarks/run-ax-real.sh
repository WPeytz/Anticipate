#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
runner="$PWD/.build-benchmark/Anticipate Real App Benchmark.app"
[[ -d "$runner" ]] || { echo "Build first: bash benchmarks/build-ax-real.sh" >&2; exit 1; }
case "${1:-}" in
  --request-accessibility|--request-screen)
    open -n "$runner" --args "$1"
    echo "Review the macOS permission prompt or add only this app in System Settings."
    exit 0 ;;
esac
repetitions="${1:-1}"
scope="${2:-all}"
if ! [[ "$repetitions" =~ ^[1-9][0-9]?$ ]] || (( repetitions > 20 )); then
  echo "Repetitions must be 1–20." >&2; exit 1
fi
case "$scope" in all|Calculator|TextEdit) ;; *) echo "Use all, Calculator, or TextEdit." >&2; exit 1;; esac
[[ -t 0 ]] || { echo "Interactive approval required." >&2; exit 1; }
echo "Quit the selected apps yourself before starting; no existing app will be attached to."
echo "Calculator: fresh basic-mode scratch calculations, including clearing restored display, may create history."
echo "TextEdit: new generated .txt documents only, discarded without saving; recent-file metadata may remain."
echo "Calculator verification uses its window only (local OCR, no stored image); TextEdit requests read-only document-state access plus safe discard via Automation."
echo "Do not interact with target apps while the runner is executing."
read -r -p "Type RUN to approve this bounded real-app batch: " answer
[[ "$answer" == RUN ]] || { echo "Cancelled."; exit 1; }
umask 077
lock="$PWD/.build-benchmark/live-run.lock"
mkdir "$lock" || { echo "Another benchmark is running or left a stale lock." >&2; exit 1; }
trap 'rmdir "$lock"' EXIT
mkdir -p ci-results
output="$(mktemp -d "$PWD/ci-results/ax-real-XXXXXXXX")"
revision="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]]; then revision="$revision-dirty"; fi
{ sw_vers; xcodebuild -version; uname -m; } > "$output/environment.txt"
echo "Report: $output/report.json"
open -n -W "$runner" --args --approve-real-app-tasks "$output" "$repetitions" "$scope" "$revision"
python3 benchmarks/summarize-ax-real.py "$output/report.json" | tee "$output/summary.md"
