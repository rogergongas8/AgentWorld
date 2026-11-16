import AppKit
import SwiftUI

/// "Open in Cursor": the file in the code editor you use, remembered. Several installed: the
/// arrow beside it picks one. None found: the file's default app, as before.
struct OpenInEditorButton: View {
    /// The file's full path.
    let path: String
    @AppStorage("editorBundleID") private var preferredID = ""

    var body: some View {
        let editors = Editor.installedAll
        if let editor = editors.first(where: { $0.bundleID == preferredID }) ?? editors.first {
            Menu {
                ForEach(editors, id: \.bundleID) { item in
                    Button("Open in \(item.name)") {
                        preferredID = item.bundleID
                        item.openFile(path)
                    }
                }
                Divider()
                Button("Open with the default app") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            } label: {
                Text("Open in \(editor.name)")
            } primaryAction: {
                editor.openFile(path)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Open this file in \(editor.name) (the arrow picks another editor)")
        } else {
            Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                .help("Open in its default app")
        }
    }
}

/// Plain text editing for quick fixes in the diff: no highlighting, no frills.
enum QuickEdit {
    /// Files past this are for a real editor.
    static let maxBytes = 1_000_000

    /// The file's text, or why it can't be edited here.
    static func read(_ url: URL) -> Result<String, EditRefusal> {
        guard let data = try? Data(contentsOf: url) else { return .failure(EditRefusal("The file couldn't be read.")) }
        guard data.count <= maxBytes else { return .failure(EditRefusal("It is too big to edit here: open it in your editor.")) }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            return .failure(EditRefusal("It isn't plain text: open it in your editor."))
        }
        return .success(text)
    }

    /// Overwrites in place, so the file keeps its permissions (a script stays executable).
    static func write(_ text: String, to url: URL) -> String? {
        do { try Data(text.utf8).write(to: url) } catch { return error.localizedDescription }
        return nil
    }
}

struct EditRefusal: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
