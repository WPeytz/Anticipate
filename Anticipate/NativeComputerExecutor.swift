import AppKit
import Foundation

enum NativeActionError: LocalizedError {
    case unavailable(String)
    case invalidTarget(String)
    case changed(String)
    case unexpectedHandler

    var errorDescription: String? {
        switch self {
        case .unavailable(let message), .invalidTarget(let message), .changed(let message): return message
        case .unexpectedHandler: return "macOS returned a different application. The request was issued, but the intended handoff could not be verified."
        }
    }
}

/// All OS execution is here. Only the typed, app-reviewed actions are accepted.
/// No Accessibility access, shell processes, AppleScript, downloads or input injection.
@MainActor
final class NativeComputerExecutor {
    private let workspace: NSWorkspace
    private let files: FileManager
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "com.williampeytz.Anticipate"

    init(workspace: NSWorkspace = .shared, files: FileManager = .default) {
        self.workspace = workspace
        self.files = files
    }

    private func localIdentity(_ url: URL) throws -> LocalIdentity {
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            throw NativeActionError.invalidTarget("The local target's filesystem identity could not be established.")
        }
        return LocalIdentity(device: device.uint64Value, inode: inode.uint64Value)
    }

    private func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    func application(for bundleID: String) throws -> ApprovedApplication {
        guard !bundleID.isEmpty, bundleID != ownBundleID,
              let installed = workspace.urlForApplication(withBundleIdentifier: bundleID),
              ActionPlanGuard.isLocal(installed) else {
            throw NativeActionError.unavailable("The suggested application is not resolvable as an installed application.")
        }
        let url = canonical(installed)
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), bundle.bundleIdentifier == bundleID else {
            throw NativeActionError.invalidTarget("The installed application does not match the suggested bundle identifier.")
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ??
            (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
        return ApprovedApplication(name: name, bundleID: bundleID, url: url, identity: try localIdentity(url))
    }

    /// Called only with URLs returned from an explicit NSOpenPanel interaction.
    func selectedItem(_ selected: URL) throws -> SelectedLocalItem {
        guard ActionPlanGuard.isLocal(selected) else {
            throw NativeActionError.invalidTarget("Only local documents and folders are supported.")
        }
        let accessing = selected.startAccessingSecurityScopedResource()
        defer { if accessing { selected.stopAccessingSecurityScopedResource() } }
        let original = try selected.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey])
        guard original.isSymbolicLink != true, original.isAliasFile != true else {
            throw NativeActionError.invalidTarget("Aliases and symbolic links are not supported.")
        }
        let url = canonical(selected)
        let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isPackageKey,
                                                         .isSymbolicLinkKey, .isAliasFileKey])
        let isFolder = attributes.isDirectory == true
        guard attributes.isPackage != true, attributes.isSymbolicLink != true,
              attributes.isAliasFile != true else {
            throw NativeActionError.invalidTarget("App bundles, packages, aliases and links are not supported.")
        }
        if isFolder {
            let prohibited: Set<String> = ["app", "pkg", "bundle", "framework", "xcodeproj", "xcworkspace", "plugin", "kext", "workflow", "command", "sh"]
            guard !prohibited.contains(url.pathExtension.lowercased()) else {
                throw NativeActionError.invalidTarget("Executable and project packages cannot be opened as folders.")
            }
        } else {
            guard attributes.isRegularFile == true, ActionPlanGuard.permitsDocumentExtension(url.pathExtension) else {
                throw NativeActionError.invalidTarget("Only supported document and image types can be opened.")
            }
        }

        let handler: ApprovedApplication
        if isFolder {
            handler = try application(for: "com.apple.finder")
        } else {
            guard let handlerURL = workspace.urlForApplication(toOpen: url),
                  let bundleID = Bundle(url: canonical(handlerURL))?.bundleIdentifier else {
                throw NativeActionError.unavailable("No installed document handler was found.")
            }
            let prohibitedHandlers: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.shortcuts", "com.apple.installer"]
            guard !prohibitedHandlers.contains(bundleID) else {
                throw NativeActionError.invalidTarget("Script runners and installers are not supported document handlers.")
            }
            handler = try application(for: bundleID)
            guard handler.url == canonical(handlerURL) else {
                throw NativeActionError.invalidTarget("The document handler is ambiguous.")
            }
        }
        return SelectedLocalItem(url: url, identity: try localIdentity(url), isFolder: isFolder, handler: handler)
    }

    private func verify(_ app: ApprovedApplication) throws {
        let current = try application(for: app.bundleID)
        guard current.url == app.url, current.identity == app.identity else {
            throw NativeActionError.changed("The approved application moved or changed. Review a new plan.")
        }
    }

    private func verify(_ item: SelectedLocalItem) throws {
        let current = try selectedItem(item.url)
        guard current.url == item.url, current.identity == item.identity, current.isFolder == item.isFolder,
              current.handler.url == item.handler.url, current.handler.bundleID == item.handler.bundleID,
              current.handler.identity == item.handler.identity else {
            throw NativeActionError.changed("The approved item or its handler changed. Review a new plan.")
        }
    }

    func validate(_ action: ComputerAction) throws {
        switch action {
        case .activate(let app): try verify(app)
        case .open(let item):
            let accessing = item.url.startAccessingSecurityScopedResource()
            defer { if accessing { item.url.stopAccessingSecurityScopedResource() } }
            try verify(item)
        }
    }

    func perform(_ action: ComputerAction) async throws -> String {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        switch action {
        case .activate(let app):
            try verify(app)
            let result = try await workspace.openApplication(at: app.url, configuration: configuration)
            guard result.bundleIdentifier == app.bundleID, !result.isTerminated else {
                throw NativeActionError.unexpectedHandler
            }
            return "macOS confirmed the intended application is running. Activation was requested; window focus is not verified."
        case .open(let item):
            let accessing = item.url.startAccessingSecurityScopedResource()
            defer { if accessing { item.url.stopAccessingSecurityScopedResource() } }
            try verify(item)
            let result = try await workspace.open([item.url], withApplicationAt: item.handler.url, configuration: configuration)
            guard result.bundleIdentifier == item.handler.bundleID, !result.isTerminated else {
                throw NativeActionError.unexpectedHandler
            }
            return "macOS confirmed the handoff to \(item.handler.name). The opened document or folder view is not verified."
        }
    }
}
