"""Report real-app task outcomes separately from AX request receipts."""
import json
import math
import sys
from collections import defaultdict, Counter

with open(sys.argv[1], encoding="utf-8") as file:
    report = json.load(file)
rows = report["trials"]
groups = defaultdict(list)
for row in rows:
    groups[row["app"], row["scenario"]].append(row)
print("# Real macOS application benchmark")
print(f"Completed: {report['completed']}; attempted: {len(rows)}/{report['planned']}; matched: {sum(r['matched'] for r in rows)}")
print(f"Revision: {report['revision']}; OS: {report['os']}")
if report.get("stopReason"):
    print(f"Stopped: {report['stopReason']}")
if report.get("activeTask"):
    print(f"Interrupted while attempting: {report['activeTask']}")
print()
print("| App | Task | Matched/attempted | Outcomes | AX steps | Median step ms | p95 step ms |")
print("| --- | --- | ---: | --- | ---: | ---: | ---: |")
def percentile(t, p):
    return f"{t[math.ceil(p * len(t))-1]:.1f}" if t else "—"
for (app, scenario), group in sorted(groups.items()):
    steps = [s for row in group for s in row["steps"] if s["action"] != "setup_clear"]
    times = sorted(s["milliseconds"] for s in steps if s.get("milliseconds") is not None)
    outcomes = ", ".join(f"{k}: {v}" for k, v in sorted(Counter(r["outcome"] for r in group).items()))
    print(f"| {app} | {scenario} | {sum(r['matched'] for r in group)}/{len(group)} | {outcomes} | {len(steps)} | {percentile(times,.5)} | {percentile(times,.95)} |")
for row in rows:
    if not row["matched"] or row["cleanup"] == "manual_required":
        print(f"- {row['app']}/{row['scenario']} #{row['repetition']}: {row['outcome']}; expected={row['expected']!r}; observed={row.get('observed')!r}; {row['detail']}; cleanup={row['cleanup']}")
        if row.get("diagnosticError"):
            print(f"  - Discovery diagnostic unavailable: {row['diagnosticError']}")
        if row.get("discoveryDiagnostic"):
            print(f"  - Structural AX discovery (limited={row.get('diagnosticLimited')}):")
            for node in row["discoveryDiagnostic"]:
                if node["role"] in ("AXTextArea", "AXTextField", "AXStaticText") or node.get("valueKind") or node["valueSettable"]:
                    print(f"    {node['path']} {node['role']}/{node['subrole']} label_sources={node['labelSources']} settable={node['valueSettable']} enabled_status={node.get('enabledStatus')} enabled={node.get('enabledValue')} value_kind={node.get('valueKind')} value_shape={node.get('valueShape')} y={node.get('relativeCenterY')}")
        for step in row["steps"]:
            print(f"  - {step['action']}: {step['receipt']} ({step['detail']})")
print("Timed steps use the production coordinator; setup_clear is excluded from summary timings. Calculator uses a separate AX result control (not independent OCR); TextEdit uses Apple Events document-model observation. No result is assumed when an oracle fails.")
sys.exit(0 if report["completed"] and len(rows) == report["planned"] and all(r["matched"] and r["cleanup"] != "manual_required" for r in rows) else 1)
