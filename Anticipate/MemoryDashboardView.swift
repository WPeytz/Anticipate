import AppKit
import SwiftUI

@MainActor
struct MemoryDashboardView: View {
    @ObservedObject var notebook: MemoryNotebook
    let events: [ContextEvent]
    let currentApplication: MemoryApplication?
    let calendarTitle: String?
    let ownKey: String
    let accent: Color

    @State private var query = ""
    @State private var draft: MemoryDraft?
    @State private var deleteCandidate: MemoryNote?
    @State private var showClear = false

    private var contextApp: MemoryApplication? {
        ContextMemoryEngine.contextApplication(current: currentApplication, events: events, ownKey: ownKey)
    }

    private var observations: [ApplicationObservation] {
        ContextMemoryEngine.observations(events: events, ownKey: ownKey)
    }

    private var matches: [MemoryRecall] {
        ContextMemoryEngine.recall(notes: notebook.notes, application: contextApp, calendarTitle: calendarTitle)
    }

    private var scopeOptions: [MemoryApplication] {
        var unique: [String: MemoryApplication] = [:]
        for note in notebook.notes {
            if let app = note.application { unique[app.key] = app }
        }
        for item in observations { unique[item.application.key] = item.application }
        if let app = contextApp { unique[app.key] = app }
        return unique.values.sorted {
            let comparison = $0.name.localizedCaseInsensitiveCompare($1.name)
            return comparison == .orderedSame ? $0.key < $1.key : comparison == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Contextual memory")
                        .font(.system(size: 27, weight: .semibold))
                    Text("Recall your notes and recognize recurring app activity.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    draft = MemoryDraft(note: nil, initialApp: contextApp)
                } label: {
                    Label("New memory", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.large)
                .disabled(notebook.needsReset || notebook.notes.count >= MemoryStore.maximumNotes)
            }

            if let error = notebook.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            recallPanel
            patternsPanel
            notebookPanel
        }
        .sheet(item: $draft) { item in
            MemoryEditor(draft: item, applications: scopeOptions, notebook: notebook, accent: accent)
        }
        .alert("Clear all saved memories?", isPresented: $showClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear memories", role: .destructive) { notebook.clear() }
        } message: {
            Text("This permanently removes your saved notes. Application history and calendar access are unaffected.")
        }
        .alert("Delete memory?", isPresented: Binding(
            get: { deleteCandidate != nil },
            set: { if !$0 { deleteCandidate = nil } }
        ), presenting: deleteCandidate) { note in
            Button("Cancel", role: .cancel) { deleteCandidate = nil }
            Button("Delete", role: .destructive) {
                notebook.delete(note.id)
                deleteCandidate = nil
            }
        } message: { note in
            Text("Delete “\(note.title)” from the local notebook?")
        }
    }

    private var recallPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Relevant now", systemImage: "sparkle.magnifyingglass")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("Local keyword recall")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "macwindow").foregroundStyle(accent)
                Text(contextApp.map { "Work context: \($0.name)" } ?? "No work app observed")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if calendarTitle != nil {
                    Divider().frame(height: 17)
                    Image(systemName: "calendar").foregroundStyle(accent)
                    Text("Calendar context available")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            if matches.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("No matching memories yet").font(.headline)
                    Text("Save a note for the current app, or a general note with words related to your work or next calendar event.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(Array(matches.prefix(3))) { item in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.reason)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(accent)
                            Text(item.note.title)
                                .font(.headline)
                            if !item.note.detail.isEmpty {
                                Text(item.note.detail)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                        Spacer()
                        Button("Open") { draft = MemoryDraft(note: item.note, initialApp: nil) }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .memoryPanel()
    }

    private var patternsPanel: some View {
        let switches = contextApp.map {
            ContextMemoryEngine.repeatedSwitches(from: $0, events: events, ownKey: ownKey)
        } ?? []
        return VStack(alignment: .leading, spacing: 14) {
            Text("Activity patterns").font(.title2.weight(.semibold))
            Text("Derived from the retained app history. Counts are observations, not time spent or predicted intent.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Most observed apps").font(.headline)
                    if observations.isEmpty {
                        Text("No application history yet.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(observations.prefix(5))) { item in
                            patternRow(item, maximum: observations.first?.count ?? 1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    Text(contextApp.map { "Repeated switches from \($0.name)" } ?? "Repeated app switches")
                        .font(.headline)
                        .lineLimit(2)
                    if switches.isEmpty {
                        Text(contextApp == nil
                             ? "Observe an app to see its recurring transitions."
                             : "No repeated direct switches recorded for this app yet.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(switches.prefix(5))) { item in
                            patternRow(item, maximum: switches.first?.count ?? 1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .memoryPanel()
    }

    private func patternRow(_ item: ApplicationObservation, maximum: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.application.name)
                    .font(.callout)
                    .lineLimit(1)
                Spacer()
                Text("\(item.count)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(item.count), total: Double(max(1, maximum)))
                .tint(accent)
                .accessibilityLabel("\(item.application.name): \(item.count) observations")
        }
    }

    private var notebookPanel: some View {
        let filtered = ContextMemoryEngine.search(notes: notebook.notes, query: query)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Saved memories").font(.title2.weight(.semibold))
                    Text("\(notebook.notes.count) of \(MemoryStore.maximumNotes) local notes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear memories") { showClear = true }
                    .disabled(notebook.notes.isEmpty && !notebook.needsReset)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search memories", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))

            if filtered.isEmpty {
                Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? "Your notebook is empty. Add a memory to begin."
                     : "No matching memories.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(filtered) { note in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(note.title)
                                    .font(.headline)
                                if !note.detail.isEmpty {
                                    Text(note.detail)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                                Text(note.application?.name ?? "General")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(accent)
                            }
                            Spacer()
                            Button {
                                draft = MemoryDraft(note: note, initialApp: nil)
                            } label: { Image(systemName: "pencil") }
                                .help("Edit memory")
                                .accessibilityLabel("Edit \(note.title)")
                            Button {
                                deleteCandidate = note
                            } label: { Image(systemName: "trash") }
                                .help("Delete memory")
                                .accessibilityLabel("Delete \(note.title)")
                        }
                        .padding(.vertical, 12)
                        if note.id != filtered.last?.id { Divider() }
                    }
                }
            }

            Label("Only notes you save are written to the notebook. Calendar context is never saved automatically.",
                  systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .memoryPanel()
    }
}

private struct MemoryDraft: Identifiable {
    let id = UUID()
    let note: MemoryNote?
    let initialApp: MemoryApplication?
}

@MainActor
private struct MemoryEditor: View {
    let draft: MemoryDraft
    let applications: [MemoryApplication]
    @ObservedObject var notebook: MemoryNotebook
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var detail: String
    @State private var scopeKey: String

    init(draft: MemoryDraft, applications: [MemoryApplication], notebook: MemoryNotebook, accent: Color) {
        self.draft = draft
        self.applications = applications
        self.notebook = notebook
        self.accent = accent
        _title = State(initialValue: draft.note?.title ?? "")
        _detail = State(initialValue: draft.note?.detail ?? "")
        _scopeKey = State(initialValue: draft.note?.application?.key ?? draft.initialApp?.key ?? "")
    }

    private var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        title.count <= MemoryStore.maximumTitleLength &&
        detail.count <= MemoryStore.maximumDetailLength &&
        !notebook.needsReset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.note == nil ? "New memory" : "Edit memory")
                .font(.title2.weight(.semibold))
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
            Picker("Recall scope", selection: $scopeKey) {
                Text("General").tag("")
                ForEach(applications) { app in
                    Text(app.name).tag(app.key)
                }
            }
            .pickerStyle(.menu)
            Text("General memories are matched by keywords; app-specific memories are recalled only for that app.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Details").font(.subheadline.weight(.medium))
            TextEditor(text: $detail)
                .font(.body)
                .frame(minHeight: 140)
                .padding(4)
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                }
                .accessibilityLabel("Memory details")
            HStack {
                Text("\(title.count)/\(MemoryStore.maximumTitleLength) title · \(detail.count)/\(MemoryStore.maximumDetailLength) details")
                    .font(.caption)
                    .foregroundStyle(valid ? Color.secondary : Color.orange)
                Spacer()
            }
            if let error = notebook.error {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save memory") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(!valid)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func save() {
        let timestamp = Date()
        let scope = applications.first { $0.key == scopeKey }
        let note = MemoryNote(
            id: draft.note?.id ?? UUID(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detail.trimmingCharacters(in: .whitespacesAndNewlines),
            application: scope,
            createdAt: draft.note?.createdAt ?? timestamp,
            updatedAt: timestamp
        )
        if notebook.save(note: note) { dismiss() }
    }
}

private extension View {
    func memoryPanel() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.secondary.opacity(0.13), lineWidth: 1)
            }
    }
}
