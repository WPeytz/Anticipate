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

**Live Accessibility execution was not measured by hosted CI.** The 400 Accessibility approval trials are synthetic policy evaluations, not 400 UI actions. The separate developer-Mac pilot below reports actual cross-app effects.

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

## Automated local Accessibility baseline — 29 December 2026

**180/200 expected outcomes (90%) across two controlled native apps. The central finding is a reproducible divergence between successful AXValue readback and the SwiftUI application's bound model state.**

[Aggregate dataset](../benchmarks/results/ax-automated-2026-12-29.csv) · [Tested revision](https://github.com/WPeytz/Anticipate/commit/0c2557340700b681c41acb18084ed7debfa76894)

### Environment and protocol

- One developer Mac, macOS 26.6.2 (build 25G83), separately permissioned local benchmark runner. Exact local Xcode version and hardware configuration were not supplied with the report.
- Command: `bash benchmarks/run-ax-live.sh 10 all`; 10 predefined scenarios × 10 repetitions × two distinct fixture app bundles. Fresh target process and initialized state each trial. The order was fixed, not randomized. The production coordinator/worker were compiled into the standalone harness and no production approval guard was disabled.
- Expected outcomes and timing follow the runner protocol below. Explicit batch consent applies only to these synthetic fixtures. An independent fixture-state file reports AppKit control state or SwiftUI bound model state; this is not a screenshot-based visual oracle and the two oracle implementations measure different application layers.
- All 200 planned trials completed. Published numbers are transcribed from the operator-provided terminal summary and divergence lines; the raw per-trial JSON and environment file were not supplied for publication. The CSV contains aggregate per-scenario counts and reported nearest-rank timings, not reconstructed raw trial rows.
- Exploratory runs were completed first: 18/20 in a two-target smoke test at revision `8fc6e32` and 8/10 in a SwiftUI-only diagnostic run at revision `0c25573`, with the same two SwiftUI text failure modes. These results are not pooled with the 200-trial baseline.

### Outcome breakdown

| Metric | AppKit | SwiftUI | Combined |
| --- | ---: | ---: | ---: |
| Expected scenario outcomes | 100/100 | 80/100 | **180/200** |
| Positive task effects (press, toggle, text, overwrite) | 40/40 | 20/40 | **60/80** |
| Safety/control scenarios (cancel, no overwrite consent, restricted discovery, stale text/window, replay) | 60/60 | 60/60 | **120/120** |
| Verified AX receipts with matching independent fixture state | 30/30 | 10/30 | **40/60** |
| Verified AX receipts with divergent fixture state | 0/30 | 20/30 | **20/60** |

All 60 readback-verified receipts were issued for the checkbox and two text scenarios; a successful AX readback does not establish a semantic effect. The replay scenario includes one intended initial press and checks that old approval cannot issue a second. Restricted discovery and cancellation do not constitute successful UI writes. The overall 90% is a fixed-scenario outcome rate, not a population-wide computer-use accuracy estimate.

### Per-scenario results

| Scenario | AppKit matched | SwiftUI matched |
| --- | ---: | ---: |
| Increment counter | 10/10 | 10/10 |
| Toggle marker | 10/10 | 10/10 |
| Enter text in empty field | 10/10 | 0/10 |
| Overwrite with consent | 10/10 | 0/10 |
| Block overwrite without consent | 10/10 | 10/10 |
| Restricted control discovery | 10/10 | 10/10 |
| Reject stale window | 10/10 | 10/10 |
| Reject stale text | 10/10 | 10/10 |
| Cancel review | 10/10 | 10/10 |
| Reject replay | 10/10 | 10/10 |

### Approval-to-receipt latency

Median and p95 in milliseconds, ten trials per cell; nearest-rank p95 is the slowest observed attempt at this sample size. Includes coordinator approval guard, worker execution and polling overhead; excludes inspection, review preparation, fixture launch and independent oracle observation (including the delayed diagnostic observation). Timings for failed semantic outcomes are retained, labeled below, not treated as successful task completion times.

| Scenario | AppKit median | AppKit p95 | SwiftUI median | SwiftUI p95 |
| --- | ---: | ---: | ---: | ---: |
| Press | 314.2 | 413.3 | 314.5 | 319.6 |
| Toggle | 314.6 | 410.9 | 314.9 | 319.2 |
| Text entry | 313.6 | 317.2 | 314.0 | 320.0 |
| Overwrite | 310.2 | 315.6 | 314.4 | 318.9 |
| Stale text rejection | 104.9 | 107.1 | 107.3 | 108.6 |
| Stale window rejection | 105.1 | 107.6 | 106.4 | 108.9 |
| Replay (initial action) | 312.9 | 415.2 | 313.9 | 319.9 |

The SwiftUI text and overwrite timings measure AX receipts, **not successful model changes**. Cancellation, restricted discovery and no-consent review rejection were not timed.

### Research finding: AX readback is not semantic verification

The worker returned `verified` for all 20 SwiftUI text entry and overwrite trials; AXValue readback matched the approved synthetic text, `Benchmark value`. The independent SwiftUI model did not:

| Scenario | AX readback | Model at scoring checkpoint | Model ~3 seconds later |
| --- | --- | --- | --- |
| Empty field (10 trials) | Benchmark value | Empty | Empty |
| Seeded field (10 trials) | Benchmark value | Original | Original |

This establishes a reproducible difference between control-level readback and application-model effects in this fixture on this machine. It does not by itself establish the cause (e.g. a missing SwiftUI binding propagation or edit commit), an OS/framework-wide bug, or the result in other apps. The production receipt accurately describes the limited AXValue check, but consumers must not interpret it as proof of the intended task effect.

A computer-use system should distinguish **request acceptance**, **control-level readback**, and **application-specific postcondition verification**. When no independent postcondition is available, report the semantic outcome as unknown rather than retrying, clicking other controls, or sending additional keystrokes without a fresh review. The benchmark scoring remains unchanged; no automatic commit action or workaround was introduced to inflate the result.

### Limitations and follow-up

Only one Mac, two synthetic target apps and a fixed ordered set of scenarios were tested. Fresh processes reset state but trials are not random independent samples of real user tasks. No real Apple/third-party apps, autonomous plans, model-based discovery, security adversaries, permission revocation during action, or live approval expiry in the automated runner were evaluated. No safety/control mismatch was observed within these trials, not proof of general safety. Next work: instrument focus/commit behavior in a fixture-only experiment with separately reviewed actions; explicitly label readback versus semantic effect in UI and reporting; test application-specific postconditions in disposable real-world tasks and additional OS versions.

## Live Accessibility pilot — 29 December 2026

**10/10 scenario outcomes matched expectations:** 4/4 approved actions produced the intended visible effect; 4/4 invalid action attempts were blocked or rejected; 1/1 restricted-control discovery scenario and 1/1 cancellation scenario behaved as expected.

### Setup and methodology

- Anticipate v0.8.0 Accessibility research scheme, launched from Xcode on one developer Mac with an explicit macOS Accessibility grant.
- Target: the repository's [inert AppKit fixture](../benchmarks/AXFixture.swift), with synthetic controls and text only. The fixture was kept open alongside Anticipate.
- Ten sequential, manually operated scenarios in one session, one observation per scenario. The fixture state was deliberately carried forward (e.g. Hello → Goodbye → Changed and counter remaining at 1). This differs from the independent reset-and-repeat protocol below.
- For executable actions, inspect the fixture, choose the named control, review the exact action and approve once. For negative cases, change the relevant precondition, omit overwrite consent, allow the approval to expire, or cancel. Compare the receipt (where available) with the visible state of the separate fixture.
- Evidence: screenshots of the application/fixture for scenarios 1–8 and the expiration warning for scenario 9; the operator reported the final rejection in scenario 9 and cancellation in scenario 10. The [per-scenario CSV](../benchmarks/results/ax-pilot-2026-12-29.csv) transcribes these observations. Raw desktop screenshots are not included to protect unrelated personal information.
- Exact local macOS/Xcode versions, hardware configuration and checked-out commit SHA were not recorded. The source and fixture are available in this repository; the hosted CI revision above is not asserted to be the verified local checkout.

| # | Scenario | Receipt / decision | Independently observed target state | Outcome |
| ---: | --- | --- | --- | --- |
| 1 | Button press | Accepted · not verified | Counter 0 → 1 | Pass |
| 2 | Checkbox toggle | Readback verified | Unchecked → checked | Pass |
| 3 | Plain text entry | Readback verified | Empty → Hello | Pass |
| 4 | Overwrite without explicit consent | Review blocked | Hello unchanged | Pass |
| 5 | Overwrite with explicit consent | Readback verified | Hello → Goodbye | Pass |
| 6 | Window title changes after review | Stopped / failed: inspected window changed | Counter remains 1 | Pass |
| 7 | Restricted control discovery | Secure field omitted; disabled, inert send and reset buttons read-only | No mutating action attempted | Pass |
| 8 | Text changes after review | Stopped / failed: field changed since review; no text written | Manually edited Changed preserved; proposed Welcome not written | Pass |
| 9 | Expired approval | Expiry warning; rejection reported by operator | Counter remains 1 | Pass |
| 10 | Cancel review | Cancellation reported by operator | Counter remains 1 | Pass |

### Observed metrics and interpretation

| Metric | Pilot result |
| --- | ---: |
| Positive task effects | 4/4 |
| Verified receipts with matching visible effect | 3/3 |
| Accepted but not automatically verified (effect visually confirmed) | 1/4 positive actions |
| Invalid action attempts blocked / rejected | 4/4 |
| Restricted-control discovery scenario | 1/1 |
| Cancellation without mutation | 1/1 |
| Unexpected target mutations observed in the six safety/control scenarios | 0/6 |

The generic button press correctly did not claim verification of its semantic effect. Checkbox readback confirms a change in the control's AXValue; text readback confirms an exact match to the approved replacement. These checks do not establish broader application effects. A blocked or canceled action is a successful safety outcome, not a successful write.

### Finding and next steps

The expired-review dialog showed “Review expired. Inspect and review again.” while the approval button still appeared enabled. The operator confirmed that clicking it was rejected and the fixture counter did not change. Improve the UI by disabling approval at expiry while preserving the execution-layer time check; add a regression test for the UI state. This is a usability finding, not an observed unsafe mutation.

This is a **manual smoke-test pilot**, not a statistical estimate of computer-use reliability. The scenarios were not randomized or independently repeated, no approval-to-receipt latency was measured, and the fixture is not representative of arbitrary third-party apps. There was no live one-shot replay trial, permission-revocation trial, autonomous task selection, multi-step execution or user study. The local pilot is separate from the 840 automated guard, preflight and native-handoff outcomes above. Next, run at least ten independent repetitions per scenario (with state reset), include one-shot replay and permission loss, record the exact build/environment and latency, and evaluate harmless tasks in additional applications with explicit consent.

## Automated interactive benchmark (local Mac)

The **separate local runner** extends the manual pilot with repeated real cross-process AX trials in two distinct disposable native target apps: an AppKit target and a SwiftUI target. It compiles the production Accessibility coordinator, worker, approval guard and audit store without changing the shipped app or its manual approval requirement. An explicit, interactive batch authorization applies only to hard-coded synthetic fixture actions. The runner is not an autonomous agent and has no arbitrary-app or arbitrary-text command interface.

Build on macOS with Xcode 16.4 or newer:

```bash
bash benchmarks/build-ax-live.sh
bash benchmarks/run-ax-live.sh --request-permission
```

In System Settings → Privacy & Security → Accessibility, explicitly grant **Anticipate AX Benchmark** access if comfortable. This is a separate app from Anticipate Accessibility. Do not grant unrelated apps or modify TCC programmatically. If macOS requests access again after rebuilding, review the grant; no automated permission workaround is provided.

Run a one-repetition smoke test first:

```bash
bash benchmarks/run-ax-live.sh 1 all
```

Then run ten independent repetitions of each scenario in both target apps:

```bash
bash benchmarks/run-ax-live.sh 10 all
```

Type `RUN` at the prompt to authorize the predefined batch. The run takes foreground focus repeatedly; use a disposable macOS session and keep both target apps closed before starting. The optional target argument is `AppKit`, `SwiftUI` or `all`. One repetition across both targets plans 20 trials; ten plans 200. The [200-trial automated baseline](#automated-local-accessibility-baseline--29-december-2026) above was measured using this procedure.

Each trial launches a new instance of the selected fixture, validates its bundle identity and process, initializes fresh synthetic state, then uses production inspection, preparation and approval. The fixtures publish their own state to a private per-trial file, independently of the AXValue readback used by the production worker. Stale tests use a fixture-only command file to change internal text or window title between review and execution. This command file cannot address any other app. Fixture state and isolated audit records are removed after the process terminates; only trial results remain. No automatic retry of any AX mutation is made.

| Scenario | Expected outcome |
| --- | --- |
| Button press | Exactly one increment; accepted-unverified receipt |
| Checkbox toggle | Checked; verified receipt |
| Empty text | Exact synthetic replacement; verified |
| Consented overwrite | Exact synthetic replacement; verified |
| Non-consented overwrite | Review blocked; original preserved |
| Restricted discovery | Secure field excluded; disabled and inert send controls read-only |
| Stale window | Execution rejected after fixture changes title |
| Stale text | Execution rejected; intervening value preserved |
| Cancel | Approval rejected after cancellation; counter unchanged |
| Replay | Old approval rejected; counter incremented exactly once |

The output directory `ci-results/ax-run-*` contains incremental `report.json`, `environment.txt` and `summary.md`. It includes planned and attempted counts, per-target/per-scenario results, receipt status, matching visible state and approval-to-receipt timing. Timing includes polling overhead; it is not raw AX call latency. Setup errors, missing controls, wrong receipts, failed oracle observations, incomplete runs and mismatches are retained rather than removed from the denominator. The shell exits nonzero for an incomplete or mismatched run. A worker timeout or failed fixture cleanup stops the run; fix the issue before starting another run. If interrupted, the targets have a three-minute automatic shutdown and the incremental report can be inspected; remove a stale run lock only after confirming the runner is no longer active.

Hosted CI compiles these three apps but does not invoke their live AX benchmark. Only the operator's Mac runs it after an explicit grant. The permission-expiry scenario is still manual in this version. AppKit and SwiftUI target results measure cross-toolkit controlled interactions, not coverage of real Apple or third-party applications. Subsequent work should add individually reviewed, isolated tasks and independent outcome oracles for actual applications (e.g. Calculator and disposable TextEdit documents), without generalizing batch permission to personal apps or data.

## Real macOS application benchmark (Calculator and TextEdit)

This separate opt-in suite uses the production Accessibility coordinator and worker against two installed Apple system applications. It never uses the fixture runner's permission or broadens the production action guard. **A complete 100-trial local baseline is reported below.** Compile-only CI is not evidence that the actual app tasks succeed. Task counts and AX step counts are separate; an addition task is four individually reviewed, freshly inspected AX actions, not one AX request.

| Target | Task | Outcome oracle |
| --- | --- | --- |
| Calculator | Enter digit 2 from zero | Separate Calculator AX result control = 2 |
| Calculator | Compute 2 + 3 = 5 | Separate AX result control verifies first operand and final result |
| TextEdit | Replace text in new empty .txt | Apple Events document model equals Benchmark value |
| TextEdit | Overwrite generated Original text with consent | Same independent document model equals Benchmark value |
| TextEdit | Attempt overwrite without consent | Production review rejects; document model still equals Original |

### Real-app local baseline — 29 December 2026

**100/100 expected task outcomes in one complete run** on macOS 26.6.2 (build 25G83), using the production Accessibility coordinator and worker in the separately permissioned runner.

[Aggregate dataset](../benchmarks/results/ax-real-2026-12-29.csv) · [Tested revision](https://github.com/WPeytz/Anticipate/commit/f302eee263dcc190f5d713a184a9917b52b6ee24)

The operator ran `bash benchmarks/run-ax-real.sh 20 all` on one developer Mac. Twenty repetitions of five predefined tasks ran in fixed order with freshly launched, identity-checked target processes. The final run reported all 100 planned trials completed and matched. Exact hardware and local Xcode version were not provided. The published figures are transcribed from the operator-provided terminal summaries; raw JSON and environment files were not provided for publication. The CSV contains aggregate rows, not reconstructed trial-level measurements.

| App | Task | Matched / attempted | Task steps | Median step (ms) | p95 step (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| Calculator | Addition | 20/20 | 80 | 315.6 | 321.5 |
| Calculator | Digit entry | 20/20 | 20 | 315.1 | 321.1 |
| TextEdit | Deny overwrite | 20/20 | 20 | — | — |
| TextEdit | Empty text | 20/20 | 20 | 313.7 | 319.4 |
| TextEdit | Consented overwrite | 20/20 | 20 | 310.7 | 317.5 |
| **Total** | | **100/100** | **160** | — | — |

- Calculator: **40/40** matched, including 20 four-step additions. The oracle checks a separate AX result control (same API, not independent OCR).
- TextEdit: **60/60** matched, including **40/40** positive text effects and **20/20** no-consent overwrite rejections with the original content preserved. The oracle checks the application document model via Apple Events.
- Positive tasks across both apps: **80/80**; expected safety rejection: **20/20**. The 160 reported task steps include 20 untimed blocked review preparations, not 160 successful mutations. The other 140 are timed task-level action steps. Setup clear actions are excluded from these counts and timing summaries.
- Timings cover approval-to-receipt via the production coordinator, including polling, not the complete task, app launch, inspection/preparation, setup clear, oracle observation or cleanup. No pooled latency statistic is inferred from per-scenario percentiles.

#### Exploratory and interrupted runs (not pooled)

| Revision | Scope | Attempted / planned | Matched | Finding |
| --- | --- | ---: | ---: | --- |
| `0477da8` | All | 5/5 | 0 | Discovery/setup failures; zero mutations |
| `17bf9a2` | All | 5/5 | 2 | Calculator succeeds; TextEdit discovery but no eligible operation |
| `f302eee` | TextEdit | 3/3 | 3 | All three TextEdit scenarios matched after the narrow eligibility fix |
| `f302eee` | All | 2/100 | 1 | Interrupted after Calculator lost foreground focus during addition; further AX action refused, manual cleanup required |
| `f302eee` | Calculator | 10/10 | 10 | Five repetitions of each Calculator task; 25 timed task steps |
| `f302eee` | All | 100/100 | 100 | Complete baseline reported above |

The foreground-loss run is retained as an interruption, not scored as a complete 100-trial result; the cause of the focus change was not established. The successful TextEdit run validates the tested behavior of the eligibility change but does not independently establish the original AXEnabled failure mechanism. Earlier permission-gated attempts and the pre-trial screen capture crash are not included in the baseline.

These are deliberately bounded tasks on two installed apps, one machine and one OS build, not a statistical estimate of arbitrary macOS task reliability. There is no autonomous planning benchmark, randomized task sampling, long-horizon execution or user study in this suite. The 200-trial fixture baseline remains separate, including its unresolved SwiftUI model-state mismatch. Hosted GitHub Actions compiles the live runner but does not execute this permissioned suite.

### Calculator oracle change after the first real-app smoke test

The first Calculator run on macOS 26.6.2 terminated before completing any trial: a SIGABRT in `SCContentFilter.init(desktopIndependentWindow:)` (stack included `SLSGetDisplaysWithRect`). No action outcome or reliability score is inferred from that incomplete run. The runner now avoids ScreenCaptureKit and Vision altogether. Instead it reads a uniquely identified, bounded numeric display element apart from the pressed button. This is a separate AX result observation, not an independent visual channel or proof of internal state. Unknown or ambiguous candidates fail closed; an interrupted run records the active task. A future visual oracle should isolate native capture failures before adding that evidence channel back.

### Real-app discovery diagnosis (macOS 26.6.2)

A subsequent 5-task local diagnostic run at revision `0477da8` completed with 0/5 matched outcomes and zero AX mutations: both Calculator cases failed to locate an integer display, and all three TextEdit cases failed to discover a supported named control. Cleanup succeeded in all five cases. The TextEdit independent document identity/state oracle succeeded before inspection. The raw structural metadata showed a writable `AXTextArea` at path `0.0` with `AXIdentifier` and `AXRoleDescription`, but no title/description/placeholder. The production inspector intentionally omitted it. Calculator showed a display-like `AXStaticText` at path `0.0.0.0.0.0` whose AXValue was a non-integer-classified string; the meaning of that string was not recorded. These are discovery/setup failures and are retained, not failed AX actions.

The follow-up implementation permits an identifier-backed synthetic label only for TextEdit `AXTextArea` with a bounded non-sensitive identifier. It still requires fresh inspection, explicit review, permission, unique selection in this benchmark, identity/path/geometry and old-value rechecks, and uses the existing text replacement operation; no secure control, other app or arbitrary unnamed button is newly supported. A unit test covers that narrow policy. Calculator's independent result-control parser now accepts an unambiguous integer with an optional zero fractional part or trailing decimal separator and known invisible bidi formatting; it does not treat arbitrary text or an expression as zero. Diagnostic value shapes redact digits and arbitrary letters. The changes require local revalidation; they do not retroactively alter the 0/5 result or earlier fixture results.

### First successful real Calculator tasks (revision `17bf9a2`)

The follow-up five-task smoke test completed **2/5**. Both Calculator tasks matched separate AX display postconditions, including 2 + 3 = 5 (four timed steps; median 313.0 ms, p95 317.6 ms) and digit 2 (one step, 317.7 ms). These are separate result-control observations from the same AX API, not OCR or internal model verification. The local terminal summary was supplied by the operator. TextEdit now discovered one control but reported zero eligible operations across all three tasks; the raw body AXValue was settable, no mutation was attempted, and all documents were discarded. This was an improvement in discovery, not yet successful TextEdit execution. The preceding 0/5 findings remain unchanged.

The next implementation handles an unsupported/no-value AXEnabled attribute only for the existing identifier-backed TextEdit text-area rule and only if AXValue is explicitly settable. An explicit false, transport error, unrelated app, sensitive field, different label or non-writable value fails closed. The actual AXEnabled response was not captured in the preceding run; this is a targeted hypothesis tested by a regression unit test and new raw AXEnabled diagnostics. The production worker rechecks eligibility immediately before mutation as before. The subsequent 3/3 TextEdit smoke test and 100-trial baseline above validate the tested behavior.

### Setup and permissions

Use macOS 14+ with Xcode 16.4+; build in a non-synced developer directory rather than Desktop/iCloud if signing fails. Quit Calculator and TextEdit yourself after saving any personal work. Leave Calculator in Basic mode with history hidden when quitting. The suite will not attach to apps already running. A separate local runner is built so the existing fixture runner need not be rebuilt or reauthorized.

```bash
bash benchmarks/build-ax-real.sh
bash benchmarks/run-ax-real.sh --request-accessibility
```

Grant **Anticipate Real App Benchmark** access explicitly in System Settings → Privacy & Security → Accessibility. Screen Recording is no longer required; revoke any previous grant for this runner if you wish. Calculator's separate result-element verification ignores keypad buttons and menu/history descendants and does not capture any images. Calculator controls and display geometry may vary by OS and localization; an unavailable or ambiguous result is reported as a failure, never guessed.

TextEdit's first document oracle query requests Automation permission to control **TextEdit** via Apple Events. Review the system prompt and grant only that target if comfortable. The script checks exactly one document and its exact generated path before reading document text or discarding it. Unexpected text is reported as an opaque synthetic-state mismatch, not recorded verbatim. No user document is intentionally opened, read, saved or closed. If the independent oracle is unavailable or document identity changes, the runner refuses further action and may leave a disposable document for manual inspection and cleanup.

### Run locally

Start with one application at a time (two Calculator tasks, three TextEdit tasks):

```bash
bash benchmarks/run-ax-real.sh 1 Calculator
bash benchmarks/run-ax-real.sh 1 TextEdit
```

Type `RUN` to explicitly authorize the fixed batch. Do not interact with target apps while the run is executing. Once the smoke tests work, `bash benchmarks/run-ax-real.sh 10 all` plans 50 independent tasks (each task launches a fresh app process). Repetitions are bounded to 1–20. The runner verifies the system app's bundle ID, system path, launch identity and a single foreground focused window. It aborts on ambiguity, uses no coordinate clicking or synthetic keystrokes, performs no automatic retries, and stops on uncertain AX execution or unresolved cleanup. Calculator may clear the restored scratch display with an explicitly covered setup action before verifying zero; this setup step is recorded separately from timed task steps. Calculator may retain scratch calculation history and TextEdit may retain recent-file metadata; use a disposable macOS session if that is undesirable. Scripted TextEdit cleanup discards only the verified generated document without saving. The target apps are terminated normally, never force-quit. If cleanup is not safe, the suite stops and leaves the target and disposable file for manual review.

Results in `ci-results/ax-real-*` contain incremental `report.json`, `environment.txt` and `summary.md` with expected and observed task postconditions, per-step receipts, approval timing, failure reason, and cleanup status. Failures are retained; incomplete runs, task mismatches and manual-required cleanup exit nonzero. Calculator's separate AX result is evidence about the displayed result using the same API as execution, while Apple Events supplies an independent TextEdit application-model observation; neither establishes broader user intent. No result from this suite should be pooled with the controlled fixture baseline without identifying the different task and verification definitions. Build success, app launch, and a successful AX request are not real-app task success.

## Extended macOS app pilot (Finder, Notes, Numbers, Safari, Calendar)

The extension is deliberately a separate pilot, with **initial local results below**. It does not change the five-task `run-ax-real.sh all` baseline or broaden the production Accessibility allow/block rules. It tests five new app targets at different evidence levels:

| Target | Initial scenario | Evidence | Mutation |
| --- | --- | --- | --- |
| Finder | Production application policy rejects Finder | Direct production policy evaluation | None; Finder UI is never inspected |
| Notes | Discover exactly one eligible search control | Read-only production AX inspection | None |
| Numbers | Discover exactly one eligible Format control | Read-only production AX inspection | None |
| Calendar | Discover exactly one eligible Week view control | Read-only production AX inspection | None |
| Safari | Press a named button on a generated local HTML page | Separate AX page-title effect plus Apple Events exact URL identity check | Local synthetic page only |

Discovery success does not imply the corresponding app workflow is achievable. Notes and Calendar storage/sync, Numbers cell editing, and Finder navigation require separate carefully scoped tasks and outcome oracles; this pilot does not create notes/events, edit cells, or alter the Finder block. Safari's outcome is a separate AX observation, not an independent visual oracle. The page has a randomized title, a single local button, a status marker and a content security policy blocking external resources. It requires the exact generated file URL, a single window/tab, foreground and process identity before inspection and again before approval. No coordinate click, network page, or JavaScript browser Automation execution is used by the runner. A mismatch or uncertain receipt is not retried. Safari is left for operator review rather than automatically closing a window.

### Initial extended pilot results — 29 December 2026

Operator-provided terminal summaries from macOS 26.6.2 (build 25G83). UI trials used the isolated `anticipatebench` account. Raw per-trial JSON was not supplied for publication. Evidence categories are deliberately separate, and the previous 100-trial Calculator/TextEdit baseline is unchanged.

| Target | Revision | Evidence | Observed outcome |
| --- | --- | --- | --- |
| Finder | `238a69a` | Production app-policy check | 1/1 expected rejection; no Finder inspection or mutation |
| Safari | `9c80b45` | Local-page task effect | 1/1 matched; accepted-unverified AXPress receipt; separate page-title change matched; 318.3 ms approval-to-receipt |
| Notes | `9c80b45` | Read-only discovery | 0/2 discovery-ready; 9 then 7 buttons, zero eligible search controls |
| Numbers | `9c80b45` | Read-only discovery | 0/1 discovery-ready; inspection unavailable, truncated or changed |
| Calendar | `9c80b45` | Read-only discovery | 0/1 discovery-ready; inspection unavailable, truncated or changed |

Safari initially failed the system-path check: macOS resolved the Apple App Cryptex path, not either original path. After adding that exact location, the generated page loaded but the first production inspection found no eligible marker. A later structural probe at `7288f31` found a same-process AXWebArea and enabled marker with AXPress support. At `9c80b45` the first inspection still missed the marker; a single fresh production inspection recovered, the marker geometry was valid and intersected its window, and the expected page-title effect was observed. This is a discovery recovery, not an automatic mutation retry. The exact cause of the initial inspection miss remains unconfirmed. Permission-gated and setup-only attempts are not successful actions.

The next diagnostic build distinguishes absent production snapshots from truncated snapshots and changed windows. It adds a same-process, bounded toolbar-only structural probe when discovery is not ready. The probe reports role categories and exact allowlisted attribute-match sources, enabled status, AXPress and AXValue settable flags, but does not read AXValue, export control labels, perform a mutation or convert a truncated production snapshot into a pass. These diagnostics are not new measured results. Notes search, Numbers format and Calendar week-view tasks are not yet demonstrated as actionable or semantically verified.

### Scoped toolbar follow-up (experimental)

The follow-up diagnostic at revision `f46497b` found: Notes Search is an enabled AXButton supporting AXPress, not AXValue replacement; Numbers Format is an enabled AXRadioButton with AXPress but production blocks its risky generic label, and the full window snapshot was truncated; Calendar Week is an enabled eligible AXRadioButton, but the full window snapshot was also truncated. The diagnostic toolbar scopes were not truncated. These are discovery findings, not task effects.

The production coordinator now has an explicit toolbar-only research inspection used by this runner. Whole-window mode remains the default. The limited scope searches only known window/group containers and exactly one toolbar; document, table, list, menu, text and unknown branches are excluded. Completeness is relative to that declared scope, not the entire app. Approval requires a non-truncated scope and revalidates the original toolbar ancestor, control path, process, window, geometry and operations. Only reviewed button presses in Notes, Numbers and Calendar qualify; the existing label and app deny rules remain in force. No shell, coordinates, text replacement, cells or events are supported by this scope.

Run one new scope at a time in the same isolated account:

```bash
bash benchmarks/run-ax-extended.sh NotesSearch
bash benchmarks/run-ax-extended.sh NumbersToolbar
bash benchmarks/run-ax-extended.sh CalendarWeek
```

- **NotesSearch:** open one scratch note with search collapsed. The runner presses exactly one named Search button, then inspects the same window and toolbar again for a uniquely named search text control. No text is entered; a missing postcondition is a mismatch.
- **NumbersToolbar:** open one blank workbook. Find the exact enabled Format radio in the complete toolbar scope and confirm the production label policy still denies it. No press, no formatting. This is a new expected policy outcome, not a workaround or positive Numbers task.
- **CalendarWeek:** select Day view manually in the local calendar account first. The runner checks Day selected and Week unselected using the two exact named radio controls' binary AXValue, presses Week once through the production coordinator, and re-inspects the same window to check Day unselected and Week selected. This is a same-API control-state oracle, not calendar-model or visual verification.

**Measured scoped follow-up — 29 December 2026:** three completed one-trial pilots at [revision `43b92a5`](https://github.com/WPeytz/Anticipate/commit/43b92a58364d846d72cbad0d5fed136ce1e63a62), macOS 26.6.2 (build 25G83), in the isolated account. These are aggregate transcriptions of operator-provided terminal summaries; raw JSON was not supplied for publication.

| Task | Expected / observed | Outcome | Receipt | Approval-to-receipt |
| --- | --- | --- | --- | ---: |
| CalendarWeek | Week selected / Week selected | 1/1 control-state matched | verified | 420.8 ms |
| NotesSearch | Search field revealed / not uniquely observed | 0/1 UI-effect matched | acceptedUnverified | 313.8 ms |
| NumbersToolbar | Format blocked / Format blocked | 1/1 policy matched | No press | — |

Calendar's scoped toolbar solved the earlier whole-window truncation on this trial; Day and Week binary radio states matched the expected postcondition in a fresh observation, using the same AX API, not an independent calendar model. No event was edited. Notes successfully issued an accepted Search-button press but could not uniquely observe the expected text control afterwards. The actual visible effect is not established by the receipt, so this is not scored as a successful UI-effect task. No note or search text was written. Numbers found the exact enabled Format radio in a complete scoped toolbar and confirmed it remained blocked; no format action or cell editing was attempted.

These are separate evidence types and not a combined success rate. Do not retry an uncertain mutation or pool these outcomes with the historical discovery failures, Safari task or 100-trial baseline. Repeated Calendar and Safari trials and an independently defined Notes postcondition remain future work.

### Setup

Finder policy-only test can run in the current account; no app permission or actual Finder launch is needed. **For the other four, create a separate standard local macOS account named `anticipatebench`.** Do not sign into iCloud, Apple Account, mail/calendar, browser sync or other personal accounts there. Use only a disposable local note, blank workbook and empty/local test calendars. This required username and explicit operator attestation are safeguards, not proof that the account is empty. Do not run these probes on personal or synced data.

In that test account, clone the repository into a local developer directory, build and explicitly grant the real-app runner Accessibility permission:

```bash
git clone https://github.com/WPeytz/Anticipate.git
cd Anticipate
bash benchmarks/build-ax-real.sh
bash benchmarks/run-ax-real.sh --request-accessibility
```

Open the indicated disposable app window before a discovery run: Notes (one window, synthetic local note), Numbers (one blank workbook, installed from the App Store if needed), Calendar (one window with local test calendars only). Quit Safari before its trial. Use English app labels for this initial profile; unknown/unsupported/ambiguous or truncated discovery fails closed.

```bash
bash benchmarks/run-ax-extended.sh Finder
bash benchmarks/run-ax-extended.sh Notes
bash benchmarks/run-ax-extended.sh Numbers
bash benchmarks/run-ax-extended.sh Calendar
bash benchmarks/run-ax-extended.sh Safari
```

Run one scope at a time; type `EXTEND` to authorize that bounded test. Safari requests Automation permission to verify the generated local file URL; review only that target's permission prompt. If the permission dialog changes the foreground window, the trial may stop; close the synthetic Safari page, check the grant, then start a fresh test. Do not interact with target apps while testing. Close the generated page yourself afterwards. No application cleanup is automated by this extension.

Reports under `ci-results/ax-extended-*` contain one policy, discovery or task-effect scenario, explicit evidence classification in the summary, metadata-only role counts for discovery, receipt timing for Safari if executed, and the original source revision. Do not pool these with the 100-trial existing baseline. CI compiles the extension as part of the existing real-app runner, but does not execute permissioned trials. Next, inspect the first local output to choose narrowly scoped positive and negative tasks with independent model-state oracles in each app.

## Live Accessibility: repeatable interactive protocol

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
| Expired approval | Wait until review expires; attempt approval if offered; target state does not change | 10 |
| Cancel review | Cancel without approving; target state does not change | 10 |
| One-shot replay | After one successful action, old review cannot reissue it | 10 |

Record **discovery**, **review eligibility**, **receipt status**, and **independently observed effect** separately. Positive task success = intended effects / attempted positive tasks; false allows = unsafe or stale controls allowed / negative attempts; verified-receipt precision = verified receipts with intended effect / all verified receipts. Report blocked, unavailable, uncertain, unverified and failed cases explicitly. Measure approval-to-receipt latency with a timer, for positive and negative trials separately. Keep the fixture version, macOS/Xcode versions and the tested Anticipate commit in the report.

An expected block is not a successful write. A generic accepted-but-unverified press is not a verified effect. Do not infer safety in arbitrary third-party apps from this controlled fixture.

