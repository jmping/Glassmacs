import AppKit
import Foundation

// Deliberately a separate, short-lived GUI helper.  The packaged Emacs
// process owns its buffers and editing; this helper only presents Apple's
// native Share sheet after a user explicitly requests one.
//
// Text is delivered on stdin to avoid command-line exposure.  The file
// path is only an existing regular file, already checked in Emacs; the
// helper re-checks the file before constructing the file URL.

@MainActor
final class ShareApplication: NSObject, NSApplicationDelegate {
    private var items: [Any] = []
    private var picker: NSSharingServicePicker?
    private var window: NSWindow?

    func launch() {
        NSApp.setActivationPolicy(.accessory)
        guard CommandLine.arguments.count >= 2 else {
            fail("Usage: GlassmacsShare --text-stdin | --file PATH")
            return
        }
        let arguments = CommandLine.arguments
        switch arguments[1] {
        case "--text-stdin":
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard !data.isEmpty, let string = String(data: data, encoding: .utf8) else {
                fail("Share requires nonempty UTF-8 text")
                return
            }
            items = [string]
        case "--file":
            guard arguments.count == 3 else {
                fail("Expected precisely one local file")
                return
            }
            let path = arguments[2]
            guard path.hasPrefix("/") && !path.contains("\u{0}"),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let fileType = attributes[.type] as? FileAttributeType,
                  fileType == .typeRegular else {
                fail("Share requires an existing regular local file")
                return
            }
            items = [URL(fileURLWithPath: path)]
        default:
            fail("Unknown Share action")
            return
        }

        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 80),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        host.title = "Glassmacs Share"
        host.isReleasedWhenClosed = false
        host.center()
        let button = NSButton(title: "Share…", target: self, action: #selector(openPicker(_:)))
        button.frame = NSRect(x: 75, y: 24, width: 110, height: 32)
        host.contentView?.addSubview(button)
        window = host
        host.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // The picker anchors on a real view; no unsupported private Cocoa API.
        button.performClick(nil)
    }

    @objc private func openPicker(_ sender: NSButton) {
        let sheet = NSSharingServicePicker(items: items)
        picker = sheet
        sheet.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    private func fail(_ message: String) {
        FileHandle.standardError.write(Data(("Glassmacs Share: " + message + "\n").utf8))
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@MainActor
@main
enum GlassmacsShare {
    static func main() {
        let application = NSApplication.shared
        let delegate = ShareApplication()
        application.delegate = delegate
        application.finishLaunching()
        delegate.launch()
        application.run()
    }
}
