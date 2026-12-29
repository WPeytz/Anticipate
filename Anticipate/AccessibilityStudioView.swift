import SwiftUI

@MainActor
struct AccessibilityStudioView: View {
    @ObservedObject var intelligence: IntelligenceCoordinator
    @ObservedObject var studio: AccessibilityCoordinator
    let accent: Color

    @State private var selectedID: UUID?
    @State private var operation: AXControlOperation = .press
    @State private var text = ""
    @State private var replaceExisting = false
    @State private var query = ""
    @State private var showReview = false
    @State private var showAudit = false
    @State private var clearAudit = false

    private var selected: AXControlDescription? {
        studio.snapshot?.controls.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text("UI Control").font(.system(size: 27, weight: .semibold))
                Text("Inspect one application window, choose a control, then explicitly approve one action.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !studio.researchBuild {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Sandboxed build", systemImage: "lock.shield").font(.title2.weight(.semibold))
                    Text("Cross-app Accessibility is intentionally unavailable here. In Xcode, choose the separate Anticipate Accessibility scheme and run it locally. That research build is not sandboxed and requires an explicit macOS Accessibility grant.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .intelligencePanel()
            } else {
                permissionPanel
                targetPanel
                if let snapshot = studio.snapshot { inspectionPanel(snapshot) }
                if let selected, !selected.operations.isEmpty { actionPanel(selected) }
                if studio.plan != nil && !studio.isBusy && studio.receipt == nil {
                    Button("Resume prepared review") { showReview = true }
                }
                auditPanel
            }
        }
        .onChange(of: studio.snapshot?.id) { _ in
            selectedID = nil
            text = ""
            replaceExisting = false
        }
        .onChange(of: studio.plan?.id) { id in
            if id != nil { showReview = true }
        }
        .sheet(isPresented: $showReview, onDismiss: { studio.cancelReview(); text = ""; replaceExisting = false }) {
            AXReviewView(intelligence: intelligence, studio: studio, accent: accent)
        }
        .alert("Clear Accessibility audit?", isPresented: $clearAudit) {
            Button("Cancel", role: .cancel) {}
            Button("Clear audit", role: .destructive) { studio.clearAudit() }
        } message: { Text("This deletes metadata records only. It cannot undo completed actions.") }
    }

    private var permissionPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Accessibility permission", systemImage: "accessibility")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text(studio.permission ? "Granted" : "Not granted")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(studio.permission ? Color.green : Color.secondary)
            }
            Text("Local research build · App Sandbox off. Permission can control other apps; grant it only to this build if you trust it. Revoke it in System Settings when finished.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Request permission") { studio.requestPermission() }
                    .buttonStyle(.borderedProminent).tint(accent)
                    .disabled(studio.permission || studio.isBusy)
                Button("Check permission") { studio.refreshPermission() }.disabled(studio.isBusy)
            }
        }
        .intelligencePanel()
    }

    private var targetPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Target application").font(.title2.weight(.semibold))
                Spacer()
                Button("Refresh running apps") { studio.reloadTargets() }.disabled(studio.isBusy)
            }
            if studio.targets.isEmpty {
                Text("Refresh the list after opening the application you want to inspect.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Picker("Application", selection: Binding(
                    get: { studio.selectedTarget?.id ?? "" },
                    set: { id in studio.select(studio.targets.first { $0.id == id }) }
                )) {
                    Text("Choose an application").tag("")
                    ForEach(studio.targets) { app in
                        Text("\(app.name) · PID \(app.pid)").tag(app.id)
                    }
                }
                .disabled(studio.isBusy)
                if let app = studio.selectedTarget {
                    Text(app.bundleID).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            if studio.linkedSuggestionID != nil {
                HStack {
                    Label("Linked to pending suggestion", systemImage: "link").font(.caption).foregroundStyle(accent)
                    Spacer()
                    Button("Use manually instead") { studio.unlinkSuggestion() }.disabled(studio.isBusy)
                }
            }
            HStack {
                Button("Inspect focused / main window") { studio.inspect() }
                    .buttonStyle(.borderedProminent).tint(accent)
                    .disabled(studio.selectedTarget == nil || !studio.permission || studio.isBusy)
                if studio.isBusy && !studio.isExecuting { ProgressView().controlSize(.small) }
                Spacer()
            }
            Text("Inspection is read-only and on demand. Only named controls within the selected window are listed; password fields, values and full document contents are not collected during inspection.")
                .font(.caption).foregroundStyle(.secondary)
            if let message = studio.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .intelligencePanel()
    }

    private func inspectionPanel(_ snapshot: AXInspectionSnapshot) -> some View {
        let filtered = snapshot.controls.filter {
            query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.role.localizedCaseInsensitiveContains(query)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Window controls").font(.title2.weight(.semibold))
                    Text(snapshot.windowTitle.isEmpty ? "Untitled window" : snapshot.windowTitle)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(snapshot.controls.count) controls\(snapshot.truncated ? " · bounded scan" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField("Filter controls by label or role", text: $query).textFieldStyle(.roundedBorder)
            if filtered.isEmpty {
                Text("No matching named controls were exposed by this window.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(filtered) { control in
                Button {
                    selectedID = control.id
                    operation = control.operations.first ?? .press
                    text = ""
                    replaceExisting = false
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: selectedID == control.id ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selectedID == control.id ? accent : Color.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(control.label).font(.callout.weight(.medium))
                            Text("\(control.role) · path \(path(control.path))")
                                .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(control.operations.isEmpty ? "Read-only" : control.operations.map(\.label).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(studio.isBusy)
            }
        }
        .intelligencePanel()
    }

    private func actionPanel(_ control: AXControlDescription) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Prepare action").font(.title2.weight(.semibold))
            Text(control.label).font(.headline)
            Picker("Operation", selection: $operation) {
                ForEach(control.operations, id: \.rawValue) { item in Text(item.label).tag(item) }
            }
            .pickerStyle(.segmented)
            .disabled(studio.isBusy)
            if operation == .replaceText {
                TextField("Exact text to set", text: $text).textFieldStyle(.roundedBorder)
                    .disabled(studio.isBusy)
                Toggle("Allow replacing existing field contents", isOn: $replaceExisting)
                    .disabled(studio.isBusy)
                Text("The entire AXValue is replaced; no keystrokes or Enter are sent. The old value is bound in memory for stale-state checks.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Press requests AXPress on this specific named element. It does not click a screen coordinate.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Review action…") {
                studio.prepare(control: control, operation: operation,
                               replacement: operation == .replaceText ? text : nil,
                               allowReplaceExisting: replaceExisting)
            }
            .buttonStyle(.borderedProminent).tint(accent)
            .disabled(studio.isBusy || (operation == .replaceText && !AXControlSafety.validText(text)))
        }
        .intelligencePanel()
    }

    private var auditPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Accessibility audit").font(.title2.weight(.semibold))
                Spacer()
                Button(showAudit ? "Hide records" : "View records") { showAudit.toggle() }
                    .disabled(studio.audit.isEmpty)
                Button("Clear audit") { clearAudit = true }
                    .disabled(studio.isBusy || (studio.audit.isEmpty && !studio.auditNeedsReset))
            }
            Text("\(studio.audit.count) retained metadata records. No app, window, control labels, text or UI content is persisted.")
                .font(.caption).foregroundStyle(.secondary)
            if let receipt = studio.receipt {
                Label(receipt.status.label, systemImage: receipt.status == .verified ? "checkmark.circle.fill" : "info.circle")
                    .font(.headline)
                Text(receipt.detail).font(.callout).foregroundStyle(.secondary)
            }
            if let error = studio.auditError {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            if showAudit {
                ForEach(Array(studio.audit.reversed().prefix(12))) { item in
                    HStack {
                        Text(item.operation.label).font(.caption)
                        Spacer()
                        Text(item.status.label).font(.caption.weight(.medium))
                        Text(item.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .intelligencePanel()
    }

    private func path(_ path: [Int]) -> String { path.map(String.init).joined(separator: ".") }
}

@MainActor
private struct AXReviewView: View {
    @ObservedObject var intelligence: IntelligenceCoordinator
    @ObservedObject var studio: AccessibilityCoordinator
    @Environment(\.dismiss) private var dismiss
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(studio.receipt == nil ? "Review Accessibility Action" : "Execution result")
                .font(.title2.weight(.semibold))
            if let plan = studio.plan {
                VStack(alignment: .leading, spacing: 7) {
                    Text(plan.application.name).font(.headline)
                    Text("\(plan.application.bundleID) · PID \(plan.application.pid)")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    Text("Window: \(plan.windowTitle.isEmpty ? "Untitled" : plan.windowTitle)")
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Text(plan.operation.label).font(.headline)
                    Text(plan.control.label).font(.title3.weight(.medium))
                    Text("\(plan.control.role) · path \(plan.control.path.map(String.init).joined(separator: "."))")
                        .font(.caption).foregroundStyle(.secondary)
                    if let replacement = plan.replacement {
                        Text("Exact replacement").font(.caption.weight(.medium))
                        Text(replacement).textSelection(.enabled).font(.callout)
                            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        Text("Replaces \(plan.previousCharacterCount ?? 0) existing characters. No Enter key is sent.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

                if let receipt = studio.receipt {
                    Text(receipt.status.label).font(.headline)
                    Text(receipt.detail).font(.callout).foregroundStyle(.secondary)
                    Text("Inspect again before any further action. Completed actions are not undone.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if studio.isExecuting {
                    HStack { ProgressView().controlSize(.small); Text("Checking and issuing the approved request…") }
                } else {
                    Text("Approval expires at \(plan.expiresAt.formatted(.dateTime.hour().minute().second())). Target app, window, element identity and state are rechecked before execution. A press can have application-specific side effects; verify the target yourself.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let message = studio.message { Text(message).font(.caption).foregroundStyle(.orange) }
                if let error = studio.auditError { Text(error).font(.caption).foregroundStyle(.orange) }
                HStack {
                    Spacer()
                    if studio.receipt != nil {
                        Button("Done") { dismiss() }
                    } else if !studio.isExecuting {
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                        Button("Approve one action") { intelligence.approveAccessibilityPlan(planID: plan.id) }
                            .buttonStyle(.borderedProminent).tint(accent)
                            .disabled(studio.isBusy || studio.auditNeedsReset)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 580)
        .interactiveDismissDisabled(studio.isExecuting)
    }
}
