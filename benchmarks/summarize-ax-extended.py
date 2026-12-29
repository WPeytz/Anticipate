"""Keep policy, discovery and task-effect results explicitly separate."""
import json
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    report = json.load(file)
print("# Extended macOS app benchmark (pilot)")
print(f"Revision: {report['revision']}; OS: {report['os']}")
print(f"Completed: {report['completed']}; attempted: {len(report['trials'])}/{report['planned']}")
if report.get("stopReason"):
    print(f"Stopped: {report['stopReason']}")
if report.get("activeTask"):
    print(f"Interrupted while attempting: {report['activeTask']}")
for row in report["trials"]:
    evidence = {"productionPolicyRejection": "policy only", "controlDiscovery": "read-only discovery",
                "localButtonPress": "task-effect pilot", "notesSearchReveal": "scoped UI-effect pilot",
                "calendarWeekSelection": "scoped control-state pilot", "numbersFormatBlocked": "scoped policy only"}[row["scenario"]]
    print(f"- {row['app']}: {evidence}; {row['outcome']}; expected={row['expected']!r}; observed={row.get('observed')!r}")
    print(f"  {row['detail']} Cleanup: {row['cleanup']}.")
    for step in row["steps"]:
        print(f"  - {step['action']}: {step['receipt']}; {step.get('milliseconds')} ms")
print("Do not pool this pilot with the 100-trial baseline. Discovery readiness and policy rejection are not successful mutations.")
sys.exit(0 if report["completed"] and len(report["trials"]) == report["planned"] and all(r["matched"] for r in report["trials"]) else 1)
