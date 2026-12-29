# Personalized next-app prediction benchmark

## Task

Predict the next distinct **foreground activation**, not the next process launch, user goal, or UI action. Only recorded app bundle identifiers, display names and timestamps are used. The existing bounded local activity log (up to 2,000 events) is the data source. Neither prediction nor evaluation triggers any action, accesses document contents, or sends data to a service.

Anticipate's two bundle identifiers are excluded; consecutive observations of the same app collapse to a single anchor (latest timestamp). Launch/resume, unknown bundle identifiers, backward timestamps and gaps greater than one hour between non-Anticipate visits break sessions. No transition is inferred across these boundaries. A forecast is suppressed when monitoring is paused or the latest eligible observation is more than one hour old.

## Models

- Frequency: empirical destination frequencies, excluding the current app.
- First-order Markov: empirical conditional frequencies given current app; backs off to frequency if no outgoing transition was observed.
- Personalized: interpolate global, first-order, current-app/time bucket, and previous/current-app counts. Time buckets are six-hour blocks on weekdays or weekends, using the local calendar/time zone and the last activation timestamp. Each interpolation uses weight n/(n+k), where n is the relevant transition count and k is 5, 8, and 5 respectively. Sparse contexts shrink toward broader distributions. These estimates are not calibrated and assign no mass to unseen destinations.

All parameters are fixed in advance. Ties are resolved by bundle identifier. No Foundation Models, external APIs or training service is required.

## Evaluation

Open the normal sandboxed Anticipate build on your own Mac; enable app observation if paused. Use your normal user account, not the isolated computer-use benchmark account. In **Intelligence → Next app prediction**, click **Run local benchmark** when there are at least 20 initial training transitions and 10 held-out transitions. Select **Copy aggregate results** to share only counts and aggregate metrics. No history file needs to leave the machine.

The initial training portion is floor(0.7 × eligible transitions). Each method predicts each remaining transition in order with the same prior data. Score before observing the destination, then update the model. This expanding-window replay reflects adaptation, not a frozen-model holdout or proof of real-time prospective accuracy. Test windows may include transitions in the same session and should not be treated as independent samples. Unseen destinations and abstentions are included in the denominator as misses.

- Top-1 and top-3: fraction of test transitions whose destination appears in the first one or three predictions.
- Mean reciprocal rank: average reciprocal rank of the actual app, zero if absent.
- Multiclass Brier score: mean sum of squared errors across predicted destinations and actual destination (lower is better). For an abstention, use an all-zero prediction vector, contributing 1; this is a designated scoring convention, not a valid probability distribution.
- Unseen destinations: actual app not previously observed as a training destination at the time of scoring.
- Abstentions: no eligible predicted destinations.

The retrospective report is an in-memory snapshot; run again for a new snapshot. The model is rebuilt from the retained history, so clearing history removes learned patterns. Prediction has no separate persistent model, and the copied summary contains no app names, timestamps or raw records.

## Regression tests and limitations

XCTest tests exercise chronology, session boundaries, unseen destinations, normalization, cold start, and a synthetic second-order sequence. Synthetic regression cases establish model behavior, not personal accuracy.

Retention bias, unrecorded periods, correlated repetitions, unobserved background activity, concept drift, and differing time zones can affect results. Compare against both baselines before claiming improvement. Do not interpret the replay as a prospective or population-wide result.

## First measured personal baseline — 29 December 2026

One operator-provided aggregate from William's normal Mac account, at the implementation revision [`52c170f`](https://github.com/WPeytz/Anticipate/commit/52c170f64a59db4b9243fe2b73ee0ebdadfe9552) (revision inferred from the preceding pull/build instructions; not included in the copied report). 262 eligible transitions: 183 initial training, 79 chronological test, 4 previously unseen destinations. No raw history, app identities, or per-trial predictions were provided.

| Model | Top-1 | Top-3 | MRR | Brier | Abstentions |
| --- | ---: | ---: | ---: | ---: | ---: |
| Frequency | 40/79 (50.6%) | 49/79 (62.0%) | 0.608 | 0.762 | 0 |
| First-order Markov | 30/79 (38.0%) | 50/79 (63.3%) | 0.542 | 0.771 | 0 |
| Personalized | 37/79 (46.8%) | 61/79 (77.2%) | 0.637 | 0.667 | 0 |

Personalized top-3 improved by 12/79 (15.2 percentage points) over frequency, and MRR and Brier also improved. Frequency retained the highest top-1 score (three more correct than personalized). MRR and Brier are as rounded by the application. This single-user, retrospective, adaptive replay is exploratory; no paired trial data or independent confidence interval is available, so statistical significance and generalization cannot be established. Do not select or tune a model using these results and then treat the same test history as independent evidence.

[Aggregate CSV](../benchmarks/results/next-app-replay-2026-12-29.csv).

## Prospective evaluation (protocol v1)

In the same Intelligence tab, enable **Live prediction evaluation → Record results**. Opt-in is off by default and persists across app launches, independently of suggestion settings. App monitoring must be enabled. Switch apps naturally; no actions are executed and no new permissions are needed. Stop recording using the toggle. Use **Copy live aggregate results** to share only aggregate counts, or **Reset live results** to stop and erase the aggregate. Clearing activity history also stops and resets live evaluation.

The observer receives an app activation, captures its notification arrival time before main-queue dispatch, freezes all three model distributions from retained history including that observation (minimum 20 eligible transitions), and timestamps issuance after computation. At the next distinct eligible activation, score the *frozen* distributions only if the notification arrived strictly after issuance. Then issue new distributions using the newly observed app. No future outcome is used to revise a scored prediction. This measures observed foreground activations, not the physical instant an app was opened or a user intent. Parameters stay fixed, while models adapt online using the same bounded history as before; no 70/30 split is used for live evaluation.

Only one pending forecast is retained in process memory; Anticipate's own activations do not replace or score it. Unknown identifiers, backwards timestamps, monitor launch/resume, gaps exceeding an hour, repeated anchors (which replace predictions), notifications captured at or before issuance, pause, opt-out and reset invalidate pending predictions. The next valid observation starts a new forecast when enough evidence exists. No historical outcomes are backfilled. Discarded predictions and initial cold-start observations are excluded from scored accuracy. All three methods share the same scored trials; unseen destinations and abstentions within those trials count as misses.

The local atomic JSON file `prediction-prospective-v1.json` contains protocol version, counts of issued/scored (via metric trial counts), discarded, unseen, and metric accumulators only. No app labels, timestamps, forecast distributions or raw records are persisted to this file. Unresolved forecasts from a previous process are reconciled as discarded on startup, never scored after relaunch. Invalid or unreadable aggregate files stop evaluation until explicitly reset; write errors stop recording. A single unresolved prediction may be shown until a new event or explicit stop invalidates it. The app's existing bounded activity log is unchanged. Normal and Accessibility builds maintain separate data folders.

Report at least the issued/scored/discarded counts and all three models' metrics. For the next pilot, predeclare a fixed stopping target (e.g. 300 scored transitions) and collect ordinary usage across multiple days. Do not pool prospective and replay metrics; repeated switches are correlated, and a single user's history is not a representative sample. This protocol does not independently verify app launch times or UI effects.

Regression tests exercise first-event issuance, unseen outcomes without leakage, self-exclusion, queued notifications, duplicate anchors, session boundaries, interruption, cold start and aggregate recovery. No prospective personal results have been measured yet.
