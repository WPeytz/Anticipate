"""Render a benchmark JSON report without conflating different evidence levels."""
import json
import sys
from collections import defaultdict

with open(sys.argv[1]) as f:
    data = json.load(f)
groups = defaultdict(list)
for row in data["summaries"]:
    groups[row["suite"]].append(row)

print("# Anticipate computer-use benchmark")
print(f"Environment: {data['operatingSystem']}")
print()
print("| Evidence layer | Expected outcomes | Trials |")
print("| --- | ---: | ---: |")
for suite, rows in groups.items():
    print(f"| {suite} | {sum(r['matched'] for r in rows)} | {sum(r['trials'] for r in rows)} |")
print()
print("A native handoff means macOS returned the intended running application; it does not prove focus or document display. Guard trials are repeated synthetic cases, not independent samples of real user tasks.")
print()
print("| Scenario | Matched | Outcomes | Median (ms) | p95 (ms) |")
print("| --- | ---: | --- | ---: | ---: |")
for suite, rows in groups.items():
    for row in rows:
        outcomes = ", ".join(f"{key}: {value}" for key, value in sorted(row["outcomes"].items()))
        print(f"| {suite}/{row['scenario']} | {row['matched']}/{row['trials']} | {outcomes} | {row['medianMilliseconds']:.2f} | {row['p95Milliseconds']:.2f} |")
print()
print(f"Live Accessibility execution: {data['accessibilityExecution']}.")
