import AppKit
import PDFKit
import Foundation

// A narrow native print dialog for an existing PDF.  It never saves,
// renders, modifies, or exports an Emacs buffer.  The caller must explicitly
// create the PDF before invoking this process.

@MainActor
final class PrintApplication: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var pdfView: PDFView?
    private var operation: NSPrintOperation?

    func launch() {
        NSApp.setActivationPolicy(.regular)
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == "--pdf" else {
            fail("Usage: GlassmacsPrint --pdf EXISTING_LOCAL_PDF")
            return
        }
        let path = args[2]
        let url = URL(fileURLWithPath: path)
        guard url.isFileURL,
              path.hasPrefix("/"),
              FileManager.default.isReadableFile(atPath: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let fileType = attributes[.type] as? FileAttributeType,
              fileType == .typeRegular,
              url.pathExtension.lowercased() == "pdf",
              let document = PDFDocument(url: url),
              document.pageCount > 0 else {
            fail("A readable existing local PDF is required")
            return
        }
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 750, height: 900),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        host.title = "Glassmacs — Print PDF"
        host.isReleasedWhenClosed = false
        let viewer = PDFView(frame: host.contentView?.bounds ?? .zero)
        viewer.autoresizingMask = [.width, .height]
        viewer.autoScales = true
        viewer.document = document
        host.contentView?.addSubview(viewer)
        pdfView = viewer
        window = host
        host.center()
        host.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        let print = NSPrintOperation(view: viewer, printInfo: info)
        print.showsPrintPanel = true
        print.showsProgressPanel = true
        operation = print
        // The modal print UI includes the ordinary macOS Save as PDF action.
        // Never print or export without the user's confirmation there.
        _ = print.run()
        host.close()
    }


    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func fail(_ reason: String) {
        FileHandle.standardError.write(Data(("Glassmacs Print: " + reason + "\n").utf8))
        NSApp.terminate(nil)
    }
}

@MainActor
@main
enum GlassmacsPrint {
    static func main() {
        let application = NSApplication.shared
        let delegate = PrintApplication()
        application.delegate = delegate
        application.finishLaunching()
        delegate.launch()
        application.run()
    }
}
