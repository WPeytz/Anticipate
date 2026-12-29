import Foundation

/// Deliberately excludes window titles, URLs, document paths and screen contents.
struct ContextEvent: Codable, Identifiable, Equatable {
    enum Trigger: String, Codable {
        case launch
        case activation
        case resume

        var label: String {
            switch self {
            case .launch: return "Session started"
            case .activation: return "App switch"
            case .resume: return "Monitoring resumed"
            }
        }
    }

    let id: UUID
    let timestamp: Date
    let applicationName: String
    let bundleIdentifier: String?
    let trigger: Trigger

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        applicationName: String,
        bundleIdentifier: String?,
        trigger: Trigger
    ) {
        self.id = id
        self.timestamp = timestamp
        self.applicationName = applicationName
        self.bundleIdentifier = bundleIdentifier
        self.trigger = trigger
    }

    var applicationKey: String {
        bundleIdentifier ?? applicationName
    }
}
