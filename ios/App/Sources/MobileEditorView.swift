import SwiftUI
import GlassmacsMobileCore

/// First document UI: Files-managed editing, code-safe text entry and an
/// honestly disconnected console. Remote execution will require an explicit
/// authenticated target and verified source revision in a later slice.
struct MobileEditorView: View {
    @Binding var document: RScriptDocument
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var activePane: Pane = .source

    private enum Pane: String, CaseIterable {
        case source = "Source"
        case console = "Console"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("R source", systemImage: "curlybraces")
                    .font(.headline)
                Spacer()
                Label("No R connection", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 12)

            Divider()
            if horizontalSizeClass == .regular {
                HStack(spacing: 0) {
                    sourcePane
                    Divider()
                    consolePane
                        .frame(maxWidth: 420)
                }
            } else {
                Picker("Pane", selection: $activePane) {
                    ForEach(Pane.allCases, id: \.self) { pane in
                        Text(pane.rawValue).tag(pane)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                if activePane == .source {
                    sourcePane
                } else {
                    consolePane
                }
            }
        }
        .navigationTitle("Glassmacs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Run", systemImage: "play.fill") { }
                    .disabled(true)
                    .help("Remote execution requires a configured, authenticated R host.")
            }
        }
    }

    private var sourcePane: some View {
        VStack(spacing: 0) {
            TextEditor(text: $document.source)
                .font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("R source editor")
            Divider()
            HStack {
                Text("UTF-8 · Plain text")
                Spacer()
                Text("Changes saved by the document provider")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private var consolePane: some View {
        ContentUnavailableView {
            Label("Remote R not connected", systemImage: "terminal")
        } description: {
            Text("Source files can be edited offline. Execution, output replay, plots and session attachment are not available in this build.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
