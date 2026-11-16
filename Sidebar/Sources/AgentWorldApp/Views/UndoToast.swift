import SwiftUI

/// "Discarded 3 files · Undo": a few seconds to take it back, bottom center.
struct UndoToast: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if let offer = model.undoOffer {
                HStack(spacing: 12) {
                    Text(offer.message).font(.mono(12.5)).foregroundStyle(Palette.cream)
                    if !offer.id.hasSuffix("-done") {
                        Button("Undo") { model.undoLastDiscard() }
                            .buttonStyle(.plain)
                            .font(.mono(12.5, .semibold))
                            .foregroundStyle(Palette.accent)
                            .keyboardShortcut("z", modifiers: [.command, .option])
                            .help("Put it back (⌥⌘Z)")
                    }
                    Button { model.undoOffer = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.faint)
                }
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule().fill(Palette.panel))
                .background(Capsule().fill(.ultraThinMaterial))
                .overlay(Capsule().stroke(Palette.border))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.undoOffer)
    }
}
