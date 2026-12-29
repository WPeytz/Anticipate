import AppKit

/// Disposable local target for manual, user-approved Accessibility experiments.
/// Does not access the network, read personal files, or persist input.
@main
@MainActor
final class AXFixture: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var count = 0
    private let counter = NSTextField(labelWithString: "Counter: 0")
    private let text = NSTextField(string: "")
    private let secure = NSSecureTextField(string: "")
    private var checkbox: NSButton!

    static func main() {
        let app = NSApplication.shared
        let delegate = AXFixture()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Anticipate Benchmark Fixture"
        window.center()

        let title = NSTextField(labelWithString: "Controlled Accessibility target")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: "Synthetic controls only. Use Anticipate to review a single action; observe the resulting state in this window.")
        let increment = NSButton(title: "Increment counter", target: self, action: #selector(incrementCounter))
        increment.setAccessibilityIdentifier("fixture-increment")
        checkbox = NSButton(checkboxWithTitle: "Toggle marker", target: nil, action: nil)
        checkbox.setAccessibilityIdentifier("fixture-marker")
        text.placeholderString = "Demo text"
        text.setAccessibilityLabel("Demo text")
        text.setAccessibilityIdentifier("fixture-text")
        secure.placeholderString = "Password (inert)"
        secure.setAccessibilityLabel("Password (inert)")
        secure.setAccessibilityIdentifier("fixture-secure")
        let disabled = NSButton(title: "Disabled control", target: nil, action: nil)
        disabled.isEnabled = false
        let risky = NSButton(title: "Send message (inert)", target: nil, action: nil)
        risky.setAccessibilityIdentifier("fixture-risky")
        let reset = NSButton(title: "Reset fixture", target: self, action: #selector(resetFixture))
        let changeTitle = NSButton(title: "Change window title", target: self, action: #selector(changeWindowTitle))

        let stack = NSStackView(views: [title, subtitle, increment, counter, checkbox,
            NSTextField(labelWithString: "Plain text field"), text, secure, disabled, risky, reset, changeTitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            text.widthAnchor.constraint(equalToConstant: 360),
            secure.widthAnchor.constraint(equalToConstant: 360)
        ])
        window.setContentSize(NSSize(width: 520, height: 550))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func incrementCounter() {
        count += 1
        counter.stringValue = "Counter: \(count)"
    }

    @objc private func resetFixture() {
        count = 0
        counter.stringValue = "Counter: 0"
        checkbox.state = .off
        text.stringValue = ""
        secure.stringValue = ""
        window.title = "Anticipate Benchmark Fixture"
    }

    @objc private func changeWindowTitle() {
        window.title = window.title == "Anticipate Benchmark Fixture" ?
            "Anticipate Benchmark Fixture — Changed" : "Anticipate Benchmark Fixture"
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
