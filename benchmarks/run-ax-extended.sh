#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
runner="$PWD/.build-benchmark/Anticipate Real App Benchmark.app"
scope="${1:-}"
case "$scope" in Finder|Notes|Numbers|Safari|Calendar|NotesSearch|NumbersToolbar|CalendarWeek) ;; *) echo "Use Finder, Notes, Numbers, Safari, Calendar, NotesSearch, NumbersToolbar, or CalendarWeek." >&2; exit 1;; esac
[[ -d "$runner" ]] || { echo "Build first: bash benchmarks/build-ax-real.sh" >&2; exit 1; }
[[ -t 0 ]] || { echo "Interactive approval required." >&2; exit 1; }
if [[ "$scope" != Finder && "$(id -un)" != anticipatebench ]]; then
  echo "Use a separate local macOS account named anticipatebench, with no synced accounts or personal data." >&2
  exit 1
fi
case "$scope" in
  Finder) echo "Policy-only test; Finder's UI is not inspected." ;;
  Safari) echo "Quit Safari first. Open only the generated local HTML page in the isolated account. The runner may request Safari Automation access to check URL identity. Close the generated page yourself afterwards." ;;
  Notes) echo "In the isolated account, manually open Notes with only a synthetic local note and one window. Read-only search-control discovery; no note is written." ;;
  Numbers) echo "In the isolated account, manually open a blank disposable workbook with one window. Read-only Format-control discovery; no cells are written." ;;
  Calendar) echo "In the isolated account, manually open Calendar with only local test calendars and one window. Read-only Week-view-control discovery; no event is created." ;;
  NotesSearch) echo "Open one scratch Notes window with search collapsed. Approve one scoped Search button press; the runner will check for a revealed text control. No note or search text is written." ;;
  NumbersToolbar) echo "Open one blank Numbers workbook. Read-only scoped Format control policy check; no formatting or cell edit." ;;
  CalendarWeek) echo "Open one Calendar window with only local test calendars, select Day view manually. Approve one scoped Week button press; no event is changed." ;;
esac
echo "Do not connect iCloud or other accounts in the test user. Do not interact with target apps while the runner is executing."
read -r -p "Type EXTEND to confirm the bounded test (and isolated-account conditions): " answer
[[ "$answer" == EXTEND ]] || { echo "Cancelled."; exit 1; }
umask 077
lock="$PWD/.build-benchmark/live-run.lock"
mkdir "$lock" || { echo "Another benchmark is running or left a stale lock." >&2; exit 1; }
trap 'rmdir "$lock"' EXIT
mkdir -p ci-results
output="$(mktemp -d "$PWD/ci-results/ax-extended-XXXXXXXX")"
revision="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]]; then revision="$revision-dirty"; fi
{ sw_vers; xcodebuild -version; uname -m; } > "$output/environment.txt"
echo "Report: $output/report.json"
open -n -W "$runner" --args --approve-extended-app-task "$output" "$scope" "$revision" disposable-account
python3 benchmarks/summarize-ax-extended.py "$output/report.json" | tee "$output/summary.md"
