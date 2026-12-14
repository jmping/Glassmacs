import SwiftUI

@main
struct GlassmacsMobileApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: RScriptDocument()) { file in
            MobileEditorView(document: file.$document)
        }
    }
}
