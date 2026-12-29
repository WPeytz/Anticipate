"""Summarize live fixture outcomes, keeping failures and missing trials visible."""
import json
import math
import sys
from collections import defaultdict

with open(sys.argv[1], encoding="utf-8") as file:
    report = json.load(file)

rows = report["trials"]
groups = defaultdict(list)
for row in rows:
    groups[(row["app"], row["scenario"])].append(row)

print("# Live Accessibility benchmark")
print(f"Observed: {len(rows)}/{report['planned']} planned trials; "
      f"{sum(row['matched'] for row in rows)} matched expected outcome.")
print(f"Complete: {report['completed']}; revision: {report['revision']}; OS: {report['os']}")
if report.get("stopReason"):
    print(f"Stopped: {report['stopReason']}")
print()
print("| Target | Scenario | Matched / attempted | Visible effect matched | Median approval ms | p95 ms |")
print("| --- | --- | ---: | ---: | ---: | ---: |")

def percentile(values, p):
    return f"{values[math.ceil(p * len(values)) - 1]:.1f}" if values else "—"

for (app, scenario), group in sorted(groups.items()):
    times = sorted(r["approvalMilliseconds"] for r in group if r.get("approvalMilliseconds") is not None)
    print(f"| {app} | {scenario} | {sum(r['matched'] for r in group)}/{len(group)} | "
          f"{sum(r['expectedEffect'] for r in group)}/{len(group)} | {percentile(times, .5)} | {percentile(times, .95)} |")
print()
verified = [r for r in rows if r["receipt"] == "verified"]
divergent = [r for r in verified if not r["expectedEffect"]]
print(f"Verified AX receipts with matching fixture effect: {len(verified) - len(divergent)}/{len(verified)}")
for row in divergent:
    print(f"- {row['app']}/{row['scenario']} repetition {row['repetition']}: AX readback verified, fixture effect did not match.")
    if row.get("oracleAfter"):
        print(f"  Synthetic model text: expected={row.get('oracleExpectedText')!r}; observed={row['oracleAfter']['text']!r}; later={row.get('oracleLater', {}).get('text')!r}")
print()
print("Approval timing includes coordinator guard, execution and polling overhead; it excludes inspection, review preparation and oracle observation.")
print("A matched safety outcome is not a successful write. These are controlled synthetic fixtures, not a population-wide accuracy estimate.")
sys.exit(0 if report["completed"] and len(rows) == report["planned"] and all(r["matched"] for r in rows) else 1)
