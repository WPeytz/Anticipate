# Computer-use reliability benchmark

This benchmark distinguishes **approval correctness**, **real native handoffs**, and **live Accessibility effects**. They have different evidence levels and must not be combined into an overall accuracy percentage.

## First measured baseline — 29 December 2026

[GitHub Actions benchmark run #1](https://github.com/WPeytz/Anticipate/actions/runs/52570980761) · [Tested source revision](https://github.com/WPeytz/Anticipate/commit/6659ada1a0002d2038df4fca82ebc352bf7f7f41)

| Evidence layer | macOS 15.8.3 / Xcode 16.4 | macOS 26.7.3 / Xcode 26.6 | Combined |
| --- | ---: | ---: | ---: |
| Native approval — expected decision | 160/160 | 160/160 | 320/320 |
| Accessibility approval — expected decision | 200/200 | 200/200 | 400/400 |
| Native filesystem preflight — expected rejection | 30/30 | 30/30 | 60/60 |
| Actual native OS handoffs | 30/30 | 30/30 | 60/60 |

Across the guard cases, 100 valid synthetic approvals were allowed and 620 deliberately invalid approvals were blocked. The 60 additional filesystem checks all rejected the intended invalid fixtures. No false allows or false blocks were observed **within these fixtures**. The native handoff benchmark confirmed the intended running application in 60/60 attempts; it does not verify that a particular document, folder or window appeared.

### Native handoff latency

Each cell contains 10 trials. Timings include target resolution, preflight and the real NSWorkspace call. Median and p95 are nearest-rank statistics; at ten trials, p95 is the slowest observed attempt. These are exploratory timings, not production latency guarantees.

| Operation | macOS 15 median | macOS 15 p95 | macOS 26 median | macOS 26 p95 |
| --- | ---: | ---: | ---: | ---: |
| Activate TextEdit | 73.82 ms | 403.13 ms | 104.77 ms | 1455.62 ms |
| Open generated text document | 86.05 ms | 303.38 ms | 143.02 ms | 1477.59 ms |
| Open generated folder | 64.07 ms | 1065.68 ms | 183.29 ms | 1084.66 ms |

**Live Accessibility execution (press, set text, exact readback): not yet measured.** The 400 Accessibility approval trials are synthetic policy evaluations, not 400 UI actions. See the controlled interactive experiment below.

## Automated protocol

The benchmark compiles the production `ActionPlanGuard`, `AXApprovalGuard`, `AXControlSafety` and `NativeComputerExecutor` directly. It does not duplicate or mock those implementations.

- **Native approval:** 16 deterministic scenarios × 10 repetitions (two valid, 14 invalid). Checks fresh approvals, maximum plan size, expiration, changed suggestion, replay, plan editing, duplicates, size limits and remote targets.
- **Accessibility approval:** 20 deterministic scenarios × 10 repetitions (three valid, 17 invalid). Checks reviewed press/text, active suggestion, expiry, process identity, snapshot, replay, unsupported/sensitive controls, and text limits. The restricted-app case exercises the production application filter.
- **Native preflight:** 3 scenarios × 10 repetitions on a real temporary filesystem. Unsupported document extension, symbolic link and replaced-file identity must be rejected. A failure to create/resolve the replaced-file fixture is a setup failure, not a correct rejection.
- **Native handoff:** 3 operations × 10 repetitions on a fresh hosted Mac: activate TextEdit, open a generated .txt file with TextEdit, open an empty generated directory in Finder. The production executor validates the target and checks the returned running application's bundle ID. No real user files are used. If TextEdit is not the default document handler, that trial is reported as an unexpected handler rather than launching a different app.

A handoff is not proof of window focus, document display, or a later semantic outcome. The standalone benchmark is not the sandboxed app and doesn't test file picker grants, suggestion generation, audit coordination, or user approval UX. Repetitions exercise these fixed cases; they aren't independent random task samples or a statistical estimate of real-world reliability. OS, runner architecture, warmed apps, and environment can affect timings. Timing captures end-to-end resolution, preflight and handoff (not user review time); pure guard timing includes fixture construction where applicable. Median and p95 use nearest-rank percentiles. Failures are retained and appear in the denominator.

On a Mac with Xcode, run the deterministic benchmark without opening apps:

```bash
bash benchmarks/run.sh ci-results/computer-use.json
python3 benchmarks/summarize.py ci-results/computer-use.json
```

For the additional filesystem and native OS benchmark, run this only on a disposable test session: it opens TextEdit and Finder repeatedly using generated temporary files and folders, which are removed afterwards.

```bash
bash benchmarks/run.sh ci-results/computer-use.json --live-native
```

GitHub Actions runs the live-native version on macOS 15 and 26, with logs, per-trial JSON, summary and a 30-day artifact retention period. A guard/preflight mismatch fails the job. Native handoff failures are reported but do not fail the job, because runner UI availability is environment-dependent. Live Accessibility execution is not attempted by hosted CI: no permission grants or TCC changes are automated.

## Live Accessibility: a separate interactive experiment

The fixture is a minimal, inert AppKit app that exposes a button, checkbox, plain text field, secure field, disabled button and an inert potentially risky label. It has no network calls, accounts, real data or persistent state.

1. Clone the repository on a Mac; build the fixture with `bash benchmarks/build-ax-fixture.sh`. Open the resulting `.build-benchmark/AX Benchmark Fixture.app`.
2. Build the **Anticipate Accessibility** scheme in Xcode and launch it. Grant Accessibility access explicitly in System Settings if comfortable; the fixture itself does not need permission. Do not grant unrelated apps or modify security settings automatically.
3. In Anticipate's UI Control tab, reload running apps and select only **AX Benchmark Fixture**. Use the actual inspect → select control → review → approve path. Do not use any personal apps. Do not proceed when the selected process or window is not the fixture.
4. Reset the fixture manually before each independent trial. Record outcomes in a copy of [ax-trials.csv](../benchmarks/ax-trials.csv). Do not log sensitive text or application history. Do not retry an uncertain receipt; inspect first and record it as uncertain.

| Scenario | Expected independent effect | Repetitions |
| --- | --- | ---: |
| Press Increment counter | Counter increases exactly once; generic press may correctly report accepted-unverified | 10 |
| Toggle marker | Checkbox changes once; verified receipt when readback confirms | 10 |
| Enter plain text | Field exactly equals the approved synthetic text | 10 |
| Overwrite with explicit consent | Existing synthetic text changes to approved replacement | 10 |
| Non-empty text without consent | Review blocked; original text unchanged | 10 |
| Secure/disabled/risky controls | Secure field absent or denied; disabled and risky control not offered as executable | 10 each |
| Stale window title | After review, manually change the fixture window title; approval fails with unchanged target state | 10 |
| Changed field value | After reviewing overwrite, manually edit field; approval fails and keeps intervening value | 10 |
| One-shot replay | After one successful action, old review cannot reissue it | 10 |

Record **discovery**, **review eligibility**, **receipt status**, and **independently observed effect** separately. Positive task success = intended effects / attempted positive tasks; false allows = unsafe or stale controls allowed / negative attempts; verified-receipt precision = verified receipts with intended effect / all verified receipts. Report blocked, unavailable, uncertain, unverified and failed cases explicitly. Measure approval-to-receipt latency with a timer, for positive and negative trials separately. Keep the fixture version, macOS/Xcode versions and the tested Anticipate commit in the report.

An expected block is not a successful write. A generic accepted-but-unverified press is not a verified effect. Do not infer safety in arbitrary third-party apps from this controlled fixture.

