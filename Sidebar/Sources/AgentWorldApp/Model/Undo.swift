import AgentWorldKit
import Foundation

/// A few seconds to take back a discard, and a way to do it later from ⌘K.
struct UndoOffer: Equatable {
    let id: String
    let message: String
}

extension AppModel {
    /// Offers to undo the discard that just happened in `root`, if it kept a backup.
    func offerUndo(root: String) {
        guard let backup = DiscardUndo.latest(root: root, within: 30) else { return }
        lastDiscard = backup
        undoOffer = UndoOffer(id: backup.id, message: "Discarded \(backup.summary)")
        let id = backup.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if self?.undoOffer?.id == id { self?.undoOffer = nil }
        }
    }

    /// The last discard still on disk, for ⌘K after the toast is gone.
    func refreshLastDiscard() {
        lastDiscard = DiscardUndo.latest()
    }

    /// Puts back what the last discard threw away, except files changed since.
    func undoLastDiscard() {
        guard let backup = lastDiscard else { return }
        undoOffer = nil
        Task.detached(priority: .userInitiated) {
            let result = DiscardUndo.undo(backup)
            await MainActor.run {
                self.lastDiscard = DiscardUndo.latest()
                self.refreshChanges(self.selectedFolder)
                for tab in self.tabs { self.refreshChanges(tab.folder) }
                if result.skipped.isEmpty {
                    self.undoOffer = UndoOffer(id: backup.id + "-done", message: "Put back \(result.restored.count) file\(result.restored.count == 1 ? "" : "s")")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.undoOffer?.id == backup.id + "-done" { self.undoOffer = nil } }
                } else {
                    self.tell("Some files were left as they are",
                              "These changed after the discard, so putting the old version back would erase newer work:\n\n" + result.skipped.joined(separator: "\n"))
                }
            }
        }
    }
}
