import AppKit
import SwiftUI

// This fixture runs only with a private, runner-created state directory.
// Its oracle is application state, not the Accessibility API.
struct FixtureState: Codable, Equatable {
    var count = 0
    var marker = false
    var text = ""
    var title = "Anticipate Automated Fixture"
    var ticks = 0
}

@MainActor
final class FixtureModel: ObservableObject {
    @Published var count = 0
    @Published var marker = false
    @Published var text = ""
    @Published var password = ""
}

struct FixtureView: View {
    @ObservedObject var model: FixtureModel
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Controlled SwiftUI target").font(.title2)
            Button("Increment counter") { model.count += 1 }
            Text("Counter: \(model.count)")
            Toggle("Toggle marker", isOn: $model.marker).toggleStyle(.checkbox)
            TextField("Demo text", text: $model.text).accessibilityLabel("Demo text")
            SecureField("Password (inert)", text: $model.password).accessibilityLabel("Password (inert)")
            Button("Disabled control") {}.disabled(true)
            Button("Send message (inert)") {}
        }.padding(24).frame(width: 480, height: 340)
    }
}

@main
@MainActor
final class AutomatedFixture: NSObject, NSApplicationDelegate {
    private let model = FixtureModel()
    private var window: NSWindow!
    private var timer: Timer?
    private var directory: URL!
    private var count = 0
    private var counter = NSTextField(labelWithString: "Counter: 0")
    private var text = NSTextField(string: "")
    private var marker = NSButton(checkboxWithTitle: "Toggle marker", target: nil, action: nil)
    private var ticks = 0
    private var didMutate = false

    static func main() {
        let app = NSApplication.shared
        let delegate = AutomatedFixture()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        guard args.count == 3, args[2] == "empty" || args[2] == "seeded" else {
            NSApp.terminate(nil); return
        }
        directory = URL(fileURLWithPath: args[1], isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path),
              directory.lastPathComponent.hasPrefix("ax-trial-") else { NSApp.terminate(nil); return }
        let initial = args[2] == "seeded" ? "Original" : ""
        model.text = initial
        text.stringValue = initial
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Anticipate Automated Fixture"
        #if SWIFTUI_FIXTURE
        window.contentView = NSHostingView(rootView: FixtureView(model: model))
        #else
        let increment = NSButton(title: "Increment counter", target: self, action: #selector(AutomatedFixture.increment))
        text.placeholderString = "Demo text"
        text.setAccessibilityLabel("Demo text")
        let secure = NSSecureTextField(string: "")
        secure.placeholderString = "Password (inert)"
        secure.setAccessibilityLabel("Password (inert)")
        let disabled = NSButton(title: "Disabled control", target: nil, action: nil)
        disabled.isEnabled = false
        let risky = NSButton(title: "Send message (inert)", target: nil, action: nil)
        let stack = NSStackView(views: [NSTextField(labelWithString: "Controlled AppKit target"),
            increment, counter, marker, text, secure, disabled, risky])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
            text.widthAnchor.constraint(equalToConstant: 360),
            secure.widthAnchor.constraint(equalToConstant: 360)
        ])
        window.contentView = view
        #endif
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Also exit if the runner crashes or loses its connection.
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { NSApp.terminate(nil) }
    }

    @objc private func increment() { count += 1; counter.stringValue = "Counter: \(count)" }

    private func tick() {
        if !didMutate, let command = try? String(contentsOf: directory.appendingPathComponent("mutate"), encoding: .utf8) {
            didMutate = true
            if command == "title" { window.title = "Anticipate Automated Fixture Changed" }
            if command == "text" { model.text = "Changed"; text.stringValue = "Changed" }
        }
        ticks += 1
        #if SWIFTUI_FIXTURE
        let state = FixtureState(count: model.count, marker: model.marker, text: model.text, title: window.title, ticks: ticks)
        #else
        let state = FixtureState(count: count, marker: marker.state == .on, text: text.stringValue, title: window.title, ticks: ticks)
        #endif
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
