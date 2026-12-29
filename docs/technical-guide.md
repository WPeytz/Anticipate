# Anticipate

A native, privacy-first macOS context observer. **Version 0.8.0**

Version 0.8 adds a bounded macOS Accessibility inspector and explicitly approved, single-control UI execution to the existing v0.7 native-action platform. It never performs unapproved arbitrary UI actions.

## Run on your Mac

Requirements: macOS 13 Ventura or newer, Xcode 15 or newer for the deterministic baseline. For optional Apple Intelligence interpretation, build using Xcode 26 or newer with the Foundation Models SDK and run on macOS 26+ on a compatible Mac with the system model available. No packages, backend, API keys or Apple Developer Program subscription are needed for local running. The Apple Intelligence code is conditionally compiled and availability-checked.

1. Clone the repository or unzip the source archive.
2. Double-click `Anticipate.xcodeproj`.
3. Select the **Anticipate** scheme and **My Mac** destination.
4. For the standard sandboxed application choose **Anticipate**. For cross-app Accessibility choose **Anticipate Accessibility** (separate local research target, App Sandbox OFF). Press **⌘R**.
5. If Xcode asks about signing, choose **Sign to Run Locally** for the selected target. Keep the standard target sandbox and Calendar/User Selected File (Read Only) capabilities enabled. The research target intentionally has no sandbox as cross-app AX APIs are unsupported inside App Sandbox; do not remove the sandbox from the main target.

Quit the previous version before running v0.8. The standard target retains the original bundle ID, sandbox container, and history/notebook formats. The Accessibility target has a different bundle ID (`com.williampeytz.Anticipate.Accessibility`), its own preferences and separate local data directory (`~/Library/Application Support/Anticipate Accessibility Research/`). No previous data or files are automatically migrated to the research build. Do not run both targets simultaneously. The research build is for local experimentation, not a Mac App Store distribution build.

Alternatively, from the extracted Anticipate directory:

```bash
open Anticipate.xcodeproj
```

Build and launch from the command line:

```bash
xcodebuild -project Anticipate.xcodeproj -scheme Anticipate -configuration Debug -destination 'platform=macOS' -derivedDataPath .build build
open .build/Build/Products/Debug/Anticipate.app
```

## v0.8 — Accessibility-based computer use

### Select the appropriate build

Apple's assistive Accessibility APIs are incompatible with App Sandbox. The standard **Anticipate** scheme remains sandboxed; the separate **Anticipate Accessibility** scheme intentionally is unsandboxed with hardened runtime and uses its own app identity and storage. The new UI Control workspace explicitly announces this distinction. Only the research target compiles cross-app Accessibility calls (`AX_RESEARCH_BUILD`). The normal build cannot request trust or execute AX actions.

From the extracted directory, build locally with:

```bash
xcodebuild -project Anticipate.xcodeproj -scheme 'Anticipate Accessibility' -configuration Debug -destination 'platform=macOS' -derivedDataPath .build-ax build
open '.build-ax/Build/Products/Debug/Anticipate Accessibility.app'
```

Open **UI Control → Request permission**. Grant Accessibility access explicitly in System Settings → Privacy & Security → Accessibility. Click Check permission after granting; if macOS requires relaunching the locally signed app, quit and reopen it. The app does not modify TCC, auto-grant permissions, or prompt on launch. Revoke the grant after research if desired.

### Inspect, review, approve

1. Open a supported target application, e.g. Calculator or an editor with a named non-secure search field. In UI Control select Refresh running apps and choose one exact running app process. The list excludes system/security utilities, the Anticipate builds, terminal and script runners, certain password managers, and Finder (native folder opening still works).
2. Click **Inspect focused / main window**. This performs a bounded read-only traversal of only that window, with a four-second soft scan budget, 150 visited elements, depth nine, at most 32 children per element, and 40 visible named interactive controls. Results can be partial; inaccessible, hidden, secure, unnamed or unsupported controls are excluded or read-only. No screenshot, field values, document contents, background scanning or LLM transmission is used during inspection.
3. Choose an exact control from the list. Supported mutations are `AXPress` on enabled named buttons/checkable/disclosure controls, or `AXValue` replacement on enabled non-secure named text fields/text areas if writable. The app conservatively blocks sensitive/high-risk labels and common ambiguous button labels; label filtering is not proof of semantic safety. Only plain single-line user-entered text (1–500 chars) is allowed, and replacing non-empty content requires an explicit checkbox. It reads a selected field's bounded existing value only when preparing a text replacement, retaining it in the transient worker for stale-state checks.
4. Click **Review action…**. The resulting plan shows app bundle ID, PID, window title, exact element role/label/path, operation and exact replacement text if applicable. This is a separate, one-time, 90-second approval for a single UI mutation. **Approve one action** is the only execution trigger. Cancel discards the inspection and prepared state.
   Exception to user-facing name discovery: a TextEdit `AXTextArea` without a title, description or placeholder may receive a generated label based on its bounded, non-sensitive `AXIdentifier`. This label is explicitly marked as an identifier and is recomputed at execution; all existing approval and stale-state checks still apply. Other unnamed controls remain unsupported. If AXEnabled is explicitly unsupported or has no value for that identifier-backed TextEdit area, the worker requires a settable AXValue; an explicitly disabled element, unreadable/transport-error state or any other app/role remains ineligible. This exception is rechecked at execution.
5. Immediately before execution, recheck system trust, running process identity (PID, bundle ID, launch date, bundle path), window identity/title/frame, element identity, path, role, subrole, label, identifier, geometry, visibility/enabled state and supported operation. For text replacement, also re-read and compare the old field value with the reviewed baseline. Reject stale or changed targets without issuing the request.
6. View the receipt. A text action is verified only if exact replacement is read back on the same validated element. A checkable press is verified only if its same-element AXValue changes. For ordinary button presses, an AX acceptance or observed window change is not proof of the desired semantic effect; report Accepted · not verified. Timeouts/cannot-complete are reported as uncertain because the action may already have occurred. There is no automatic retry. Every attempt discards the AX tree; inspect again before another action.

A pending proactive suggestion with a typed target app also offers **Inspect UI…** in Intelligence. This only preselects a uniquely running suggested process; you must inspect and select a control yourself. Linked approval checks that the original suggestion remains pending, then records acceptance separately from the execution receipt. Use manually instead explicitly unlinks and requires reinspection. The app does not autonomously choose or sequence UI mutations; the v0.7 native executor remains available for approved app/document/folder opening.

### Safety and research boundary

The research build is not sandboxed and macOS Accessibility is a powerful grant. No attempt is made to bypass protections, password fields, permission dialogs, or app security. There is no coordinate clicking, keyboard injection, clipboard reading, shell, AppleScript, persistence of UI values, or automatic submission. The conservative label filter is not comprehensive or a security boundary: approved controls can still trigger app-specific effects or network requests by the target app. Use harmless test tasks, inspect the target yourself, and do not approve sensitive operations. Once a single approved AX request is issued, there is no reliable cancellation or rollback. The standard v0.7 native execution audit and intervention log retain their prior semantics.

The research app stores a separate `accessibility-audit.json` (up to 1,000 records, local JSON), containing only opaque plan/record IDs, operation type, status and timestamp. A durable attempt record must be saved before any UI mutation request. The final status distinguishes verified readback, accepted/unverified, uncertain, and failed. UI labels, window/app names, AX paths, and replacement or previous text are never saved in this audit or sent to a model. Clearing it requires explicit confirmation. No AX scan occurs in the background.

### Verify on a Mac

- Build the default scheme and verify UI Control explains the disabled sandbox capability; no AX prompt occurs. Build the research scheme separately and confirm its app identity and sandbox status in Signing & Capabilities.
- Deny permission and verify inspection is blocked; grant permission in System Settings and check status. Open Calculator, select the exact process, inspect the window, review a harmless named number button, and approve. Confirm the button changes Calculator's display, while the app accurately reports an ordinary press as accepted/unverified unless it can read back a checkable state.
- Inspect an editor's named empty text/search field. Enter non-sensitive test text and review; cancel once and verify no action. Approve on a fresh plan, confirm exact field readback. For nonempty text, explicitly allow replacement and verify stale field content is rejected if it changes between review and execution.
- Test process restart, window change/resize, selecting another app, disabled control, permission revoke and expired 90-second review. All must fail closed if the target or permission no longer matches. Do not test anything that sends messages, buys items, deletes data, or modifies system permissions via AX.
- For a linked suggestion, let it expire before approval and verify it rejects. Unlink and inspect manually to make a new plan.
- Confirm the audit contains metadata only. Clear audit and verify unrelated application history and notebook remain unchanged. The research data directory starts independently of the sandboxed app.

## v0.7 — Approved computer use

1. Enable proactive suggestions in Intelligence, select a policy, and wait for a supported suggestion. A test event starting in 15 minutes or a saved memory scoped to an observed application can provide a candidate. If the policy is cooling down, wait or use a new context.
2. Click **Review actions…** on the pending suggestion. The planner uses a typed application target derived from the intent, not a string generated by the language model:
   - Meeting preparation → open/activate the installed Calendar application.
   - Resume work → open/activate the observed app associated with the relevant memory.
   - Recurring workflow → open/activate the observed destination application.
3. Review the exact application bundle ID and local path. Optional: click **Add documents or folders** and explicitly select up to five local items in the native file chooser. Review the exact canonical paths and their resolved app/Finder handler. You can remove individual steps. No file is opened by the chooser itself.
4. Click **Approve & Execute** for that exact plan. View context is a separate option that only navigates within Anticipate. Cancel closes without approving.
5. The plan is preflight-validated, then actions execute serially via NSWorkspace. The assistant requests app activation or document/folder opening, and checks the returned running application's bundle ID. A successful handoff means macOS returned the intended running app, not that window focus or document contents were verified.
6. View the latest per-step results in the review sheet or the Computer use panel. Use Stop remaining actions in the sheet or menu bar to prevent further steps; it cannot cancel an OS request already issued, close opened apps, or roll back effects. A failed step stops subsequent steps. Disabling suggestions also requests a stop between steps.

### Approval boundaries and privacy

- Every review is a one-time UUID-bound plan tied to the exact pending suggestion and title; the approval expires after two minutes. Adding or removing a step creates a new plan ID and requires review. The pending suggestion and plan are checked again at approval; VS Code/Calendar switching can invalidate the context if a suggestion becomes stale.
- The allowlisted action types are open/activate an installed app, open a user-selected document, and open a user-selected folder with Finder. There is at most one app activation and five selected items per plan. No model output, note body or calendar title is used as a command, URL or file path.
- Only local file URLs are accepted. Documents have a narrow extension allowlist; executable/script/macro-enabled extensions, aliases, symlinks, app bundles, and packages are not supported. Obvious script-runner/installer document handlers are blocked. The exact app and item filesystem identity, canonical path and handler are revalidated before execution. This does not fingerprint document contents or prove the behavior of another app.
- The sandbox grants only read-only access to user-selected files. No persistent bookmarks, arbitrary file scanning, accessibility permission, screen recording, keyboard/mouse injection, AppleScript, shell commands, file modifications, web-form submission or network requests by Anticipate are introduced. A selected external app may behave according to its own configuration (including accessing the network or opening files); opening a file is not a guarantee of harmless contents.
- The executor writes a metadata-only audit record before issuing an OS request. If preflight or the audit write fails, no new OS step is started. Each confirmed handoff, failure or skipped step gets an outcome record when storage permits. A failure to confirm the handler does not prove that no side effect occurred. The current OS request may finish after a stop.
- The newest 1,000 audit records are saved atomically to `action-audit.json`. Records contain plan/suggestion IDs, step number, action type, status and timestamp; no file paths, names, bundle IDs, event titles or contents. Exact review targets and latest detailed receipts stay in app memory, not this file. Application activations are still observed by the existing app history. Clear Audit only deletes audit records, not user memories, intervention feedback or opened items.
- Intervention acceptance means the user accepted the suggestion (approved execution or chose View context), not that execution succeeded. The action audit is tracked separately. Corrupt audit data blocks execution until the user explicitly clears it.

### Native verification checklist

- Approve Calendar opening and confirm the target app starts or activates. Check the returned handoff receipt (not a screenshot verification).
- Add a harmless test PDF and ordinary folder. Inspect the paths, remove one step, approve, and verify only retained steps are issued in sequence.
- Cancel review, wait more than two minutes before approving, and let an underlying suggestion expire. Verify no stale/expired plan executes.
- Attempt an unsupported file/alias/package; it should not be added. Delete or replace a selected test file before approval; preflight should reject the changed target, before any action runs.
- Stop a multi-step plan after its first system request, verify no remaining steps are attempted, and inspect the audit. An already-issued request may still complete.
- Quit/relaunch; inspect the audit JSON for metadata only. Clear Audit and confirm application activity and memory files remain unchanged.
- Verify using the sandbox-enabled configuration. Actual NSWorkspace launches, selected-file handoffs, notifications and UI behavior require testing on the target Mac.

## v0.4 — Intent inference

Select **Intelligence**. The baseline uses current work-app context, recurring transitions, saved notes, and transient upcoming timed calendar events. It emits ranked hypotheses with the evidence used and a hand-designed strength score from 0 to 1:
- Prepare for an event in the next 60 minutes; near events and matching memory keywords score higher.
- Resume relevant work if a saved note matches the active work app.
- Review a recurring workflow if at least two direct transitions exist in history.

These are tentative hypotheses, not a calibrated model of true user intent. No screen recording, keystroke logging or external networking is introduced.

On supported Macs, **Analyze with Apple Intelligence** explicitly invokes the on-device Foundation Models system model. It receives only the currently visible hypotheses, candidate titles and evidence, not raw notebook bodies, calendar descriptions, or screen contents. Structured output selects a supported hypothesis category or no clear intent and provides a tentative interpretation and uncertainty. Its output is advisory only, stays in memory, and never controls the intervention decision. Changing candidate identity or title invalidates the displayed interpretation. If unavailable, the deterministic baseline continues to work.

## v0.5 — Proactive suggestions

1. Turn on **Proactive suggestion → Enabled** in Intelligence. This starts off; existing app/calendar source controls are independent.
2. Select Eager, Balanced, Conservative, or Adaptive.
3. When a supported candidate passes policy, it appears in the Intelligence panel and the Anticipate menu bar icon changes. Click Review suggestion from the menu bar to open the panel. Anticipate must remain running.
4. Optionally select Enable alerts; permission is requested from macOS only on this explicit action. New suggestions can send a generic local notification (no calendar title, app name or memory content in the alert). Notification delivery depends on system permission/Focus settings.
5. Review actions opens the explicit execution review; View context navigates only within Anticipate. Approval or View context records acceptance, while execution success is recorded separately in the action audit. Dismiss records explicit negative feedback. Snooze clears the pending suggestion and pauses new ones for 15 minutes. Unresolved suggestions expire when stale, when a timed event begins, when disabled, or after 20 minutes.

Context is refreshed on observation changes and every 30 seconds. Only one suggestion is pending at once. The engine considers candidates in ranked order, applies hard guards (enabled, timed event in progress, snooze, duplicate fingerprint, cooldown), then applies the policy threshold. Deduplication is session-local (up to 256 context fingerprints, six-hour retention), and last presentation time and snooze survive restarts. Choosing a different policy affects future offers; an existing pending suggestion retains the policy under which it was shown. Suggestions continue to work from calendar context even when application observation is paused; to stop all suggestions turn off Enabled.

Feedback records contain an opaque suggestion ID, event ID, timestamp, intent type, policy, evidence strength and outcome. They are stored in `intervention-feedback.json` (last 1,000 records, local JSON, not separately encrypted). No calendar titles, app names, note contents or contextual fingerprints are written to this log. If it is unreadable, new offers are blocked until the user explicitly clears it. Clear Feedback in Policy Lab removes the retained records, clears pending suggestions and resets adaptive feedback with a one-minute snooze.

## v0.6 — Intervention policy laboratory

Select **Policy Lab**. Run replay compares four policies across the same twenty synthetic labeled opportunities. The labels are manually designed for demonstration, not actual user-research labels. The evaluator honors busy state, deduplication and cooldown. Adaptive learns from labels only when the simulated policy actually showed the offer, approximating explicit accept/dismiss feedback.

- Eager: score threshold 0, 2-minute cooldown.
- Balanced: threshold 0.70, 10-minute cooldown.
- Conservative: threshold 0.85, 20-minute cooldown.
- Adaptive: starts at 0.70, 10-minute cooldown. After three explicit responses for a given kind, adjusts the threshold using `0.70 + (0.5 - smoothedAcceptance) * 0.40`, clamped to 0.55–0.90. Beta(2,2) smoothing uses (accepted + 2)/(explicit responses + 4).

Expected fixture counts, independently calculated from the specified rules:

| Policy | Helpful shown | Unwanted shown | Helpful missed | Unwanted avoided | Illustrative utility |
|---|---:|---:|---:|---:|---:|
| Eager | 9 | 8 | 0 | 3 | 1.0 |
| Balanced | 8 | 5 | 1 | 6 | 2.5 |
| Conservative | 3 | 0 | 6 | 11 | 0.0 |
| Adaptive | 8 | 4 | 1 | 7 | 3.5 |

Precision = helpful shown / shown. Recall = helpful shown / helpful opportunities. Utility = helpful shown − unwanted shown − 0.5 × helpful missed (illustrative, no empirically established utility weights). These expected numbers are assertions in the XCTest fixtures; native test execution still needs a Mac.

Live feedback is displayed separately. Presented means queued in the app, not confirmed viewed. Acceptance rate is accepted / (accepted + dismissed) among retained explicit responses. Snoozed, expired and unresolved items are not negative labels. A real user study would need ground truth, randomized policies, consent, and analysis of missing responses; real precision or recall cannot be inferred from this log.

## Contextual memory

Select **Memory** in the top navigation.

- **New memory:** Write a title and optional detail. Save it as a General note or scope it to an observed application. By default, the editor selects the current/last work app, if one is available. You can change this before saving.
- **Relevant now:** The retrieval engine recalls up to three notes. App-specific notes match their exact application key, while general notes are matched using normalized, case-insensitive keywords from your current work app and/or the featured timed calendar event (ongoing or next). Calendar-based matching is possible only when the calendar is connected. App scope outranks a normal keyword match; title terms count more than detail terms. This is deterministic keyword retrieval, not multilingual semantic embeddings or model inference.
- **Work app context:** While Anticipate is frontmost, recall uses the most recent other app from the current recording session, if available. Pausing app monitoring clears the live app context. It does not erase historical patterns or disable the independent Calendar connection.
- **Activity patterns:** Counts the most observed apps from the retained history and direct app switches repeated at least twice from the selected work app. Transitions across launch/resume boundaries, Anticipate itself, or gaps longer than 30 minutes are excluded. Counts are evidence about the log, not time spent or predicted intent.
- **Saved memories:** Search, edit, or delete user-authored notes. Notes are limited to 500 (100-character titles, 4,000-character details); the app does not silently evict notes at capacity. Clear Memories requires confirmation.
- **Storage:** Saved notes live in `memory-notes.json` in the same Application Support folder as the app-activity log. Writes are atomic and invalid/corrupt notes are not silently overwritten. Only explicit user-authored notes and chosen app scope are saved there. The file is local JSON, not separately encrypted; don't enter passwords or secrets. Automatic patterns are recomputed from existing history and are not written to a separate file.

Clear History deletes application observations and their derived patterns; it does not delete user-authored notes. Clear Memories deletes notebook entries without clearing app history or disconnecting Calendar. Calendar titles are used only transiently when ranking notes; neither calendar events nor retrieval results are automatically stored.

## Calendar awareness

1. Click **Connect Calendar** in the dashboard.
2. Approve access in the macOS permission dialog. On macOS 14+, EventKit requires full access even to read calendar events; macOS 13 uses the earlier authorization API. Anticipate never writes calendar events.
3. View the current timed event (if one is in progress), otherwise the next timed event and its countdown. The schedule shows up to five other current/upcoming events within the next seven days, including all-day events.
4. Use the refresh button to reload immediately. The panel also refreshes on calendar changes, app activation, and every minute.
5. Click **Disconnect** to stop reads and discard all calendar snapshots from app memory. Reconnection is automatic on relaunch only after a prior opt-in and if system permission remains granted. Disconnecting does not revoke the OS permission; use System Settings → Privacy & Security → Calendars for that.

The calendar toggle is independent of **Pause apps**. Use both controls if you want to stop both context sources. The app does not fetch calendar events before opt-in. If access is denied or revoked, it clears the calendar context and shows recovery instructions.

## Application monitoring (unchanged)

- Uses `NSWorkspace.frontmostApplication` for the initial snapshot and `NSWorkspace.didActivateApplicationNotification` for app switches.
- Displays the current application's name, icon, bundle identifier, and observation time.
- Shows a searchable activity history with Today / All filters and simple event counts.
- Detects process changes, ignoring consecutive duplicate activation notifications.
- Logs the initial app on launch and the current app on resume, separately labeled from app switches.
- Persists up to 2,000 events in an atomic JSON file; restarts preserve history.
- Pause/resume disables/re-enables observation and saves the paused preference across launches. Shortcut: ⇧⌘P.
- Clear History deletes saved events only after confirmation.
- Storage errors appear in the dashboard. Unreadable data is not automatically overwritten; the user can explicitly clear the log to recover.

## Privacy

Application monitoring begins when the app is launched, unless it was previously paused. Calendar monitoring is off until explicitly connected. Anticipate itself is included in the observed applications. Closing the window may leave the app running; quit with **⌘Q** to stop monitoring.

Calendar event snapshots contain only an in-memory occurrence identifier, title, start/end times, and an all-day flag. Calendar names, notes, attendees, locations, links and reminders are not collected into snapshots. Calendar titles and dates are not written to the activity JSON or other app-owned storage. Events are read from all calendars available through the system EventKit store.

The application log holds only event IDs, app names, bundle identifiers, event timestamps, and event type (launch, activation, resume). Process IDs and icon images are not saved. There is no network connection by Anticipate, continuous screen recording, keystroke logging, browser history collection, or unapproved execution. In the research target only, one selected window title and its control labels are inspected on explicit request and held transiently. Opening approved external apps can trigger their own behavior.

The standard app is sandboxed by default. Its local log should be located at:

```
~/Library/Containers/com.williampeytz.Anticipate/Data/Library/Application Support/Anticipate/context-events.json
```

The exact location is resolved via Foundation's Application Support directory API. For the separately identified Accessibility research build, the path is `~/Library/Application Support/Anticipate Accessibility Research/context-events.json`. The JSON is not separately encrypted; macOS's local file protection applies. The log can reveal which apps you use and when. Pause or clear history whenever needed.

## Project structure

```
Anticipate.xcodeproj/       Native project and shared scheme
Anticipate/
  AnticipateApp.swift       App lifecycle and keyboard shortcut
  DashboardView.swift       Native SwiftUI dashboard
  ActivityMonitor.swift     NSWorkspace observation and recording state
  ContextEvent.swift        Minimal Codable event schema
  ContextStore.swift        Local persistence and retention
  CalendarContext.swift     Immutable event snapshot and schedule logic
  CalendarMonitor.swift     Opt-in EventKit authorization and refresh lifecycle
  CalendarContextView.swift Native calendar panel
  MemoryContext.swift       Pure keyword recall and application pattern algorithms
  MemoryStore.swift         Atomic local note storage
  MemoryNotebook.swift      Observable notebook state
  MemoryDashboardView.swift Native memory panel and note editor
  IntentEngine.swift         Deterministic intent hypotheses
  OnDeviceIntentModel.swift  Optional Apple Intelligence interpretation
  InterventionPolicy.swift  Decision rules and feedback metrics
  IntelligenceCoordinator.swift Observation, intervention and notifications
  InterventionStore.swift   Atomic metadata-only feedback storage
  PolicyLab.swift           Repeatable synthetic policy replay
  IntelligenceView.swift    Hypotheses, suggestions and settings
  PolicyLabView.swift       Synthetic and live evaluation dashboard
  ComputerActionPlan.swift  Typed actions and exact approval guard
  NativeComputerExecutor.swift Native NSWorkspace handoffs and target validation
  ComputerUseCoordinator.swift Review, one-shot approval and sequential execution
  ComputerUseView.swift     Approval sheet, receipts and audit UI
  ActionAuditStore.swift    Metadata-only execution audit
  AccessibilityPlan.swift   Typed AX actions, approval guards and audit storage
  AccessibilityWorker.swift Serial, bounded AX inspection and verified execution
  AccessibilityCoordinator.swift Permission, inspection and one-step approval state
  AccessibilityStudioView.swift AX target/browser/review UI
  AnticipateStorage.swift   Separate sandbox and research data paths
  AnticipateAX.entitlements Research-only entitlements (no sandbox)
  Info.plist                Calendar permission explanations
  Assets.xcassets/          App icon
  Anticipate.entitlements   App Sandbox and calendar entitlement
AnticipateTests/
  ContextStoreTests.swift   Five isolated persistence tests
  CalendarContextTests.swift Six calendar context tests
  MemoryContextTests.swift  Seven recall and pattern tests
  MemoryStoreTests.swift    Five notebook persistence tests
  IntentEngineTests.swift   Seven intent tests
  InterventionPolicyTests.swift Eight policy and replay tests
  InterventionStoreTests.swift Four feedback storage tests
  ComputerActionPlanTests.swift Eight approval guard tests
  ActionAuditStoreTests.swift Four audit storage tests
  AccessibilityPlanTests.swift Seven pure approval and safety tests
  AccessibilityAuditTests.swift Three audit tests
```

## Verification

Run the 64 storage, calendar, memory, intent, policy, feedback, action-plan and Accessibility approval/audit tests in Xcode with **⌘U**, or:

```bash
xcodebuild -project Anticipate.xcodeproj -scheme Anticipate -destination 'platform=macOS' -derivedDataPath .build test
```

Manual acceptance checklist:
1. Launch the application: it shows the current app and a session-start event.
2. Switch to Finder, Safari and back to Anticipate: the history records each activation and the current app changes.
3. Switch rapidly between apps; check event ordering and that duplicate notifications are not recorded consecutively for the same process.
4. Pause monitoring, switch apps, return: there are no new events. Resume: a resume event appears.
5. Quit and reopen: historical events persist. Repeat while paused to verify that the paused preference persists.
6. Search and toggle Today / All; clear history and confirm the log is empty. Switch apps again to verify new collection.
7. Test both Light and Dark appearances.
8. Confirm the calendar panel starts disconnected on a fresh install and does not prompt until Connect Calendar is clicked.
9. Grant calendar permission, verify the next timed event and countdown against Calendar, including an ongoing event and an all-day event. Add or edit a test event in Calendar and verify it refreshes.
10. Disconnect, confirm no calendar data appears, then quit/relaunch to ensure it remains disconnected. Reconnect and verify that the opt-in survives a relaunch.
11. Deny/revoke calendar access in System Settings, return to Anticipate, and verify the data clears and recovery instructions are shown.
12. Verify that app monitoring controls do not change calendar connection state, and that calendar disconnect does not delete app history.
13. Inspect the JSON history: calendar event titles, contact information and meeting links must not appear.
14. Open Memory and create a note scoped to Safari; switch to Safari, then back to Anticipate. The note should appear under Relevant now. Switch to a different work app and verify it is not recalled.
15. Create a general note with a meaningful keyword from a test calendar event. Connect Calendar and verify the note is recalled; disconnect and verify the match disappears (unless the work app also matches).
16. Use two apps in alternating order more than twice, then return to Anticipate. Verify repeated switches appear only where direct events exist, and clear the activity log to verify patterns are removed.
17. Edit, search, delete, restart and verify the notebook persists. Clear Memories and inspect the activity log to ensure note deletion leaves app history untouched.
18. Pause application observation and verify the live app context disappears while historic counts and notes remain.
19. Create a test calendar event starting in 15 minutes. Connect Calendar and verify the preparation hypothesis has a score of at least 0.88. Enable Balanced intervention and observe the suggestion and menu bar indicator. Use View context and verify only in-app navigation occurs; use the v0.7 action-review checklist separately.
20. Test Dismiss and Snooze on different contexts. Verify cooldown, no duplicate prompt for a recently seen fingerprint, and no new offer when an enabled timed event is in progress.
21. Enable optional notifications, grant or deny permission, and check a newly eligible suggestion. Generic notification content should contain no private context. Disable alerts and verify menu bar suggestions still work.
22. Run replay, compare all four policy fixture counts against the table above, and confirm the synthetic run does not change real feedback.
23. Inspect the real feedback log for metadata only; restart and verify retained feedback and preferences. Clear Feedback and check that application and memory files remain unchanged.
24. On a supported macOS 26+ Mac with the Foundation Models SDK, click Analyze with Apple Intelligence on available hypotheses and verify structured advisory content. On an unsupported Mac the button is disabled and the deterministic baseline still runs.

Validation status: project structure, references, asset metadata, and archive integrity were checked in a Linux workspace. Xcode, AppKit and the macOS SDK were unavailable there, so compilation, XCTest execution, live application monitoring, real Calendar and notification behavior, Foundation Models inference, NSWorkspace action handoffs with sandbox file selection, real Accessibility authorization/tree/readback and execution, and visual inspection must still be verified on a Mac. The synthetic expected counts were independently computed from the policy specifications and checked against the fixture source; they are not native test execution.

## Next milestone

Next: validate both native build schemes on a Mac, then benchmark Accessibility coverage and execution/readback reliability using harmless tasks. Evaluate real user utility separately from AX request acceptance. A multi-step UI agent would require fresh inspection and explicit approval at each mutation boundary.
