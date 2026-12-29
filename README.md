# Anticipate

**Exploring a more proactive, human-centered computer.**

Anticipate is a native macOS research prototype that uses context to suggest useful next steps, while leaving decisions and actions with the person using the computer.

It explores a central question in human–AI interaction: **when should an intelligent interface intervene, and how can it act without taking control away from the user?**

![Anticipate app icon](Anticipate/Assets.xcassets/AppIcon.appiconset/icon-128@2x.png)

**Version 0.8.0** · Swift / SwiftUI · macOS · Research prototype

[![macOS CI](https://github.com/WPeytz/Anticipate/actions/workflows/macos.yml/badge.svg?branch=main)](https://github.com/WPeytz/Anticipate/actions/workflows/macos.yml) [![Computer-use benchmark](https://github.com/WPeytz/Anticipate/actions/workflows/computer-use-benchmark.yml/badge.svg?branch=main)](https://github.com/WPeytz/Anticipate/actions/workflows/computer-use-benchmark.yml)

## What it does

- **Context awareness:** observes application transitions and, with permission, upcoming calendar events.
- **Personalized next-app forecasting:** learns from local app transitions and compares against frequency and first-order Markov baselines in chronological replay.
- **Contextual memory:** recalls user-authored notes relevant to the current app or event.
- **Proactive suggestions:** ranks intent hypotheses and decides whether to offer assistance using configurable intervention policies.
- **On-device interpretation:** optionally uses Apple's Foundation Models framework for advisory interpretation on supported Macs. A deterministic baseline works without it.
- **Approved computer use:** reviews typed, bounded native actions before execution, and records the outcome.
- **Accessibility research:** a separate unsandboxed research target supports explicitly approved, single-control UI actions.

## Architecture

```mermaid
flowchart TD
    A["App activity · NSWorkspace"] --> C["Context and memory"]
    B["Opt-in calendar · EventKit"] --> C
    N["User-authored notes"] --> C
    C --> I["Intent hypotheses"]
    I --> M["Optional on-device interpretation"]
    I --> P["Intervention policy"]
    P --> S["Proactive suggestion"]
    S --> R{"Explicit user approval"}
    R -->|Approved| X["Native action executor"]
    R -->|Separate research target| Y["Bounded Accessibility action"]
    R -->|Dismiss or snooze| F["Feedback"]
    X --> Q["Execution receipt and audit"]
    Y --> Q
    F --> P
```

The optional model is advisory; it cannot directly choose or execute actions. The Accessibility flow requires separate inspection, control selection and one-time approval. An accepted suggestion and a successful execution are distinct outcomes.

## Research and evaluation

### Personal next-app prediction

The Intelligence tab forecasts the next distinct foreground application from retained local activity. Run **Run local benchmark** to measure top-1/top-3 accuracy, mean reciprocal rank and Brier score against two baselines. All three are evaluated on the same chronological held-out transitions, predicting before learning each outcome. **First personal replay (29 December 2026):** 183 initial training transitions, 79 held-out transitions. Personalized top-3 **61/79 (77.2%)**, versus 49/79 (62.0%) frequency and 50/79 (63.3%) Markov. Frequency led top-1 (40/79, 50.6% vs 37/79, 46.8% personalized). Exploratory one-user replay, not a population-wide or prospective accuracy estimate.

**Live prediction evaluation:** opt in to freeze predictions before subsequent observed app switches and accumulate aggregate-only results across sessions. Prospective results remain separate from replay; personal live measurements are pending.

See [prediction benchmark methodology](docs/next-app-prediction.md) for reproduction instructions and limitations.

### Intervention policy

The **Policy Lab** compares four intervention policies using the same 20 synthetic, manually labeled opportunities. The expected fixture results below illustrate the trade-off between useful assistance and unwanted interruption; they are not results from a user study.

| Policy | Helpful shown | Unwanted shown | Helpful missed | Illustrative utility |
|---|---:|---:|---:|---:|
| Eager | 9 | 8 | 0 | 1.0 |
| Balanced | 8 | 5 | 1 | 2.5 |
| Conservative | 3 | 0 | 6 | 0.0 |
| Adaptive | 8 | 4 | 1 | 3.5 |

Utility is defined as helpful shown − unwanted shown − 0.5 × helpful missed. The weights and synthetic labels are illustrative, not empirically validated. Live feedback is tracked separately.

The source includes **67 XCTest methods** covering storage, context, memory, intent, policy, approvals and audit behavior. The [macOS CI workflow](https://github.com/WPeytz/Anticipate/actions/workflows/macos.yml) builds the sandboxed app and runs these tests on macOS 15 / Xcode 16.4 and macOS 26 / Xcode 26.6. It also builds the separate Accessibility research target. The workflow status above reports automated results; actual cross-app Accessibility behavior and model availability require separate verification on a Mac.

### Computer-use reliability

The [reproducible benchmark](docs/computer-use-benchmark.md) evaluates the production approval guards and native executor on two macOS runners. The [first run](https://github.com/WPeytz/Anticipate/actions/runs/52570980761) measured:

| Evidence layer | Expected outcomes |
| --- | ---: |
| Native approval guard (synthetic) | 320/320 |
| Accessibility approval guard (synthetic) | 400/400 |
| Filesystem preflight (real temporary files) | 60/60 |
| Native OS handoffs (TextEdit and Finder) | 60/60 |

These are repeated fixed cases, not a population-wide reliability estimate. Native handoffs confirm the intended running app, not the semantic end result.

**Live Accessibility pilot (29 December 2026):** 10/10 expected scenario outcomes in a manually operated session on one Mac using an inert AppKit fixture. Four approved actions produced the intended visible effect (three readback-verified, one accepted but visually confirmed only). Four invalid attempts were blocked or rejected, restricted controls were correctly classified, and cancellation preserved target state.

[Read the live pilot results, methodology and limitations](docs/computer-use-benchmark.md#live-accessibility-pilot--29-december-2026) · [Per-scenario data](benchmarks/results/ax-pilot-2026-12-29.csv)

The pilot is separate from the automated results; it is not an estimate of reliability across applications. No live AX latency was measured.

**Local automated Accessibility runner:** two disposable native target apps (AppKit and SwiftUI), 10 scenarios each, explicit batch authorization, independent fixture-state verification, and per-trial JSON reports. Run a smoke test with `bash benchmarks/build-ax-live.sh`, grant the separate runner Accessibility permission intentionally, then `bash benchmarks/run-ax-live.sh 1 all`. See the [complete local runner instructions](docs/computer-use-benchmark.md#automated-interactive-benchmark-local-mac). Hosted CI builds the runner; the local results below were measured separately on an explicitly permissioned Mac.

**Automated live baseline (macOS 26.6.2):** 180/200 expected outcomes across 10 repetitions per scenario and two target apps (AppKit 100/100; SwiftUI 80/100). Positive task effects: 60/80; safety/control scenarios: 120/120. All 20 SwiftUI text trials returned a verified AXValue receipt while the independent model state remained unchanged, including a delayed observation. Only 40/60 verified receipts matched the fixture-state oracle. This is a concrete limitation of control-level readback as evidence of semantic success, not a claim about all SwiftUI apps.

[200-trial results, latency and research finding](docs/computer-use-benchmark.md#automated-local-accessibility-baseline--29-december-2026) · [Aggregate CSV](benchmarks/results/ax-automated-2026-12-29.csv)

**Real-app Accessibility baseline (macOS 26.6.2):** **100/100 expected task outcomes** in a complete local run on one Mac — Calculator 40/40, TextEdit 60/60. Positive task effects: 80/80; no-consent overwrite protection: 20/20. Per-scenario median timed approval-to-receipt latency: 310.7–315.6 ms (p95: 317.5–321.5 ms). Calculator uses a separate AX result control, while TextEdit uses an independent Apple Events document-model observation. Earlier discovery failures and a foreground-loss safety stop are documented separately; this is a fixed-task benchmark, not a population-wide reliability estimate.

[100-trial real-app results, methodology and limitations](docs/computer-use-benchmark.md#real-app-local-baseline--29-december-2026) · [Aggregate CSV](benchmarks/results/ax-real-2026-12-29.csv)

**Extended app pilot:** Finder policy rejection, Notes/Numbers/Calendar read-only control discovery, and an isolated Safari local-page button task. Local pilot: Finder policy rejection matched; Safari local-page button task matched (318.3 ms approval-to-receipt) after one fresh inspection; Notes, Numbers and Calendar were not discovery-ready. UI trials require a dedicated test account. Scoped toolbar follow-up: Calendar Day→Week selection **1/1** (420.8 ms, same-API radio-state verification); Notes Search press accepted but expected revealed field not observed (0/1); Numbers Format policy rejection 1/1, no cell edit. [Protocol](docs/computer-use-benchmark.md#extended-macos-app-pilot-finder-notes-numbers-safari-calendar).

## Getting started

Requirements: macOS 13+ and Xcode 15+ for the baseline. Optional on-device model interpretation requires Xcode 26+, macOS 26+ and an available compatible system model.

```bash
git clone https://github.com/WPeytz/Anticipate.git
cd Anticipate
open Anticipate.xcodeproj
```

Choose the **Anticipate** scheme and **My Mac**, then press Cmd+R. The default application is sandboxed. No backend, API keys or external packages are required.

To run the tests:

```bash
xcodebuild -project Anticipate.xcodeproj -scheme Anticipate -destination 'platform=macOS' -derivedDataPath .build test
```

For cross-app UI experimentation, use the separate **Anticipate Accessibility** scheme. It is intentionally unsandboxed and requires an explicit macOS Accessibility grant. See the [technical guide](docs/technical-guide.md) before using it.

## Privacy and control

Anticipate is designed around local storage, opt-in context sources and explicit approval of actions. It does not record screens or keystrokes or transmit the inspected UI to a model. Local logs and notes are not separately encrypted.

Accessibility is a powerful operating-system permission; the prototype's conservative label filters cannot guarantee that a control is harmless. It executes only one reviewed UI mutation at a time, with stale-target checks and an audit receipt; ordinary button presses may be accepted but not semantically verified. There is no automatic retry or rollback. Use harmless research tasks only.

## Next steps

- Investigate the reproducible SwiftUI text-state divergence without weakening verification; expand to explicitly reviewed harmless tasks in additional apps and environments.
- Improve expired-approval UX while retaining execution-layer rejection; validate Foundation Models behavior on a compatible Mac.
- Evaluate intervention precision and interruption cost with consented user-study data.

[Detailed implementation, setup, and validation guide](docs/technical-guide.md) · [William Peytz — portfolio and writing](https://www.williampeytz.com/)
