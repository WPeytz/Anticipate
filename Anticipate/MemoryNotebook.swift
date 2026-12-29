import Combine
import Foundation

@MainActor
final class MemoryNotebook: ObservableObject {
    @Published private(set) var notes: [MemoryNote] = []
    @Published private(set) var error: String?
    @Published private(set) var needsReset = false

    private let store: MemoryStore

    init(store: MemoryStore = .standard) {
        self.store = store
        do {
            notes = try store.load()
        } catch {
            needsReset = true
            self.error = "Could not read the notebook. The original file has been preserved. Clear memories to start again. (\(error.localizedDescription))"
        }
    }

    @discardableResult
    func save(note: MemoryNote) -> Bool {
        guard !needsReset else { return false }
        var updated = notes
        if let index = updated.firstIndex(where: { $0.id == note.id }) {
            updated[index] = note
        } else {
            updated.append(note)
        }
        return persist(updated)
    }

    func delete(_ id: UUID) {
        guard !needsReset else { return }
        _ = persist(notes.filter { $0.id != id })
    }

    func clear() {
        if persist([]) { needsReset = false }
    }

    /// Publish only after a successful disk write. A failed operation
    /// never silently replaces the previous durable memory.
    private func persist(_ updated: [MemoryNote]) -> Bool {
        do {
            try store.save(updated)
            notes = updated
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
