import Foundation

/// The unsandboxed local research build never shares the previous app's data
/// directory implicitly. The normal sandboxed build keeps its existing path.
enum AnticipateStorage {
    static var directory: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if AX_RESEARCH_BUILD
        return root.appendingPathComponent("Anticipate Accessibility Research", isDirectory: true)
        #else
        return root.appendingPathComponent("Anticipate", isDirectory: true)
        #endif
    }
}
