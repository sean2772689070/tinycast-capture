import AppKit

@main
struct Entry {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = CaptureApp()
        app.delegate = delegate
        app.run()
    }
}
