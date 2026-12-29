import SwiftUI

@MainActor
struct ComputerUseApprovalView: View {
    @ObservedObject var intelligence: IntelligenceCoordinator
    @ObservedObject var computer: ComputerUseCoordinator
    @Environment(\.dismiss) private var dismiss
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(computer.hasExecutedCurrentPlan ? "Execution result" : "Review computer actions")
                        .font(.title2.weight(.semibold))
                    Text(computer.plan?.suggestionTitle ?? "No action plan")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let plan = computer.plan {
                        if !computer.hasExecutedCurrentPlan {
                            Text("Only the following steps will be attempted, in order.")
                                .font(.callout)
                            if plan.actions.isEmpty {
                                Text("No executable steps yet. Add a supported document or folder.")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            ForEach(Array(plan.actions.enumerated()), id: \.offset) { index, action in
                                actionRow(action, number: index + 1)
                            }
                            HStack {
                                Button {
                                    computer.chooseItems()
                                } label: { Label("Add documents or folders", systemImage: "plus") }
                                    .disabled(plan.actions.filter { $0.kind != .activateApplication }.count >= ComputerActionPlan.maximumFiles)
                                Spacer()
                                Text("Expires \(plan.expiresAt.formatted(.dateTime.hour().minute().second()))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text("Opening apps or files can change the active application. The target apps may act according to their own behavior. No file edits, typing, clicking, or shell commands are requested by Anticipate.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            if computer.isRunning {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text(computer.stopRequested ? "Stopping after the current request…" : "Executing the approved plan…")
                                        .font(.callout)
                                }
                            }
                            if computer.receipts.isEmpty {
                                Text("Waiting for the first system handoff.").font(.callout).foregroundStyle(.secondary)
                            }
                            ForEach(computer.receipts) { receipt in
                                ActionReceiptRow(receipt: receipt)
                            }
                            Text("A confirmed handoff means macOS returned the intended running application; the resulting window or document contents are not inspected. Already opened items are not rolled back.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if let message = computer.reviewMessage {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = computer.auditError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 180, maxHeight: 430)

            Divider()
            HStack {
                if computer.isRunning {
                    Button("Stop remaining actions") { computer.stopRemaining() }
                        .disabled(computer.stopRequested)
                    Spacer()
                    Text("Current request may finish").font(.caption).foregroundStyle(.secondary)
                } else if computer.hasExecutedCurrentPlan {
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    if let plan = computer.plan {
                        // This closure captures precisely the plan ID rendered in the review.
                        Button("Approve & Execute") { intelligence.approveExecution(planID: plan.id) }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .disabled(plan.actions.isEmpty || computer.auditNeedsReset ||
                                      intelligence.pending?.id != plan.suggestionID)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 650)
        .interactiveDismissDisabled(computer.isRunning)
    }

    private func actionRow(_ action: ComputerAction, number: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .frame(width: 22, height: 22)
                .background(accent.opacity(0.10), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(action.kind.label).font(.caption.weight(.medium)).foregroundStyle(accent)
                Text(action.itemName).font(.headline)
                Text(action.targetURL.path).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text("Application: \(action.handler.name) (\(action.handler.bundleID))")
                    .font(.caption).foregroundStyle(.secondary)
                if action.kind != .activateApplication {
                    Text(action.handler.url.path)
                        .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Spacer(minLength: 4)
            Button { computer.removeAction(id: action.id) } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.plain)
            .help("Remove step")
            .accessibilityLabel("Remove \(action.itemName)")
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ActionReceiptRow: View {
    let receipt: ActionReceipt

    private var symbol: String {
        switch receipt.status {
        case .handedOff: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .skipped: return "minus.circle"
        case .started: return "clock"
        }
    }

    private var color: Color {
        switch receipt.status {
        case .handedOff: return .green
        case .failed: return .orange
        case .skipped, .started: return .secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(receipt.step). \(receipt.name)").font(.headline)
                Text(receipt.status == .handedOff ? "System handoff confirmed" : receipt.status.rawValue.capitalized)
                    .font(.caption.weight(.medium)).foregroundStyle(color)
                Text(receipt.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

@MainActor
struct ComputerUsePanel: View {
    @ObservedObject var computer: ComputerUseCoordinator
    @State private var showClear = false
    @State private var showAudit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Computer use", systemImage: "macwindow.on.rectangle")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text(computer.isRunning ? "Executing approved plan" : "Approval required")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Anticipate can open a suggested installed app and documents or folders you explicitly choose. Each action needs a reviewed, one-time plan.")
                .font(.subheadline).foregroundStyle(.secondary)
            if computer.isRunning {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(computer.stopRequested ? "Stopping after the current request…" : "An approved plan is running")
                        .font(.callout)
                    Spacer()
                    Button("Stop remaining") { computer.stopRemaining() }.disabled(computer.stopRequested)
                }
            }
            if !computer.receipts.isEmpty {
                Text("Latest execution").font(.headline)
                ForEach(computer.receipts) { receipt in ActionReceiptRow(receipt: receipt) }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Execution audit").font(.headline)
                    Text("\(computer.audit.count) retained metadata records · no app names or file paths")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(showAudit ? "Hide log" : "View log") { showAudit.toggle() }
                    .disabled(computer.audit.isEmpty)
                Button("Clear audit") { showClear = true }
                    .disabled(computer.isRunning || (computer.audit.isEmpty && !computer.auditNeedsReset))
            }
            if let error = computer.auditError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if showAudit {
                ForEach(Array(computer.audit.reversed().prefix(12))) { item in
                    HStack {
                        Text("Step \(item.step) · \(item.kind.label)").font(.caption)
                        Spacer()
                        Text(item.status == .handedOff ? "Handoff confirmed" : item.status.rawValue)
                            .font(.caption.weight(.medium))
                        Text(item.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .intelligencePanel()
        .alert("Clear execution audit?", isPresented: $showClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear audit", role: .destructive) { computer.clearAudit() }
        } message: {
            Text("This deletes the local execution audit metadata. It does not undo actions or remove intervention feedback and memories.")
        }
    }
}
