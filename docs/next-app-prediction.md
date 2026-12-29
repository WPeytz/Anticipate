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

The report is an in-memory snapshot; run again for a new snapshot. The model is rebuilt from the retained history, so clearing history removes learned patterns. Prediction has no separate persistent model, and the copied summary contains no app names, timestamps or raw records.

## Regression tests and limitations

XCTest tests exercise chronology, session boundaries, unseen destinations, normalization, cold start, and a synthetic second-order sequence. Synthetic regression cases establish model behavior, not personal accuracy.

There is no personal benchmark result at implementation time. The user must run it on their own recorded history. Retention bias, unrecorded periods, correlated repetitions, unobserved background activity, concept drift, and differing time zones can affect results. Compare against both baselines before claiming improvement. For a stronger study, freeze parameters and collect a new prospective test period with predictions logged before app switches, with explicit opt-in and aggregate-only reporting.
