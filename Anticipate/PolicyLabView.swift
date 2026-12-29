import SwiftUI

@MainActor
struct PolicyLabView: View {
    @ObservedObject var coordinator: IntelligenceCoordinator
    let accent: Color
    @State private var showClear = false
    @State private var showFixtures = false
    @State private var results = InterventionPolicy.allCases.map { PolicyLab.run(policy: $0) }

    private var metrics: InterventionMetrics { InterventionMetrics(events: coordinator.feedback) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Policy lab").font(.system(size: 27, weight: .semibold))
                    Text("Compare when to intervene without treating every prediction as a reason to interrupt.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    results = InterventionPolicy.allCases.map { PolicyLab.run(policy: $0) }
                } label: { Label("Run replay", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).tint(accent)
            }

            simulationPanel
            if showFixtures { fixturesPanel }
            livePanel
            recentPanel
        }
        .alert("Clear intervention feedback?", isPresented: $showClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear feedback", role: .destructive) { coordinator.clearFeedback() }
        } message: {
            Text("This deletes the retained intervention records and resets adaptive feedback. Application history and saved memories are unaffected. Suggestions pause for 1 minute.")
        }
    }

    private var simulationPanel: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Controlled policy comparison").font(.title2.weight(.semibold))
                Spacer()
                Text("Synthetic · \(PolicyLab.scenarios.count) opportunities")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Every policy replays the same labeled synthetic opportunities in chronological order. The adaptive policy sees labels only after it shows a suggestion.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Policy")
                    Text("Helpful shown")
                    Text("Unwanted shown")
                    Text("Helpful missed")
                    Text("Precision")
                    Text("Recall")
                    Text("Utility")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                Divider()
                ForEach(results) { result in
                    GridRow {
                        HStack(spacing: 5) {
                            Text(result.policy.label).font(.callout.weight(.medium))
                            if result.policy == coordinator.policy {
                                Circle().fill(accent).frame(width: 7, height: 7)
                                    .accessibilityLabel("Current policy")
                            }
                        }
                        Text("\(result.helpfulShown)").foregroundStyle(.green)
                        Text("\(result.unwantedShown)").foregroundStyle(.orange)
                        Text("\(result.helpfulMissed)")
                        Text(percent(result.precision))
                        Text(percent(result.recall))
                        Text(result.utility.formatted(.number.precision(.fractionLength(1))))
                    }
                    .font(.callout.monospacedDigit())
                    if result.id != results.last?.id { Divider() }
                }
            }

            Text("Precision = helpful shown / all shown. Recall = helpful shown / all helpful opportunities. Illustrative utility = helpful shown − unwanted shown − 0.5 × helpful missed.")
                .font(.caption).foregroundStyle(.secondary)

            HStack {
                Text("Synthetic labels are illustrative, not empirical evidence of real-world helpfulness.")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button(showFixtures ? "Hide scenarios" : "View scenarios") { showFixtures.toggle() }
            }
        }
        .intelligencePanel()
    }

    private var fixturesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Replay opportunities").font(.title2.weight(.semibold))
            ForEach(Array(PolicyLab.scenarios.enumerated()), id: \.offset) { _, scenario in
                HStack {
                    Text("+\(Int(scenario.time / 60)) min")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 78, alignment: .leading)
                    Text(scenario.kind.label).font(.callout)
                    Spacer()
                    Text(scenario.score.formatted(.number.precision(.fractionLength(2))))
                        .font(.caption.monospacedDigit())
                    Text(scenario.busy ? "Busy" : "Available")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(width: 70, alignment: .trailing)
                    Text(scenario.helpful ? "Helpful" : "Unwanted")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(scenario.helpful ? Color.green : Color.orange)
                        .frame(width: 70, alignment: .trailing)
                }
            }
        }
        .intelligencePanel()
    }

    private var livePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Real feedback").font(.title2.weight(.semibold))
                Spacer()
                Text("Retains up to \(InterventionStore.capacity) records")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                metric("Presented", "\(metrics.presented)")
                metric("Accepted", "\(metrics.accepted)")
                metric("Dismissed", "\(metrics.dismissed)")
                metric("Acceptance", percent(metrics.explicitAcceptanceRate))
            }
            Text("Acceptance uses accept / (accept + dismiss) among retained explicit responses. Snoozed: \(metrics.snoozed). Expired: \(metrics.expired). Presented means queued for display, not proof it was seen. Acceptance is a response proxy, not measured precision or recall.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("By intervention policy").font(.headline)
            ForEach(InterventionPolicy.allCases) { policy in
                let stats = InterventionMetrics(events: coordinator.feedback.filter { $0.policy == policy })
                HStack {
                    Text(policy.label).font(.callout.weight(.medium))
                    Spacer()
                    Text("\(stats.presented) presented · \(stats.accepted) accepted · \(stats.dismissed) dismissed")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(percent(stats.explicitAcceptanceRate))
                        .font(.callout.monospacedDigit())
                        .frame(width: 54, alignment: .trailing)
                }
            }
            Text("Policies are selected by you, not randomized. Differences between live totals are observational.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .intelligencePanel()
    }

    private var recentPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Intervention log").font(.title2.weight(.semibold))
                Spacer()
                Button("Clear feedback") { showClear = true }
                    .disabled(coordinator.feedback.isEmpty && !coordinator.feedbackNeedsReset)
            }
            if let error = coordinator.feedbackError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if coordinator.feedback.isEmpty {
                Text("No real interventions recorded yet. Enable proactive suggestions in Intelligence.")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(Array(coordinator.feedback.reversed().prefix(12))) { event in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.kind.label).font(.callout.weight(.medium))
                            Text("\(event.policy.label) · strength \(event.score.formatted(.number.precision(.fractionLength(2))))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(event.outcome.rawValue.capitalized).font(.caption.weight(.medium))
                        Text(event.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            Label("Only timestamp, category, policy, score, outcome and opaque record IDs are saved.", systemImage: "lock")
                .font(.caption).foregroundStyle(.secondary)
        }
        .intelligencePanel()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    private func percent(_ value: Double?) -> String {
        value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—"
    }
}
