import AppKit
import SwiftUI

@MainActor
struct IntelligenceView: View {
    @ObservedObject var coordinator: IntelligenceCoordinator
    let accent: Color
    @State private var showApproval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Intelligence").font(.system(size: 27, weight: .semibold))
                    Text("Evidence-based intent hypotheses and controlled intervention.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button { coordinator.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            }
            suggestionPanel
            ComputerUsePanel(computer: coordinator.computer)
            hypothesesPanel
            modelPanel
            controlsPanel
        }
        .sheet(isPresented: $showApproval, onDismiss: { coordinator.computer.cancelReview() }) {
            ComputerUseApprovalView(intelligence: coordinator, computer: coordinator.computer, accent: accent)
        }
    }

    private var suggestionPanel: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("Proactive suggestion", systemImage: "sparkles")
                    .font(.title2.weight(.semibold))
                Spacer()
                Toggle("Enabled", isOn: Binding(get: { coordinator.enabled }, set: coordinator.setEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if let suggestion = coordinator.pending {
                VStack(alignment: .leading, spacing: 10) {
                    Text(suggestion.candidate.kind.label)
                        .font(.caption.weight(.semibold)).foregroundStyle(accent)
                    Text(suggestion.candidate.title)
                        .font(.title2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(suggestion.candidate.detail)
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(suggestion.candidate.evidence, id: \.self) { evidence in
                        Label(evidence, systemImage: "checkmark.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Button("Review actions…") {
                            if coordinator.prepareExecution(suggestionID: suggestion.id) { showApproval = true }
                        }
                        .buttonStyle(.borderedProminent).tint(accent)
                        if suggestion.candidate.targetApplication != nil {
                            Button("Inspect UI…") { coordinator.inspectSuggestion(suggestionID: suggestion.id) }
                        }
                        Button("View context") { coordinator.accept() }
                        Button("Dismiss") { coordinator.dismissSuggestion() }
                        Button("Snooze 15 min") { coordinator.snooze() }
                        Spacer()
                    }
                    Text("Review actions before executing. View context only navigates within Anticipate.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text(coordinator.enabled ? "No active suggestion" : "Proactive suggestions are off")
                        .font(.headline)
                    Text(coordinator.decisionReason)
                        .font(.callout).foregroundStyle(.secondary)
                    if coordinator.busy {
                        Label("A scheduled event is in progress; interventions are suppressed.", systemImage: "moon")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .intelligencePanel()
    }

    private var hypothesesPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Intent hypotheses").font(.title2.weight(.semibold))
                Spacer()
                Text("Rule-based baseline").font(.caption).foregroundStyle(.secondary)
            }
            Text("Signal strength reflects configured evidence weights, not a probability that the intent is correct.")
                .font(.subheadline).foregroundStyle(.secondary)

            if coordinator.candidates.isEmpty {
                Text("No supported hypotheses. Connect Calendar, record app activity, or save a relevant memory to provide context.")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(coordinator.candidates) { candidate in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(candidate.kind.label).font(.headline)
                                Text(candidate.title).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 10)
                            Text(candidate.score.formatted(.number.precision(.fractionLength(2))))
                                .font(.system(.title3, design: .monospaced).weight(.semibold))
                                .foregroundStyle(accent)
                        }
                        ProgressView(value: candidate.score, total: 1.0).tint(accent)
                        ForEach(candidate.evidence, id: \.self) { evidence in
                            Text("• \(evidence)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(13)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .intelligencePanel()
    }

    private var modelPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("On-device interpretation", systemImage: "brain.head.profile")
                        .font(.title2.weight(.semibold))
                    Text(coordinator.modelStatus)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if coordinator.analyzingModel { ProgressView().controlSize(.small) }
                Button("Analyze with Apple Intelligence") { coordinator.analyzeWithModel() }
                    .disabled(!coordinator.modelAvailable || coordinator.candidates.isEmpty || coordinator.analyzingModel)
            }
            Text("Only the visible hypotheses and their evidence are provided to the local system model. Its interpretation cannot trigger a suggestion or execute an action.")
                .font(.caption).foregroundStyle(.secondary)
            if let result = coordinator.modelResult {
                VStack(alignment: .leading, spacing: 7) {
                    Text(result.kind?.label ?? "No clear intent").font(.headline)
                    Text(result.interpretation).font(.callout)
                    Text("Uncertainty: \(result.uncertainty)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Generated \(result.generatedAt.formatted(.dateTime.hour().minute())) · Advisory")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
            if let error = coordinator.modelError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
        .intelligencePanel()
    }

    private var controlsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Intervention settings").font(.title2.weight(.semibold))
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Policy").font(.headline)
                    Text(coordinator.policy.explanation)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Policy", selection: Binding(get: { coordinator.policy }, set: coordinator.setPolicy)) {
                    ForEach(InterventionPolicy.allCases) { policy in
                        Text(policy.label).tag(policy)
                    }
                }
                .labelsHidden()
                .frame(width: 160)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quiet time").font(.headline)
                    if let until = coordinator.snoozeUntil, until > Date() {
                        Text("Snoozed until \(until.formatted(.dateTime.hour().minute()))")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Temporarily stop new suggestions.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let until = coordinator.snoozeUntil, until > Date() {
                    Button("End snooze") { coordinator.endSnooze() }
                } else {
                    Button("Snooze 15 min") { coordinator.snooze() }
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("System notifications").font(.headline)
                    Text("Optional, generic alerts. The menu bar indicator works without this permission.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if coordinator.notificationRequesting { ProgressView().controlSize(.small) }
                Button(coordinator.notificationsEnabled ? "Disable alerts" : "Enable alerts") {
                    if coordinator.notificationsEnabled { coordinator.disableNotifications() }
                    else { coordinator.enableNotifications() }
                }
                .disabled(coordinator.notificationRequesting)
            }
            if let message = coordinator.notificationMessage {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
            Label("Computer actions require separate plan approval. Suggestions are subject to quiet time, deduplication and cooldown.", systemImage: "lock")
                .font(.caption).foregroundStyle(.secondary)
        }
        .intelligencePanel()
    }
}

extension View {
    func intelligencePanel() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.secondary.opacity(0.13), lineWidth: 1)
            }
    }
}
